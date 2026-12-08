# The Nest for Dragon’s Dogma 2

The Nest is a mountain wildlife sanctuary built around an old gemstone mine. Climb through gardens, crystal galleries and waterfalls to the summit terraces, where adult and young griffins share four nesting sites. [See the in-game showcase and screenshots](PREVIEW.md).

## Install the DD2 map

Download `The-Nest-DD2-1.0.0.zip` from [The Nest release](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/the-nest-v1.0.0). The reference is Steam PC build `26256634` with the [Dark Arisen Expansion](https://store.steampowered.com/app/2593290/Dragons_Dogma_2_Dark_Arisen_Expansion/). Four stone surface textures resolve from the expansion’s installed `dlc/re_dlc_stm_2593290.pak`.

1. Install [REFramework for DD2](https://github.com/praydog/REFramework-nightly/releases/tag/nightly-01441-49c21b26d50b23a333e9025743c8d45c46bb460e), [ScriptCore](https://www.nexusmods.com/dragonsdogma2/mods/30), [DD2 Method Library](https://www.nexusmods.com/dragonsdogma2/mods/1574), and [DragonCore](https://www.nexusmods.com/dragonsdogma2/mods/1916). Install `reframework-io-extend.dll` from [Character Manager](https://www.nexusmods.com/dragonsdogma2/mods/1529).
2. Close DD2. Extract the ZIP to its own folder and run the installer with Python 3.9 or later. Use a clean DD2 mod profile if a different Concept Zones loader is installed. The installer checks the existing loader and files before writing.

   ```powershell
   python .\install.py --verify
   python .\install.py 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2'
   ```

   Add `--dry-run` to preview installation against a particular folder.
3. In REFramework, enable **Loose File Loader**, **Loose Texture Loader**, and **PAK Directory Loading**. Restart DD2 to mount the archive.
4. From stable outdoor ground, open **Script Generated UI → Concept Zones → The Nest**. Use **Return to ground** before quitting or resetting scripts.

The ZIP contains the map’s geometry, collision, layouts, native resources and runtime. DD2 provides stock materials, foliage and wildlife resources at runtime. The build copies installed map assets byte for byte and compresses the ZIP losslessly. The installer verifies the manifest and every payload file.

## Edit in Unreal

See [the Unreal project guide](UNREAL.md) for the editable level, source geometry and editing workflow.

## Build a new DD2 ZIP

Use a local reference installation with the current map already installed. Run this from the Imaginarium checkout with a fresh output directory.

```powershell
python maps/the-nest/build.py 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2' 'dist/The-Nest'
```
