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

    @Test("Fallback saved with the preferred device's UID → counts as no fallback")
    func fallbackWithPreferredUIDIsIgnored() {
        let (monitor, _, _) = makeMonitor(
            preferred: usbMic.name,
            preferredUID: usbMic.uid,
            fallback: usbMic.name,
            fallbackUID: usbMic.uid,
            current: usbMic,
            devices: [macbook, usbMic]
        )

        #expect(monitor.hasFallback == false)
    }
}
