<div align="center">

<img src="docs/icon.png" width="112" alt="">

# Cablecar

**Run iOS apps on a real iPhone or iPad, and see what Xcode's symbol copy is doing, from your Mac's menu bar.**

[![Latest release](https://img.shields.io/github/v/release/WynyardGroveLabs/cablecar?label=release&color=1f6f63)](https://github.com/WynyardGroveLabs/cablecar/releases/latest) [![macOS 14 or later](https://img.shields.io/badge/macOS-14%20or%20later-1f6f63)](#requirements) [![MIT license](https://img.shields.io/badge/license-MIT-1f6f63)](LICENSE)

[Install](#install) · [Speed](#speed) · [Command line](#command-line) · [Good to know](#good-to-know)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel.png" width="744" alt="Two views of the Cablecar panel. Left: symbols being copied from an iPhone, with size, speed and time left. Right: an app being installed on the iPhone, with Build, Install and Open steps.">
</picture>

</div>

The cable car shows what is happening. Symbols ride from your phone to your Mac; your app rides from your Mac to your phone.

- **Run without the Xcode window.** Pick a project and a device, then press Run. Cablecar builds, installs and opens your app, without waiting for symbols.
- **See the symbol copy.** Size, speed, time left, and whether you're on Wi-Fi or a slow cable. It can start the copy as soon as you plug in.
- **Skip the waiting.** Cablecar can build each time you save, and skips builds and installs that wouldn't change anything.
- **Use it from the terminal.** The app is built on one Python script with no dependencies, which also works by itself.

It runs alongside Xcode and uses Xcode's own compiler and signing.

## Install

Download `Cablecar.zip` from the [latest release](https://github.com/WynyardGroveLabs/cablecar/releases/latest), unzip it, move Cablecar to your Applications folder, and open it. It has no window or Dock icon: look for the cable car in your menu bar. It is signed with a Developer ID and notarized by Apple.

**To update,** quit Cablecar from its panel, then replace the app with the one from the latest release. It doesn't update itself or tell you about new versions; to hear about them, choose Watch → Custom → Releases at the top of this page.

<details>
<summary>Or build it from source</summary>

```sh
git clone https://github.com/WynyardGroveLabs/cablecar.git
cd cablecar
./build.sh
mkdir -p ~/Applications && cp -R build/Cablecar.app ~/Applications/
open ~/Applications/Cablecar.app
```

</details>

### Requirements

- macOS 14 or later
- Xcode, opened at least once. Developed with Xcode 27.3; copying symbols needs 16.3 or later.
- A paired device with Developer Mode on, and a project that already has signing set up

## Speed

New in version 1.2:

- **Nothing changed? Nothing rebuilt.** If no file has changed, Run skips the build. If that exact build is still on your device, it skips the install too, and just opens the app.
- **Build ahead when I save.** Turn this on and Cablecar builds in the background each time you save, so Run only has to install. It pauses in Low Power Mode.

<img src="docs/speed.svg" width="760" alt="Seconds to wait, without Cablecar compared with it. Run again with nothing changed: 3.6 to 0.8. Run after an edit, with build ahead on: 6.2 to 2.4. Build step with nothing changed: 1.6 to 0.04. Loading a project's schemes: 1.1 to 0.04.">

<sub>Without Cablecar means running <code>xcodebuild</code> and <code>devicectl</code> yourself in Terminal, not Xcode's Run button. Medians on an M5 MacBook Pro and an iPhone 18 Pro Max over USB 2, with Xcode 27.3 and two small apps. Both include opening the app on the phone, about 0.4 s of the 0.8 s. Yours will differ.</sub>

Compiling itself takes as long as it does in Xcode; the gain is in not waiting for it. Cablecar skips a build only when it can tell that everything the build read is in your project's folder and unchanged. Projects with script phases (Flutter, React Native and CocoaPods, for example), or that use files from elsewhere, always get a real build. `cablecar run --rebuild` forces one.

## Why symbols take so long

After each iOS update, Xcode copies several gigabytes of system symbols from your device. Over Wi-Fi that can take a very long time, and Xcode doesn't tell you that Wi-Fi is the reason.

Cablecar can't make the connection itself faster, but it tells you when the cable is what's slow. Many charging cables, including those that come with iPhones, only run at USB 2 speed, even with a Pro iPhone that supports USB 3.

You need symbols for debugging and reading crashes. Cablecar's Run builds for a generic iOS device and installs with `devicectl`, so it doesn't ask for them.

## Command line

The app uses the [`cablecar`](cablecar) script. Copy it anywhere on your `PATH`.

| Command | What it does |
|---|---|
| `cablecar status` | Connection and symbol state for each device (`--json` for scripts) |
| `cablecar watch` | Live progress of a copy, with a notification at the end |
| `cablecar prep` | Copy symbols without opening Xcode. USB only unless you add `--wifi` |
| `cablecar run [PROJECT]` | Build, install and launch. `--console` streams the app's output; `--rebuild` takes no shortcuts |
| `cablecar schemes [PROJECT]` | List a project's schemes as JSON |
| `cablecar agent install` | Copy automatically on plug-in, without the menu bar app |
| `cablecar agent uninstall` | Remove that background job |

Use either the agent or the app's "Copy symbols when I plug in" option, not both.

## Good to know

- Builds go in `~/Library/Caches/cablecar`, separate from Xcode's, so the first build of each project is a full one.
- The expected copy size is an estimate based on your last finished copy.
- Cablecar does not replace Xcode. It needs Xcode's compiler, SDKs and signing, and has no debugger.
- Early version: tested on few devices and projects.

## Contributing

Bug reports and pull requests are welcome. If something breaks, please [open an issue](https://github.com/WynyardGroveLabs/cablecar/issues/new) with your macOS, Xcode and iOS versions, and what `cablecar status` prints.

| File | What's in it |
|---|---|
| [`cablecar`](cablecar) | The command-line tool, which does all the work |
| [`main.swift`](main.swift), [`Panel.swift`](Panel.swift), [`Scene.swift`](Scene.swift) | The menu bar app: model, panel and cable car drawing |
| [`test_cablecar.py`](test_cablecar.py) | Tests for when a build can be skipped. Run `python3 test_cablecar.py` |
| [`build.sh`](build.sh) | Builds the app into `build/` |

## License

[MIT](LICENSE). Cablecar is not affiliated with Apple.
