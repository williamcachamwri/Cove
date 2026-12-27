#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $(uname -s) != Darwin ]] || ! command -v xcrun >/dev/null; then
  echo "Cove builds require macOS and an installed Xcode toolchain." >&2
  exit 1
fi
DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"
mode=${1:-Release}
case "$mode" in
  Release) flags=(-O2); swift_flags=(-O) ;;
  Debug)   flags=(-O0); swift_flags=(-Onone) ;;
  ASan)    flags=(-O1 -fsanitize=address -fno-omit-frame-pointer); swift_flags=(-Onone -sanitize=address) ;;
  TSan)    flags=(-O1 -fsanitize=thread -fno-omit-frame-pointer);  swift_flags=(-Onone -sanitize=thread) ;;
  *) echo "Usage: $0 [Release|Debug|ASan|TSan] [test|benchmark]" >&2; exit 1 ;;
esac

# Compile Liquid Glass AppIcon if Assets.car is missing or stale
if [[ -d Icon/AppIcon.icon ]] && [[ ! -f Resources/Assets.car || Icon/AppIcon.icon/icon.json -nt Resources/Assets.car ]]; then
  if ! ./Scripts/make_icon.sh >/dev/null; then
    if [[ ! -s Resources/AppIcon.icns ]]; then
      echo "error: failed to compile the app icon and no fallback exists." >&2
      exit 1
    fi
    echo "warning: Icon Composer compilation failed; keeping existing app icon resources." >&2
  fi
fi

# Fetch and SHA-256 verify pinned Sparkle 2 framework
./Scripts/fetch_sparkle.sh

out="build/$mode"
app="$out/Cove.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks" "$out/obj"

sdk_path=$(xcrun --show-sdk-path)
include_flags=()
while IFS= read -r dir; do
  include_flags+=("-I$dir")
done < <(find Sources -type d | LC_ALL=C sort)

common_flags=("-mmacosx-version-min=${DEPLOYMENT_TARGET}" -arch arm64 -g "-fdebug-prefix-map=$PWD=." "-ffile-prefix-map=$PWD=." -Wall -Wextra -Werror "${include_flags[@]}" "-I$out/obj" -Fbuild/Sparkle "${flags[@]}")
c_flags=(-std=c11 "${common_flags[@]}")
objc_flags=(-fobjc-arc "${common_flags[@]}")
link_flags=(-Fbuild/Sparkle -framework Sparkle -framework AppKit -framework SwiftUI -framework Combine -framework CoreGraphics -framework CoreImage -framework QuartzCore -framework QuickLookThumbnailing -framework CoreText -framework CoreServices -framework ApplicationServices -framework Metal -framework Carbon -framework CoreAudio -framework AudioToolbox -framework IOKit -framework Contacts -framework EventKit -framework CoreLocation -framework MapKit -framework Security -weak_framework WeatherKit -weak_framework ScreenCaptureKit -framework Vision -framework PDFKit -framework Quartz -lsqlite3 -lm "-L$sdk_path/usr/lib/swift" -Wl,-rpath,/usr/lib/swift -Wl,-rpath,@executable_path/../Frameworks)

objects=()

# 0. Compile integrated Zig ZApps engine into a static library (libzapps_core.a)
zapps_lib="$out/obj/libzapps_core.a"
if ! command -v zig >/dev/null; then
  echo "error: zig compiler is required to build Cove's integrated ZApps engine (brew install zig)." >&2
  exit 1
fi
case "$mode" in
  Release) zig_opt="-OReleaseFast" ;;
  *)       zig_opt="-ODebug" ;;
esac
zig build-lib Sources/ZigZApps/core.zig \
  -target "aarch64-macos.${DEPLOYMENT_TARGET}" \
  "$zig_opt" -lc -fPIC -femit-bin="$zapps_lib"
objects+=("$zapps_lib")

# 1. Compile SwiftUI Settings & Onboarding ONLY (Snapzy 1:1 UI) and generate ObjC header
swift_sources=()
while IFS= read -r src; do
  swift_sources+=("$src")
done < <(find Sources/UI -name '*.swift' | LC_ALL=C sort)

swift_obj="$out/obj/CoveSwiftUI.o"
xcrun swiftc -parse-as-library -whole-module-optimization \
  -target "arm64-apple-macosx${DEPLOYMENT_TARGET}" \
  -sdk "$sdk_path" \
  -g -warnings-as-errors "${swift_flags[@]}" \
  "${include_flags[@]}" \
  -F build/Sparkle \
  -import-objc-header Sources/App/CoveSwiftBridge.h \
  -module-name CoveSwiftUI \
  -emit-object -emit-module-path "$out/obj/CoveSwiftUI.swiftmodule" -emit-objc-header -emit-objc-header-path "$out/obj/CoveSwiftUI-Swift.h" \
  "${swift_sources[@]}" \
  -o "$swift_obj"
objects+=("$swift_obj")

