#Requires -Version 5.1
<#
.SYNOPSIS
  Prepares the Windows toolchain files needed to build Firefox for Windows XP x86.

.DESCRIPTION
  1. Downloads and unpacks eRust 1.92.0 (XP/Vista/7 compatible Rust toolchain)
     and links it into rustup if rustup is installed.
  2. Prepares C:\DEV\W32Redist\x86 from the Visual C++ x86 redistributable.
  3. Prepares C:\DEV\UCRTRedist\r86 from the Windows SDK UCRT x86 files,
     replacing ucrtbase.dll and adding DWrite.dll + dwrwrp.dll from the
     XP-compatible DirectWrite package (mjd7989's dwrite_w2k.zip).

  Run this from an elevated or normal PowerShell; only writes under -DepsRoot
  (default C:\DEV) and -ERustDir (default C:\eRust-1.92.0).
#>
param(
    [string]$ERustDir = "C:\eRust-1.92.0",
    [string]$DepsRoot = "C:\DEV",
    [switch]$SkipERust,
    [switch]$SkipDlls
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ERustUrl = "https://github.com/Eclipse-Community/eRust/releases/download/e1.92.0/eRust-1.92.0.7z"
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
    Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $Dest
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

    if ($sevenZip) {
        Write-Host "[xp32] extracting with $sevenZip"
        & $sevenZip x -y "-o$Dest" $Archive | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "7-Zip failed to extract $Archive" }
        return
    }

    # Windows 10+ ships bsdtar which understands 7z archives.
    $tar = Get-Command tar.exe -ErrorAction SilentlyContinue
    if ($tar) {
        Write-Host "[xp32] extracting with tar.exe"
        & $tar.Source -xf $Archive -C $Dest
        if ($LASTEXITCODE -ne 0) { throw "tar.exe failed to extract $Archive" }
        return
    }
    throw "No 7-Zip or tar.exe found. Install 7-Zip and re-run this script."
}

function Install-ERust {
    $archive = Join-Path $Downloads "eRust-1.92.0.7z"
    if (-not (Test-Path (Join-Path $ERustDir "bin\rustc.exe"))) {
        Get-FileCached -Url $ERustUrl -Dest $archive
        Write-Host "[xp32] extracting eRust to $ERustDir"
        $tmp = Join-Path $Downloads "erust-extract"
        Expand-SevenZip -Archive $archive -Dest $tmp
        # Archive may contain bin/ at top level or inside a single wrapper dir.
        $root = $tmp
        if (-not (Test-Path (Join-Path $tmp "bin\rustc.exe"))) {
            $sub = Get-ChildItem -Path $tmp -Directory | Select-Object -First 1
            if ($sub -and (Test-Path (Join-Path $sub.FullName "bin\rustc.exe"))) {
                $root = $sub.FullName
            }
        }
        if (-not (Test-Path (Join-Path $root "bin\rustc.exe"))) {
            throw "eRust archive does not contain bin\rustc.exe"
        }
        if (Test-Path $ERustDir) { Remove-Item -Recurse -Force $ERustDir }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $ERustDir) | Out-Null
        Move-Item -Path $root -Destination $ERustDir
        Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    } else {
        Write-Host "[xp32] eRust already present: $ERustDir"
    }

    $rustc = Join-Path $ERustDir "bin\rustc.exe"
    & $rustc --version

    $rustup = Get-Command rustup -ErrorAction SilentlyContinue
    if ($rustup) {
        Write-Host "[xp32] linking eRust toolchain into rustup"
        & rustup toolchain link "eRust-1.92.0" $ERustDir | Out-Null
    } else {
        Write-Host "[xp32] rustup not found; build script prepends $ERustDir\bin to PATH instead"
    }
}

function Find-FirstDirectory {
    param([string]$Root, [string]$Filter)
    if (-not (Test-Path $Root)) { return $null }
    $dir = Get-ChildItem -Path $Root -Recurse -Directory -Filter $Filter -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
    if ($dir) { return $dir.FullName }
    return $null
}

