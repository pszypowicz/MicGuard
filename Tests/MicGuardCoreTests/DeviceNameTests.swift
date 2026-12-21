import CoreAudio
import Testing
@testable import MicGuardCore

@Suite("Device Names")
struct DeviceNameTests {

    @Test("Another input renamed → its picker row shows the new name and nothing switches")
    func inactiveInputRenamed() {
        let (monitor, audio, prefs) = makeMonitor(current: macbook, devices: [macbook, usbMic])
        audio.rename(usbMic, to: "Desk Mic")

        #expect(monitor.inputDevices.map(\.name) == [macbook.name, "Desk Mic"])
        #expect(monitor.currentDevice == macbook.name)
        #expect(prefs.preferredDevice == macbook.name)
        #expect(audio.setInputDeviceIDs.isEmpty)
    }

    @Test("Current input renamed → Current Input and the broadcast show the new name, and the saved device reads as disconnected")
    func currentInputRenamed() {
        let status = StatusRecorder()
        let (monitor, audio, prefs) = makeMonitor(
            preferred: usbMic.name, preferredUID: usbMic.uid,
            current: usbMic, devices: [macbook, usbMic], status: status
        )
        audio.rename(usbMic, to: "Desk Mic")
        monitor.broadcastStatus()

        #expect(monitor.currentDevice == "Desk Mic")
        #expect(status.posts.last?["device"] == "Desk Mic")
        #expect(monitor.connectedPreferred() == nil)
        #expect(prefs.preferredDevice == usbMic.name)
        #expect(audio.setInputDeviceIDs.isEmpty)
    }

    @Test("Auto mode, another input renamed, then a user switch → saved, because a rename starts no settle period")
    func renameKeepsSettledState() {
        let (monitor, audio, prefs) = makeMonitor(current: macbook, devices: [macbook, usbMic, airpods])
        audio.rename(usbMic, to: "Desk Mic")

        audio.currentDefault = airpods
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == airpods.name)
        #expect(audio.setInputDeviceIDs.isEmpty)
    }

    @Test("Auto mode, preferred without a UID renamed while MicGuard's switch to it is pending, switch lands after settling → reverts to the fallback")
    func autoRenameDuringSwitch() {
        let mic = AudioDevice(id: usbMic.id, uid: "", name: usbMic.name)
        let (monitor, audio, prefs) = makeMonitor(
            preferred: mic.name, fallback: macbook.name, fallbackUID: macbook.uid,
            current: macbook, devices: [macbook]
        )
        audio.setInputDeviceAppliesImmediately = false
        audio.devices = [macbook, mic]
        monitor.handleDeviceListChanged()
        audio.rename(mic, to: "Desk Mic")

        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 3
        audio.currentDefault = audio.devices.last
        monitor.handleDefaultInputChanged()

        #expect(audio.setInputDeviceIDs == [mic.id, macbook.id])
        #expect(prefs.preferredDevice == mic.name)
        #expect(prefs.fallbackDevice == macbook.name)
    }

    @Test("Manual mode, preferred renamed while MicGuard's switch to it is pending → reverts to the fallback",
          arguments: zip([true, false, false], [true, false, true]))
    func manualRenameDuringSwitch(hasUID: Bool, staleCallback: Bool) {
        var mic = usbMic
        if !hasUID { mic.uid = "" }
        let (monitor, audio, prefs) = makeMonitor(
            mode: "manual", preferred: mic.name, preferredUID: mic.uid,
            fallback: macbook.name, fallbackUID: macbook.uid,
            current: macbook, devices: [macbook]
        )
        audio.setInputDeviceAppliesImmediately = false
        audio.devices = [macbook, mic]
        monitor.handleDeviceListChanged()
        audio.rename(mic, to: "Desk Mic")

        if staleCallback {
            // CoreAudio still reports the fallback before the switch lands
            monitor.handleDefaultInputChanged()
        }
        audio.currentDefault = audio.devices.last
        monitor.handleDefaultInputChanged()

        #expect(audio.setInputDeviceIDs == [mic.id, macbook.id])
        #expect(prefs.preferredDevice == mic.name)
        #expect(prefs.fallbackDevice == macbook.name)
    }

    @Test("Default output renamed → Current Output shows the new name and input handling is untouched")
    func outputRenamed() {
        let (monitor, audio, _) = makeMonitor()
        audio.currentOutput = speakers
        monitor.handleDefaultOutputChanged()
        audio.rename(speakers, to: "Desk Speakers")

        #expect(monitor.currentOutput == "Desk Speakers")
        #expect(monitor.lastDeviceListChange == 0)
        #expect(audio.setInputDeviceIDs.isEmpty)
    }

    @Test("A device used for input and output → one name listener, and a rename updates both")
    func sharedDevice() {
        let (monitor, audio, _) = makeMonitor(current: usbMic, devices: [macbook, usbMic])
        audio.currentOutput = usbMic
        monitor.handleDefaultOutputChanged()
        audio.rename(usbMic, to: "Headset")

        #expect(audio.nameObservedDeviceIDs.sorted() == [macbook.id, usbMic.id])
        #expect(monitor.currentDevice == "Headset")
        #expect(monitor.currentOutput == "Headset")
    }

    @Test("A device leaves the inputs and the output → its name listener is cancelled")
    func listenerCancelled() {
        let (monitor, audio, _) = makeMonitor(current: macbook, devices: [macbook, usbMic])
        audio.currentOutput = speakers
        monitor.handleDefaultOutputChanged()
        #expect(audio.nameObservedDeviceIDs.sorted() == [macbook.id, usbMic.id, speakers.id])

        audio.devices = [macbook]
        monitor.handleDeviceListChanged()
        audio.currentOutput = nil
        monitor.handleDefaultOutputChanged()

        #expect(audio.nameObservedDeviceIDs == [macbook.id])
    }

    @Test("A name notification whose name can't be read → names and listeners stay")
    func unreadableName() {
        let (monitor, audio, _) = makeMonitor(current: macbook, devices: [macbook, usbMic])
        audio.currentOutput = speakers
        monitor.handleDefaultOutputChanged()

        audio.devices = [macbook]
        audio.currentOutput = nil
        audio.fireNameChange(for: usbMic.id)
        audio.fireNameChange(for: speakers.id)

        #expect(monitor.inputDevices.map(\.name) == [macbook.name, usbMic.name])
        #expect(monitor.currentOutput == speakers.name)
        #expect(audio.nameObservedDeviceIDs.sorted() == [macbook.id, usbMic.id, speakers.id])
    }

    @Test("A name notification without a new name → no device list handling")
    func unchangedName() {
        let (monitor, audio, _) = makeMonitor(current: macbook, devices: [macbook, usbMic])
        audio.fireNameChange(for: usbMic.id)

        #expect(monitor.lastDeviceListChange == 0)
    }
}
