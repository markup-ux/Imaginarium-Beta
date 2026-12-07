"""Snapshot the installed, verified The Nest map into a portable release ZIP."""

import argparse
import json
from pathlib import Path
import shutil
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

from install import CHECKSUMS, FRAGMENT, MANIFEST, MODULES, REQUIRED_PAYLOAD, digest, verify_package


# The shared loader imports these at startup, before it reads a map selection.
SHARED = (
    "fall_protection", "spaceship_arena", "spaceship_deck_boundary", "spaceship_rex_orbs",
    "spaceship_foliage_brush", "spaceship_stair_lighting", "bastok_stair_lights",
    "bastok_nook_rug", "bastok_ring_editor", "bastok_transport", "carriage_collision",
    "bastok_staff_workers", "bastok_staff_routes", "bastok_staff_motion", "bastok_kitchen",
    "bastok_doors", "bastok_chests", "bastok_carriage_camera", "bastok_ride_timing",
)
PAYLOAD = REQUIRED_PAYLOAD | {MODULES + module + ".lua" for module in SHARED}
ARCHIVE_NAME = "The-Nest-DD2-1.0.0.zip"


def write_json(path, content):
    path.write_text(json.dumps(content, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def build(game, output):
    if not (game / "DD2.exe").is_file():
        raise ValueError("Choose the live reference DD2 installation containing DD2.exe.")
    manifest = json.loads((game / MANIFEST).read_text(encoding="utf-8-sig"))
    fragment = {
        "maps": {"homepoint47": manifest["maps"]["homepoint47"]},
        "entries": [entry for entry in manifest["entries"] if entry["map"] == "homepoint47"],
    }
    output.mkdir(parents=True, exist_ok=True)
    archive = output / ARCHIVE_NAME
    checksum = output / (ARCHIVE_NAME + ".sha256")
    if archive.exists() or checksum.exists():
        raise ValueError(f"Choose a fresh output directory. {ARCHIVE_NAME} already exists.")
    with tempfile.TemporaryDirectory(prefix="nest-build-", dir=output) as build_path:
        root = Path(build_path)
        package = root / "package"
        package.mkdir()
        for member in sorted(PAYLOAD):
            source = game / member
            target = package / "payload" / member
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
        write_json(package / FRAGMENT, fragment)
        inventory = {}
        for relative in sorted({FRAGMENT} | {"payload/" + member for member in PAYLOAD}):
            path = package / relative
            inventory[relative] = {"bytes": path.stat().st_size, "sha256": digest(path)}
        write_json(package / CHECKSUMS, {"version": 1, "files": inventory})
        for name in ("install.py", "INSTALL.md"):
            shutil.copyfile(Path(__file__).with_name(name), package / name)
        verify_package(package)
        pending = root / ARCHIVE_NAME
        with ZipFile(pending, "w", ZIP_DEFLATED, compresslevel=6) as zip_file:
            for path in sorted(package.rglob("*")):
                if path.is_file():
                    zip_file.write(path, path.relative_to(package).as_posix())
        with ZipFile(pending) as zip_file:
            corrupt = zip_file.testzip()
            if corrupt is not None:
                raise ValueError(f"ZIP verification failed for {corrupt}.")
        archive_tmp_hash = digest(pending)
        pending_checksum = root / checksum.name
        pending_checksum.write_text(f"{archive_tmp_hash}  {archive.name}\n", encoding="ascii")
        pending.rename(archive)
        pending_checksum.rename(checksum)
    print(f"{archive} ({archive.stat().st_size:,} bytes)")
    print(f"SHA-256 {archive_tmp_hash}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, help="Reference DD2 directory with The Nest installed")
    parser.add_argument("output", type=Path, help="Output directory for the release ZIP and checksum")
    args = parser.parse_args()
    try:
        build(args.game.resolve(strict=True), args.output.resolve())
    except (KeyError, OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
