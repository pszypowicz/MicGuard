# MicGuard

MicGuard stops Bluetooth audio devices, for example AirPods, from taking over the default microphone on macOS.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Resources/images/how-it-works-dark.svg">
    <img src="Resources/images/how-it-works-light.svg" width="830" alt="Side-by-side animation. Without MicGuard, the input stays on AirPods. With MicGuard, the input goes back to the preferred microphone.">
  </picture>
</p>

## Requirements

- macOS 15+ on Apple Silicon

## Install

```bash
brew install pszypowicz/tap/micguard
```

Release builds have a Developer ID signature and Apple notarization, so Gatekeeper accepts them as they are.

Release candidates ship as GitHub pre-releases and through the `micguard@beta` cask. While `micguard@beta` is installed, it replaces `micguard`. The [tap README](https://github.com/pszypowicz/homebrew-tap#micguard) tells you how to switch between the two casks and how to move from the old `mic-guard` cask.

### Direct download

1. Download `MicGuard.dmg` from the [latest release](https://github.com/pszypowicz/MicGuard/releases/latest).
2. Open the file.
3. Drag MicGuard into Applications.

### Build from source

```bash
make install
```

You need Xcode 27 or later. The build has an ad hoc signature. To sign with one of your own certificates, pass part of its name, for example `make install IDENTITY="Apple Development"`.

## How it works

MicGuard is a macOS menu bar app. It watches the default input device through CoreAudio. If macOS switches the input, for example because AirPods connect, MicGuard switches back to your preferred microphone at once.

At first launch, the current input device becomes your preferred microphone. To start MicGuard at login, turn on Launch at Login in the MicGuard Settings window. The switch for MicGuard in System Settings > General > Login Items & Extensions controls the same login item. To stop MicGuard, quit the app.

You change everything in the Settings window. To open it, click the menu bar icon and choose Settings. You can hide the icon in Settings. To get back to Settings without the icon, open MicGuard again, for example from Finder or with `open -a MicGuard`.

### Features

- MicGuard runs in the background as a menu bar app with a shield and microphone icon. You can hide the icon in Settings.
- It reverts the input switches that Bluetooth connections cause.
- Settings shows the input device and the output device that macOS uses. You can see at a glance that AirPods play sound while another microphone records.
- MicGuard has no files to edit and no command line tool. It keeps its settings in macOS defaults.
- MicGuard is in English, Polish, and Swedish. It follows the language order in System Settings.

## Modes

MicGuard has two modes. You choose the mode with the Auto Mode switch in Settings.

### Auto (default)

Auto mode protects your preferred microphone while devices connect and disconnect. After a device connects or disconnects, MicGuard waits for the devices to settle, 2 seconds by default. If you then switch the input in System Settings, MicGuard treats the switch as your choice. It saves the new device as your preferred microphone.

### Manual

Manual mode always switches back to your preferred microphone, whatever caused the switch. While the preferred microphone is disconnected, Manual mode switches back to the fallback microphone. To use Manual mode, turn off Auto Mode in Settings.

## Fallback microphone

If you pick a fallback microphone in Settings, MicGuard uses it while your preferred microphone is disconnected. When the preferred microphone reconnects, MicGuard switches back to it. For example, you can use an external microphone at your desk and the MacBook microphone in other places. In both places, AirPods do not take over the input.

In Auto mode, you can switch the input in System Settings while the preferred microphone is disconnected. If a fallback is set, your choice replaces the fallback. When the preferred microphone reconnects, MicGuard still switches back to it.

Without a fallback, MicGuard accepts any input that macOS picks until the preferred microphone reconnects. If you switch the input in System Settings during that time, your choice becomes the new preferred microphone. When the old preferred microphone reconnects, MicGuard stays on the new one.

## Settings in macOS defaults

MicGuard keeps all its settings in macOS defaults, in the `cz.szypowi.micguard` domain.

| Key                  | Purpose                                                                                             |
| -------------------- | --------------------------------------------------------------------------------------------------- |
| `preferredDevice`    | Exact name of your preferred input device                                                           |
| `fallbackDevice`     | Exact name of the input device to use while the preferred one is disconnected                       |
| `preferredDeviceUID` | Device UID saved with `preferredDevice`, used to pick between devices that share that name          |
| `fallbackDeviceUID`  | Device UID saved with `fallbackDevice`, used to pick between devices that share that name           |
| `mode`               | `auto` or `manual` (default: `auto`)                                                                |
| `settleSeconds`      | Seconds to wait after a device change before MicGuard treats a switch as yours (1-30, default: `2`) |
| `showMenuBarIcon`    | Show the menu bar icon (default: `true`). A change applies without a restart.                       |

A UID is the unique ID that CoreAudio gives each device. MicGuard fills in `preferredDeviceUID` and `fallbackDeviceUID` itself, so you do not need to set them. A UID key stays empty until MicGuard sees the device. A UID counts only together with the name saved next to it. If you write a new name with `defaults write`, the name wins over the old UID. A device that gets a new name reads as disconnected until you pick it again in Settings.

If the device with the saved UID is not connected, another device with the same name can stand in for it. A device saved as the fallback does not stand in for the preferred device, and the other way around. If the saved UID is not connected and more than one device with that name can stand in, none of them does.

If a setting has a name but an empty UID, MicGuard picks the current device among the devices with that name. If none of them is current, it picks the first one. Such a setting can come from an earlier version of MicGuard or from `defaults write`.

```bash
defaults read cz.szypowi.micguard                          # inspect
defaults write cz.szypowi.micguard settleSeconds -float 5  # tune settle period (no UI, applies live)
defaults delete cz.szypowi.micguard                        # reset everything
```

## Status broadcast

MicGuard posts its status for your own integrations, for example SketchyBar. Other apps can read this status, but they cannot control or query MicGuard.

MicGuard posts the distributed notification `cz.szypowi.micguard.statusChanged` at startup. A distributed notification is a macOS message that any app can observe. MicGuard posts it again each time the current input device changes, and each time the device is muted or unmuted.

The notification userInfo has two keys. The `device` key holds the device name. If there is no input device, `device` is an empty string. If the volume is 0 or the hardware mute flag is on, the `muted` key holds `"true"`. In all other cases, it holds `"false"`.

## Compatibility

MicGuard follows [semantic versioning](https://semver.org). Within 1.x, these stay compatible:

- The `cz.szypowi.micguard` defaults domain, with the keys and values in [Settings in macOS defaults](#settings-in-macos-defaults).
- The `cz.szypowi.micguard.statusChanged` notification and its userInfo, as [Status broadcast](#status-broadcast) describes them.

A change that breaks either of them ships as 2.0. New keys and new userInfo fields can arrive in a minor release, and existing keys keep their meaning. Log messages can change in any release.

## Debugging

MicGuard writes to the unified log with the subsystem `cz.szypowi.micguard`.

```bash
log stream --predicate 'subsystem == "cz.szypowi.micguard"' --level debug           # follow live
log show --predicate 'subsystem == "cz.szypowi.micguard"' --last 1h --info --debug  # past logs
```

In the fish shell, `log` is a built-in command. Use `/usr/bin/log` there.

Notes:

- When a Bluetooth device connects or disconnects, CoreAudio sends `DEVICE_LIST_CHANGED` and `DEFAULT_INPUT_CHANGED` two or three times for each event. Duplicate log lines are normal. The handlers are idempotent, so a second call changes nothing.
- macOS blocks a second copy of MicGuard through `LSMultipleInstancesProhibited`. If you start the binary `/Applications/MicGuard.app/Contents/MacOS/MicGuard` directly, macOS does not apply this check. Quit the running copy first. The binary writes to the unified log, so stderr stays empty.
- For development, `make dev` builds the app and starts it again. `make dev-stop` stops it.

Common issues:

| Problem                                         | What to do                                                                                                                                                                                                     |
| ----------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| MicGuard does not find the preferred microphone | MicGuard keeps watching while the preferred microphone is disconnected. When the microphone reconnects, MicGuard switches back to it. To protect the input until then, pick a fallback microphone in Settings. |
| MicGuard does not start at login                | Make sure that MicGuard is on in System Settings > General > Login Items & Extensions. Then turn Launch at Login off and on again in the MicGuard Settings window.                                             |
| You want to reset MicGuard                      | Run `defaults delete cz.szypowi.micguard`, then open MicGuard again. The current input device becomes the preferred microphone again.                                                                          |

## License

MIT
