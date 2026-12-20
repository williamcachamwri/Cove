# Cove

A native macOS Liquid Glass Dock built on a pure C and Objective-C rendering engine, paired with SwiftUI Preferences and Onboarding.

Cove reproduces macOS Dock geometry, sine-integrated fisheye magnification, spring physics, and 2-pass Metal Genie/Scale/Suck window minimization without disabling SIP, injecting code into `Dock.app`, or mutating `com.apple.dock`.

## Architecture

| Subsystem | Language | Implementation |
| --- | --- | --- |
| Layout solver, fisheye warp, bounce physics, Genie mesh | C11 | `DKGeometry.c`, `DKAnimatedProperty.c`, `DKGenieEffect.c` |
| Liquid Glass floor, tiles, Stacks, tooltips | Objective-C | `DKGlassFloorView.m`, `DKTile.m`, `DKStackController.m`, `DKDockBarController.m` |
| Metal Genie / Scale / Suck compositor & EventTap | Objective-C + Metal | `DKGenieOverlayController.m`, `DKWindowMinimizeManager.m` |
| Inline Now Playing Mini Player | Objective-C | `DKNowPlayingMonitor.m`, `DKMiniPlayerLayer.m`, `MediaRemoteAdapter` |
| Inline Messages unread avatars pill | Objective-C + SQLite3 | `DKMessagesMonitor.m`, `DKMessagesPillLayer.m` |
| Settings & Guided Onboarding | SwiftUI | `CoveSettingsView.swift`, `CoveOnboardingView.swift` |

## Capabilities

- **Liquid Glass Floor:** Renders directly through `NSGlassEffectView` (`Clear` material, continuous corner curve) with an isolated tile overlay view so `CABackdropLayer` never refracts or smears app icons.
- **Exact Dock Geometry & Input:** Implements the 6-stage Apple Dock layout solver, sine-integrated fisheye wave, live separator drag-to-resize, drag-to-reorder, poof removal, native speech-bubble context menus, and magnification freeze during right-click or two-finger trackpad gestures.
- **Zero-Duplicate Metal Minimize:** Prefetches traffic-light bounds asynchronously off the HID event tap (`< 0.2 ms` hit test), swallows paired mouse-up events, and enforces single-owner animation dispatch so Cove and WindowServer never double-animate Genie, Scale, or Suck.
- **Inline Mini Player:** Streams system-wide playback via `MediaRemoteAdapter`, auto-reveals on play and collapses when idle with a critically-damped spring, supports scrub-to-seek, and syncs Like state with Apple Music, Electron players, and accessibility-enabled media apps.
- **Inline Messages Pill:** Watches `~/Library/Messages/chat.db-wal` via `kqueue` (read-only), wraps the Messages tile with up to three circular unread contact avatars and red indicators, resolves Contacts photos with Apple-style default silhouettes, and jumps straight to the conversation on click.
- **Native Liquid Glass Icon:** Authored in Icon Composer (`Icon/AppIcon.icon`), compiled with `actool` into `Assets.car` and `AppIcon.icns`, and audited across Default, Dark, Tinted, Clear, 32pt, and 16pt via `ictool`.

## Requirements

- macOS 26.0+ (Apple Silicon `arm64`)
- Xcode / Command Line Tools (`clang`, `swiftc`, `actool`, `sqlite3`)

## Build & Test

```bash
# Build Cove.app and run Geometry, Model/Actions, and Glass/Tile tests
./Scripts/build.sh Release test

# Sanitizer builds
./Scripts/build.sh Debug test
./Scripts/build.sh ASan test
./Scripts/build.sh TSan test

# Recompile Liquid Glass icon & render review sheet
./Scripts/make_icon.sh
./Scripts/icon_review.sh build/icon_review_sheet.png
```

The signed bundle is output to `build/Release/Cove.app` (`com.william.cove`). Copy it to `/Applications/Cove.app` to run.

## Permissions & SIP Safety

Cove never modifies `/System` or writes to `com.apple.dock`. Standard macOS TCC permissions unlock optional capabilities:

| Permission | Purpose | Required |
| --- | --- | --- |
| Accessibility | Intercepts minimize cleanly and syncs Mini Player Like actions | Recommended |
| Screen Recording | Captures 2x Retina window textures for Metal Genie/Scale/Suck | Recommended |
| Full Disk Access | Read-only queries to `~/Library/Messages/chat.db` for unread avatars | Optional |
| Contacts | Resolves contact photos and display names in the Messages pill | Optional |

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `Cmd + ,` | Open Cove Settings |
| `Cmd + M` | Minimize frontmost window into Cove |
| `Shift + Minimize` | Slow-motion Genie / Scale / Suck |
| `Option + Empty Trash` | Empty Trash without confirmation |
| `Cmd + Click` tile | Reveal app or folder in Finder |
