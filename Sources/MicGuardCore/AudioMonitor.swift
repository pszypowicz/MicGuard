public import CoreAudio
import Foundation
import Observation
import os

@Observable
public final class AudioMonitor {
    public static let shared = AudioMonitor(audio: LiveAudioDevices(), prefs: Preferences())

    /// "auto" or "manual"; persisted across launches.
    public var mode: String {
        didSet { prefs.mode = mode }
    }
    /// The input device MicGuard protects; persisted across launches.
    public var preferredDevice: String {
        didSet { prefs.preferredDevice = preferredDevice }
    }
    /// The input device MicGuard protects while the preferred device is
    /// disconnected; empty when there is none. Persisted across launches.
    public var fallbackDevice: String {
        didSet { prefs.fallbackDevice = fallbackDevice }
    }
    /// Name of the current input device; empty when there is none.
    public var currentDevice: String = "" {
        didSet {
            guard currentDevice != oldValue else { return }
            followCurrentDevice()
            debouncedBroadcastStatus()
        }
    }
    public var inputDevices: [AudioDevice] = []
    /// Name of the current output device; empty when there is none. Shown in
    /// Settings, and independent of input switching.
    public var currentOutput: String = ""

    var previousDeviceIDs: Set<AudioDeviceID> = []
    /// Start of the settle period: the last device list change, or the last
    /// revert MicGuard made.
    var lastDeviceListChange: CFAbsoluteTime = 0
    /// A switch MicGuard requested that CoreAudio had not applied when the
    /// request returned.
    var pendingSwitch: (name: String, requestedAt: CFAbsoluteTime)?
    /// How long an unapplied switch keeps blocking learning.
    static let pendingSwitchTimeout: TimeInterval = 10
    /// Read on every decision, so `defaults write` applies without a relaunch.
    var settleSeconds: TimeInterval { prefs.settleSeconds }

    let audio: any AudioDeviceProviding
    @ObservationIgnored let prefs: Preferences

    /// Receives each statusChanged userInfo payload.
    public typealias StatusPoster = @MainActor (_ userInfo: [String: String]) -> Void
    @ObservationIgnored private let postStatus: StatusPoster

    /// The device behind `currentDevice`, which the level listeners watch.
    @ObservationIgnored private var currentDeviceID: AudioDeviceID?
    @ObservationIgnored private var levelObservation: (any LevelObservation)?
    @ObservationIgnored private var statusDebounceWork: DispatchWorkItem?
    /// Default input and device list listeners, registered once by `start()`.
    @ObservationIgnored private var systemListeners: [PropertyListener] = []
    @ObservationIgnored private var started = false

    init(
        audio: some AudioDeviceProviding,
        prefs: Preferences,
        postStatus: @escaping StatusPoster = AudioMonitor.postDistributedStatus
    ) {
        self.audio = audio
        self.prefs = prefs
        self.postStatus = postStatus
        self.mode = prefs.mode
        self.preferredDevice = prefs.preferredDevice
        self.fallbackDevice = prefs.fallbackDevice
    }

    public func start() {
        guard !started else { return }
        started = true
        logger.info("MicGuard started [pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public)]")

        // Watch default input device changes
        do {
            systemListeners.append(try PropertyListener(
                AudioDevices.systemObject,
                AudioDevices.globalAddress(kAudioHardwarePropertyDefaultInputDevice)
            ) { [weak self] in
                logger.debug("[CoreAudio] DEFAULT_INPUT_CHANGED")
                Task { @MainActor in
                    self?.handleDefaultInputChanged()
                }
            })
            logger.info("Watching default input device changes")
        } catch {
            logger.error("Failed to register CoreAudio listener (status: \(error.status, privacy: .public))")
        }

        // Watch device list changes
        do {
            systemListeners.append(try PropertyListener(
                AudioDevices.systemObject,
                AudioDevices.globalAddress(kAudioHardwarePropertyDevices)
            ) { [weak self] in
                logger.debug("[CoreAudio] DEVICE_LIST_CHANGED")
                Task { @MainActor in
                    self?.handleDeviceListChanged()
                }
            })
        } catch {
            logger.error("Failed to register device list listener (status: \(error.status, privacy: .public))")
        }

        // Watch default output changes, for display only
        do {
            systemListeners.append(try PropertyListener(
                AudioDevices.systemObject,
                AudioDevices.globalAddress(kAudioHardwarePropertyDefaultOutputDevice)
            ) { [weak self] in
                logger.debug("[CoreAudio] DEFAULT_OUTPUT_CHANGED")
                Task { @MainActor in
                    self?.handleDefaultOutputChanged()
                }
            })
        } catch {
            logger.error("Failed to register default output listener (status: \(error.status, privacy: .public))")
        }

        // Initialize state and enforce on launch
        inputDevices = audio.listInputDevices()
        previousDeviceIDs = Set(inputDevices.map(\.id))
        if let device = audio.currentInputDevice() {
            currentDevice = device.name
        }
        _ = readPreference()
        handleDefaultOutputChanged()

        enforcePreferredOnStartup()

        broadcastStatus()
    }

