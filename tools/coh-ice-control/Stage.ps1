param(
    [Parameter(Mandatory = $true)] [string] $HomecomingAssets,
    [Parameter(Mandatory = $true)] [string] $ReShadeInclude,
    [string] $Python = "python",
    [string] $FFmpeg = "ffmpeg"
)

$ErrorActionPreference = "Stop"
$HomecomingAssets = (Resolve-Path -LiteralPath $HomecomingAssets).Path
$ReShadeInclude = (Resolve-Path -LiteralPath $ReShadeInclude).Path
$decoder = (Resolve-Path -LiteralPath "$PSScriptRoot/../motion-library/.local/coh-blender-tools").Path
$renderer = Join-Path $PSScriptRoot "renderer"
$work = Join-Path $PSScriptRoot "work"
$originals = Join-Path $work "originals"
$build = Join-Path $work "build"
$stage = Join-Path $work "dd2-overlay"
$data = Join-Path $stage "reframework/data/coh-direct-fx"
$autorun = Join-Path $stage "reframework/autorun"
$shaders = Join-Path $stage "reshade-shaders/Shaders"
$payload = Join-Path $PSScriptRoot "../../payload/reframework/autorun"

& $Python -B "$PSScriptRoot/stage_coh_direct_fx.py" $originals --homecoming-assets $HomecomingAssets
if ($LASTEXITCODE -ne 0) { throw "Homecoming asset extraction failed." }
& $Python -B "$renderer/stage_ice_geometry.py" $originals $data --decoder $decoder
if ($LASTEXITCODE -ne 0) { throw "Homecoming mesh staging failed." }
& $Python -B "$renderer/stage_ice_audio.py" $originals "$data/audio" --ffmpeg $FFmpeg
if ($LASTEXITCODE -ne 0) { throw "Homecoming audio staging failed." }
& $Python -B "$PSScriptRoot/build_coh_power_catalog.py" "$stage/reframework/data/coh-powers" --homecoming-live "$HomecomingAssets/live"
if ($LASTEXITCODE -ne 0) { throw "Homecoming power catalog export failed." }

cmake -S $renderer -B $build -G "Visual Studio 17 2022" -A x64 "-DCOH_RESHADE_SDK=$ReShadeInclude"
if ($LASTEXITCODE -ne 0) { throw "Renderer configuration failed." }
cmake --build $build --config Release --target coh_fx_dd2_addon
if ($LASTEXITCODE -ne 0) { throw "Renderer build failed." }

$runtimeAssets = Get-ChildItem -LiteralPath $originals -File |
    Where-Object { $_.Extension -in ".bin", ".texture" }
foreach ($asset in $runtimeAssets) { Copy-Item -LiteralPath $asset.FullName -Destination $data }
Copy-Item -LiteralPath "$renderer/mesh_test_live.lua" -Destination $data
Copy-Item -LiteralPath "$build/Release/coh_fx_dd2_addon.addon64" -Destination $stage
New-Item -ItemType Directory -Path $autorun, $shaders -Force | Out-Null
Copy-Item -LiteralPath "$renderer/CoHDirectDepth.fx" -Destination $shaders
$scripts = @(
    "coh_direct_fx.lua", "coh_direct_ice_root.lua", "coh_direct_particles.lua",
    "coh_direct_resources.lua", "coh_ice_blast.lua", "coh_power_actions.lua",
    "ddon_coh_direct_mesh_test.lua", "ddon_reborn_coh_ice_control.lua",
    "ddon_reborn_coh_power_catalog.lua"
)
foreach ($script in $scripts) { Copy-Item -LiteralPath "$payload/$script" -Destination $autorun }
Copy-Item -LiteralPath "$PSScriptRoot/../fx-import/runtime/dd2_fx_volume.lua" -Destination $autorun
Write-Output "Staged the DD2 overlay in $stage"
