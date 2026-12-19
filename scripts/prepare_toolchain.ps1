#Requires -Version 5.1
<#
.SYNOPSIS
  Prepares the Windows toolchain files needed to build Firefox for Windows XP x86.

.DESCRIPTION
  1. Downloads and unpacks FWDK-15 (MSVC 14.16 / VS2017 headers, import libs,
     XP-compatible CRT DLLs, and Windows SDK 10.0.19041) into C:\FWDK-15.
  2. Downloads and unpacks the prebuilt rust9x 1.100.1 toolchain
     (i686-rust9x-windows-msvc) into C:\rust9x.
  3. Prepares C:\DEV\W32Redist\x86 from FWDK's MSVC 14.16 redist (these are
     the last VC++ runtime DLLs compatible with Windows XP) plus
     msvcp140_atomic_wait.dll from the installed Visual Studio redist.
  4. Prepares C:\DEV\UCRTRedist\r86 from FWDK's x86 UCRT API sets, replacing
     ucrtbase.dll and adding DWrite.dll + dwrwrp.dll from the XP-compatible
     DirectWrite package (mjd7989's dwrite_w2k.zip).

  Run from an elevated or normal PowerShell. Only writes under -DepsRoot
  (default C:\DEV), -FwdkDir (C:\FWDK-15) and -Rust9xDir (C:\rust9x).
#>
param(
    [string]$FwdkDir = "C:\FWDK-15",
    [string]$Rust9xDir = "C:\rust9x",
    [string]$DepsRoot = "C:\DEV",
    [switch]$SkipFwdk,
    [switch]$SkipRust9x,
    [switch]$SkipDlls
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$FwdkUrl = "https://archive.org/download/funny-windows-development-kit/FWDK-15.7z"
$StlUrl = "https://github.com/microsoft/STL/archive/refs/tags/vs-2019-16.7.tar.gz"
$Rust9xUrl = "https://github.com/rust9x/rust/releases/download/rust9x-1.100.1-v1/rust9x-1.100.1-v1-x86_64-pc-windows-msvc.7z"
$DWriteUrl = "https://github.com/mjd7989/Chromium-for-windows-2000/releases/download/150.0.7871.253/dwrite_w2k.zip"
$Downloads = Join-Path $DepsRoot "downloads"
$W32Redist = Join-Path $DepsRoot "W32Redist\x86"
$UcrtRedist = Join-Path $DepsRoot "UCRTRedist\r86"

function Get-FileCached {
    param([string]$Url, [string]$Dest)
    $dir = Split-Path -Parent $Dest
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    if (Test-Path $Dest) {
        Write-Host "[xp32] cached: $Dest"
        return
    }
    Write-Host "[xp32] downloading $Url"
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $Dest
            return
        } catch {
            if (Test-Path $Dest) { Remove-Item -Force $Dest -ErrorAction SilentlyContinue }
            if ($attempt -ge 3) { throw }
            Write-Warning "[xp32] download failed ($_); retry $attempt/3 in 10s"
            Start-Sleep -Seconds 10
        }
    }
}

function Expand-SevenZip {
    param([string]$Archive, [string]$Dest)
    if (Test-Path $Dest) { Remove-Item -Recurse -Force $Dest }
    New-Item -ItemType Directory -Force -Path $Dest | Out-Null

    $sevenZip = $null
    foreach ($candidate in @("7z.exe", "7za.exe", "7zr.exe")) {
        $cmd = Get-Command $candidate -ErrorAction SilentlyContinue
        if ($cmd) { $sevenZip = $cmd.Source; break }
    }
    if (-not $sevenZip) {
        foreach ($p in @("C:\Program Files\7-Zip\7z.exe", "C:\Program Files (x86)\7-Zip\7z.exe")) {
            if (Test-Path $p) { $sevenZip = $p; break }
        }
    }
    if (-not $sevenZip) {
        throw "7-Zip (7z.exe) is required to extract $Archive. Install 7-Zip and re-run this script."
    }
    Write-Host "[xp32] extracting $Archive -> $Dest"
    & $sevenZip x -y "-o$Dest" $Archive | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7-Zip failed to extract $Archive" }
}

