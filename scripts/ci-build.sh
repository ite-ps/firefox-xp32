#!/usr/bin/env bash
# Entry point used by GitHub Actions inside MozillaBuild.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ERUST_DIR="${ERUST_DIR:-/c/eRust-1.92.0}"
export WIN32_REDIST_DIR="${WIN32_REDIST_DIR:-C:/DEV/W32Redist/x86}"
export WIN_UCRT_REDIST_DIR="${WIN_UCRT_REDIST_DIR:-C:/DEV/UCRTRedist/r86}"
if [ -z "${XP32_FAST:-}" ]; then
    export XP32_FAST=1
fi

echo "[ci] ROOT=$ROOT"
echo "[ci] XP32_FAST=$XP32_FAST"
echo "[ci] PATH=$PATH"

exec bash "$ROOT/scripts/build-xp32.sh"
