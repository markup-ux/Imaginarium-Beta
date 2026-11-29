# Homecoming powers and effects in Dragon’s Dogma 2

This is the Homecoming adapter for the [DD2 FX importer](../fx-import/README.md). Lua reads Homecoming’s original FX event, particle, and behavior records and sends timed draw and sound requests. The shared Direct3D 12 ReShade add-on renders geometry, particles, and decals using the original textures. XAudio2 plays the sound cues from locally decoded PCM at DD2’s Master and SFX volume levels, with 6 dB of headroom. DD2 handles combat and status effects.

## What works

- **Controller Ice Control is the in-game reference.** All nine powers have recorded gameplay observations. The original Block of Ice, Flash Freeze, and Glacier meshes and the Chilblain hand particles were confirmed in DD2. The broader particle and sound paths passed offline checks, including XAudio2 submission of the extracted audio. The available tests do not establish that every original cue or shader matches Homecoming in game.
- **The power catalog covers the full source client.** Homecoming build `20261017_8623` contains 26,737 power records, 7,630 sets, and 204 categories. The catalog can display the full index, including NPC and mission records, or filter to player powers or playable tests. A power appears in **Playable tests** when a DD2 handler registers its source ID.
- **Ice Blast and Mystic Flight have test handlers.** Ice Blast includes Ice Bolt, Freeze Ray, Ice Blast, and Bitter Ice Blast. Those projectile tests were checked offline. Mystic Flight has a separate Sorcery test with retargeted movement. Ice Control is the set with in-game verification across the nine power tests.

## Prepare a local build

- Use a complete Homecoming client. The reference client build is `20261017_8623`.
- Install Python 3.13, FFmpeg, CMake 3.20 or later, and the Visual Studio 2022 **Desktop development with C++** workload with a Windows SDK.
- Follow the two decoder checkout steps in the [Motion Library Homecoming guide](../motion-library/HOMECOMING.md). The FX staging process uses those same checkouts.
- Install [REFramework](https://github.com/praydog/REFramework), DragonCore 1.2.12 or later, and the _ScriptCore raycast helpers in a DD2 test installation. Use [ReShade 6.8.0 with full add-on support](https://reshade.me/) for DD2’s Direct3D 12 renderer.

From `tools/coh-ice-control`, clone the ReShade headers and build the overlay. Substitute your Homecoming assets path and Python executable as needed.

```powershell
git clone --depth 1 --branch v6.8.0 https://github.com/crosire/reshade.git work/reshade
.\Stage.ps1 -HomecomingAssets 'C:\Games\Homecoming\assets' -ReShadeInclude '.\work\reshade\include'
```

The staging command builds `work/dd2-overlay/`, including the searchable **CoH Power Catalog**. The extraction manifest in `work/originals/source.json` records the client build, archive members, and SHA-256 hashes. The catalog generator writes `reframework/data/coh-powers/powers.json` and its own source manifest under the overlay. Keep `work/` local. The GitHub checkout contains the source and uses your local clients to produce the catalog, media, and motion files.

To rebuild only the power index:

```powershell
python .\build_coh_power_catalog.py .\work\dd2-overlay\reframework\data\coh-powers `
  --homecoming-live 'C:\Games\Homecoming\assets\live'
```

## Try the original effects

1. Close DD2. Copy the contents of `work/dd2-overlay/` into the test installation beside `DD2.exe`. If you use a custom ReShade shader search path, make sure it includes `CoHDirectDepth.fx`.
2. Start DD2, load a save, and stand on open ground. Press **Insert** and open **Script Generated UI → CoH Ice Control — Test Build**.
3. Turn on **Enable Ice Control test casts**, **Test effects only**, and **Use original FX tests where available**. Select a power, close the overlay, and aim. The test starts after three seconds of unpaused game time.
4. Try **Block of Ice** for the original IceRoot mesh and **Ice Slick** for a ground effect. Use **Stop Ice Control effects** to clear the test. If the original FX option is unavailable, look for `[CoH Direct FX]` in `re2_framework_log.txt`. The **CoH Direct FX - mesh test** panel can draw the mesh in front of the camera with depth bypassed. Check `ReShade.log` for add-on loading, frame callbacks, scene depth, and XAudio2 errors.

## Optional original motions

For all nine Controller casts with their retargeted Homecoming animations, run the Motion Library’s [Homecoming preparation](../motion-library/HOMECOMING.md) first. Install Python 3.15 with NumPy and use the Motion Library’s REasy v0.8.0 checkout. Run this from `tools/coh-ice-control` with the Python environment used for your Motion Library.

```powershell
..\motion-library\.venv\Scripts\python.exe -B .\build_cast_motions.py `
  'D:\SteamLibrary\steamapps\common\Dragons Dogma 2' .\work\dd2-overlay `
  --python315 'C:\Path\To\Python315\python.exe'
```

If REasy lives outside `../motion-library/.local/reasy-v0.8.0`, supply `--reasy`. The build writes a PAK in `work/dd2-overlay/pak_mods/` and checks its motion banks by reading them back. The default is Ice Control. Repeat with `--power ice-blast` for the three casting motions used by four projectiles, or `--power mystic-flight` for the eight movement banks and the flight runner. Enable PAK mod loading in REFramework, copy the staged overlay, and use the male Arisen. For Ice Control or Ice Blast, clear **Test effects only** to use the generated motions. Mystic Flight also uses the upstream NickCore motion helper.

The [REFramework payload](../../payload/reframework/autorun/) includes the catalog UI and power registration in `ddon_reborn_coh_power_catalog.lua` and `coh_power_actions.lua`, the Ice Control and Ice Blast implementations, the Mystic Flight runner, and the source readers for FX graphs, particles, and sound cues. To add a playable power, implement a DD2 handler and register the exact source power ID with `coh_power_actions.register(id, handler)`.
