<div align="center">

<img src="assets/cove-icon.png" width="128" height="128" alt="Cove App Icon" />

# Cove

**A native macOS Liquid Glass Dock built in pure C11, Objective-C, and Metal.**

![macOS 26+](https://img.shields.io/badge/macOS-26.0%2B-111111?style=flat-square&logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Arch-arm64-111111?style=flat-square)
![Core Engine](https://img.shields.io/badge/Engine-C11%20%C2%B7%20ObjC%20%C2%B7%20Metal-111111?style=flat-square)
![Sparkle 2](https://img.shields.io/badge/Updates-Sparkle%202%20EdDSA-111111?style=flat-square)
![SIP Safe](https://img.shields.io/badge/SIP-Enabled-1f8b4c?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-111111?style=flat-square)

<p>
  <a href="#preview">Preview</a> •
  <a href="#technical-architecture">Architecture</a> •
  <a href="#subsystem-internals">Internals</a> •
  <a href="#module-map">Modules</a> •
  <a href="#install">Install</a> •
  <a href="#build-test--release">Build &amp; Test</a> •
  <a href="#permissions--sip-safety">Permissions</a> •
  <a href="CHANGELOG.md">Changelog</a>
</p>

</div>

<p align="center">
  <img src="assets/concept-hero.jpg" width="100%" alt="Cove Liquid Glass Dock, App Groups, Messages Pill, and Mini Player on macOS" />
</p>

---

Cove is a user-space replacement Dock for macOS 26+ (`arm64`) that reproduces stock `Dock.app` layout geometry, sine-integrated fisheye magnification, curved folder fan stacks, live macOS 26/27 icon appearance compositing, press-and-hold menus, and 2-pass Metal Genie/Scale/Suck minimization. It runs with System Integrity Protection (SIP) enabled, injects nothing into Apple processes, and never mutates `com.apple.dock`. Preferences and guided first-launch onboarding are written in SwiftUI and bridged into the C11/Objective-C core through `CoveSwiftBridge.h`.

## Preview

### App Groups - 3x3 Liquid Glass Grid & Radial Arc Fan

Drag any Dock icon onto another to bundle up to 9 apps per page with trackpad swipe paging, cross-page drag reorder, live drag-out back onto the Dock, aggregated numeric badges (`99+` cap), and per-cell badges. Switch globally or per group between the fixed 3x3 Liquid Glass squircle and the 2x Retina Radial Arc fan.

<p align="center">
  <img src="assets/concept-app-groups.jpg" width="100%" alt="Cove App Groups: 3x3 Liquid Glass Grid and Radial Arc Fan" />
</p>

### Inline Liquid Glass Widgets - Messages Pill, Calendar Pill & Now Playing Mini Player

Inline Dock pills share the `NSGlassEffectView` Liquid Glass floor and lock their slot widths against fisheye magnification while compressing smoothly on narrow 13"/14" displays when multiple pills are active simultaneously.

<p align="center">
  <img src="assets/concept-inline-widgets.jpg" width="100%" alt="Cove Inline Messages Unread Pill and Now Playing Mini Player" />
</p>

### Smart Stacks & Transient Drop Shelf

Downloads and pinned folders watch their directories live via `kqueue` vnode sources, update 3-card QuickLook stack previews, bounce on download completion, and expand with native curved fan or grid geometry. Dragging files near the Dock raises a transient Liquid Glass Drop Shelf that survives Space switches and dismisses once emptied.

<p align="center">
  <img src="assets/concept-stacks-shelf.jpg" width="100%" alt="Cove Downloads Smart Stack Fan and Transient Drop Shelf" />
</p>

### Native SwiftUI Preferences

Searchable native macOS Settings across 8 tabs: General, Appearance, Behavior, App Groups, Mini Player, Messages, Calendar, and Permissions/About (live TCC status probes and Sparkle 2 updates).

<p align="center">
  <img src="assets/concept-settings.jpg" width="100%" alt="Cove Native SwiftUI Preferences Window" />
</p>

---

## Technical Architecture

### Window Server & Compositing Stack

Cove separates refractive `NSGlassEffectView` backdrops from crisp vector/bitmap overlays into distinct AppKit view planes inside a borderless, transparent `NSPanel` at `kCGDockWindowLevel`. Placing foreground artwork in a sibling `NSView` strictly `NSWindowAbove` the glass backing prevents `CABackdropLayer` from blurring foreground glyphs behind frosted glass.

```text
Auxiliary Floating Panels (kCGDockWindowLevel + 2 .. +8)
  |-- DKMinimizeStage             ScreenCaptureKit exclusion backdrop + tight Dock cover
  |-- DKGenieOverlayController    2-pass Metal Genie / Scale / Suck mesh (MTKView / CAMetalLayer)
  |-- DKLabelWindow               ECCartoucheGlassLayerController-calibrated tooltip capsule
  |-- DKAppGroupController        3x3 Liquid Glass grid (9/page) & Radial Arc fan panel
  |-- DKCalendarPeekController    EventKit 6x7 month grid, countdown & meeting link popover
  |-- DKStackController           Curved fan / grid QuickLook folder stack panel
  |-- DKWindowPreviewController   Live Expose thumbnail strip with quick-close
  +-- DKDropShelfController       Transient drag-and-drop file staging shelf

Primary Dock Window (kCGDockWindowLevel, dynamic interactiveHitRect click-through)
  +-- DKDockHostView
        |-- [0] DKGlassFloorView (DKGlassStyleDockFloor)
        |       NSGlassEffectViewStyleClear + CABackdropLayer glassBackground & CASDFKeyFillHighlightEffect
        |-- [1] widgetGlassHostView
        |       |-- messagesGlassView / calendarGlassView / miniPlayerGlassView (DKGlassStyleLiquidSquircle)
        |       |-- appGroupGlassViews[id] (DKGlassStyleLiquidSquircle, 2x2 pocket backdrop)
        |       +-- iconGlassViews[id]     (DKGlassStyleAppIcon, macOS 26/27 Clear & Tinted tiles)
        |             |-- [0] NSGlassEffectViewStyleClear (Aqua/DarkAqua, tintColor / obsidian tint)
        |             +-- [1] DKAppIconForegroundView (NSWindowAbove, kCAFilterClearIconBlendMode / Screen)
        +-- [2] tilesOverlayView (CALayer tree above all glass backdrops)
                |-- DKTileLayer[]       imageLayer, indicatorLayer, statusLabelLayer, progressLayer, mergeHalo
                |-- DKMessagesPillLayer circular avatars, captions, unread badges
                |-- DKCalendarPillLayer live date card, next-event countdown, calendar accent bar
                +-- DKMiniPlayerLayer   album art, transport controls, scrub bar, tri-state like button
```

### Layout Solver, Fisheye Warp & Idle-Sleeping Frame Loop (`C11`)

- **6-Stage Dock Layout (`DKGeometry.c`):** Computes base tile scale from screen primary dimension and user tile size, clamps magnification to `largeSize`, evaluates the sine-integrated fisheye kernel (`sin` integral across each tile span) with exact multi-slot rigid locking so inline pills never warp under the cursor, and derives floor margins, tile insets, and corner radii from the same integer breakpoints as `Dock.app`.
- **Responsive Multi-Pill Compression (`DKDockBarController.m`):** `computeResponsivePillScalesForScreenPrimary:...` measures total horizontal demand whenever the Mini Player, Messages Pill, and inline Calendar Pill coexist on constrained viewports (1280-1440pt) and proportionally compresses pill widths down to readable minimums instead of shrinking every app icon below legibility.
- **Zero-Idle-CPU Animation Loop (`DKAnimatedProperty.c`):** Critically damped springs, ease-out position slides (`270ms`), bounce arcs, squeeze transitions (`500ms` death collapse), and auto-hide progress advance only while active; the timer sleeps completely once all interpolators settle.
- **Window Click-Through:** After every layout commit, `DKDockHostView` computes the tight union of visible floor and pill rects (`interactiveHitRect`) and toggles WindowServer mouse capture dynamically so pixels outside the Dock bar never swallow clicks in underlying apps.

---

## Subsystem Internals

### macOS 26/27 Icon Appearance & Live Liquid Glass Sync

- **SkyLight Coordinated Notifications (`DKIconAppearanceMonitor.m`):** Subscribes on `SLSCoordinatedLocalNotificationCenter()` to `kSLSCoordinatedIconAppearanceConfigurationChangeNotificationName` and `kSLSCoordinatedGlassAppearanceSettingsChangeNotificationName`, capturing `SLSCopyCoordinatedDistributedNotificationContinuationBlock()` synchronously on delivery so WindowServer synchronizes Cove's single-transaction update with stock system chrome.
- **Exact `ISIcon` / `ISImageDescriptor` Pipeline:** Reads `SLSIconAppearanceConfiguration` (`iconAppearanceTheme`, `iconTintColorName`, `otherIconTintColor`, `resolvedIconTintColor`, `appearanceTheme`) and maps all 9 raw themes into 6 concrete icon styles (`Default Light/Dark`, `Clear Light/Dark`, `Tinted Light/Dark`) with `IFColor` tint descriptors.
- **Zero-Blur Live Glass Icon Compositing (`DKGlassFloorView.m`):** For Clear and Tinted app tiles, `DKGlassStyleAppIcon` pairs a public `NSGlassEffectViewStyleClear` backdrop (untinted for Clear Light, calibrated `rgba(0.055, 0.062, 0.080, 0.60)` obsidian for Clear/Tinted Dark, and live `tintColor` for Tinted Light) with a non-interactive `DKAppIconForegroundView` positioned `NSWindowAbove` running `kCAFilterClearIconBlendMode` (`allowsColorMatching = NO`) or `kCAFilterScreenBlendMode`.
- **Canonical Cache & Multi-Core Pre-Warm:** `ClearLight`, `ClearDark`, and `TintedLight` share identical `bg=1, var=3` luminance maps, so switching between them or changing Tinted Light colors takes the `glassOnly` 0ms path (updating only glass `tintColor` / appearance). Changing folder colors in Default/Dark/Clear takes the `foldersOnly` path. Full transitions warm missing icons across CPU cores via generation-stamped `dispatch_apply` and commit atomically; `.app` symlinks (such as Cryptex-backed `/Applications/Safari.app`) resolve via `URLByResolvingSymlinksInPath` to suppress alias arrows, Trash remains untinted per macOS Dock behavior, and Festive Finder desaturates cleanly (`saturation = 0.0`, `CIColorMonochrome` `intensity = 1.0`) to eliminate hue bleed.

### Zero-Duplicate Metal Minimize & Crash-Safe Window Recovery

- **Sub-0.2ms EventTap Interception (`DKWindowMinimizeManager.m`):** Prefetches AX traffic-light close/minimize button frames off the main thread so the `CGEventTap` callback performs pure geometry checks without blocking HID input on synchronous AX IPC.
- **Stage Isolation & Synchronized Batch Genie (`DKMinimizeStage.m`, `DKGenieEffect.c`, `DKGenieOverlayController.m`):** Captures a ScreenCaptureKit exclusion frame + tight Dock cover rect to mask stock `Dock.app` minimize/restore artifacts, computes exact cubic/Bezier Genie, Scale, and Suck vertex grids in C11, prepares `MTLTexture` resources off the main thread, and plays synchronized multi-window batch restores via `playBatchAnimations:onFirstFrame:`.
- **Crash-Safe Recovery Journal:** Before hiding or parking any foreign window, Cove persists the window descriptor (distinguishing `hiddenByAppHide` from `hiddenByOffscreenPark`) to disk. During restoration or post-crash recovery, Cove verifies AX position readback within tolerance before clearing a record, handles PID changes, app termination, and display topology changes with bounded retries, and avoids unhiding apps intentionally hidden by the user.

### Sleep / Wake, Vnode Watchers & System Observers

- **Sleep / Wake / Lock-Screen Recovery:** Observes `NSWorkspace` sleep/wake, screen sleep/wake, session resign/become active, `com.apple.screenIsLocked`/`Unlocked`, and SkyLight `kSLSCoordinatedScreenLock`/`UnlockNotificationName`. Dismisses open popovers and pauses the 1s Clock timer while asleep, then runs coalesced wake recovery across `CGEventTap`, folder vnode watchers, `MediaRemoteAdapter`, SQLite WAL monitor, Trash monitor, and SkyLight icon appearance.
- **Downloads & Pinned Folder Watchers (`DKDockModel.m`):** Opens an `O_EVTONLY` `DISPATCH_SOURCE_TYPE_VNODE` descriptor per folder tile, ignores in-flight browser partials (`.download`, `.crdownload`, `.part`, `.tmp`, `.opdownload`), invalidates `DKIconAppearanceMonitor` cache entries on directory metadata changes (syncing custom folder colors/emoji live), refreshes 3-card stack thumbnails, and fires a single-hop informational completion bounce when new finished files arrive.
- **App Groups (`DKAppGroupController.m`, `DKDockBarController.m`):** Supports 9-icon pages, cross-page drag target calculation, live drag-out handoff to the Dock bar, aggregated numeric badges (`99+` cap) with direct `DKMessagesMonitor` unread fallback for `com.apple.MobileSMS`, per-cell `DKStatusLabelLayer` badges in both Grid and Radial Arc views, and averaged member progress bars.
- **Now Playing (`DKNowPlayingMonitor.m`):** Streams metadata via `MediaRemoteAdapter` with bounded execution timeouts on subprocess fallback, bounded pipe buffer accumulation across partial/multi-line reads, exponential backoff restart with clean shutdown cancellation, and tri-state (`liked` / `not liked` / `unknown`) Accessibility favorite synchronization.
- **Messages (`DKMessagesMonitor.m`):** Reads `~/Library/Messages/chat.db` with `SQLITE_OPEN_READONLY`, watches `chat.db-wal` via `kqueue`, runs deterministic latest-message queries with explicit tie-breaking, separates group vs individual conversation identity, and decodes `attributedBody` through a bounds-checked `NSArchiver`/typedstream parser.
- **Calendar (`DKCalendarPeekController.m`, `DKCalendarPillLayer.m`):** Loads read-only `EventKit` schedules, renders a 6x7 month grid with optional `vi_VN` lunar dates, extracts meeting URLs (Zoom, Meet, Teams, Webex), and offers either hover Quick-Peek or an inline Dock countdown pill.
- **Dynamic Menus & ANR Handling (`DKAppMenuProvider.m`, `DKActions.m`):** Implements `0.50s` press-and-hold (`5pt` drag-cancel) context menus, merges live application window lists and dynamic menu items, and probes `CGSEventIsAppUnresponsive` to promote Force Quit / Relaunch on hung processes.

---

## Module Map

| Layer | Language | Files |
| --- | --- | --- |
| Layout solver, fisheye warp, spring physics, Genie/Scale/Suck math | C11 | `DKGeometry.{h,c}`, `DKAnimatedProperty.{h,c}`, `DKGenieEffect.{h,c}`, `DKTypes.h` |
| Dock window, Liquid Glass floor & icon glass, tooltips, tiles | Objective-C | `DKDockBarController.{h,m}`, `DKGlassFloorView.{h,m}`, `DKTile.{h,m}`, `DKDockModel.{h,m}`, `DKPreferences.{h,m}` |
| Icon appearance & SkyLight/IconServices engine | Objective-C | `DKIconAppearanceMonitor.{h,m}` |
| Metal minimize compositor, stage isolation & crash-safe recovery | Objective-C + Metal | `DKGenieOverlayController.{h,m}`, `DKMinimizeStage.{h,m}`, `DKWindowMinimizeManager.{h,m}` |
| App Groups, Smart Stacks, Window Preview & Drop Shelf | Objective-C | `DKAppGroupController.{h,m}`, `DKStackController.{h,m}`, `DKWindowPreviewController.{h,m}`, `DKDropShelfController.{h,m}` |
| Inline Widgets - Now Playing, Messages, Calendar & Trash | Objective-C + SQLite3 | `DKNowPlayingMonitor.{h,m}`, `DKMiniPlayerLayer.{h,m}`, `DKMessagesMonitor.{h,m}`, `DKMessagesPillLayer.{h,m}`, `DKCalendarPeekController.{h,m}`, `DKCalendarPillLayer.{h,m}`, `DKTrashMonitor.{h,m}` |
| System observer, dynamic app menus, actions & Sparkle 2 updater | Objective-C | `DKSystemObserver.{h,m}`, `DKAppMenuProvider.{h,m}`, `DKActions.{h,m}`, `DKSparkleUpdater.{h,m}`, `main.m` |
| Native Settings (8 tabs) & Guided Onboarding | SwiftUI | `CoveSettingsUI.swift`, `CoveOnboardingUI.swift`, `CoveSwiftBridge.h` |

---

## Install

### Download DMG

1. Download the latest `Cove-vX.Y.Z-arm64.dmg` from [GitHub Releases](https://github.com/williamcachamwri/Cove/releases).
2. If macOS Gatekeeper flags a freshly downloaded build, clear the quarantine attribute before opening:

```bash
xattr -d com.apple.quarantine ~/Downloads/Cove-vX.Y.Z-arm64.dmg
open ~/Downloads/Cove-vX.Y.Z-arm64.dmg
```

3. Drag **Cove.app** into `/Applications` (if still blocked after copying, run `xattr -dr com.apple.quarantine /Applications/Cove.app`).
4. Check for signed Sparkle 2 updates anytime via **Cove Settings -> About -> Check for Updates...**.

### Build from Source

Requires **macOS 26.0+** (`arm64`) and Xcode Command Line Tools (`clang`, `swiftc`, `actool`, `hdiutil`, `sqlite3`, `python3`).

```bash
git clone https://github.com/williamcachamwri/Cove.git
cd Cove

# Fetch Sparkle 2.11.0, compile Release Cove.app, sign, and execute test suites
./Scripts/build.sh Release test

# Install to /Applications and launch
ditto build/Release/Cove.app /Applications/Cove.app
open -a /Applications/Cove.app
```

---

## Build, Test & Release

```bash
# Release build + GeometryTests, ModelAndActionsTests, GlassAndTileTests
./Scripts/build.sh Release test

# Release workflow shell-injection & SemVer security regression tests
python3 -m unittest Tests/test_release_security.py

# C11 & Objective-C AddressSanitizer checks (mirrors .github/workflows/ci.yml)
mkdir -p build/asan_ci
xcrun clang -std=c11 -O1 -g -fsanitize=address -fno-omit-frame-pointer -Wall -Wextra -Werror \
  -ISources/Core -ISources/WindowManagement \
  Tests/GeometryTests.c Sources/Core/DKAnimatedProperty.c Sources/Core/DKGeometry.c Sources/WindowManagement/DKGenieEffect.c \
  -framework CoreGraphics -lm -o build/asan_ci/GeometryTests && ./build/asan_ci/GeometryTests

xcrun clang -fobjc-arc -O1 -g -fsanitize=address -fno-omit-frame-pointer -Wall -Wextra -Werror \
  -ISources/Core -ISources/Monitors \
  Tests/ModelAndActionsTests.m Sources/Core/DKAnimatedProperty.c Sources/Core/DKGeometry.c \
  Sources/Core/DKPreferences.m Sources/Monitors/DKIconAppearanceMonitor.m Sources/Monitors/DKTrashMonitor.m Sources/Core/DKTile.m \
  Sources/Core/DKDockModel.m Sources/Monitors/DKSystemObserver.m Sources/Core/DKAppMenuProvider.m Sources/Core/DKActions.m \
  -framework Cocoa -framework CoreImage -framework QuartzCore -framework ApplicationServices \
  -framework Carbon -framework QuickLookThumbnailing -framework UniformTypeIdentifiers -lm \
  -o build/asan_ci/ModelAndActionsTests && ./build/asan_ci/ModelAndActionsTests "$(mktemp -d)"

# Package compressed arm64 DMG + SHA-256 checksum
./Scripts/create_dmg.sh build/Release/Cove.app

# Recompile Liquid Glass Icon Composer asset & contact sheet
./Scripts/make_icon.sh
./Scripts/icon_review.sh build/icon_review_sheet.png
```

### GitHub Actions CI/CD

- **CI (`.github/workflows/ci.yml`):** Validates shell/Python scripts and XML metadata, builds Release on `macos-26`, verifies `Sparkle.framework` embedding and strict `--deep` code signatures, runs `GeometryTests`, `ModelAndActionsTests`, `GlassAndTileTests`, C/ObjC AddressSanitizer, and DMG smoke packaging.
- **Release (`.github/workflows/release.yml`):** Triggered by `v*` tags or validated SemVer `workflow_dispatch` inputs (passed strictly through environment variables to prevent shell injection). Builds and tests `Cove.app`, signs with `MACOS_CERT_P12`, packages `Cove-v<version>-arm64.dmg` + `SHA256SUMS.txt`, signs Sparkle EdDSA metadata with `SPARKLE_PRIVATE_ED_KEY` using monotonic build numbers, regenerates `appcast.xml` and `CHANGELOG.md`, and publishes the GitHub Release.

| GitHub Secret | Required | Purpose |
| --- | --- | --- |
| `SPARKLE_PRIVATE_ED_KEY` | Yes | Ed25519 private key paired with `SUPublicEDKey` in `Info.plist` for Sparkle 2 signatures |
| `MACOS_CERT_P12` / `MACOS_CERT_PASSWORD` | Recommended | Base64-encoded signing identity preserving macOS TCC permissions across releases |
| `APPLE_ID` / `APPLE_APP_PASSWORD` / `APPLE_TEAM_ID` | Optional | Enables `notarytool` notarization and DMG stapling during release builds |

---

## Permissions & SIP Safety

Cove runs strictly in user space, never modifies `com.apple.dock`, and makes zero outbound network calls outside optional Sparkle 2 update checks. See [SECURITY.md](SECURITY.md) for the full threat model and disclosure policy.

| Permission | Purpose | Scope |
| --- | --- | --- |
| Accessibility | Intercepts minimize traffic lights, manages window recovery, raises windows, syncs Mini Player Like | Recommended |
| Screen Recording | Captures 2x Retina window textures for Metal Genie, Minimize Stage, and Hover Window Previews | Recommended |
| Full Disk Access | Strict `SQLITE_OPEN_READONLY` reads of `~/Library/Messages/chat.db` for unread avatars | Optional |
| Contacts | Resolves sender avatars and display names in the Messages pill | Optional |
| Calendar | Read-only `EventKit` access for Calendar Quick-Peek popover and inline Dock countdown pill | Optional |

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `Cmd + ,` | Open Cove Settings |
| `Option + Cmd + D` | Toggle Auto-Hide Dock On / Off |
| `Cmd + M` | Minimize frontmost window into Cove |
| `Shift + Minimize` | Slow-motion Genie / Scale / Suck |
| `Option + Empty Trash` | Empty Trash without confirmation |
| `Cmd + Click` tile | Reveal application or folder in Finder |
| `Click & Hold` (`0.5s`) | Open speech-bubble context menu |

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) before opening a pull request. See [CHANGELOG.md](CHANGELOG.md) for release history.

## Contributors

- [@williamcachamwri](https://github.com/williamcachamwri)

## License

Released under the [MIT License](LICENSE).
