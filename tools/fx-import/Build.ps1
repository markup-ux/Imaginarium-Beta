param([Parameter(Mandatory = $true)] [string] $ReShadeInclude)

$ErrorActionPreference = "Stop"
$ReShadeInclude = (Resolve-Path -LiteralPath $ReShadeInclude).Path
$renderer = Join-Path $PSScriptRoot "../coh-ice-control/renderer"
$build = Join-Path $PSScriptRoot "work/build"
$stage = Join-Path $PSScriptRoot "work/renderer-overlay"
$shaders = Join-Path $stage "reshade-shaders/Shaders"

cmake -S $renderer -B $build -G "Visual Studio 17 2022" -A x64 "-DCOH_RESHADE_SDK=$ReShadeInclude"
if ($LASTEXITCODE -ne 0) { throw "Renderer configuration failed." }
cmake --build $build --config Release --target coh_fx_dd2_addon
if ($LASTEXITCODE -ne 0) { throw "Renderer build failed." }
New-Item -ItemType Directory -Path $shaders -Force | Out-Null
Copy-Item -LiteralPath "$build/Release/coh_fx_dd2_addon.addon64" -Destination $stage
Copy-Item -LiteralPath "$renderer/CoHDirectDepth.fx" -Destination $shaders
Write-Output "Staged the renderer and depth shader in $stage"
