<p align="center">
  <img src="docs/logo.svg" width="180" alt="pitchcam logo">
</p>

<h1 align="center">pitchcam</h1>

A Loom-style screen recorder for macOS, with a menu bar app and a terminal command (macOS 15+, Apple silicon).

- Records the **whole screen, a window, or an area you drag** on screen
- **Round face bubble** in a corner (drag it to move, double-click to resize)
- Records the **microphone you pick**, and optionally the computer's sound
- **Cursor plus animated click ripples** (blue = left click, orange = right click, a dot while you hold the button)
- 3‑2‑1 countdown, floating pause/stop pill (it does not appear in the video)
- Saves a compact **H.264 MP4** (CRF 20, voice volume evened out, capped at 4K width, `faststart`) to `~/Movies/pitchcam/`
- **Guided first-run setup**: a welcome window asks for each permission, shows when it's on and restarts PitchCam for you
- Ships as a signed, notarized **DMG with its own ffmpeg**, so nothing else needs installing

## Install from a DMG

If someone sent you `PitchCam-<version>.dmg`, you don't need to build anything:

1. Open the DMG and drag **PitchCam** into **Applications**.
2. Open PitchCam from Applications. It has no Dock icon; it lives in the menu bar as ⏺.
3. The **Welcome to PitchCam** window walks you through the Screen Recording, Camera and Microphone permissions. When
   it asks, click **Restart PitchCam**: macOS only turns on Screen Recording after a restart, and PitchCam comes right
   back to the same screen.

That's it. Click ⏺ in the menu bar to record. See [Using it](#using-it) for the menu and shortcuts.

## Build it on a new Mac

### 1. Install the tools