# 2. Compile pure C core engine modules
while IFS= read -r src; do
  obj="$out/obj/$(basename "$src" .c).o"
  xcrun clang "${c_flags[@]}" -c "$src" -o "$obj"
  objects+=("$obj")
done < <(find Sources -name '*.c' | LC_ALL=C sort)

# 3. Compile pure Objective-C Dock, Metal Genie, Mini Player, and Messages modules
while IFS= read -r src; do
  obj="$out/obj/$(basename "$src" .m).o"
  xcrun clang "${objc_flags[@]}" -c "$src" -o "$obj"
  objects+=("$obj")
done < <(find Sources -name '*.m' | LC_ALL=C sort)

# Validate and copy English-only resources + compiled Liquid Glass AppIcon assets
plutil -lint Info.plist Resources/en.lproj/Localizable.strings >/dev/null
cp Info.plist "$app/Contents/"
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $DEPLOYMENT_TARGET" "$app/Contents/Info.plist"
rm -rf "$app/Contents/Resources"/*.lproj
cp -R Resources/en.lproj "$app/Contents/Resources/"
if [[ -f Resources/Assets.car ]]; then
  cp Resources/Assets.car "$app/Contents/Resources/Assets.car"
fi
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi
if [[ -f Resources/FestiveFinder.png ]]; then
  cp Resources/FestiveFinder.png "$app/Contents/Resources/FestiveFinder.png"
fi
if [[ -d Resources/MediaRemoteAdapter ]]; then
  rm -rf "$app/Contents/Resources/MediaRemoteAdapter"
  cp -R Resources/MediaRemoteAdapter "$app/Contents/Resources/MediaRemoteAdapter"
fi

# Embed Sparkle 2 framework preserving symlinks
rm -rf "$app/Contents/Frameworks/Sparkle.framework"
ditto build/Sparkle/Sparkle.framework "$app/Contents/Frameworks/Sparkle.framework"

# Link Cove.app executable
exe="$app/Contents/MacOS/Cove"
xcrun clang "${objc_flags[@]}" "${objects[@]}" "${link_flags[@]}" -o "$exe"
xcrun dsymutil "$exe" -o "$out/Cove.dSYM"

# Sign with a stable Developer ID or Apple Development identity so macOS TCC
# permissions (Accessibility, Screen Recording, Full Disk Access, Contacts)
# persist across rebuilds and updates instead of resetting on ad-hoc CDHash changes.
sign_id="${CODESIGN_IDENTITY:-}"
if [[ -z "$sign_id" && -f ".codesign-identity" ]]; then
  sign_id=$(head -n 1 .codesign-identity | tr -d '\r\n')
fi
if [[ -z "$sign_id" ]]; then
  sign_id=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/{print $2}' | LC_ALL=C sort | head -n 1 || true)
fi
if [[ -z "$sign_id" ]]; then
  sign_id=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/{print $2}' | LC_ALL=C sort | head -n 1 || true)
fi
if [[ -z "$sign_id" ]]; then
  sign_id="-"
  echo "warning: no codesigning identity found; falling back to ad-hoc signing (macOS TCC permissions will reset on every rebuild)." >&2
fi

sign_opts=(--force --sign "$sign_id")
if [[ "$sign_id" == "Developer ID Application:"* ]]; then
  sign_opts+=(--options runtime --timestamp)
fi

if [[ -d "$app/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework" ]]; then
  codesign "${sign_opts[@]}" "$app/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework" >/dev/null
  codesign "${sign_opts[@]}" "$app/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapterTestClient" >/dev/null
fi
if [[ -d "$app/Contents/Frameworks/Sparkle.framework" ]]; then
  sp_ver="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
  codesign "${sign_opts[@]}" "$sp_ver/XPCServices/Downloader.xpc" >/dev/null
  codesign "${sign_opts[@]}" "$sp_ver/XPCServices/Installer.xpc" >/dev/null
  codesign "${sign_opts[@]}" "$sp_ver/Autoupdate" >/dev/null
  codesign "${sign_opts[@]}" "$sp_ver/Updater.app" >/dev/null
  codesign "${sign_opts[@]}" "$app/Contents/Frameworks/Sparkle.framework" >/dev/null
fi
codesign "${sign_opts[@]}" "$app" >/dev/null
codesign --verify --deep --strict "$app"
team_id=$(codesign -dv "$app" 2>&1 | awk -F= '/^TeamIdentifier=/{print $2; exit}')
echo "[$mode] Built and verified: $app ($(file -b "$exe"), signed: $sign_id, team: ${team_id:-none})"

if [[ ${2:-} == test || ${2:-} == benchmark ]]; then
  test_rpath="-Wl,-rpath,$PWD/build/Sparkle"
  test_objects=()
  for obj in "${objects[@]}"; do
    [[ "$obj" == "$out/obj/main.o" ]] || test_objects+=("$obj")
  done
fi

if [[ ${2:-} == benchmark ]]; then
  xcrun clang "${objc_flags[@]}" Tests/DockMotionBenchmark.m \
    "${test_objects[@]}" "${link_flags[@]}" "$test_rpath" -o "$out/DockMotionBenchmark"
  "$out/DockMotionBenchmark"
elif [[ ${2:-} == test ]]; then
  # 0. Zig ZApps Engine Unit Tests (SoA search, Unicode folding, categories, frecency, trackpad gesture)
  zig test Sources/ZigZApps/core.zig -lc

  # 1. Pure C Geometry, AnimatedProperty & Genie Effect Tests
  xcrun clang "${c_flags[@]}" Tests/GeometryTests.c "$out/obj/DKAnimatedProperty.o" "$out/obj/DKGeometry.o" "$out/obj/DKGenieEffect.o" -framework CoreGraphics -lm -o "$out/GeometryTests"
  "$out/GeometryTests"

  # 2. Deterministic Dock motion and input tests, including headless hosts.
  xcrun clang "${objc_flags[@]}" Tests/DockMotionTests.m \
    "${test_objects[@]}" "${link_flags[@]}" "$test_rpath" -o "$out/DockMotionTests"
  "$out/DockMotionTests"

  # 3. Model & DockMenus.plist Actions Tests
  xcrun clang "${objc_flags[@]}" Tests/ModelAndActionsTests.m \
    "$out/obj/DKAnimatedProperty.o" "$out/obj/DKGeometry.o" \
    "$out/obj/DKStockDockSuppressor.o" "$out/obj/DKPreferences.o" "$out/obj/DKIconAppearanceMonitor.o" "$out/obj/DKTrashMonitor.o" \
    "$out/obj/DKTile.o" "$out/obj/DKDockModel.o" "$out/obj/DKSystemObserver.o" "$out/obj/DKAppMenuProvider.o" "$out/obj/DKActions.o" \
    "${link_flags[@]}" "$test_rpath" -o "$out/ModelAndActionsTests"
  tmpdir=$(mktemp -d)
  "$out/ModelAndActionsTests" "$tmpdir"
  rm -rf "$tmpdir"

  # 4. Native NSGlassEffectView, TileLayer, MiniPlayer, Messages, SwiftUI Settings/Onboarding & Genie Tests
  xcrun clang "${objc_flags[@]}" Tests/GlassAndTileTests.m \
    "$swift_obj" \
    "$out/obj/DKAnimatedProperty.o" "$out/obj/DKGeometry.o" "$out/obj/DKGenieEffect.o" \
    "$out/obj/DKStockDockSuppressor.o" "$out/obj/DKPreferences.o" "$out/obj/DKIconAppearanceMonitor.o" "$out/obj/DKTrashMonitor.o" \
    "$out/obj/DKTile.o" "$out/obj/DKGlassFloorView.o" \
    "$out/obj/DKNowPlayingMonitor.o" "$out/obj/DKMiniPlayerLayer.o" \
    "$out/obj/DKMessagesMonitor.o" "$out/obj/DKMessagesPillLayer.o" \
    "$out/obj/DKSystemHUDMonitor.o" "$out/obj/DKBezelHUDLayer.o" \
    "$out/obj/DKGenieOverlayController.o" "$out/obj/DKWindowCapture.o" "$out/obj/DKMinimizeStage.o" "$out/obj/DKWindowMinimizeManager.o" \
    "$out/obj/DKDockModel.o" "$out/obj/DKAppMenuProvider.o" "$out/obj/DKActions.o" \
    "$out/obj/DKStackController.o" "$out/obj/DKAppGroupController.o" "$out/obj/DKWindowPreviewController.o" "$out/obj/DKCalendarPeekController.o" "$out/obj/DKCalendarPillLayer.o" "$out/obj/DKWeatherMonitor.o" "$out/obj/DKWeatherPeekController.o" "$out/obj/DKWeatherPillLayer.o" "$out/obj/DKDropShelfController.o" "$out/obj/DKSystemObserver.o" \
    "$out/obj/DKSparkleUpdater.o" \
    "$out/obj/ZAGlassView.o" "$out/obj/ZAIconCache.o" "$out/obj/ZAAppScanner.o" \
    "$out/obj/ZATrackpadGestureMonitor.o" "$out/obj/ZALauncherPanel.o" "$out/obj/DKZAppsController.o" "$zapps_lib" \
    "$out/obj/DKDockSupportViews.o" "$out/obj/DKDockBarController.o" "$out/obj/DKDockBarController+Widgets.o" \
    "$out/obj/DKDockBarController+Layout.o" "$out/obj/DKDockBarController+Interaction.o" "$out/obj/DKDockBarController+SystemDelegates.o" \
    "${link_flags[@]}" "$test_rpath" -o "$out/GlassAndTileTests"
  "$out/GlassAndTileTests"

  # 5. Recovery, input handling, media stream and database regressions.
  xcrun clang "${objc_flags[@]}" Tests/HardeningRegressionTests.m \
    "${test_objects[@]}" "${link_flags[@]}" "$test_rpath" -o "$out/HardeningRegressionTests"
  "$out/HardeningRegressionTests"
fi
