<div align="center">

<img src="assets/cove-icon.png" width="128" height="128" alt="Cove App Icon" />

# Cove

**A native macOS Liquid Glass Dock built in pure C, Objective-C, and Metal.**

![macOS 26+](https://img.shields.io/badge/macOS-26.0%2B-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Arch-arm64-111111?style=flat-square)
![Core Engine](https://img.shields.io/badge/Engine-C11%20%C2%B7%20ObjC%20%C2%B7%20Metal-111111?style=flat-square)
![SIP Safe](https://img.shields.io/badge/SIP-Enabled-1f8b4c?style=flat-square)

</div>

---

Cove reproduces macOS Dock geometry, sine-integrated fisheye magnification, spring physics, and 2-pass Metal Genie/Scale/Suck window minimization without disabling SIP, injecting code into `Dock.app`, or mutating `com.apple.dock`. Settings and first-launch onboarding are written in SwiftUI and bridged cleanly into the C/Objective-C core.

## Highlights

- **Authentic Clear Liquid Glass Floor** — Renders directly through `NSGlassEffectView` with continuous squircle geometry and an isolated tile overlay view so `CABackdropLayer` never refracts or smears application icons.
- **Exact Dock Geometry & Input** — Implements the 6-stage Apple Dock layout solver, sine-integrated fisheye magnification with multi-slot rigid locking, live separator resize, drag-to-reorder, poof removal, native speech-bubble context menus, and magnification freeze during right-click or two-finger trackpad gestures.
- **Zero-Duplicate Metal Minimize** — Prefetches traffic-light bounds off the HID event tap (`< 0.2 ms` hit test), suppresses duplicate system minimize events, and renders 2-pass Metal Genie, Scale, and Suck curves at 2x Retina clarity.
- **Inline Now Playing Mini Player** — Streams system-wide media metadata via `MediaRemoteAdapter` (Apple Music, Spotify, SodaMusic, Safari, Chrome), stays visible across pauses and track transitions with zero flicker, supports scrub-to-seek, and syncs Like state.
- **Inline Messages Unread Pill** — Watches `~/Library/Messages/chat.db-wal` via `kqueue` in strict `SQLITE_OPEN_READONLY` mode, displays circular contact avatars with sender names and unread dots beside Messages, and falls back to crisp Apple-style contact silhouettes.
- **Hover Window Preview, Drop Shelf & Smart Stacks** — Live window Exposé strip with click-to-focus and quick-close, transient file Drop Shelf while dragging across Spaces, and QuickLook-powered Fan/Grid folder stacks with direct drag-out.

## Architecture

| Subsystem | Language | Source Files |
| --- | --- | --- |
| Layout solver, fisheye warp, bounce physics, Genie mesh | C11 | `DKGeometry.c`, `DKAnimatedProperty.c`, `DKGenieEffect.c` |
| Liquid Glass floor, tiles, Stacks, tooltips | Objective-C | `DKGlassFloorView.m`, `DKTile.m`, `DKStackController.m`, `DKDockBarController.m` |
| Hover Window Preview & Drop Shelf | Objective-C | `DKWindowPreviewController.m`, `DKDropShelfController.m` |
| Metal Genie / Scale / Suck compositor & EventTap | Objective-C + Metal | `DKGenieOverlayController.m`, `DKWindowMinimizeManager.m` |
| Inline Now Playing Mini Player | Objective-C | `DKNowPlayingMonitor.m`, `DKMiniPlayerLayer.m`, `MediaRemoteAdapter` |
| Inline Messages unread avatars pill | Objective-C + SQLite3 | `DKMessagesMonitor.m`, `DKMessagesPillLayer.m` |
| Preferences & Guided Onboarding | SwiftUI | `CoveSettingsUI.swift`, `CoveOnboardingUI.swift`, `CoveSwiftBridge.h` |

## Build & Test

Requires macOS 26.0+ (`arm64`) and Xcode / Command Line Tools (`clang`, `swiftc`, `actool`, `sqlite3`).

```bash
# Build Cove.app and run Geometry, Model/Actions, and Glass/Tile test suites
./Scripts/build.sh Release test

# Sanitizer verification
./Scripts/build.sh Debug test
./Scripts/build.sh ASan test
./Scripts/build.sh TSan test

# Recompile Liquid Glass Icon Composer asset & contact sheet
./Scripts/make_icon.sh
./Scripts/icon_review.sh build/icon_review_sheet.png
```

The signed bundle is generated at `build/Release/Cove.app` (`com.william.cove`). Install with:

```bash
ditto build/Release/Cove.app /Applications/Cove.app
open -a /Applications/Cove.app
```

## Permissions & SIP Safety

Cove runs strictly in user space, makes zero network calls, and never writes to Apple's `com.apple.dock` domain.

| Permission | Purpose | Scope |
| --- | --- | --- |
| Accessibility | Intercepts window minimize cleanly, raises background windows, and syncs Mini Player Like | Recommended |
| Screen Recording | Captures 2x Retina window textures for Metal Genie and Hover Window Previews | Recommended |
| Full Disk Access | Read-only queries to `~/Library/Messages/chat.db` for unread contact avatars | Optional |
| Contacts | Resolves contact photos and display names in the Messages pill | Optional |

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `Cmd + ,` | Open Cove Settings |
| `Option + Cmd + D` | Toggle Auto-Hide Dock On / Off |
| `Cmd + M` | Minimize frontmost window into Cove |
| `Shift + Minimize` | Slow-motion Genie / Scale / Suck |
| `Option + Empty Trash` | Empty Trash without confirmation |
| `Cmd + Click` tile | Reveal application or folder in Finder |
