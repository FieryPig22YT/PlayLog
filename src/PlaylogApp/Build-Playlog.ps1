# Rebuild Playlog.exe with the Playlog ApplicationIcon embedded.
# Prefer MSBuild when Visual Studio / Build Tools are installed; otherwise use csc.
$ErrorActionPreference = 'Stop'
$Root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$ProjectDir = $PSScriptRoot
$Ico = Join-Path $Root 'playlog.ico'
$Out = Join-Path $Root 'Playlog.exe'
$Program = Join-Path $ProjectDir 'Program.cs'
$AssemblyInfo = Join-Path $ProjectDir 'Properties\AssemblyInfo.cs'
$Manifest = Join-Path $ProjectDir 'app.manifest'
$Lib = Join-Path $ProjectDir 'lib'

if (-not (Test-Path $Ico)) { throw "Missing icon: $Ico" }
if (-not (Test-Path $Program)) { throw "Missing source: $Program" }

$msbuild = @(
    "${env:ProgramFiles}\Microsoft Visual Studio\2022\Community\MSBuild\Current\Bin\MSBuild.exe",
    "${env:ProgramFiles}\Microsoft Visual Studio\2022\Professional\MSBuild\Current\Bin\MSBuild.exe",
    "${env:ProgramFiles}\Microsoft Visual Studio\2022\Enterprise\MSBuild\Current\Bin\MSBuild.exe",
    "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2019\BuildTools\MSBuild\Current\Bin\MSBuild.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if ($msbuild) {
    & $msbuild (Join-Path $ProjectDir 'PlaylogApp.csproj') /nologo /v:m /p:Configuration=Release /p:Platform=x64
    if ($LASTEXITCODE -ne 0) { throw "MSBuild failed ($LASTEXITCODE)" }
    Write-Host "Built $Out with ApplicationIcon via MSBuild."
    exit 0
}

$csc = Join-Path ${env:WINDIR} 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) {
    $csc = Join-Path ${env:WINDIR} 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path $csc)) { throw 'Neither MSBuild nor csc.exe was found. Install .NET Framework 4.x targeting pack or Visual Studio Build Tools.' }

$refs = @(
    '/reference:System.dll',
    '/reference:System.Core.dll',
    '/reference:System.Drawing.dll',
    '/reference:System.Windows.Forms.dll',
    "/reference:$(Join-Path $Lib 'Microsoft.Web.WebView2.Core.dll')",
    "/reference:$(Join-Path $Lib 'Microsoft.Web.WebView2.WinForms.dll')"
)

& $csc /nologo /target:winexe /platform:x64 /optimize+ /out:$Out /win32icon:$Ico /win32manifest:$Manifest @refs $Program $AssemblyInfo
if ($LASTEXITCODE -ne 0) { throw "csc failed ($LASTEXITCODE)" }
Write-Host "Built $Out with /win32icon:$Ico"
