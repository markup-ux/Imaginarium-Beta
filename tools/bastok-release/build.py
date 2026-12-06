"""Snapshot the installed Bastok study into independently downloadable ZIPs."""

import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import tempfile
from zipfile import ZIP_STORED, ZipFile

from install import AUDIO, CONCEPT, MAP, digest, read_json


MAX_PART = 2_100_000_000  # Leaves room for ZIP headers under GitHub's 2 GiB limit.
TOOLS = Path(__file__).resolve().parent
SCRIPTS = Path("reframework/autorun")
NATIVE = Path("natives/stm")
NATIVE_TYPES = {".mesh", ".mdf2", ".tex", ".mcol", ".pfb", ".coco", ".efx"}
DIAGNOSTIC = re.compile(r"(^bastok-(?:performance|sweep|periodic|ride-timing)|[-_]probe[.-])")


def json_bytes(value):
    return (json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def music(root):
    library = read_json(root / AUDIO / "library.json")
    tracks = library["tracks"]
    if not tracks:
        raise ValueError("The Bastok soundtrack is empty.")
    for number, track in enumerate(tracks, 1):
        source = Path(track["file"])
        if not source.is_absolute() or not source.is_file() or source.suffix.lower() not in {".wav", ".mp3"}:
            raise ValueError(f"Missing or invalid audio source for track {number}.")
        name = f"music/{number:02d}{source.suffix.lower()}"
        track["file"] = name
        yield (AUDIO / name).as_posix(), source
    yield (AUDIO / "library.json").as_posix(), json_bytes(library)


def runtime(root):
    manifest = read_json(root / CONCEPT / "manifest.json")
    entries = [entry for entry in manifest["entries"] if entry["map"] == MAP]
    scene = manifest["maps"][MAP]
    if len(entries) != 1 or not scene["parts"]:
        raise ValueError("The live Bastok manifest is incomplete.")
    filtered = {"maps": {MAP: scene}, "entries": entries}
    yield (CONCEPT / "manifest.json").as_posix(), json_bytes(filtered)

    paths = [
        SCRIPTS / "concept_zones.lua",
        Path("reframework/plugins/BastokJukebox.dll"),
        AUDIO / "BastokJukeboxAudio.dll",
        AUDIO / "BastokJukeboxPlayer.exe",
        AUDIO / "settings.json",
        Path("reframework/data") / scene["jukebox_sites"],
        NATIVE / scene["collision"],
    ]
    paths += sorted(p.relative_to(root) for p in (root / SCRIPTS / "ConceptZones").glob("*.lua"))
    paths += sorted(
        p.relative_to(root) for p in (root / CONCEPT).glob("bastok*.json")
        if not DIAGNOSTIC.search(p.name)
    )
    packs = sorted(p.relative_to(root) for p in (root / "pak_mods").glob("Bastok*.pak"))
    if Path("pak_mods/BastokStudy_FullQuality.pak") not in packs:
        raise ValueError("The live install is missing Bastok's full-quality archive.")
    paths += packs
    for path in (root / NATIVE).rglob("*"):
        relative = path.relative_to(root)
        if (path.is_file() and path.suffix[1:].isdigit() and Path(path.stem).suffix.lower() in NATIVE_TYPES
                and any("bastok" in part.lower() for part in relative.parts)):
            paths.append(relative)
    for path in sorted(set(paths)):
        source = (root / path).resolve(strict=True)
        if not source.is_relative_to(root):
            raise ValueError(f"Runtime resource is outside the game directory: {path}")
        yield path.as_posix(), source


def write_parts(stage, group, files, inventory):
    def size(item):
        _, source = item
        return len(source) if isinstance(source, bytes) else source.stat().st_size

    batch = []
    total = 0
    part = 0
    for item in sorted(files, key=lambda file: (-size(file), file[0])):
        length = size(item)
        if length > MAX_PART:
            raise ValueError(f"Single asset exceeds the release upload limit: {item[0]}")
        if batch and total + length > MAX_PART:
            part += 1
            write_part(stage, f"Bastok-{group}-{part:02d}.zip", batch, inventory)
            batch = []
            total = 0
        batch.append(item)
        total += length
    if batch:
        write_part(stage, f"Bastok-{group}-{part + 1:02d}.zip", batch, inventory)


def write_part(stage, name, batch, inventory):
    print(f"Writing {name} ({len(batch)} files)", flush=True)
    with ZipFile(stage / name, "x", compression=ZIP_STORED) as archive:
        for destination, source in batch:
            checksum = sha256()
            data = BytesIO(source) if isinstance(source, bytes) else source.open("rb")
            with data, archive.open(destination, "w") as target:
                while chunk := data.read(1024 * 1024):
                    target.write(chunk)
                    checksum.update(chunk)
            member = archive.getinfo(destination)
            inventory["files"][destination] = {"sha256": checksum.hexdigest(), "size": member.file_size, "zip": name}
    if (stage / name).stat().st_size >= 2**31:
        raise ValueError(f"{name} exceeds GitHub's release upload limit.")
    with (stage / name).open("rb") as archive:
        inventory["archives"][name] = digest(archive)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    root, output = args.game.resolve(), args.output.resolve()
    if not (root / "DD2.exe").is_file() or output.exists():
        parser.error("Choose the reference DD2 install and a new output directory.")
    try:
        audio, overlay = list(music(root)), list(runtime(root))
        inventory = {"format": 1, "archives": {}, "files": {}}
        output.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix=".bastok-", dir=output.parent) as work:
            stage = Path(work) / "package"
            stage.mkdir()
            write_parts(stage, "soundtrack", audio, inventory)
            write_parts(stage, "map", overlay, inventory)
            for name in ("install.py", "INSTALL.md"):
                (stage / name).write_bytes((TOOLS / name).read_bytes())
            (stage / "Bastok-package.json").write_bytes(json_bytes(inventory))
            stage.rename(output)
        print(f"Packed {len(overlay)} runtime files and {len(audio) - 1} original tracks into {output}.")
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
