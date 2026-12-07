"""Verify or install an extracted The Nest release with Python 3.9 or later."""

import argparse
from contextlib import contextmanager
from dataclasses import dataclass
from hashlib import sha256
import json
from math import isfinite
import os
from pathlib import Path, PureWindowsPath
import re
import shutil
import stat
import subprocess
import tempfile
from typing import Optional


MAP = "homepoint47"
MANIFEST = "reframework/data/concept_zones/manifest.json"
FRAGMENT = "the-nest-manifest.json"
CHECKSUMS = "the-nest-checksums.json"
LOADER = "reframework/autorun/concept_zones.lua"
MODULES = "reframework/autorun/ConceptZones/"
DATA = "reframework/data/concept_zones/"
PAK = "pak_mods/Homepoint47.pak"
COLLISION = "natives/stm/concept_zones/homepoint47/homepoint47.mcol.29030"
LIFT = "natives/stm/concept_zones/bastok_atrium_lift_v3/bastok_atrium_lift_v3"
LIFT_FILES = {LIFT + ending for ending in ("-floor.pfb.18", "-floor.coco.11", "-floor-terrain.mcol.29030")}
NEST_DATA = {DATA + "homepoint47-" + name + ".json" for name in (
    "flora-layout", "lantern-lighting", "mountain-gardens", "mountain-lighting",
    "pasture-habitats", "pasture-keepers", "pasture-poses", "pasture-roster", "pasture-routes",
)}
NEST_MODULES = {MODULES + name + ".lua" for name in (
    "collision", "homepoint47_mountain_transit", "homepoint47_pasture",
    "homepoint47_pasture_behavior", "homepoint47_pasture_native", "homepoint47_pasture_routes",
    "homepoint47_waterfall_motion",
)}
REQUIRED_PAYLOAD = {LOADER, PAK, COLLISION} | LIFT_FILES | NEST_DATA | NEST_MODULES
EFFECTPLAYER = "reframework/autorun/DragonCore/game/effectplayer.lua"
REQUIRED_GAME = (
    "DD2.exe", "dinput8.dll", "reframework/autorun/_SharedCore/Functions.lua",
    "reframework/plugins/DD2MethodLibrary.dll", "reframework/plugins/reframework-io-extend.dll",
    EFFECTPLAYER,
)
LEGACY_LIFT = "concept_zones/bastok_atrium_lift_v3/bastok_atrium_lift_v3-floor.pfb"
CHUNK = 1024 * 1024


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


def payload_allowed(name):
    return name in REQUIRED_PAYLOAD or bool(
        re.fullmatch(r"reframework/autorun/ConceptZones/[a-z][a-z0-9_]*\.lua", name)
    )


def manifest_sections(value):
    if (not isinstance(value, dict) or not isinstance(value.get("maps"), dict)
            or not isinstance(value.get("entries"), list)
            or any(not isinstance(entry, dict) or not isinstance(entry.get("map"), str)
                   for entry in value["entries"])):
        raise ValueError("The Concept Zones manifest has an invalid map or entry list.")
    return value["maps"], value["entries"]


def verify_fragment(fragment, package):
    maps, entries = manifest_sections(fragment)
    if set(maps) != {MAP} or len(entries) != 1 or entries[0]["map"] != MAP or entries[0].get("name") != "The Nest":
        raise ValueError("The release manifest must contain exactly one The Nest entry.")
    entry = entries[0]
    for axis in "xyz":
        coordinate = entry.get(axis)
        if type(coordinate) not in (float, int) or not isfinite(coordinate):
            raise ValueError(f"The Nest arrival coordinate {axis} is invalid.")
    zone = maps[MAP]
    if (not isinstance(zone, dict) or not isinstance(zone.get("parts"), list) or not zone["parts"]
            or zone.get("collision") != COLLISION[len("natives/stm/"):]
            or zone.get("floor_prefab") != "concept_zones/homepoint47/homepoint47-floor.pfb"):
        raise ValueError("The Nest's floor or render definitions are incomplete.")
    pasture, foliage, mountain = zone.get("pasture"), zone.get("foliage"), zone.get("mountain_floor")
    if (not isinstance(pasture, dict) or set(pasture) != {"habitats", "keepers", "poses", "roster", "routes"}
            or not isinstance(foliage, dict) or not isinstance(mountain, dict)
            or mountain.get("prefab") != "concept_zones/homepoint47_mountain/homepoint47_mountain-floor.pfb"):
        raise ValueError("The Nest's foliage, wildlife or mountain definitions are incomplete.")
    layouts = list(pasture.values()) + [zone.get(key) for key in (
        "mountain_gardens", "street_lighting", "local_lighting",
    )] + [foliage.get("stream_layout")]
    if not all(isinstance(name, str) for name in layouts) or {"reframework/data/" + name for name in layouts} != NEST_DATA:
        raise ValueError("The Nest manifest refers to unexpected layout files.")
    layout = read_json(safe_path(package, "payload/reframework/data/" + zone["mountain_gardens"]).read_bytes())
    lift = layout.get("lift") if isinstance(layout, dict) else None
    if not isinstance(lift, dict) or lift.get("prefab") != LEGACY_LIFT:
        raise ValueError("The Nest lift configuration does not match its supplied collider.")


