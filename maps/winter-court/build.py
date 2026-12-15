"""Build the standalone Winter Court release from the verified Breeze installation."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

from install import (ART, AUTO, CHECKSUMS, DATA, DLC, EMISSION, FIRE, GUIDE, HALL,
                     LIGHTS, LOADER, NATIVE, SHARED, SOURCE_MDF, TREES, digest,
                     payload_allowed, read_json, safe_path, verify_package)

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "tools/motion-library/viewer_codecs"))
from mdf_re import read_mdf
from pak import Pak, game_pak_paths

ARCHIVE = "Winter-Court-DD2-1.0.0.zip"
INVENTORY = "DD2SceneKit/concept/staging/winter-court/breeze/active-inventory.json"
# Both were retired by the paired, single-tree layout.
OBSOLETE = {DATA + "winter_halls_trees.json", AUTO + "zz_winter_garlands.lua"}
OLD_SAMPLE = "holiday_photo/textures/arbor_fireglass_emission.tex"


def lamp_mask():
    """Author a linear RGBA8 light falloff centred on the strand's sample UV."""
    size = 64
    # The light meshes sample the centre of pixel (33,38). Each mip is
    # box-filtered directly from the full-resolution linear intensity field.
    high = [[round(82 + 133 * max(0, 1 - ((x-33)**2 + (y-38)**2)/625)**2)
             for x in range(size)] for y in range(size)]
    header = struct.pack("<4sIHHHBBII16s", b"TEX\0", 251211553, size, size, 1, 1, 112,
                         28, 0xFFFFFFFF, bytes(16))
    table, pixels = bytearray(), bytearray()
    for level in range(7):
        width, footprint = size >> level, 1 << level
        pitch = 256
        table.extend(struct.pack("<QII", len(header)+112+len(pixels), pitch, pitch*width))
        for y in range(0, size, footprint):
            for x in range(0, size, footprint):
                total = sum(sum(row[x:x+footprint]) for row in high[y:y+footprint])
                v = round(total/(footprint**2))
                pixels.extend((v, v, v, 255))
            pixels.extend(bytes(pitch - width*4))
    return header + table + pixels


def rebind_strand(raw):
    # In-place string replacement preserves the slot table, property layout,
    # all UVs and the original material tuning. Only the staged copy changes.
    old = (OLD_SAMPLE + "\0").encode("utf-16-le")
    new = (EMISSION + "\0").encode("utf-16-le")
    if len(old) != len(new) or raw.count(old) != 1 or sha256(raw).hexdigest() != SOURCE_MDF:
        raise ValueError("Unknown strand material, review its emission path.")
    data = raw.replace(old, new)
    samples = [mat.textures.get("EmissionMap") for mat in read_mdf(data)]
    if samples[:5] != [EMISSION]*5 or len(samples) != 6 or samples[-1] == EMISSION:
        raise ValueError("The five strands and wire are not correctly assigned.")
    return data


def check_references(game, payload):
    """Resolve every material texture and all three native tree variants."""
    textures = set()
    for path in (payload / NATIVE / HALL).rglob("*.mdf2.51"):
        for mat in read_mdf(path.read_bytes()):
            textures.update(texture for texture in mat.textures.values() if texture)
    local = {NATIVE + t + ".251211553" for t in textures if t.startswith(HALL)}
    if local != ART | {FIRE}:
        raise ValueError("Missing artwork or unresolved strand emission map.")
    stock = {NATIVE + t + ".251211553" for t in textures if not t.startswith(HALL)}
    layout = read_json((payload / TREES).read_bytes())
    for cell in layout["cells"]:
        for part in cell["parts"]:
            if part.get("stock_foliage"):
                stock.add(NATIVE + part["mesh_path"] + ".260421070")
                stock.add(NATIVE + part["material_path"] + ".51")
    for path in reversed(game_pak_paths(game)):
        if path.parent == game or path == game / DLC:
            archive = Pak(path)
            stock = {name for name in stock if not archive.has(name)}
            if not stock:
                break
    if stock:
        raise ValueError(f"Resource dependencies outside DD2 and the expansion: {sorted(stock)}")


