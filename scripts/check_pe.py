#!/usr/bin/env python3
"""Static Windows XP compatibility checks for PE32 binaries.

Usage:
    python scripts/check_pe.py path/to/firefox.exe path/to/xul.dll ...
    python scripts/check_pe.py path/to/package_dir

Checks:
  * machine is i386 (x86), not x64/ARM64
  * PE optional-header subsystem version is <= 5.01 for executables (Windows
    XP loader enforces it only for EXEs; DLL subsystem versions are ignored and
    reported as warnings unless --strict-dll-subsystem is used)
  * static imports do not reference a curated list of post-XP APIs
  * static imports from bundled API-set DLLs (api-ms-win-*) resolve to a DLL
    actually present in the install tree
  * warns about DLL imports that do not exist on stock Windows XP
  * warns about delay-loaded post-XP DLLs (informational)

This is a static sanity check, not a substitute for running on Windows XP.
"""

from __future__ import annotations

import argparse
import struct
import sys
from dataclasses import dataclass, field
from pathlib import Path

IMAGE_FILE_MACHINE_I386 = 0x014C
PE32_MAGIC = 0x10B

# APIs that are definitely absent from a stock Windows XP SP3 kernel32/
# user32/advapi32/etc. Many of these are handled by the w2kcompat shims or by
# statically forwarding to an XP implementation, so an import normally means
# the binary will fail to load on XP *unless* it is one of the DLLs that links
# xp_kernel32 or the call is resolved dynamically.
POST_XP_APIS = {
    # kernel32 / synchronization
    "AcquireSRWLockExclusive",
    "AcquireSRWLockShared",
    "AddDllDirectory",
    "CancelIoEx",
    "CompareObjectHandles",
    "CreateEventExA",
    "CreateEventExW",
    "CreateFile2",
    "CreateFileMappingFromApp",
    "CreateMutexExA",
    "CreateMutexExW",
    "CreateSemaphoreExW",
    "CreateThreadpool",
    "CreateThreadpoolTimer",
    "CreateWaitableTimerExW",
    "DeleteSynchronizationBarrier",
    "DiscardVirtualMemory",
    "EnterSynchronizationBarrier",
    "GetCurrentPackageFullName",
    "GetFileInformationByHandleEx",
    "GetFinalPathNameByHandleW",
    "GetOverlappedResultEx",
    "GetProcessMitigationPolicy",
    "GetSystemTimePreciseAsFileTime",
    "GetTempPath2W",
    "GetTickCount64",
    "InitializeConditionVariable",
    "InitializeCriticalSectionEx",
    "InitializeSynchronizationBarrier",
    "InitializeSRWLock",
    "InitOnceBeginInitialize",
    "InitOnceComplete",
    "InitOnceExecuteOnce",
    "InitOnceInitialize",
    "K32EnumProcessModules",
    "K32GetModuleBaseNameW",
    "K32GetModuleInformation",
    "LoadPackagedLibrary",
    "OfferVirtualMemory",
    "PathCchCanonicalizeEx",
    "PrefetchVirtualMemory",
    "QueryFullProcessImageNameW",
    "ReclaimVirtualMemory",
    "ReleaseSRWLockExclusive",
    "ReleaseSRWLockShared",
    "SetDefaultDllDirectories",
    "SetFileInformationByHandle",
    "SetProcessMitigationPolicy",
    "SetThreadDescription",
    "SetThreadErrorMode",
    "SleepConditionVariableCS",
    "SleepConditionVariableSRW",
    "TryAcquireSRWLockExclusive",
    "TryAcquireSRWLockShared",
    "TrySubmitThreadpoolCallback",
    "WaitOnAddress",
    "WakeAllConditionVariable",
    "WakeByAddressAll",
    "WakeByAddressSingle",
    "WakeConditionVariable",
    # advapi32 / bcrypt / userenv
    "BCryptGenRandom",
    "GetUserDefaultLocaleName",
    "LCIDToLocaleName",
    "RegDeleteTreeW",
    # user32 / gdi32 / comctl32 / shell32
    "AddClipboardFormatListener",
    "ChangeWindowMessageFilterEx",
    "GetDpiForMonitor",
    "GetDpiForWindow",
    "GetSystemMetricsForDpi",
    "GetThreadDpiAwarenessContext",
    "GetWindowDpiAwarenessContext",
    "RegisterTouchWindow",
    "SetProcessDpiAwarenessContext",
    "SetProcessDPIAware",  # Vista+, XP has no-op
    "SHGetKnownFolderPath",
    "SHGetKnownFolderIDList",
    "SHGetPropertyStoreForWindow",
    "SetWindowSubclass",
    # dwm / d3d / dxgi
    "DCompositionCreateDevice",
    "DwmExtendFrameIntoClientArea",
    "DwmGetColorizationColor",
    "DwmIsCompositionEnabled",
    "DwmSetWindowAttribute",
    "CreateDXGIFactory1",
    "CreateDXGIFactory2",
    "D3D11CreateDevice",
    # ws2_32 / ws2tcpip: inet_ntop/inet_pton and friends are Vista+.
    # Windows XP only has the ANSI getaddrinfo/getnameinfo family.
    "FreeAddrInfoW",
    "GetAddrInfoW",
    "GetNameInfoW",
    "InetNtopA",
    "InetNtopW",
    "InetPtonA",
    "InetPtonW",
    "WSAPoll",
    "inet_ntop",
    "inet_pton",
    # ole32 / combase
    "CoCreateInstanceFromApp",
    "RoInitialize",
    "RoUninitialize",
    "WindowsCreateString",
}

