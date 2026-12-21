import CoreAudio
import Testing

@testable import MicGuardCore

/// Devices that share a name are told apart by their UIDs (#18).
@Suite("Device Identity")
struct DeviceIdentityTests {

    // MARK: - Saving and switching

    @Test("Picking the other twin in Settings → saves its UID and switches to it")
    func setPreferredSavesUIDAndSwitchesToThatTwin() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: twinA,
            devices: [twinA, twinB]
        )

        monitor.setPreferredDevice(twinB)

        #expect(mockAudio.setInputDeviceIDs == [twinB.id])
        #expect(prefs.preferredDevice == twinB.name)
        #expect(prefs.preferredDeviceUID == twinB.uid)
        #expect(monitor.currentUID == twinB.uid)
    }

    @Test("Auto mode, user switches to the other twin after settle → saved as preferred")
    func autoLearnsSwitchBetweenTwins() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: twinA,
            devices: [twinA, twinB]
        )
        monitor.lastDeviceListChange = 0

        mockAudio.currentDefault = twinB
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDeviceUID == twinB.uid)
        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(mockAudio.observedDeviceIDs == [twinB.id])
    }

    @Test("User switches to a muted twin → the broadcast reports the new twin's mute state")
    func switchBetweenTwinsReportsNewMuteState() {
        let status = StatusRecorder()
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: twinA,
            devices: [twinA, twinB],
            status: status
        )
        monitor.lastDeviceListChange = 0
        mockAudio.muted[twinB.id] = true

        mockAudio.currentDefault = twinB
        monitor.handleDefaultInputChanged()
        monitor.broadcastStatus()

        #expect(status.posts.last == ["device": twinB.name, "muted": "true"])
        #expect(mockAudio.observedDeviceIDs == [twinB.id])
    }

    @Test("Manual mode, the other twin takes over → reverted")
    func manualRevertsTwinTakeover() {
        let (monitor, mockAudio, _) = makeMonitor(
            mode: "manual",
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: twinA,
            devices: [twinA, twinB]
        )

        mockAudio.currentDefault = twinB
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceIDs == [twinA.id])
    }

    @Test("A twin of the preferred device connects and takes over → reverted")
    func newTwinConnectingIsReverted() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: twinA,
            devices: [twinA]
        )

        mockAudio.devices = [twinA, twinB]
        mockAudio.currentDefault = twinB
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceIDs == [twinA.id])
        #expect(prefs.preferredDeviceUID == twinA.uid)
    }

    // MARK: - Resolving a saved device

    @Test("Saved twin away, the other twin connected → the other twin stands in")
    func twinStandsInWhenSavedTwinIsAway() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            fallback: macbook.name,
            fallbackUID: macbook.uid,
            current: macbook,
            devices: [macbook, twinB]
        )

        #expect(monitor.protectedDevice(among: mockAudio.devices) == twinB)
    }

    @Test("Twin saved as fallback while the preferred twin is away → not taken for the preferred device")
    func twinSavedAsFallbackIsNotTakenForPreferred() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            fallback: twinB.name,
            fallbackUID: twinB.uid,
            current: twinB,
            devices: [macbook, twinB]
        )
        monitor.lastDeviceListChange = 0

        mockAudio.currentDefault = macbook
        monitor.handleDefaultInputChanged()

        #expect(prefs.fallbackDeviceUID == macbook.uid)
        #expect(prefs.preferredDeviceUID == twinA.uid)
    }

    @Test("Saved UID absent, two devices with the saved name → preferred counts as offline")
    func savedUIDAbsentWithTwoNamesakesCountsAsOffline() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinA.name,
            preferredUID: "twin-c",
            current: macbook,
            devices: [macbook, twinA, twinB]
        )

        #expect(monitor.protectedDevice(among: mockAudio.devices) == nil)
    }

    @Test("Name saved without a UID, two twins connected → the current twin, and no UID is guessed")
    func legacyNameKeepsCurrentTwin() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: twinA.name,
            preferredUID: "",
            current: twinB,
            devices: [twinA, twinB]
        )

        #expect(monitor.protectedDevice(among: mockAudio.devices) == twinB)

        monitor.handleDeviceListChanged()

        #expect(prefs.preferredDeviceUID == "")
    }

    @Test("Name saved without a UID, one device with that name → its UID is saved")
    func legacyNameGetsUIDWhenUnique() {
        let (monitor, _, prefs) = makeMonitor(
            preferred: usbMic.name,
            preferredUID: "",
            current: macbook,
            devices: [macbook, usbMic]
        )

        monitor.handleDeviceListChanged()

        #expect(prefs.preferredDeviceUID == usbMic.uid)
    }

    @Test("Name edited with defaults write, old UID left behind → the name wins and the UID follows it")
    func editedNameDropsStaleUID() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: usbMic.name,
            preferredUID: macbook.uid,
            current: macbook,
            devices: [macbook, usbMic]
        )

        #expect(monitor.protectedDevice(among: mockAudio.devices) == usbMic)

        monitor.handleDeviceListChanged()

        #expect(prefs.preferredDeviceUID == usbMic.uid)
    }

    @Test("Saved UID connected under another name → preferred counts as offline, name kept")
    func uidCountsOnlyWithSavedName() {
        let renamed = AudioDevice(id: 4, uid: airpods.uid, name: "Renamed AirPods")
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: airpods.name,
            preferredUID: airpods.uid,
            current: macbook,
            devices: [macbook, renamed]
        )

        #expect(monitor.protectedDevice(among: mockAudio.devices) == nil)
        #expect(prefs.preferredDevice == airpods.name)
    }

    @Test("Twins saved as preferred and fallback → each slot resolves to its own twin")
    func connectedSlotsResolveToTheirTwins() {
        let (monitor, _, _) = makeMonitor(
            preferred: twinB.name,
            preferredUID: twinB.uid,
            fallback: twinA.name,
            fallbackUID: twinA.uid,
            current: twinB,
            devices: [twinA, twinB]
        )

        #expect(monitor.connectedPreferred() == twinB)
        #expect(monitor.connectedFallback() == twinA)
    }

    // MARK: - Refreshing saved UIDs

    @Test("Name saved without a UID, the only namesake is saved as the other slot → no UID is taken from it")
    func refreshSkipsUIDOfOtherSlot() {
        let (monitor, _, prefs) = makeMonitor(
            preferred: twinA.name,
            preferredUID: "",
            fallback: twinB.name,
            fallbackUID: twinB.uid,
            current: twinB,
            devices: [macbook, twinB]
        )

        monitor.handleDeviceListChanged()

        #expect(prefs.preferredDeviceUID == "")
        #expect(prefs.fallbackDeviceUID == twinB.uid)
    }

    @Test("Fallback saved without a UID, the only namesake is the preferred device → no UID is taken from it")
    func refreshSkipsPreferredUIDForFallback() {
        let (monitor, _, prefs) = makeMonitor(
            preferred: twinB.name,
            preferredUID: twinB.uid,
            fallback: twinB.name,
            fallbackUID: "",
            current: twinB,
            devices: [macbook, twinB]
        )

        monitor.handleDeviceListChanged()

        #expect(prefs.fallbackDeviceUID == "")
        #expect(prefs.preferredDeviceUID == twinB.uid)
    }

    @Test("Name emptied with defaults write, UID left behind → the UID is cleared")
    func refreshClearsUIDOfEmptyName() {
        let (monitor, _, prefs) = makeMonitor(
            preferred: "",
            preferredUID: "stale-preferred",
            fallback: "",
            fallbackUID: "stale-fallback",
            devices: [macbook]
        )

        monitor.handleDeviceListChanged()

        #expect(prefs.preferredDeviceUID == "")
        #expect(prefs.fallbackDeviceUID == "")
    }

    // MARK: - Switch tracking

    @Test("Switch to one twin not applied yet, callback reports the other twin → still pending and retried")
    func pendingSwitchNotConfirmedByTwin() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinB.name,
            preferredUID: twinB.uid,
            current: twinB,
            devices: [twinA, twinB]
        )
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setPreferredDevice(twinA)
        monitor.handleDefaultInputChanged()

        #expect(monitor.pendingSwitch?.device == twinA)
        #expect(mockAudio.setInputDeviceIDs == [twinA.id, twinA.id])
    }

    @Test("Switch to one twin not applied yet, that twin disconnects while the other stays → no longer pending")
    func pendingTwinRemovedWhileNamesakeStays() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinB.name,
            preferredUID: twinB.uid,
            current: twinB,
            devices: [twinA, twinB, macbook]
        )
        mockAudio.setInputDeviceAppliesImmediately = false
        monitor.setPreferredDevice(twinA)
        #expect(monitor.pendingSwitch?.device == twinA)

        mockAudio.devices = [twinB, macbook]
        monitor.handleDeviceListChanged()

        #expect(monitor.pendingSwitch == nil)
    }

    @Test("Current twin disconnects while the other twin stays → accepts the device macOS picked")
    func currentTwinLeavingIsADisconnect() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            fallback: macbook.name,
            fallbackUID: macbook.uid,
            current: twinA,
            devices: [twinA, twinB, macbook]
        )

        mockAudio.devices = [twinB, macbook]
        mockAudio.currentDefault = macbook
        monitor.handleDeviceListChanged()

        #expect(monitor.currentDevice == macbook.name)
        #expect(monitor.currentUID == macbook.uid)
        #expect(mockAudio.setInputDeviceCalls.isEmpty)
    }

    // MARK: - Current device

    @Test("Current device renamed, default input callback → the new name is current and broadcast")
    func renamedCurrentDeviceUpdatesName() async throws {
        let status = StatusRecorder()
        let (monitor, mockAudio, _) = makeMonitor(current: usbMic, devices: [macbook, usbMic], status: status)

        let renamed = AudioDevice(id: usbMic.id, uid: usbMic.uid, name: "Renamed Mic")
        mockAudio.devices = [macbook, renamed]
        mockAudio.currentDefault = renamed
        monitor.handleDefaultInputChanged()
        try await waitUntil { status.posts.last?["device"] == "Renamed Mic" }

        #expect(monitor.currentDevice == "Renamed Mic")
        #expect(status.posts.last == ["device": "Renamed Mic", "muted": "false"])
        withExtendedLifetime(monitor) {}
    }

    @Test("Current device renamed, device list callback → the new name is current")
    func renamedCurrentDeviceUpdatesNameOnListChange() {
        let (monitor, mockAudio, _) = makeMonitor(current: usbMic, devices: [macbook, usbMic])

        let renamed = AudioDevice(id: usbMic.id, uid: usbMic.uid, name: "Renamed Mic")
        mockAudio.devices = [macbook, renamed]
        mockAudio.currentDefault = renamed
        monitor.handleDeviceListChanged()

        #expect(monitor.currentDevice == "Renamed Mic")
        #expect(mockAudio.setInputDeviceCalls.isEmpty)
    }

    @Test("Current UID unread, a later callback reports it → the UID is kept and Manual mode reverts the other twin")
    func currentUIDRecoversAfterFailedRead() {
        let unread = AudioDevice(id: twinA.id, uid: "", name: twinA.name)
        let (monitor, mockAudio, _) = makeMonitor(
            mode: "manual",
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: unread,
            devices: [twinA, twinB]
        )

        mockAudio.currentDefault = twinA
        monitor.handleDefaultInputChanged()

        #expect(monitor.currentUID == twinA.uid)

        mockAudio.currentDefault = twinB
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceIDs == [twinA.id])
    }

    @Test("Callback reports the current twin without its UID → the known UID is kept and Manual mode reverts the other twin")
    func failedUIDReadKeepsKnownUID() {
        let (monitor, mockAudio, _) = makeMonitor(
            mode: "manual",
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: twinA,
            devices: [twinA, twinB]
        )

        mockAudio.currentDefault = AudioDevice(id: twinA.id, uid: "", name: twinA.name)
        monitor.handleDefaultInputChanged()

        #expect(monitor.currentUID == twinA.uid)

        mockAudio.currentDefault = twinB
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceIDs == [twinA.id])
    }

    @Test("User picks the other twin while its UID can't be read → the old twin's UID is dropped and Manual mode keeps the new twin")
    func unreadUIDOfOtherTwinDropsKnownUID() {
        let (monitor, mockAudio, _) = makeMonitor(
            mode: "manual",
            preferred: twinA.name,
            preferredUID: "",
            current: twinA,
            devices: [twinA, twinB]
        )

        mockAudio.currentDefault = AudioDevice(id: twinB.id, uid: "", name: twinB.name)
        monitor.handleDefaultInputChanged()

        #expect(monitor.currentUID == "")

        mockAudio.currentDefault = twinB
        monitor.handleDefaultInputChanged()

        #expect(monitor.currentUID == twinB.uid)
        #expect(mockAudio.setInputDeviceIDs.isEmpty)
    }

    @Test("Current UID unread, device list callback with both twins listed → the live twin's UID is kept")
    func listChangeRecoversUIDOfLiveTwin() {
        let unread = AudioDevice(id: twinA.id, uid: "", name: twinA.name)
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: unread,
            devices: [twinB, twinA]
        )

        mockAudio.currentDefault = twinA
        monitor.handleDeviceListChanged()

        #expect(monitor.currentUID == twinA.uid)
    }

    @Test("Device list callback lists the current twin by UID while a namesake without a UID is the live default → the current twin stays current")
    func listChangePrefersExactUIDOverLiveNamesake() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            current: twinA,
            devices: [twinA]
        )

        let namesake = AudioDevice(id: 20, uid: "", name: twinA.name)
        mockAudio.devices = [namesake, twinA]
        mockAudio.currentDefault = namesake
        monitor.handleDeviceListChanged()

        #expect(monitor.currentUID == twinA.uid)
    }

    @Test("Switch to one twin not applied yet, device list callback → the target stays current and pending")
    func listChangeKeepsPendingTarget() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: twinB.name,
            preferredUID: twinB.uid,
            current: twinB,
            devices: [twinA, twinB]
        )
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setPreferredDevice(twinA)
        monitor.handleDeviceListChanged()

        #expect(monitor.currentUID == twinA.uid)
        #expect(monitor.pendingSwitch?.device == twinA)
    }

    // MARK: - Devices without a UID

    @Test("Device without a UID → saved by name and matched by name")
    func missingUIDFallsBackToNames() {
        let plain = AudioDevice(id: 20, uid: "", name: "Old Interface")
        let (monitor, mockAudio, prefs) = makeMonitor(devices: [macbook, plain])

        monitor.setPreferredDevice(plain)

        #expect(prefs.preferredDeviceUID == "")
        #expect(mockAudio.setInputDeviceIDs == [20])
        #expect(AudioMonitor.isSame(
            AudioDevice(id: 21, uid: "x", name: "Old Interface"), name: "Old Interface", uid: ""
        ))
    }

    // MARK: - Fallback identity

    /// `hasFallback` with twinA saved as the preferred device.
    private func hasFallback(name: String, uid: String) -> Bool {
        makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            fallback: name,
            fallbackUID: uid,
            current: twinA,
            devices: [twinA, twinB]
        ).monitor.hasFallback
    }

    @Test("Fallback with the preferred device's name and UID → counts as no fallback")
    func fallbackSameNameAndUID() {
        #expect(hasFallback(name: twinA.name, uid: twinA.uid) == false)
    }

    @Test("Fallback with the preferred device's name and no UID → counts as no fallback")
    func fallbackSameNameWithoutUID() {
        #expect(hasFallback(name: twinA.name, uid: "") == false)
    }

    @Test("Fallback is the other twin → counts as a fallback")
    func fallbackOtherTwin() {
        #expect(hasFallback(name: twinB.name, uid: twinB.uid) == true)
    }

    @Test("Fallback name edited with defaults write, the preferred device's UID left behind → counts as a fallback")
    func fallbackOtherNameWithStaleUID() {
        #expect(hasFallback(name: usbMic.name, uid: twinA.uid) == true)
    }

    @Test("Fallback name edited while the shared UID's device is away → a switch while preferred is offline replaces the fallback")
    func staleSharedUIDStillLearnsFallback() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: twinA.name,
            preferredUID: twinA.uid,
            fallback: usbMic.name,
            fallbackUID: twinA.uid,
            current: usbMic,
            devices: [macbook, usbMic]
        )
        monitor.lastDeviceListChange = 0

        mockAudio.currentDefault = macbook
        monitor.handleDefaultInputChanged()

        #expect(prefs.fallbackDevice == macbook.name)
        #expect(prefs.fallbackDeviceUID == macbook.uid)
        #expect(prefs.preferredDevice == twinA.name)
        #expect(prefs.preferredDeviceUID == twinA.uid)
    }
}
