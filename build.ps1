param(
    [switch]$Clean,
    [string]$ZigPath
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$cacheDir = Join-Path $root '.zig-cache'
$outDir = Join-Path $root 'zig-out'
$tempDir = Join-Path $root 'temp'

if ($Clean) {
    $empty = Join-Path $env:TEMP "lingofuse-zig-clean-$PID"
    New-Item -ItemType Directory -Force -Path $empty | Out-Null
    try {
        foreach ($dir in @($outDir, $tempDir)) {
            if (Test-Path -LiteralPath $dir) {
                & robocopy $empty $dir /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
                Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    } finally {
        Remove-Item -LiteralPath $empty -Recurse -Force -ErrorAction SilentlyContinue
    }
}
New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

function Resolve-Zig {
    $candidates = @()
    if ($ZigPath) { $candidates += $ZigPath }
    if ($env:LF_ZIG) { $candidates += $env:LF_ZIG }
    $cmd = Get-Command zig.exe -ErrorAction SilentlyContinue
    if ($cmd) { $candidates += $cmd.Source }
    $patterns = @(
        (Join-Path $env:SystemDrive 'zig-*\zig.exe'),
        (Join-Path $env:LOCALAPPDATA 'zig-*\zig.exe'),
        (Join-Path $env:ProgramFiles 'zig-*\zig.exe')
    )
    foreach ($pattern in $patterns) {
        $candidates += @(Get-ChildItem -Path $pattern -ErrorAction SilentlyContinue |
            Sort-Object FullName -Descending | ForEach-Object { $_.FullName })
    }
    foreach ($item in ($candidates | Select-Object -Unique)) {
        if ($item -and (Test-Path -LiteralPath $item)) { return (Resolve-Path -LiteralPath $item).Path }
    }
    throw 'zig.exe not found; set LF_ZIG or install Zig 0.17.0'
}

$zig = Resolve-Zig
$version = (& $zig version).Trim()
if ($version -notmatch '^0\.17\.') {
    throw "Zig 0.17.x is required by the vendored binding; found $version"
}

Push-Location $root
try {
    & $zig build
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $probe = Join-Path $outDir 'bin\z_agenthub_probe.exe'
    if (-not (Test-Path -LiteralPath $probe)) {
        throw 'zig-out/bin/z_agenthub_probe.exe was not produced'
    }
    & $probe --help 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "probe --help failed with exit code $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

Write-Host "Build complete with Zig $version."
Write-Host 'Probe: zig-out\bin\z_agenthub_probe.exe'
exit 0