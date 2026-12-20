<div align="center">

<img src="assets/cove-icon.png" width="128" height="128" alt="Cove App Icon" />

# Cove

**A native macOS Liquid Glass Dock built in pure C, Objective-C, and Metal.**

![macOS 26+](https://img.shields.io/badge/macOS-26.0%2B-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Arch-arm64-111111?style=flat-square)
![Core Engine](https://img.shields.io/badge/Engine-C11%20%C2%B7%20ObjC%20%C2%B7%20Metal-111111?style=flat-square)
![Sparkle 2](https://img.shields.io/badge/Updates-Sparkle%202%20EdDSA-111111?style=flat-square)
![SIP Safe](https://img.shields.io/badge/SIP-Enabled-1f8b4c?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-111111?style=flat-square)

<p>
  <a href="#preview">Preview</a> •
  <a href="#highlights">Highlights</a> •
  <a href="#install">Install</a> •
  <a href="#architecture">Architecture</a> •
  <a href="#build--release">Build &amp; Release</a> •
  <a href="#permissions--sip-safety">Permissions</a> •
  <a href="#contributing">Contributing</a> •
  <a href="CHANGELOG.md">Changelog</a>
</p>

</div>

<p align="center">
  <img src="assets/concept-hero.jpg" width="100%" alt="Cove Liquid Glass Dock, App Groups, Messages Pill, and Mini Player on macOS" />
</p>

---

Cove reproduces macOS `Dock.app` geometry, sine-integrated fisheye magnification, spring physics, curved folder fans, press-and-hold menus, and 2-pass Metal Genie/Scale/Suck minimization without disabling SIP, injecting into Apple processes, or modifying `com.apple.dock`. Preferences and guided first-launch setup are built in SwiftUI and bridged cleanly into the C/Objective-C core.

## Preview

### App Groups — 3×3 Liquid Glass Grid & Radial Arc Fan

Drag any Dock icon onto another to bundle up to 9 apps per page with swipe/dot paging. Switch per-group or globally between the fixed 3×3 Liquid Glass squircle and the razor-sharp curved Radial Arc fan — both using Cove's native Liquid Glass hover tooltips.

<p align="center">
  <img src="assets/concept-app-groups.jpg" width="100%" alt="Cove App Groups: 3x3 Liquid Glass Grid and Radial Arc Fan" />
</p>

### Inline Liquid Glass Widgets — Messages Pill & Now Playing Mini Player

Both inline widgets render directly on live `NSGlassEffectView` Liquid Glass capsules locked against fisheye distortion, staying completely crisp as you sweep across neighboring Dock icons.

<p align="center">
  <img src="assets/concept-inline-widgets.jpg" width="100%" alt="Cove Inline Messages Unread Pill and Now Playing Mini Player" />
</p>

### Smart Stacks & Transient Drop Shelf

Expand Downloads and folder stacks with native 1:1 `Dock.app` curved fan geometry and QuickLook thumbnails, or stage files on the floating Drop Shelf while switching Spaces and dragging items into other apps.

<p align="center">
  <img src="assets/concept-stacks-shelf.jpg" width="100%" alt="Cove Downloads Smart Stack Fan and Transient Drop Shelf" />
</p>

### Native SwiftUI Preferences

Clean, searchable native macOS Settings covering Appearance, Behavior, App Groups management, Mini Player, Messages, live TCC Permissions, and Sparkle 2 Software Updates.

<p align="center">
  <img src="assets/concept-settings.jpg" width="100%" alt="Cove Native SwiftUI Preferences Window" />
</p>

## Highlights

- **Unified Clear Liquid Glass (`NSGlassEffectView`)** — Drives macOS 26+ `CABackdropLayer` (`glassBackground`) and `CASDFKeyFillHighlightEffect` optics directly across the Dock floor, 3×3 App Group grid, 2×2 App Group Dock tiles, inline Messages pill, and Mini Player with an isolated tile overlay so icons never smear.
- **Exact Dock Geometry, Press-and-Hold & ANR Handling** — Implements the 6-stage Apple Dock layout solver, sine-integrated fisheye magnification with multi-slot rigid locking, live separator resize, drag-to-reorder, poof removal, exact `0.50s` press-and-hold (`5pt` drag-cancel) speech-bubble menus, and live SkyLight `CGSEventIsAppUnresponsive` detection with primary Force Quit / Relaunch actions.
- **Zero-Duplicate Metal Minimize** — Prefetches traffic-light bounds off the HID event tap (`< 0.2 ms` hit test), suppresses duplicate system minimize events across multi-window apps, and renders 2-pass Metal Genie, Scale, and Suck curves at 2× Retina clarity.
- **App Groups (9 Apps / Page)** — Drag-to-group creation right on the Dock, fixed 3×3 Liquid Glass squircle (constant frame even on single-app pages), razor-sharp 256px Retina Radial Arc fan, and live 2×2 `NSGlassEffectView` Dock icons.
- **Inline Now Playing Mini Player** — Streams system-wide media metadata via `MediaRemoteAdapter` (Apple Music, Spotify, SodaMusic, Safari, Chrome), stays visible across pauses and track transitions with zero flicker, supports scrub-to-seek, and syncs Like state.
- **Inline Messages Unread Pill** — Watches `~/Library/Messages/chat.db-wal` via `kqueue` in strict `SQLITE_OPEN_READONLY` mode, displays circular contact avatars with sender names and red unread badges beside Messages, and falls back to crisp Apple-style contact silhouettes.
- **Hover Window Preview, Drop Shelf, Smart Stacks & Festive Finder** — Live Exposé thumbnail strip on hover with quick-close, transient file Drop Shelf on file drag, 1:1 curved QuickLook Downloads fan/grid stacks, Auto-Hide Dock toggle, and an optional Festive Finder icon.
- **Signed Sparkle 2 Auto-Updates** — Built-in Sparkle 2.11.0 updater verified with Ed25519 (`SUPublicEDKey`) and automated GitHub Releases DMG + `appcast.xml` publishing.

## Install

### Download DMG (Recommended)

1. Download the latest `Cove-vX.Y.Z-arm64.dmg` from [GitHub Releases](https://github.com/williamcachamwri/Cove/releases).
2. Open the DMG and drag **Cove.app** into **Applications**.
3. Launch **Cove** from Applications and check for future updates anytime from **Cove Settings → About → Check for Updates…**.

### Build from Source

Requires **macOS 26.0+** (`arm64`) and Xcode Command Line Tools (`clang`, `swiftc`, `actool`, `hdiutil`, `sqlite3`).

```bash
git clone https://github.com/williamcachamwri/Cove.git
cd Cove

# Fetch Sparkle 2, build Cove.app (Release), and run all test suites
./Scripts/build.sh Release test

# Install to /Applications and launch
ditto build/Release/Cove.app /Applications/Cove.app
open -a /Applications/Cove.app
```

## Architecture

| Subsystem | Language | Source Files |
| --- | --- | --- |
| Layout solver, fisheye warp, bounce physics, Genie mesh | C11 | `DKGeometry.c`, `DKAnimatedProperty.c`, `DKGenieEffect.c` |
| Liquid Glass floor & widgets, tiles, Stacks, App Groups, tooltips | Objective-C | `DKGlassFloorView.m`, `DKTile.m`, `DKStackController.m`, `DKAppGroupController.m`, `DKDockBarController.m` |
| Hover Window Preview & Drop Shelf | Objective-C | `DKWindowPreviewController.m`, `DKDropShelfController.m` |
| Metal Genie / Scale / Suck compositor & EventTap | Objective-C + Metal | `DKGenieOverlayController.m`, `DKWindowMinimizeManager.m` |
| Inline Now Playing Mini Player | Objective-C | `DKNowPlayingMonitor.m`, `DKMiniPlayerLayer.m`, `MediaRemoteAdapter` |
| Inline Messages unread avatars pill | Objective-C + SQLite3 | `DKMessagesMonitor.m`, `DKMessagesPillLayer.m` |
| Sparkle 2 EdDSA Auto-Updater | Objective-C | `DKSparkleUpdater.m`, `Sparkle.framework` |
| Preferences & Guided Onboarding | SwiftUI | `CoveSettingsUI.swift`, `CoveOnboardingUI.swift`, `CoveSwiftBridge.h` |

## Build & Release

```bash
# Build Release & run GeometryTests, ModelAndActionsTests, and GlassAndTileTests
./Scripts/build.sh Release test

# Package compressed arm64 installer DMG + SHA-256 checksum
./Scripts/create_dmg.sh build/Release/Cove.app

# Preview generated release notes & contributor @mentions locally
python3 Scripts/generate_changelog.py --version 1.0.0 --format release

# Recompile Liquid Glass Icon Composer asset & contact sheet
./Scripts/make_icon.sh
./Scripts/icon_review.sh build/icon_review_sheet.png
```

### Automated GitHub Actions CI/CD

- **CI (`.github/workflows/ci.yml`)** — Runs on every push and PR to `main`: validates scripts/XML, builds Release on `macos-26`, verifies embedded `Sparkle.framework` & code signature, runs all test suites + C/Obj-C AddressSanitizer, and smoke-tests DMG packaging.
- **Release (`.github/workflows/release.yml`)** — Runs on any `v*` tag push (or manual `workflow_dispatch`): builds & tests `Cove.app`, packages `Cove-v<version>-arm64.dmg` + `SHA256SUMS.txt`, signs the DMG with `SPARKLE_PRIVATE_ED_KEY`, generates the per-commit changelog with contributor `@mention` credits, updates `appcast.xml` & `CHANGELOG.md`, and publishes the GitHub Release.

| GitHub Secret | Required | Purpose |
| --- | --- | --- |
| `SPARKLE_PRIVATE_ED_KEY` | Yes | Ed25519 private key paired with `SUPublicEDKey` in `Info.plist` for Sparkle 2 update signing |
| `MACOS_CERT_P12` / `MACOS_CERT_PASSWORD` | Optional | Base64-encoded Developer ID Application `.p12` certificate for hardened runtime signing |
| `APPLE_ID` / `APPLE_APP_PASSWORD` / `APPLE_TEAM_ID` | Optional | Enables `notarytool` Apple notarization and DMG stapling during releases |

## Permissions & SIP Safety

Cove runs strictly in user space, never writes to Apple's `com.apple.dock` domain, and makes zero network requests outside optional Sparkle 2 update checks. See [SECURITY.md](SECURITY.md) for details.

| Permission | Purpose | Scope |
| --- | --- | --- |
| Accessibility | Intercepts window minimize cleanly, raises background windows, and syncs Mini Player Like | Recommended |
| Screen Recording | Captures 2× Retina window textures for Metal Genie and Hover Window Previews | Recommended |
| Full Disk Access | Read-only `SQLITE_OPEN_READONLY` access to `~/Library/Messages/chat.db` for unread avatars | Optional |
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
| `Click & Hold` (`0.5s`) | Open native `Dock.app` speech-bubble context menu |

## Contributing

Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) and our [Code of Conduct](CODE_OF_CONDUCT.md) before opening a pull request. See [CHANGELOG.md](CHANGELOG.md) for release history.

## Contributors

- [@williamcachamwri](https://github.com/williamcachamwri)

## License

Released under the [MIT License](LICENSE).