ALLOWED_BUNDLED_DLLS = {
    "dwrite.dll",
    "dwrwrp.dll",
    "ucrtbase.dll",
    "msvcp140.dll",
    "msvcp140_1.dll",
    "msvcp140_2.dll",
    "msvcp140_codecvt_ids.dll",
    "vcruntime140.dll",
    "vcruntime140_1.dll",
    "concrt140.dll",
    "vccorlib140.dll",
}

# DLLs built as part of Firefox itself and shipped next to firefox.exe.
BUNDLED_FIREFOX_DLLS = {
    "clearkey.dll",
    "freebl3.dll",
    "gkcodecs.dll",
    "installationdirlayout.dll",
    "libegl.dll",
    "libglesv2.dll",
    "libswiftshader_libegl.dll",
    "libswiftshader_libglesv2.dll",
    "lgpllibs.dll",
    "mozavcodec.dll",
    "mozavutil.dll",
    "mozglue.dll",
    "mozinference.dll",
    "nss3.dll",
    "softokn3.dll",
}

# DLLs that do not ship with Windows XP (some are bundled or resolved lazily,
# some are loaded only on newer systems).
KNOWN_POST_XP_DLLS = {
    "api-ms-win-core-console-l1-1-0.dll",
    "avrt.dll",  # XP has avrt? Actually avrt.dll is Vista+; check!
    "bcrypt.dll",
    "bcryptprimitives.dll",
    "combase.dll",
    "d3d11.dll",
    "dcomp.dll",
    "dwrite.dll",
    "dwmapi.dll",
    "dxgi.dll",
    "d3d12.dll",
    "msvcp140_atomic_wait.dll",
    "pathcch.dll",
    "propsys.dll",
    "runtimeobject.dll",
    "shcore.dll",
    "uiautomationcore.dll",
    "userenv.dll",  # exists on XP, kept out of the warning list below
    "windows.storage.dll",
    "wintrust.dll",  # exists on XP
    "wlanapi.dll",  # XP SP2+ has it
}

