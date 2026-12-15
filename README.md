# Imaginarium Beta

Imaginarium Beta is a Dragon’s Dogma 2 mod project for the Steam PC edition. It includes playable map projects, Scholar and current Skill Maker loadouts, original gameplay scripts, and portable settings. The dependency inventory records the scripts, native plugins, and asset packs used in the reference installation.

## Maps

- **Winter Court.** Explore two furnished castles, a music gallery and a dragon landing court. Customize the artwork, animated displays and lighting. [Preview and downloads](maps/winter-court/README.md) · [DD2 installation](maps/winter-court/INSTALL.md) · [Unreal](maps/winter-court/UNREAL.md) · [Blender](maps/winter-court/BLENDER.md) · [Creator Kit](maps/winter-court/CUSTOMIZE.md)
- **Ship Hangar.** Walk the sci-fi yards and board the ships. Edit every surface texture in the Unreal project. [DD2 installation guide](maps/ship-hangar/INSTALL.md) · [Unreal project](maps/ship-hangar/UNREAL.md)
- **The Nest.** Ascend through gemstone galleries and mountain gardens to waterfalls, summit terraces, and griffin nurseries. [In-game preview](maps/the-nest/PREVIEW.md) · [DD2 installation guide](maps/the-nest/INSTALL.md) · [Editable Unreal project](maps/the-nest/UNREAL.md) · [Downloads](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/the-nest-v1.0.0)
- **Bastok.** Explore the terrace, aquarium, and streets in the local Bastok study. The current build includes the 41-track jukebox. The public map download is pending permission for the imported city mesh. [Bastok map guide](maps/bastok/INSTALL.md)
- **Spaceship.** Explore the ship’s decks, upper-floor arena, and reactive water. Enter through **Script Generated UI → Concept Zones → MyProject2 — Spaceship**. [Spaceship map guide](maps/spaceship/INSTALL.md) · [Windows download](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/spaceship-v1.0.0)
- **Main.** Enter through **Script Generated UI → Concept Zones → Main** from stable outdoor ground. Use **Return to ground** when leaving.

## Find your way around

- **Scholar spells and controls.** Press **Insert** and open **Script Generated UI → Skill Maker → Skillsets**. Choose **Scholar** for the saved spellbook or **Imaginarium Current** for the reference loadout. Enable the adjacent controls **Load** checkbox before loading the skillset. See the [Scholar guide](SCHOLAR.md) for spell bindings and dependencies.
- **Holiday Mage.** Wear the holiday BAMage outfit, candy cane wand, and clear-candle lantern, then visit Sacred Arbor for the 3D Christmas lights and showcase camera. [Download Holiday Mage](https://github.com/markup-ux/Imaginarium-Beta/releases/tag/holiday-mage-v1.0.1) · [Outfit preview and setup](tools/holiday-mage/README.md)
- **FX import.** Bring exported meshes, textures, and sound from another game into DD2. Homecoming’s Ice Control is the reference implementation tested in game. [General FX importer](tools/fx-import/README.md) · [Homecoming adapter and power catalog](tools/coh-ice-control/README.md)
- **Other mods.** The [REFramework guide](REFRAMEWORK.md) lists the installed scripts, menu labels, plugin roles, and creator credits. The [reference profile](reframework-profile.json) records the installed files and checksums.
- **Twinned Keys.** Reset Scripts grants zero keys by default. The **Twinned Keys** panel has a button for explicitly granting two to the current test character.

## Build maps and browse animations

- **Unreal conversion tools.** Export an editable Unreal level, compile DD2 meshes and materials, build a native floor archive, and stage a verified test overlay. [Unreal-to-DD2 guide](tools/unreal-conversion/README.md)
- **Imaginarium Motion Library.** Build the Windows app and browse the DDON, DD2, Final Fantasy XI, Homecoming, and Bless Online catalogs from your local installations. Preview motions side by side and export supported DDON clips for DD2 playback tests. [Motion Library setup and controls](tools/motion-library/README.md)

## Test setup

Use a separate Steam test account with access to DD2 and a fresh save. Keep your regular Steam account and its saves outside the test session. The scripts run inside DD2, where vanilla autosave remains active. Concept Zones moves the player to a world-space location. Use **Return to ground** before quitting, unloading the mod, or resetting REFramework scripts.

Keep `payload/` in this checkout until you have installed compatible versions of [REFramework](https://github.com/praydog/REFramework) and the dependencies listed in [DEPENDENCIES.md](DEPENDENCIES.md) on the test setup. Cloning this repository leaves DD2 and its saves untouched. The verification command reads the test installation and prints missing or different dependencies.

```powershell
python verify_assets.py "X:/Games/Dragons Dogma 2"
```

Add `--profile` to compare the remaining installed Lua libraries and native plugins against the reference fingerprints.

Once the required dependencies are in place, the directories under `payload/` mirror the DD2 game directory. Apply that overlay only to the isolated test setup. Load the custom skillset from Skill Maker in game. VSB is a separate menu for the Gravity Magic and Rimefist packs.

## Assets and scope

Install third-party mods and plugins from their original distributions. The binary map, floor, motion, and effect dependencies are listed separately. The Main map uses a dedicated floor archive that contains only Main collision resources. The public source snapshot excludes GB Map, save files, VSB per-save state, character exports, session logs, and recovery coordinates.

The verifier checks the expected file names and sizes for this snapshot. Gameplay, conversion fidelity, and autosave behavior on a fresh test account require in-game validation. The reference install uses Skill Maker 1.27. Match that runtime through an authorized release or patch before expecting the same casts and hotkeys.
