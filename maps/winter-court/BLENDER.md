# Winter Court in Blender

Download `Winter-Court-Blender-5.3.zip` from the [Winter Court release](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/winter-court-v1.0.0). Extract the ZIP and open `Winter Court.blend` in Blender 5.3. The scene is self-contained. You can open it without the game, an add-on or a Python installation. Save a copy before you start editing.

## Take the camera tour

The timeline works like a contact sheet. Each frame selects one of 30 camera views. Enter a frame number in the Timeline and press **F12** to render it in Cycles. The file opens in solid shading for easier navigation. Switch to rendered shading to see the lights and reflections. Use **Numpad 0** to enter or leave camera view.

| Frame | View | Frame | View |
| ---: | --- | ---: | --- |
| 1 | Both courts in daylight | 18 | Both courts at night |
| 4 | Star Library | 20 | Holiday Avenue |
| 8 | The High Meadow | 23 | Hearth Hall |
| 10 | Dragon Landing | 24 | The Solstice Study |
| 15 | The Copper Kitchen | 26 | Fireside |

The **Start here** text inside the file lists every view. The world brightness and two sun lamps change at frame 18. Use the **Lighting** collection to adjust the 487 local fixtures and the additional sky, window and canopy lights. These are still compositions. The doors, lifts, snowfall and displays use static poses. The project includes original conifers and still images for the screens. Game scripts, game assets and creatures stay in the playable edition.

## Edit the court

- **Geometry.** The Outliner groups 697 editable mesh objects by area. One Blender unit is one metre. Each object represents a material or a component within its area. To change just one connected part, enter Edit Mode, hover over the part and press **L**. Use **P → Selection** to split it into a separate object. Turn overlays on to see selections.
- **Materials.** The 350 named materials use native Blender nodes. Materials can be shared by several objects. Make a single-user copy before changing one instance. The stone, snow, wood and fabric variations are procedural. Edit their color ramps in the Shader Editor.
- **Rugs.** The **Rugs** collection has 33 independent objects and material slots. Search for `rug_01` through `rug_33`. Object custom properties give the room, dimensions and aspect ratio. Connect an Image Texture to Base Color using the existing UV map to try your own design.
- **Artwork.** The file packs all 32 distinct PNGs byte for byte. Choose a picture in the Shader Editor and look for **Packed original**. For a transparent replacement, also connect the image's Alpha output to the shader's Alpha input. Use **File → External Data → Pack Resources** after adding new files.

## Rebuild or check a clean copy

The archive includes `SourceArt/scene.json`, individual GLBs under `SourceArt/Meshes`, original PNGs under `SourceArt/Textures`, and the generator in `blender`. Source coordinates are Y-up. A point `(x, y, z)` becomes `(x, -z, y)` in Blender. The generator keeps authored double-sided faces, custom normals and per-corner UVs.

Run the following from the extracted directory containing the blend file. Use the full Blender executable path in place of `blender` if needed. The build uses Blender's bundled Python and NumPy. It creates a new file and refuses to overwrite an existing project.

```shell
blender -b --factory-startup --python-exit-code 1 --python blender/build.py -- --source SourceArt --output Rebuilt.blend
blender -b --factory-startup Rebuilt.blend --python-exit-code 1 --python blender/check.py -- --source SourceArt
```

To verify the downloaded project directly, replace `Rebuilt.blend` in the second command with `"Winter Court.blend"`. The checker compares all 7,024,512 triangles and their UVs against the supplied meshes, checks camera and light placement, and compares packed images with their original files. Run it before making custom edits.
