#!/usr/bin/env bash
# Build Firefox for Windows XP x86 inside MozillaBuild (MSYS2 bash).
#
# Prerequisites:
#   * scripts/prepare_source.py has prepared firefox-src
#   * scripts/prepare_toolchain.ps1 has prepared eRust and runtime DLL folders
#   * Visual Studio 2022 Build Tools + Windows 11 SDK installed
#   * run from MozillaBuild start-shell.bat
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/firefox-src"
ERUST_DIR="${ERUST_DIR:-/c/eRust-1.92.0}"
export WIN32_REDIST_DIR="${WIN32_REDIST_DIR:-C:/DEV/W32Redist/x86}"
export WIN_UCRT_REDIST_DIR="${WIN_UCRT_REDIST_DIR:-C:/DEV/UCRTRedist/r86}"
MOZCONFIG_PATH="$ROOT/configs/mozconfig-xp32"
if command -v cygpath >/dev/null 2>&1; then
    MOZCONFIG_PATH="$(cygpath -w "$MOZCONFIG_PATH")"
fi
export MOZCONFIG="$MOZCONFIG_PATH"

if [ ! -d "$SRC" ]; then
    echo "firefox-src not found. Run: python scripts/prepare_source.py" >&2
    exit 1
fi
if [ ! -f "$SRC/.xp32-patches-applied" ]; then
    echo "Patches are not applied. Run: python scripts/prepare_source.py apply" >&2
    exit 1
fi
if [ ! -f "$ERUST_DIR/bin/rustc.exe" ]; then
    echo "eRust not found at $ERUST_DIR/bin/rustc.exe." >&2
    echo "Run scripts/prepare_toolchain.ps1 or set ERUST_DIR." >&2
    exit 1
fi
if [ ! -d "$WIN_UCRT_REDIST_DIR" ]; then
    echo "WIN_UCRT_REDIST_DIR does not exist: $WIN_UCRT_REDIST_DIR" >&2
    exit 1
fi
if [ ! -d "$WIN32_REDIST_DIR" ]; then
    echo "WIN32_REDIST_DIR does not exist: $WIN32_REDIST_DIR" >&2
    exit 1
fi

# Prefer eRust's rustc/cargo directly over rustup proxies.  Explicit RUSTC and
# CARGO are required because mach/bootstrap may prepend ~/.cargo/bin (rustup
# proxies) to PATH when running configure.
export PATH="$ERUST_DIR/bin:$PATH"
if command -v cygpath >/dev/null 2>&1; then
    export RUSTC="$(cygpath -w "$ERUST_DIR/bin/rustc.exe")"
    export CARGO="$(cygpath -w "$ERUST_DIR/bin/cargo.exe")"
else
    export RUSTC="$ERUST_DIR/bin/rustc.exe"
    export CARGO="$ERUST_DIR/bin/cargo.exe"
fi
echo "[xp32] rustc: $(command -v rustc) ($RUSTC)"
rustc --version
echo "[xp32] MOZCONFIG=$MOZCONFIG"
echo "[xp32] WIN32_REDIST_DIR=$WIN32_REDIST_DIR"
echo "[xp32] WIN_UCRT_REDIST_DIR=$WIN_UCRT_REDIST_DIR"

cd "$SRC"
./mach build
./mach package

if [ "${BUILD_INSTALLER:-0}" = "1" ]; then
    ./mach build installers-en-US
fi

echo "[xp32] Build finished. Artifacts:"
find "$SRC/obj-"* -maxdepth 4 \( -name "firefox.exe" -o -name "*.zip" -o -name "*.exe" \) -path "*dist*" 2>/dev/null | head -20 || true
