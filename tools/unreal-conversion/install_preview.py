"""Stage a DD2 preview overlay from one compiled Unreal level."""

import argparse
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


TOOLS = Path(__file__).resolve().parent
RUNTIME = TOOLS.parents[1] / "payload/reframework/autorun"
MAP_ID = re.compile(r"[a-z][a-z0-9_]{0,47}")
PART = re.compile(r"[a-z][a-z0-9_]*")
EXTENSIONS = (".mesh.260421070", ".mdf2.51")


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def required(path):
    if not path.is_file() or not path.stat().st_size:
        raise ValueError(f"Missing or empty file {path}")
    return path


def verified_entries(entries, map_id, collider, lua):
    result = []
    for name, x, y, z in entries:
        coordinates = [float(value) for value in (x, y, z)]
        if not name.strip() or not all(math.isfinite(value) for value in coordinates):
            raise ValueError("Each entry needs a name and finite DD2 coordinates.")
        try:
            entry = subprocess.run(
                [lua, str(TOOLS / "verify_entries.lua"), str(RUNTIME / "ConceptZones/collision.lua"),
                 str(collider), *map(str, coordinates)],
                check=True, capture_output=True, text=True,
            )
        except subprocess.CalledProcessError as error:
            raise ValueError(f"Entry {name!r} failed collision checks. {error.stderr.strip()}") from error
        result.append({"name": name, "map": map_id, "x": coordinates[0],
                       "y": float(entry.stdout.strip()), "z": coordinates[2]})
    return result


def create_overlay(args):
    map_id = args.map_id
    if not MAP_ID.fullmatch(map_id) or map_id in {"main", "gbmap"}:
        raise ValueError("Choose a new map ID with lowercase letters, digits and underscores.")
    if args.output.exists():
        raise ValueError(f"Choose a new output directory. {args.output} already exists.")
    source = args.build.resolve(strict=True) / map_id
    parts = read_json(source / "parts.json")
    if not isinstance(parts, list) or not parts:
        raise ValueError("The compiler did not produce any render parts.")
    seen = set()
    resources = []
    root = f"concept_zones/{map_id}"
    for row in parts:
        stem = row["name"]
        bounds = (row[k] for k in ("min_x", "min_z", "max_x", "max_z"))
        if not PART.fullmatch(stem) or stem in seen or not all(math.isfinite(value) for value in bounds):
            raise ValueError(f"Invalid or duplicate render part {stem!r}.")
        resources.extend(required(source / f"{stem}{extension}") for extension in EXTENSIONS)
        row["path"] = f"{root}/{stem}"
        seen.add(stem)
    collider = required(source / f"{map_id}.mcol.29030")
    archive = required(source.parent / f"ConceptZones_{map_id}_Floor.pak")
    manifest = (read_json(args.base_manifest) if args.base_manifest else
                {"maps": {}, "entries": []})
    if any(existing.casefold() == map_id for existing in manifest["maps"]):
        raise ValueError(f"Map ID {map_id!r} is already used in the base manifest.")
    entries = verified_entries(args.entry, map_id, collider, args.lua)
    taken_names = {entry["name"].casefold() for entry in manifest["entries"]}
    for entry in entries:
        name = entry["name"].casefold()
        if name in taken_names:
            raise ValueError(f"Entry name {entry['name']!r} is already in use.")
        taken_names.add(name)
    manifest["maps"][map_id] = {
        "parts": parts, "collision": f"{root}/{collider.name}", "floor_prefab": f"{root}/{map_id}-floor.pfb",
    }
    manifest["entries"].extend(entries)

    output = args.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".dd2-preview-", dir=output.parent) as temp:
        overlay = Path(temp) / "overlay"
        native = overlay / "natives/stm" / root
        native.mkdir(parents=True)
        for path in [*resources, collider]:
            shutil.copy2(path, native)
        textures = list((source / "textures").glob("*.tex.251211553"))
        if textures:
            texture_dir = native / "textures"
            texture_dir.mkdir()
            for texture in textures:
                shutil.copy2(required(texture), texture_dir)
        (overlay / "pak_mods").mkdir()
        shutil.copy2(archive, overlay / "pak_mods")
        autorun = overlay / "reframework/autorun"
        (autorun / "ConceptZones").mkdir(parents=True)
        shutil.copy2(required(RUNTIME / "ConceptZones/collision.lua"), autorun / "ConceptZones")
        shutil.copy2(required(RUNTIME / "concept_zones.lua"), autorun)
        data = overlay / "reframework/data/concept_zones"
        data.mkdir(parents=True)
        (data / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        if output.exists():
            raise ValueError(f"{output} already exists.")
        overlay.rename(output)
    print(f"Staged {len(parts)} render parts and {len(entries)} verified entries at {output}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path, help="Parent directory of compiled native map build")
    parser.add_argument("output", type=Path, help="New directory for the staged preview overlay")
    parser.add_argument("--map-id", required=True)
    parser.add_argument("--entry", action="append", nargs=4, required=True,
                        metavar=("NAME", "X", "Y", "Z"), help="Test spawn in DD2 map metres. May be repeated.")
    parser.add_argument("--base-manifest", type=Path, help="Existing Concept Zones manifest to extend")
    parser.add_argument("--lua", default="lua", help="Path to Lua 5.4 executable")
    args = parser.parse_args()
    try:
        create_overlay(args)
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
