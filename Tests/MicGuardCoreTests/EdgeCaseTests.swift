import CoreAudio
import Testing

@testable import MicGuardCore

@Suite("Edge Cases")
struct EdgeCaseTests {

    @Test("Launch without an input → the first default becomes the preferred microphone",
          arguments: ["auto", "manual"], [true, false])
    func firstInputAfterLaunch(mode: String, listFirst: Bool) {
        let (monitor, mockAudio, prefs) = makeMonitor(
            mode: mode, preferred: "", current: nil, devices: []
        )
        #expect(monitor.readPreference().isEmpty)

        mockAudio.devices = [usbMic]
        mockAudio.currentDefault = usbMic
        if listFirst {
            monitor.handleDeviceListChanged()
            monitor.handleDefaultInputChanged()
        } else {
            monitor.handleDefaultInputChanged()
            monitor.handleDeviceListChanged()
        }

        #expect(prefs.preferredDevice == usbMic.name)
        #expect(prefs.preferredDeviceUID == usbMic.uid)
        #expect(mockAudio.setInputDeviceIDs.isEmpty)

        mockAudio.devices = [usbMic, airpods]
        mockAudio.currentDefault = airpods
        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceIDs == [usbMic.id])
        #expect(monitor.currentDevice == usbMic.name)
    }

    @Test("Launch without an input → the first default leaves an offline preference intact",
          arguments: ["auto", "manual"])
    func firstInputKeepsOfflinePreference(mode: String) {
        let (monitor, mockAudio, prefs) = makeMonitor(
            mode: mode, preferred: studioMic.name, preferredUID: studioMic.uid,
            current: nil, devices: []
        )

        mockAudio.devices = [usbMic]
        mockAudio.currentDefault = usbMic
        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(monitor.currentDevice == usbMic.name)
        #expect(prefs.preferredDevice == studioMic.name)
        #expect(prefs.preferredDeviceUID == studioMic.uid)
    }

    @Test("No preferred device + new device connects - accepts without crash")
    func noPreferredAccepts() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "",
            current: macbook,
            devices: [macbook]
        )

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods

        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(monitor.currentDevice == "AirPods Pro 3")
        #expect(mockAudio.setInputDeviceCalls.isEmpty)
    }

    @Test("Device list changes but default unchanged - no action")
    func deviceListChangeDefaultUnchanged() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook]
        )

        // USB mic appears but MacBook stays default
        mockAudio.devices = [macbook, usbMic]
        mockAudio.currentDefault = macbook

        monitor.handleDeviceListChanged()

        #expect(monitor.currentDevice == "MacBook Pro Microphone")
        #expect(mockAudio.setInputDeviceCalls.isEmpty)

        // handleDefaultInputChanged is no-op (guard: newName == currentDevice)
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(prefs.preferredDevice == "MacBook Pro Microphone")
    }

    @Test("Preferred reconnects while macOS keeps the fallback → switched back",
          arguments: ["auto", "manual"])
    func preferredReconnectRestored(mode: String) {
        let (monitor, mockAudio, prefs) = makeMonitor(
            mode: mode,
            preferred: "USB Microphone",
            current: usbMic,
            devices: [macbook, usbMic]
        )

        // Unplug: macOS falls back to the MacBook
        mockAudio.devices = [macbook]
        mockAudio.currentDefault = macbook
        monitor.handleDeviceListChanged()
        #expect(monitor.currentDevice == "MacBook Pro Microphone")

        // Replug: macOS keeps the MacBook, so no DEFAULT_INPUT_CHANGED follows
        mockAudio.devices = [macbook, usbMic]
        monitor.handleDeviceListChanged()

        #expect(mockAudio.setInputDeviceCalls == ["USB Microphone"])
        #expect(monitor.currentDevice == "USB Microphone")
        #expect(prefs.preferredDevice == "USB Microphone")
    }

    @Test("Non-current device disconnects - device list updated")
    func nonCurrentDeviceDisconnects() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, airpods]
        )

        // AirPods disconnect while MacBook is current (e.g. after revert)
        mockAudio.devices = [macbook]
        mockAudio.currentDefault = macbook

        monitor.handleDeviceListChanged()

        // Current device unchanged, but device list must be updated
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
        #expect(monitor.inputDevices.count == 1)
        #expect(monitor.inputDevices.first?.name == "MacBook Pro Microphone")
        // AirPods removed from previousDeviceIDs
        #expect(!monitor.previousDeviceIDs.contains(airpods.id))
    }

    @Test("setInputDevice fails - stays on current")
    func setInputDeviceFails() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook]
        )

        mockAudio.setInputDeviceResult = false
        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods

        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls.contains("MacBook Pro Microphone"))
        #expect(monitor.currentDevice == "AirPods Pro 3")
    }

    @Test func switchUsesTheListedDeviceID() {
        let (monitor, mockAudio, _) = makeMonitor(devices: [macbook, usbMic])
        monitor.setPreferredDevice(usbMic)
        #expect(mockAudio.setInputDeviceIDs == [usbMic.id])
    }
}