function Install-Fwdk {
    $msvc = Join-Path $FwdkDir "MSVC15"
    $sdk = Join-Path $FwdkDir "Windows Kits\10"
    if (-not (Test-Path (Join-Path $msvc "include\yvals_core.h")) -or
        -not (Test-Path (Join-Path $sdk "Include\10.0.19041.0\um\windows.h"))) {
        $archive = Join-Path $Downloads "FWDK-15.7z"
        Get-FileCached -Url $FwdkUrl -Dest $archive
        Expand-SevenZip -Archive $archive -Dest $FwdkDir
        # Archive normally has MSVC15/ and Windows Kits/ at its root; handle a wrapper dir too.
        $inner = Join-Path $FwdkDir "FWDK-15"
        if (-not (Test-Path (Join-Path $msvc "include\yvals_core.h")) -and (Test-Path (Join-Path $inner "MSVC15"))) {
            Get-ChildItem -Force $inner | Move-Item -Destination $FwdkDir -Force
            Remove-Item -Recurse -Force $inner -ErrorAction SilentlyContinue
        }
        if (-not (Test-Path (Join-Path $msvc "include\yvals_core.h"))) {
            throw "FWDK-15 extraction failed: $msvc\include\yvals_core.h not found (check disk space)"
        }
    } else {
        Write-Host "[xp32] FWDK-15 already present: $FwdkDir"
    }
    # Mozilla's windows-toolchain.configure derives MSVS_VERSION from the
    # numeric component of VC_PATH (...\VC\Tools\MSVC\<version>). Expose the
    # MSVC 14.16 folder under a VS2022-style path via a directory junction so
    # configure accepts it without downloading its own newer MSVC toolchain.
    $vcLink = Join-Path $FwdkDir "VC\Tools\MSVC\14.50.35717"
    if (-not (Test-Path (Join-Path $vcLink "include\yvals_core.h"))) {
        if (Test-Path $vcLink) { Remove-Item -Recurse -Force $vcLink -ErrorAction SilentlyContinue }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $vcLink) | Out-Null
        New-Item -ItemType Junction -Path $vcLink -Target $msvc | Out-Null
    }
    # FWDK-15's MSVC 14.16 STL predates most C++20 headers (<bit>, <span>,
    # <concepts>, <compare>, <version>, ...). Overlay the STL headers from
    # VS 2019 16.7 (the last VS release whose CRT/STL still supports XP);
    # unlike VS 2022+ STL, its mutex/condition_variable still use the
    # XP-compatible msvcp140 _Mtx_*/_Cnd_* exports instead of SRW locks.
    $stlArchive = Join-Path $Downloads "stl-vs2019-16.7.tar.gz"
    Get-FileCached -Url $StlUrl -Dest $stlArchive
    $stlTmp = Join-Path $Downloads "stl-16.7-extract"
    if (Test-Path $stlTmp) { Remove-Item -Recurse -Force $stlTmp }
    New-Item -ItemType Directory -Force -Path $stlTmp | Out-Null
    & tar.exe -xzf $stlArchive -C $stlTmp
    if ($LASTEXITCODE -ne 0) { throw "tar.exe failed to extract $stlArchive" }
    $stlInc = Get-ChildItem -Path $stlTmp -Recurse -Directory -Filter "inc" -ErrorAction SilentlyContinue |
        Where-Object { $_.Parent.Name -eq "stl" } | Select-Object -First 1
    if (-not $stlInc -or -not (Test-Path (Join-Path $stlInc.FullName "bit"))) {
        throw "STL 16.7 archive did not contain stl/inc/bit"
    }
    Copy-Item -Path (Join-Path $stlInc.FullName "*") -Destination (Join-Path $msvc "include") -Recurse -Force
    Write-Host "[xp32] STL overlay (VS2019 16.7): $($stlInc.FullName) -> $msvc\include"

    # Belt-and-braces fallback if a future overlay lacks <version>.
    $versionHeader = Join-Path $msvc "include\version"
    if (-not (Test-Path $versionHeader)) {
        @"
// Minimal C++20 <version> compatibility header for FWDK-15 MSVC 14.16.
#pragma once
#include <yvals_core.h>
"@ | Set-Content -Path $versionHeader -Encoding ASCII
    }

    # VS2019 16.7 STL expects vcruntime.h from VS2019 (14.27). FWDK-15 ships
    # the VS2017 14.16 vcruntime.h, so add the few macros the STL relies on.
    $vcruntime = Join-Path $msvc "include\vcruntime.h"
    $compatMarker = "xp32: STL 16.7 vcruntime compatibility"
    if (-not (Select-String -Path $vcruntime -Pattern $compatMarker -SimpleMatch -Quiet)) {
        @"

// xp32: STL 16.7 vcruntime compatibility (FWDK-15 has the 14.16 vcruntime.h)
#ifndef _HAS_CXX17
#ifdef _MSVC_LANG
#define _HAS_CXX17 (_MSVC_LANG > 201402L)
#define _HAS_CXX20 (_MSVC_LANG > 201703L)
#else
#define _HAS_CXX17 0
#define _HAS_CXX20 0
#endif
#endif
#ifndef _HAS_NODISCARD
#define _HAS_NODISCARD 1
#endif
#ifndef _NODISCARD
#define _NODISCARD [[nodiscard]]
#endif
#ifndef _CRT_SATELLITE_1
#define _CRT_SATELLITE_1
#endif
#ifndef _CRT_SATELLITE_2
#define _CRT_SATELLITE_2
#endif
#ifndef _CRT_SATELLITE_CODECVT_IDS
#define _CRT_SATELLITE_CODECVT_IDS
#endif
#ifndef _CRT_SATELLITE_CODECVT_IDS_NOIMPORT
#define _CRT_SATELLITE_CODECVT_IDS_NOIMPORT
#endif
#ifndef _CRT_USE_WINAPI_FAMILY_DESKTOP_APP
#define _CRT_USE_WINAPI_FAMILY_DESKTOP_APP 1
#endif
"@ | Add-Content -Path $vcruntime -Encoding ASCII
    }
    Write-Host "[xp32] MSVC 14.16 headers: $msvc\include"
    Write-Host "[xp32] VC_PATH junction: $vcLink -> $msvc"
    Write-Host "[xp32] Windows SDK 10.0.19041: $sdk"
}

