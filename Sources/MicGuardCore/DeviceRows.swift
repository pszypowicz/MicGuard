import Foundation

/// A device as the Settings pickers tell it apart: by name and UID.
public struct DeviceKey: Hashable, Sendable {
    public let name: String
    public let uid: String

    public init(name: String, uid: String) {
        self.name = name
        self.uid = uid
    }

    public init(_ device: AudioDevice) {
        self.init(name: device.name, uid: device.uid)
    }
}

/// A row in a device picker.
public struct DeviceRow: Equatable, Sendable {
    public let key: DeviceKey
    /// The device name, numbered when other rows share it.
    public let label: String
    /// False for a saved device that is not connected.
    public let available: Bool
}

/// Rows for the `connected` devices and for each device in `saved` that is
/// not among them, sorted by name and then UID. Rows that share a name are
/// labeled "Name (1)", "Name (2)", and so on in that order. The numbers
/// come from the whole list, so a device keeps its label when a picker
/// shows only part of it. Saved devices with an empty name get no row.
public func deviceRows(connected: [AudioDevice], saved: [DeviceKey]) -> [DeviceRow] {
    var rows = connected.map { (key: DeviceKey($0), available: true) }
    for key in saved where !key.name.isEmpty && !rows.contains(where: { $0.key == key }) {
        rows.append((key: key, available: false))
    }
    rows.sort {
        let order = $0.key.name.localizedCaseInsensitiveCompare($1.key.name)
        return order == .orderedSame ? $0.key.uid < $1.key.uid : order == .orderedAscending
    }
    let counts = rows.reduce(into: [String: Int]()) { $0[$1.key.name, default: 0] += 1 }
    var seen: [String: Int] = [:]
    return rows.map { row in
        var label = row.key.name
        if counts[row.key.name, default: 0] > 1 {
            let number = seen[row.key.name, default: 0] + 1
            seen[row.key.name] = number
            label = "\(row.key.name) (\(number))"
        }
        return DeviceRow(key: row.key, label: label, available: row.available)
    }
}

extension AudioMonitor {
    /// Use the pickers' numbering only when the current device can be
    /// identified among the connected rows. A name alone can match twins.
    public func currentInputLabel(in rows: [DeviceRow]) -> String {
        guard !currentUID.isEmpty else { return currentDevice }
        let key = DeviceKey(name: currentDevice, uid: currentUID)
        let matches = rows.filter { $0.available && $0.key == key }
        return matches.count == 1 ? matches[0].label : currentDevice
    }
}
