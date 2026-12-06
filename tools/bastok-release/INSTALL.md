# Bastok study for Dragon’s Dogma 2

The reference build is Steam PC build `26256634` with REFramework nightly `49c21b26`. Use a clean mod profile and a test save on stable outdoor ground.

## Install and play

1. Install [REFramework for DD2](https://github.com/praydog/REFramework-nightly/releases/tag/nightly-01441-49c21b26d50b23a333e9025743c8d45c46bb460e), [ScriptCore](https://www.nexusmods.com/dragonsdogma2/mods/30), [DD2 Method Library](https://www.nexusmods.com/dragonsdogma2/mods/1574), and the `reframework-io-extend.dll` from [Character Manager](https://www.nexusmods.com/dragonsdogma2/mods/1529).
2. Close DD2. Keep the map and soundtrack ZIPs, `Bastok-package.json`, and `install.py` from one build in the same folder. With Python 3.9 or later, run the installer against your Steam game directory. Allow extra free space for temporary files when installing the full-resolution archives. The installer verifies the files, rejoins split PAKs, and sets the jukebox library paths to your installation.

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

The tool snapshots compiled PAKs, loose and streaming resources, the Bastok manifest and runtime, and the jukebox as installed. This reference installation currently has the texture trial's lighter PAKs active. Build the full-resolution edition from the preserved original PAKs with:

```powershell
python tools/bastok-release/build.py 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2' 'dist/Bastok-full-resolution' --texture-source '../DD2SceneKit/Bastok Texture Trial/full/pak_mods'
```

The optional directory supplies the eight original full-resolution PAKs. Both builds copy audio files and compiled textures byte for byte. Oversized PAKs span ZIPs and are restored to their original bytes during installation.

The map ZIPs are a local release candidate. The live material inventory references Megascans and Paragon assets. Confirm that the specific imported assets are licensed for redistribution in a DD2 mod before uploading those ZIPs. The soundtrack is cleared by its creator. A clean in-game pass still needs to verify entry and return, surfaces, collision, the terrace and aquarium, the peoplemover, and jukebox playback.
