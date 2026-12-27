#!/bin/bash
# Packages a signed Cove.app into a compressed macOS installer DMG with Applications symlink and SHA-256 checksum.
# Usage: ./Scripts/create_dmg.sh <app_path> <output_dmg> [version]
set -euo pipefail
cd "$(dirname "$0")/.."

APP_PATH="${1:-build/Release/Cove.app}"
OUT_DMG="${2:-}"
VERSION="${3:-}"

if [[ ! -d "${APP_PATH}" ]]; then
  echo "App bundle not found: ${APP_PATH}" >&2
  exit 1
fi

if [[ -z "${VERSION}" ]]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${APP_PATH}/Contents/Info.plist" 2>/dev/null || echo "1.0.0")
fi
if [[ "${VERSION}" == *$'\n'* || "${VERSION}" == *$'\r'* || ! "${VERSION}" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-((0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(\.(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?$ ]]; then
  echo "Invalid SemVer version: ${VERSION}" >&2
  exit 1
fi
if [[ -z "${OUT_DMG}" ]]; then
  OUT_DMG="build/Cove-v${VERSION}-arm64.dmg"
fi

source Scripts/signing.sh
verify_cove "$APP_PATH"
mkdir -p "$(dirname "${OUT_DMG}")"
rm -f "${OUT_DMG}" "${OUT_DMG}.sha256"

STAGE_DIR=$(mktemp -d)
RW_DMG="${STAGE_DIR}/Cove-rw.dmg"
VOL_NAME="Cove ${VERSION}"
MOUNT_POINT=""

cleanup() {
  if [[ -n "${MOUNT_POINT}" && -d "${MOUNT_POINT}" ]]; then
    hdiutil detach "${MOUNT_POINT}" -quiet -force 2>/dev/null || true
  fi
  rm -rf "${STAGE_DIR}"
}
trap cleanup EXIT

# Stage Cove.app + /Applications drag-install symlink
mkdir -p "${STAGE_DIR}/root"
ditto "${APP_PATH}" "${STAGE_DIR}/root/Cove.app"
verify_cove "${STAGE_DIR}/root/Cove.app"
ln -s /Applications "${STAGE_DIR}/root/Applications"

# Compute comfortable read-write DMG size (app size + 40 MB headroom)
APP_KB=$(du -sk "${STAGE_DIR}/root" | awk '{print $1}')
DMG_MB=$(( (APP_KB / 1024) + 40 ))

hdiutil create \
  -srcfolder "${STAGE_DIR}/root" \
  -volname "${VOL_NAME}" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -size "${DMG_MB}m" \
  "${RW_DMG}" >/dev/null

# Best-effort Finder window geometry polish (safe no-op on headless CI without WindowServer)
MOUNT_OUT=$(hdiutil attach -readwrite -noverify -noautoopen "${RW_DMG}" 2>/dev/null || true)
MOUNT_POINT=$(echo "${MOUNT_OUT}" | awk '/\/Volumes\//{for(i=3;i<=NF;i++) printf "%s%s", $i, (i<NF?" ":""); print ""}' | tail -n 1)
if [[ -n "${MOUNT_POINT}" && -d "${MOUNT_POINT}" ]]; then
  if [[ -f "${APP_PATH}/Contents/Resources/AppIcon.icns" ]]; then
    cp "${APP_PATH}/Contents/Resources/AppIcon.icns" "${MOUNT_POINT}/.VolumeIcon.icns" 2>/dev/null || true
    SetFile -a C "${MOUNT_POINT}" 2>/dev/null || true
  fi
  if [[ -z "${CI:-}" ]]; then
    osascript >/dev/null 2>&1 <<OSA || true
tell application "Finder"
  tell disk "${VOL_NAME}"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 140, 780, 500}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 96
    set position of item "Cove.app" of container window to {155, 170}
    set position of item "Applications" of container window to {425, 170}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
  fi
  sync
  hdiutil detach "${MOUNT_POINT}" -quiet || hdiutil detach "${MOUNT_POINT}" -quiet -force
  MOUNT_POINT=""
fi

# Compress final UDZO DMG
hdiutil convert "${RW_DMG}" -format UDZO -imagekey zlib-level=9 -o "${OUT_DMG}" >/dev/null

# Optionally codesign DMG if Developer ID identity is supplied
if [[ -n "${CODESIGN_IDENTITY:-}" && "${CODESIGN_IDENTITY}" != "-" ]]; then
  codesign --force --sign "${CODESIGN_IDENTITY}" --timestamp "${OUT_DMG}" >/dev/null 2>&1 || true
fi

shasum -a 256 "${OUT_DMG}" | awk -v name="$(basename "${OUT_DMG}")" '{print $1 "  " name}' > "${OUT_DMG}.sha256"
echo "[DMG] Created: ${OUT_DMG} ($(du -h "${OUT_DMG}" | awk '{print $1}'))"
cat "${OUT_DMG}.sha256"
