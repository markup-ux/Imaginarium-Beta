# Bastok study for Dragon’s Dogma 2

The reference build is Steam PC build `26256634` with REFramework nightly `49c21b26`. Use a clean mod profile and a test save on stable outdoor ground.

## Install and play

1. Install [REFramework for DD2](https://github.com/praydog/REFramework-nightly/releases/tag/nightly-01441-49c21b26d50b23a333e9025743c8d45c46bb460e), [ScriptCore](https://www.nexusmods.com/dragonsdogma2/mods/30), [DD2 Method Library](https://www.nexusmods.com/dragonsdogma2/mods/1574), and the `reframework-io-extend.dll` from [Character Manager](https://www.nexusmods.com/dragonsdogma2/mods/1529).
2. Close DD2. Keep the map and soundtrack ZIPs, `Bastok-package.json`, and `install.py` from one build in the same folder. With Python 3.9 or later, run the installer against your Steam game directory. Allow free space for the downloads and the installed files. The installer verifies the files and sets the jukebox library paths to your installation.

   ```powershell
   python .\install.py 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2'
   ```

   Use `python .\install.py --verify` to check the downloaded archives without a game installation. The installer stops on conflicting files, including an existing Concept Zones installation. Use a clean profile for this build.
3. In DD2, press **Insert** and enable **Loose File Loader**, **Loose Texture Loader**, and **PAK Directory Loading** in REFramework. Restart DD2 so it can mount the archives.
4. From stable outdoor ground, open **Script Generated UI → Concept Zones → Bastok study**. Use **Return to ground** before quitting or resetting scripts.

The soundtrack archive contains the 41 original audio files. It retains the playlist metadata and the jukebox uses the live spatial speaker configuration. The captured runtime reflects the currently registered Bastok scene.

## Build from the reference installation

Run this with DD2 closed and pass a fresh output directory:

```powershell
python tools/bastok-release/build.py 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2' 'dist/Bastok-reference'
```

The reference snapshot uses the live installation's performance-tuned textures. To build with original city materials and an original animated water atlas, install NumPy in your build environment and stage a replacement overlay. The commands below run from the Imaginarium checkout.

```powershell
$game = 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2'
python tools/bastok-release/original_textures.py $game 'dist/Bastok-original-overlay'
python tools/bastok-release/build.py $game 'dist/Bastok-original' --replacement-overlay 'dist/Bastok-original-overlay'
```

The replacement tool preserves the live map's texture dimensions, formats, mip counts, and atlas timing. Its report lists the loose and packed textures it changed. Both builds copy the 41 audio files byte for byte.

The reference map ZIPs are a local snapshot. The original-material overlay replaces the traced Megascans, Paragon, and other imported texture entries. The soundtrack is cleared by its creator. The Unreal city mesh records a Final Fantasy XI Bastok Markets zone export as its source. Public redistribution of that mesh requires authorization from its rights holder. [Square Enix FFXI materials license](https://support.na.square-enix.com/rule.php?id=20&la=1&tag=authc)

An in-game pass still needs to verify entry and return, surfaces, collision, the terrace and aquarium, the peoplemover, and jukebox playback.
