"""Snapshot the installed Ship Hangar map into a portable release."""

import json
from pathlib import Path
import shutil
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

from install import (
    CHECKSUMS, CHUNK, FINISH, FLOOR, LIGHTING, MANIFEST, PAK, PART1, PART2,
    PART_SIZE, SEATS, digest,
)


ARCHIVE_NAME = "Ship-Hangar-DD2-1.0.0.zip"


def split_pak(source, first, second):
    with source.open("rb") as handle:
        data = handle.read(PART_SIZE)
        first.write_bytes(data)
        second.write_bytes(handle.read())


def build(game: Path, output: Path):
    if not (game / "DD2.exe").is_file():
        raise ValueError("Choose the live reference DD2 installation containing DD2.exe.")
    pak = game / PAK
    floor = game / FLOOR
    if not pak.is_file() or not floor.is_file():
        raise ValueError("Ship Hangar is not installed in that DD2 folder.")
    output.mkdir(parents=True, exist_ok=True)
    archive = output / ARCHIVE_NAME
    part1 = output / PART1
    part2 = output / PART2
    if any(path.exists() for path in (archive, part1, part2, output / CHECKSUMS)):
        raise ValueError("Choose a fresh output directory.")
    here = Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory(prefix="ship-hangar-build-", dir=output) as staging:
        root = Path(staging) / "package"
        runtime = root / "runtime"
        payload = root / "payload" / "pak_mods"
        runtime.mkdir(parents=True)
        payload.mkdir(parents=True)
        shutil.copyfile(game / MANIFEST, runtime / "ship_hangar_manifest.json")
        shutil.copyfile(game / LIGHTING, runtime / "ship-hangar-lighting.json")
        shutil.copyfile(game / SEATS, runtime / "ship-hangar-seats.json")
        shutil.copyfile(game / FINISH, runtime / "ship_hangar_finish.lua")
        shutil.copyfile(floor, payload / "ShipHangar_Floor.pak")
        for name in ("INSTALL.md", "install.py"):
            shutil.copyfile(here / name, root / name)
        source = root / "source"
        shutil.copytree(here / "source", source)
        print("Splitting ShipHangar.pak...")
        split_pak(pak, part1, part2)
        checksums = {
            "runtime/ship_hangar_manifest.json": digest(runtime / "ship_hangar_manifest.json"),
            "runtime/ship-hangar-lighting.json": digest(runtime / "ship-hangar-lighting.json"),
            "runtime/ship-hangar-seats.json": digest(runtime / "ship-hangar-seats.json"),
            "runtime/ship_hangar_finish.lua": digest(runtime / "ship_hangar_finish.lua"),
            FLOOR: digest(payload / "ShipHangar_Floor.pak"),
            PART1: digest(part1),
            PART2: digest(part2),
            PAK: digest(pak),
        }
        (root / CHECKSUMS).write_text(json.dumps(checksums, indent=2) + "\n", encoding="utf-8")
        shutil.copyfile(root / CHECKSUMS, output / CHECKSUMS)
        print(f"Writing {ARCHIVE_NAME}...")
        with ZipFile(archive, "x", compression=ZIP_DEFLATED, compresslevel=6) as zip_file:
            for path in sorted(root.rglob("*")):
                if path.is_file():
                    zip_file.write(path, path.relative_to(root).as_posix())
    print(f"Wrote {archive}")
    print(f"Wrote {part1}")
    print(f"Wrote {part2}")


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    build(args.game.resolve(strict=True), args.output.resolve())
