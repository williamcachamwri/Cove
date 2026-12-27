# Changelog

All notable changes to Cove will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.2.0] - 2026-12-27

### Features
- add living Dock Style scenes with interactive hover effects (8b9dc25)
- add tuned Zig spring motion channels to ZApps launcher (1117389)
- refine Bezel HUD ruler scrub preview and control layout (4e4561f)

### Other Changes
- enforce stable code signing and TCC-preserving atomic install (78b200d)

### Contributors
- @williamcachamwri

## [2.0.0] - 2026-12-27

### Features
- add Glass Ripple motion, keyboard type-ahead focus, Liquid Glass previews, and benchmark (c52be9e)
- add extreme stock Dock.app suppression with crash-safe watchdog (c2fb995)

### Bug Fixes
- ignore full-screen Dock backdrop in minimize hit-test and bound AX timeouts (a6a7cce)
- prevent stock Dock deadlock and offload suppression IPC (52e7e92)

### Other Changes
- unify Liquid Glass for Drop Shelf and refine Dock pill proportions (48c4c01)
- add stock Dock suppression, crash watchdog, and shortcut tap tests (02dec55)

### Contributors
- @williamcachamwri

## [1.0.12] - 2026-12-22

### Features
- integrate native WeatherKit and remove third-party IP geolocation (ce6303a)
- add display placement, DDC/CI, privacy shield, and dock profiles to Settings (9fd97f2)
- wire multi-display roaming, standalone notch, privacy shield, and CLI automation (e3ce32a)
- add privacy shield redaction to Messages and Calendar widgets (271596e)
- add offline Drop Shelf file actions and QuickLook preview (d54442d)
- add QuickLook preview and instant grid type-to-filter to folder stacks (41232ab)
- add hover close, middle-click close, space badges, and scrolling to window previews (fba22fd)
- support Option+Click and Opt+Cmd+M batch minimize-all with focus auto-restore (2ab62cf)
- add crash-proof OSDUIHelper pipe watchdog and external display DDC/CI (00b99a3)
- add substepped spring physics and ScreenCaptureKit display-scoped minimize stage (7efb9a8)
- add multi-display, privacy shield, dock profiles, and cove URL types (4593703)

### Bug Fixes
- widen cold minimize stage capture timeout (70ed89c)
- guard glass ear path selector and add standalone bezel notch view (c58c4e0)
- scope multi-monitor auto-swoosh space switching and exclude parked windows (66c8fc0)

### Other Changes
- add regression tests for bezel guard, multi-monitor spaces, watchdog, and automation (5e1144c)
- redesign readme with fresh concept gallery and demo gifs (76dcbb1)

### Contributors
- @williamcachamwri

## [1.0.11] - 2026-12-21

### Bug Fixes
- intercept menu bar app settings minimize into cove (505d5a1)

### Contributors
- @williamcachamwri

## [1.0.10] - 2026-12-21

### Features
- upgrade dock notch with elongating sun rays and live activities (2c990e2)
- auto-swoosh to app space when clicking dock icons (a57d284)
- support trashing dropped files and block trash app groups (cd4a725)

### Bug Fixes
- detect trash full and empty state in realtime across macOS 14 to 27 (6482cfc)

### Contributors
- @williamcachamwri

## [1.0.9] - 2026-12-21

### Features
- add Bezel HUD toggle and live preview controls in Settings (355ce25)
- add seamless Dock-anchored Liquid Glass bezel HUD with roll-digit animations (4b457f0)
- add Volume, Brightness, and Keyboard Backlight system HUD monitor (48c4ce3)