function Install-Rust9x {
    if (-not (Test-Path (Join-Path $Rust9xDir "bin\rustc.exe"))) {
        $archive = Join-Path $Downloads "rust9x-1.100.1-v1-x86_64-pc-windows-msvc.7z"
        Get-FileCached -Url $Rust9xUrl -Dest $archive
        $tmp = Join-Path $Downloads "rust9x-extract"
        Expand-SevenZip -Archive $archive -Dest $tmp
        $root = $tmp
        if (-not (Test-Path (Join-Path $tmp "bin\rustc.exe"))) {
            $sub = Get-ChildItem -Path $tmp -Directory | Select-Object -First 1
            if ($sub -and (Test-Path (Join-Path $sub.FullName "bin\rustc.exe"))) {
                $root = $sub.FullName
            }
        }
        if (-not (Test-Path (Join-Path $root "bin\rustc.exe"))) {
            throw "rust9x archive does not contain bin\rustc.exe"
        }
        if (Test-Path $Rust9xDir) { Remove-Item -Recurse -Force $Rust9xDir }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Rust9xDir) | Out-Null
        Move-Item -Path $root -Destination $Rust9xDir
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    } else {
        Write-Host "[xp32] rust9x already present: $Rust9xDir"
    }
    $rustc = Join-Path $Rust9xDir "bin\rustc.exe"
    & $rustc --version
    $stdDir = Join-Path $Rust9xDir "lib\rustlib\i686-rust9x-windows-msvc\lib"
    if (-not (Test-Path $stdDir)) {
        Write-Warning "[xp32] rust9x target std directory not found: $stdDir"
    }
}