    /// The preferred device, initializing it from the current device on first use.
    func readPreference() -> String {
        if !preferredDevice.isEmpty { return preferredDevice }
        if let current = audio.currentInputDevice() {
            preferredDevice = current.name
            logger.info("Initialized preference: \(current.name, privacy: .public)")
            return current.name
        }
        return ""
    }

    /// Saves the preferred device and switches to it, or to the fallback
    /// device while the preferred one is offline.
    public func setPreferredDevice(name: String) {
        preferredDevice = name
        logger.info("Preferred device set to '\(name, privacy: .public)'")
        guard let target = protectedDevice(among: audio.listInputDevices()) else {
            logger.info("Neither the preferred nor the fallback device is connected")
            return
        }
        switchInput(to: target)
    }

    /// Saves the fallback device, or clears it when `name` is empty, and
    /// switches to it if the preferred device is offline.
    public func setFallbackDevice(name: String) {
        fallbackDevice = name
        logger.info("Fallback device set to '\(name, privacy: .public)'")
        guard !name.isEmpty, protectedDevice(among: audio.listInputDevices()) == name,
              audio.currentInputDevice()?.name != name || pendingSwitch != nil else { return }
        switchInput(to: name)
    }

    /// Switches the input. CoreAudio can apply the switch after this
    /// returns, so an unapplied switch is recorded in `pendingSwitch`, and it
    /// replaces any earlier record for another device. Until it lands, a callback that still
    /// reports the previous device is reverted instead of saved as the
    /// user's choice.
    @discardableResult
    private func switchInput(to name: String) -> Bool {
        guard let device = audio.listInputDevices().first(where: { $0.name == name }),
              audio.setInputDevice(id: device.id) else {
            logger.error("Failed to set input device to '\(name, privacy: .public)'")
            return false
        }
        if audio.currentInputDevice()?.name == name {
            pendingSwitch = nil
        } else if pendingSwitch?.name != name {
            // A retry of the same device keeps the first deadline, so
            // repeated reverts can't hold off the timeout.
            pendingSwitch = (name, CFAbsoluteTimeGetCurrent())
        }
        currentDevice = name
        return true
    }

    public func setMode(_ newMode: String) {
        mode = newMode
        if newMode == "manual" {
            enforceManual()
        }
    }

    // MARK: - Device Change Detection

    func handleDeviceListChanged() {
        let newDevices = audio.listInputDevices()
        let newIDs = Set(newDevices.map(\.id))
        let addedNames = newIDs.subtracting(previousDeviceIDs)
            .compactMap { id in newDevices.first { $0.id == id }?.name }
        let removedIDs = previousDeviceIDs.subtracting(newIDs)

        if !addedNames.isEmpty || !removedIDs.isEmpty {
            logger.debug("DEVICE_LIST_CHANGED: added=\(addedNames, privacy: .public) removed=\(removedIDs.sorted().map { String($0) }, privacy: .public)")
        } else {
            logger.debug("DEVICE_LIST_CHANGED: no additions or removals")
        }

        lastDeviceListChange = CFAbsoluteTimeGetCurrent()
        if let pending = pendingSwitch, !newDevices.contains(where: { $0.name == pending.name }) {
            pendingSwitch = nil
        }

        // Listed devices count as known from here on. A takeover within
        // settleSeconds of this change is still reverted as system noise, and
        // a later switch to one of them is the user's choice.
        previousDeviceIDs = newIDs
        inputDevices = newDevices

        let currentLeft = !newDevices.contains(where: { $0.name == currentDevice })
        if currentLeft {
            // Current device disconnected: settle on whatever macOS picked
            if let device = audio.currentInputDevice() {
                logger.info("Current device '\(self.currentDevice, privacy: .public)' disconnected - falling back to '\(device.name, privacy: .public)'")
                previousDeviceIDs.insert(device.id)
                currentDevice = device.name
            } else if !currentDevice.isEmpty {
                logger.info("Current device '\(self.currentDevice, privacy: .public)' disconnected - no input device left")
                currentDevice = ""
            }
        } else if followCurrentDevice() {
            // Same name under a new ID: the device was recreated
            debouncedBroadcastStatus()
        }

        // The protected device just connected while macOS kept another
        // default, so no DEFAULT_INPUT_CHANGED follows. Or the current device
        // left with the preferred one offline, and the device macOS picked
        // was accepted above. Either way, nothing else switches to the
        // protected device.
        if let target = protectedDevice(among: newDevices),
           addedNames.contains(target) || (currentLeft && target != preferredDevice),
           audio.currentInputDevice()?.name != target,
           switchInput(to: target) {
            logger.info("Switched to '\(target, privacy: .public)' after a device change")
        }
    }

