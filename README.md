# DockClone (Pure C / Objective-C macOS Dock Clone)

A standalone, SIP-safe 1:1 reverse-engineered clone of macOS `Dock.app` (`com.apple.dock` `2571.1.32.402`) written **100% in pure `.c`, `.h`, and `.m`** (zero Swift files).

## Highlights

- **Exact reverse-engineered Apple math & physics (`Sources/DKGeometry.c`, `Sources/DKAnimatedProperty.c`)**:
  - Integrated sinusoidal fisheye coordinate warp `F(x) = x + realScale * sin((x - fishCenter) * pi / (2 * fishSize))` (`0x100011a30..0x100011d30`) with exact `fSize = 3.0`, `fishSpeed = 42ms`, `moveSpeed = 270ms`, and zero gap/overlap between neighboring tiles.
  - Exact `DockFloatAnimatedProperty` / `DockFloatRectAnimatedProperty` cosine ease-in-out (`0.5 - 0.5 * cos(pi * t / d)`).
  - Exact macOS 27 `ModernFloorLayer` insets (`0x100078598`), corner radius tiers (`12/15/22/28/48 pt` at `0x1000ea2b4`), `5 pt` edge gap, and `0.45x` separator scale (`0x1000989fc`).
  - Exact autohide offset (`0x100077ef4`) and logarithmic reveal/hide duration (`0x10005c03c` / `0x10005c314`).
  - Exact launch bounce (`350ms` half-period parabolic, graceful bottom landing) AND 3-bounce damped attention physics (`500ms @ 1.0`, `326ms @ 0.5`, `212ms @ 0.25` from `0x10002dc3c`) that peeks above an auto-hidden Dock (`0x100012154`).
  - Exact `DOCKStackFanLayer` circular arc (`R = 3000 pt`, `angle = -atan(y / (3000 - dx))` from `0x100072230`), `DOCKStackGridLayer` balanced grid (`128pt + 28pt` padding from `0x10001b4d4`) with subfolder drill-down + Go-Back button, and cascading List menu.
  - Exact `DOCKIndicatorLayer` (`33pt` threshold), `DOCKProgressLayer` (`-2.0f` sentinel, capsule fill, RTL), `DOCKLabelLayer` (`14pt` + `11pt` glass pill tooltip), and `DockMenus.plist` command IDs (`1000..10000`) with Option-key alternates (`Quit` ↔ `Force Quit`, `Hide` ↔ `Hide Others`, `Relaunch`).
- **100% Pure Objective-C Liquid Glass (`Sources/DKGlassFloorView.m`)**:
  - Uses native AppKit `NSGlassEffectView` (`NSGlassEffectViewStyleClear`) + safe runtime `CABackdropLayer` `glassBackground` optics tuning on macOS 27 (respecting Reduce Transparency, Increase Contrast, Dark/Light mode).
- **Full Interaction**:
  - ProMotion `CADisplayLink` animation pump (auto-pauses when idle for 0% CPU).
  - Live `NSWorkspace` running-app sync, Recent Apps section, live localized Calendar icon, `O_EVTONLY` + `com.apple.dock` Trash full/empty monitoring.
  - Drag-to-reorder with live neighbor sliding, drag-out Poof removal, separator drag-to-resize, external file drop onto App / Folder / Trash (with confirmation) / Dock pin.

## Build & Test

Requires Xcode with macOS 26+ / 27 SDK (`arm64`):

```sh
Scripts/build.sh Release test
Scripts/build.sh Debug test
Scripts/build.sh ASan test
Scripts/build.sh TSan test
```

Output bundle: `build/Release/DockClone.app` (ad-hoc signed, isolated preferences in `com.dockclone.Dock`, never modifies `com.apple.dock`).

See [Docs/ReverseEngineering.md](Docs/ReverseEngineering.md) for the complete REA Evidence & ARM64e address ledger.