function Prepare-Dlls {
    New-Item -ItemType Directory -Force -Path $W32Redist | Out-Null
    New-Item -ItemType Directory -Force -Path $UcrtRedist | Out-Null

    # ---- MSVC 14.16 (VS2017) x86 runtime DLLs: last XP-compatible CRT ----------
    $vc141 = Join-Path $FwdkDir "MSVC15\redist\x86\Microsoft.VC141.CRT"
    if (-not (Test-Path (Join-Path $vc141 "msvcp140.dll"))) {
        Write-Warning "[xp32] FWDK-15 runtime dir not found: $vc141"
    } else {
        Write-Host "[xp32] MSVC runtime source (XP-compatible 14.16): $vc141"
        foreach ($n in @("vcruntime140.dll", "msvcp140.dll", "concrt140.dll")) {
            Copy-Item -Force (Join-Path $vc141 $n) $W32Redist
        }
    }

    # msvcp140_atomic_wait.dll is referenced by browser/installer/package-manifest.in,
    # but Firefox on XP never imports it. Keep a copy from the installed VS redist
    # so packaging succeeds (this is what upstream REWORK packages does too).
    $atomicWait = Join-Path $W32Redist "msvcp140_atomic_wait.dll"
    if (-not (Test-Path $atomicWait)) {
        $pf86 = [Environment]::GetFolderPath("ProgramFilesX86")
        $searchRoots = @(
            (Join-Path $pf86 "Microsoft Visual Studio"),
            (Join-Path $env:ProgramFiles "Microsoft Visual Studio")
        ) | Where-Object { $_ -and (Test-Path $_) }
        foreach ($root in $searchRoots) {
            $found = Get-ChildItem -Path $root -Recurse -Filter "msvcp140_atomic_wait.dll" -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -match '\\x86\\' } | Select-Object -First 1
            if ($found) {
                Copy-Item -Force $found.FullName $atomicWait
                Write-Host "[xp32] msvcp140_atomic_wait.dll source: $($found.FullName)"
                break
            }
        }
        if (-not (Test-Path $atomicWait)) {
            Write-Warning "[xp32] msvcp140_atomic_wait.dll not found in Visual Studio redist; packaging may fail until it is copied to $W32Redist"
        }
    }

    # ---- UCRT x86 API-set DLLs ---------------------------------------------------
    $fwdkUcrt = Join-Path $FwdkDir "Windows Kits\10\Redist\ucrt\DLLs\r86"
    $apiSetSource = $null
    if (Test-Path $fwdkUcrt) {
        $apiSetSource = $fwdkUcrt
    } else {
        # Fallback for custom layouts: find the x86 UCRT api-ms-win-crt-* directory.
        $probe = Get-ChildItem -Path (Join-Path $FwdkDir "Windows Kits") -Recurse -Filter "api-ms-win-crt-runtime-l1-1-0.dll" -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -match '\\x86\\|\\r86\\' } |
            Sort-Object FullName -Descending | Select-Object -First 1
        if ($probe) { $apiSetSource = $probe.DirectoryName }
    }
    if ($apiSetSource) {
        Write-Host "[xp32] UCRT API-set source: $apiSetSource"
        Copy-Item -Force (Join-Path $apiSetSource "api-ms-win-*.dll") $UcrtRedist
        $ucrtBase = Join-Path $apiSetSource "ucrtbase.dll"
        if (Test-Path $ucrtBase) { Copy-Item -Force $ucrtBase $UcrtRedist }
    } else {
        Write-Warning "[xp32] Could not locate x86 UCRT api-ms-win-*.dll; copy them into $UcrtRedist manually"
    }

    # ---- XP-compatible DirectWrite + patched ucrtbase --------------------------
    $dwZip = Join-Path $Downloads "dwrite_w2k.zip"
    Get-FileCached -Url $DWriteUrl -Dest $dwZip
    $dwTmp = Join-Path $Downloads "dwrite-extract"
    if (Test-Path $dwTmp) { Remove-Item -Recurse -Force $dwTmp }
    Expand-Archive -Path $dwZip -DestinationPath $dwTmp -Force
    foreach ($f in @("DWrite.dll", "dwrwrp.dll", "ucrtbase.dll")) {
        $p = Join-Path $dwTmp $f
        if (-not (Test-Path $p)) { throw "dwrite_w2k.zip is missing $f" }
        Copy-Item -Force $p $UcrtRedist
    }

    # ---- validation --------------------------------------------------------------
    $missing = @()
    foreach ($f in @("ucrtbase.dll", "DWrite.dll", "dwrwrp.dll")) {
        if (-not (Test-Path (Join-Path $UcrtRedist $f))) { $missing += (Join-Path $UcrtRedist $f) }
    }
    if (-not (Get-ChildItem -Path $UcrtRedist -Filter "api-ms-win-*.dll" -ErrorAction SilentlyContinue)) {
        $missing += (Join-Path $UcrtRedist "api-ms-win-*.dll")
    }
    foreach ($f in @("vcruntime140.dll", "msvcp140.dll", "concrt140.dll")) {
        if (-not (Test-Path (Join-Path $W32Redist $f))) { $missing += (Join-Path $W32Redist $f) }
    }
    if ($missing.Count -gt 0) {
        Write-Warning ("[xp32] Toolchain DLL layout is incomplete:`n  " + ($missing -join "`n  "))
    } else {
        Write-Host "[xp32] Toolchain DLLs are ready."
    }
    Write-Host "[xp32] WIN32_REDIST_DIR   = $($W32Redist.Replace('\','/'))"
    Write-Host "[xp32] WIN_UCRT_REDIST_DIR = $($UcrtRedist.Replace('\','/'))"
}

if (-not $SkipFwdk) { Install-Fwdk }
if (-not $SkipRust9x) { Install-Rust9x }
if (-not $SkipDlls) { Prepare-Dlls }

Write-Host ""
Write-Host "[xp32] Done. Next steps:"
Write-Host "  1. Run scripts/prepare_source.py fetch / apply (Python 3)."
Write-Host "  2. Open MozillaBuild and run scripts/build-xp32.sh inside it."
Write-Host "  3. After packaging, verify with: python scripts/check_pe.py <dist>/bin/firefox.exe ..."