### Bug Fixes
- apply Show Suggested and Recent Apps toggle immediately on Dock (bfbd2d8)
- stabilize Dock drag reorder and allow moving Calendar and Messages pills anywhere (9c81962)
- rebuild larger 1:1 macOS 14-27 adaptive Settings mockups (342ddc3)
- prevent compact inline pill clipping and text overlap (d5b2dca)
- enforce Dock resize bounds and Option 16pt snap (5684320)
- show App Group hover tooltip immediately and guard overlay dismiss reentry (9a49e48)
- refine App Groups Settings UI, 1:1 mockups, and inline rename (6f7b950)
- track menu-bar app Foreground and UIElement transitions like Dock (a0dddae)
- use Liquid Glass container on macOS 26-27 stack grid panels (1aa523c)
- match macOS 14-27 floor chrome, adaptive badges, and press darken (c7c869e)
- add macOS 14-27 capability era profile and native icon pipelines (27ae3c2)
- generate full multi-resolution AppIcon.icns fallback for macOS 14-15 (ca62265)
- match macOS 14-15 classic floor radius, shadow, and tile seam precision (fae1a8b)
- match macOS 14-27 Trash, Calendar, and Clock Dock icons (0591691)
- repair IconServices dispatch and macOS 14-27 icon appearance (e54cd1e)
- isolate the tooltip shadow test fixture (4126fd4)
- compile the Dock import regression test (e9548ba)
- declare dock layout persistence for callers (6b85995)
- harden Cove and target macOS 14 (2105ec4)

### Other Changes
- add Dock-anchored Bezel HUD geometry, animation, and lifecycle regression tests (0681fb5)
- add drag reorder hysteresis, cross-separator pill move, and live Recents tests (79ce804)
- streamline workflow to single macos-26 runner (fde9fa0)
- add Dock resize clamping and compact pill layout regression tests (1549280)
- add menu-bar app lifecycle and App Group tooltip regression tests (6d551da)
- add macOS 14-27 era, glass floor, native icon, and badge tests (add9f61)
- add macOS 14-27 Dock parity and IconServices regression tests (9ede1b4)
- split DKDockBarController into focused ObjC categories (a66f9ca)
- organize Sources into domain-based subdirectories (58f7505)

### Contributors
- @williamcachamwri

## [1.0.8] - 2026-12-21

### Features
- add Weather settings tab with live city search and location access (497523e)
- integrate Weather widget and drag-to-reorder pills in Dock (0eccc74)
- add Weather monitor, Liquid Glass pill, and two-column popover (6ecd3b1)

### Performance
- reduce idle CPU across observers, timers, and background monitors (4cee648)

### Bug Fixes
- align inline pill heights, spacing, hover sheen, and dynamic width (8c009ce)

### Other Changes
- add Weather, pill spacing, height parity, and drag-reorder tests (bd1e00c)
- redesign welcome onboarding in monochrome black and white (404c675)

### Contributors
- @williamcachamwri

## [1.0.7] - 2026-12-20

### Features
- wire sleep recovery, responsive multi-pill layout, and retina glass icons (31c698c)
- add per-cell app group badges and live dock badge aggregation (d9eb183)
- add vnode folder watchers and parallel icon pre-warming in dock model (d1c31e9)
- add wake recovery hooks for minimize, media, messages, and trash monitors (ec76d64)
- add SkyLight glass sync, canonical icon cache, and zero-blur compositing (5ecb2ea)

### Bug Fixes
- guard folder bounce assertion under Reduce Motion in CI (df96e7c)

### Other Changes
- expand README with WindowServer, Liquid Glass, and subsystem internals (cae6ea3)
- add regression tests for icon glass z-order, badges, vnodes, and wake (e6020ee)

### Contributors
- @williamcachamwri

## [1.0.6] - 2026-12-20

### Features
- add Full Disk Access, Calendar permissions, and Calendar settings tab (3166152)
- add Liquid Glass calendar quick-peek popover and inline dock pill (4ad0e87)
- add iOS cross-page app group drag and live dock handoff (2bc5f3c)
- add macOS 26 icon appearance monitor and glass tile rendering (002d9bb)

### Bug Fixes
- link DKAppMenuProvider in CI AddressSanitizer test (6f0091c)

### Other Changes
- cover app group drag, calendar widget, and icon appearance (47e94b0)

### Contributors
- @williamcachamwri

## [1.0.5] - 2026-12-20

