# Winter Court in Unreal Engine 5.8

Download **Winter-Court-Unreal-UE5.8.zip** from the [Winter Court release](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/winter-court-v1.0.0). Extract the whole archive into a writable directory with a short path. Open **WinterCourt/WinterCourt.uproject** in Unreal Engine 5.8. The project opens **/Game/WinterCourt/Maps/WinterCourt**. The first launch builds shaders and local derived data.

## Explore the court

- In the Outliner, expand **Cameras** and pilot **01 Winter Court** to see both castles. The 30 named camera actors use ultrawide framing. The names describe the tour viewpoints. Lighting is a single editable setup.
- Expand **Architecture** to find the Star Library, Hearth Hall, terraces, dragon landing, grounds and snowy groves. Each actor holds one material or detail group in a shared coordinate system. Select a group of actors together when repositioning an entire room. The 404 pines are grouped by grove and surface. Each numbered rug has its own actor.
- Open **Lighting** to adjust the sky, low winter sun and lamps by area. Select a mesh actor and open its material override in the Details panel to change tint, roughness, metal, glow or glass opacity. The four parent graphs live under **Content/WinterCourt/Materials/Masters**.
- The gallery uses the supplied PNGs. Find the editable textures under **Content/WinterCourt/Artwork** and the original files in **SourceArt/Textures**. The import uses full dimensions, sRGB and uncompressed RGBA. The PNGs retain their original channels and profiles.

This is an editable environment. The native Unreal materials and original foliage give it a separate lighting and surface treatment. Game-specific scripts, creatures, interactive lifts, automatic doors, wind and display animations belong to the DD2 edition. Unreal uses static placements, mesh collision and a Player Start at the promenade.

## Rebuild or verify

The archive includes the native project and its source art. The repository's **unreal/WinterCourt** directory contains the descriptor, configuration and scripts. For a new build, copy those files and the release's entire **SourceArt** folder into a fresh project directory with an empty **Content** folder. Close the editor before building.

From the Unreal project directory, run the following in PowerShell, substituting your engine path.

```powershell
.\Scripts\Rebuild.ps1 -UnrealEditorCmd 'C:\UE_5.8\Engine\Binaries\Win64\UnrealEditor-Cmd.exe'
```

Use **-VerifyOnly** on the extracted release to reopen the saved map headlessly and compare it against the scene manifest. The checks cover the GLB bounds and triangle counts, precision flags, assigned materials, texture dimensions and format, lights and cameras. For everyday edits, duplicate the level and save your changes directly in the editor.
