"""Verify or install an extracted Winter Court release with Python 3.9 or later."""

import argparse
from contextlib import contextmanager
from dataclasses import dataclass
from hashlib import sha256
import json
from math import isfinite
import os
from pathlib import Path, PureWindowsPath
import re
import struct
import shutil
import stat
import subprocess
import tempfile
from typing import Optional


MAP = "winter_halls"
CHECKSUMS = "winter-court-checksums.json"
CHUNK = 1024 * 1024
AUTO = "reframework/autorun/"
DATA = "reframework/data/concept_zones/"
NATIVE = "natives/stm/"
HALL = "concept_zones/winter_halls/"
FLOOR = "concept_zones/winter_residence/winter_residence"
TEX = ".tex.251211553"
GUIDE = DATA + "winter_court_manifest.json"
LIGHTS = DATA + "winter_halls_music.json"
TREES = DATA + "winter_breeze.json"
BASE = DATA + "manifest.json"
LOADER = AUTO + "concept_zones.lua"
# The one supported legacy loader comes from Winter Court 1.0.0's release ZIP.
NEST_LOADER = "823969a1b38819fdda29e878eb0d71bddae681a5f510b4983424831ccd3b886a"
SOURCE_MDF = "13d1f211a9ac3c35c8a9ea8ef82f951566b8bb5c7b60dafc9e127ccea0c4ad26"
EMISSION = HALL + "breeze/lamp_emission.tex"
FIRE = NATIVE + EMISSION + ".251211553"
SHARED = {AUTO + "ConceptZones/" + name + ".lua" for name in (
    "anarchy_music", "bastok_carriage_camera", "bastok_chests", "bastok_doors",
    "bastok_kitchen", "bastok_nook_rug", "bastok_ride_timing", "bastok_ring_editor",
    "bastok_staff_motion", "bastok_staff_routes", "bastok_staff_workers",
    "bastok_stair_lights", "bastok_transport", "battle_station", "carriage_collision",
    "collision", "fall_protection", "floor_shine", "pvp_arena", "ship_hangar_finish",
    "spaceship_arena", "spaceship_deck_boundary", "spaceship_foliage_brush",
    "spaceship_rex_orbs", "spaceship_stair_lighting",
)} | {LOADER, AUTO + "FoliageStudio/zone_bridge.lua"}
SCRIPTS = {AUTO + "zz_winter_" + name + ".lua" for name in (
    "halls", "halls_wind", "spruce", "terraces", "fire", "displays", "lanterns", "windows",
)}
COLLISION = {NATIVE + FLOOR + suffix for suffix in (
    ".mcol.29030", "-floor.pfb.18", "-floor.coco.11", "-floor-terrain.mcol.29030",
)}
ART = {NATIVE + HALL + path + TEX for path in (
    ["art/art_" + name for name in (
        "accord", "emberheart", "family", "gilt", "guest", "guest_mask", "mosaic",
        "rivals", "scroll", "sunheart", "tempest", "tide", "wings",
    )] + [f"music/cover{i:02d}" for i in range(1, 19)]
    + ["offices/study_h_panel", "offices/study_l_panel"]
)}
FIXED = COLLISION | ART | SCRIPTS | SHARED | {GUIDE, LIGHTS, TREES, FIRE}
DLC = "dlc/re_dlc_stm_2593290.pak"
REQUIRED_GAME = (
    "DD2.exe", DLC, "dinput8.dll", AUTO + "_SharedCore/Functions.lua",
    "reframework/plugins/DD2MethodLibrary.dll", "reframework/plugins/reframework-io-extend.dll",
    AUTO + "DragonCore/game/effectplayer.lua", AUTO + "DragonCore/game/actor_fx.lua",
)