### Features
- add scroll-to-open trackpad gesture for App Expose and stacks (6f1f56b)
- add live drag-to-pin gap preview, web URL drops, and modifier clicks (3215381)
- animate unpinned app launch, death collapse, and in-place recents (0409b5a)
- add hybrid per-app custom Dock menu engine (62d0584)
- add live analog Clock icon and broken pinned tile recovery (c4d5c38)
- add synchronized batch Genie animation with BGRA8 Metal upload (e7361c6)
- add below-menubar minimize stage for flicker-free window capture (fd68f70)

### Bug Fixes
- eliminate Finder minimize stutter and synchronize batch window restore (cea5f81)

### Contributors
- @williamcachamwri

## [1.0.4] - 2026-12-20

### Features
- add Dock parity features, spring-loading, eject, and keyboard nav (9f948d1)

### Contributors
- @williamcachamwri

## [1.0.3] - 2026-12-20

### Features
- add launchd login item and fullscreen auto-hide (a857c80)

### Bug Fixes
- include quarantine install guide and empty-body commits in release notes (7165bce)

### Contributors
- @williamcachamwri

## [1.0.2] - 2026-12-20



## [1.0.1] - 2026-12-20

### Bug Fixes
- harden release workflow, window recovery, now playing, and messages (ea0940a)

### Contributors
- @williamcachamwri

## [1.0.0] - 2026-12-20

