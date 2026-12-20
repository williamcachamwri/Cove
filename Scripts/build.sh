#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode=${1:-Release}
case "$mode" in
  Release) flags=(-O2) ;;
  Debug)   flags=(-O0) ;;
  ASan)    flags=(-O1 -fsanitize=address -fno-omit-frame-pointer) ;;
  TSan)    flags=(-O1 -fsanitize=thread -fno-omit-frame-pointer) ;;
  *) echo "Usage: $0 [Release|Debug|ASan|TSan] [test]" >&2; exit 1 ;;
esac

out="build/$mode"
app="$out/DockClone.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$out/obj"

common_flags=(-mmacosx-version-min=26.0 -arch arm64 -g "-fdebug-prefix-map=$PWD=." "-ffile-prefix-map=$PWD=." -Wall -Wextra -Werror -ISources "${flags[@]}")
c_flags=(-std=c11 "${common_flags[@]}")
objc_flags=(-fobjc-arc "${common_flags[@]}")
link_flags=(-framework AppKit -framework CoreGraphics -framework QuartzCore -framework CoreText -framework CoreServices -framework ApplicationServices -framework Metal -framework Carbon -lm)

objects=()

# Compile pure C modules
for src in Sources/*.c; do
  obj="$out/obj/$(basename "$src" .c).o"
  xcrun clang "${c_flags[@]}" -c "$src" -o "$obj"
  objects+=("$obj")
done

# Compile pure Objective-C modules (zero Swift!)
for src in Sources/*.m; do
  obj="$out/obj/$(basename "$src" .m).o"
  xcrun clang "${objc_flags[@]}" -c "$src" -o "$obj"
  objects+=("$obj")
done

# Validate and copy resources
plutil -lint Info.plist Resources/*.lproj/Localizable.strings >/dev/null
cp Info.plist "$app/Contents/"
cp -R Resources/*.lproj "$app/Contents/Resources/"
if [[ -d Resources/MediaRemoteAdapter ]]; then
  rm -rf "$app/Contents/Resources/MediaRemoteAdapter"
  cp -R Resources/MediaRemoteAdapter "$app/Contents/Resources/MediaRemoteAdapter"
fi

# Link DockClone.app executable
exe="$app/Contents/MacOS/DockClone"
xcrun clang "${objc_flags[@]}" "${objects[@]}" "${link_flags[@]}" -o "$exe"
xcrun dsymutil "$exe" -o "$out/DockClone.dSYM"

# Sign with stable Apple Development identity if available (so macOS TCC preserves Accessibility/Screen Recording across rebuilds),
# falling back cleanly to ad-hoc signing ("-").
sign_id="${CODESIGN_IDENTITY:-}"
if [[ -z "$sign_id" ]]; then
  sign_id=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/{print $2; exit}' || true)
fi
if [[ -z "$sign_id" ]]; then
  sign_id="-"
fi

if [[ -d "$app/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework" ]]; then
  codesign --force --sign "$sign_id" "$app/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework" >/dev/null 2>&1
  codesign --force --sign "$sign_id" "$app/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapterTestClient" >/dev/null 2>&1
fi
codesign --force --sign "$sign_id" "$app" >/dev/null 2>&1
codesign --verify --deep --strict "$app"
echo "[$mode] Built and verified: $app ($(file -b "$exe"), signed: $sign_id)"

if [[ ${2:-} == test ]]; then
  # 1. Pure C Geometry, AnimatedProperty & Genie Effect Tests
  xcrun clang "${c_flags[@]}" Tests/GeometryTests.c "$out/obj/DKAnimatedProperty.o" "$out/obj/DKGeometry.o" "$out/obj/DKGenieEffect.o" -framework CoreGraphics -lm -o "$out/GeometryTests"
  "$out/GeometryTests"

  # 2. Model & DockMenus.plist Actions Tests
  xcrun clang "${objc_flags[@]}" Tests/ModelAndActionsTests.m \
    "$out/obj/DKAnimatedProperty.o" "$out/obj/DKGeometry.o" \
    "$out/obj/DKPreferences.o" "$out/obj/DKTrashMonitor.o" \
    "$out/obj/DKTile.o" "$out/obj/DKDockModel.o" "$out/obj/DKActions.o" \
    "${link_flags[@]}" -o "$out/ModelAndActionsTests"
  tmpdir=$(mktemp -d)
  "$out/ModelAndActionsTests" "$tmpdir"
  rm -rf "$tmpdir"

  # 3. Native NSGlassEffectView, Optics, TileLayer, Calendar, Trash, MiniPlayer, Genie & Freeze Tests
  xcrun clang "${objc_flags[@]}" Tests/GlassAndTileTests.m \
    "$out/obj/DKAnimatedProperty.o" "$out/obj/DKGeometry.o" "$out/obj/DKGenieEffect.o" \
    "$out/obj/DKPreferences.o" "$out/obj/DKTrashMonitor.o" \
    "$out/obj/DKTile.o" "$out/obj/DKGlassFloorView.o" \
    "$out/obj/DKNowPlayingMonitor.o" "$out/obj/DKMiniPlayerLayer.o" \
    "$out/obj/DKGenieOverlayController.o" "$out/obj/DKWindowMinimizeManager.o" \
    "$out/obj/DKDockModel.o" "$out/obj/DKActions.o" \
    "$out/obj/DKStackController.o" "$out/obj/DKSystemObserver.o" \
    "$out/obj/DKDockBarController.o" \
    "${link_flags[@]}" -o "$out/GlassAndTileTests"
  "$out/GlassAndTileTests"
fi