function Prepare-Dlls {
    New-Item -ItemType Directory -Force -Path $W32Redist | Out-Null
    New-Item -ItemType Directory -Force -Path $UcrtRedist | Out-Null

    # ---- MSVC x86 runtime DLLs (vcruntime140, msvcp140, concrt140, ...) ----
    $pf86 = [Environment]::GetFolderPath("ProgramFilesX86")
    $vcCrtDir = $null
    $vcRoots = @(
        (Join-Path $pf86 "Microsoft Visual Studio"),
        (Join-Path $env:ProgramFiles "Microsoft Visual Studio")
    ) | Where-Object { $_ -and (Test-Path $_) }
    foreach ($root in $vcRoots) {
        $crtDirs = Get-ChildItem -Path $root -Recurse -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -eq "Microsoft.VC143.CRT" -or $_.Name -eq "Microsoft.VC142.CRT" } |
            Sort-Object FullName -Descending
        foreach ($crt in $crtDirs) {
            # Typical layout: ...\VC\Redist\MSVC\<ver>\x86\Microsoft.VC143.CRT
            $p = $crt.FullName
            if ((Split-Path -Leaf (Split-Path -Parent $p)) -eq "x86") {
                $vcCrtDir = $p
                break
            }
            # Alternative layout: ...\Microsoft.VC143.CRT\x86
            $x86 = Join-Path $p "x86"
            if (Test-Path (Join-Path $x86 "vcruntime140.dll")) {
                $vcCrtDir = $x86
                break
            }
        }
        if ($vcCrtDir) { break }
    }
    if (-not $vcCrtDir) {
        Write-Warning "[xp32] Could not locate Visual C++ x86 redistributable (Microsoft.VC143.CRT\x86). Copy the DLLs manually into $W32Redist."
    } else {
        Write-Host "[xp32] MSVC runtime source: $vcCrtDir"
        $needed = @(
            "vcruntime140.dll",
            "msvcp140.dll",
            "msvcp140_atomic_wait.dll",
            "concrt140.dll"
        )
        foreach ($n in $needed) {
            $p = Join-Path $vcCrtDir $n
            if (Test-Path $p) {
                Copy-Item -Force $p $W32Redist
            } else {
                $alt = Get-ChildItem -Path (Split-Path -Parent $vcCrtDir) -Recurse -Filter $n -ErrorAction SilentlyContinue |
                    Select-Object -First 1
                if ($alt) {
                    Copy-Item -Force $alt.FullName $W32Redist
                } else {
                    Write-Warning "[xp32] missing ${n} (looked in $vcCrtDir). The package step will fail until it is present in $W32Redist."
                }
            }
        }
    }

    # ---- UCRT x86 API-set DLLs from the Windows SDK ----
    $sdkRedist = Join-Path $pf86 "Windows Kits\10\Redist"
    $apiSetSource = $null
    $probe = Get-ChildItem -Path $sdkRedist -Recurse -Filter "api-ms-win-crt-runtime-l1-1-0.dll" -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '\\x86\\' } |
        Sort-Object FullName -Descending | Select-Object -First 1
    if ($probe) {
        $apiSetSource = $probe.DirectoryName
    } else {
        # Newer SDK/VS layouts may ship the API sets next to the VC runtime.
        if ($vcCrtDir) {
            $probe = Get-ChildItem -Path $vcCrtDir -Filter "api-ms-win-*.dll" -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($probe) { $apiSetSource = $vcCrtDir }
        }
    }
    if ($apiSetSource) {
        Write-Host "[xp32] UCRT API-set source: $apiSetSource"
        Copy-Item -Force (Join-Path $apiSetSource "api-ms-win-*.dll") $UcrtRedist
        $sdkUcrtBase = Join-Path $apiSetSource "ucrtbase.dll"
        if (Test-Path $sdkUcrtBase) { Copy-Item -Force $sdkUcrtBase $UcrtRedist }
    } else {
        Write-Warning "[xp32] Could not locate api-ms-win-*.dll for x86 UCRT. Install the Windows 10/11 SDK (UCRT redistributable) and copy x86 api-ms-win-*.dll into $UcrtRedist manually."
    }

    # ---- XP-compatible DirectWrite + patched ucrtbase ----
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

    # ---- validation ----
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
    Write-Host "[xp32] WIN32_REDIST_DIR  = $($W32Redist.Replace('\','/'))"
    Write-Host "[xp32] WIN_UCRT_REDIST_DIR = $($UcrtRedist.Replace('\','/'))"
}

if (-not $SkipERust) { Install-ERust }
if (-not $SkipDlls) { Prepare-Dlls }

Write-Host ""
Write-Host "[xp32] Done. Next steps:"
Write-Host "  1. Run scripts/prepare_source.py fetch / apply (Python 3)."
Write-Host "  2. Open MozillaBuild and run scripts/build-xp32.sh inside it."
Write-Host "  3. After packaging, verify with: python scripts/check_pe.py <dist>/bin/firefox.exe ..."
