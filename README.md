<div align="center">
  <img src="assets/cove-icon.png" width="112" height="112" alt="Cove" />

  <h1>Cove</h1>
  <p><strong>The macOS Dock, reimagined in native Liquid Glass.</strong></p>

  <p>
    Built with <strong>C11</strong>, <strong>Objective-C</strong>, <strong>Metal</strong>, <strong>SwiftUI</strong>, and <a href="https://sparkle-project.org/">Sparkle 2</a>.
  </p>

  <p>
    <a href="https://github.com/williamcachamwri/Cove/releases/latest"><img src="https://img.shields.io/github/v/release/williamcachamwri/Cove?style=flat-square&label=release&color=1f2937" alt="Latest release" /></a>
    <a href="https://github.com/williamcachamwri/Cove/releases"><img src="https://img.shields.io/github/downloads/williamcachamwri/Cove/total?style=flat-square&color=1f2937" alt="Downloads" /></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-1f2937?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Arch-Apple%20Silicon-1f2937?style=flat-square" alt="Apple Silicon" />
    <img src="https://img.shields.io/badge/SIP-Enabled-1f8b4c?style=flat-square" alt="SIP Enabled" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-1f2937?style=flat-square" alt="MIT License" /></a>
  </p>

  <p>
    <a href="#preview">Preview</a> •
    <a href="#what-cove-can-do">Features</a> •
    <a href="#install">Install</a> •
    <a href="#shortcuts">Shortcuts</a> •
    <a href="#permissions">Permissions</a> •
    <a href="#build-from-source">Build</a> •
    <a href="CHANGELOG.md">Changelog</a>
  </p>
</div>

<p align="center">
  <img src="assets/concept-hero.jpg" width="100%" alt="Cove Liquid Glass Dock, inline widgets, and Dock-anchored Bezel Notch on macOS" />
</p>

Cove is a native user-space replacement Dock for Apple Silicon Macs. It uses AppKit's Liquid Glass on macOS 26+ (falling back gracefully to frosted vibrancy on macOS 14–15), pairs stock `Dock.app` layout and fisheye physics with inline widgets, App Groups, a Dock-anchored hardware notch, and 120fps Metal window minimization — all with System Integrity Protection enabled and without ever touching `com.apple.dock`.

## Preview

<p align="center">
  <img src="assets/demo-notch-hud.gif" width="100%" alt="Cove Dock-anchored Liquid Glass Notch showing Volume, Brightness sun rays, and Live Mic activity" />
  <br />
  <sub>Dock-anchored Liquid Glass Notch — Volume, Brightness with elongating sun rays, and Live Mic &amp; Download activities</sub>
</p>

<p align="center">
  <img src="assets/demo-dock-interactions.gif" width="100%" alt="Cove Dock fisheye magnification wave and paged 3x3 Liquid Glass App Group" />
  <br />
  <sub>Sine-integrated fisheye magnification with rigid inline widgets and paged 3×3 Liquid Glass App Groups</sub>
</p>

<table>
  <tr>
    <td width="50%">
      <img src="assets/concept-app-groups.jpg" alt="Cove App Groups in 3x3 Liquid Glass Grid and Radial Arc Fan styles" />
      <p align="center"><sub>App Groups — 3×3 Liquid Glass Grid &amp; Radial Arc Fan</sub></p>
    </td>
    <td width="50%">
      <img src="assets/concept-widgets.jpg" alt="Cove Calendar Quick-Peek and Weather Quick-Peek Liquid Glass popovers" />
      <p align="center"><sub>Calendar &amp; Weather Quick-Peek popovers</sub></p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="assets/concept-stacks-shelf.jpg" alt="Cove Downloads Smart Stack Fan and Transient Liquid Glass Drop Shelf" />
      <p align="center"><sub>Smart Stack Fan &amp; transient Liquid Glass Drop Shelf</sub></p>
    </td>
    <td width="50%">
      <img src="assets/concept-settings.jpg" alt="Cove native 9-tab SwiftUI Preferences window" />
      <p align="center"><sub>Native 9-tab SwiftUI Preferences</sub></p>
    </td>
  </tr>
