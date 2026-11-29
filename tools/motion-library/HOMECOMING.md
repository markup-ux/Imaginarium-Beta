# Homecoming in the Motion Library

Run the [Motion Library setup](README.md) first and finish installing the Homecoming client through its launcher. The viewer reads the client's `assets/issue24` and `assets/live` archives. Preparation and catalog classification were verified with Homecoming build `20261017_8623`. [Homecoming installation](https://forums.homecomingservers.com/getting-started/)

From the `tools/motion-library` folder, download the two decoder checkouts once. Cox Sidekick supplies Pigg Wrangler and Bin Crawler. CoH Blender Tools supplies the ANIM and GEO parsers, which run in Python without starting Blender. [AvaTar-ArTs and Cox Sidekick contributors](https://github.com/AvaTar-ArTs/cox-sidekick/tree/427322c8db7e4f9051f14f49172b8e214340065c) · [wednesdaywoe and CoH Blender Tools contributors](https://github.com/wednesdaywoe/CoH-Blender-Tools/tree/6c92f1841c57b462bc3d82273f532a62e160063e)

```powershell
git clone https://github.com/AvaTar-ArTs/cox-sidekick.git .local/cox-sidekick
git -C .local/cox-sidekick checkout --detach 427322c8db7e4f9051f14f49172b8e214340065c
git clone https://github.com/wednesdaywoe/CoH-Blender-Tools.git .local/coh-blender-tools
git -C .local/coh-blender-tools checkout --detach 6c92f1841c57b462bc3d82273f532a62e160063e
```

Run preparation with the Homecoming client folder or its `assets` folder. Replace the example path with your installation path.

```powershell
.\.venv\Scripts\python.exe -B .\tools\prepare_homecoming.py 'C:\Games\Homecoming'
```

Restart the Motion Library and open **City of Heroes**. The animation library indexes the local ANIM entries and reads player sequencer and power tables for Emotes and archetype filters. A client update can affect classification. If the viewer reports a classification warning, use the clip search or body filter to browse the animation entries that were indexed.

Choose **DD2 flight comparison** in the **Preview** menu to open the Angel Wings sequence and individual clips for Male, Female, and Huge. Male Mystic Flight uses the live sequencer's `MALE/FLOAT2` idle hover, launch, directional flight, and Translocation tracks. Select **Show Angel Wings** to compare the winged sequences with their native meshes and the DD2 retarget. [Homecoming Sorcery](https://wiki.homecomingservers.com/wiki/Sorcery)

Preparation reads the local client and writes the decoded preview bodies, wings, textures, tracks, and selected client path under `work/coh-wing-flight/` in the Motion Library. Keep that folder and the `.local` decoder checkouts on your machine. The process runs offline after the checkouts and games are installed.
