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

Release candidates ship only as GitHub pre-releases. The [tap README](https://github.com/pszypowicz/homebrew-tap#micguard) tells you how to move to `micguard` from the old `mic-guard` and `micguard@beta` casks.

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

You change most settings in the Settings window. To open it, click the menu bar icon and choose Settings. You can also open MicGuard again, for example from Finder or with `open -a MicGuard`. If MicGuard is already running, it then shows Settings. If you hide the menu bar icon in Settings, this is the way back.

### Features

- MicGuard runs in the background as a menu bar app with a shield and microphone icon. You can hide the icon in Settings.
- It reverts the input switches that Bluetooth connections cause.
- Settings shows the default input device and the default output device. For example, you can make sure that macOS plays sound through AirPods and records from another microphone.
- MicGuard has no files to edit and no command line tool. It keeps its settings in macOS defaults.
- MicGuard is in English, Polish, and Swedish. It follows the language order in System Settings.

## Modes

MicGuard has two modes. You choose the mode with the Auto Mode switch in Settings.

### Auto (default)

Auto mode protects your preferred microphone while devices connect and disconnect. After a device connects or disconnects, MicGuard waits for the devices to settle. This settle period is 2 seconds by default. A switch that MicGuard reverts starts the settle period again. After the settle period, MicGuard treats a switch to an input that was already connected as your choice, for example a switch in System Settings. It saves that device as your preferred microphone.

### Manual

Manual mode switches back to your preferred microphone, whatever caused the switch. While the preferred microphone is disconnected, Manual mode switches back to the fallback microphone. If neither microphone is connected, Manual mode accepts the current input. To use Manual mode, turn off Auto Mode in Settings.

## Fallback microphone

If you pick a fallback microphone in Settings, MicGuard uses it while your preferred microphone is disconnected. When the preferred microphone reconnects, MicGuard switches back to it. For example, you can use an external microphone at your desk and the MacBook microphone in other places. In both places, AirPods do not take over the input.

In Auto mode, after the devices settle, you can switch the input in System Settings while the preferred microphone is disconnected. If a fallback is set, your choice replaces the fallback. When the preferred microphone reconnects, MicGuard still switches back to it.

Without a fallback, MicGuard accepts any input that macOS picks until the preferred microphone reconnects. In Auto mode, a switch that you make in System Settings during that time becomes the new preferred microphone. When the old preferred microphone reconnects, MicGuard stays on the new one. Manual mode does not change the saved preferred microphone.

## Settings in macOS defaults

MicGuard keeps its settings in macOS defaults, in the `cz.szypowi.micguard` domain. macOS keeps the Launch at Login state.

| Key                  | Purpose                                                                                             |
| -------------------- | --------------------------------------------------------------------------------------------------- |
| `preferredDevice`    | Exact name of your preferred input device                                                           |
| `fallbackDevice`     | Exact name of the input device to use while the preferred one is disconnected                       |
| `preferredDeviceUID` | Device UID saved with `preferredDevice`, used to pick between devices that share that name          |
| `fallbackDeviceUID`  | Device UID saved with `fallbackDevice`, used to pick between devices that share that name           |
| `mode`               | `auto` or `manual` (default: `auto`)                                                                |
| `settleSeconds`      | Seconds to wait after a device change before MicGuard treats a switch as yours (1-30, default: `2`) |
| `showMenuBarIcon`    | Show the menu bar icon (default: `true`). A change applies without a restart.                       |

A UID is the unique ID that CoreAudio gives each device. MicGuard fills in `preferredDeviceUID` and `fallbackDeviceUID` itself, so you do not need to set them. A UID key stays empty until MicGuard can tell which connected device has the saved name. A UID counts only together with the name saved next to it.

If you write a new name with `defaults write`, the name wins over the old UID. MicGuard reads the device names at startup. After you write a new name, quit MicGuard and open it again. A device that gets a new name reads as disconnected until you pick it again in Settings.

If the device with the saved UID is not connected, another device with the same name can stand in for it. A device saved as the fallback does not stand in for the preferred device, and the other way around. If the saved UID is not connected and more than one device with that name can stand in, none of them does.

If a setting has a name but an empty UID, MicGuard picks the current device among the devices with that name. If none of them is current, it picks the first one. Such a setting can come from an earlier version of MicGuard or from `defaults write`.

```bash
defaults read cz.szypowi.micguard                          # inspect
defaults write cz.szypowi.micguard settleSeconds -float 5  # tune settle period (no UI, applies live)
defaults delete cz.szypowi.micguard                        # reset all settings except Launch at Login
```

## Status broadcast

MicGuard posts its status for your own integrations, for example SketchyBar. The notification goes one way. Other apps can listen to it, but MicGuard has no command or status request that they can send.

MicGuard posts the distributed notification `cz.szypowi.micguard.statusChanged` at startup. A distributed notification is a macOS message that any app can observe. MicGuard posts it again after the current input device changes, and after the volume or the mute flag of that device changes. MicGuard combines changes that come close together into one notification. Two notifications in a row can carry the same values.

Each notification has a `userInfo` dictionary with two string values. The `device` key holds the name of the input device. If there is no input device, `device` is an empty string. If the input volume is 0 or the hardware mute flag of the input device is on, the `muted` key holds `"true"`. In all other cases, it holds `"false"`.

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

- When a Bluetooth device connects or disconnects, CoreAudio can send `DEVICE_LIST_CHANGED` and `DEFAULT_INPUT_CHANGED` several times for each event. Duplicate log lines are normal. Each `DEVICE_LIST_CHANGED` starts the settle period again.
- macOS blocks a second copy of MicGuard through `LSMultipleInstancesProhibited`. If you start the binary `/Applications/MicGuard.app/Contents/MacOS/MicGuard` directly, macOS does not apply this check. Quit the running copy first. The binary writes its log messages to the unified log.
- For development, `make dev` builds the app and starts it again. `make dev-stop` stops it.

Common issues:

| Problem                                         | What to do                                                                                                                                                                                                     |
| ----------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| MicGuard does not find the preferred microphone | MicGuard keeps watching while the preferred microphone is disconnected. When the microphone reconnects, MicGuard switches back to it. To protect the input until then, pick a fallback microphone in Settings. |
| MicGuard does not start at login                | Make sure that MicGuard is on in System Settings > General > Login Items & Extensions. Then turn Launch at Login off and on again in the MicGuard Settings window.                                             |
| You want to reset MicGuard                      | Quit MicGuard and run `defaults delete cz.szypowi.micguard`. Then open MicGuard again. The current input device becomes the preferred microphone again. Launch at Login does not change.                       |

## License

MIT
