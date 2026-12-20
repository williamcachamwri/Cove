#!/bin/bash
# Downloads and SHA-256-verifies the pinned Sparkle 2 binary release into build/Sparkle.
set -euo pipefail
cd "$(dirname "$0")/.."

SPARKLE_VERSION="2.11.0"
SPARKLE_SHA256="34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"
SPARKLE_URL="https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"
DEST="build/Sparkle"
MARKER="${DEST}/.version"

if [[ -d "${DEST}/Sparkle.framework" && -f "${MARKER}" ]] && [[ "$(cat "${MARKER}")" == "${SPARKLE_VERSION}" ]]; then
  exit 0
fi

rm -rf "${DEST}"
mkdir -p "${DEST}"
TARBALL="${DEST}/Sparkle-${SPARKLE_VERSION}.tar.xz"

echo "[Sparkle] Downloading Sparkle ${SPARKLE_VERSION}..."
curl -fsSL --retry 3 --retry-delay 2 -o "${TARBALL}" "${SPARKLE_URL}"

ACTUAL_SHA=$(shasum -a 256 "${TARBALL}" | awk '{print $1}')
if [[ "${ACTUAL_SHA}" != "${SPARKLE_SHA256}" ]]; then
  echo "::error::Sparkle SHA-256 mismatch: expected ${SPARKLE_SHA256}, got ${ACTUAL_SHA}" >&2
  rm -rf "${DEST}"
  exit 1
fi

tar -xJf "${TARBALL}" -C "${DEST}"
rm -f "${TARBALL}"
printf '%s\n' "${SPARKLE_VERSION}" > "${MARKER}"
echo "[Sparkle] Ready: ${DEST}/Sparkle.framework (${SPARKLE_VERSION})"
