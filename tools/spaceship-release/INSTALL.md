# Spaceship for Dragon’s Dogma 2

Use the Windows Steam version of Dragon’s Dogma 2. In Steam, choose **Manage → Browse local files** to find the folder containing `DD2.exe`.

## Dependencies

Install these dependencies into the game folder before installing Spaceship. The versions below match the reference installation.

- **REFramework for DD2**, nightly build `49c21b26`. If you need REFramework, copy `prerequisites/REFramework/dinput8.dll` next to `DD2.exe`. The included loader has its MIT license alongside it. [Official reference build](https://github.com/praydog/REFramework-nightly/releases/tag/nightly-01441-49c21b26d50b23a333e9025743c8d45c46bb460e)
- **ScriptCore 1.2.07**. Install the framework so `reframework/autorun/_SharedCore/Functions.lua` is available. [ScriptCore](https://www.nexusmods.com/dragonsdogma2/mods/30)
- **DD2 Method Library 1.05**. Put `DD2MethodLibrary.dll` in `reframework/plugins/`. [DD2 Method Library](https://www.nexusmods.com/dragonsdogma2/mods/1574)
- **REFramework IO extension**. Copy `reframework-io-extend.dll` from the Character Manager 1.3.2 archive into `reframework/plugins/`. [Character Manager downloads](https://www.nexusmods.com/dragonsdogma2/mods/1529)

## Install and play

1. Close DD2 and extract the full Spaceship ZIP to a short folder path such as `D:\Spaceship`. Keep `payload/`, `files.sha256`, and `Install-Spaceship.ps1` together.
2. In the extracted folder, open the properties of `Install-Spaceship.ps1` and select **Unblock** if Windows offers that option. Open PowerShell in the folder and run the installer with your own game path. Add `-WhatIf` to verify the files and preview the install.

   ```powershell
   powershell -NoProfile -ExecutionPolicy RemoteSigned -File .\Install-Spaceship.ps1 -DD2Path 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2'
   ```

   The installer updates the Spaceship entry in an existing Concept Zones manifest and backs up replaced files under `spaceship-install-*/backup` in the game folder. The backup’s `files.json` identifies each original path. For a first-time Concept Zones install, you can also copy the `reframework`, `natives`, and `pak_mods` folders from `payload/` into the game folder manually.
3. Start DD2 and open REFramework with **Insert**. Enable **Loose File Loader** and **PAK Directory Loading**. Restart the game after enabling PAK loading so the floor archive mounts at startup.
4. From stable outdoor ground, open **Script Generated UI → Concept Zones → MyProject2 — Spaceship**. Use **Return to ground** before closing the game or resetting scripts.

## Credits

The animated portal adapts [Sci-fi portal – asset](https://sketchfab.com/3d-models/sci-fi-portal-asset-6a991ae1eb75407d8a4848e1aecc4b14) by Samuel F. Angrick-Johanns (Oneironauticus) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). This adaptation converts the model, motion and wheel textures to DD2, adds moving lights and a new pedestal finish, and uses the portal at two placements.

The public edition uses original foliage, lanterns, planter trim and rune marks. It retains the Spaceship layout, reactive water, birthstone emblems and upper-floor arena. The new leaves and surfaces respond to the existing ship lights.