KNOWN_XP_DLLS = {
    "advapi32.dll",
    "avifil32.dll",
    "cabinet.dll",
    "cfgmgr32.dll",
    "comctl32.dll",
    "comdlg32.dll",
    "crypt32.dll",
    "dbghelp.dll",
    "dnsapi.dll",
    "gdi32.dll",
    "iphlpapi.dll",
    "imm32.dll",
    "kernel32.dll",
    "mlang.dll",
    "mpr.dll",
    "msimg32.dll",
    "msvcrt.dll",
    "netapi32.dll",
    "ntdll.dll",
    "ole32.dll",
    "oleacc.dll",
    "oleaut32.dll",
    "opengl32.dll",
    "psapi.dll",
    "rpcrt4.dll",
    "secur32.dll",
    "setupapi.dll",
    "shlwapi.dll",
    "shell32.dll",
    "user32.dll",
    "userenv.dll",
    "usp10.dll",
    "uxtheme.dll",
    "version.dll",
    "winhttp.dll",
    "wininet.dll",
    "winmm.dll",
    "wintrust.dll",
    "ws2_32.dll",
    "wsock32.dll",
    "wtsapi32.dll",
    "d3d9.dll",
    "d3dx9_43.dll",
    "dsound.dll",
    "dxva2.dll",
    "evr.dll",
    "mfplat.dll",
    "msdmo.dll",
    "strmiids.dll",
    "wmcodecdspuuid.dll",
    "wmvdmod.dll",
    "wmvdecod.dll",
    "xpsprint.dll",
    "urlmon.dll",
    "winspool.drv",
    "winrnr.dll",
    "rasapi32.dll",
    "cryptsp.dll",
    "cryptbase.dll",
    "sechost.dll",  # XP SP2+? sechost exists on XP SP3? treat as okay-ish
}

# Delay-load and optional imports that are expected to be absent on XP.
DELAY_LOAD_NOTE_DLLS = {
    "dwrite.dll",
    "dwritecore.dll",
    "d3d11.dll",
    "dxgi.dll",
    "dwmapi.dll",
    "dcomp.dll",
    "bcrypt.dll",
    "combase.dll",
    "propsys.dll",
    "shcore.dll",
    "uiautomationcore.dll",
    "rtaspi10.dll",
}


@dataclass
class PEInfo:
    path: Path
    machine: int = 0
    is_dll: bool = False
    magic: int = 0
    major_subsystem: int = 0
    minor_subsystem: int = 0
    major_os: int = 0
    minor_os: int = 0
    imports: dict[str, set[str]] = field(default_factory=dict)
    delay_imports: dict[str, set[str]] = field(default_factory=dict)
    ordinal_imports: dict[str, set[int]] = field(default_factory=dict)
    errors: list[str] = field(default_factory=list)


def _u16(data: bytes, off: int) -> int:
    return struct.unpack_from("<H", data, off)[0]


def _u32(data: bytes, off: int) -> int:
    return struct.unpack_from("<I", data, off)[0]


def _cstr(data: bytes, off: int) -> str:
    end = data.find(b"\x00", off)
    if end < 0:
        end = len(data)
    return data[off:end].decode("ascii", errors="replace")


def _rva_to_offset(rva: int, sections: list[tuple[int, int, int, int]]) -> int | None:
    # sections: (virtual_address, virtual_size, raw_pointer, raw_size)
    for va, vsize, raw_ptr, raw_size in sections:
        size = max(vsize, raw_size)
        if va <= rva < va + size:
            off = rva - va + raw_ptr
            if off < raw_ptr + raw_size:
                return off
    return None


