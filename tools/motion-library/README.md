# Imaginarium Motion Library

A Windows desktop and browser viewer for comparing installed game animations with Dragon’s Dogma 2. Animated previews open with solid model colors and joints visible. The desktop saves the active session during use and on close, then restores the selected motion, outfit, camera, and paused frame at launch.

## Build and open the app

Use Windows x64, the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0), the [.NET 8 Desktop Runtime](https://dotnet.microsoft.com/download/dotnet/8.0), [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/), and Python 3.13 x64. Install Python 3.15 x64 for the full DD2 clip catalog and DD2 motion exports. Supply your local DDON client folder containing `nativePC/rom` and your DD2 folder containing `DD2.exe`.

Keep the checkout outside the game installation folders. Open PowerShell in `tools/motion-library` and substitute your installation paths.

```powershell
pwsh -NoProfile -File .\Setup.ps1 `
  -Ddon 'C:\Games\DDON' `
  -Dd2 'C:\Games\Dragons Dogma 2' `
  -Python 'C:\Python313\python.exe' `
  -NativePython 'C:\Python315\python.exe'
```

Setup fetches the published dependencies, creates local Python environments, and builds **`work/desktop/Imaginarium Motion Library.exe`**. Open that executable. The first launch indexes the local DDON archives and reuses the index on future launches. Native DD2 indexing begins when you open **All DD2 animation clips**. The progress text shows how many resource banks have been scanned.

For a browser session, add `-BrowserOnly` to setup and run the command below. Open [the local viewer](http://127.0.0.1:8765). The desktop session recovery feature uses the desktop profile.

```powershell
.\.venv\Scripts\python.exe -B .\viewer_library.py `
  --ddon 'C:\Games\DDON' --dd2 'C:\Games\Dragons Dogma 2' `
  --skilltool .\work\skilltool\skilltool.exe `
  --revil .\.local\revil-2.10.201\revil_toolset.exe `
  --python315 .\.local\native-python\Scripts\python.exe
```

## Browse the animation catalogs

- **Dragon’s Dogma Online.** Open **Animations**, choose **DDON** and **Animations**, and search by vocation, name, or archive. Pick an archive member and clip to compare the source with the DD2 retarget. Add clips under **Clip sequence** to play them together.
- **Dragon’s Dogma 2.** Choose **All DD2 animation clips** from the catalog selector. Filter by character bank, vocation, and availability. Open a supported clip for a preview. The catalog also identifies entries such as motion trees that the viewer cannot play directly.
- **Final Fantasy XI.** Configure the local files below. Open **FFXI**, choose a race, and browse weapon skills, actions, and casting families. Select a motion and choose a clip or **Complete motion** when multiple tracks form one move. The **Fast Blade** button opens the Hume Male proof from local DATs. Equipment previews can use installed FFXI and DD2 pieces.
- **City of Heroes Homecoming.** Prepare the local archive and flight sources, then open **City of Heroes**. Browse animations by body, archetype, or emote. The flight view offers the prepared Angel Wings and Mystic Flight sequences. [Homecoming setup](HOMECOMING.md)
- **Bless Online.** Configure the local packages and UE Viewer below. Open **Bless Online** and filter by race, class, body, and motion type. Select a result to build its source preview and available DD2 comparison.

The catalogs enumerate supported clips from the installed sources. Available entries and appearance depend on the game build, archives, and decoders you supply. The viewer reads game files and writes extracted resources, indexes, host settings, and session data under its own `work/` directory. Use local sources you have permission to use. Keep `work/` and `.local/` outside any redistributed copy.

### Configure Final Fantasy XI

Create `work/motion-preview/ffxi-settings.json` in the Motion Library folder. Use the FFXI directory containing `FFXiMain.dll`, the AltanaViewer **List** directory, and the XI Tools `xi.exe` that exports glTF. The `viewer` entry is optional and enables the separate XI Model Viewer launch button. Restart the library after configuring a source.

```json
{
  "game": "C:/Games/FINAL FANTASY XI",
  "catalog": "C:/Tools/AltanaViewer/List",
  "converter": "C:/Tools/XI Tools/xi.exe",
  "viewer": "C:/Tools/XI Model Viewer/XI Model Viewer.exe"
}
```

For the same community action tags used in the reference viewer, place `sql/abilities.sql` and `data/weapon_skills.yaml` from the pinned LandSandBoat revision below in `work/motion-preview/` as `ffxi-abilities.sql` and `ffxi-weapon-skills.yaml`. The tags add job and weapon filters to the local DAT catalog. [AltanaViewer](https://github.com/voliathon/AltanaViewer) · [XI Tools](https://github.com/vekien/xi-tools) · [XI Model Viewer](https://github.com/vekien/xi-model-viewer) · [LandSandBoat metadata](https://github.com/LandSandBoat/server/tree/7a08fe4e7a3709fcb2a0af49953aa374c04abac6)

For **World preview**, export an enhanced Hume Male body replacement from the equipment panel. Save the generated ZIP under `work/ffxi-equipment/` and create `world-preview-package.json` in that folder containing `{"package":"the-exported-filename.zip"}`. The world preview compares both outfits on DD2’s native idle, walk, and run with the included outdoor lighting.

### Configure Bless Online

Create `work/bless-online-probe/source-settings.json` with the install directory that contains `BLGame/CookedContent` and the path to UE Viewer’s 64-bit executable. The reference preview used Steam build `3910747`, UE3 package version `864`, and licensee version `9`. [UE Viewer by Konstantin Nosov](https://github.com/gildor2/UEViewer)

The first visit to the Bless Online tab scans the installed packages and can take several minutes. The library reuses that index on subsequent visits.

```json
{
  "game": "C:/Games/Bless Online",
  "decoder": "C:/Tools/UE Viewer/umodel_64.exe"
}
```

## Preview and test a DD2 export

Use **View** to show models, joints, or both. Enable **Textures** for the assigned materials. Drag to orbit, Shift-drag to pan, or use the zoom slider. Use the timeline to inspect a frame. The **Effects** tab previews supported resources and can attach a selected effect to the current motion.

1. Choose a supported DDON player clip up to 30 seconds and click **Export selected clip for DD2**. The ZIP contains one local playback package and its instructions. The target is the standard male DD2 player rig.
2. On an isolated DD2 test installation, install [REFramework with PAK loading](https://github.com/praydog/REFramework) and [_NickCore](https://www.nexusmods.com/dragonsdogma2/mods/1311). With DD2 closed, apply the ZIP’s `pak_mods` and `reframework` overlay.
3. Load a test save and stand idle. Press **Insert**, open **Imaginarium Motion Library**, then choose **Play exported clip in 3 seconds** and close the overlay. Playback is a manual motion test. Skill binding, damage, and combat effects require their own implementation.
4. Close DD2 and remove `pak_mods/DDON_Reborn_Library_Preview.pak` and `reframework/autorun/ddon_reborn_library_preview.lua` to remove the test.

## Credits

- DDON archive extraction uses the [Arrowgene DDON client library](https://github.com/markup-ux/casual-dogma/tree/99e6aa391d3eddc24b592358a5133d3e923b39ee/Server/Arrowgene.Ddon.Client) and [Revil Toolset](https://github.com/PredatorCZ/RevilLib/releases/tag/nightly). DD2 motion metadata and codec support use [REasy v0.8.0](https://github.com/seifhassine/REasy/tree/v0.8.0).
- DD2 format references include [RE-Engine-Lib](https://github.com/kagenocookie/RE-Engine-Lib), [ree-pak-rs](https://github.com/eigeen/ree-pak-rs), and [dd2-mcp](https://github.com/holypolarpanda7/dd2-mcp). Setup obtains dependencies from their published sources and their licenses apply to those packages.
- Outdoor lighting uses [Drackenstein Quarry](https://polyhaven.com/a/drackenstein_quarry) by Andreas Mischok and [Quarry Cloudy](https://polyhaven.com/a/quarry_cloudy) by Dimitrios Savva and Jarod Guest, distributed under [Poly Haven’s CC0 terms](https://polyhaven.com/license). The material-detail swatches are original procedural and generated preview assets.
- Dragon’s Dogma belongs to Capcom, Final Fantasy XI to Square Enix, City of Heroes to NCSOFT, and Bless Online to its rights holders. Imaginarium Motion Library is a community tool.