def verify_package(package):
    inventory = read_json(safe_path(package, CHECKSUMS).read_bytes())
    if (not isinstance(inventory, dict) or type(inventory.get("version")) is not int
            or inventory["version"] != 1 or not isinstance(inventory.get("files"), dict)):
        raise ValueError(f"Invalid inventory in {CHECKSUMS}.")
    files = inventory["files"]
    if FRAGMENT not in files:
        raise ValueError(f"The inventory is missing {FRAGMENT}.")
    declared = set()
    folded = set()
    for relative, record in files.items():
        if relative.casefold() in folded:
            raise ValueError(f"Duplicate release path: {relative}")
        folded.add(relative.casefold())
        if relative != FRAGMENT:
            if not relative.startswith("payload/") or not payload_allowed(relative[len("payload/"):]):
                raise ValueError(f"Unexpected release file: {relative}")
            declared.add(relative[len("payload/"):])
        if (not isinstance(record, dict) or type(record.get("bytes")) is not int or record["bytes"] <= 0
                or not isinstance(record.get("sha256"), str) or not re.fullmatch("[a-f0-9]{64}", record["sha256"])):
            raise ValueError(f"Invalid checksum or size for {relative}.")
        source = safe_path(package, relative)
        if (not source.is_file() or source.stat().st_size != record["bytes"] or digest(source) != record["sha256"]):
            raise ValueError(f"Missing or damaged release file: {relative}")
    if not REQUIRED_PAYLOAD <= declared:
        raise ValueError("Release inventory is missing " + ", ".join(sorted(REQUIRED_PAYLOAD - declared)))

    payload = safe_path(package, "payload")
    found = set()
    for root, folders, names in os.walk(payload, followlinks=False):
        for folder in folders:
            reject_redirected(Path(root) / folder)
        found.update((Path(root) / name).relative_to(payload).as_posix() for name in names)
    if found != declared:
        raise ValueError("Payload does not match its checksum inventory. Unexpected paths: "
                         + ", ".join(sorted(found - declared)))
    fragment = read_json(safe_path(package, FRAGMENT).read_bytes())
    verify_fragment(fragment, package)
    return files, fragment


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


def install_plan(package, game, files, fragment):
    missing = [name for name in REQUIRED_GAME if not safe_path(game, name).is_file()]
    if missing:
        raise ValueError("Install the dependencies in INSTALL.md first. Missing: " + ", ".join(missing))
    loader = safe_path(game, LOADER)
    loader_hash = current_hash(loader)
    expected = files["payload/" + LOADER]["sha256"]
    if loader_hash is not None and loader_hash != expected:
        raise ValueError(f"Unknown installed Concept Zones loader: {loader}\n"
                         f"Installed SHA-256: {loader_hash}\nThe Nest SHA-256: {expected}\n"
                         "Use a separate clean DD2 mod profile, or obtain a The Nest release built for "
                         "your current Concept Zones loader. No files were changed.")

    changes = []
    for member, record in sorted(files.items()):
        if not member.startswith("payload/"):
            continue
        name = member[len("payload/"):]
        checksum = record["sha256"]
        target = safe_path(game, name)
        installed = current_hash(target)
        if installed == checksum:
            continue
        if installed is not None:
            raise ValueError(f"Different file already installed at {target}. "
                             "Keep that installation and use a separate clean DD2 mod profile.")
        changes.append(Change(name, checksum, source=safe_path(package, member)))

    manifest = safe_path(game, MANIFEST)
    previous = manifest.read_bytes() if manifest.exists() else None
    merged = read_json(previous) if previous is not None else {"maps": {}, "entries": []}
    maps, entries = manifest_sections(merged)
    if loader_hash is None and any(key != MAP for key in maps):
        raise ValueError("Other Concept Zones maps are registered, but their shared loader is missing. "
                         "Restore a compatible shared loader or install The Nest in a separate clean profile.")
    maps[MAP] = fragment["maps"][MAP]
    if any(entry["map"] == MAP for entry in entries):
        first = next(i for i, entry in enumerate(entries) if entry["map"] == MAP)
        entries = [entry for entry in entries if entry["map"] != MAP]
        entries.insert(first, fragment["entries"][0])
    else:
        entries.append(fragment["entries"][0])
    merged["entries"] = entries
    if previous is None or read_json(previous) != merged:
        content = (json.dumps(merged, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
        prior = sha256(previous).hexdigest() if previous is not None else None
        changes.append(Change(MANIFEST, sha256(content).hexdigest(), prior, content=content))
    return changes


@contextmanager
def install_lock(game):
    lock = safe_path(game, ".the-nest-install.lock")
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
        print("The Nest is already installed. All files were verified.")
        return
    work = Path(tempfile.mkdtemp(prefix=".the-nest-install-", dir=game))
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
                backup = work / "manifest.before-the-nest.json"
                shutil.copyfile(destination, backup)
                if digest(backup) != change.prior:
                    raise ValueError(f"Manifest changed during setup: {destination}")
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
        preserve = (work / "manifest.before-the-nest.json").is_file()
        if preserve:
            print(f"Previous manifest saved to {work / 'manifest.before-the-nest.json'}.")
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
        raise ValueError("Close Dragon's Dogma 2 before installing The Nest.")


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
            raise ValueError("Extract The-Nest-DD2-1.0.0.zip before running the installer.")
        files, fragment = verify_package(package)
        print(f"Verified {len(files)} release files.")
        if args.verify:
            return
        if args.game is None:
            raise ValueError("Specify the Steam DD2 directory, or use --verify.")
        game = args.game.resolve(strict=True)
        if not game.is_dir():
            raise ValueError("Specify the Steam DD2 directory containing DD2.exe.")
        if args.dry_run:
            changes = install_plan(package, game, files, fragment)
            for change in changes:
                print(("Merge: " if change.prior else "Install: ") + change.relative)
            print(f"{len(changes)} changes planned. No files were changed.")
            return
        ensure_game_closed()
        with install_lock(game):
            changes = install_plan(package, game, files, fragment)
            apply_plan(game, changes)
        if changes:
            print(f"Installed The Nest in {game}. Start DD2 to mount the archive.")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
