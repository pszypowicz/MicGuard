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
    private var observations: [MockObservation] = []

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

    func observeLevel(
        of deviceID: AudioDeviceID, onChange: @escaping @MainActor () -> Void
    ) -> (any DeviceObservation)? {
        let observation = MockObservation(deviceID: deviceID, onChange: onChange)
        observations.append(observation)
        return observation
    }

    func fireLevelChange(for deviceID: AudioDeviceID) {
        for observation in observations where !observation.cancelled && observation.deviceID == deviceID {
            observation.onChange()
        }
    }

    private var nameObservations: [MockObservation] = []

    /// Devices with name listeners that haven't been cancelled, one entry
    /// per listener.
    var nameObservedDeviceIDs: [AudioDeviceID] {
        nameObservations.filter { !$0.cancelled }.map(\.deviceID)
    }

    func observeName(
        of deviceID: AudioDeviceID, onChange: @escaping @MainActor () -> Void
    ) -> (any DeviceObservation)? {
        let observation = MockObservation(deviceID: deviceID, onChange: onChange)
        nameObservations.append(observation)
        return observation
    }

    /// Renames the device wherever it is reported, then fires its name listeners.
    func rename(_ device: AudioDevice, to name: String) {
        for index in devices.indices where devices[index].id == device.id {
            devices[index].name = name
        }
        if currentDefault?.id == device.id { currentDefault?.name = name }
        if currentOutput?.id == device.id { currentOutput?.name = name }
        fireNameChange(for: device.id)
    }

    func fireNameChange(for deviceID: AudioDeviceID) {
        for observation in nameObservations where !observation.cancelled && observation.deviceID == deviceID {
            observation.onChange()
        }
    }
}

final class MockObservation: DeviceObservation {
    let deviceID: AudioDeviceID
    let onChange: @MainActor () -> Void
    var cancelled = false

    init(deviceID: AudioDeviceID, onChange: @escaping @MainActor () -> Void) {
        self.deviceID = deviceID
        self.onChange = onChange
    }

    func cancel() { cancelled = true }
}
