import CoreAudio
import Testing

@testable import MicGuardCore

/// A third microphone of the twins' model.
private let twinC = AudioDevice(id: 13, uid: "twin-c", name: "Twin Microphone")

@Suite("Device Rows")
struct DeviceRowsTests {

    @Test("Twins → numbered in UID order")
    func twinsNumberedInUIDOrder() {
        let rows = deviceRows(connected: [twinB, twinA], saved: [])

        #expect(rows == [
            DeviceRow(key: DeviceKey(twinA), label: "Twin Microphone (1)", available: true),
            DeviceRow(key: DeviceKey(twinB), label: "Twin Microphone (2)", available: true),
        ])
    }

    @Test("A picker leaves one twin out → the other twins keep their numbers")
    func numbersSurviveFiltering() {
        let rows = deviceRows(connected: [twinA, twinB, twinC], saved: [])

        let fallbackRows = rows.filter { $0.key != DeviceKey(twinA) }

        #expect(fallbackRows.map(\.label) == ["Twin Microphone (2)", "Twin Microphone (3)"])
    }

    @Test("Saved twin offline → listed as unavailable and numbered with the connected twin")
    func offlineSavedTwinIsNumbered() {
        let rows = deviceRows(connected: [twinB], saved: [DeviceKey(twinA)])

        #expect(rows == [
            DeviceRow(key: DeviceKey(twinA), label: "Twin Microphone (1)", available: false),
            DeviceRow(key: DeviceKey(twinB), label: "Twin Microphone (2)", available: true),
        ])
    }

    @Test("Unique names → no numbers")
    func uniqueNamesUnnumbered() {
        let rows = deviceRows(connected: [usbMic, macbook], saved: [])

        #expect(rows.map(\.label) == [macbook.name, usbMic.name])
    }

    @Test("Switching twins → Current Input follows the picker numbers, the broadcast keeps the name")
    func currentInputFollowsTwinSwitch() {
        let status = StatusRecorder()
        let (monitor, audio, _) = makeMonitor(current: twinA, devices: [twinB, twinA], status: status)
        let rows = deviceRows(connected: monitor.inputDevices, saved: [])

        #expect(monitor.currentInputLabel(in: rows) == "Twin Microphone (1)")
        audio.currentDefault = twinB
        monitor.handleDefaultInputChanged()
        #expect(monitor.currentInputLabel(in: rows) == "Twin Microphone (2)")

        monitor.broadcastStatus()
        #expect(status.posts.last?["device"] == twinB.name)
    }

    @Test("Saved twin offline → Current Input numbers only the connected twin")
    func currentInputSkipsOfflineRow() {
        let rows = deviceRows(connected: [twinB], saved: [DeviceKey(twinA)])
        let (monitor, _, _) = makeMonitor(current: twinB, devices: [twinB])

        #expect(monitor.currentInputLabel(in: rows) == "Twin Microphone (2)")
        monitor.currentUID = twinA.uid
        #expect(monitor.currentInputLabel(in: rows) == twinA.name)
    }

    @Test("Missing or duplicate UID → Current Input does not guess a number")
    func currentInputAmbiguous() {
        for uid in ["", twinB.uid] {
            let other = AudioDevice(id: twinA.id, uid: uid, name: twinA.name)
            let (monitor, _, _) = makeMonitor(current: other, devices: [other, twinB])
            let rows = deviceRows(connected: monitor.inputDevices, saved: [])

            #expect(monitor.currentInputLabel(in: rows) == other.name)
        }
    }

    @Test("Mixed devices → sorted by name, then UID")
    func sortedByNameThenUID() {
        let rows = deviceRows(connected: [usbMic, twinB, macbook, twinA], saved: [])

        #expect(rows.map(\.key) == [macbook, twinA, twinB, usbMic].map { DeviceKey($0) })
    }

    @Test("Saved device connected, or saved without a name → no extra row")
    func savedConnectedOrEmptyAddsNoRow() {
        let rows = deviceRows(
            connected: [macbook, twinA],
            saved: [DeviceKey(twinA), DeviceKey(name: "", uid: "")]
        )

        #expect(rows.map(\.key) == [DeviceKey(macbook), DeviceKey(twinA)])
        #expect(rows.allSatisfy { $0.available })
    }
}
