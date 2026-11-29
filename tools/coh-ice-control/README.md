# Homecoming Ice Control in Dragon’s Dogma 2

This Windows tool stages City of Heroes Homecoming’s original Ice Control effects from a local client and plays them in DD2. Lua reads the original FX event, particle, and behavior records and sends timed draw and sound requests. The Direct3D 12 ReShade add-on renders geometry, particles, and decals using the original textures. XAudio2 plays the original sound cues from locally decoded PCM. DD2 handles combat and status effects.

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

The staging command builds `work/dd2-overlay/`. The extraction manifest in `work/originals/source.json` records the client build, archive members, and SHA-256 hashes. Keep `work/` local. The GitHub checkout contains the tool source and uses your local games to produce the effect and animation files.

## Try the original effects

1. Close DD2. Copy the contents of `work/dd2-overlay/` into the test installation beside `DD2.exe`. If you use a custom ReShade shader search path, make sure it includes `CoHDirectDepth.fx`.
2. Start DD2, load a save, and stand on open ground. Press **Insert** and open **Script Generated UI → CoH Ice Control — Test Build**.
3. Turn on **Enable Ice Control test casts**, **Test effects only**, and **Use original FX tests where available**. Select a power, close the overlay, and aim. The test starts after three seconds of unpaused game time.
4. Try **Block of Ice** for the original IceRoot mesh and **Ice Slick** for a ground effect. Use **Stop Ice Control effects** to clear the test. If the original FX option is unavailable, look for `[CoH Direct FX]` in `re2_framework_log.txt`. The **CoH Direct FX - mesh test** panel can draw the mesh in front of the camera with depth bypassed. Check `ReShade.log` for add-on loading, frame callbacks, scene depth, and XAudio2 errors.

## Optional original cast motions

For all nine Controller casts with their retargeted Homecoming animations, run the Motion Library’s [Homecoming preparation](../motion-library/HOMECOMING.md) first. Install Python 3.15 with NumPy and use the Motion Library’s REasy v0.8.0 checkout. Run this from `tools/coh-ice-control` with the Python environment used for your Motion Library.

```powershell
..\motion-library\.venv\Scripts\python.exe -B .\build_cast_motions.py `
  'D:\SteamLibrary\steamapps\common\Dragons Dogma 2' .\work\dd2-overlay `
  --python315 'C:\Path\To\Python315\python.exe'
```

If REasy lives outside `../motion-library/.local/reasy-v0.8.0`, supply `--reasy`. The build writes a PAK in `work/dd2-overlay/pak_mods/` and checks its motion banks by reading them back. Enable PAK mod loading in REFramework, copy the generated `pak_mods` folder into the test installation, and try the male Arisen with **Test effects only** cleared. The optional PAK covers Controller Ice Control. The separate Ice Blast entries can be tried in effects-only mode.
