"""Check Imaginarium Beta dependencies without changing the DD2 installation."""

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath


def resolve_dependency(name, game, assets):
    relative = PurePosixPath(name)
    if relative.is_absolute() or "\\" in name or ".." in relative.parts:
        raise ValueError("Unsafe dependency path")
    base = game
    if (assets and relative.parts[0] in {"natives", "pak_mods"}
            and assets.joinpath(*relative.parts).is_file()):
        base = assets
    path = base.joinpath(*relative.parts).resolve()
    if not path.is_relative_to(base):
        raise ValueError("A dependency resolves outside the test installation")
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, help="Path to the test DD2 installation")
    parser.add_argument("--assets", type=Path, help="Directory with separate native assets or PAKs")
    parser.add_argument("--profile", action="store_true", help="Also check exact installed framework dependencies")
    args = parser.parse_args()
    game = args.game.resolve(strict=True)
    assets = args.assets.resolve(strict=True) if args.assets else None
    inventory = Path(__file__).with_name("runtime-assets.json")
    dependencies = json.loads(inventory.read_text(encoding="utf-8-sig"))
    if args.profile:
        profile = json.loads(inventory.with_name("reframework-profile.json").read_text(encoding="utf-8"))
        for section in ("autorun", "native_plugins", "base_frameworks_and_addon"):
            dependencies.extend(
                item for item in profile[section] if item["distribution"] != "included overlay"
            )
    missing, different = [], []
    for entry in dependencies:
        name = entry["path"]
        path = resolve_dependency(name, game, assets)
        if not path.is_file():
            if entry.get("archive") and resolve_dependency(entry["archive"], game, assets).is_file():
                continue
            missing.append(name)
        elif entry.get("bytes") is not None and path.stat().st_size != entry["bytes"]:
            different.append(name)
        elif entry.get("sha256") and hashlib.sha256(path.read_bytes()).hexdigest() != entry["sha256"]:
            different.append(name)
    for label, paths in (("Missing", missing), ("Different version", different)):
        for path in paths[:30]:
            print(f"{label}: {path}")
        if len(paths) > 30:
            print(f"{label}: {len(paths) - 30} more")
    print(f"Checked {len(dependencies)} paths. Missing: {len(missing)}. Different version: {len(different)}.")
    return int(bool(missing or different))


if __name__ == "__main__":
    raise SystemExit(main())
