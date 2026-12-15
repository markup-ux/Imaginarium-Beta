# Winter Court for Dragon’s Dogma 2

Visit the Star Library and Hearth Hall, follow the gallery to the high terraces, and look for the lit pines after dark. The release includes the residences, landing court, lifts, lights, fire, artwork and animated displays.

## Before you install

Use the Steam version of DD2 on Windows with the Dark Arisen Expansion. The reference build is `26256634`. The game supplies the original tree models and surface textures from its installed archives.

Install Python 3.9 or later and the following dependencies from their publishers.

- [REFramework for DD2](https://github.com/praydog/REFramework-nightly/releases/tag/nightly-01441-49c21b26d50b23a333e9025743c8d45c46bb460e)
- [ScriptCore](https://www.nexusmods.com/dragonsdogma2/mods/30) for SharedCore
- [DD2 Method Library](https://www.nexusmods.com/dragonsdogma2/mods/1574)
- [DragonCore](https://www.nexusmods.com/dragonsdogma2/mods/1916)
- `reframework-io-extend.dll` from [Character Manager](https://www.nexusmods.com/dragonsdogma2/mods/1529)

## Install

1. Close DD2. Extract `Winter-Court-DD2-1.0.0.zip` to a short path outside the game folder. Keep the installer, guide, checksums and `payload` together.
2. Open PowerShell in the extracted folder. Set `$game` to the folder containing `DD2.exe`. Verify the download and preview the changes.

   ```powershell
   $game = Read-Host "Path to your DD2 game folder"
   python .\install.py --verify
   python .\install.py --dry-run $game
   ```

3. Review the plan. Run the installer to apply it.

   ```powershell
   python .\install.py $game
   ```

4. Start the game, open REFramework with **Insert**, and enable **Loose File Loader** and **Loose Texture Loader**. Restart DD2 after changing these options.
5. Stand on level ground outdoors. Open **Script Generated UI → Concept Zones → Winter Court**. Allow the trees and lights to finish loading.

Doors open as you approach. Walk onto the stone lift disk and press **F** or **Interact**. On the middle floor, stand left to descend or right to ascend. Select **Return to ground** before quitting, loading a save or resetting scripts.

## Other maps and removal

The installer preserves the main Concept Zones manifest and uses a separate Winter Court entry. It creates the shared runtime on a clean profile. It can upgrade the known loader shipped with The Nest 1.0.0 and replace the reference edition’s old strand bindings. It saves previous files in the backup folder it prints. A conflicting local edit stops installation before any change. Use a separate mod profile if you need to keep incompatible editions.

To hide this map, close DD2 and move `reframework/data/concept_zones/winter_court_manifest.json` out of the game folder. Keep the shared loader, `ConceptZones` and `FoliageStudio` modules in place for other maps. For a complete rollback, restore a pre-install profile or remove only files listed as new in the dry run and restore the printed backup to the game folder.

## Build from a reference installation

The builder uses the local DD2 Scene Kit Breeze inventory and checks all map source files. It packages the 33 original art and display textures byte for byte, and creates a separate full-resolution 64 × 64 linear RGBA8 lamp mask with all seven mip levels. This removes the previous dependency on the Sacred Arbor lighting pack.

Run from the Imaginarium Beta checkout with Python 3.9 or later and Lua 5.4 on PATH. Use a fresh output folder.

```powershell
$game = Read-Host "Path to the reference DD2 installation"
python maps/winter-court/build.py $game dist/Winter-Court
```

The ZIP and its SHA-256 file are written together. The package contains the map and its Lua runtime. It leaves the game archives, external plug-ins, save data, recordings and local settings out of the download.
