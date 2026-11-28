# make_source_snapshot.ps1 - controlled source snapshot for a dirty working tree.
#
# Why: the release is built from a *dirty* working tree, so a commit hash alone
# cannot identify the sources. This script archives exactly the source/scripts/
# docs that the documented build needs, excluding build outputs, user data,
# credentials and temporary probe files, and prints the SHA-256 of the zip.
#
# ASCII-only on purpose - Windows PowerShell 5.1 reads .ps1 as ANSI.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts/make_source_snapshot.ps1 `
#     -Version 1.0.0 [-OutFile dist/<product>-1.0.0-source-snapshot.zip]

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$OutFile = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
# Official product name. This file is ASCII-only for Windows PowerShell 5.1, so the
# Chinese brand is built from code points instead of a literal.
$brand = -join @([char]0x5E76, [char]0x884C, [char]0x8C31)
if ([string]::IsNullOrWhiteSpace($OutFile)) {
    $OutFile = Join-Path $root ("dist/$brand-$Version-source-snapshot.zip")
} else {
    $OutFile = [System.IO.Path]::GetFullPath($OutFile)
}
if (Test-Path -LiteralPath $OutFile) {
    throw "source snapshot already exists: $OutFile (choose a new OutFile to preserve release evidence)"
}
$stageRoot = Join-Path (Join-Path $root 'Cache') 'work'
New-Item -ItemType Directory -Force -Path $stageRoot | Out-Null
$stage = Join-Path $stageRoot ('source-snapshot-stage-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $stage | Out-Null

# Explicit include list: everything the documented build reads.
$files = @(
    'CMakeLists.txt', 'README.md', 'CHANGELOG.md', 'TODO.md', 'VERIFICATION.md',
    'DESIGN.md', 'MIGRATION.md', 'config.example.json'
)
foreach ($file in $files) {
    $source = Join-Path $root $file
    if (Test-Path $source) {
        Copy-Item $source (Join-Path $stage $file) -Force
    }
}

$dirs = @('src', 'tests', 'scripts', 'docs', 'tools', 'assets')
foreach ($dir in $dirs) {
    $source = Join-Path $root $dir
    if (-not (Test-Path $source)) { continue }
    $target = Join-Path $stage $dir
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Copy-Item (Join-Path $source '*') $target -Recurse -Force
}

# Flutter app: sources, tests, tooling, Windows runner and packaging docs.
$app = Join-Path $root 'flutter_app'
$appStage = Join-Path $stage 'flutter_app'
New-Item -ItemType Directory -Force -Path $appStage | Out-Null
foreach ($file in @('pubspec.yaml', 'pubspec.lock', 'analysis_options.yaml', 'README.md', '.gitignore')) {
    $source = Join-Path $app $file
    if (Test-Path $source) { Copy-Item $source (Join-Path $appStage $file) -Force }
}
foreach ($dir in @('lib', 'test', 'tool', 'packaging', 'windows')) {
    $source = Join-Path $app $dir
    if (-not (Test-Path $source)) { continue }
    $target = Join-Path $appStage $dir
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Copy-Item (Join-Path $source '*') $target -Recurse -Force
}

# Prune everything that must never be archived: build outputs, caches, user data,
# credentials and temporary probe artefacts.
$pruneNames = @('build', '.dart_tool', 'ephemeral', 'TaskSchedulerData', 'imgui_build', '__pycache__', 'Cache')
$prunePatterns = @('config.json', '*.log', '*.tmp', '*.bak', '*.pyc', 'test_tmp', 'native_assets.json')
$removed = 0
Get-ChildItem $stage -Recurse -Directory | Where-Object {
    $pruneNames -contains $_.Name
} | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
    Remove-Item $_.FullName -Recurse -Force
    $removed++
}
foreach ($pattern in $prunePatterns) {
    Get-ChildItem $stage -Recurse -Filter $pattern -File -ErrorAction SilentlyContinue |
        ForEach-Object { Remove-Item $_.FullName -Force; $removed++ }
}
# Image evidence stays in the repository docs, not in the source archive.
Get-ChildItem (Join-Path $stage 'docs') -Filter *.png -File -Recurse -ErrorAction SilentlyContinue |
    ForEach-Object { Remove-Item $_.FullName -Force; $removed++ }
