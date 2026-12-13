<p align="center"><img src="Resources/AppIcon.png" width="128" alt="Keepers icon"></p>

<h1 align="center">Keepers</h1>

<p align="center">A fast, keyboard-driven photo sorting tool for <b>macOS and Windows</b>.<br>
Go through a folder of photos and send each one to the folders you choose (Album, Frame, Share, anything) with one key press.<br>
Photos are <b>moved, not copied</b>, so thousands of photos never get duplicated.</p>

---

## Why

Sorting a big shoot (a wedding, a trip, an event) usually means dragging files around in Finder or Explorer, or copying them into new folders and doubling the disk space. Keepers shows one photo at a time, full window. You press a key and the file moves into the right folder.

## Features

- **Your own sorting folders.** Set up 1–9 folders such as *Album*, *Frame* or *Share*. By default they're created next to your main photo folder; you can choose another place (even another drive) during setup, and move them later from settings.
- **Moves, never copies.** A photo is copied only if you put it in two or more sorting folders. Take it out of the last one and it moves back to where it came from.
- **Subfolders.** If your main folder has subfolders (e.g. *Haldi*, *Wedding*, *Reception*), Keepers asks whether the sorting folders should get the same subfolders, or whether all sorted photos should go in together. Subfolders can be nested as deep as you like (e.g. *Wedding/Ceremony/Rings*); the sidebar shows them as a tree you can fold, and each folder shows only the photos directly inside it.
- **Keyboard first.**
  | Key | Action |
  |---|---|
  | `←` `→` | Previous / next photo |
  | `1`–`9` | Move the photo into sorting folder 1–9 (press again to move it back) |
  | Your letters | Optional letter per folder, e.g. `A` for Album |
  | `Z` (or `⌘Z` / `Ctrl+Z`) | Undo the last move |
  | `⌘O` / `Ctrl+O` | Open another photo folder |
  | `⌘,` / `Ctrl+,` | Add or rename sorting folders |
  | `⌘R` / `Ctrl+R` | Refresh from disk |
- **Pinch to zoom** and two-finger pan on a trackpad or touchpad (on Windows, `Ctrl` + mouse wheel and dragging work too). Zooming loads the photo at its original resolution.
- **Original quality.** Files are moved byte for byte, never re-encoded or resized.
- **Mac and Windows share the same settings file**, so you can start sorting a folder on one and carry on with the other (e.g. on an external drive).
- **Sorted by time taken** (EXIF), so photos from different cameras appear in order.
- **Thumbnail strip** appears while you move between photos and fades away after 2 seconds.
- **Views** for *Main* (everything, with tags showing where each photo went) and for each sorting folder.
- Handles thousands of photos: only the photos near the current one are loaded.
- Supports JPEG, HEIC, PNG and TIFF.

## Install

### Windows

