#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

ICON_BUNDLE="Icon/AppIcon.icon"
OUT_RES="Resources"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$OUT_RES"
xcrun actool "$ICON_BUNDLE" \
  --compile "$OUT_RES" \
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

echo "Compiled Liquid Glass icon -> $OUT_RES/Assets.car & $OUT_RES/AppIcon.icns"
ls -lh "$OUT_RES/Assets.car" "$OUT_RES/AppIcon.icns"

# Export Liquid Glass Festive Finder icon from Icon Composer bundle via ictool
FESTIVE_BUNDLE="Icon/FestiveFinder.icon"
if [[ -d "$FESTIVE_BUNDLE" ]]; then
  ICTOOL=""
  for cand in \
    "$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" \
    "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" \
    "/Applications/Xcode-beta.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"; do
    if [[ -x "$cand" ]]; then
      ICTOOL="$cand"
      break
    fi
  done
  if [[ -n "$ICTOOL" ]]; then
    "$ICTOOL" "$FESTIVE_BUNDLE" --export-image --output-file "$OUT_RES/FestiveFinder.png"     --platform macOS --rendition Default --width 256 --height 256 --scale 2 >/dev/null
    "$ICTOOL" "$FESTIVE_BUNDLE" --export-image --output-file "$OUT_RES/FestiveFinderDark.png" --platform macOS --rendition Dark    --width 256 --height 256 --scale 2 >/dev/null
    echo "Exported Liquid Glass Festive Finder -> $OUT_RES/FestiveFinder.png & $OUT_RES/FestiveFinderDark.png"
    ls -lh "$OUT_RES/FestiveFinder.png" "$OUT_RES/FestiveFinderDark.png"
  fi
fi
