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
cp "$TMP_DIR/compiled/Assets.car" "$TMP_DIR/compiled/AppIcon.icns" "$OUT_RES/"
echo "Compiled Liquid Glass icon -> $OUT_RES/Assets.car & $OUT_RES/AppIcon.icns"
ls -lh "$OUT_RES/Assets.car" "$OUT_RES/AppIcon.icns"