</table>

## What Cove can do

- **Native Liquid Glass Dock (macOS 14–27)**
  - Implements stock `Dock.app` layout geometry, sine-integrated fisheye magnification, live macOS 26/27 Clear & Tinted icon appearance sync, press-and-hold menus, fullscreen auto-hide, drag-to-Trash file deletion, and LaunchServices menu-bar app tracking.
  - Zero-idle-CPU animation loop: springs, slides, and bounces sleep completely once settled, and transparent pixels outside the Dock pass clicks straight through.
  - **[Glass Ripple](assets/GlassRipple.mp4)** is on by default. Turn it off in **Settings → Behavior → Autohide & Motion**. A reflection follows the pointer and parts on press. The active app gets a wider indicator, badge counts roll, and a file drag shows how long until its target opens. These effects share the Dock’s animation loop or use Core Animation and respect Reduce Motion. The preview uses a simulated glass backdrop.
- **Dock-Anchored Liquid Glass Notch & Live Activities**
  - Hardware Volume, Brightness (with elongating sun rays), Keyboard Backlight, Input Source, Caps Lock, Bluetooth battery, and MagSafe status rise seamlessly from the center of the Dock floor with rolling odometer digits.
  - Persistent Layer-2 Live Activities keep active Microphone privacy (with one-click Mute) and live Downloads / Finder transfers pinned cleanly until complete, with direct handoff to the Drop Shelf.
- **Inline Widgets & Quick-Peek Popovers**
  - **Now Playing Mini Player:** Artwork, transport controls, live scrub bar, and tri-state favorite sync across Apple Music, Spotify, browsers, and system players.
  - **Calendar & Weather:** Choose between hover Quick-Peek popovers or inline Dock pills with next-meeting countdowns, join links, and Open-Meteo forecasts (off by default).
  - **Messages Unread Pill:** Optional read-only unread contact avatars right beside Messages.
  - Drag any standalone widget pill anywhere along the Dock; multiple pills compress cleanly on 13″/14″ screens while staying locked against fisheye warp.
- **App Groups**
  - Drag any Dock app onto another to bundle up to 9 apps per page with swipe paging, cross-page drag reorder, live drag-out back onto the Dock, aggregated numeric badges, and per-group switching between **3×3 Liquid Glass Grid** and **Radial Arc Fan**.
- **Metal Genie Minimize & Menu-Bar Safety**
  - 2-pass Metal Genie, Scale, and Suck animations with stage isolation so stock `Dock.app` never double-animates — including floating and `LSUIElement` menu-bar app Settings windows and crash-safe window recovery.
- **Smart Stacks & Drop Shelf**
  - Live `kqueue` folder watchers refresh 3-card QuickLook stack previews, bounce on finished downloads, and open in curved Fan or Grid layouts. Dragging files near the Dock raises a transient Liquid Glass Drop Shelf that follows you across Spaces.

For deeper architecture notes and reverse-engineering findings, see [Docs/ReverseEngineering.md](Docs/ReverseEngineering.md) and [SECURITY.md](SECURITY.md).

## Install

