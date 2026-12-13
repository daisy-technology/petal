<p align="center"><img src="docs/icon.png" width="128" alt="Petal icon"></p>

<h1 align="center">Petal</h1>

<p align="center">Name and color your Mac Desktops from the menu bar. Now in beta.</p>

<p align="center">
  <a href="https://daisy-technology.github.io/petal/">Website</a> ·
  <a href="https://github.com/daisy-technology/petal/releases/download/v0.2.0-beta.1/Petal.zip">Download</a> ·
  <a href="https://github.com/daisy-technology/petal/actions/workflows/ci.yml"><img src="https://github.com/daisy-technology/petal/actions/workflows/ci.yml/badge.svg?branch=dev" alt="CI"></a>
</p>

macOS calls every Space "Desktop 1", "Desktop 2" and gives you no way to rename them. Petal keeps a name and a color for each Desktop and shows the one you're on in the menu bar. Click the flower to see every Desktop on every display. In that list:

- click a Desktop to switch to it
- double-click to rename it
- press and hold to open Mission Control and drag the Desktop to a new place; Petal's list follows the real order
- click the dot to pick one of eight colors, or drag along the hue strip for any color

When you switch Desktops, Petal shows the new one's name in the middle of the screen for a moment. Petal also writes each Desktop's name in large, faint letters on its wallpaper, behind your windows. In Mission Control, Petal lays your names over the "Desktop 1, 2" labels in the bar at the top, and they follow the bar when it opens up. It also brings each name in front of the windows, so you can tell a Desktop filled by a big app. A colored Desktop also gets a thin edge in that color; picking a color turns the edge on. You can turn any of these off in the menu, and a slider sets how big the name is. Pick its font (Rounded, System, Serif, Monospaced, any family from Google Fonts, searched by name in the menu with each name drawn in its own font, or a font file of your own) and where it sits: the menu shows a small picture of the screen, and you click one of nine spots on it. Hold the slider and the name comes in front of your windows so you see the size change as you drag. You can also pick how the name comes in (Fade, Zoom, Slide or None) and how long that takes; Petal plays it once each time you change either.

Petal needs no account. Once a day it asks GitHub's release list whether a newer Petal is out; when one is, the top of the menu shows an "Update to …" button that downloads it in your browser. Turn that off with "Check for updates daily", or check yourself with "Check for Updates". Otherwise it goes online only when you open "Add from Google Fonts": it fetches Google's list of families (kept for a week in `~/Library/Caches/Petal`), a few-KB preview of each family you scroll past, and the font you pick, with no cookies kept. Fonts you add stay in `~/Library/Application Support/Petal/Fonts` and only Petal uses them. Naming and colors need no permissions. The first time you click a Desktop to switch to it, Petal asks for Accessibility access: macOS has no API for switching Desktops, so Petal presses your Mission Control shortcut (Control-arrow, or Control-number if you've turned those on) for you. The same access lets Petal find Mission Control's labels to cover them; without it they keep their own names, and the menu says so under the "Mission Control labels" switch. Because Petal isn't notarized yet, macOS may ask you to allow it again after an update.

## Install

Download [Petal.zip](https://github.com/daisy-technology/petal/releases/download/v0.2.0-beta.1/Petal.zip), unzip it and move Petal to Applications. This is a beta: please [report anything odd](https://github.com/daisy-technology/petal/issues). It runs on macOS 14 or later, on Apple silicon and Intel.

Petal isn't notarized yet, so macOS blocks the first launch. Open it once, then go to System Settings → Privacy & Security and click Open Anyway. You can also clear the quarantine flag in Terminal:

```sh
xattr -dr com.apple.quarantine /Applications/Petal.app
```

## What it can't do

Petal covers Mission Control's "Desktop 1, 2, 3" labels but doesn't change them: VoiceOver still reads the old names, and on macOS 26 and earlier, where the Dock draws Mission Control, the labels stay as they are. Changing the real labels means injecting code into the Dock or WindowManager with System Integrity Protection partly turned off. Petal won't go there. For the same reason Petal can't move a Desktop by itself: holding a row opens Mission Control, you drag the Desktop there, and Petal's list follows.

Petal reads Spaces through the same private SkyLight calls that WhichSpace and Spaceman use, because macOS has no public API for them. A future macOS update could break that. If it does, Petal shows "Desktop" in the menu bar and keeps your saved names.

Names on the wallpaper and colored edges are created the first time you visit a Desktop after Petal starts, so a Desktop you haven't opened since login doesn't show them in Mission Control yet.

## Build from source

You need Xcode 15 or later.

```sh
swift test                 # run the tests
scripts/package.sh 0.1.0   # build dist/Petal.app and dist/Petal.zip (universal)
open dist/Petal.app
```

`brand/petal.svg` is the logo. After changing it, run `swift scripts/make-icon.swift` to regenerate `Resources/AppIcon.icns` and `docs/icon.png`.

See [CONTRIBUTING.md](CONTRIBUTING.md) for the branch and release workflow.

## Command line: macOS, Windows and Ubuntu

`petal` is a small command line tool that names virtual desktops on all three systems. Download `petal-macos`, `petal-windows.exe` or `petal-linux` from the [latest release](https://github.com/daisy-technology/petal/releases).

```sh
petal list                 # every desktop, in order, with its name and id
petal set 2 Mail           # name desktop 2
petal set 2 ""             # back to the default name
```

Names live in one file per user, which `petal` owns: `~/Library/Application Support/Petal/labels.json` on macOS, `%APPDATA%\Petal\labels.json` on Windows, and `~/.config/petal/labels.json` on Linux. Set `PETAL_CONFIG_DIR` to use a different folder; Petal.app reads it too. After saving, `petal` copies the name to the system where it can:

| System | What changes | Limits |
|---|---|---|
| Windows 11 24H2 (build 26100.2605) or later | The name in Task View, through [winvd](https://github.com/Ciantic/VirtualDesktopAccessor) | Older builds, Windows 10 included, get an error and nothing is renamed. The virtual desktop interfaces are undocumented and change between builds. |
| Ubuntu with GNOME, X11 or Wayland | `org.gnome.desktop.wm.preferences workspace-names` | GNOME's overview doesn't show workspace names without an extension. |
| macOS | Nothing in the system. Petal.app shows the name. | See below. |

On macOS no API changes the "Desktop 1, 2" labels in Mission Control. `petal set` saves the name, and Petal.app picks it up at once and shows it in the menu bar, in a short notice in the middle of the screen when you switch Desktops, and over Mission Control's labels. `petal` never calls `SLSSpaceSetName` or `CGSSpaceSetName`: the Dock ignores the result, and the call overwrites the Space's id, which breaks "Assign To Desktop". Changing the real label means injecting code into the Dock with System Integrity Protection off, and Petal doesn't do that.

Build it with `cargo build --release` in `cli/`.

## License

MIT © 2026 [Daisy Technology](https://www.daisytechs.com/). If Petal saves you some clicks, you can [sponsor its development](https://github.com/sponsors/daisy-technology).
