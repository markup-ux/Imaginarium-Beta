# Import your Unreal level into Dragon’s Dogma 2

This toolchain exports a level from an editable Unreal project and builds a walkable DD2 preview. It carries over static meshes, placement and scale, exported base-color textures, and triangle collision. The output uses the same Concept Zones menu as the Imaginarium Main map.

## Requirements

- Windows with Unreal Editor and an editable project containing assets you have permission to convert. Enable the Python Editor Script Plugin, Editor Scripting Utilities, and glTF Exporter. Enable Geometry Script if the level contains dynamic mesh actors. The original workflow used Unreal 5.8. [Unreal Python documentation](https://dev.epicgames.com/documentation/en-us/unreal-engine/scripting-the-unreal-editor-using-python) · [Unreal glTF documentation](https://dev.epicgames.com/documentation/en-us/unreal-engine/gltf-file-format-support-in-unreal-engine)
- PowerShell 7, Python 3.10 or later, Lua 5.4, and the .NET 10 SDK. PowerShell runs the native floor builder. Lua checks the entry coordinates against the compiled floor. [.NET SDK downloads](https://dotnet.microsoft.com/download/dotnet/10.0)
- A separate checkout of REE-Content-Editor with its submodules. The compiler was built against revision `1c3d34074106c00dac73019e68c30326c35ce007`. [REE-Content-Editor](https://github.com/kagenocookie/REE-Content-Editor)
- A compatible stock DD2 material template from your test installation. Supply a `.mdf2.51` with `BaseDielectricMap1` and `NormalRoughnessMap1` on the first material. The reference uses the stock `13_TextureBlend2_VFX_000_00` standard shader. [REE-Content-Editor](https://github.com/kagenocookie/REE-Content-Editor)
- A separate Steam test account and DD2 save, with REFramework, SharedCore, DD2 Method Library, and the REFramework IO extension installed. These provide the loader, collision queries, floor prefab binding, and access to the loose collision file. [Imaginarium dependencies](../../DEPENDENCIES.md) · [REFramework profile](../../REFRAMEWORK.md)

## Export and build

Run the commands from the Imaginarium Beta checkout in PowerShell 7. Replace the paths and Unreal package name. Use a copy of your Unreal project for the export. Dynamic mesh conversion creates temporary objects in the open project.

```powershell
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$kit = (Resolve-Path 'tools/unreal-conversion').Path
$work = Join-Path (Get-Location).Path '.local/original-court'
$ree = Join-Path $work 'REE-Content-Editor'
$unreal = 'C:/Unreal/UE_5.8/Engine/Binaries/Win64/UnrealEditor-Cmd.exe'
$project = 'C:/Projects/OriginalCourt-Copy/OriginalCourt.uproject'
$template = 'C:/LocalAssets/stock-dd2-material.mdf2.51'
$level = '/Game/Maps/OriginalCourt'
$mapId = 'original_court'

New-Item -ItemType Directory -Force -Path $work | Out-Null
git clone https://github.com/kagenocookie/REE-Content-Editor.git $ree
git -C $ree checkout 1c3d34074106c00dac73019e68c30326c35ce007
git -C $ree submodule update --init --recursive
dotnet publish "$kit/compiler/ConceptCompiler.csproj" -c Release -f net10.0-windows `
  "-p:REEContentEditorRoot=$ree" -o "$work/compiler"

$env:DD2_CONCEPT_LEVELS = $level
$env:DD2_CONCEPT_EXPORT_DIR = "$work/export"
$env:DD2_CONCEPT_EXPORT_GEOMETRY = '1'
$env:DD2_CONCEPT_BAKE_MATERIALS = '1'
& $unreal $project -run=pythonscript "-script=$kit/inspect_unreal.py" `
  -AllowCommandletRendering -unattended -nop4

python "$kit/prepare_glb.py" "$work/export/OriginalCourt.glb" "$work/export/inventory.json" `
  "$work/subsets" --level $level --map-id $mapId
dotnet "$work/compiler/ConceptCompiler.dll" "$work/subsets/$mapId.glb" `
  "$work/subsets/$mapId-collision.glb" $template "$work/build/$mapId"
& "$kit/build_native_collision.ps1" -Build "$work/build" -MapId $mapId `
  -CompilerDirectory "$work/compiler"
```

The exported GLB filename comes from the level’s package name. Check `inventory.json` for the exact name and any actor export errors. Collision uses actors with Unreal query-and-physics collision enabled. If a walkable mesh is absent from the collision subset, check its Unreal collision settings. For a project that identifies its walkable surfaces by name, `prepare_glb.py --infer-surfaces` also selects floor, ground, road, landscape, terrain, bridge, stair, and wall names.

## Stage and test a preview

Pick an unobstructed entry in compiled DD2 map coordinates, in metres. The coordinates below are examples. The installer checks the centre and four nearby points, resolves the exact floor height, then writes an overlay to a new directory.

```powershell
python "$kit/install_preview.py" "$work/build" "$work/preview-overlay" --map-id $mapId `
  --entry 'Original Court' 0 0 0
```

Repeat `--entry` to add more destinations. To keep existing Concept Zones menu entries, pass `--base-manifest` with the target test installation’s `reframework/data/concept_zones/manifest.json`. Use a fresh output directory for each build.

Close DD2 and copy the staged overlay into the isolated test installation. Start DD2, stand on stable outdoor ground, then open **REFramework → Script Generated UI → Concept Zones → Original Court**. Use **Return to ground** before quitting or resetting scripts. The installer only writes the overlay. DD2’s normal autosave remains active in game.

The map tools handle the environment preview. Unreal Blueprints, AI, navigation, material graphs, skeletal actors, and painted foliage require separate conversion or DD2 integration. Material effects and lighting need in-game comparison. A synthetic floor passed the offline GLB-to-overlay build, including prefab and archive checks and collision entry validation.