    func handleDefaultOutputChanged() {
        currentOutput = audio.currentOutputDevice()?.name ?? ""
    }

    /// The device MicGuard keeps as the input: the preferred device when it is
    /// in `devices`, otherwise the fallback device when that is. Nil when
    /// neither is.
    func protectedDevice(among devices: [AudioDevice]) -> String? {
        [preferredDevice, fallbackDevice].first { name in
            !name.isEmpty && devices.contains { $0.name == name }
        }
    }

    func handleDefaultInputChanged() {
        guard let newDefault = audio.currentInputDevice() else { return }
        if let pending = pendingSwitch,
           newDefault.name == pending.name
            || CFAbsoluteTimeGetCurrent() - pending.requestedAt >= Self.pendingSwitchTimeout {
            pendingSwitch = nil
        }
        guard newDefault.name != currentDevice else {
            // Same name under a new ID: the device was reconnected or recreated
            if followCurrentDevice() { debouncedBroadcastStatus() }
            return
        }

        let oldDevice = currentDevice
        let isKnown = previousDeviceIDs.contains(newDefault.id)
        logger.debug("DEFAULT_INPUT_CHANGED: '\(oldDevice, privacy: .public)' → '\(newDefault.name, privacy: .public)' [id=\(newDefault.id, privacy: .public), known=\(isKnown, privacy: .public)]")

        // If the previous device has left the list, macOS is falling back after
        // a disconnect and reported it before DEVICE_LIST_CHANGED. Treat it as
        // that list change, so the fallback isn't saved as the user's choice.
        if !oldDevice.isEmpty,
           !audio.listInputDevices().contains(where: { $0.name == oldDevice }) {
            handleDeviceListChanged()
            return
        }

        guard mode == "auto" else {
            // Manual mode: any switch away from the connected protected device is reverted.
            _ = readPreference()
            if let target = protectedDevice(among: audio.listInputDevices()),
               newDefault.name != target {
                logger.info("Manual mode: reverting to '\(target, privacy: .public)' (was '\(newDefault.name, privacy: .public)')")
                if switchInput(to: target) { return }
            }
            currentDevice = newDefault.name
            return
        }

        // Core decision: is this device new (just connected) or known (already present)?
        let isNew = !previousDeviceIDs.contains(newDefault.id)
        previousDeviceIDs.insert(newDefault.id)
        if isNew {
            inputDevices = audio.listInputDevices()
            previousDeviceIDs = Set(inputDevices.map(\.id))
        }

        let isSettled = CFAbsoluteTimeGetCurrent() - lastDeviceListChange >= settleSeconds

        let userSwitch = isSettled && !isNew
        if userSwitch && pendingSwitch == nil {
            // Known device, devices settled, and no switch of MicGuard's own
            // still pending - user switch via System Settings.
            // While the preferred device is offline, the choice replaces the
            // fallback, so the preferred device still wins when it reconnects.
            let preferredOffline = !preferredDevice.isEmpty
                && !audio.listInputDevices().contains { $0.name == preferredDevice }
            let hasFallback = !fallbackDevice.isEmpty && fallbackDevice != preferredDevice
            if preferredOffline && hasFallback {
                logger.info("User-initiated switch to '\(newDefault.name, privacy: .public)' while preferred is offline - saving as fallback")
                fallbackDevice = newDefault.name
            } else {
                logger.info("User-initiated switch to '\(newDefault.name, privacy: .public)' - saving as preferred")
                preferredDevice = newDefault.name
            }
            currentDevice = newDefault.name
        } else {
            // New device OR within settle period - protect preferred, or the
            // fallback while preferred is offline
            let preferred = readPreference()
            let target = protectedDevice(among: audio.listInputDevices())
            if target == newDefault.name || preferred.isEmpty {
                logger.debug("Protected device '\(newDefault.name, privacy: .public)' became the default")
                currentDevice = newDefault.name
            } else {
                let protected = target ?? preferred
                if isNew {
                    logger.info("Protecting '\(protected, privacy: .public)' - reverting from '\(newDefault.name, privacy: .public)' (new device)")
                } else {
                    let settleLeft = settleSeconds - (CFAbsoluteTimeGetCurrent() - lastDeviceListChange)
                    logger.info("Protecting '\(protected, privacy: .public)' - reverting from '\(newDefault.name, privacy: .public)' (settle: \(settleLeft, format: .fixed(precision: 1), privacy: .public)s left)")
                }
                revertHijack()
                // Extend settle period - a revert means devices aren't stable
                // yet. A callback that only predates MicGuard's own switch
                // says nothing about device stability, so it doesn't extend it.
                if !userSwitch {
                    lastDeviceListChange = CFAbsoluteTimeGetCurrent()
                }
            }
        }
    }

