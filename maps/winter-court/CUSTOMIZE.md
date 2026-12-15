# Customize Winter Court

The [Creator Kit](https://github.com/markup-ux/Imaginarium-Beta/releases/download/winter-court-v1.0.0/Winter-Court-Creator-Kit-1.0.0.zip) makes a separate, installable DD2 map with your paintings, animated displays or lighting. For furniture, rugs and architecture, use the Blender or Unreal project from the [same release](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/winter-court-v1.0.0). The editor projects are independent scenes. Saving a level does not update DD2 meshes or collision.

## Try a lighting change

Download the [DD2 mod](https://github.com/markup-ux/Imaginarium-Beta/releases/download/winter-court-v1.0.0/Winter-Court-DD2-1.0.0.zip) too. Extract it into `WinterCourt` beside the extracted `Creator` folder. Use Python 3.10 or newer. From inside `Creator`, run the following in PowerShell.

```powershell
python -m pip install "Pillow>=10"
python customize.py ..\WinterCourt source\example ..\BlueIris
python ..\BlueIris\install.py --verify
```

This example turns the two Golden Iris lights in the Star Library blue. Preview and install your new copy in a clean mod profile following the [installation guide](https://github.com/markup-ux/Imaginarium-Beta/blob/main/maps/winter-court/INSTALL.md). The installer stops on conflicting local edits. Keep the original package and your source files.

For your own edit, make an empty `Edits` folder and add only the changes you want. Pass its path and a fresh output folder to the same command.

```powershell
python customize.py ..\WinterCourt Edits ..\MyWinterCourt
```

The tool checks the original package, builds a copy in a temporary directory, verifies each changed texture against its full-resolution pixels, and updates the copy’s checksums. Allow about 1.5 GB for a copy with the standard assets, plus any additional space required by your replacements.

## Hang a painting

1. Open the [gallery index](source/gallery.csv) to find a frame, its dimensions and its object name. The 12 dragon pictures and 18 music covers are in `Sources` in the Creator Kit.
2. Export your replacement into `Edits` with the matching name, for example `cover04.png`. Keep the same proportions to avoid stretching. The gallery arches clip the upper corners.
3. Use 8-bit RGB or RGBA PNG in sRGB. Untagged PNGs are treated as sRGB. The guest picture, `art_guest.png`, uses straight alpha for cutouts. The other frames have solid substrates.

No source file is overwritten. The packer stores the full dimensions in an uncompressed sRGB texture and adds mip levels. RGB gets opaque alpha padding. The separate linear guest mask receives the original alpha channel. The packer rejects unsupported color profiles, channel formats, precision and images larger than 16,384 pixels on either axis. It never reduces an unsupported source.

## Change a screensaver

Copy `Sources/study_l_panel` (Star Library) or `Sources/study_h_panel` (Hearth Hall) to `Edits`. Replace frames in that copy. Keep all 72 files, named `001.png` through `072.png`. Each frame is a 1440 × 540 RGBA8 sRGB PNG. The loop plays at 24 fps and also feeds the matching terrace displays. Each frame is kept at native resolution with four extra border pixels on every side to prevent seams.

## Tune lights and rugs

- [Light index](source/lights.csv) gives the location, RGB, intensity and range of every fixture group. Use the one-based ID as a string key in [lights.json](source/example/lights.json). You can change any subset of `color` (three values from 0 to 1), `intensity` (0 to 100), or `range_m` (greater than 0, up to 100 metres).
- [Rug index](source/rugs.csv) lists all 33 pieces. In an editor, search for `rug_01` through `rug_33` and replace the corresponding material. These are independent in the editor projects. The DD2 release uses a shared native carpet material.
- Coordinates in both indexes are Y-up metres, with positive Z toward the entrance. Unreal uses centimetres. Blender uses Z as its vertical axis.

The artwork remains the property of its respective creators. The music gallery features [Mark Wilson’s collection](https://www.artstation.com/artwork/dy3qnx). Check permissions before redistributing artwork in your own edition.
