<p align="center"><img src="Resources/AppIcon.png" width="128" alt="Keepers icon"></p>

<h1 align="center">Keepers</h1>

<p align="center">A fast, keyboard-driven photo sorting tool for macOS.<br>
Go through a folder of photos and send each one to the folders you choose (Album, Frame, Share, anything) with one key press.<br>
Photos are <b>moved, not copied</b>, so thousands of photos never get duplicated.</p>

---

## Why

Sorting a big shoot (a wedding, a trip, an event) usually means dragging files around in Finder or copying them into new folders and doubling the disk space. Keepers shows one photo at a time, full window. You press a key and the file moves into the right folder.

## Features

- **Your own sorting folders.** Set up 1–9 folders such as *Album*, *Frame* or *Share*. They're created next to your main photo folder.
- **Moves, never copies.** A photo is copied only if you put it in two or more sorting folders. Take it out of the last one and it moves back to where it came from.
- **Subfolders.** If your main folder has subfolders (e.g. *Haldi*, *Wedding*, *Reception*), Keepers asks whether the sorting folders should get the same subfolders, or whether all sorted photos should go in together.
- **Keyboard first.**
  | Key | Action |
  |---|---|
  | `←` `→` | Previous / next photo |
  | `1`–`9` | Move the photo into sorting folder 1–9 (press again to move it back) |
  | Your letters | Optional letter per folder, e.g. `A` for Album |
  | `Z` or `⌘Z` | Undo the last move |
  | `⌘O` | Open another photo folder |
  | `⌘,` | Add or rename sorting folders |
  | `⌘R` | Refresh from disk |
- **Pinch to zoom** and two-finger pan, like any Mac app. Zooming loads the full-resolution image.
- **Sorted by time taken** (EXIF), so photos from different cameras appear in order.
- **Thumbnail strip** appears while you move between photos and fades away after 2 seconds.
- **Views** for *Main* (everything, with tags showing where each photo went) and for each sorting folder.
- Handles thousands of photos: only the photos near the current one are loaded.
- Supports JPEG, HEIC, PNG and TIFF.

## Install

Requires macOS 14 or later and Apple's Swift toolchain (Xcode or the Command Line Tools).

```bash
xcode-select --install          # only if you don't have Xcode or the Command Line Tools
git clone https://github.com/kshitishsorte/Keepers.git
cd Keepers
./build-app.sh                  # builds /Applications/Keepers.app
```

To build somewhere else: `APP_DIR=~/Desktop ./build-app.sh`.

## How files are organised

Say you pick `~/Pictures/Trip` as the main folder and create *Album* and *Frame*:

```
Pictures/
├── Trip/              ← main folder (unsorted photos stay here)
│   ├── Day 1/
│   └── Day 2/
├── Album/             ← created by Keepers
│   ├── Day 1/         ← only with "keep the same subfolders"
│   └── Day 2/
└── Frame/
```

- **Keep the same subfolders:** `Trip/Day 1/IMG_1.jpg` → `Album/Day 1/IMG_1.jpg`
- **All together:** `Trip/Day 1/IMG_1.jpg` → `Album/IMG_1.jpg`. If another subfolder already put an `IMG_1.jpg` there, the new one is saved as `Album/Day 2 - IMG_1.jpg`. Keepers remembers where every photo came from and restores the original name when you move it back.

Settings are stored in a hidden `.keepers.json` file inside the main folder, so they move with the folder.

### Safety

- Keepers never overwrites a file. If the destination already exists, it stops and tells you.
- Removing a duplicate copy sends it to the **Trash**, not straight to permanent deletion.
- A sorting folder can only be removed in settings once it's empty.

## Development

```
Sources/
├── KeepersCore/   file-moving rules, scanning, settings (no UI)
├── Keepers/       SwiftUI app
└── CoreCheck/     self-test for the file rules
Tools/make-icon.swift   draws the app icon
```

Run the file-rule checks (on throwaway sample photos):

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