def unique_fields(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValueError(f"Duplicate JSON key: {key}")
        obj[key] = value
    return obj


def read_json(data):
    return json.loads(data.decode("utf-8-sig"), object_pairs_hook=unique_fields)


def reject_redirected(path):
    info = path.lstat()
    if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
        raise ValueError(f"Path crosses a symbolic link or junction: {path}")


def safe_path(root, relative):
    path = root
    for part in relative.split("/"):
        if (not re.fullmatch(r"[A-Za-z0-9_.-]+", part) or part in (".", "..")
                or part.endswith(".") or PureWindowsPath(part).is_reserved()):
            raise ValueError(f"Invalid release path: {relative}")
        path /= part
        try:
            reject_redirected(path)
        except FileNotFoundError:
            pass
    return path


def digest(path):
    result = sha256()
    with path.open("rb") as reader:
        for data in iter(lambda: reader.read(CHUNK), b""):
            result.update(data)
    return result.hexdigest()


def manifest_sections(value):
    if (not isinstance(value, dict) or not isinstance(value.get("maps"), dict)
            or not isinstance(value.get("entries"), list)
            or any(not isinstance(entry, dict) or not isinstance(entry.get("map"), str)
                   for entry in value["entries"])):
        raise ValueError("The Concept Zones manifest has an invalid map or entry list.")
    return value["maps"], value["entries"]


def validate_scene(payload, declared):
    maps, entries = manifest_sections(read_json((payload / GUIDE).read_bytes()))
    if set(maps) != {MAP} or entries != [{"map": MAP, "name": "Winter Court", "x": 0, "y": 0, "z": 93.6}]:
        raise ValueError("Expected just the Winter Court arrival.")
    zone = maps[MAP]
    if (zone.get("collision") != FLOOR + ".mcol.29030" or
            zone.get("floor_prefab") != FLOOR + "-floor.pfb" or
            "reframework/data/" + zone["local_lighting"] != LIGHTS or
            "reframework/data/" + zone["foliage"]["stream_layout"] != TREES or
            zone.get("winter_breeze") != 1 or len(zone["parts"]) != 614):
        raise ValueError("Unexpected Winter Court floor, models or layout bindings.")
    lights = read_json((payload / LIGHTS).read_bytes())
    if not isinstance(lights, list):
        raise ValueError("Expected an array of Winter Court light groups.")
    for group in lights:
        if (not isinstance(group, dict) or not isinstance(group.get("actor"), str)
                or not isinstance(group.get("lights"), list) or len(group["color"]) != 3):
            raise ValueError("Invalid Winter Court light group.")
        values = [*group["color"], group["range_m"], group["intensity"]]
        values.extend(point[axis] for point in group["lights"] for axis in "xyz")
        if not all(isinstance(v, (int, float)) and isfinite(v) for v in values):
            raise ValueError("Expected finite light positions, colors and intensities.")
    layout = read_json((payload / TREES).read_bytes())
    parts = [part for cell in layout["cells"] for part in cell["parts"]]
    pines = {p["path"]: p for p in parts if p.get("stock_foliage")}
    strands = [p for p in parts if p.get("pine_link")]
    if (len(parts) != 808 or len({p["path"] for p in parts}) != 808 or len(pines) != 404 or
            {p["pine_link"] for p in strands} != pines.keys() or len(strands) != 404 or
            sum(bool(p.get("garland_slots")) for p in strands) != 386 or
            any(p["render_anchor"] != pines[p["pine_link"]]["render_anchor"] for p in strands)):
        raise ValueError("Expected 404 individually anchored spruce and light pairs.")
    needed = set(FIXED)
    for part in zone["parts"] + strands:
        for key, version in (("mesh_path", ".260421070"), ("material_path", ".51")):
            asset = part[key]
            if not asset.startswith(HALL):
                raise ValueError(f"Unexpected render resource {asset}")
            needed.add(NATIVE + asset + version)
    if needed != declared or len(needed) != len(FIXED) + 2036:
        raise ValueError("Archive files and scene resource references do not match.")
    for name in ART | {FIRE}:
        with (payload / name).open("rb") as source:
            head = source.read(40)
        magic, version, w, h, depth, count, table, fmt = struct.unpack_from("<4sIHHHBBI", head)
        # The animated panels intentionally have one level to avoid inter-frame bleed.
        atlas = name.startswith(NATIVE + HALL + "offices/")
        expected = 16 if atlas else 16 * max(w, h).bit_length()
        if (magic != b"TEX\0" or version != 251211553 or depth != 1 or count != 1 or
                fmt not in (28, 29) or not min(w, h) or table != expected):
            raise ValueError(f"Invalid native texture {name}")
        if name == FIRE and (w, h, fmt) != (64, 64, 28):
            raise ValueError("Invalid strand light texture.")
    for part in strands:
        if part.get("garland_slots"):
            mdf = (payload / (NATIVE + part["material_path"] + ".51")).read_bytes()
            if (EMISSION + "\0").encode("utf-16-le") not in mdf:
                raise ValueError(f"Missing strand light binding in {part['name']}")


def payload_allowed(name):
    return name in FIXED or (name.startswith(NATIVE + HALL)
                              and name.endswith((".mesh.260421070", ".mdf2.51")))


def verify_package(package):
    inventory = read_json(safe_path(package, CHECKSUMS).read_bytes())
    if (not isinstance(inventory, dict) or type(inventory.get("version")) is not int
            or inventory["version"] != 1 or not isinstance(inventory.get("files"), dict)):
        raise ValueError(f"Invalid inventory in {CHECKSUMS}.")
    files = inventory["files"]
    declared = set()
    folded = set()
    for relative, record in files.items():
        if relative.casefold() in folded:
            raise ValueError(f"Duplicate release path: {relative}")
        folded.add(relative.casefold())
        if relative not in ("INSTALL.md", "install.py"):
            if not relative.startswith("payload/") or not payload_allowed(relative[len("payload/"):]):
                raise ValueError(f"Unexpected release file: {relative}")
            declared.add(relative[len("payload/"):])
        if (not isinstance(record, dict) or type(record.get("bytes")) is not int or record["bytes"] <= 0
                or not isinstance(record.get("sha256"), str) or not re.fullmatch("[a-f0-9]{64}", record["sha256"])):
            raise ValueError(f"Invalid checksum or size for {relative}.")
        source = safe_path(package, relative)
        if (not source.is_file() or source.stat().st_size != record["bytes"] or digest(source) != record["sha256"]):
            raise ValueError(f"Missing or damaged release file: {relative}")
    if not FIXED <= declared:
        raise ValueError("Release inventory is missing " + ", ".join(sorted(FIXED - declared)))

    payload = safe_path(package, "payload")
    found = set()
    for root, folders, names in os.walk(payload, followlinks=False):
        for folder in folders:
            reject_redirected(Path(root) / folder)
        found.update((Path(root) / name).relative_to(payload).as_posix() for name in names)
    if found != declared:
        raise ValueError("Payload does not match its checksum inventory. Unexpected paths: "
                         + ", ".join(sorted(found - declared)))
    if not {"INSTALL.md", "install.py"} <= files.keys():
        raise ValueError("Missing installer or guide.")
    validate_scene(payload, declared)
    return files


@dataclass(frozen=True)
class Change:
    relative: str
    checksum: str
    prior: Optional[str] = None
    source: Optional[Path] = None
    content: Optional[bytes] = None


def current_hash(path):
    if not path.exists():
        return None
    if not path.is_file():
        raise ValueError(f"Expected a file, found a directory or special file at {path}.")
    return digest(path)


def install_plan(package, game, files):
    missing = [path for path in REQUIRED_GAME if not safe_path(game, path).is_file()]
    if missing:
        raise ValueError("Missing prerequisites from INSTALL.md: " + ", ".join(missing))
    manifest = safe_path(game, BASE)
    existing = manifest.is_file()
    if existing:
        maps, entries = manifest_sections(read_json(manifest.read_bytes()))
        if MAP in maps or any(e["map"] == MAP for e in entries):
            raise ValueError("Winter Court is already registered in the base manifest. "
                             "Use a separate profile to preserve that edition.")
        if maps and not safe_path(game, LOADER).exists():
            raise ValueError("Restore the missing Concept Zones loader for your other maps first.")
    elif manifest.exists():
        raise ValueError(f"Expected a file at {manifest}")

    plans = []
    for member, record in sorted(files.items()):
        if not member.startswith("payload/"):
            continue
        name = member[len("payload/"):]
        target = safe_path(game, name)
        source = safe_path(package, member)
        new_hash = record["sha256"]
        old_hash = current_hash(target)
        if old_hash == new_hash:
            continue
        if old_hash is not None:
            # Preserve already installed modules if only the newline style differs.
            if name in SHARED and (target.read_bytes().replace(b"\r\n", b"\n") ==
                                   source.read_bytes().replace(b"\r\n", b"\n")):
                continue
            known_loader = name == LOADER and old_hash == NEST_LOADER
            known_strand = (name.startswith(NATIVE + HALL + "breeze/garland_")
                            and name.endswith(".mdf2.51") and old_hash == SOURCE_MDF)
            if not (known_loader or known_strand):
                raise ValueError(f"Different file at {target}. Use a separate mod profile to keep it.")
        plans.append(Change(name, new_hash, old_hash, source=source))

    if not existing:
        content = b'{"maps":{},"entries":[]}\n'
        plans.append(Change(BASE, sha256(content).hexdigest(), content=content))
    # The shared loader reads the independent map fragment only after all files are in place.
    return sorted(plans, key=lambda p: (p.relative == GUIDE, p.relative == LOADER))


@contextmanager
def install_lock(game):
    lock = safe_path(game, ".winter-court-install.lock")
    try:
        token = lock.open("x", encoding="ascii")
    except FileExistsError as error:
        raise ValueError(f"An installer lock already exists at {lock}. "
                         "Check whether another installer is running.") from error
    try:
        with token:
            token.write(f"{os.getpid()}\n")
        yield
    finally:
        lock.unlink()


def ensure_parents(game, destination, created):
    current = game
    for part in destination.parent.relative_to(game).parts:
        current /= part
        if not current.exists():
            current.mkdir()
            created.append(current)


def apply_plan(game, changes):
    if not changes:
        print("Winter Court is already installed. All files were verified.")
        return
    work = Path(tempfile.mkdtemp(prefix=".winter-court-install-", dir=game))
    applied, created = [], []
    preserve = False
    try:
        staged = []
        for index, change in enumerate(changes):
            pending = work / f"pending-{index:03d}"
            if change.source is not None:
                shutil.copyfile(change.source, pending)
            else:
                pending.write_bytes(change.content)
            if digest(pending) != change.checksum:
                raise ValueError(f"Source changed during staging: {change.relative}")
            staged.append(pending)

        for change, pending in zip(changes, staged):
            destination = safe_path(game, change.relative)
            if current_hash(destination) != change.prior:
                raise ValueError(f"Installed file changed during setup: {destination}")
            ensure_parents(game, destination, created)
            backup = None
            if change.prior is not None:
                backup = work / "backup" / change.relative
                backup.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(destination, backup)
                if digest(backup) != change.prior:
                    raise ValueError(f"Existing file changed during setup: {destination}")
            os.replace(pending, destination)
            applied.append((destination, backup, change.checksum))
    except BaseException as error:
        rollback_failures = []
        for destination, backup, checksum in reversed(applied):
            try:
                if current_hash(destination) != checksum:
                    raise ValueError("file changed again after installation")
                if backup:
                    os.replace(backup, destination)
                else:
                    destination.unlink()
            except (OSError, ValueError) as problem:
                rollback_failures.append(f"{destination}: {problem}")
        for directory in reversed(created):
            try:
                directory.rmdir()
            except OSError:
                pass
        if rollback_failures:
            preserve = True
            raise ValueError(f"Install failed: {error}\nRollback could not finish: "
                             + "; ".join(rollback_failures) + f"\nBackup directory: {work}") from error
        raise
    else:
        preserve = (work / "backup").is_dir()
        if preserve:
            print(f"Previous files saved to {work / 'backup'}.")
    finally:
        if not preserve:
            shutil.rmtree(work)


def ensure_game_closed():
    if os.name != "nt":
        return
    report = subprocess.check_output(
        ["tasklist.exe", "/NH", "/FI", "IMAGENAME eq DD2.exe", "/FO", "CSV"],
        text=True, errors="replace",
    )
    if re.search(r'^"?DD2\.exe"?(?:,|\s)', report, re.IGNORECASE | re.MULTILINE):
        raise ValueError("Close Dragon's Dogma 2 before installing Winter Court.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, nargs="?", help="Steam DD2 directory containing DD2.exe")
    parser.add_argument("--package", type=Path, default=Path(__file__).resolve().parent,
                        help="Extracted release directory")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify", action="store_true", help="Verify the extracted release without touching DD2")
    mode.add_argument("--dry-run", action="store_true", help="Check an installation and list changes without writing")
    args = parser.parse_args()
    try:
        package = args.package.resolve(strict=True)
        if not package.is_dir():
            raise ValueError("Extract Winter-Court-DD2-1.0.0.zip before running the installer.")
        files = verify_package(package)
        print(f"Verified {len(files)} release files.")
        if args.verify:
            return
        if args.game is None:
            raise ValueError("Specify the Steam DD2 directory, or use --verify.")
        game = args.game.resolve(strict=True)
        if not game.is_dir():
            raise ValueError("Specify the Steam DD2 directory containing DD2.exe.")
        if args.dry_run:
            changes = install_plan(package, game, files)
            for change in changes:
                print(("Back up and upgrade " if change.prior else "Install ") + change.relative)
            print(f"{len(changes)} changes planned. No files were changed.")
            return
        ensure_game_closed()
        with install_lock(game):
            changes = install_plan(package, game, files)
            apply_plan(game, changes)
        if changes:
            print(f"Installed Winter Court in {game}. Start DD2 with loose file and texture loading enabled.")
    except (OSError, ValueError, KeyError, TypeError, struct.error, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
