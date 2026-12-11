"""Build the editable Unreal 5.8 Ship Hangar project from the live hangar.

Writes maps/ship-hangar/unreal/ShipHangar with one PNG per surface, the
world-space meshes, and an editor script that imports them on first open.
"""

import json
import shutil
import sys
from pathlib import Path


HERE = Path(__file__).resolve().parent
STAGING = Path(r"D:\SteamLibrary\steamapps\common\Dragons Dogma 2\DD2SceneKit\concept\staging\ship-hangar")
PROJECT = HERE / "unreal" / "ShipHangar"
SURFACES = STAGING / "native" / "surfaces"


def main():
    sys.path.insert(0, str(STAGING))
    from maps_paint import paint_all

    textures = PROJECT / "Content" / "ShipHangar" / "Textures"
    meshes = PROJECT / "SourceArt" / "Meshes"
    if textures.exists():
        shutil.rmtree(textures)
    if meshes.exists():
        shutil.rmtree(meshes)
    textures.mkdir(parents=True)
    meshes.mkdir(parents=True)
    written = paint_all(textures)
    roles = []
    for image in written:
        role = image.stem
        source = SURFACES / role / f"{role}.glb"
        if not source.is_file():
            print("no mesh", role)
            continue
        shutil.copyfile(source, meshes / f"{role}.glb")
        roles.append({"role": role, "texture": f"{role}.png", "mesh": f"{role}.glb", "bytes": image.stat().st_size})
        print(role, image.stat().st_size)
    (PROJECT / "Content" / "ShipHangar" / "roles.json").write_text(
        json.dumps(roles, indent=2) + "\n", encoding="utf-8")
    print(f"Exported {len(roles)} surfaces to {PROJECT}")


if __name__ == "__main__":
    main()
