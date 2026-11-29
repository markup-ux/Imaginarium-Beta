# Import effects into Dragon’s Dogma 2

Use this tool to preview effects from exported assets in DD2. It accepts transparent images, textured triangle meshes, and audio. An effect bundle describes when those assets appear, how they move and fade, and when sound plays. The renderer uses ReShade’s DD2 scene depth and plays audio through XAudio2.

## Build the renderer

Use Windows x64, Python 3.13 with Pillow 12, FFmpeg, CMake 3.20 or later, and the Visual Studio 2022 **Desktop development with C++** workload with a Windows SDK. Install [REFramework](https://github.com/praydog/REFramework) and [ReShade 6.8.0 with full add-on support](https://reshade.me/) in a DD2 test installation.

From `tools/fx-import`:

```powershell
python -m pip install 'Pillow>=12,<13'
git clone --depth 1 --branch v6.8.0 https://github.com/crosire/reshade.git work/reshade
.\Build.ps1 -ReShadeInclude .\work\reshade\include
```

## Try the example

```powershell
python .\make_example.py .\work\example
python .\stage.py .\work\example\effect.json .\work\example-overlay
```

1. Close DD2. Merge the contents of `work/renderer-overlay/` and `work/example-overlay/` into your test installation beside `DD2.exe`.
2. Start DD2 and load a save. Confirm ReShade can see the DD2 depth buffer under **Add-ons → Generic Depth**. If you use a custom shader search path, include `CoHDirectDepth.fx`.
3. Press **Insert** and open **Script Generated UI → Imported FX preview**. Select **Rising spark**, click **Preview in 3 seconds**, then close the overlay and point the camera into open space. The preview starts at the selected distance along the camera’s forward direction and stays at that world position. Use **Preview in 3 seconds without depth** to diagnose occlusion.

Both the generic importer and the Homecoming adapter use one add-on and shader. The generic preview uses its own frame and asset paths, so it can run in the same installation as the Homecoming test. Restart DD2 after changing staged assets so the add-on rereads them.

## Import from another game

Export the assets with the source game’s tools, then map its effect sequence to the [example manifest](example/effect.json). Paths are relative to the manifest. The importer stages the bundle without editing the source files. Use a new output directory on each build.

- Visual assets use `"kind": "visual"` and a `texture` path. Use RGBA PNG for transparent effects. Textures can be up to 1024 × 1024 and are encoded as BC3. Set `blend` to `alpha` or `additive`.
- For geometry, add a `mesh` path to a triangulated OBJ with UVs and positive face indices. Export with Y up, in metres, with the intended effect pivot at the origin. Each visual asset uses one texture. Split multi-material geometry into separate assets and cues.
- Sound assets use `"kind": "sound"` and a `file` path to an FFmpeg-readable audio file. The importer converts it to 16-bit stereo PCM. For each cue, set `gain` from 0 to 1 and set `loop` to repeat for the cue duration. Imported sounds follow DD2’s Master Volume and SFX Volume, with 6 dB of headroom for effects that play together. One-shot clips play to completion after triggering.
- Each cue names an `asset` and uses seconds for `at` and `duration`. Visual cues can use `billboard` (camera-facing), `ground` (horizontal at the supplied position), or `world` placement. Meshes use `world`. Set `offset`, `scale`, and RGBA `tint` with optional `end_offset`, `end_scale`, and `end_tint` values for linear interpolation. The renderer supports 64 assets and the preview supports 64 cues per effect.

For a source game with its own compiled effect format, use a game-specific adapter to extract the media and translate its event, particle, and sound timings. The manifest supports layered visuals, transforms, and timed audio. Source-specific particle simulation, shaders, skeletal bindings, and gameplay need their own adapter code. See [Homecoming Ice Control](../coh-ice-control/README.md) for the reference implementation that reads the source game’s compiled FX records.
