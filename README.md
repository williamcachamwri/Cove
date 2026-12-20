# Cove (`com.william.cove`)

A pure C & Objective-C (zero Swift) native macOS Liquid Glass Dock with reverse-engineered Apple Dock physics, 2-pass Metal Genie/Scale/Suck minimize animations, inline Now Playing Mini Player, inline Messages unread contact avatars pill, Snapzy-styled Settings, and Atoll-styled Guided First Launch Onboarding.

## Features

- **Authentic macOS Liquid Glass Optics:** Real `NSGlassEffectView` (`style = Clear`, `cornerCurve = Continuous`) with zero icon refraction bleed, exact `0x100078598` insets, and sine-integrated Apple fisheye wave.
- **Zero-Duplicate Metal Genie, Scale & Suck:** Lock-protected hover pre-cache (`< 0.2ms` in HID `CGEventTap`), paired `LeftMouseUp` swallowing, and strict single-owner animation dispatch so Cove and Stock Dock never double-animate on minimize or reopen.
- **Inline Now Playing Mini Player:** Universal `MediaRemoteAdapter` stream with real 4-tier Like/Favorite synchronization (Apple Music AppleScript, background Accessibility menu & Electron DOM control for SodaMusic/Spotify/NetEase/YouTube Music, plus persistent local favorites).
- **Inline Messages Unread Contact Avatars Pill:** Read-only `sqlite3` monitor on `~/Library/Messages/chat.db` with `kqueue` WAL watcher, `Contacts.framework` portraits / crisp monogram fallback, red unread dots, hover preview tooltip, and one-click jump to conversation.
- **Snapzy-Styled Settings & Atoll-Styled Onboarding:** Pure Objective-C AppKit windows with searchable sidebar, duotone heroes, grouped cards, live permission checks, and schematic visual layout selection.
- **Native Liquid Glass App Icon:** Authored in Icon Composer (`Icon/AppIcon.icon`), compiled with `actool` into `Assets.car` + `AppIcon.icns`, verified across Default, Dark, Tinted, Clear, 32pt, and 16pt via `ictool`.

## Build & Test

```bash
./Scripts/build.sh Release test
./Scripts/build.sh Debug test
./Scripts/build.sh ASan test
./Scripts/build.sh TSan test
```