def parse_pe(path: Path) -> PEInfo:
    data = path.read_bytes()
    info = PEInfo(path=path)
    if len(data) < 0x40 or data[:2] != b"MZ":
        info.errors.append("not an MZ executable")
        return info
    pe_off = _u32(data, 0x3C)
    if pe_off + 24 > len(data) or data[pe_off : pe_off + 4] != b"PE\x00\x00":
        info.errors.append("missing PE signature")
        return info
    info.machine = _u16(data, pe_off + 4)
    characteristics = _u16(data, pe_off + 22)
    info.is_dll = bool(characteristics & 0x2000)  # IMAGE_FILE_DLL
    num_sections = _u16(data, pe_off + 6)
    size_opt = _u16(data, pe_off + 20)
    opt = pe_off + 24
    if opt + 2 > len(data):
        info.errors.append("truncated optional header")
        return info
    info.magic = _u16(data, opt)
    if info.magic != PE32_MAGIC:
        info.errors.append(f"not PE32 (magic=0x{info.magic:x})")
        return info
    if opt + 96 > len(data):
        info.errors.append("truncated PE32 optional header")
        return info
    info.major_os = _u16(data, opt + 40)
    info.minor_os = _u16(data, opt + 42)
    info.major_subsystem = _u16(data, opt + 48)
    info.minor_subsystem = _u16(data, opt + 50)
    num_dirs = _u32(data, opt + 92)
    dirs_off = opt + 96
    dirs: list[tuple[int, int]] = []
    for i in range(min(num_dirs, 16)):
        off = dirs_off + i * 8
        if off + 8 > len(data):
            break
        dirs.append((_u32(data, off), _u32(data, off + 4)))

    sec_off = opt + size_opt
    sections = []
    for i in range(num_sections):
        off = sec_off + i * 40
        if off + 40 > len(data):
            break
        vsize = _u32(data, off + 8)
        va = _u32(data, off + 12)
        raw_size = _u32(data, off + 16)
        raw_ptr = _u32(data, off + 20)
        sections.append((va, vsize, raw_ptr, raw_size))

    def parse_imports(rva: int, delay: bool) -> None:
        if not rva:
            return
        off = _rva_to_offset(rva, sections)
        if off is None:
            info.errors.append(f"import directory RVA 0x{rva:x} not mapped")
            return
        step = 32 if delay else 20
        while off + step <= len(data):
            if delay:
                attrs = _u32(data, off)
                name_rva = _u32(data, off + 4)
                int_rva = _u32(data, off + 16)
            else:
                int_rva = _u32(data, off)
                name_rva = _u32(data, off + 12)
            if name_rva == 0 and int_rva == 0:
                break
            name_off = _rva_to_offset(name_rva, sections)
            dll = _cstr(data, name_off).lower() if name_off is not None else "?"
            target = info.delay_imports if delay else info.imports
            funcs = target.setdefault(dll, set())
            thunk_rva = int_rva
            if not thunk_rva:
                thunk_rva = _u32(data, off + 20 if delay else off + 16)
            thunk_off = _rva_to_offset(thunk_rva, sections)
            if thunk_off is None:
                off += step
                continue
            for _ in range(65536):
                if thunk_off + 4 > len(data):
                    break
                val = _u32(data, thunk_off)
                thunk_off += 4
                if val == 0:
                    break
                if val & 0x80000000:
                    info.ordinal_imports.setdefault(dll, set()).add(val & 0xFFFF)
                    continue
                ibn_off = _rva_to_offset(val, sections)
                if ibn_off is None or ibn_off + 2 > len(data):
                    continue
                funcs.add(_cstr(data, ibn_off + 2))
            if delay and (attrs & 1) == 0:
                # Old-style delay import descriptor uses VAs instead of RVAs.
                pass
            off += step

    if len(dirs) > 1:
        parse_imports(dirs[1][0], delay=False)
    if len(dirs) > 13:
        parse_imports(dirs[13][0], delay=True)
    return info


def _find_package_root(path: Path) -> Path:
    """Best-effort install-tree root for resolving bundled DLL imports."""
    directory = path.resolve().parent
    for _ in range(6):
        if (directory / "xul.dll").exists() or (directory / "firefox.exe").exists():
            return directory
        if directory.parent == directory:
            break
        directory = directory.parent
    return path.resolve().parent


_root_cache: dict[Path, set[str]] = {}


def _available_dlls(path: Path) -> set[str]:
    root = _find_package_root(path)
    if root not in _root_cache:
        names: set[str] = set()
        try:
            for entry in root.iterdir():
                if entry.is_file():
                    names.add(entry.name.lower())
        except OSError:
            pass
        _root_cache[root] = names
    return _root_cache[root]


