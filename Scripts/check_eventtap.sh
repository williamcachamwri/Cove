#!/usr/bin/env bash
set -euo pipefail
PID=$(pgrep -x DockClone | head -n 1)
test -n "$PID"
sample "$PID" 1 2>&1 | grep -E 'minimize-eventtap|minimize-sync'
