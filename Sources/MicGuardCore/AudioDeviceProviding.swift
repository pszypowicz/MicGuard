public import CoreAudio

/// An audio device. `uid` is the persistent identifier CoreAudio assigns, and
/// is empty when it can't be read.
public struct AudioDevice: Equatable, Sendable {
    public var id: AudioDeviceID
    public var uid: String
    public var name: String

    public init(id: AudioDeviceID, uid: String, name: String) {
        self.id = id
        self.uid = uid
        self.name = name
    }
}

public protocol AudioDeviceProviding {
    func listInputDevices() -> [AudioDevice]
    func currentInputDevice() -> AudioDevice?
    func setInputDevice(id: AudioDeviceID) -> Bool
    func currentOutputDevice() -> AudioDevice?
    /// Calls `onChange` with the new device name. Returns a cancellation
    /// closure, or nil if the listener couldn't be installed.
    func observeName(
        of deviceID: AudioDeviceID, onChange: @escaping @MainActor (String) -> Void
    ) -> (@MainActor () -> Void)?
    /// Input volume scalar, 0...1.
    func inputVolume(for deviceID: AudioDeviceID) -> Float32?
    func isInputMuted(for deviceID: AudioDeviceID) -> Bool?
    /// Calls `onChange` when the device's input volume or mute flag changes,
    /// until the observation is cancelled. Nil if the device exposes neither.
    func observeLevel(
        of deviceID: AudioDeviceID, onChange: @escaping @MainActor () -> Void
    ) -> (any LevelObservation)?
}

/// Volume and mute listeners on one device.
public protocol LevelObservation: AnyObject {
    var deviceID: AudioDeviceID { get }
    func cancel()
}