1. Download the latest `Cove-vX.Y.Z-arm64.dmg` from [GitHub Releases](https://github.com/williamcachamwri/Cove/releases/latest).
2. If macOS Gatekeeper flags the downloaded DMG, clear the quarantine attribute before opening:

```bash
xattr -d com.apple.quarantine ~/Downloads/Cove-vX.Y.Z-arm64.dmg
open ~/Downloads/Cove-vX.Y.Z-arm64.dmg
```

3. Drag **Cove.app** to `/Applications` (if blocked after copying, run `xattr -dr com.apple.quarantine /Applications/Cove.app`).
4. Launch Cove and grant permissions as needed. Signed in-app updates arrive via Sparkle 2 (**Settings → About → Check for Updates**).

## Requirements

macOS 14.0 or later on Apple Silicon (`arm64`). Liquid Glass renders natively on macOS 26+ and falls back to AppKit vibrancy on macOS 14–15. Runs strictly in user space with SIP enabled and never writes to `com.apple.dock`.

## Shortcuts

| Action | Shortcut |
| --- | --- |
| Open Cove Settings | `⌘,` |
| Measure Dock performance while Cove Settings is active | `⇧⌘P` |
| Focus the Dock and find an app | `⌃F3`, then type the start of its name. Repeat the first letter to cycle through matches. |
| Move forward or back while focused | `Tab` / `⇧Tab`, or the arrows along the Dock |
| Jump between running apps while focused | `⌥` + arrow along the Dock |
| Open the selected item or leave the Dock | `Return` / `Esc` |
| Toggle Auto-Hide Dock | `⌥⌘D` |
| Minimize frontmost window into Cove | `⌘M` |
| Slow-motion Genie / Scale / Suck | `⇧` + Minimize |
| Empty Trash without confirmation | `⌥` + Empty Trash |
| Reveal app or folder in Finder | `⌘` + Click tile |
| Open context menu without right-click | Click &amp; Hold (`0.5s`) |

## Permissions

Cove makes zero network requests outside optional Sparkle update checks and optional Weather forecasts. See [SECURITY.md](SECURITY.md) for the full privacy and security model.

| Permission | Purpose | Requirement |
| --- | --- | --- |
| Accessibility | Intercepts minimize traffic lights &amp; `⌘M`, manages crash-safe window recovery, syncs Mini Player Like | Recommended |
| Screen Recording | Captures 2× Retina window textures for Metal Genie, Minimize Stage, and Hover Window Previews | Recommended |
| Full Disk Access | Read-only `SQLITE_OPEN_READONLY` access to `~/Library/Messages/chat.db` for unread avatars | Optional |
| Contacts | Resolves sender portraits and names in the Messages pill | Optional |
| Calendar | Read-only EventKit access for Calendar Quick-Peek and inline countdown pill | Optional |

## Build from source

Requires Apple Silicon and Xcode.

```bash
git clone https://github.com/williamcachamwri/Cove.git
cd Cove

# Fetch Sparkle 2, build Release Cove.app, sign, and run all test suites
./Scripts/build.sh Release test

# Install to /Applications and launch
./Scripts/install.sh
```

Builds require a valid Developer ID Application or Apple Development identity. Set `CODESIGN_IDENTITY` or put its full name or fingerprint on the first line of the ignored `.codesign-identity` file. With multiple identities the build pins its automatic selection. Use the same certificate and private key in the release workflow’s `MACOS_CERT_P12` secret across Sparkle updates.

For permission testing, launch only `/Applications/Cove.app`. The installer checks that the designated requirement matches the installed copy before swapping bundles. Without a signing identity, `./Scripts/build.sh Release test-only` runs tests without producing an app.

Run AddressSanitizer and release-workflow security tests with:

```bash
./Scripts/build.sh ASan test
python3 -m unittest Tests/test_release_security.py
```

For live measurements, open Cove Settings and press `⇧⌘P`. Choose **Automatic Sweep** to exercise the hover handler on the live Dock without moving the system cursor, or **My Mouse** to use real pointer input after the beep. Cove samples a 4-second baseline and 10 seconds of movement. FPS counts completed Dock display-link callbacks. An idle Dock can report zero. CPU is relative to one core, and RAM is the process’s physical footprint sampled every 200 ms. The measurement stops automatically.

Run `./Scripts/build.sh Release benchmark` to measure fisheye layout, then compare moving labels with Glass Ripple off and on. The benchmark reports median and 95th-percentile main-thread times over 480 frames using fixed screen geometry. It excludes GPU work and display refresh.

## Contributing

Issues and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) before opening a PR. See [CHANGELOG.md](CHANGELOG.md) for release history.

## License

MIT License. See [LICENSE](LICENSE). Cove is an independent open-source project and is not affiliated with Apple.