### Features
- add 1:1 README concept gallery, Sparkle 2 updates, DMG release CI, and OSS docs (0a39f51)
- unify 1:1 Liquid Glass across App Groups, Messages pill, and Mini Player (b10dd5f)
- add Dock.app press-and-hold menu, Not Responding handling, and Festive Finder art (79ce31d)
- add iOS-style App Groups, drag-to-group, Settings UI, and Festive Finder (1f4eb00)
- add Liquid Glass Festive Finder icon bundle via Icon Composer (43e18f9)
- match Dock.app 1:1 Fan layer rotation, arc animator, and Downloads stack pin (9f2600b)
- wire Dock tools, Auto-Hide toggle, Settings UI, and tests (2afc86e)
- upgrade Smart Stacks with 1:1 Fan arc, QuickLook, and drag-out (e3c9d66)
- add transient Liquid Glass Drop Shelf on file drag (4bca264)
- add hover window preview strip above running Dock apps (bf1eba1)
- port Settings and Onboarding to SwiftUI matching Snapzy (06d036b)
- add default Messages silhouette avatars and sender captions (a55a419)
- add obsidian prismatic Liquid Glass Cove app icon (d8f99ba)
- add Atoll-styled guided first launch onboarding flow (3043284)
- add Snapzy-styled native AppKit Settings window (c7a1f9a)
- wire inline Messages pill and settings hooks into Dock bar (a282cfa)
- add Liquid Glass Messages unread contact avatars pill layer (133b011)
- add read-only Messages unread thread and contact monitor (dc205db)
- react to live Dock preference changes and clean quit requests (e5d8687)
- connect WindowMinimizeManager delegate and initial Genie target (4197d92)
- restore hidden-by-minimize apps on icon click with bundle ID (9a21560)
- wire Minimize Window and minimized-tile restore action delegates (688bef7)
- wire folder stack toggle with magnification freeze coordination (f82cd37)
- apply live AX badges and background modal attention bounce (ef790fd)
- wire DKDockModel and DKActions bounce delegate callbacks (c0a6bcb)
- handle external Finder file drag-and-drop onto tiles or Dock bar (e58ec7c)
- freeze magnification on two-finger trackpad touch with timeout (eb18bc5)
- wire right-click freeze and menu dismissal reconciliation (c0e8189)
- adopt native macOS 27 speech-bubble beak context menu popover (ea3e4e7)
- present context menus using manual edge-clamped positioning (2d54e5d)
- handle mouseUp transport clicks, poof removal, and tile activation (64dcf1f)
- handle live scrub drag, separator resize, and tile drag-reorder (8c63e60)
- float live drag preview panel when dragging a Dock tile (1056cdf)
- handle mouseDown press dim, press scale, and Control-click menu (7d8090a)
- reset hover, cursor, tooltip, and Mini Player timer on mouseExit (85d2660)
- route pointer hover tracking across tiles, separator, and player (0d55c78)
- pin floating Liquid Glass tooltip to hovered tile or vertical card (f81b1a7)
- apply floor, Mini Player, and tile frames inside CATransaction (1608571)
- advance springs and solve unified layout inside renderFrameAtMs (fa65f57)
- implement autohide edge trigger and global mouse tracking (3677cbd)
- implement fisheye magnification and autohide ramp transitions (cf8533d)
- freeze fisheye magnification in place during context menus (98a55e5)
- add Mini Player right-click context menu actions (2595f68)
- connect NowPlayingMonitor snapshots to Mini Player lifecycle (09e6877)
- drive inline Mini Player visibility spring and hide grace timer (e7d46e6)
- synchronize tile CALayer tree and appearance changes (52ba97c)
- start observers, theme notifications, and global mouse monitor (03b1f12)
- create floating borderless Dock panel and CADisplayLink pump (1571c42)
- wire DKDockBarController initialization and owned subsystems (122c720)
- implement DKDockHostView hit-test passthrough and drag events (9a2c54d)
- mount DKTilesOverlayView strictly above NSGlassEffectView (dc50596)
- implement poof cloud removal window animation (9dc6f89)
- declare DKDockBarController coordinator interface (4c88e8a)
- use exact per-effect 500, 200, and 400ms durations on minimize (09a8350)
- expose hidden-by-minimize and animation progress delegate hooks (e35b4cc)
- intercept double-click titlebar minimize when macOS pref enabled (1bb3ef2)
- add system-wide AX hit-test fallback for ViewBridge and Catalyst (0104384)
- reconcile externally minimized AXWindows on background sync queue (1fa57b0)
- handle workspace unhide and terminate cleanup for minimized apps (fad5969)
- implement reverse Genie un-minimize and real window reveal (a5a3e6e)
- implement single-window app-hide and multi-window minimize flow (b7545be)
- add AX window lookup and fallback snapshot generator (45a2d91)
- intercept yellow traffic-light mouse clicks via Z-order CG list (443e6cb)
- intercept Cmd+M keyboard shortcut to minimize into DockClone (db7b9de)
- run CGEventTap on dedicated user-interactive worker thread (8b135c8)
- implement manager lifecycle, trust watcher, and quit safety (162e29f)
- add CGWindow bounds lookup and initial visible window counter (eef22ff)
- resolve private _AXUIElementGetWindow and AX attribute helpers (67825db)
- declare DKMinimizedWindowEntry and DKWindowMinimizeManager API (25d1429)
- add Frame-0 hide callback, 24ms un-minimize hold, and tail fade (2c80aab)
- raise Genie mesh tessellation to 12 columns for curved edges (8599b4b)
- add offscreen Metal debug frame renderer for headless tests (b09725f)
- implement live 120fps renderTick command encoding loop (52c7885)
- tessellate CGPointWarp mesh into GPU triangles for Metal pass (bfb615f)
- implement playAnimationWithWindowImage and cancelAll scheduling (a98cec4)
- create click-through CAMetalLayer overlay window and display link (f8fa40e)
- upload CGImage window snapshots into mipmapped Metal textures (e00d158)
- initialize Metal render pipeline, sampler, and vertex ring (f938073)
- add Quartz-to-AppKit conversion and SLSHWCaptureWindowList (3bb53ae)
- implement Metal shader source and active animation state object (d7799c9)
- declare DKGenieOverlayController Metal overlay interface (09e71f4)
- implement WASuckAnimation 70px cell warp matching 0x100036c28 (0973566)
- implement exact Scale 2x2 cosine mesh matching 0x100036b40 (317f099)
- emit CGPointWarp Genie vertex grid and straight Dock-entry tail (9100325)
- implement directional Genie decomposition and pinch-slide timing (2ad363b)
- implement adaptive cosine S-curve subdivider matching 0x100069ce0 (6367816)
- implement minimize duration resolver and edge direction mapping (0072876)
- add per-effect 500, 200, and 400ms constants from 0x10026603c (e47c0a8)
- declare C warp mesh structs and Genie, Scale, and Suck API (0e50b65)
- add placeholder fade-out minimize stub prior to Genie engine (9386078)
- align hairline scrub bar strictly beneath right content column (d8f8cea)
- switch Mini Player typography and controls to Medium SF weights (341ea20)
- expose DKMiniPlayerHitLike region for interactive heart toggle (7d562a3)
- add 120fps marquee easing, live timestamp, and layout hit-tests (3a9728b)
- add smooth directional track transitions and zero-jitter pause (2341db1)
- add album-color gradient backdrop and bold control symbols v1 (ab8ca24)
- build Mini Player layer tree with backdrop and transport controls (3ec24b2)
- implement Mini Player symbol rasterizer and artwork helpers (b40c04f)
- declare DKMiniPlayerLayer hit regions and visual tick API (c1c1b8f)
- add prototype glossy top specular sheen helper for Mini Player (43601e6)
- add prototype 4-bar audio equalizer layer for Mini Player (90fba9a)
- add favorite state polling and toggle for Apple Music and media (fe38b66)
- implement MediaRemote playback transport and seek commands (e351832)
- parse MediaRemoteAdapter JSON lines with base64 artwork decode (ac6fb7f)
- launch and stream mediaremote-adapter.pl subprocess via pipe (835441c)
- implement adapter bundle discovery and monitoring lifecycle (3ed318b)
- implement snapshot elapsed interpolation and color extraction (d40259c)
- declare DKNowPlayingSnapshot and DKNowPlayingMonitor interface (8152b8f)
- vendor MediaRemoteAdapter private bridge framework (5d5139f)
- vendor MediaRemoteAdapter perl bridge script (8455f28)
- wire main delegate menu bar and DockBar startup sequence (c5480f0)
- wire Minimize Effect, Stack sort/display, and folder sorter (0d848fb)
- dispatch DockMenus.plist commands for Hide, Quit, and Settings (a6b96c4)
- implement file drag-and-drop onto apps, folders, and Trash (5fdee2c)
- implement primary click launch, reopen, and bounce dispatch (df10c3f)
- build application, folder, Trash, and minimized window menus (8e5378d)
- build Dock settings context menu matching DockMenus.plist (7f57c11)
- implement Finder AppleEvent Empty Trash helper in DKActions (525b311)
- declare DKActions primary click, drop, and context menu API (6e0eb91)
- add manual NSMenu screen-edge clamping helper for context menus (ea6e608)
- detect background modal sheets to trigger attention bounce (5c8210c)
- implement AX attribute helpers and observer lifecycle (e71abf9)
- declare live system observer for Dock badges and attention state (fbffb41)
- implement Liquid Glass Grid stack popup with folder drill-down (7175cc9)
- implement curved Fan arc stack rendering with R=3000pt geometry (bbd97df)
- implement Stack lifecycle, dismiss monitors, and List menu mode (9dbd3c7)
- implement Fan row and Grid cell interactive views for Stacks (c0f09b3)
- declare Stack popup controller for Fan, Grid, and List views (d7458e2)
- implement floating Liquid Glass tooltip panel in DKLabelWindow (fff113a)
- calibrate Clear Liquid Glass refractive optics and soft rim (ed12a53)
- implement NSGlassEffectView container with Clear variant probe (cc88fee)
- declare DKGlassFloorView and DKLabelWindow interfaces (dbd45aa)
- add initial NSVisualEffectView Gaussian blur floor prototype (5bbd392)
- add spacer tiles and minimized window tile management (1786796)
- implement tile pin, remove, drag-reorder, and URL drop (894396e)
- track unpinned running apps and 3-slot Recent Apps section (7fb0b99)
- wire NSWorkspace process tracking and frontmost dot sync (589eb1b)
- implement pinned app, separator, other, and trash composition (8cb22d7)
- declare DKDockModel ordered tile sections and mutations (ab04484)
- render minimized window thumbnail tile with app badge (4250b8e)
- render fanned folder stack previews sorted by user preference (2842ab9)
- implement Tile bounce lifecycle and press-scale animations (79e6e70)
- implement DKTileLayer icon, press transform, and layout (2f1e794)
- implement red notification status badge pill layer (586e551)
- implement running indicator dot and download progress layers (64273ee)
- declare tile sublayers and Tile model interface (3965c0f)
- render dynamic macOS Calendar icon with localized weekday (2aa9a5e)
- load genuine macOS Dock trash icons for light and dark modes (545f713)
- implement kqueue trash directory watcher and fullness check (a7c2a81)
- declare Trash fullness monitor and Dock asset loader (6c40fd1)
- import persistent apps, folders, and settings from com.apple.dock (b52e112)
- add preference persistence and stock fallback tile defaults (a1c88a3)
- implement DKPreferences defaults and isolated domain loading (a28d138)
- implement DKTileRecord dictionary serialization and copying (0ddf92f)
- declare preferences model and tile record serialization (a5d49d9)
- add indicator tier, progress fill, and stack fan/grid solvers (faf7cac)
- add parabolic launch and 3-volley attention bounce physics (3e4b74e)
- implement 6-stage DockBar layout solver for all edges (d0a434a)
- implement monotonic fisheye coordinate warp and binary inverse (c2b028b)
- implement fisheye and autohide duration timing formulas (0e36d30)
- implement Liquid Glass floor insets and corner radius table (68bba6d)
- declare 6-stage Dock geometry solver and stack math API (0e32f71)
- add float-rect animated property interpolation helpers (f0413a8)
- implement cosine and linear animated float evaluators (2dbcda5)
- declare float and float-rect animated property structures (2adbdca)
- add DockMenus command IDs and binary layout constants (f31bd77)
- define orientation, tile kind, and stack enums in DKTypes (e36639b)
- add Vietnamese localization string table (80723f9)
- add English localization string table (a74d825)
- add application entry point and DockClone app delegate (fd6afea)

