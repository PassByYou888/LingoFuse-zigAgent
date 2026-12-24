param(
    [switch]$SkipBuild,
    [switch]$Clean,
    [string]$ZigPath
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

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

if (-not $SkipBuild) {
    & (Join-Path $root 'build.ps1') -Clean:$Clean -ZigPath $ZigPath
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$zig = Resolve-Zig
$version = (& $zig version).Trim()
if ($version -notmatch '^0\.17\.') {
    throw "Zig 0.17.x is required by the vendored binding; found $version"
}

Push-Location $root
try {
    & $zig build test --summary all
    if ($LASTEXITCODE -ne 0) {
        Write-Error 'Zig client self test failed'
        exit $LASTEXITCODE
    }
} finally {
    Pop-Location
}

Write-Host "Zig client self test passed with Zig $version."
exit 0