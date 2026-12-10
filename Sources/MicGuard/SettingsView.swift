import MicGuardCore
import os
import ServiceManagement
import SwiftUI

private struct InfoDot: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    @State private var shown = false
    @State private var hoverDelay: Task<Void, Never>?

    var body: some View {
        Image(systemName: "info.circle")
            .foregroundStyle(.secondary)
            .onHover { inside in
                hoverDelay?.cancel()
                if inside {
                    hoverDelay = Task {
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        guard !Task.isCancelled else { return }
                        shown = true
                    }
                } else {
                    shown = false
                }
            }
            .popover(isPresented: $shown) {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
                    .padding(12)
            }
    }
}

/// Gives every row icon the same width, so row titles line up whatever the
/// width of the symbol.
private struct FixedIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
                .frame(width: 20)
            configuration.title
        }
    }
}

/// The Settings window content. Microphone settings bind straight to the
/// AudioMonitor (which persists them to the defaults domain); the login item
/// has no change notification, so its state is re-read whenever the app
/// activates.
struct SettingsView: View {
    @AppStorage(Preferences.showMenuBarIconKey) private var showMenuBarIcon = true
    @State private var loginStatus = SMAppService.mainApp.status

    private var monitor: AudioMonitor { AudioMonitor.shared }

    var body: some View {
        Form {
            Section {
                Picker(selection: preferredDeviceBinding) {
                    deviceOptions(displayDevices(keeping: preferredSelection))
                } label: {
                    Label("Preferred", systemImage: "mic")
                }
                Picker(selection: fallbackDeviceBinding) {
                    Text("None").tag(Self.noneKey)
                    deviceOptions(displayDevices(keeping: fallbackSelection, excluding: preferredSelection))
                } label: {
                    HStack(spacing: 4) {
                        Label("Fallback", systemImage: "lifepreserver")
                        InfoDot("Used while the preferred microphone is disconnected. MicGuard switches back when it reconnects. In Auto Mode, a switch you make in System Settings during that time replaces this choice.")
                    }
                }
                Toggle(isOn: autoModeBinding) {
                    HStack(spacing: 4) {
                        Label("Auto Mode", systemImage: "wand.and.stars")
                        InfoDot("Protects the preferred microphone during device connect and disconnect, and treats switches you make in System Settings as intentional. Turn it off to revert every switch, including your own.")
                    }
                }
            } header: {
                Text("Microphone")
            }

            Section {
                LabeledContent {
                    monitor.currentDevice.isEmpty ? Text("None") : Text(verbatim: monitor.currentDevice)
                } label: {
                    Label("Current Input", systemImage: "waveform")
                }
                LabeledContent {
                    monitor.currentOutput.isEmpty ? Text("None") : Text(verbatim: monitor.currentOutput)
                } label: {
                    Label("Current Output", systemImage: "speaker.wave.2")
                }
            } header: {
                Text("Sound")
            }

            Section {
                Toggle(isOn: launchAtLoginBinding) {
                    Label("Launch at Login", systemImage: "power")
                }
                if loginStatus == .requiresApproval {
                    LabeledContent {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    } label: {
                        Text("Allow MicGuard in Login Items to finish turning this on.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $showMenuBarIcon) {
                    HStack(spacing: 4) {
                        Label("Show Menu Bar Icon", systemImage: "menubar.rectangle")
                        InfoDot("With the icon hidden, open MicGuard again to get back here.")
                    }
                }
            } header: {
                Text("General")
            }
        }
        .labelStyle(FixedIconLabelStyle())
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
        .onAppear { syncLaunchAtLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            syncLaunchAtLogin()
        }
    }

    // Registered but waiting for approval counts as on, so the toggle doesn't
    // snap back and turning it off still unregisters.
    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { loginStatus == .enabled || loginStatus == .requiresApproval },
            set: { setLaunchAtLogin($0) }
        )
    }

    private var autoModeBinding: Binding<Bool> {
        Binding(
            get: { monitor.mode == "auto" },
            set: { monitor.setMode($0 ? "auto" : "manual") }
        )
    }

    private struct DeviceKey: Hashable {
        let name: String
        let uid: String
    }

    private static let noneKey = DeviceKey(name: "", uid: "")

    private func key(of device: AudioDevice) -> DeviceKey {
        DeviceKey(name: device.name, uid: device.uid)
    }

    private var preferredSelection: DeviceKey {
        monitor.connectedPreferred().map(key(of:))
            ?? DeviceKey(name: monitor.preferredDevice, uid: monitor.preferredDeviceUID)
    }

    // A fallback that is the preferred device has no effect, so it shows as None.
    private var fallbackSelection: DeviceKey {
        guard monitor.hasFallback else { return Self.noneKey }
        return monitor.connectedFallback().map(key(of:))
            ?? DeviceKey(name: monitor.fallbackDevice, uid: monitor.fallbackDeviceUID)
    }

    private var preferredDeviceBinding: Binding<DeviceKey> {
        Binding(
            get: { preferredSelection },
            set: { selected in
                if let device = connectedDevice(for: selected) {
                    monitor.setPreferredDevice(device)
                }
            }
        )
    }

    private var fallbackDeviceBinding: Binding<DeviceKey> {
        Binding(
            get: { fallbackSelection },
            set: { selected in
                if selected == Self.noneKey {
                    monitor.setFallbackDevice(nil)
                } else if let device = connectedDevice(for: selected) {
                    monitor.setFallbackDevice(device)
                }
            }
        )
    }

    private func connectedDevice(for key: DeviceKey) -> AudioDevice? {
        monitor.inputDevices.first { self.key(of: $0) == key }
    }

    private struct DisplayDevice {
        let key: DeviceKey
        let label: String
        let available: Bool
    }

    // A disconnected selection stays listed as "(offline)" so the picker's
    // selection remains valid until it reconnects. Rows that share a name get
    // a number, in UID order.
    private func displayDevices(keeping selection: DeviceKey, excluding excluded: DeviceKey? = nil) -> [DisplayDevice] {
        var rows = monitor.inputDevices.map { (key: key(of: $0), available: true) }
        if selection != Self.noneKey, !rows.contains(where: { $0.key == selection }) {
            rows.append((key: selection, available: false))
        }
        rows = rows.filter { $0.key != excluded }.sorted {
            let order = $0.key.name.localizedCaseInsensitiveCompare($1.key.name)
            return order == .orderedSame ? $0.key.uid < $1.key.uid : order == .orderedAscending
        }
        var seen: [String: Int] = [:]
        let counts = rows.reduce(into: [String: Int]()) { $0[$1.key.name, default: 0] += 1 }
        return rows.map { row in
            seen[row.key.name, default: 0] += 1
            let label = counts[row.key.name, default: 0] > 1 ? "\(row.key.name) (\(seen[row.key.name, default: 0]))" : row.key.name
            return DisplayDevice(key: row.key, label: label, available: row.available)
        }
    }

    private func deviceOptions(_ devices: [DisplayDevice]) -> some View {
        ForEach(devices, id: \.key) { device in
            (device.available ? Text(verbatim: device.label) : Text("\(device.label) (offline)"))
                .tag(device.key)
        }
    }

    private func syncLaunchAtLogin() {
        loginStatus = SMAppService.mainApp.status
    }

    private func setLaunchAtLogin(_ enable: Bool) {
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            logger.error("Login item toggle failed: \(error, privacy: .public)")
        }
        loginStatus = SMAppService.mainApp.status
    }

    static func showWindow() {
        UtilityWindow.show(id: "micguard-settings", title: String(localized: "MicGuard Settings"), content: SettingsView())
    }
}
