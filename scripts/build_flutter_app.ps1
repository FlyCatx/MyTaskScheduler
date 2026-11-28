# Build the C bridge DLL and the Flutter Windows application, then stage the
# runtime files next to the app executable.
#
# 1.0.0 Cache migration: build outputs live under Cache/ (local, gitignored, not
# part of a clean checkout):
#   - the C/bridge build directory is Cache/build/build-flutter;
#   - flutter_app/build, flutter_app/.dart_tool and windows/flutter/ephemeral are
#     directory junctions into Cache/flutter_app/ (Flutter requires the fixed
#     directory names, the bytes stay in Cache).
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts/build_flutter_app.ps1
#   powershell -ExecutionPolicy Bypass -File scripts/build_flutter_app.ps1 -Clean
#   powershell -ExecutionPolicy Bypass -File scripts/build_flutter_app.ps1 -Mode debug
#
# NOTE: ASCII-only on purpose - Windows PowerShell 5.1 reads .ps1 as ANSI.

[CmdletBinding()]
param(
    [ValidateSet('release', 'debug')]
    [string]$Mode = 'release',
    [switch]$Clean,
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$appDir = Join-Path $root 'flutter_app'
$buildDir = Join-Path $root 'Cache\build\build-flutter'

# --- 0. Cache junctions -----------------------------------------------------
# Flutter writes to fixed directory names inside flutter_app; the bytes were
# moved to Cache/flutter_app/ by the 1.0.0 Cache migration. Directory junctions
# keep the fixed names working without putting build output back in the tree.
$flutterCache = Join-Path $root 'Cache\flutter_app'
$cacheJunctions = @(
    @{ Link = (Join-Path $appDir 'build'); Target = (Join-Path $flutterCache 'build') },
    @{ Link = (Join-Path $appDir '.dart_tool'); Target = (Join-Path $flutterCache '.dart_tool') },
    @{ Link = (Join-Path $appDir 'windows\flutter\ephemeral'); Target = (Join-Path $flutterCache 'windows-flutter-ephemeral') }
)

function Test-IsReparsePoint([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    $item = Get-Item -LiteralPath $path -Force
    return [bool]($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
}

function Ensure-CacheJunctions {
    foreach ($j in $cacheJunctions) {
        New-Item -ItemType Directory -Force -Path $j.Target | Out-Null
        if (Test-Path -LiteralPath $j.Link) {
            if (Test-IsReparsePoint $j.Link) { continue }
            throw ("cache junction expected at {0} but a real directory exists; move its content to {1} (Cache migration) or remove it" -f $j.Link, $j.Target)
        }
        New-Item -ItemType Junction -Path $j.Link -Value $j.Target | Out-Null
        Write-Host ("cache junction: {0} -> {1}" -f $j.Link, $j.Target)
    }
}

function Clear-FlutterBuildCache {
    $buildLink = Join-Path $appDir 'build'
    $buildTarget = Join-Path $flutterCache 'build'
    if (Test-IsReparsePoint $buildLink) {
        # Remove the junction only, then clear the real directory in Cache.
        [System.IO.Directory]::Delete($buildLink, $false)
        if (Test-Path -LiteralPath $buildTarget) { Remove-Item -LiteralPath $buildTarget -Recurse -Force }
    } elseif (Test-Path -LiteralPath $buildLink) {
        Remove-Item -LiteralPath $buildLink -Recurse -Force
    }
}

Ensure-CacheJunctions
if ($Clean) {
    Clear-FlutterBuildCache
    Ensure-CacheJunctions
}

# --- 1. C core + bridge DLL -------------------------------------------------
# Splat a hashtable (not an array): an array element like '-SkipTests' would be
# bound positionally and silently land in -BuildDir.
$bridgeArgs = @{}
if ($Clean) { $bridgeArgs['Clean'] = $true }
if ($SkipTests) { $bridgeArgs['SkipTests'] = $true }
& (Join-Path $PSScriptRoot 'build_flutter_bridge.ps1') @bridgeArgs
if ($LASTEXITCODE -ne 0) { throw "bridge build failed" }

# --- 2. Flutter Windows app -------------------------------------------------
$flutterBin = 'C:\Users\' + $env:USERNAME + '\develop\flutter\bin'
if (Test-Path (Join-Path $flutterBin 'flutter.bat')) {
    $env:Path = "$flutterBin;" + $env:Path
}
$gitCmd = 'C:\Program Files\Microsoft Visual Studio\18\Community\Common7\IDE\CommonExtensions\Microsoft\TeamFoundation\Team Explorer\Git\cmd'
if (Test-Path $gitCmd) { $env:Path = "$gitCmd;" + $env:Path }
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'

Push-Location $appDir
try {
    & flutter.bat --no-version-check pub get --offline
    if ($LASTEXITCODE -ne 0) { throw "pub get failed" }

    & flutter.bat --no-version-check analyze
    if ($LASTEXITCODE -ne 0) { throw "analyze reported issues" }

    & flutter.bat --no-version-check test
    if ($LASTEXITCODE -ne 0) { throw "dart tests failed" }

    if ($Mode -eq 'release') {
        # --no-tree-shake-icons: icon tree-shaking dropped glyphs that the settings rail
        # and a few other widgets use (they rendered as blank space in the packaged exe,
        # while the same codepoints worked elsewhere). The extra ~1.6 MB is a fair price
        # for not shipping invisible icons.
        & flutter.bat --no-version-check build windows --release --no-tree-shake-icons
    } else {
        & flutter.bat --no-version-check build windows --debug
    }
    if ($LASTEXITCODE -ne 0) { throw "flutter build failed" }
}
finally {
    Pop-Location
}

# --- 3. Stage native runtime next to the app exe ----------------------------
$runnerDir = Join-Path $appDir ("build\windows\x64\runner\" + $(if ($Mode -eq 'release') { 'Release' } else { 'Debug' }))
if (-not (Test-Path $runnerDir)) { throw "runner dir not found: $runnerDir" }

Copy-Item (Join-Path $buildDir 'Release\ts_bridge.dll') $runnerDir -Force
$curlDll = Join-Path $root 'third_party\curl\bin\libcurl-x64.dll'
if (Test-Path $curlDll) { Copy-Item $curlDll $runnerDir -Force }
$cacert = Join-Path $root 'third_party\curl\bin\cacert.pem'
if (Test-Path $cacert) { Copy-Item $cacert $runnerDir -Force }
# A sample config only; NO key is copied anywhere.
$cfgExample = Join-Path $root 'config.example.json'
if (Test-Path $cfgExample) { Copy-Item $cfgExample (Join-Path $runnerDir 'config.example.json') -Force }

# --- 4. local OCR host (0.2.3, R3-O) ---------------------------------------
# The offline OCR helper is an app-owned executable, not a Flutter asset: it is
# staged next to the runtime so the packaged folder is self-contained. It is only
# copied when it was built (scripts/build_ocr_host.ps1); a missing helper must not
# break the rest of the build, the app then reports "OCR unavailable" explicitly.
$ocrSrc = Join-Path $root 'Cache\build\ocr-host\ocr_host.exe'
if (-not (Test-Path -LiteralPath $ocrSrc)) {
    # Tracked fallback shipped with the repository (release-evidence invariant:
    # tools/ocr_host/bin/build-info.json is checked against the package).
    $ocrSrc = Join-Path $root 'tools\ocr_host\bin\ocr_host.exe'
}
if (Test-Path -LiteralPath $ocrSrc) {
    $ocrDir = Join-Path $runnerDir 'data\ocr'
    New-Item -ItemType Directory -Force -Path $ocrDir | Out-Null
    Copy-Item -LiteralPath $ocrSrc -Destination (Join-Path $ocrDir 'ocr_host.exe') -Force
    $ocrInfo = Join-Path $root 'Cache\build\ocr-host\build-info.json'
    if (-not (Test-Path -LiteralPath $ocrInfo)) { $ocrInfo = Join-Path $root 'tools\ocr_host\bin\build-info.json' }
    if (Test-Path -LiteralPath $ocrInfo) { Copy-Item -LiteralPath $ocrInfo -Destination (Join-Path $ocrDir 'build-info.json') -Force }
    $ocrReadme = Join-Path $root 'docs\r3\ocr\README.md'
    if (Test-Path $ocrReadme) { Copy-Item $ocrReadme (Join-Path $ocrDir 'OCR-README.md') -Force }
    Write-Host ("staged OCR host: {0}" -f $ocrSrc)
} else {
    Write-Host 'OCR host not built (optional): run scripts/build_ocr_host.ps1'
}

Write-Host ""
Write-Host "staged into: $runnerDir"
Get-ChildItem $runnerDir | Where-Object { $_.Name -match '\.(exe|dll|pem|json)$' } |
    ForEach-Object { Write-Host ("  " + $_.Name) }
Write-Host ""
Write-Host "run: " (Join-Path $runnerDir 'taskscheduler.exe')
