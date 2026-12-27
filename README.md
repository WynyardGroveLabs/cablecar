# Cablecar

A small Mac menu bar app and command-line tool that runs alongside Xcode. It shows what "Copying OS library symbols" is doing, and builds, installs and launches your app on a real iPhone or iPad without the Xcode window.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel.png" width="360" alt="Cablecar panel: a cable car travels between an iPhone and a Mac, above a device list and a Run button">
</picture>

The cable car shows what is happening. Symbols ride from your phone to your Mac; your app rides from your Mac to your phone.

## Why

After each iOS update, Xcode copies several gigabytes of system symbols from your device. Over Wi-Fi that can take a very long time, and Xcode doesn't tell you that Wi-Fi is the reason.

Cablecar shows the connection type, speed and time left, and can start the copy as soon as you plug in. It can't make a Wi-Fi copy faster: use a USB cable, ideally a USB 3 one if your device supports it.

You need symbols for debugging and reading crashes. Cablecar's Run builds for a generic iOS device and installs with `devicectl`, so it doesn't ask for them.

## Requirements

- macOS 14 or later
- Xcode, opened at least once. Developed with Xcode 27.3; copying symbols needs 16.3 or later.
- A paired device with Developer Mode on, and a project that already has signing set up

## Install

Build from source:

```sh
git clone https://github.com/WynyardGroveLabs/cablecar.git
cd cablecar
./build.sh
mkdir -p ~/Applications && cp -R build/Cablecar.app ~/Applications/
open ~/Applications/Cablecar.app
```

Or download `Cablecar.zip` from [Releases](https://github.com/WynyardGroveLabs/cablecar/releases). The app is not notarized by Apple, so macOS blocks the downloaded copy at first. To allow it, try to open it, then go to System Settings → Privacy & Security and choose Open Anyway.

## Command line

The app uses the `cablecar` script, which also works by itself. Copy it anywhere on your `PATH`.

| Command | What it does |
|---|---|
| `cablecar status` | Connection and symbol state for each device (`--json` for scripts) |
| `cablecar watch` | Live progress of a copy, with a notification at the end |
| `cablecar prep` | Copy symbols without opening Xcode. USB only unless you add `--wifi` |
| `cablecar run [PROJECT]` | Build, install and launch. `--console` streams the app's output |
| `cablecar schemes [PROJECT]` | List a project's schemes as JSON |
| `cablecar agent install` | Copy automatically on plug-in, without the menu bar app |
| `cablecar agent uninstall` | Remove that background job |

Use either the agent or the app's "Copy symbols when plugged in" option, not both.

## Good to know

- Builds go in `~/Library/Caches/cablecar`, separate from Xcode's, so the first build of each project is a full one.
- The expected copy size is an estimate based on your last finished copy.
- Cablecar does not replace Xcode. It needs Xcode's compiler, SDKs and signing, and has no debugger.
- Early version: copying over USB, and installing and launching on a device, have had little testing. Please open an issue if something breaks.

## License

[MIT](LICENSE)

Cablecar is not affiliated with Apple.