### Performance
- filter background AX minimize sync to PIDs owning layer-0 windows (692f753)
- poll live AX badges and background modals on serial queue (c636372)

### Bug Fixes
- make bounce tests respect Reduce Motion on CI runners (d5e9e7c)
- resolve effectIsInteractive at runtime so CI builds on the macOS 26 SDK (679f41a)
- rebuild App Groups 3x3 Liquid Glass, sharp Radial Arc, and Dock icon (6a6180a)
- prevent transparent Dock and Fan margins from stealing clicks (2d76d12)
- keep multi-window minimize inside Cove and tighten HID EventTap (b54c7b1)
- redesign Hover Window Preview and fix Drop Shelf drag detection (86cc852)
- reliably bring running app windows to front on Dock click (3f10dfb)
- keep Mini Player visible across pauses and track transitions (4ba9c3c)
- lock multiple rigid inline slots against hover magnification (20790cf)
- eliminate Finder duplicate minimize and double window open (f5a9c3f)
- repair mini player like hit area and real player favorite sync (d1a00da)
- eliminate double minimize and restore animations across all effects (e930306)
- compute settled aspect-fitted Genie target rect matching tile art (36703c5)
- wire hidden-by-minimize and smooth tile crossfade in controller (27e8bd9)
- support Cmd+M on CoreServices accessory apps and raise AX timeout (c5eb4b5)
- widen titlebar fast-filter band to 88pt for Liquid Glass toolbars (6d17d64)
- stop breaking Z-order scan on layer>0 hover tooltips over buttons (488c4b5)
- default missing AXEnabled attribute to YES on Catalyst buttons (26274f8)
- taper elevation shadow width proportionally along Genie neck (e94f746)
- match macOS 27 14pt window corner radius in shadow SDF (ed2029f)
- expand Metal vertex ring to 24576 vertices to avoid 4KB truncation (58a3847)
- refine dark-mode scrim contrast and timestamp legibility (bcefddf)
- drop redundant runningApplications snapshot in favorite refresh (a60d41c)
- widen tooltip horizontal padding to stop Vietnamese glyph clipping (68d0045)
- gate hidden-app dimming behind showHidden and minimize tracking (14453ce)
- suppress launch bounce on Finder, Apps, and Mission Control (477fe66)
- tighten running dot offset inside Liquid Glass floor margin (54a2036)
- request 512px Retina icon representation to eliminate blur (cdc593d)
- add showHidden preference defaulting to NO like stock Dock (158f9a2)

