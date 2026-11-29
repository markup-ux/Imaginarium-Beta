# Imaginarium Beta

Imaginarium Beta is a Dragon’s Dogma 2 mod project. This source snapshot contains the Main map runtime, custom gameplay scripts, and the settings that accompany them.

## Test setup

Use a separate Steam test account with access to DD2 and a fresh save. Keep your regular Steam account and its saves outside the test session. The scripts run inside DD2, where vanilla autosave remains active. Concept Zones moves the player to a world-space location. Use **Return to ground** before quitting, unloading the mod, or resetting REFramework scripts.

Keep `payload/` in this checkout until you have installed compatible versions of [REFramework](https://github.com/praydog/REFramework) and the dependencies listed in [DEPENDENCIES.md](DEPENDENCIES.md) on the test setup. Cloning this repository leaves DD2 and its saves untouched. The verification command reads the test installation and prints missing or different dependencies.

```powershell
python verify_assets.py "X:/Games/Dragons Dogma 2"
```

Once the required dependencies are in place, the directories under `payload/` mirror the DD2 game directory. Enable the Main map and gameplay scripts only in the isolated test setup. With the map payload and patched runtime installed, select **REFramework → Script Generated UI → Concept Zones → Main** from stable ground.

## Assets and scope

The binary map, floor, motion, and effect dependencies are listed separately. Use copies you have permission to use. The Main map uses a dedicated floor archive that contains only Main collision resources. The public source snapshot excludes GB Map, save files, session logs, and recovery coordinates.

The verifier checks the expected file names and sizes for this snapshot. Gameplay, conversion fidelity, and autosave behavior on a fresh test account require in-game validation.
