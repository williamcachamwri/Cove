#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

ICON_BUNDLE="Icon/AppIcon.icon"
OUT_RES="Resources"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$OUT_RES" "$TMP_DIR/compiled"
xcrun actool "$ICON_BUNDLE" \
  --compile "$TMP_DIR/compiled" \
  --output-format human-readable-text \
  --notices --warnings --errors \
  --output-partial-info-plist "$TMP_DIR/icon-info.plist" \
  --app-icon AppIcon \
  --include-all-app-icons \
  --enable-on-demand-resources NO \
  --development-region en \
  --target-device mac \
  --minimum-deployment-target 26.0 \
  --platform macosx

# A failed actool run must never clobber checked-in fallback assets.
test -s "$TMP_DIR/compiled/Assets.car"
test -s "$TMP_DIR/compiled/AppIcon.icns"

# actool with --minimum-deployment-target 26.0 emits a sparse fallback AppIcon.icns.
# Render a complete multi-resolution macOS 14/15 AppIcon.icns (16..1024px) via Icon Composer's ictool.
DEV_DIR="$(xcode-select -p)"
ICTOOL="$DEV_DIR/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [[ -x "$ICTOOL" ]] && command -v sips >/dev/null && command -v iconutil >/dev/null; then
  MASTER_PNG="$TMP_DIR/master_2048.png"
  ICONSET="$TMP_DIR/AppIcon.iconset"
  mkdir -p "$ICONSET"
  if "$ICTOOL" "$ICON_BUNDLE" \
      --export-image \
      --output-file "$MASTER_PNG" \
      --platform macOS \
      --rendition Default \
      --width 1024 --height 1024 --scale 2 >/dev/null && test -s "$MASTER_PNG"; then
    sips -z 16 16     "$MASTER_PNG" --out "$ICONSET/icon_16x16.png" >/dev/null
    sips -z 32 32     "$MASTER_PNG" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
    sips -z 32 32     "$MASTER_PNG" --out "$ICONSET/icon_32x32.png" >/dev/null
    sips -z 64 64     "$MASTER_PNG" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
    sips -z 128 128   "$MASTER_PNG" --out "$ICONSET/icon_128x128.png" >/dev/null
    sips -z 256 256   "$MASTER_PNG" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
    sips -z 256 256   "$MASTER_PNG" --out "$ICONSET/icon_256x256.png" >/dev/null
    sips -z 512 512   "$MASTER_PNG" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
    sips -z 512 512   "$MASTER_PNG" --out "$ICONSET/icon_512x512.png" >/dev/null
    sips -z 1024 1024 "$MASTER_PNG" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
    iconutil -c icns "$ICONSET" -o "$TMP_DIR/compiled/AppIcon-full.icns"
    if test -s "$TMP_DIR/compiled/AppIcon-full.icns"; then
      mv "$TMP_DIR/compiled/AppIcon-full.icns" "$TMP_DIR/compiled/AppIcon.icns"
    fi
  fi
fi

cp "$TMP_DIR/compiled/Assets.car" "$TMP_DIR/compiled/AppIcon.icns" "$OUT_RES/"
echo "Compiled Liquid Glass icon -> $OUT_RES/Assets.car & $OUT_RES/AppIcon.icns"
ls -lh "$OUT_RES/Assets.car" "$OUT_RES/AppIcon.icns"
