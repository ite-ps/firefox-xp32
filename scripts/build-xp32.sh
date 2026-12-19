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
# VS2019 16.7 STL declares std::projected::operator* without a definition,
# which clang-cl 21 rejects when the iterator/projection has internal linkage
# (e.g. base::Contains(list<unique_ptr<AnonymousType>>, ..., &unique_ptr<T>::get)).
# Give it an unevaluated-only definition in the restored toolchain copy.
python3 - <<'PY' || echo "[xp32] warning: STL xutility patching failed"
import os

vc_path = os.environ.get("VC_PATH", r"C:\FWDK-15\VC\Tools\MSVC\14.50.35717")
xutility = os.path.join(vc_path, "include", "xutility")
old = "indirect_result_t<_Proj&, _It> operator*() const;"
new = (
    "indirect_result_t<_Proj&, _It> operator*() const "
    "{ return _STD invoke(_STD declval<_Proj&>(), *_STD declval<_It&>()); }"
)
if os.path.isfile(xutility):
    st = os.stat(xutility)
    with open(xutility, "r", encoding="utf-8", errors="surrogateescape", newline="") as f:
        text = f.read()
    if old in text:
        text = text.replace(old, new, 1)
        with open(xutility, "w", encoding="utf-8", errors="surrogateescape", newline="") as f:
            f.write(text)
        # Keep the archive mtime so this header edit does not invalidate
        # unchanged cached objects.
        os.utime(xutility, ns=(st.st_atime_ns, st.st_mtime_ns))
        print("[xp32] patched STL std::projected::operator* definition")
    else:
        print("[xp32] STL xutility already patched or layout changed")
else:
    print(f"[xp32] STL xutility not found at {xutility}")
PY

# The restored objdir cache still has the previous build's CLOBBER marker;
# the fresh source checkout makes CLOBBER look newer, which would force a
# full clobber. Mark the cached objdir as current (same source snapshot).
if [ -d obj-i686-rust9x-windows-msvc ]; then
  # A fresh runner has an empty ~/.mozbuild: run configure to install the
  # bootstrapped toolchains (mozmake, cbindgen, node, winappsdk, ...) and
  # refresh generated config files before we normalize objdir mtimes.
  ./mach configure
  # Cached objects keep old mtimes from the previous CI run while the fresh
  # checkout gives every source file "now". Make all cached objects newer
  # than the checkout, then re-touch only files changed by local patches so
  # make/Cargo rebuild exactly what changed. Use Python for the walk because
  # MSYS2 fork() is unreliable in MozillaBuild.
  sleep 1
  echo "[xp32] refreshing cached objdir mtimes..."
  python3 - <<'PY' || echo "[xp32] warning: objdir mtime refresh failed"
import os
import time

objdir = "obj-i686-rust9x-windows-msvc"
now = time.time()
count = 0
for base, _dirs, files in os.walk(objdir):
    for name in files:
        try:
            os.utime(os.path.join(base, name), (now, now))
            count += 1
        except OSError:
            pass
clobber = os.path.join(objdir, "CLOBBER")
try:
    os.utime(clobber, (now, now))
except OSError:
    pass
print(f"[xp32] refreshed mtimes of {count} cached objdir files")
time.sleep(2)
patched = 0
try:
    with open(".xp32-patched-files", encoding="utf-8") as f:
        for line in f:
            rel = line.strip()
            if rel and os.path.isfile(rel):
                try:
                    os.utime(rel, None)
                    patched += 1
                except OSError:
                    pass
except OSError:
    pass
print(f"[xp32] re-touched {patched} local-patch file(s)")
# Patched build/moz.build files look newer than generated backends; keep
# the cached backends current so config.status is not re-run without the
# bootstrapped Windows App SDK files in ~/.mozbuild.
for name in (
    "backend.RecursiveMakeBackend",
    "backend.VisualStudioBackend",
    "backend.ClangdBackend",
    "config.status",
):
    path = os.path.join(objdir, name)
    if os.path.isfile(path):
        try:
            os.utime(path, None)
        except OSError:
            pass
PY
fi
./mach build
./mach package

if [ "${BUILD_INSTALLER:-0}" = "1" ]; then
    ./mach build installers-en-US
fi

echo "[xp32] Build finished. Artifacts:"
find "$SRC/obj-"* -maxdepth 4 \( -name "firefox.exe" -o -name "*.zip" -o -name "*.exe" \) -path "*dist*" 2>/dev/null | head -20 || true
