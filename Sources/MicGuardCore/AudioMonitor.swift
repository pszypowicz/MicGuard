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
    /// UID saved with `preferredDevice`, which picks between devices that
    /// share that name. Empty when unknown, and persisted across launches.
    public var preferredDeviceUID: String {
        didSet { prefs.preferredDeviceUID = preferredDeviceUID }
    }
    /// The input device MicGuard protects while the preferred device is
    /// disconnected; empty when there is none. Persisted across launches.
    public var fallbackDevice: String {
        didSet { prefs.fallbackDevice = fallbackDevice }
    }
    /// UID saved with `fallbackDevice`, which picks between devices that
    /// share that name. Empty when unknown, and persisted across launches.
    public var fallbackDeviceUID: String {
        didSet { prefs.fallbackDeviceUID = fallbackDeviceUID }
    }
    /// Name of the current input device; empty when there is none.
    public var currentDevice: String = "" {
        didSet {
            guard currentDevice != oldValue else { return }
            followCurrentDevice()
            debouncedBroadcastStatus()
        }
    }
    /// UID of the current input device, empty when there is none or the
    /// device has no UID. `setCurrent(_:)` sets it together with `currentDevice`.
    var currentUID: String = ""
    public var inputDevices: [AudioDevice] = [] {
        didSet { followDeviceNames() }
    }
    /// Name of the current output device; empty when there is none. Shown in
    /// Settings, and independent of input switching.
    public var currentOutput: String = ""

    /// Whether a fallback device is saved that differs from the preferred
    /// device. A fallback saved as the same device has no effect. The two
    /// slots hold the same device when their names match and either UID is
    /// empty or the UIDs match, because a saved UID counts only together
    /// with its name.
    public var hasFallback: Bool {
        guard !fallbackDevice.isEmpty else { return false }
        guard fallbackDevice == preferredDevice else { return true }
        return !fallbackDeviceUID.isEmpty && !preferredDeviceUID.isEmpty
            && fallbackDeviceUID != preferredDeviceUID
    }

    var previousDeviceIDs: Set<AudioDeviceID> = []
    /// Start of the settle period: the last device list change, or the last
    /// revert MicGuard made.
    var lastDeviceListChange: CFAbsoluteTime = 0
    /// A switch MicGuard requested that CoreAudio had not applied when the
    /// request returned.
    var pendingSwitch: (device: AudioDevice, requestedAt: CFAbsoluteTime)?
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
    @ObservationIgnored private var levelObservation: (any DeviceObservation)?
    /// The device behind `currentOutput`.
    @ObservationIgnored private var currentOutputID: AudioDeviceID?
    /// Name listeners on the input devices and the current output, one per device.
    @ObservationIgnored private var nameObservations: [AudioDeviceID: any DeviceObservation] = [:]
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
        self.preferredDeviceUID = prefs.preferredDeviceUID
        self.fallbackDevice = prefs.fallbackDevice
        self.fallbackDeviceUID = prefs.fallbackDeviceUID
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
        refreshSavedDevices(among: inputDevices)
        if let device = audio.currentInputDevice() {
            setCurrent(device)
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
            savePreferred(current)
            logger.info("Initialized preference: \(current.name, privacy: .public) [id=\(current.id, privacy: .public)]")
            return current.name
        }
        return ""
    }

    /// Saves the preferred device and switches to it, or to the fallback
    /// device while the preferred one is offline.
    public func setPreferredDevice(_ device: AudioDevice) {
        savePreferred(device)
        logger.info("Preferred device set to '\(device.name, privacy: .public)' [id=\(device.id, privacy: .public)]")
        guard let target = protectedDevice(among: audio.listInputDevices()) else {
            logger.info("Neither the preferred nor the fallback device is connected")
            return
        }
        switchInput(to: target)
    }

    /// Saves the fallback device, or clears it when `device` is nil, and
    /// switches to it if the preferred device is offline.
    public func setFallbackDevice(_ device: AudioDevice?) {
        saveFallback(device)
        if let device {
            logger.info("Fallback device set to '\(device.name, privacy: .public)' [id=\(device.id, privacy: .public)]")
        } else {
            logger.info("Fallback device cleared")
        }
        let devices = audio.listInputDevices()
        guard device != nil, let target = protectedDevice(among: devices),
              target == resolveFallback(among: devices),
              !isCurrentInput(target) || pendingSwitch != nil else { return }
        switchInput(to: target)
    }

    /// The connected device the preferred device resolves to; nil while it
    /// is offline.
    public func connectedPreferred() -> AudioDevice? {
        resolvePreferred(among: inputDevices)
    }

    /// The connected device the fallback device resolves to; nil while it
    /// is offline or not set.
    public func connectedFallback() -> AudioDevice? {
        resolveFallback(among: inputDevices)
    }

    /// Switches the input. CoreAudio can apply the switch after this
    /// returns, so an unapplied switch is recorded in `pendingSwitch`, and it
    /// replaces any earlier record for another device. Until it lands, a callback that still
    /// reports the previous device is reverted instead of saved as the
    /// user's choice.
    @discardableResult
    private func switchInput(to device: AudioDevice) -> Bool {
        guard audio.setInputDevice(id: device.id) else {
            logger.error("Failed to set input device to '\(device.name, privacy: .public)' [id=\(device.id, privacy: .public)]")
            return false
        }
        // A retry of the same device keeps the first deadline, so repeated
        // reverts can't hold off the timeout.
        let isRetry = pendingSwitch.map { Self.isSame($0.device, as: device) } ?? false
        if isCurrentInput(device) {
            pendingSwitch = nil
        } else if !isRetry {
            pendingSwitch = (device, CFAbsoluteTimeGetCurrent())
        }
        setCurrent(device)
        return true
    }

    public func setMode(_ newMode: String) {
        mode = newMode
        if newMode == "manual" {
            enforceManual()
        }
    }

    // MARK: - Device Identity

    /// Whether `device` is the device saved as `name` and `uid`: equal UIDs
    /// when both are non-empty, else equal names.
    static func isSame(_ device: AudioDevice, name: String, uid: String) -> Bool {
        if !device.uid.isEmpty && !uid.isEmpty { return device.uid == uid }
        return device.name == name
    }

    private static func isSame(_ device: AudioDevice, as other: AudioDevice) -> Bool {
        isSame(device, name: other.name, uid: other.uid)
    }

    /// Whether the default input is `device`.
    private func isCurrentInput(_ device: AudioDevice) -> Bool {
        guard let live = audio.currentInputDevice() else { return false }
        return Self.isSame(live, as: device)
    }

    /// The device in `devices` that the preferred device resolves to.
    func resolvePreferred(among devices: [AudioDevice]) -> AudioDevice? {
        resolve(name: preferredDevice, uid: preferredDeviceUID, otherUID: fallbackDeviceUID, among: devices)
    }

    /// The device in `devices` that the fallback device resolves to.
    func resolveFallback(among devices: [AudioDevice]) -> AudioDevice? {
        resolve(name: fallbackDevice, uid: fallbackDeviceUID, otherUID: preferredDeviceUID, among: devices)
    }

    /// Resolves a saved device. The device with the saved UID and name wins.
    /// Otherwise a device with the saved name stands in, unless the other
    /// slot holds its UID. With a UID saved, it stands in only when it is the
    /// single such device. Without one, the current device is picked, or
    /// else the first.
    private func resolve(name: String, uid: String, otherUID: String, among devices: [AudioDevice]) -> AudioDevice? {
        guard !name.isEmpty else { return nil }
        if !uid.isEmpty, let saved = devices.first(where: { $0.uid == uid && $0.name == name }) {
            return saved
        }
        let candidates = devices.filter { $0.name == name && (otherUID.isEmpty || $0.uid != otherUID) }
        if !uid.isEmpty { return candidates.count == 1 ? candidates[0] : nil }
        return candidates.first { Self.isSame($0, name: currentDevice, uid: currentUID) } ?? candidates.first
    }

    /// Keeps the saved UIDs in step with the saved names, per slot. An empty
    /// name clears the UID, and so does a connected device with that UID
    /// under another name. An empty UID is filled in when exactly one device
    /// in `devices` has the saved name and a UID that the other slot doesn't hold.
    func refreshSavedDevices(among devices: [AudioDevice]) {
        let preferredUID = refreshedUID(
            slot: "preferred", name: preferredDevice, uid: preferredDeviceUID,
            otherUID: fallbackDeviceUID, among: devices
        )
        if preferredUID != preferredDeviceUID { preferredDeviceUID = preferredUID }
        let fallbackUID = refreshedUID(
            slot: "fallback", name: fallbackDevice, uid: fallbackDeviceUID,
            otherUID: preferredDeviceUID, among: devices
        )
        if fallbackUID != fallbackDeviceUID { fallbackDeviceUID = fallbackUID }
    }

    private func refreshedUID(
        slot: String, name: String, uid: String, otherUID: String, among devices: [AudioDevice]
    ) -> String {
        guard !name.isEmpty else { return "" }
        var uid = uid
        if !uid.isEmpty, let owner = devices.first(where: { $0.uid == uid }),
           !devices.contains(where: { $0.uid == uid && $0.name == name }) {
            logger.info("Dropped the UID saved with the \(slot, privacy: .public) device '\(name, privacy: .public)' - it belongs to '\(owner.name, privacy: .public)' [id=\(owner.id, privacy: .public)]")
            uid = ""
        }
        if uid.isEmpty {
            let named = devices.filter { $0.name == name }
            if named.count == 1, !named[0].uid.isEmpty, named[0].uid != otherUID {
                logger.info("Saved the UID of the \(slot, privacy: .public) device '\(name, privacy: .public)' [id=\(named[0].id, privacy: .public)]")
                uid = named[0].uid
            }
        }
        return uid
    }

    private func savePreferred(_ device: AudioDevice) {
        preferredDevice = device.name
        preferredDeviceUID = device.uid
    }

    private func saveFallback(_ device: AudioDevice?) {
        fallbackDevice = device?.name ?? ""
        fallbackDeviceUID = device?.uid ?? ""
    }

    /// Records `device` as the current input, or no input when nil. A device
    /// reported without a UID keeps `currentUID` when it has the ID and name
    /// of the device the level listeners watch, because a UID read can fail.
    /// A new name goes through `currentDevice`'s observer. Under the same
    /// name, a new UID or ID moves the level listeners and schedules a
    /// broadcast here.
    private func setCurrent(_ device: AudioDevice?) {
        var uid = device?.uid ?? ""
        if let device, uid.isEmpty, device.id == currentDeviceID,
           Self.isSame(device, name: currentDevice, uid: currentUID) {
            uid = currentUID
        }
        if currentUID != uid { currentUID = uid }
        let name = device?.name ?? ""
        if currentDevice != name {
            currentDevice = name
        } else if followCurrentDevice() {
            debouncedBroadcastStatus()
        }
    }

    /// The device in `devices` that `currentDevice` and `currentUID` stand
    /// for. With `currentUID` known, the device with that UID wins. With it
    /// empty, several devices can match by name, and the live default wins.
    private func listedCurrentDevice(among devices: [AudioDevice]) -> AudioDevice? {
        let matches = devices.filter { Self.isSame($0, name: currentDevice, uid: currentUID) }
        if !currentUID.isEmpty {
            return matches.first { $0.uid == currentUID } ?? matches.first
        }
        let liveID = audio.currentInputDevice()?.id
        return matches.first { $0.id == liveID } ?? matches.first
    }

    // MARK: - Device Change Detection

    func handleDeviceListChanged() {
        lastDeviceListChange = CFAbsoluteTimeGetCurrent()
        refreshDeviceList()
    }

    /// Takes in the device list: the known devices, the saved UIDs, the
    /// current device, and a switch to the protected device when one just
    /// connected or the current device left. Device list changes and renames
    /// both run it, and only a device list change starts a settle period.
    private func refreshDeviceList() {
        let newDevices = audio.listInputDevices()
        let newIDs = Set(newDevices.map(\.id))
        let addedIDs = newIDs.subtracting(previousDeviceIDs)
        let addedNames = addedIDs.compactMap { id in newDevices.first { $0.id == id }?.name }
        let removedIDs = previousDeviceIDs.subtracting(newIDs)

        if !addedNames.isEmpty || !removedIDs.isEmpty {
            logger.debug("DEVICE_LIST_CHANGED: added=\(addedNames, privacy: .public) removed=\(removedIDs.sorted().map { String($0) }, privacy: .public)")
        } else {
            logger.debug("DEVICE_LIST_CHANGED: no additions or removals")
        }

        if let pending = pendingSwitch, !newDevices.contains(where: { Self.isSame($0, as: pending.device) }) {
            pendingSwitch = nil
        }

        // Listed devices count as known from here on. A takeover within
        // settleSeconds of this change is still reverted as system noise, and
        // a later switch to one of them is the user's choice.
        previousDeviceIDs = newIDs
        inputDevices = newDevices
        refreshSavedDevices(among: newDevices)

        let listedCurrent = listedCurrentDevice(among: newDevices)
        let currentLeft = listedCurrent == nil
        if let listedCurrent {
            // The current device stays, possibly under a new ID or name, or
            // with a UID that couldn't be read before. Taking it from the
            // list keeps a switch CoreAudio hasn't applied yet as current.
            setCurrent(listedCurrent)
        } else if let device = audio.currentInputDevice() {
            if !currentDevice.isEmpty {
                logger.info("Current device '\(self.currentDevice, privacy: .public)' disconnected - falling back to '\(device.name, privacy: .public)'")
            } else if preferredDevice.isEmpty {
                // We launched without an input. Once this device is current,
                // a default input callback for it won't initialize the preference.
                savePreferred(device)
            }
            previousDeviceIDs.insert(device.id)
            setCurrent(device)
        } else if !currentDevice.isEmpty {
            logger.info("Current device '\(self.currentDevice, privacy: .public)' disconnected - no input device left")
            setCurrent(nil)
        }

        // The protected device just connected while macOS kept another
        // default, so no DEFAULT_INPUT_CHANGED follows. Or the current device
        // left with the preferred one offline, and the device macOS picked
        // was accepted above. Either way, nothing else switches to the
        // protected device.
        if let target = protectedDevice(among: newDevices),
           addedIDs.contains(target.id)
            || (currentLeft && resolvePreferred(among: newDevices)?.id != target.id),
           !isCurrentInput(target),
           switchInput(to: target) {
            logger.info("Switched to '\(target.name, privacy: .public)' [id=\(target.id, privacy: .public)] after a device change")
        }
    }

    func handleDefaultOutputChanged() {
        let output = audio.currentOutputDevice()
        currentOutput = output?.name ?? ""
        if currentOutputID != output?.id {
            currentOutputID = output?.id
            followDeviceNames()
        }
    }

    /// The device MicGuard keeps as the input: the device in `devices` that
    /// the preferred device resolves to, otherwise the one the fallback
    /// device resolves to. Nil when neither resolves.
    func protectedDevice(among devices: [AudioDevice]) -> AudioDevice? {
        resolvePreferred(among: devices) ?? resolveFallback(among: devices)
    }

    func handleDefaultInputChanged() {
        guard let newDefault = audio.currentInputDevice() else { return }
        var ownSwitchLanded = false
        if let pending = pendingSwitch {
            if Self.isSame(newDefault, as: pending.device) {
                ownSwitchLanded = true
                pendingSwitch = nil
            } else if CFAbsoluteTimeGetCurrent() - pending.requestedAt >= Self.pendingSwitchTimeout {
                pendingSwitch = nil
            }
        }
        guard !Self.isSame(newDefault, name: currentDevice, uid: currentUID) else {
            // The same device, possibly reconnected or recreated under a new
            // ID, renamed, or with a UID that couldn't be read before
            setCurrent(newDefault)
            return
        }

        let oldDevice = currentDevice
        let oldUID = currentUID
        let isKnown = previousDeviceIDs.contains(newDefault.id)
        logger.debug("DEFAULT_INPUT_CHANGED: '\(oldDevice, privacy: .public)' → '\(newDefault.name, privacy: .public)' [id=\(newDefault.id, privacy: .public), known=\(isKnown, privacy: .public)]")

        // If the previous device has left the list, macOS is falling back after
        // a disconnect and reported it before DEVICE_LIST_CHANGED. Treat it as
        // that list change, so the fallback isn't saved as the user's choice.
        if !oldDevice.isEmpty,
           !audio.listInputDevices().contains(where: { Self.isSame($0, name: oldDevice, uid: oldUID) }) {
            handleDeviceListChanged()
            return
        }

        guard mode == "auto" else {
            // Manual mode: any switch away from the connected protected device is reverted.
            _ = readPreference()
            if let target = protectedDevice(among: audio.listInputDevices()),
               !Self.isSame(newDefault, as: target) {
                logger.info("Manual mode: reverting to '\(target.name, privacy: .public)' [id=\(target.id, privacy: .public)] (was '\(newDefault.name, privacy: .public)')")
                if switchInput(to: target) { return }
            }
            setCurrent(newDefault)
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
        if userSwitch && pendingSwitch == nil && !ownSwitchLanded {
            // Known device, devices settled, and no switch of MicGuard's own
            // pending or just landed - user switch via System Settings.
            // While the preferred device is offline, the choice replaces the
            // fallback, so the preferred device still wins when it reconnects.
            let preferredOffline = !preferredDevice.isEmpty
                && resolvePreferred(among: audio.listInputDevices()) == nil
            if preferredOffline && hasFallback {
                logger.info("User-initiated switch to '\(newDefault.name, privacy: .public)' [id=\(newDefault.id, privacy: .public)] while preferred is offline - saving as fallback")
                saveFallback(newDefault)
            } else {
                logger.info("User-initiated switch to '\(newDefault.name, privacy: .public)' [id=\(newDefault.id, privacy: .public)] - saving as preferred")
                savePreferred(newDefault)
            }
            setCurrent(newDefault)
        } else {
            // New device OR within settle period - protect preferred, or the
            // fallback while preferred is offline
            let preferred = readPreference()
            let target = protectedDevice(among: audio.listInputDevices())
            if target.map({ Self.isSame(newDefault, as: $0) }) == true || preferred.isEmpty {
                logger.debug("Protected device '\(newDefault.name, privacy: .public)' became the default")
                setCurrent(newDefault)
            } else {
                let protected = target?.name ?? preferred
                if isNew {
                    logger.info("Protecting '\(protected, privacy: .public)' - reverting from '\(newDefault.name, privacy: .public)' (new device)")
                } else {
                    let settleLeft = settleSeconds - (CFAbsoluteTimeGetCurrent() - lastDeviceListChange)
                    logger.info("Protecting '\(protected, privacy: .public)' - reverting from '\(newDefault.name, privacy: .public)' (settle: \(settleLeft, format: .fixed(precision: 1), privacy: .public)s left)")
                }
                revertHijack()
                // Extend settle period - a revert means devices aren't stable
                // yet. A callback that only predates or confirms MicGuard's own
                // switch says nothing about device stability, so it doesn't extend it.
                if !userSwitch {
                    lastDeviceListChange = CFAbsoluteTimeGetCurrent()
                }
            }
        }
    }

    /// Enforce the protected device on startup (both auto and manual modes).
    func enforcePreferredOnStartup() {
        guard let target = protectedDevice(among: inputDevices),
              !Self.isSame(target, name: currentDevice, uid: currentUID) else { return }
        if switchInput(to: target) {
            logger.info("Startup: enforced '\(target.name, privacy: .public)' [id=\(target.id, privacy: .public)]")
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
        guard !Self.isSame(current, as: target) else { return false }
        logger.info("Manual mode: enforcing '\(target.name, privacy: .public)' [id=\(target.id, privacy: .public)] (was '\(current.name, privacy: .public)')")
        return switchInput(to: target)
    }

    /// Revert to the protected device after a new device took over.
    func revertHijack() {
        _ = readPreference()
        if let target = protectedDevice(among: audio.listInputDevices()),
           switchInput(to: target) {
            logger.info("Reverted to '\(target.name, privacy: .public)' [id=\(target.id, privacy: .public)]")
            return
        }
        if let device = audio.currentInputDevice() {
            logger.info("Staying on '\(device.name, privacy: .public)'")
            setCurrent(device)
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

    // MARK: - Device Names

    /// Points the name listeners at the input devices and the current
    /// output. A rename changes neither the default devices nor the device
    /// list, so without these listeners Settings keeps the old name.
    private func followDeviceNames() {
        var ids = Set(inputDevices.map(\.id))
        if let currentOutputID { ids.insert(currentOutputID) }
        for (id, observation) in nameObservations where !ids.contains(id) {
            observation.cancel()
            nameObservations[id] = nil
        }
        for id in ids where nameObservations[id] == nil {
            nameObservations[id] = audio.observeName(of: id) { [weak self] in
                self?.handleNameChanged(of: id)
            }
        }
    }

    /// Takes in the rename of an input device like a device list change, so
    /// the renamed device follows the same rules, but starts no settle
    /// period. A saved device no longer matches it until it is picked again.
    /// A pending switch to the device stays pending under the new name. A
    /// name that can't be read changes nothing, because a device that leaves
    /// also changes the device list.
    func handleNameChanged(of id: AudioDeviceID) {
        if let listed = inputDevices.first(where: { $0.id == id }),
           let name = audio.listInputDevices().first(where: { $0.id == id })?.name,
           name != listed.name {
            logger.info("Input device '\(listed.name, privacy: .public)' [id=\(id, privacy: .public)] renamed to '\(name, privacy: .public)'")
            if pendingSwitch?.device.id == id {
                pendingSwitch?.device.name = name
            }
            refreshDeviceList()
        }
        if id == currentOutputID, let output = audio.currentOutputDevice(), output.id == id {
            currentOutput = output.name
        }
    }

    // MARK: - Volume/Mute Listeners

    /// Points the volume and mute listeners at the device behind
    /// `currentDevice` and `currentUID`, so mute changes made elsewhere
    /// (System Settings, hardware buttons) show up in the status broadcast.
    /// The live default wins when it is the same device, which follows a
    /// device that came back under a new ID. Otherwise the device is looked
    /// up in the device list, which covers a switch CoreAudio hasn't applied
    /// yet. Returns true if the device changed.
    @discardableResult
    private func followCurrentDevice() -> Bool {
        var id: AudioDeviceID?
        if !currentDevice.isEmpty {
            if let live = audio.currentInputDevice(), Self.isSame(live, name: currentDevice, uid: currentUID) {
                id = live.id
            } else {
                id = audio.listInputDevices().first { Self.isSame($0, name: currentDevice, uid: currentUID) }?.id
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
