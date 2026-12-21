import CoreAudio
@testable import MicGuardCore

final class MockAudioDevices: AudioDeviceProviding {
    var devices: [AudioDevice] = []
    var currentDefault: AudioDevice?
    var currentOutput: AudioDevice?
    var setInputDeviceResult: Bool = true
    /// False models CoreAudio applying the new default after the call returns.
    var setInputDeviceAppliesImmediately = true
    /// Names of the devices passed to `setInputDevice(id:)`.
    var setInputDeviceCalls: [String] = []
    var setInputDeviceIDs: [AudioDeviceID] = []
    var volumes: [AudioDeviceID: Float32] = [:]
    var muted: [AudioDeviceID: Bool] = [:]
    private var observations: [MockLevelObservation] = []

    /// Devices with level listeners that haven't been cancelled.
    var observedDeviceIDs: [AudioDeviceID] {
        observations.filter { !$0.cancelled }.map(\.deviceID)
    }

    func listInputDevices() -> [AudioDevice] { devices }
    func currentInputDevice() -> AudioDevice? { currentDefault }
    func currentOutputDevice() -> AudioDevice? { currentOutput }

    func setInputDevice(id: AudioDeviceID) -> Bool {
        let device = devices.first(where: { $0.id == id })
        setInputDeviceIDs.append(id)
        setInputDeviceCalls.append(device?.name ?? "id \(id)")
        if setInputDeviceResult, setInputDeviceAppliesImmediately, let device {
            currentDefault = device
        }
        return setInputDeviceResult
    }

    func inputVolume(for deviceID: AudioDeviceID) -> Float32? {
        volumes[deviceID] ?? 0.5
    }

    func isInputMuted(for deviceID: AudioDeviceID) -> Bool? {
        muted[deviceID]
    }

    private(set) var nameListeners: [AudioDeviceID: @MainActor (String) -> Void] = [:]

    func observeName(
        of deviceID: AudioDeviceID, onChange: @escaping @MainActor (String) -> Void
    ) -> (@MainActor () -> Void)? {
        precondition(nameListeners[deviceID] == nil)
        nameListeners[deviceID] = onChange
        return { [weak self] in self?.nameListeners[deviceID] = nil }
    }

    func rename(_ device: AudioDevice, to name: String) {
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index].name = name
        }
        if currentDefault?.id == device.id { currentDefault?.name = name }
        if currentOutput?.id == device.id { currentOutput?.name = name }
        nameListeners[device.id]?(name)
    }

    func observeLevel(
        of deviceID: AudioDeviceID, onChange: @escaping @MainActor () -> Void
    ) -> (any LevelObservation)? {
        let observation = MockLevelObservation(deviceID: deviceID, onChange: onChange)
        observations.append(observation)
        return observation
    }

    func fireLevelChange(for deviceID: AudioDeviceID) {
        for observation in observations where !observation.cancelled && observation.deviceID == deviceID {
            observation.onChange()
        }
    }
}

final class MockLevelObservation: LevelObservation {
    let deviceID: AudioDeviceID
    let onChange: @MainActor () -> Void
    var cancelled = false

    init(deviceID: AudioDeviceID, onChange: @escaping @MainActor () -> Void) {
        self.deviceID = deviceID
        self.onChange = onChange
    }

    func cancel() { cancelled = true }
}