# Built helper binaries and one-off probe sources are not part of the buildable
# source snapshot: the OCR host is rebuilt by scripts/build_ocr_host.ps1.
foreach ($rel in @('tools\ocr_host\bin')) {
    $p = Join-Path $stage $rel
    if (Test-Path $p) { Remove-Item $p -Recurse -Force; $removed++ }
}
Get-ChildItem (Join-Path $stage 'tools') -Filter '_probe*.cs' -File -Recurse -ErrorAction SilentlyContinue |
    ForEach-Object { Remove-Item $_.FullName -Force; $removed++ }

# 1.0.0 Cache migration: local acceptance evidence moved from docs/ to
# Cache/docs/, and every build output / cache lives under Cache/ as well. Cache
# is a local sibling of the source tree and is never archived; if a capture tool
# re-created the evidence directories under docs/, they are pruned here too (a
# clean checkout does not need them and they can be large). The paths are
# explicit so tracked docs/ content is never matched by a broad name filter.
$pruneRelDirs = @(
    'docs\0_5_0\fixtures', 'docs\0_5_0\logs', 'docs\0_5_0\real-window', 'docs\0_5_0\screens',
    'docs\0_5_1\fixtures', 'docs\0_5_1\logs', 'docs\0_5_1\real-window', 'docs\0_5_1\screens',
    'docs\0_5_2\logs', 'docs\0_5_2\real-window', 'docs\0_5_2\screens', 'docs\0_5_2\tools',
    # Historical acceptance data / archived temporary probes: tracked in the repository,
    # but a reconstructable source snapshot does not need them (and build-info.json
    # records a developer machine name).
    'docs\r3\ocr\results',
    'docs\archive\test_tmp',
    'Cache'
)
foreach ($rel in $pruneRelDirs) {
    $p = Join-Path $stage $rel
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force; $removed++ }
}
# Compatibility junctions (e.g. flutter_app/build -> Cache/...) are not part of
# the archive: if one ends up in the staged tree it is removed, never followed.
# Only the include-listed directories are staged, and the fixed-name build/cache
# directories are already pruned above.

# Directory-level notes so the archive explains itself.
$gitHead = (& git -C $root rev-parse HEAD 2>$null)
$gitStatus = @(& git -C $root status --porcelain=v1 -uall 2>$null)
$sourceIdentity = if ($LASTEXITCODE -eq 0 -and $gitHead) {
    "git HEAD $gitHead; working tree entries: $($gitStatus.Count)"
} else {
    'git identity unavailable; use the archive SHA-256 as the source identifier'
}
$readme = @(
    "$brand $Version source snapshot",
    "",
    'This archive records the source files available when this snapshot was made.',
    $sourceIdentity,
    "",
    "Build with:",
    "  powershell -ExecutionPolicy Bypass -File scripts/build_flutter_app.ps1",
    "  powershell -ExecutionPolicy Bypass -File scripts/make_flutter_release.ps1 -Version $Version -NoApiKey",
    "",
    "third_party/ (libcurl, cJSON vendored target) is NOT included: scripts/fetch_deps.ps1",
    "restores it. Build output, caches, user data and credentials are excluded on purpose."
)
$readme | Set-Content -Encoding UTF8 (Join-Path $stage 'SOURCE-SNAPSHOT.txt')

$outDir = Split-Path -Parent $OutFile
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $OutFile -CompressionLevel Optimal
$hash = (Get-FileHash $OutFile -Algorithm SHA256).Hash
$count = (Get-ChildItem $stage -Recurse -File).Count
$sizeMb = [math]::Round((Get-Item $OutFile).Length / 1MB, 2)
Write-Host ("source snapshot: {0}" -f $OutFile)
Write-Host ("  files: {0}  zip: {1} MB  pruned: {2}" -f $count, $sizeMb, $removed)
Write-Host ("  SHA-256: {0}" -f $hash)
Remove-Item -LiteralPath $stage -Recurse -Force