def check_scripts(package):
    payload = package / "payload"
    # Verify every file can be loaded by Lua without executing game code.
    names = [p.relative_to(payload).as_posix() for p in (payload / AUTO).rglob("*.lua")]
    check = 'for n in io.lines() do assert(loadfile(n)) end'
    subprocess.run(["lua", "-e", check], cwd=payload, text=True, input="\n".join(names)+"\n", check=True)
    loader = (payload / LOADER).read_text(encoding="utf-8-sig")
    markers = ('merge_zone_manifest("concept_zones/winter_court_manifest.json")',
               'run.map.winter_breeze == 1', 'speedtree.stream_court(',
               'require, "FoliageStudio/zone_bridge"', 'foliage_bridge.provider')
    if not all(marker in loader for marker in markers):
        raise ValueError("Expected the paired-canopy version of the Concept Zones loader.")
    # Preview the manifest overlay with a pre-existing map.
    bootstrap = loader.split("if not manifest then return end", 1)[0]
    mock = """
local json={load_file=function(path)
 if path=='concept_zones/manifest.json' then return {maps={other={}}, entries={{map='other'}}} end
 if path=='concept_zones/winter_court_manifest.json' then
   return {maps={winter_halls={}}, entries={{map='winter_halls'}}}
 end
end}
"""
    subprocess.run(["lua", "-"], input=mock+bootstrap+
                   'assert(manifest.maps.other and manifest.maps.winter_halls and #manifest.entries==2)',
                   text=True, check=True)
    for name in names:
        raw = (payload / name).read_text(encoding="utf-8-sig")
        # Other zones can have optional, lazily loaded modules.
        for module in re.findall(r'^.*?require\("((?:ConceptZones|FoliageStudio)/[^"]+)"\)',
                                 raw if name != LOADER else raw.split("local run, request")[0], re.M):
            if AUTO + module + ".lua" not in names:
                raise ValueError(f"Missing dependency {module} for {name}")


def stage(game, package, inventory):
    snapshot = read_json(inventory.read_bytes())
    if len(snapshot) != 2086 or not OBSOLETE <= snapshot.keys() or not ART <= snapshot.keys():
        raise ValueError("Expected the complete installed Breeze inventory.")
    payload = package / "payload"
    rewritten = 0
    for name in sorted(snapshot.keys() | SHARED):
        if not payload_allowed(name) and name not in OBSOLETE:
            raise ValueError(f"Unexpected file {name}")
        source = safe_path(game, name)
        if name in OBSOLETE:
            if digest(source) != snapshot[name]:
                raise ValueError(f"Inventory mismatch for {name}")
            continue
        dest = payload / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, dest)
        if digest(dest) != (snapshot[name] if name in snapshot else digest(source)):
            raise ValueError(f"Source differs from the inventory for {name}")
        if name.startswith(NATIVE + HALL + "breeze/garland_") and name.endswith(".mdf2.51"):
            dest.write_bytes(rebind_strand(dest.read_bytes()))
            rewritten += 1
        if name.endswith((".lua", ".json")) and re.search(
                rb"[a-zA-Z]:[\\/]|\b(?:Users|AppData)[\\/]|(?:https?|file)://", dest.read_bytes(), re.I):
            raise ValueError(f"Review local or external reference in {name}")
    if rewritten != 386:
        raise ValueError(f"Expected 386 strand materials, got {rewritten}")
    (payload / FIRE).write_bytes(lamp_mask())
    check_scripts(package)
    check_references(game, payload)
    for name in ("install.py", "INSTALL.md"):
        shutil.copyfile(HERE / name, package / name)
    records = {file.relative_to(package).as_posix(): {"bytes": file.stat().st_size, "sha256": digest(file)}
               for file in sorted(package.rglob("*")) if file.is_file()}
    (package / CHECKSUMS).write_text(
        json.dumps({"version": 1, "files": records}, indent=2) + "\n", encoding="utf-8")
    verify_package(package)
    print(f"Verified {len(records)} files. All {len(ART)} original art textures match the inventory.", flush=True)


def build(game, output, inventory):
    if not (game / "DD2.exe").is_file():
        raise ValueError("Choose the reference installation containing DD2.exe.")
    output.mkdir(parents=True, exist_ok=True)
    archive = output / ARCHIVE
    checksum = output / (ARCHIVE + ".sha256")
    if archive.exists() or checksum.exists():
        raise ValueError(f"Choose a fresh output directory. {ARCHIVE} already exists.")
    with tempfile.TemporaryDirectory(prefix="winter-build-", dir=output) as work:
        root = Path(work)
        package = root / "package"
        package.mkdir()
        stage(game, package, inventory)
        pending = root / ARCHIVE
        with ZipFile(pending, "x", ZIP_DEFLATED, compresslevel=5) as zip_file:
            for file in sorted(package.rglob("*")):
                if file.is_file():
                    zip_file.write(file, file.relative_to(package).as_posix())
        with ZipFile(pending) as zip_file:
            bad = zip_file.testzip()
            if bad:
                raise ValueError(f"ZIP readback failed for {bad}.")
        value = digest(pending)
        signature = root / checksum.name
        signature.write_text(f"{value}  {ARCHIVE}\n", encoding="ascii")
        pending.rename(archive)
        signature.rename(checksum)
    print(f"{archive} ({archive.stat().st_size:,} bytes)\nSHA-256 {value}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, help="Verified Winter Court reference installation")
    parser.add_argument("output", type=Path, help="Destination for ZIP and SHA-256")
    parser.add_argument("--inventory", type=Path, help="Override the Breeze installed inventory location")
    args = parser.parse_args()
    try:
        game = args.game.resolve(strict=True)
        build(game, args.output.resolve(), args.inventory or game / INVENTORY)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as problem:
        parser.exit(1, f"{problem}\n")
