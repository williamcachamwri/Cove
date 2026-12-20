# Changelog

All notable changes to Cove will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Features
- Bundle Sparkle 2.11.0 framework with EdDSA signing, Settings About update controls, DMG packager, and automated GitHub Actions CI/CD release pipeline.
- Unify 1:1 thick-bevel Liquid Glass (`DKGlassStyleLiquidSquircle`) across App Group 3x3 grids, 2x2 App Group Dock tiles, the inline Messages unread pill, and the inline Now Playing Mini Player.
- Lock App Group Glass Grid to a constant 3x3 square frame even on pages with a single app and slide page contents cleanly inside the stationary glass window.

### Contributors
- @williamcachamwri

## [1.0.0] - 2026-12-20

### Features
- Pure C11 + Objective-C + Metal macOS 26/27 Clear Liquid Glass Dock (`NSGlassEffectView` + calibrated `CABackdropLayer` and `CASDFKeyFillHighlightEffect` optics).
- Exact 6-stage Dock geometry solver, sine-integrated fisheye magnification with multi-slot rigid locking, live separator resize, drag-to-reorder, poof removal, and magnification freeze during context menus or two-finger trackpad gestures.
- Zero-duplicate 2-pass Metal Genie, Scale, and Suck window minimization with off-tap traffic-light prefetch and multi-window parking.
- App Groups supporting up to 9 apps per page, drag-to-group creation, fixed 3x3 Liquid Glass Grid, and razor-sharp curved Radial Arc Fan.
- Inline Now Playing Mini Player (`MediaRemoteAdapter`) with scrub-to-seek, Like sync, and flicker-free pause and track transitions.
- Inline Messages unread contact avatars pill (`kqueue` + `SQLITE_OPEN_READONLY`) with Contacts portrait resolution and silhouette fallback.
- Hover Window Preview live Exposé strip, transient file Drop Shelf, and 1:1 curved Downloads Smart Stack Fan & Grid with QuickLook thumbnails.
- Native `Dock.app` press-and-hold (`0.50s` / `5pt` drag cancel) context menus, live SkyLight `CGSEventIsAppUnresponsive` detection with primary Force Quit / Relaunch handling, Auto-Hide Dock toggle, and optional Festive Finder icon.
- Native SwiftUI Preferences (7 sections) and Guided First-Launch Onboarding bridged into the C/Objective-C core.

### Contributors
- @williamcachamwri
