#!/usr/bin/env bash
# Build Firefox for Windows XP x86 inside MozillaBuild (MSYS2 bash).
#
# Prerequisites:
#   * scripts/prepare_source.py has prepared firefox-src
#   * scripts/prepare_toolchain.ps1 has prepared FWDK-15, rust9x and runtime DLLs
#   * Visual Studio 2022 Build Tools + Windows 11 SDK installed (for clang-cl/lld
#     and the Mozilla clang toolchain bootstrap)
#   * run from MozillaBuild start-shell.bat
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/firefox-src"
RUST9X_DIR="${RUST9X_DIR:-/c/rust9x}"
FWDK_DIR="${FWDK_DIR:-/c/FWDK-15}"
export WIN32_REDIST_DIR="${WIN32_REDIST_DIR:-C:/DEV/W32Redist/x86}"
export WIN_UCRT_REDIST_DIR="${WIN_UCRT_REDIST_DIR:-C:/DEV/UCRTRedist/r86}"
if [ -z "${VC_PATH:-}" ] && [ -f "$FWDK_DIR/VC/Tools/MSVC/14.50.35717/include/yvals_core.h" ]; then
    export VC_PATH="$(cygpath -w "$FWDK_DIR/VC/Tools/MSVC/14.50.35717" 2>/dev/null || echo "C:/FWDK-15/VC/Tools/MSVC/14.50.35717")"
fi
if [ -z "${WINDOWSSDKDIR:-}" ] && [ -d "$FWDK_DIR/Windows Kits/10" ]; then
    export WINDOWSSDKDIR="$(cygpath -w "$FWDK_DIR/Windows Kits/10" 2>/dev/null || echo "C:/FWDK-15/Windows Kits/10")"
fi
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
if [ ! -f "$RUST9X_DIR/bin/rustc.exe" ]; then
    echo "rust9x not found at $RUST9X_DIR/bin/rustc.exe." >&2
    echo "Run scripts/prepare_toolchain.ps1 or set RUST9X_DIR." >&2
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

# Prefer rust9x's rustc/cargo directly and pass explicit paths to configure.
export PATH="$RUST9X_DIR/bin:$PATH"
if command -v cygpath >/dev/null 2>&1; then
    export RUSTC="$(cygpath -w "$RUST9X_DIR/bin/rustc.exe")"
    export CARGO="$(cygpath -w "$RUST9X_DIR/bin/cargo.exe")"
else
    export RUSTC="$RUST9X_DIR/bin/rustc.exe"
    export CARGO="$RUST9X_DIR/bin/cargo.exe"
fi
echo "[xp32] rustc: $(command -v rustc) ($RUSTC)"
rustc --version
echo "[xp32] MOZCONFIG=$MOZCONFIG"
echo "[xp32] VC_PATH=${VC_PATH:-<unset>}"
echo "[xp32] WINDOWSSDKDIR=${WINDOWSSDKDIR:-<unset>}"
echo "[xp32] WIN32_REDIST_DIR=$WIN32_REDIST_DIR"
echo "[xp32] WIN_UCRT_REDIST_DIR=$WIN_UCRT_REDIST_DIR"

cd "$SRC"
# The restored objdir cache still has the previous build's CLOBBER marker;
# the fresh source checkout makes CLOBBER look newer, which would force a
# full clobber. Mark the cached objdir as current (same source snapshot).
if [ -d obj-i686-rust9x-windows-msvc ]; then
  touch obj-i686-rust9x-windows-msvc/CLOBBER
  # Cached objects keep old mtimes from the previous CI run while the fresh
  # checkout gives every source file "now". Make all cached objects newer
  # than the checkout, then re-touch only files changed by local patches so
  # make/Cargo rebuild exactly what changed.
  echo "[xp32] refreshing cached objdir mtimes..."
  find obj-i686-rust9x-windows-msvc -type f -exec touch {} + || echo "[xp32] warning: objdir touch failed"
  sleep 2
  if [ -f "$SRC/.xp32-patched-files" ]; then
    while IFS= read -r rel; do
      if [ -n "$rel" ] && [ -f "$SRC/$rel" ]; then
        touch "$SRC/$rel" || true
      fi
    done < "$SRC/.xp32-patched-files"
    echo "[xp32] re-touched $(wc -l < "$SRC/.xp32-patched-files") local-patch file(s)"
  fi
fi
./mach build
./mach package

if [ "${BUILD_INSTALLER:-0}" = "1" ]; then
    ./mach build installers-en-US
fi

echo "[xp32] Build finished. Artifacts:"
find "$SRC/obj-"* -maxdepth 4 \( -name "firefox.exe" -o -name "*.zip" -o -name "*.exe" \) -path "*dist*" 2>/dev/null | head -20 || true
