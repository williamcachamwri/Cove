#!/usr/bin/env bash
set -euo pipefail
APP="${1:-build/Release/DockClone.app}"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
