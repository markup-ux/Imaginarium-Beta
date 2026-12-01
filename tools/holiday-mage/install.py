"""Install Holiday Mage and the Sacred Arbor showcase into a DD2 folder."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import tempfile

HERE = Path(__file__).resolve().parent
PRESET = "Holiday Mage"
SETTINGS = Path("reframework/data/Transmogify/settings_v4.json")
SOURCE = Path("reframework/data/Transmogify/holiday_mage_preset.json")
PACKS = ("HolidayMage.pak", "SacredArborLayeredLights.pak", "BAMageClearCandleLantern.pak")
SECTIONS = ("sets", "setArmorColors", "setEmpty", "setEyes", "setGlow", "setHideSheathed", "setSize")


def merge_preset(game: Path, source: Path) -> None:
    path = game / SETTINGS
    with source.open(encoding="utf-8-sig") as file:
        bundle = json.load(file)
    if set(bundle) != set(SECTIONS) or not all(isinstance(value, dict) for value in bundle.values()):
        raise ValueError("The Holiday Mage preset is incomplete.")
    if path.exists():
        with path.open(encoding="utf-8-sig") as file:
            settings = json.load(file)
    else:
        settings = {"version": 1}
    if not isinstance(settings, dict):
        raise ValueError(f"Invalid Transmogify settings at {path}")
    for section in SECTIONS:
        target = settings.setdefault(section, {})
        if not isinstance(target, dict):
            raise ValueError(f"Invalid Transmogify setting {section}")
        target.setdefault(PRESET, bundle[section])
    path.parent.mkdir(parents=True, exist_ok=True)
    backup = path.with_name(path.name + ".before-holiday-mage.bak")
    if path.exists() and not backup.exists():
        shutil.copyfile(path, backup)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent,
                                     suffix=".tmp", delete=False) as file:
        temporary = Path(file.name)
        json.dump(settings, file, indent=4, ensure_ascii=False)
        file.write("\n")
    try:
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)


def install(game: Path) -> None:
    payload = HERE / "payload"
    if not (game / "DD2.exe").is_file():
        raise ValueError(f"DD2.exe was not found in {game}")
    for name in PACKS:
        if not (payload / "pak_mods" / name).is_file():
            raise ValueError("Extract the complete Holiday Mage release ZIP before installing.")
    for required in (
        "reframework/autorun/Transmogify.lua",
        "reframework/autorun/DragonCore/game/effectplayer.lua",
        "reframework/autorun/DragonCore/game/mathx.lua",
        "reframework/autorun/DragonCore/game/aim.lua",
    ):
        if not (game / required).is_file():
            raise ValueError(f"Install the dependency providing {required} first.")
    merge_preset(game, payload / SOURCE)
    shutil.copytree(payload, game, dirs_exist_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, help="Dragon's Dogma 2 installation folder")
    parser.add_argument("--preset-only", action="store_true", help="Copy only the preset into an existing holiday setup")
    args = parser.parse_args()
    try:
        if args.preset_only:
            if not (args.game / SETTINGS).is_file():
                raise ValueError("An existing Transmogify settings file is required.")
            merge_preset(args.game, HERE / "payload" / SOURCE)
        else:
            install(args.game)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Holiday Mage is available in Transmogify at {args.game}")


if __name__ == "__main__":
    main()
