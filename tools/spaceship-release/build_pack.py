"""Package a staged public Spaceship overlay for the Windows installer."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile


TOOLS = Path(__file__).resolve().parent
REPO = TOOLS.parents[1]
PAYLOAD = REPO / "payload"
MAP = "myproject2_spaceship"
DATA = "reframework/data/concept_zones"
AUTORUN = "reframework/autorun"
FLOOR = "pak_mods/ConceptZones_myproject2_spaceship_public_Floor.pak"
COLLIDER = "concept_zones/myproject2_spaceship_public/myproject2_spaceship_public.mcol.29030"


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def runtime_files():
    manifest = read_json(PAYLOAD / DATA / "manifest.json")
    entries = [entry for entry in manifest["entries"] if entry["map"] == MAP]
    if len(entries) != 1 or not manifest["maps"][MAP]["parts"]:
        raise ValueError("The Spaceship map definition is incomplete.")
    filtered = {"maps": {MAP: manifest["maps"][MAP]}, "entries": entries}
    yield f"{DATA}/manifest.json", (json.dumps(filtered, indent=2) + "\n").encode()

    paths = [PAYLOAD / AUTORUN / "concept_zones.lua", PAYLOAD / AUTORUN / "ConceptZones/collision.lua"]
    paths += sorted((PAYLOAD / AUTORUN / "ConceptZones").glob("spaceship_*.lua"))
    paths += sorted((PAYLOAD / DATA).glob("spaceship*.json"))
    for path in paths:
        yield path.relative_to(PAYLOAD).as_posix(), path.read_bytes()


def pack(overlay, output, framework):
    manifest = read_json(overlay / DATA / "manifest.json")
    if set(manifest["maps"]) != {MAP} or manifest["maps"][MAP]["collision"] != COLLIDER:
        raise ValueError("Expected the standalone public Spaceship overlay.")

    prefix = "natives/stm/concept_zones/"
    render_folder = re.compile(r"myproject2_spaceship(?:_public(?:_foliage_[a-z0-9_]+)?)?")
    runtime = {"reframework/autorun/concept_zones.lua", "reframework/autorun/ConceptZones/collision.lua"}
    runtime.update(path.relative_to(overlay).as_posix() for path in
                   (overlay / AUTORUN / "ConceptZones").glob("spaceship_*.lua"))
    runtime.update(path.relative_to(overlay).as_posix() for path in (overlay / DATA).glob("spaceship*.json"))
    runtime.add(f"{DATA}/manifest.json")
    if (not (overlay / FLOOR).is_file() or not (overlay / "natives/stm" / COLLIDER).is_file()
            or not (overlay / AUTORUN / "ConceptZones/spaceship_planter_lanterns.lua").is_file()
            or "reframework/autorun/ConceptZones/spaceship_rex_orbs.lua" in runtime):
        raise ValueError("Public collision or lantern resources are incomplete.")

    assets = []
    for path in sorted(overlay.rglob("*")):
        if path.is_dir():
            continue
        name = path.relative_to(overlay).as_posix()
        is_native = (name.startswith(prefix) and render_folder.fullmatch(name.split("/")[3])
                     and name.endswith((".mesh.260421070", ".mdf2.51", ".tex.251211553", ".mcol.29030")))
        if not path.resolve().is_relative_to(overlay) or not (name in runtime or name == FLOOR or is_native):
            raise ValueError(f"Unexpected file in the public Spaceship overlay {name}.")
        assets.append((name, path, path.stat().st_size))

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".spaceship-", dir=output.parent) as staging:
        pending = Path(staging) / output.name
        checksums = []
        with ZipFile(pending, "x", compression=ZIP_DEFLATED, compresslevel=1) as archive:
            for name in ("INSTALL.md", "Install-Spaceship.ps1"):
                archive.write(TOOLS / name, name)
            for name in ("LICENSE", "dinput8.dll"):
                archive.write(framework / name, f"prerequisites/REFramework/{name}")
            for name, path, size in assets:
                name = f"payload/{name}"
                digest = sha256()
                written = 0
                with path.open("rb") as source, archive.open(name, "w") as target:
                    while chunk := source.read(1024 * 1024):
                        target.write(chunk)
                        digest.update(chunk)
                        written += len(chunk)
                if written != size:
                    raise ValueError(f"Spaceship asset {name} changed during packaging.")
                checksums.append(f"{digest.hexdigest()} *{name}\n")
            archive.writestr("files.sha256", "".join(checksums))
        pending.rename(output)
    print(f"Packed {len(assets) - len(runtime)} native assets and {len(runtime)} runtime files into {output}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("overlay", type=Path, help="Staged public Spaceship overlay")
    parser.add_argument("output", type=Path, help="New ZIP archive path")
    parser.add_argument("--reframework", type=Path, required=True, help="Official DD2-compatible dinput8.dll and MIT LICENSE")
    args = parser.parse_args()
    output = args.output.resolve()
    if output.exists():
        parser.error(f"The output already exists at {output}.")
    try:
        pack(args.overlay.resolve(strict=True), output, args.reframework.resolve(strict=True))
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