    /// Enforce the protected device on startup (both auto and manual modes).
    func enforcePreferredOnStartup() {
        guard let target = protectedDevice(among: inputDevices),
              currentDevice != target else { return }
        if switchInput(to: target) {
            logger.info("Startup: enforced '\(target, privacy: .public)'")
        }
    }

    /// Enforce the protected device in manual mode. Returns true if device was changed.
    @discardableResult
    func enforceManual() -> Bool {
        let preferred = readPreference()
        guard !preferred.isEmpty, let current = audio.currentInputDevice() else { return false }
        guard let target = protectedDevice(among: audio.listInputDevices()) else {
            logger.info("No protected device connected - staying on '\(current.name, privacy: .public)'")
            return false
        }
        guard current.name != target else { return false }
        logger.info("Manual mode: enforcing '\(target, privacy: .public)' (was '\(current.name, privacy: .public)')")
        return switchInput(to: target)
    }

    /// Revert to the protected device after a new device took over.
    func revertHijack() {
        _ = readPreference()
        if let target = protectedDevice(among: audio.listInputDevices()),
           switchInput(to: target) {
            logger.info("Reverted to '\(target, privacy: .public)'")
            return
        }
        if let device = audio.currentInputDevice() {
            logger.info("Staying on '\(device.name, privacy: .public)'")
            currentDevice = device.name
        }
    }

    // MARK: - Status Broadcast

    /// One-way telemetry for personal integrations (e.g. SketchyBar): posts
    /// the current device name and its muted state. Muted means volume 0 or
    /// the hardware mute flag - state is read fresh on every post, never stored.
    func broadcastStatus() {
        statusDebounceWork?.cancel()
        var muted = false
        if let id = currentDeviceID {
            muted = audio.isInputMuted(for: id) == true || audio.inputVolume(for: id) == 0
        }
        logger.debug("broadcastStatus: device='\(self.currentDevice, privacy: .public)' muted=\(muted, privacy: .public)")
        postStatus(["device": currentDevice, "muted": muted ? "true" : "false"])
    }

    public static func postDistributedStatus(_ userInfo: [String: String]) {
        DistributedNotificationCenter.default().postNotificationName(
            MicGuardNotification.statusChanged,
            object: nil,
            userInfo: userInfo,
            deliverImmediately: true
        )
    }

    /// CoreAudio fires bursts of callbacks per event; coalesce them.
    private func debouncedBroadcastStatus() {
        statusDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.broadcastStatus()
            }
        }
        statusDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    // MARK: - Volume/Mute Listeners

    /// Points the volume and mute listeners at the device behind
    /// `currentDevice`, so mute changes made elsewhere (System Settings,
    /// hardware buttons) show up in the status broadcast. The live default
    /// wins when its name matches, which follows a device that came back
    /// under a new ID. Otherwise the name is looked up in the device list,
    /// which covers a switch CoreAudio hasn't applied yet. Returns true if
    /// the device changed.
    @discardableResult
    private func followCurrentDevice() -> Bool {
        var id: AudioDeviceID?
        if !currentDevice.isEmpty {
            if let live = audio.currentInputDevice(), live.name == currentDevice {
                id = live.id
            } else {
                id = audio.listInputDevices().first { $0.name == currentDevice }?.id
            }
        }
        guard id != currentDeviceID else { return false }

        levelObservation?.cancel()
        levelObservation = nil
        currentDeviceID = id
        if let id {
            levelObservation = audio.observeLevel(of: id) { [weak self] in
                self?.debouncedBroadcastStatus()
            }
        }
        return true
    }
}
