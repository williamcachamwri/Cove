# Contributing to Cove

Thanks for your interest in contributing to **Cove**. Every pull request, bug report, and performance fix helps make Cove closer to native macOS perfection.

## Prerequisites

- **Apple Silicon (`arm64`)**; deployment target is **macOS 14.0**. The CI workflow targets macOS 15 and 26 hosts.
- Xcode with command-line tools (`clang`, `swiftc`, `actool`, `hdiutil`, `codesign`, `sqlite3`)
- Python 3 (for release changelog and appcast scripts)

## Getting Started

```bash
git clone https://github.com/williamcachamwri/Cove.git
cd Cove

# Fetch Sparkle 2, build Cove.app (Release), and run all unit & integration tests
./Scripts/build.sh Release test

# Package a local installer DMG
./Scripts/create_dmg.sh build/Release/Cove.app
```

## Architecture Rules

Cove maintains a strict separation between the real-time Dock core and auxiliary preference windows:

- **Pure C11 (`Sources/Core/*.c`, `Sources/WindowManagement/DKGenieEffect.c`)**: Layout solver, sine-integrated fisheye warp, animated properties, spring physics, and Metal Genie/Scale/Suck mesh math.
- **Pure Objective-C (`Sources/App/`, `Sources/Core/`, `Sources/Dock/`, `Sources/WindowManagement/`, `Sources/Monitors/`, `Sources/Features/`)**: Dock floor (`NSGlassEffectView`), tile layers, App Groups, Smart Stacks, Drop Shelf, Hover Window Previews, Mini Player, Messages pill, Calendar & Weather widgets, Metal minimize compositor, SkyLight ANR checks, and Sparkle updater bridge.
- **SwiftUI (`Sources/UI/CoveSettingsUI.swift`, `Sources/UI/CoveOnboardingUI.swift`)**: Strictly limited to Preferences and First-Launch Onboarding. Do not move Dock runtime rendering or event handling into SwiftUI.

### SIP & User-Space Safety

- Never patch or inject into `Dock.app`, `Finder.app`, or any system binary.
- Never write to Apple's `com.apple.dock` preference domain (Cove stores its own state in `com.william.cove`).
- Keep `~/Library/Messages/chat.db` access strictly `SQLITE_OPEN_READONLY`.
- Every build must compile cleanly under `-Wall -Wextra -Werror`.

## Verification Checklist

Before opening a pull request, run:

```bash
# 1. Release build + GeometryTests + ModelAndActionsTests + GlassAndTileTests
./Scripts/build.sh Release test

# 2. Validate shell & Python release tooling
bash -n Scripts/*.sh
python3 -m py_compile Scripts/*.py
```

For UI, Liquid Glass, or animation changes, visually inspect the live build on Retina hardware and include before/after screenshots in your PR description.

## Commit Convention

Use conventional commit prefixes **without a scope** in commit titles and PR titles:

- Good: `fix: prevent duplicate minimize on multi-window apps`
- Good: `feat: add radial arc paging controls`
- Good: `perf: avoid redundant backdrop optics refresh`
- Avoid: `fix(minimize): ...` or `feat(dock): ...`

Explain *why* the change was needed and how it was verified in the commit body.

## Releasing a Version

Releases are automated by `.github/workflows/release.yml`:

1. Push a semantic version tag (`git tag v1.0.0 && git push origin v1.0.0`) or run the **Release** workflow manually via GitHub Actions.
2. GitHub Actions builds and tests `Cove.app`, packages `Cove-v<version>-arm64.dmg`, signs it with `SPARKLE_PRIVATE_ED_KEY`, generates the commit changelog with contributor `@mention` credits, updates `appcast.xml` and `CHANGELOG.md`, and publishes the GitHub Release.

## Code of Conduct

All contributors are expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
