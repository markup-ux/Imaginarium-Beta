"""Verify or install an extracted Ship Hangar release with Python 3.9 or later."""

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


MAP = "ship_hangar"
NAME = "Ship Hangar"
LOADER = "reframework/autorun/concept_zones.lua"
FINISH = "reframework/autorun/ConceptZones/ship_hangar_finish.lua"
MANIFEST = "reframework/data/concept_zones/ship_hangar_manifest.json"
LIGHTING = "reframework/data/concept_zones/ship-hangar-lighting.json"
SEATS = "reframework/data/concept_zones/ship-hangar-seats.json"
PAK = "pak_mods/ShipHangar.pak"
FLOOR = "pak_mods/ShipHangar_Floor.pak"
PART1 = "ShipHangar.pak.part1"
PART2 = "ShipHangar.pak.part2"
CHECKSUMS = "ship-hangar-checksums.json"
PART_SIZE = 1800 * 1024 * 1024
CHUNK = 1024 * 1024
MERGE_CALL = 'merge_zone_manifest("concept_zones/ship_hangar_manifest.json")'
FINISH_REQUIRE = 'require("ConceptZones/ship_hangar_finish")'
MERGE_FN = '''local function merge_zone_manifest(path)
    if type(manifest) ~= "table" then return end
    local extra = json.load_file(path)
    if type(extra) ~= "table" then return end
    manifest.maps = manifest.maps or {}
    for name, map in pairs(extra.maps or {}) do manifest.maps[name] = map end
    manifest.entries = manifest.entries or {}
    local seen = {}
    for index, entry in ipairs(manifest.entries) do seen[entry.map] = index end
    for _, entry in ipairs(extra.entries or {}) do
        local index = seen[entry.map]
        if index then manifest.entries[index] = entry else
            manifest.entries[#manifest.entries + 1] = entry
            seen[entry.map] = #manifest.entries
        end
    end
end
'''
RUNTIME = {
    "runtime/ship_hangar_manifest.json": MANIFEST,
    "runtime/ship-hangar-lighting.json": LIGHTING,
    "runtime/ship-hangar-seats.json": SEATS,
    "runtime/ship_hangar_finish.lua": FINISH,
}


def digest(path):
    hasher = sha256()
    with path.open("rb") as handle:
        while True:
            block = handle.read(CHUNK)
            if not block:
                break
            hasher.update(block)
    return hasher.hexdigest()


def read_checksums(package):
    path = package / CHECKSUMS
    if not path.is_file():
        raise ValueError(f"Missing {CHECKSUMS}.")
    return json.loads(path.read_text(encoding="utf-8"))


def find_parts(package):
    for folder in (package, package / "payload" / "pak_mods", package.parent):
        first, second = folder / PART1, folder / PART2
        if first.is_file() and second.is_file():
            return first, second
    raise ValueError(
        f"Place {PART1} and {PART2} next to the extracted ZIP, then run the installer again."
    )


def verify_package(package, expected):
    for relative in RUNTIME:
        path = package / relative
        if not path.is_file():
            raise ValueError(f"Missing {relative}.")
        checksum = digest(path)
        if checksum != expected[relative.replace("\\", "/")]:
            raise ValueError(f"Checksum mismatch: {relative}")
    floor = package / "payload" / FLOOR
    if not floor.is_file():
        raise ValueError(f"Missing payload/{FLOOR}.")
    if digest(floor) != expected[FLOOR]:
        raise ValueError(f"Checksum mismatch: {FLOOR}")
    first, second = find_parts(package)
    if digest(first) != expected[PART1] or digest(second) != expected[PART2]:
        raise ValueError("ShipHangar.pak part checksum mismatch.")
    return first, second, floor


def patch_loader(text):
    if MERGE_CALL not in text:
        if "function merge_zone_manifest" not in text:
            match = re.search(r'json\.load_file\("concept_zones/manifest\.json"\)[^\n]*\n', text)
            if not match:
                raise ValueError("Could not find the Concept Zones loader.")
            text = text[: match.end()] + MERGE_FN + text[match.end() :]
        text = re.sub(
            r"(function merge_zone_manifest\(path\).*?\nend\n)",
            r"\1" + MERGE_CALL + "\n",
            text,
            count=1,
            flags=re.S,
        )
        if MERGE_CALL not in text:
            raise ValueError("Could not add the Ship Hangar overlay to Concept Zones.")
    return text


def ensure_game_closed():
    if os.name != "nt":
        return
    report = subprocess.check_output(
        ["tasklist.exe", "/NH", "/FI", "IMAGENAME eq DD2.exe", "/FO", "CSV"],
        text=True,
        errors="replace",
    )
    if re.search(r'^"?DD2\.exe"?(?:,|\s)', report, re.IGNORECASE | re.MULTILINE):
        raise ValueError("Close Dragon's Dogma 2 before installing Ship Hangar.")


def copy_file(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination)


def join_pak(first, second, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with destination.open("wb") as out, first.open("rb") as a, second.open("rb") as b:
        shutil.copyfileobj(a, out, CHUNK)
        shutil.copyfileobj(b, out, CHUNK)


def install(package, game, expected, dry_run=False):
    first, second, floor = verify_package(package, expected)
    loader = game / LOADER
    if not loader.is_file():
        raise ValueError("Install Concept Zones (REFramework Script Generated UI) before Ship Hangar.")
    patched = patch_loader(loader.read_text(encoding="utf-8"))
    planned = [LOADER, FINISH, MANIFEST, LIGHTING, SEATS, FLOOR, PAK]
    if dry_run:
        for name in planned:
            print("Install:", name)
        print(f"{len(planned)} changes planned. No files were changed.")
        return
    ensure_game_closed()
    work = Path(tempfile.mkdtemp(prefix=".ship-hangar-install-", dir=game))
    try:
        staged_loader = work / "concept_zones.lua"
        staged_loader.write_text(patched, encoding="utf-8")
        staged_pak = work / "ShipHangar.pak"
        print("Joining ShipHangar.pak parts...")
        join_pak(first, second, staged_pak)
        if digest(staged_pak) != expected[PAK]:
            raise ValueError("Joined ShipHangar.pak checksum mismatch.")
        copy_file(package / "runtime/ship_hangar_finish.lua", game / FINISH)
        copy_file(package / "runtime/ship_hangar_manifest.json", game / MANIFEST)
        copy_file(package / "runtime/ship-hangar-lighting.json", game / LIGHTING)
        copy_file(package / "runtime/ship-hangar-seats.json", game / SEATS)
        copy_file(floor, game / FLOOR)
        copy_file(staged_pak, game / PAK)
        os.replace(staged_loader, game / LOADER)
        print(f"Installed {NAME} in {game}. Restart DD2 to mount the archive.")
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, nargs="?", help="Steam DD2 directory containing DD2.exe")
    parser.add_argument("--package", type=Path, default=Path(__file__).resolve().parent,
                        help="Extracted release directory")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify", action="store_true", help="Verify the extracted release without touching DD2")
    mode.add_argument("--dry-run", action="store_true", help="Check an installation without writing")
    args = parser.parse_args()
    try:
        package = args.package.resolve(strict=True)
        expected = read_checksums(package)
        verify_package(package, expected)
        print("Verified Ship Hangar release files.")
        if args.verify:
            return
        if args.game is None:
            raise ValueError("Specify the Steam DD2 directory, or use --verify.")
        game = args.game.resolve(strict=True)
        if not (game / "DD2.exe").is_file():
            raise ValueError("Specify the Steam DD2 directory containing DD2.exe.")
        install(package, game, expected, dry_run=args.dry_run)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
