# MicGuard

Prevents Bluetooth audio devices (e.g. AirPods) from hijacking the default macOS microphone.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/images/how-it-works-dark.svg">
    <img src="Resources/images/how-it-works-light.svg" width="830" alt="Side-by-side animation: without MicGuard the input stays hijacked by AirPods; with MicGuard it snaps back to the preferred microphone">
  </picture>
</p>

## Requirements

- macOS 15+ on Apple Silicon

## Install

```bash
brew install pszypowicz/tap/micguard
```

Release builds are signed with a Developer ID certificate and notarized, so Gatekeeper accepts them as-is.

Release candidates ship as GitHub pre-releases and through the `micguard@beta` cask, which replaces `micguard` while installed. The [tap README](https://github.com/pszypowicz/homebrew-tap#micguard) covers switching between the two and moving over from the old `mic-guard` cask.

### Direct download

Grab `MicGuard.dmg` from the [latest release](https://github.com/pszypowicz/MicGuard/releases/latest), open it, and drag MicGuard into Applications.

### Build from source

```bash
make install
```

Building needs Xcode 27 or later. This builds an ad hoc signed copy. To sign with one of your own certificates instead, pass part of its name, for example `make install IDENTITY="Apple Development"`.

## How it works

MicGuard is a macOS menubar app that monitors the default input device via CoreAudio. When the system switches the input (e.g. when AirPods connect), MicGuard immediately reverts to your preferred microphone.

On first launch the current input device becomes your preferred mic. Enable launch at login with the toggle in MicGuard's Settings (or under System Settings > General > Login Items & Extensions - both control the same macOS-managed state). To disable MicGuard, quit the app.

Everything is configured in the Settings window, opened from the menu bar icon. The icon itself can be hidden there; reopening the app (Finder double-click, `open -a MicGuard`) always shows Settings, so that is the way back in when the icon is hidden.

### Features

- **Menubar app** - runs silently in the background with a shield+mic icon (hideable in Settings)
- **Auto-revert** - reverts unwanted input device switches caused by Bluetooth connections
- **Current devices** - Settings shows which input and output device macOS is using, so you can see at a glance that AirPods play sound while another mic records
- **Self-contained** - no config files, no CLI; settings live in macOS defaults
- **Languages** - English and Polish, following the language order in System Settings

## Modes

MicGuard has two device enforcement modes, switchable in Settings:

### Auto (default)

Protects your preferred mic during device connect/disconnect events. If you switch the input device in System Settings after devices have settled, MicGuard recognizes this as intentional and saves the new choice as your preferred mic.

### Manual

Always reverts to your chosen preferred device, or to the fallback device while the preferred one is disconnected, no matter when or why the switch happened. Turn off Auto Mode in Settings to pick a device.

## Fallback microphone

Pick a fallback microphone in Settings, and MicGuard uses it while your preferred mic is disconnected. When the preferred mic reconnects, MicGuard switches back to it. For example, you can keep an external mic at your desk and the MacBook mic on the go, and AirPods don't take over the input in either place.

In Auto mode, a switch you make in System Settings while the preferred mic is disconnected replaces the fallback, so the preferred mic still wins when it comes back. Without a fallback, MicGuard accepts whatever input macOS picks until the preferred mic reconnects. A switch you make in System Settings during that time becomes your new preferred mic. MicGuard then stays on it when the old one comes back.

## Configuration

All settings live in macOS defaults under the `cz.szypowi.micguard` domain:

| Key                  | Purpose                                                                                    |
| -------------------- | ------------------------------------------------------------------------------------------ |
| `preferredDevice`    | Exact name of your preferred input device                                                  |
| `fallbackDevice`     | Exact name of the input device to use while the preferred one is disconnected              |
| `preferredDeviceUID` | Device UID saved with `preferredDevice`, used to pick between devices that share that name |
| `fallbackDeviceUID`  | Device UID saved with `fallbackDevice`, used to pick between devices that share that name  |
| `mode`               | `auto` or `manual` - device enforcement strategy (default: `auto`)                         |
| `settleSeconds`      | Seconds to wait before accepting a device switch as user-initiated (1-30, default: `2`)    |
| `showMenuBarIcon`    | Show the menu bar icon (default: `true`); changes apply live                               |

MicGuard fills in `preferredDeviceUID` and `fallbackDeviceUID` itself, so you do not need to set them. A UID key stays empty until MicGuard has seen the device. A UID counts only together with the name saved next to it. If you write a new name with `defaults write`, the name wins over the old UID. A device that gets a new name reads as disconnected until you pick it again in Settings. If the device with the saved UID is not connected, another device with the same name can stand in for it. A device saved as the fallback does not stand in for the preferred device, and the other way around. If the saved UID is not connected and more than one device with that name can stand in, none of them does.

A setting saved by name only has an empty UID, for example from an earlier version of MicGuard or from `defaults write`. For such a setting, MicGuard picks the current device among the devices with that name, or else the first one.

```bash
defaults read cz.szypowi.micguard                          # inspect
defaults write cz.szypowi.micguard settleSeconds -float 5  # tune settle period (no UI, applies live)
defaults delete cz.szypowi.micguard                        # reset everything
```

## Status broadcast

For personal integrations (e.g. SketchyBar), MicGuard posts read-only telemetry. There is no way to control or query MicGuard externally - it only tells:

- `cz.szypowi.micguard.statusChanged` - distributed notification posted on startup and whenever the current input device or its muted state changes; userInfo: `device` (name, empty when there is no input device), `muted` (`"true"`/`"false"` - volume 0 or hardware mute flag)

## Compatibility

MicGuard follows [semantic versioning](https://semver.org). Within 1.x, these stay compatible:

- The `cz.szypowi.micguard` defaults domain, with the keys and values listed under [Configuration](#configuration).
- The `cz.szypowi.micguard.statusChanged` notification and its userInfo, as described under [Status broadcast](#status-broadcast).

A change that breaks either of them ships as 2.0. New keys and new userInfo fields can arrive in a minor release, and existing keys keep their meaning. Log messages can change in any release.

## Debugging

MicGuard logs to the unified logging system with subsystem `cz.szypowi.micguard`:

```bash
log stream --predicate 'subsystem == "cz.szypowi.micguard"' --level debug           # follow live
log show --predicate 'subsystem == "cz.szypowi.micguard"' --last 1h --info --debug  # past logs
```

In fish, `log` is a builtin - use `/usr/bin/log`.

Notes:

- When a Bluetooth device connects or disconnects, CoreAudio fires `DEVICE_LIST_CHANGED` and `DEFAULT_INPUT_CHANGED` two or three times per event. Duplicate log lines are normal macOS behavior; the handlers are idempotent.
- Running the raw binary (`/Applications/MicGuard.app/Contents/MacOS/MicGuard`) bypasses the `LSMultipleInstancesProhibited` duplicate-instance check - quit the running instance first. Logs go to the unified log, not stderr.
- Development loop: `make dev` builds the bundle and (re)launches it, `make dev-stop` kills it.

Common issues:

- **Preferred mic not found** - if the preferred device is disconnected, MicGuard keeps monitoring and switches back when it reconnects. Pick a fallback mic in Settings to protect the input in the meantime.
- **Login item not starting** - check System Settings → General → Login Items; re-toggle "Launch at Login" in MicGuard's Settings.
- **Reset** - `defaults delete cz.szypowi.micguard`, then relaunch; the current input device becomes the preferred mic again.

## License

MIT
