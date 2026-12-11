# Ship Hangar for Dragon’s Dogma 2

Ship Hangar is a walkable sci-fi shipyard: hangar bays, a capital ship, and eleven smaller craft. Enter from stable outdoor ground through **Script Generated UI → Concept Zones → Ship Hangar**. Use **Return to ground** before quitting or resetting scripts.

The compiled map is too large for git. Download the hangar archives from the [Ship Hangar release](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/ship-hangar-v1.0.0). Keep the installer, the small ZIP, and both `ShipHangar.pak` parts in the same folder.

## Install and play

1. Install [REFramework for DD2](https://github.com/praydog/REFramework-nightly/releases/tag/nightly-01441-49c21b26d50b23a333e9025743c8d45c46bb460e), [ScriptCore](https://www.nexusmods.com/dragonsdogma2/mods/30), [DD2 Method Library](https://www.nexusmods.com/dragonsdogma2/mods/1574), and `reframework-io-extend.dll` from [Character Manager](https://www.nexusmods.com/dragonsdogma2/mods/1529).
2. Close DD2. Extract `Ship-Hangar-DD2-1.0.0.zip` next to `ShipHangar.pak.part1` and `ShipHangar.pak.part2`. With Python 3.9 or later:

   ```powershell
   python .\install.py --verify
   python .\install.py 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2'
   ```

   Add `--dry-run` to preview the copy. The installer joins the pak parts, writes the Concept Zones overlay, and leaves other maps in place.
3. In REFramework, enable **Loose File Loader** and **PAK Directory Loading**. Restart DD2 so the hangar archive mounts.
4. From stable outdoor ground, open **Script Generated UI → Concept Zones → Ship Hangar**.

## Rebuild from source

The Python sources in `source/` rebuild the hangar from the DD2 Scene Kit staging folder. Close DD2, then from that folder:

```powershell
$env:LANCE_PREVIEW = ''
python build_yard.py
```

That writes `pak_mods/ShipHangar.pak`, `pak_mods/ShipHangar_Floor.pak`, and the overlay JSON. Entry is `(0, 0, -11)`.

## Package a release

Run this from the Imaginarium checkout against a live install that already has Ship Hangar:

```powershell
python maps/ship-hangar/build.py 'D:\SteamLibrary\steamapps\common\Dragons Dogma 2' 'dist/Ship-Hangar'
```