Download `Keepers-windows-x64.zip` (or `-arm64` for ARM PCs) from the [Releases](https://github.com/kshitishsorte/Keepers/releases) page, unzip it and run `Keepers.exe`. Nothing else needs to be installed. Windows 10 or 11.

The app isn't code-signed, so the first time Windows SmartScreen may say *“Windows protected your PC”*: click **More info → Run anyway**.

To build it yourself, install the [.NET 10 SDK](https://dotnet.microsoft.com/download) and run:

```powershell
dotnet publish windows/Keepers.Win -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o out
```

### macOS

Download `Keepers-macos.zip` from the [Releases](https://github.com/kshitishsorte/Keepers/releases) page, unzip it and drag **Keepers.app** into **Applications**. It runs on Apple silicon and Intel Macs with macOS 14 or later.

The app isn't notarized by Apple, so the first time macOS says it *“can’t be opened”* or *“can’t check it for malicious software”*. To allow it once:

1. Try to open Keepers, then click **Done** (or **OK**).
2. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Keepers.
3. Confirm with your password. After that it opens normally.

Or in Terminal: `xattr -dr com.apple.quarantine /Applications/Keepers.app`

**Build it yourself** (needs Apple's Swift toolchain: Xcode or the Command Line Tools):

```bash
xcode-select --install          # only if you don't have Xcode or the Command Line Tools
git clone https://github.com/kshitishsorte/Keepers.git
cd Keepers
./build-app.sh                  # builds /Applications/Keepers.app
```

To build somewhere else: `APP_DIR=~/Desktop ./build-app.sh`. For one app that runs on both Apple silicon and Intel: `UNIVERSAL=1 ./build-app.sh`.

## Protection from other apps

While Keepers runs, other apps can't easily look into it or take it over.

**Both systems**
- **Hidden from screen capture.** Other apps' screenshots, screen recordings and screen sharing leave Keepers' window out. This also hides it from *your own* screenshots, so it can be turned off: on a Mac, **Keepers menu → Hide Keepers from Screen Capture**; on Windows, click the icon at the top left of the window (or press `Alt+Space`) → **Hide Keepers from screen capture**. It's on by default.

**macOS**
- Built with Apple's *hardened runtime* and no exceptions: other programs can't inject code into Keepers, attach a debugger to it or read its memory.
- Limit: on macOS 15.4 and later, apps that use Apple's newer screen capture method can still record windows that ask to be hidden, so on a Mac this is best effort.

**Windows**
- Other programs running as you can't read or write Keepers' memory, start code inside it, copy its handles or attach a debugger. Task Manager can still see it and end it.
- Global hooks, AppInit DLLs and other "extension point" DLLs are blocked from loading into Keepers, as are DLLs from network shares and low-trust folders.
- Keepers turns off the .NET diagnostics channel and ignores outside .NET startup hooks and profilers, restarting itself once at launch with a clean environment to do so.
- Two Windows protections are left off because they break the app: *block dynamic code* (.NET compiles code as it runs) and *Microsoft-signed DLLs only* (graphics drivers and the HEIC photo codec come from other publishers).

**What no app can stop:** software running as administrator or root, malware already in control of the computer, or someone who changes the Keepers files on disk. Accessibility tools you've allowed (screen readers, automation apps) can still read what's on screen.

## How files are organised

Say you pick `~/Pictures/Trip` as the main folder and create *Album* and *Frame*:

```
Pictures/
├── Trip/              ← main folder (unsorted photos stay here)
│   ├── Day 1/
│   │   └── Beach/
│   └── Day 2/
├── Album/             ← created by Keepers
│   ├── Day 1/         ← only with "keep the same subfolders"
│   │   └── Beach/
│   └── Day 2/
└── Frame/
```

- **Keep the same subfolders:** `Trip/Day 1/Beach/IMG_1.jpg` → `Album/Day 1/Beach/IMG_1.jpg`
- **All together:** `Trip/Day 1/IMG_1.jpg` → `Album/IMG_1.jpg`. If another subfolder already put an `IMG_1.jpg` there, the new one is named after the full subfolder path, e.g. `Album/Day 1 - Beach - IMG_1.jpg`. Keepers remembers where every photo came from and restores the original name when you move it back.

### Choosing where sorted photos go

During setup, **Where sorted photos go → Change…** puts the sorting folders somewhere else, e.g. `D:\Sorted\Album` instead of next to `Trip`. It can't be inside the main folder. Later, **Sorting folders → Move…** moves them (and every photo in them) to a new place; moving to another drive copies the photos first, then removes the originals (on Windows it also checks the copy before removing anything).

If the destination is on the same drive as the main folder, it's saved relative to it, so it keeps working when the drive is opened on the other OS. If Keepers can't find it (drive unplugged, or a path from the other OS), it says so and asks you to **Locate…** the folder. Nothing is moved until then.

Settings are stored in a hidden `.keepers.json` file inside the main folder, so they move with the folder.

### Safety

- Keepers never overwrites a file. If the destination already exists, it stops and tells you.
- Removing a duplicate copy sends it to the **Trash** (Mac) or **Recycle Bin** (Windows), not straight to permanent deletion.
- A sorting folder can only be removed in settings once it's empty.

## Development

The Mac app is Swift/SwiftUI; the Windows app is C#/WPF. Both follow the same rules and are checked by the same list of tests.

```
Sources/                      macOS
├── KeepersCore/              file-moving rules, scanning, settings (no UI)
├── Keepers/                  SwiftUI app
└── CoreCheck/                self-test for the file rules
windows/                      Windows
├── Keepers.Core/             the same rules in C#
├── Keepers.Win/              WPF app
└── Keepers.CoreCheck/        the same self-test, plus Mac-file compatibility checks
Tools/make-icon.swift         draws the app icon (.icns, .png, .ico)
.github/workflows/build.yml   builds Keepers.exe and Keepers.app on every push; tags (v*) publish a release
```

Windows file-rule checks:

```powershell
dotnet run -c Release --project windows/Keepers.CoreCheck -- "$env:TEMP\keepers-check"
```

Mac file-rule checks (on throwaway sample photos):

```bash
swift build -c release --product CoreCheck
.build/release/CoreCheck "$(mktemp -d)"
```

Try the app on sample photos without touching your own:

```bash
D=$(mktemp -d) && .build/release/CoreCheck "$D" --make-samples 25
open -n --env KEEPERS_FOLDER="$D/Photos" /Applications/Keepers.app
```

## License

MIT. See [LICENSE](LICENSE).
