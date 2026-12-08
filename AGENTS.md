# AGENTS.md

Guidance for coding agents working in this repository. For user-facing docs, see [README.md](README.md).

## What this is

pitchcam is a screen recorder for macOS (macOS 15+, Apple silicon). It records the screen, a window or a dragged
area, with a round webcam bubble, the microphone, optional system audio and animated click ripples. One Swift
executable has two front ends:

- **Menu bar app** (`PitchCam.app`, `LSUIElement`, no Dock icon). It runs when launched as a `.app` with no
  arguments, or with `--menubar`.
- **Terminal command** (`./pitchcam [options]`). It runs in every other case.

Both front ends drive the same `RecordingSession`.

## Build and run

```bash
swift build                 # debug build, installs nothing
swift build -c release      # release build used by the scripts
./pitchcam --help           # builds if needed, then runs the CLI
./pitchcam --list           # screens, windows, mics, cameras (no recording)
./make-app                  # builds, installs ~/Applications/PitchCam.app, signs it, (re)launches it
```

- There are **no tests** and no linter. "Done" means `swift build` passes with no new warnings.
- Runtime dependency: `ffmpeg` only (durations and track counts come from AVFoundation, not ffprobe).
  `Compressor.tool(_:)` looks first next to the executable (`PitchCam.app/Contents/MacOS/ffmpeg`, bundled by
  `make-dmg`), then in `/opt/homebrew/bin`, `/usr/local/bin` and `/usr/bin`. Without one, the menu bar app shows
  install instructions at launch.
- `./build-ffmpeg` downloads pinned FFmpeg/x264 sources and compiles a static, GPL ffmpeg into `.build/ffmpeg/` (a few
  minutes, needs `nasm`). Don't run it unless asked. When you bump the pinned versions, `Credits` picks them up from the
  generated `LICENSE.txt`.
- Recording needs Screen Recording, Camera and Microphone permissions that a person grants in System Settings.
  An agent usually cannot exercise a real recording, so say so instead of claiming a capture change was verified.
- `./make-app` kills any running `PitchCam` and opens a new one. Don't run it unless asked.
- `./make-dmg` builds a Developer ID–signed, notarized `dist/PitchCam-<version>.dmg` (hardened runtime with
  `Support/PitchCam.entitlements`). Notarization uploads to Apple and needs the owner's keychain profile, so don't run it
  unless asked; `--no-notarize` signs only. Never commit `dist/`, DMGs, certificates or notary credentials.

## Layout

All code is in `Sources/pitchcam/` (one target, no modules):

| File | Role |
|---|---|
| `main.swift` | Entry point. Chooses menu bar mode or terminal mode. |
| `MenuBar.swift` | `MenuBarController`: status item, menus, global shortcuts, Open at Login (`SMAppService`). |
| `Onboarding.swift` | First-run welcome window (SwiftUI in an `NSWindow`): permissions with live status, restart for Screen Recording. |
| `AppController.swift` | Terminal front end: numbered menus, live status line, single-key controls. |
| `Options.swift` | CLI flags (`Options.parse`, `Options.usage`). Update `usage` when you add a flag. |
| `Prefs.swift` | Menu bar choices kept in `UserDefaults`. |
| `Session.swift` | `RecordingSession`: on-screen chrome, countdown, pause/restart/stop, final encode. Has no UI policy. |
| `Recorder.swift` | One `SCStream` per session. Writes HEVC `.mov` segments through `SCRecordingOutput`. Pausing ends a segment. |
| `Compressor.swift` | ffmpeg pass: concatenates segments into H.264/AAC MP4 (CRF, loudnorm, `+faststart`). |
| `Targets.swift` | Builds `CaptureTarget`s (display, window, region). Shared by both front ends. |
| `Devices.swift` | Mic/camera discovery, `Geo` coordinate helpers, `CaptureTarget`. |
| `CameraBubble.swift`, `ClickOverlay.swift`, `ControlPill.swift`, `Countdown.swift`, `RegionSelector.swift` | Overlay windows. |
| `UIKitBits.swift` | `Overlay` window factory and shared layer helpers (AppKit, despite the name). |
| `HotKey.swift` | Global shortcuts through Carbon `RegisterEventHotKey` (needs no Accessibility permission). |
| `Credits.swift` | FFmpeg/x264 credits for the About panel and `--help`. |
| `Terminal.swift` | ANSI colors, `fail`, `info`, raw terminal mode (`Term`). |

`Support/` holds `Info.plist` (linked into the CLI binary through `-sectcreate` in `Package.swift`),
`App-Info.plist` (the `.app` bundle's plist) and `AppIcon.icns`.

## Conventions and gotchas

- **Concurrency.** The package uses Swift 6 tools in **Swift 5 language mode** (`.swiftLanguageMode(.v5)`). UI and
  session types are `@MainActor`. Delegate callbacks from ScreenCaptureKit hop back with `Task { @MainActor in … }`.
  Keep that pattern. Don't switch the language mode as part of an unrelated change.
- **What gets recorded.** The camera bubble and click ripples are real windows and **are** recorded. The control pill is
  excluded through `SCContentFilter(excludingWindows:)` in `RecordingSession.makeFilter`. The countdown and region
  selector are shown before capture starts. A new overlay must be deliberately included or excluded.
- **Coordinates.** Cocoa uses a bottom-left origin and ScreenCaptureKit/CG use a top-left origin. Convert with
  `Geo.flip`. `CaptureTarget.sourceRect` is relative to the display, top-left, in points. `--region` takes top-left
  global points.
- **Both front ends.** A change to session behavior (settings, pause, save) usually needs wiring in both
  `MenuBar.swift` and `AppController.swift`. `RecordSettings` defaults and `Options` defaults should stay in step.
- **Self-exclusion.** `Targets.skippedApps` and the PID filter keep pitchcam's own windows out of window lists.
- **Output.** Files go to `~/Movies/pitchcam/` by default. Raw segments live in a temp `pitchcam-<UUID>` folder that
  is deleted after encoding unless `--keep-raw` is set.
- **Style.** Small files, `final class` / `enum` namespaces, short doc comments on types, no third-party dependencies.
  Match the surrounding code. Don't add SwiftPM packages without asking.
- **Repo hygiene.** `.gitignore` excludes recordings (`*.mov`, `*.mp4`), `.build/` and `.claude/settings.local.json`.
  Never commit recordings or signing material.

## When you change…

- **CLI flags:** `Options.swift` (parse + `usage`) and the Terminal section of `README.md`.
- **Shortcuts or menu items:** `MenuBar.swift` and the shortcut table in `README.md`.
- **Encoding:** `Compressor.swift`, and the defaults in `RecordSettings`, `Options` and the README bullet
  (CRF 20, 4K width cap).
- **Permissions or usage strings:** both `Support/Info.plist` and `Support/App-Info.plist`, and
  `Support/PitchCam.entitlements` if the hardened runtime needs a new entitlement.
