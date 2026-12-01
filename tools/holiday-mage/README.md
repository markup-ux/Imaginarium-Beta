# Holiday Mage

![Holiday Mage outfit preview](preview.png)

Holiday Mage is the holiday version of BAMage for Dragon's Dogma 2. It includes the red and green surcoat, gold shoulder armor, reindeer emblem, a striped candy cane wand with a color-changing orb, and the clear-candle lantern. The release also includes the 3D Christmas lights at Sacred Arbor and the model showcase controls.

## Install

1. Install REFramework for DD2, Transmogify with its native plugin, and the DragonCore runtime. Install ScriptCore for the optional character relocation control. Use a Transmogify build that supports `settings_v4.json` and its party access helpers. Enable REFramework's **PAK Directory Loading**. [Imaginarium dependency guide](https://github.com/markup-ux/Imaginarium-Beta/blob/main/DEPENDENCIES.md)
2. Quit the game and extract the Holiday Mage ZIP. In that folder, run the installer with the path to your game.

   ```powershell
   python install.py "X:/Games/Dragons Dogma 2"
   ```

3. Start DD2. Open **REFramework → Script Generated UI → Transmogify**, enable it, and select **Holiday Mage** for the Arisen or a pawn. Equip a Mage weapon to see the candy cane wand. Install the appearance locally on each machine where you want to see it. The outfit uses the masculine armor resources from the preview.

The installer adds the preset without selecting it or overwriting a previously saved Holiday Mage preset. The outfit add-on applies its textures to the character wearing the preset. The original Transmogify settings are backed up in `settings_v4.json.before-holiday-mage.bak` on first installation.

The lantern pack replaces the standard lantern model and textures throughout the game while the pack is installed.

## Showcase

Open **Script Generated UI → Holiday Photo Lighting** and use **Stage tree lights** near the Sacred Arbor arch. **Model showcase camera** gives you orbit, zoom, and position controls. You can save the camera settings, return to the game camera, move a selected character out of the shot, and change the showcase lighting time. The outfit comparison button switches between the holiday and original colors on the same equipment.

## Build the release

Run from this folder with Python 3.10 or later. The build reads the authored BAMage texture packs, `BAMageClearCandleLantern.pak`, and `SacredArborLayeredLights.pak` in the reference installation's `pak_mods` directory. It packages the outfit textures under separate Holiday Mage resource paths. The binary packs are distributed with the ZIP and kept out of the source tree.

```powershell
python build.py "X:/Games/Dragons Dogma 2" "../../dist/Holiday-Mage.zip"
```
