# Build Playlog-Setup.exe with Inno Setup. Run on Windows after Playlog.exe is present.
$ErrorActionPreference = 'Stop'
$Root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$VersionPath = Join-Path $Root 'version.json'
$Script = Join-Path $Root 'installer\Playlog.iss'
$Out = Join-Path $Root 'Playlog-Setup.exe'

if (-not (Test-Path -LiteralPath $VersionPath)) { throw "Missing $VersionPath" }
if (-not (Test-Path -LiteralPath $Script)) { throw "Missing $Script" }

$version = [string]((Get-Content -LiteralPath $VersionPath -Raw | ConvertFrom-Json).version)
if (-not $version) { throw 'version.json has no version.' }

$required = @(
    'Playlog.exe',
    'playlog.ico',
    'Start-Playlog.ps1',
    'Start-Playlog.bat',
    'Start-Playlog.vbs',
    'version.json',
    'README.md',
    'LICENSE',
    'Microsoft.Web.WebView2.Core.dll',
    'Microsoft.Web.WebView2.WinForms.dll',
    'WebView2Loader.dll',
    'src\catalog.json',
    'web\index.html',
    'legal\privacy.md'
)
foreach ($name in $required) {
    $path = Join-Path $Root $name
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing $name" }
}

$iscc = @(
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "${env:ProgramFiles}\Inno Setup 6\ISCC.exe",
    "${env:LOCALAPPDATA}\Programs\Inno Setup 6\ISCC.exe"
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1

if (-not $iscc) {
    $cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($cmd) { $iscc = $cmd.Source }
}
if (-not $iscc) { throw 'Inno Setup 6 (ISCC.exe) was not found.' }

if (Test-Path -LiteralPath $Out) { Remove-Item -LiteralPath $Out -Force }

& $iscc "/DMyAppVersion=$version" $Script
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed ($LASTEXITCODE)" }
if (-not (Test-Path -LiteralPath $Out)) { throw "Installer was not written: $Out" }

$bytes = [System.IO.File]::ReadAllBytes($Out)
if ($bytes.Length -lt 1024 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
    throw 'Playlog-Setup.exe is not a Windows executable.'
}
Write-Host "Built $Out ($($bytes.Length) bytes) for Playlog $version"