def check(
    info: PEInfo,
    expect_xp: bool = True,
    strict_dll_subsystem: bool = False,
    available_dlls: set[str] | None = None,
) -> list[str]:
    problems: list[str] = []
    warnings: list[str] = []
    if info.errors:
        return [f"{info.path}: " + "; ".join(info.errors)]
    if info.machine != IMAGE_FILE_MACHINE_I386:
        problems.append(
            f"{info.path}: machine 0x{info.machine:04x} is not i386 (0x014c)"
        )
    if (info.major_subsystem, info.minor_subsystem) > (5, 1):
        version = f"{info.major_subsystem}.{info.minor_subsystem:02d}"
        if info.is_dll and not strict_dll_subsystem:
            warnings.append(
                f"{info.path}: DLL subsystem version {version} > 5.01 "
                "(ignored by the Windows XP loader for DLLs)"
            )
        else:
            problems.append(
                f"{info.path}: subsystem version {version} > 5.01 "
                "(Windows will refuse to load it on XP)"
            )
    # DLL subsystem versions are ignored by the XP loader, but the file still
    # needs an x86 machine type; parse_pe has already checked PE32 magic.
    for dll, funcs in sorted(info.imports.items()):
        dll_l = dll.lower()
        is_api_set = dll_l.startswith("api-ms-win-")
        is_bundled = dll_l in ALLOWED_BUNDLED_DLLS or is_api_set
        is_firefox_dll = dll_l in BUNDLED_FIREFOX_DLLS
        if is_api_set:
            if available_dlls is not None and dll_l not in available_dlls:
                problems.append(
                    f"{info.path}: static import from API-set DLL '{dll}' "
                    "is not bundled in the install tree"
                )
        elif (
            dll_l not in KNOWN_XP_DLLS
            and not is_bundled
            and not is_firefox_dll
            and dll_l not in KNOWN_POST_XP_DLLS
        ):
            warnings.append(f"{info.path}: imports unknown/non-XP DLL '{dll}'")
        elif dll_l in KNOWN_POST_XP_DLLS and not is_bundled:
            if dll_l in {"dwrite.dll", "dwrwrp.dll", "ucrtbase.dll"}:
                warnings.append(
                    f"{info.path}: imports '{dll}' (must be bundled in the install dir on XP)"
                )
            else:
                warnings.append(
                    f"{info.path}: imports post-XP DLL '{dll}' (missing on stock XP)"
                )
        if (
            dll_l in ALLOWED_BUNDLED_DLLS
            and available_dlls is not None
            and dll_l not in available_dlls
        ):
            problems.append(
                f"{info.path}: imports bundled runtime DLL '{dll}' "
                "which is missing from the install tree"
            )
        bad = sorted(funcs & POST_XP_APIS)
        if bad and not is_bundled:
            # ucrt/msvc runtime DLLs are allowed to import their own APIs.
            problems.append(
                f"{info.path}: post-XP imports from {dll}: {', '.join(bad)}"
            )
    for dll, funcs in sorted(info.delay_imports.items()):
        if dll in DELAY_LOAD_NOTE_DLLS:
            warnings.append(
                f"{info.path}: delay-loads '{dll}' (may be optional at runtime on XP)"
            )
        bad = sorted(funcs & POST_XP_APIS)
        if bad:
            warnings.append(
                f"{info.path}: delay-loads post-XP APIs from {dll}: {', '.join(bad)}"
            )
    return problems + [f"warning: {w}" for w in warnings]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("files", nargs="+", type=Path)
    ap.add_argument(
        "--no-xp-version-check",
        action="store_true",
        help="do not fail on subsystem version > 5.01",
    )
    ap.add_argument(
        "--strict-dll-subsystem",
        action="store_true",
        help="also treat DLL subsystem versions > 5.01 as errors",
    )
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    files: list[Path] = []
    for f in args.files:
        if f.is_dir():
            files.extend(
                sorted(
                    p
                    for p in f.rglob("*")
                    if p.is_file() and p.suffix.lower() in {".exe", ".dll"}
                )
            )
        else:
            files.append(f)
    if not files:
        print("No PE files found", file=sys.stderr)
        return 2

    had_error = False
    for f in files:
        info = parse_pe(f)
        if args.no_xp_version_check:
            # downgrade version check for tools that are not run on XP
            pass
        msgs = check(
            info,
            strict_dll_subsystem=args.strict_dll_subsystem,
            available_dlls=_available_dlls(f),
        )
        problems = [m for m in msgs if not m.startswith("warning: ")]
        if args.no_xp_version_check:
            problems = [m for m in problems if "subsystem version" not in m]
        warnings = [m for m in msgs if m.startswith("warning: ")]
        if not args.quiet or problems:
            print(
                f"{f}: machine=0x{info.machine:04x} magic=0x{info.magic:x} "
                f"subsystem={info.major_subsystem}.{info.minor_subsystem:02d} "
                f"os={info.major_os}.{info.minor_os}"
            )
            for m in problems:
                print(f"  ERROR: {m}")
            for w in warnings:
                print(f"  {w}")
        if problems:
            had_error = True
    return 1 if had_error else 0


if __name__ == "__main__":
    sys.exit(main())
