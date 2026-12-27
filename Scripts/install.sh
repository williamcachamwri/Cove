#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/signing.sh

cove_running() {
  local status=0
  pgrep -fx '/Applications/Cove[.]app/Contents/MacOS/Cove( .*)?' >/dev/null || status=$?
  case "$status" in
    0) return 0 ;;
    1) return 1 ;;
    *) signing_error "Unable to check whether Cove is running." ;;
  esac
}

./Scripts/build.sh Release
src=build/Release/Cove.app
dest=/Applications/Cove.app
expected=$(verify_cove "$src")
[[ ! -L "$dest" ]] || signing_error "Refusing to replace a symlink."
if [[ -e "$dest" ]]; then
  previous=$(verify_cove "$dest")
  [[ "$previous" == "$expected" ]] || signing_error "Installed and rebuilt Cove have different designated requirements. Check .codesign-identity."
fi

stage=$(mktemp -d /Applications/.Cove.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
candidate="$stage/Cove.app"
ditto "$src" "$candidate"
staged=$(verify_cove "$candidate")
[[ "$staged" == "$expected" ]] || signing_error "Staged signature changed."

if [[ -n "${previous:-}" ]]; then
  xcrun clang -Wall -Werror Scripts/swap_bundle.c -o "$stage/swap"
  if cove_running; then
    osascript -e 'tell application "/Applications/Cove.app" to quit' || true
    for ((i=0; i<50; i++)); do
      cove_running || break
      sleep 0.1
    done
    if cove_running; then
      signing_error "Cove is still running. Installation cancelled."
    fi
  fi
  # Keep the original until the installed copy passes verification.
  trap - EXIT
  "$stage/swap" "$candidate" "$dest" || signing_error "Swap failed. Staging directory retained at $stage."
else
  mv -n "$candidate" "$dest"
  [[ ! -e "$candidate" ]] || signing_error "Destination appeared during installation."
fi

if ! installed=$(verify_cove "$dest") || [[ "$installed" != "$expected" ]]; then
  if [[ -n "${previous:-}" ]]; then
    "$stage/swap" "$candidate" "$dest" || signing_error "Rollback failed. Original retained at $candidate."
    rm -rf "$stage"
  fi
  signing_error "Installed signature failed verification."
fi
trap - EXIT
rm -rf "$stage"
open -a "$dest"
