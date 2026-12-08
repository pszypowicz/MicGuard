import CoreAudio
import Foundation
import Testing

@testable import MicGuardCore

/// CoreAudio can apply a switch MicGuard makes after `setInputDevice`
/// returns. A callback in that gap still reports the previous device (#39).
@Suite("Late switch")
struct LateSwitchTests {

    @Test("Preferred device picked in Settings, callback still reports the previous device → choice kept")
    func setPreferredStaleCallback() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setPreferredDevice(name: "USB Microphone")
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(monitor.currentDevice == "USB Microphone")
    }

    @Test("Preferred device picked in Settings, stale callback, list change, then the switch lands → choice kept")
    func setPreferredStaleCallbackThenListChange() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setPreferredDevice(name: "USB Microphone")
        monitor.handleDefaultInputChanged()

        // An unrelated device connects without becoming the default
        mockAudio.devices = [macbook, usbMic, studioMic]
        monitor.handleDeviceListChanged()

        // The switch lands
        mockAudio.currentDefault = usbMic
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(monitor.currentDevice == "USB Microphone")
    }

    @Test("Fallback picked in Settings while preferred is offline, callback still reports the previous device → choice kept")
    func setFallbackStaleCallback() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "Studio Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setFallbackDevice(name: "USB Microphone")
        monitor.handleDefaultInputChanged()

        #expect(prefs.fallbackDevice == "USB Microphone")
        #expect(prefs.preferredDevice == "Studio Microphone")
        #expect(monitor.currentDevice == "USB Microphone")
    }

    @Test("Startup switches to preferred, callback still reports the previous device → preferred kept")
    func startupStaleCallback() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "USB Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        // start() never sees a device list change before enforcing
        monitor.lastDeviceListChange = 0
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.enforcePreferredOnStartup()
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(monitor.currentDevice == "USB Microphone")
    }

    @Test("Switch in System Settings after the settle period that follows a Settings choice → still saved as preferred")
    func userSwitchAfterSettingsSettles() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic, studioMic]
        )

        monitor.setPreferredDevice(name: "USB Microphone")
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.currentDefault = studioMic
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "Studio Microphone")
    }

    @Test("Switch in System Settings right after a Settings choice landed → saved as preferred")
    func userSwitchRightAfterSettingsLanded() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic, studioMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        monitor.setPreferredDevice(name: "USB Microphone")
        monitor.handleDefaultInputChanged()

        mockAudio.currentDefault = studioMic
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls == ["USB Microphone"])
        #expect(prefs.preferredDevice == "Studio Microphone")
    }

    @Test("Switch lands after the settle period, callback still reports the previous device → choice kept")
    func staleCallbackAfterSettlePeriod() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setPreferredDevice(name: "USB Microphone")
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(monitor.currentDevice == "USB Microphone")
    }

    @Test("Switch never lands within the timeout → a later switch in System Settings is saved again")
    func pendingSwitchTimesOut() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic, studioMic]
        )
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setPreferredDevice(name: "USB Microphone")
        monitor.pendingSwitch?.requestedAt = CFAbsoluteTimeGetCurrent() - AudioMonitor.pendingSwitchTimeout - 1
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.currentDefault = studioMic
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "Studio Microphone")
    }

    @Test("Requested device disconnects before the switch lands → a later switch in System Settings is saved")
    func pendingTargetDisconnects() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic, studioMic]
        )
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setPreferredDevice(name: "USB Microphone")
        mockAudio.devices = [macbook, studioMic]
        monitor.handleDeviceListChanged()
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.currentDefault = studioMic
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "Studio Microphone")
    }

    @Test("Preferred reconnects and replaces a pending fallback switch → a later switch in System Settings is saved")
    func pendingSwitchReplacedByReconnect() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "Studio Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        mockAudio.setInputDeviceAppliesImmediately = false
        monitor.setFallbackDevice(name: "USB Microphone")

        // The preferred device reconnects, and MicGuard's switch to it lands
        mockAudio.setInputDeviceAppliesImmediately = true
        mockAudio.devices = [macbook, usbMic, studioMic]
        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()
        #expect(monitor.currentDevice == "Studio Microphone")

        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10
        mockAudio.currentDefault = macbook
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "MacBook Pro Microphone")
    }

    @Test("Late callback reverted, then the switch lands → a switch in System Settings right after is saved")
    func revertOfLateCallbackKeepsSettlePeriod() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic, studioMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setPreferredDevice(name: "USB Microphone")
        monitor.handleDefaultInputChanged()

        // The switch lands
        mockAudio.currentDefault = usbMic
        monitor.handleDefaultInputChanged()

        mockAudio.currentDefault = studioMic
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "Studio Microphone")
    }

    @Test("Fallback picked, then the still-active device picked again before the first switch lands → input stays on it")
    func pendingFallbackUndone() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "Studio Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        mockAudio.setInputDeviceAppliesImmediately = false

        monitor.setFallbackDevice(name: "USB Microphone")
        monitor.setFallbackDevice(name: "MacBook Pro Microphone")

        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
        #expect(mockAudio.setInputDeviceCalls == ["USB Microphone", "MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
    }

    @Test("Switch never lands and late callbacks keep retrying it → timeout still runs from the first request")
    func retriesKeepTheFirstDeadline() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic, studioMic]
        )
        mockAudio.setInputDeviceAppliesImmediately = false
        monitor.setPreferredDevice(name: "USB Microphone")
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        // 6 s later a late callback is reverted, which requests the same device again
        monitor.pendingSwitch?.requestedAt -= 6
        monitor.handleDefaultInputChanged()
        #expect(mockAudio.setInputDeviceCalls == ["USB Microphone", "USB Microphone"])

        // 5 s after that, 11 s after the first request, the user switches in System Settings
        monitor.pendingSwitch?.requestedAt -= 5
        mockAudio.currentDefault = studioMic
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "Studio Microphone")
    }
}