### Other Changes
- refresh README with Cove Liquid Glass app logo and architecture (0ca4c0a)
- enforce English-only localization across Cove (67fcac0)
- write concise architecture README for Cove (a5fd173)
- verify Messages pill, Settings, Onboarding, and Cove domain (fd12cdb)
- rebrand application bundle to Cove under com.william.cove (95cd13c)
- document MediaRemoteAdapter Mini Player and Genie in README (a1c6cea)
- remove temporary EventTap diagnostic shell script (034832c)
- auto-select Apple Development signing cert to preserve TCC grants (85a8f0c)
- remove ad-hoc signing helper script (68d60d6)
- add temporary Accessibility diagnostics script during tap tuning (0e016ec)
- assert non-dimming hidden PIDs and aspect-fitted thumbnail rect (d00c1b1)
- add Metal offscreen Genie render test in GlassAndTileTests (49dbbe7)
- document Genie, Scale, Suck addresses and SIP boundaries in RE doc (6957905)
- add Scale, Suck, and per-effect duration tests in GeometryTests (7af55b0)
- add Genie boundary, funnel pinch, and edge endpoint tests (41b9d0e)
- delete placeholder fade-out minimize stub (5b14a26)
- add magnification freeze and Mini Player lifecycle assertions (7e43d69)
- add GlassAndTileTests covering Liquid Glass optics and icons (b1509e3)
- replace opaque Mini Player gradient with whisper glass wash (1c7840e)
- tighten horizontal Mini Player scale factor to 3.45 units (a97f0f2)
- delete glossy top specular sheen prototype helper (e635287)
- delete 4-bar audio equalizer prototype layer (3838528)
- bundle MediaRemoteAdapter resources and sign framework slice (36cba29)
- vendor MediaRemoteAdapter license and client manifest (09a4502)
- promote scratch offsets into structured ReverseEngineering doc (7189004)
- remove manual menu anchor helper in favor of native beak (3436ac4)
- delete obsolete Gaussian blur fallback unit test (3a241ef)
- delete obsolete NSVisualEffectView Gaussian blur fallback (71491e4)
- add unit test for initial Gaussian blur backdrop fallback (12907b6)
- ensure build script cleans stale test binaries between runs (101b671)
- add reorder, spacer, folder sort, and menu tag assertions (1d4ef40)
- add ModelAndActionsTests for Finder, Trash, and pin invariants (a8e502f)
- add launch bounce, attention volley, and stack solver tests (88ce9d9)
- add fisheye zero-gap continuity and unwarp roundtrip tests (6b5c7ad)
- add exact floor inset and corner radius threshold tests (2671427)
- add animated property unit tests in GeometryTests (cb02069)
- add Debug, ASan, and TSan build modes with strict warnings (ae70725)
- add initial Release clang build driver for C and Objective-C (f8ddf5f)
- add ad-hoc codesign helper script for early local runs (86ff5e2)
- record initial Dock binary scratch offsets from arm64e dump (61ae533)
- add initial project README describing scope and build layout (925f82f)
- add app bundle manifest for DockClone (d5903bb)
- add gitignore rules for build artifacts and finder metadata (16fd754)

### Contributors
- @williamcachamwri

### Features
- Bundle Sparkle 2.11.0 framework with EdDSA signing, Settings About update controls, DMG packager, and automated GitHub Actions CI/CD release pipeline.
- Unify 1:1 thick-bevel Liquid Glass (`DKGlassStyleLiquidSquircle`) across App Group 3x3 grids, 2x2 App Group Dock tiles, the inline Messages unread pill, and the inline Now Playing Mini Player.
- Lock App Group Glass Grid to a constant 3x3 square frame even on pages with a single app and slide page contents cleanly inside the stationary glass window.

### Contributors
- @williamcachamwri
