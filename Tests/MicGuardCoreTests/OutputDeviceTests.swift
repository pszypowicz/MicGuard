import CoreAudio
import Testing

@testable import MicGuardCore

let speakers = AudioDevice(id: 10, uid: "builtin-speakers", name: "MacBook Pro Speakers")
let airpodsOutput = AudioDevice(id: 11, uid: "airpods-output", name: "AirPods Pro 3")

@Suite("Output Device")
struct OutputDeviceTests {

    @Test("Default output changes → current output follows it")
    func outputFollowsDefault() {
        let (monitor, mockAudio, _) = makeMonitor()
        mockAudio.currentOutput = speakers
        monitor.handleDefaultOutputChanged()
        #expect(monitor.currentOutput == "MacBook Pro Speakers")

        mockAudio.currentOutput = airpodsOutput
        monitor.handleDefaultOutputChanged()
        #expect(monitor.currentOutput == "AirPods Pro 3")
    }

    @Test("No output device → current output is empty")
    func noOutputDevice() {
        let (monitor, mockAudio, _) = makeMonitor()
        mockAudio.currentOutput = speakers
        monitor.handleDefaultOutputChanged()

        mockAudio.currentOutput = nil
        monitor.handleDefaultOutputChanged()

        #expect(monitor.currentOutput == "")
    }

    @Test("Output change leaves the input and preferences alone")
    func outputChangeIsIndependent() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: usbMic,
            devices: [macbook, usbMic]
        )

        mockAudio.currentOutput = airpodsOutput
        monitor.handleDefaultOutputChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "USB Microphone")
        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
    }

    @Test("Output change posts no status broadcast")
    func outputChangeDoesNotBroadcast() async throws {
        let status = StatusRecorder()
        let (monitor, mockAudio, _) = makeMonitor(current: usbMic, devices: [macbook, usbMic], status: status)
        // Post now, before any await, which also cancels the broadcast that
        // makeMonitor scheduled, so it can't land after `before` is read
        monitor.broadcastStatus()
        let before = status.posts.count

        mockAudio.currentOutput = airpodsOutput
        monitor.handleDefaultOutputChanged()
        try await Task.sleep(for: .milliseconds(300))

        #expect(status.posts.count == before)
    }
}
