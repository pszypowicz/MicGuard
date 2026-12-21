import Testing
@testable import MicGuardCore

@Suite("Device Names")
struct DeviceNameTests {
    @Test("An input rename alone updates Settings and status without learning a new preference")
    func inputRename() {
        let status = StatusRecorder()
        let (monitor, audio, prefs) = makeMonitor(
            preferred: usbMic.name, preferredUID: usbMic.uid, fallback: macbook.name,
            current: usbMic, devices: [usbMic, macbook], status: status
        )
        audio.muted[usbMic.id] = true
        audio.rename(usbMic, to: "Desk Mic")
        monitor.broadcastStatus()

        #expect(monitor.currentDevice == "Desk Mic")
        #expect(monitor.inputDevices.first?.name == "Desk Mic")
        #expect(monitor.connectedPreferred() == nil)
        #expect(prefs.preferredDevice == usbMic.name)
        #expect(prefs.fallbackDevice == macbook.name)
        #expect(monitor.lastDeviceListChange == 0)
        #expect(audio.setInputDeviceIDs.isEmpty)
        #expect(status.posts.last == ["device": "Desk Mic", "muted": "true"])
    }

    @Test("A rename updates only the matching picker row while another input is current")
    func inactiveInputRename() {
        let (monitor, audio, _) = makeMonitor(current: twinA, devices: [twinA, twinB])
        audio.rename(twinB, to: "Second Mic")

        #expect(monitor.inputDevices.map(\.name) == [twinA.name, "Second Mic"])
        #expect(monitor.currentDevice == twinA.name)
        #expect(audio.observedDeviceIDs == [twinA.id])
    }

    @Test("A pending switch lands after a rename and a stale callback → no new preference",
          arguments: [true, false])
    func renameDuringSwitch(hasUID: Bool) {
        var target = usbMic
        if !hasUID { target.uid = "" }
        let (monitor, audio, prefs) = makeMonitor(devices: [macbook, target])
        audio.setInputDeviceAppliesImmediately = false
        monitor.setPreferredDevice(target)
        audio.rename(target, to: "Desk Mic")

        // CoreAudio still reports the previous input before the switch lands.
        monitor.handleDefaultInputChanged()
        audio.currentDefault = audio.devices.last
        monitor.handleDefaultInputChanged()

        #expect(monitor.pendingSwitch == nil)
        #expect(monitor.currentDevice == "Desk Mic")
        #expect(prefs.preferredDevice == target.name)
        #expect(monitor.lastDeviceListChange == 0)
        #expect(audio.setInputDeviceIDs == [target.id])
    }

    @Test("Output renames follow the default and ignore a callback queued before removal")
    func outputRename() {
        let (monitor, audio, _) = makeMonitor()
        audio.currentOutput = speakers
        monitor.handleDefaultOutputChanged()
        let stale = audio.nameListeners[speakers.id]
        audio.rename(speakers, to: "Desk Speakers")
        #expect(monitor.currentOutput == "Desk Speakers")

        audio.currentOutput = airpodsOutput
        monitor.handleDefaultOutputChanged()
        #expect(audio.nameListeners[speakers.id] == nil)
        audio.rename(airpodsOutput, to: "Headphones")
        stale?("Old Output")
        #expect(monitor.currentOutput == "Headphones")
        #expect(monitor.currentDevice == macbook.name)
        #expect(audio.setInputDeviceIDs.isEmpty)

        audio.currentOutput = nil
        monitor.handleDefaultOutputChanged()
        #expect(audio.nameListeners[airpodsOutput.id] == nil)
    }

    @Test("A device used for both directions stays observed until it leaves both")
    func sharedDevice() {
        let (monitor, audio, _) = makeMonitor(current: usbMic, devices: [usbMic])
        audio.currentOutput = usbMic
        monitor.handleDefaultOutputChanged()
        audio.rename(usbMic, to: "Headset")
        #expect(monitor.currentDevice == "Headset")
        #expect(monitor.currentOutput == "Headset")

        audio.currentDefault = nil
        audio.devices = []
        monitor.handleDeviceListChanged()
        audio.rename(usbMic, to: "Headset Output")
        #expect(monitor.currentOutput == "Headset Output")
        #expect(monitor.currentDevice.isEmpty)
        audio.currentOutput = nil
        monitor.handleDefaultOutputChanged()
        #expect(audio.nameListeners.isEmpty)
    }
}
