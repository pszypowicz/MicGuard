import CoreAudio
import Foundation
@testable import MicGuardCore

let macbook = AudioDevice(id: 1, uid: "builtin-mic", name: "MacBook Pro Microphone")
let airpods = AudioDevice(id: 2, uid: "airpods", name: "AirPods Pro 3")
let usbMic = AudioDevice(id: 3, uid: "usb-mic", name: "USB Microphone")
let studioMic = AudioDevice(id: 5, uid: "studio-mic", name: "Studio Microphone")
/// Two microphones of the same model, told apart only by their UIDs.
let twinA = AudioDevice(id: 11, uid: "twin-a", name: "Twin Microphone")
let twinB = AudioDevice(id: 12, uid: "twin-b", name: "Twin Microphone")

let testSuiteName = "cz.szypowi.micguard.tests"

/// Collects statusChanged payloads in place of the distributed notification.
final class StatusRecorder {
    var posts: [[String: String]] = []
}

/// Returns once `condition` holds, or after `timeout` if it never does.
func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
}

func makeMonitor(
    mode: String = "auto",
    preferred: String = "MacBook Pro Microphone",
    preferredUID: String = "",
    fallback: String = "",
    fallbackUID: String = "",
    current: AudioDevice? = macbook,
    devices: [AudioDevice] = [macbook],
    status: StatusRecorder? = nil
) -> (monitor: AudioMonitor, audio: MockAudioDevices, prefs: Preferences) {
    let mockAudio = MockAudioDevices()
    mockAudio.devices = devices
    mockAudio.currentDefault = current

    // A single shared suite, wiped per monitor. Synchronous @MainActor tests
    // serialize, so they cannot wipe each other mid-test. An async test must
    // not read defaults after its first await.
    let defaults = UserDefaults(suiteName: testSuiteName)!
    defaults.removePersistentDomain(forName: testSuiteName)
    let prefs = Preferences(defaults: defaults)

    let monitor = AudioMonitor(audio: mockAudio, prefs: prefs) { status?.posts.append($0) }
    monitor.mode = mode
    monitor.preferredDevice = preferred
    monitor.preferredDeviceUID = preferredUID
    monitor.fallbackDevice = fallback
    monitor.fallbackDeviceUID = fallbackUID
    // The UID first, so the level listener lands on the right device
    monitor.currentUID = current?.uid ?? ""
    monitor.currentDevice = current?.name ?? ""
    monitor.inputDevices = devices
    monitor.previousDeviceIDs = Set(devices.map(\.id))

    return (monitor, mockAudio, prefs)
}