| What | Why | How |
|---|---|---|
| macOS 15 (Sequoia) or later, Apple silicon | ScreenCaptureKit features the app uses | — |
| Swift 6 toolchain (Xcode 16+ or its Command Line Tools) | builds the app | `xcode-select --install`, or install Xcode from the App Store |
| ffmpeg | compresses the recording into the final MP4 (not needed on a Mac that installs the [DMG](#share-a-signed-dmg-with-another-mac), which bundles its own) | `brew install ffmpeg` |

Check them:

```bash
swift --version
```

```bash
which ffmpeg
```

If you don't have Homebrew yet, get it from [brew.sh](https://brew.sh).

### 2. Get the code

```bash
git clone https://github.com/jmsalcido/pitchcam.git
```

```bash
cd pitchcam
```

### 3. Build and install the menu bar app

```bash
./make-app
```

This builds a release binary, puts it in `~/Applications/PitchCam.app`, signs it and opens it. Look for ⏺ in the menu
bar. To install somewhere else, pass the folder: `./make-app /Applications`.

Or just use it from the terminal (it builds on first run):

```bash
./pitchcam --help
```

### 4. Grant permissions

The first time, macOS asks for **Screen Recording**, **Camera** and **Microphone** access:

- **Menu bar app** — the first launch opens a **Welcome to PitchCam** window that asks for each permission in turn
  and shows when it's on. Screen Recording only takes effect after PitchCam restarts: the window has a **Restart
  PitchCam** button that reopens it right where you left off. Open the window again anytime with **Setup &
  Permissions…** in the menu (it reads **Finish Setup…** while something is still off).
- **Terminal** — the prompts are for your terminal app (Terminal, iTerm, Ghostty…). Allow them, then quit and reopen
  the terminal.

You can review them later in **System Settings → Privacy & Security**.

### About code signing

`make-app` signs with your first **Apple Development** or **Developer ID Application** certificate if the Mac has one
(sign in to Xcode → Settings → Accounts to get a free Apple Development one). With a real identity, macOS remembers the
permissions across rebuilds. Without one it signs ad hoc, and you may need to grant the permissions again after each
rebuild — if a permission seems stuck, remove PitchCam from the list in Privacy & Security and add it again.

### Share a signed DMG with another Mac

`make-dmg` builds a `PitchCam.dmg` that opens on any Apple silicon Mac with macOS 15+ without a Gatekeeper warning.
The app inside carries its own ffmpeg, so the other Mac needs no Homebrew and no `brew install ffmpeg`.

First build that ffmpeg once (it downloads the pinned FFmpeg and x264 sources, checks them and compiles for a few
minutes; needs `brew install nasm`):

```bash
./build-ffmpeg
```

It links only macOS system libraries and ends up in `.build/ffmpeg/`. Signing needs a **Developer ID Application**
certificate (paid Apple Developer account) and, once per Mac, notarization credentials saved in the keychain:

```bash
xcrun notarytool store-credentials pitchcam-notary --apple-id <your-apple-id> --team-id <your-team-id>
```

It asks for an app-specific password (create one at appleid.apple.com). Then:

```bash
./make-dmg
```

This copies in the bundled ffmpeg and its license, signs everything with the hardened runtime, wraps it in
`dist/PitchCam-<version>.dmg`, sends it to Apple for notarization and staples the result. Use
`./make-dmg --no-notarize` for a quick signed-only build. The certificate and password stay in your keychain; nothing
secret is stored in the repo, and `dist/`, `*.dmg` and `*.p12` are git-ignored.

## Using it

### Menu bar app

Click ⏺ in the menu bar to record an **area, a whole screen or a window**, and to pick the **camera, mic,
bubble size/corner, computer sound and countdown** (it remembers your picks). The icon turns into a red timer while
recording; open it again for Pause, Restart, Stop & Save or Discard. Turn on **Open at Login** from the same menu, and
review permissions with **Setup & Permissions…**.

Shortcuts that work from any app:

| | |
|---|---|
| `⌃⌥⌘R` | record an area · stop & save while recording |
| `⌃⌥⌘S` | record the screen under the pointer · stop & save while recording |
| `⌃⌥⌘P` | pause / resume |

### Terminal

```bash
./pitchcam            # menus: what to record → mic → camera
./pitchcam --area     # straight to drag-to-select
./pitchcam --list     # screens, windows, mics, cameras
./pitchcam --help     # every option
```

While recording: `space` pause/resume · `r` restart · `q` / Enter / Ctrl‑C stop & save.

Example with everything set up front:

```bash
./pitchcam --area --mic "External" --cam "C920" --corner br --bubble l
```

Useful options: `--system-audio`, `--out DIR`, `--fps N`, `--crf N`, `--fast`, `--keep-raw`, `--no-countdown`.

## Project layout

```
Package.swift            Swift package (one executable target, embeds Support/Info.plist into the binary)
Sources/pitchcam/        all the code: recorder, menu bar, overlays, ffmpeg compressor, CLI options
Support/Info.plist       usage strings for the terminal build (camera/mic)
Support/App-Info.plist   Info.plist for PitchCam.app (menu bar only, no Dock icon)
Support/AppIcon.icns     app icon
Support/PitchCam.entitlements  camera/mic entitlements for the hardened-runtime (DMG) build
build-ffmpeg             build the self-contained ffmpeg that make-dmg bundles
make-app                 build + sign + install + open PitchCam.app
make-dmg                 build + sign + notarize dist/PitchCam-<version>.dmg for another Mac
pitchcam                 build (if needed) + run the terminal command
```

For a debug build without installing anything:

```bash
swift build
```

## Credits

PitchCam encodes recordings with [FFmpeg](https://ffmpeg.org) and [x264](https://www.videolan.org/developers/x264.html).
Both are free software under the GNU General Public License, version 2 or later. The DMG build bundles an `ffmpeg`
compiled by `build-ffmpeg` from the exact sources pinned there (`--enable-gpl --enable-libx264`) and ships their license
text as `PitchCam.app/Contents/Resources/ffmpeg-LICENSE.txt`, with the versions and source links. The menu bar's
**About PitchCam** and `./pitchcam --help` show these credits too. FFmpeg is a trademark of Fabrice Bellard.

## Troubleshooting

- **"ffmpeg is needed to save recordings"** — only happens with a `make-app` build (the DMG carries its own). Run
  `brew install ffmpeg`; the alert's **Copy Install Command** button puts that command on the clipboard. PitchCam
  finds it in the usual Homebrew locations without a restart.
- **Black or empty recording** — Screen Recording permission is missing or hasn't taken effect yet. In the menu bar app
  choose **Finish Setup…** (or **Setup & Permissions…**), turn it on and click **Restart PitchCam**. In the terminal,
  allow your terminal app, then quit and reopen it.
- **Can't find the welcome window** — PitchCam has no Dock icon, so the window can end up behind other apps. Bring it
  back from the ⏺ menu → **Setup & Permissions…** (or **Finish Setup…**).
- **Build fails with an SDK or Swift version error** — update Xcode / Command Line Tools; if you have several, point to
  the right one with `sudo xcode-select -s /Applications/Xcode.app`.
