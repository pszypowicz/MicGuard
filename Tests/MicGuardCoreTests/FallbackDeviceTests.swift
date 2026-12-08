import CoreAudio
import Foundation
import Testing

@testable import MicGuardCore

/// Preferred device USB Microphone, fallback device MacBook Pro Microphone,
/// unless a test says otherwise.
@Suite("Fallback Device")
struct FallbackDeviceTests {

    // MARK: - Persistence

    @Test("Fallback device is saved to defaults")
    func fallbackPersists() {
        let (monitor, _, prefs) = makeMonitor()

        monitor.fallbackDevice = "USB Microphone"

        #expect(prefs.fallbackDevice == "USB Microphone")
        #expect(UserDefaults(suiteName: testSuiteName)!
            .string(forKey: Preferences.fallbackDeviceKey) == "USB Microphone")
    }

    // MARK: - Preferred device disconnects

    @Test("Preferred disconnects, macOS picks another device → switched to fallback",
          arguments: ["auto", "manual"])
    func disconnectSwitchesToFallback(mode: String) {
        let (monitor, mockAudio, prefs) = makeMonitor(
            mode: mode,
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: usbMic,
            devices: [macbook, airpods, usbMic]
        )

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods
        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
    }

    @Test("Preferred disconnects, macOS reports its pick before the list change → switched to fallback",
          arguments: ["auto", "manual"])
    func disconnectDefaultFirstSwitchesToFallback(mode: String) {
        let (monitor, mockAudio, prefs) = makeMonitor(
            mode: mode,
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: usbMic,
            devices: [macbook, airpods, usbMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods
        monitor.handleDefaultInputChanged()
        monitor.handleDeviceListChanged()

        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
    }

    @Test("Preferred disconnects, macOS already picked the fallback → no switch")
    func disconnectMacOSPicksFallback() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: usbMic,
            devices: [macbook, airpods, usbMic]
        )

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = macbook
        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
    }

    @Test("Preferred and fallback both offline → stays on the device macOS picked")
    func bothOffline() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "Studio Microphone",
            current: usbMic,
            devices: [macbook, airpods, usbMic]
        )

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods
        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "AirPods Pro 3")
        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(prefs.fallbackDevice == "Studio Microphone")
    }

    // MARK: - Takeover while the preferred device is offline

    @Test("New device takes over while preferred is offline → reverted to fallback",
          arguments: ["auto", "manual"])
    func takeoverRevertsToFallback(mode: String) {
        let (monitor, mockAudio, prefs) = makeMonitor(
            mode: mode,
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook]
        )

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods
        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
    }

    @Test("New device takes over before its list change while preferred is offline → reverted to fallback",
          arguments: ["auto", "manual"])
    func takeoverRaceRevertsToFallback(mode: String) {
        let (monitor, mockAudio, _) = makeMonitor(
            mode: mode,
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook]
        )

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods
        monitor.handleDefaultInputChanged()
        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])

        mockAudio.setInputDeviceCalls = []
        monitor.handleDeviceListChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty, "No second switch")
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
    }

    @Test("Fallback connects and becomes default while preferred is offline → accepted without restarting the settle period")
    func fallbackTakesOverAccepted() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "Studio Microphone",
            fallback: "USB Microphone",
            current: macbook,
            devices: [macbook]
        )
        let settledAt = CFAbsoluteTimeGetCurrent() - 10
        monitor.lastDeviceListChange = settledAt

        mockAudio.devices = [macbook, usbMic]
        mockAudio.currentDefault = usbMic
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "USB Microphone")
        #expect(monitor.lastDeviceListChange == settledAt)
    }

    // MARK: - Reconnects

    @Test("Fallback reconnects while preferred is offline and macOS keeps another default → switched to fallback",
          arguments: ["auto", "manual"])
    func fallbackReconnectsQuietly(mode: String) {
        let (monitor, mockAudio, _) = makeMonitor(
            mode: mode,
            preferred: "Studio Microphone",
            fallback: "USB Microphone",
            current: airpods,
            devices: [macbook, airpods]
        )

        mockAudio.devices = [macbook, airpods, usbMic]
        monitor.handleDeviceListChanged()

        #expect(mockAudio.setInputDeviceCalls == ["USB Microphone"])
        #expect(monitor.currentDevice == "USB Microphone")
    }

    @Test("Preferred reconnects while on the fallback and macOS keeps it → switched to preferred",
          arguments: ["auto", "manual"])
    func preferredReconnectsOverFallback(mode: String) {
        let (monitor, mockAudio, prefs) = makeMonitor(
            mode: mode,
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, airpods]
        )

        mockAudio.devices = [macbook, airpods, usbMic]
        monitor.handleDeviceListChanged()

        #expect(mockAudio.setInputDeviceCalls == ["USB Microphone"])
        #expect(monitor.currentDevice == "USB Microphone")
        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
    }

    @Test("Preferred reconnects and becomes default while on the fallback → accepted")
    func preferredReconnectsAsDefault() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, airpods]
        )

        mockAudio.devices = [macbook, airpods, usbMic]
        mockAudio.currentDefault = usbMic
        monitor.handleDeviceListChanged()
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "USB Microphone")
        #expect(prefs.preferredDevice == "USB Microphone")
    }

    // MARK: - Auto Mode learning

    @Test("User switch after settle while preferred is offline → saved as fallback")
    func userSwitchPreferredOfflineSavesFallback() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "Studio Microphone",
            fallback: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.currentDefault = usbMic
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "USB Microphone")
        #expect(prefs.preferredDevice == "Studio Microphone")
        #expect(prefs.fallbackDevice == "USB Microphone")
    }

    @Test("User switch after settle while preferred is connected → saved as preferred, fallback kept")
    func userSwitchPreferredOnlineSavesPreferred() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: usbMic,
            devices: [macbook, usbMic, studioMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.currentDefault = studioMic
        monitor.handleDefaultInputChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(prefs.preferredDevice == "Studio Microphone")
        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
    }

    @Test("User switch after settle while preferred is offline and no fallback is set → saved as preferred")
    func userSwitchNoFallbackSavesPreferred() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "Studio Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.currentDefault = usbMic
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(prefs.fallbackDevice == "")
    }

    // MARK: - Startup and mode change

    @Test("Startup while preferred is offline → enforces fallback", arguments: ["auto", "manual"])
    func startupEnforcesFallback(mode: String) {
        let (monitor, mockAudio, _) = makeMonitor(
            mode: mode,
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: airpods,
            devices: [macbook, airpods]
        )

        monitor.enforcePreferredOnStartup()

        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
    }

    @Test("Switching to manual mode while preferred is offline → enforces fallback")
    func manualModeEnforcesFallback() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: airpods,
            devices: [macbook, airpods]
        )

        monitor.setMode("manual")

        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
    }

    // MARK: - Settings

    @Test("Choosing an offline preferred device → switches to the fallback")
    func setPreferredOfflineUsesFallback() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "MacBook Pro Microphone",
            fallback: "MacBook Pro Microphone",
            current: airpods,
            devices: [macbook, airpods]
        )

        monitor.setPreferredDevice(name: "USB Microphone")

        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
    }

    @Test("Choosing a fallback while preferred is offline → switches to it")
    func setFallbackPreferredOffline() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "USB Microphone",
            current: airpods,
            devices: [macbook, airpods]
        )

        monitor.setFallbackDevice(name: "MacBook Pro Microphone")

        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
    }

    @Test("Choosing a fallback while preferred is connected → stays on preferred")
    func setFallbackPreferredOnline() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "USB Microphone",
            current: usbMic,
            devices: [macbook, usbMic]
        )

        monitor.setFallbackDevice(name: "MacBook Pro Microphone")

        #expect(prefs.fallbackDevice == "MacBook Pro Microphone")
        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "USB Microphone")
    }

    @Test("Clearing the fallback → no switch, preferred offline stays unprotected")
    func clearFallback() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook, airpods]
        )

        monitor.setFallbackDevice(name: "")
        #expect(prefs.fallbackDevice == "")
        #expect(mockAudio.setInputDeviceCalls.isEmpty)

        mockAudio.currentDefault = airpods
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent()
        monitor.handleDefaultInputChanged()

        #expect(monitor.currentDevice == "AirPods Pro 3")
    }

    // MARK: - Edge cases

    @Test("Fallback equal to preferred counts as no fallback → user switch while offline saves as preferred")
    func fallbackEqualToPreferred() {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "Studio Microphone",
            fallback: "Studio Microphone",
            current: macbook,
            devices: [macbook, usbMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.currentDefault = usbMic
        monitor.handleDefaultInputChanged()

        #expect(prefs.preferredDevice == "USB Microphone")
        #expect(prefs.fallbackDevice == "Studio Microphone")
    }

    @Test("Switch to the fallback fails after a disconnect → reports the device macOS picked")
    func disconnectSwitchFails() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: usbMic,
            devices: [macbook, airpods, usbMic]
        )
        mockAudio.setInputDeviceResult = false

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods
        monitor.handleDeviceListChanged()

        #expect(mockAudio.setInputDeviceCalls == ["MacBook Pro Microphone"])
        #expect(monitor.currentDevice == "AirPods Pro 3")
    }

    @Test("Status and level listeners follow the fallback after a disconnect")
    func statusFollowsFallback() {
        let status = StatusRecorder()
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: usbMic,
            devices: [macbook, airpods, usbMic],
            status: status
        )
        mockAudio.muted[macbook.id] = true

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods
        monitor.handleDeviceListChanged()
        monitor.broadcastStatus()

        #expect(mockAudio.observedDeviceIDs == [macbook.id])
        #expect(status.posts.last == ["device": "MacBook Pro Microphone", "muted": "true"])
    }

    @Test("Active fallback disconnects while preferred is offline → stays on the device macOS picked",
          arguments: [true, false])
    func fallbackDisconnects(listChangeFirst: Bool) {
        let (monitor, mockAudio, prefs) = makeMonitor(
            preferred: "Studio Microphone",
            fallback: "USB Microphone",
            current: usbMic,
            devices: [macbook, airpods, usbMic]
        )
        monitor.lastDeviceListChange = CFAbsoluteTimeGetCurrent() - 10

        mockAudio.devices = [macbook, airpods]
        mockAudio.currentDefault = airpods
        if listChangeFirst {
            monitor.handleDeviceListChanged()
            monitor.handleDefaultInputChanged()
        } else {
            monitor.handleDefaultInputChanged()
            monitor.handleDeviceListChanged()
        }

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "AirPods Pro 3")
        #expect(prefs.preferredDevice == "Studio Microphone")
        #expect(prefs.fallbackDevice == "USB Microphone")
    }

    @Test("No fallback, current non-preferred device disconnects while preferred is connected → accepts the device macOS picked")
    func noFallbackDisconnectKeepsMacOSPick() {
        // Current differs from the connected preferred device, as after a failed switch
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "USB Microphone",
            current: studioMic,
            devices: [macbook, usbMic, studioMic]
        )

        mockAudio.devices = [macbook, usbMic]
        mockAudio.currentDefault = macbook
        monitor.handleDeviceListChanged()

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
        #expect(monitor.currentDevice == "MacBook Pro Microphone")
    }

    // MARK: - Settings while a list change is still pending

    @Test("Choosing a fallback after preferred reconnected but before its list change → stays on preferred")
    func setFallbackBeforeListChange() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "USB Microphone",
            current: macbook,
            devices: [macbook]
        )

        mockAudio.devices = [macbook, usbMic]
        mockAudio.currentDefault = usbMic
        monitor.setFallbackDevice(name: "MacBook Pro Microphone")

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
    }

    @Test("Choosing a preferred device that connected before its list change → switches to it")
    func setPreferredBeforeListChange() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "Studio Microphone",
            fallback: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook]
        )

        mockAudio.devices = [macbook, usbMic]
        monitor.setPreferredDevice(name: "USB Microphone")

        #expect(mockAudio.setInputDeviceCalls == ["USB Microphone"])
        #expect(monitor.currentDevice == "USB Microphone")
    }

    @Test("Switching to manual mode after preferred reconnected but before its list change → stays on preferred")
    func manualModeBeforeListChange() {
        let (monitor, mockAudio, _) = makeMonitor(
            preferred: "USB Microphone",
            fallback: "MacBook Pro Microphone",
            current: macbook,
            devices: [macbook]
        )

        mockAudio.devices = [macbook, usbMic]
        mockAudio.currentDefault = usbMic
        monitor.setMode("manual")

        #expect(mockAudio.setInputDeviceCalls.isEmpty)
    }
}
