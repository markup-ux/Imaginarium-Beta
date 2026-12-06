"""Verify or install a Bastok package on Windows with Python 3.9 or later."""

import argparse
from hashlib import sha256
import json
from pathlib import Path, PureWindowsPath
import re
import stat
import subprocess
import tempfile
from zipfile import BadZipFile, ZipFile


AUDIO = Path("reframework/data/bastok_jukebox")
CONCEPT = Path("reframework/data/concept_zones")
LIBRARY = (AUDIO / "library.json").as_posix()
MAP = "bastok_marketsout-full-model"
CHUNK = 1024 * 1024
REQUIRED = (
    "DD2.exe", "dinput8.dll", "reframework/autorun/_SharedCore/Functions.lua",
    "reframework/plugins/DD2MethodLibrary.dll", "reframework/plugins/reframework-io-extend.dll",
)


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def digest(source):
    checksum = sha256()
    while chunk := source.read(CHUNK):
        checksum.update(chunk)
    return checksum.hexdigest()


def safe_path(root, name):
    parts = name.split("/")
    path = root
    for part in parts:
        if (not re.fullmatch(r"[A-Za-z0-9_. -]+", part) or part.endswith((".", " "))
                or PureWindowsPath(part).is_reserved()):
            raise ValueError(f"Invalid package path: {name}")
        path /= part
        try:
            info = path.lstat()
        except FileNotFoundError:
            continue
        if getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
            raise ValueError(f"Package path crosses a Windows link or junction: {path}")
    return path


def extended_path(path):
    value = str(path)
    if value.startswith("\\\\?\\"):
        return path
    if value.startswith("\\\\"):
        return Path("\\\\?\\UNC\\" + value[2:])
    return Path("\\\\?\\" + value)


def unpack(package, inventory, stage=None):
    used = set()
    for name, expected in inventory["archives"].items():
        if not re.fullmatch(r"Bastok-(?:map|soundtrack)-[0-9]{2}\.zip", name):
            raise ValueError(f"Unexpected archive name: {name}")
        path = package / name
        with path.open("rb") as raw:
            if digest(raw) != expected:
                raise ValueError(f"Archive checksum mismatch: {name}")
            if stage is None:
                continue
            raw.seek(0)
            with ZipFile(raw) as archive:
                for member in archive.infolist():
                    destination = member.filename
                    record = inventory["files"].get(destination)
                    if (not record or record["zip"] != name or record["size"] != member.file_size
                            or destination.lower() in used or member.is_dir()):
                        raise ValueError(f"Unexpected or duplicate archive entry: {destination}")
                    used.add(destination.lower())
                    target = safe_path(stage, destination)
                    target.parent.mkdir(parents=True, exist_ok=True)
                    checksum = sha256()
                    with archive.open(member) as source, target.open("xb") as output:
                        while chunk := source.read(CHUNK):
                            output.write(chunk)
                            checksum.update(chunk)
                    if checksum.hexdigest() != record["sha256"]:
                        raise ValueError(f"File checksum mismatch: {destination}")
        print(f"Verified {name}", flush=True)
    if stage is not None and len(used) != len(inventory["files"]):
        raise ValueError("The archives are missing files from the package inventory.")


def make_library_portable(stage, game, inventory):
    library_path = stage / LIBRARY
    library = read_json(library_path)
    used = set()
    for track in library["tracks"]:
        name = track["file"]
        if not re.fullmatch(r"music/[0-9]+\.(wav|mp3)", name):
            raise ValueError(f"Invalid packaged audio reference: {name}")
        relative = (AUDIO / name).as_posix()
        if relative in used or relative not in inventory["files"]:
            raise ValueError(f"Missing or duplicate packaged audio reference: {name}")
        used.add(relative)
        safe_path(extended_path(game), relative)
        track["file"] = str(game / relative)
    library_path.write_text(json.dumps(library, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def join_split_paks(stage, inventory):
    files = inventory["files"]
    for name, parts in inventory.get("split", {}).items():
        if (not re.fullmatch(r"pak_mods/Bastok[A-Za-z0-9_]+\.pak", name)
                or name in files or len(parts) < 2):
            raise ValueError(f"Invalid split PAK: {name}")
        checksum = sha256()
        with safe_path(stage, name).open("xb") as target:
            for index, part in enumerate(parts, 1):
                if part != f"{name}.bastok-part{index:02d}" or part not in files:
                    raise ValueError(f"Invalid or missing segment for {name}: {part}")
                source = safe_path(stage, part)
                with source.open("rb") as data:
                    while chunk := data.read(CHUNK):
                        target.write(chunk)
                        checksum.update(chunk)
                source.unlink()
                del files[part]
        files[name] = {"sha256": checksum.hexdigest()}


def install(package, inventory, game):
    missing = [name for name in REQUIRED if not safe_path(game, name).is_file()]
    if missing:
        raise ValueError("Install the dependencies in INSTALL.md first. Missing " + ", ".join(missing))
    processes = subprocess.check_output(
        ["tasklist.exe", "/NH", "/FI", "IMAGENAME eq DD2.exe"], text=True, errors="replace"
    )
    if re.search(r"^DD2\.exe\s", processes, re.IGNORECASE | re.MULTILINE):
        raise ValueError("Close Dragon's Dogma 2 before installing Bastok.")
    destination = extended_path(game)
    with tempfile.TemporaryDirectory(prefix=".bastok-install-", dir=destination) as work:
        stage = Path(work)
        unpack(package, inventory, stage)
        join_split_paks(stage, inventory)
        make_library_portable(stage, game, inventory)
        pending = []
        for name, record in inventory["files"].items():
            source, target = stage / name, safe_path(destination, name)
            if target.exists():
                if not target.is_file():
                    raise ValueError(f"Install path already exists as a directory: {target}")
                with source.open("rb") as file:
                    expected = digest(file) if name == LIBRARY else record["sha256"]
                with target.open("rb") as existing:
                    if digest(existing) != expected:
                        raise ValueError(f"Different file already installed: {target}. Use a clean mod profile.")
            else:
                pending.append((source, target))

        moved = []
        try:
            for source, target in pending:
                target.parent.mkdir(parents=True, exist_ok=True)
                source.rename(target)
                moved.append(target)
        except OSError:
            for target in reversed(moved):
                target.unlink()
            raise
    print(f"Bastok installed in {game}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, nargs="?", help="Windows DD2 installation directory")
    parser.add_argument("--package", type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument("--verify", action="store_true", help="Check archive checksums without installing")
    args = parser.parse_args()
    try:
        if not args.verify and (args.game is None or not args.game.resolve().is_dir()):
            raise ValueError("Choose your Windows DD2 installation directory or use --verify.")
        inventory = read_json(args.package / "Bastok-package.json")
        if inventory["format"] not in {1, 2} or not inventory["archives"] or LIBRARY not in inventory["files"]:
            raise ValueError("Invalid Bastok package inventory.")
        if args.verify:
            unpack(args.package, inventory)
        else:
            install(args.package, inventory, args.game.resolve())
    except (OSError, ValueError, KeyError, BadZipFile, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
