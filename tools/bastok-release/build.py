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


def runtime(root, replacement_overlay=None):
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
    replacements = {}
    if replacement_overlay is not None:
        for path in set(paths):
            replacement = replacement_overlay / path
            if not replacement.is_file():
                continue
            if (path not in packs and (not path.is_relative_to(NATIVE) or not path.name.endswith(".tex.251211553"))
                    or replacement.stat().st_size != (root / path).stat().st_size):
                raise ValueError(f"Texture replacement differs from the live file layout: {path}")
            replacements[path] = replacement
        overlay_files = {p for p in replacement_overlay.rglob("*") if p.is_file()}
        if not replacements or overlay_files - set(replacements.values()) - {replacement_overlay / "textures-replaced.tsv"}:
            raise ValueError("The replacement overlay contains unexpected or unmatched files.")
    for path in sorted(set(paths)):
        source_root = replacement_overlay if path in replacements else root
        source = replacements.get(path, root / path).resolve(strict=True)
        if not source.is_relative_to(source_root):
            raise ValueError(f"Runtime resource is outside the game directory: {path}")
        yield path.as_posix(), source


def write_parts(stage, group, files, inventory):
    def size(item):
        _, source = item
        if isinstance(source, bytes):
            return len(source)
        if isinstance(source, tuple):
            return source[2]
        return source.stat().st_size

    entries = []
    for destination, source in files:
        length = size((destination, source))
        if length <= MAX_PART:
            entries.append((destination, source))
            continue
        if not destination.startswith("pak_mods/") or not destination.endswith(".pak"):
            raise ValueError(f"Only oversized PAKs can be split across release archives: {destination}")
        keys = []
        for index, offset in enumerate(range(0, length, MAX_PART), 1):
            name = f"{destination}.bastok-part{index:02d}"
            keys.append(name)
            entries.append((name, (source, offset, min(MAX_PART, length - offset))))
        inventory["split"][destination] = keys
    batch = []
    total = 0
    part = 0
    for item in sorted(entries, key=lambda file: (-size(file), file[0])):
        length = size(item)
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
            offset = 0
            if isinstance(source, tuple):
                source, offset, length = source
            else:
                length = len(source) if isinstance(source, bytes) else source.stat().st_size
            data = BytesIO(source) if isinstance(source, bytes) else source.open("rb")
            with data, archive.open(destination, "w") as target:
                data.seek(offset)
                remaining = length
                while remaining:
                    chunk = data.read(min(1024 * 1024, remaining))
                    if not chunk:
                        raise ValueError(f"Source changed during packaging: {destination}")
                    target.write(chunk)
                    checksum.update(chunk)
                    remaining -= len(chunk)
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
    parser.add_argument("--replacement-overlay", type=Path, help="Replace third-party textures with the original material overlay")
    args = parser.parse_args()
    root, output = args.game.resolve(), args.output.resolve()
    if not (root / "DD2.exe").is_file() or output.exists():
        parser.error("Choose the reference DD2 install and a new output directory.")
    try:
        replacements = args.replacement_overlay.resolve(strict=True) if args.replacement_overlay else None
        audio, overlay = list(music(root)), list(runtime(root, replacements))
        inventory = {"format": 2, "archives": {}, "files": {}, "split": {}}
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
