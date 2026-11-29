"""Prepare Unreal GLB geometry and collision subsets for the DD2 compiler."""

import argparse
import json
from pathlib import Path
from collections import defaultdict
import re
import shutil
import struct


GLB_MAGIC = b"glTF"
JSON_CHUNK = b"JSON"
CORE_SURFACE = re.compile(r"ground|floor|landscape|terrain|bridge|stair|road|wall", re.IGNORECASE)


def read_graph(stream):
    magic, version, length = struct.unpack("<4sII", stream.read(12))
    json_size, identifier = struct.unpack("<I4s", stream.read(8))
    if magic != GLB_MAGIC or version != 2 or identifier != JSON_CHUNK:
        raise ValueError("Expected the Unreal exporter to produce a GLB 2.0 file.")
    payload = stream.read(json_size)
    return json.loads(payload), length - 20 - json_size


def source_collision(level, infer_surfaces):
    return {
        row["name"]
        for row in level["actors"]
        if any("QUERY_AND_PHYSICS" in part["collision"]
               for part in row["static_meshes"])
        or row["class"].startswith("/Script/Landscape.Landscape")
        or (infer_surfaces and CORE_SURFACE.search(row["name"]))
    }


def subset_graph(data, active_collision, infer_surfaces=False):
    nodes = data["nodes"]
    count = 0
    output = []

    def visit(index, solid):
        nonlocal count
        source = nodes[index]
        name = source.get("name", "")
        if name.startswith(("InstancedFoliageActor", "FoliageInstancedStaticMeshComponent")):
            return None
        solid = (solid or active_collision is None or name in active_collision
                 or (infer_surfaces and bool(CORE_SURFACE.search(name))))
        children = [item for child in source.get("children", []) if (item := visit(child, solid)) is not None]
        node = dict(source)
        node.pop("extensions", None)
        if not solid:
            node.pop("mesh", None)
        if "mesh" not in node and not children:
            return None
        node["children"] = children
        if "mesh" in node:
            count += 1
        output.append(node)
        return len(output) - 1

    scene = data["scenes"][data.get("scene", 0)]
    roots = [item for root in scene["nodes"] if (item := visit(root, False)) is not None]
    if not count:
        raise ValueError("No geometry matched the requested subset.")
    data["nodes"] = output
    data["scenes"] = [{"nodes": roots}]
    data["scene"] = 0
    for i, material in enumerate(data.get("materials", [])):
        if not material.get("name"):
            material["name"] = f"ConceptSource_{i:04d}"
    for entry in ("animations", "cameras", "skins"):
        data.pop(entry, None)
    return count


def write_subset(source, output, solid, level=None, infer_surfaces=False):
    with source.open("rb") as src:
        data, tail = read_graph(src)
        count = subset_graph(data, solid, infer_surfaces)
        payload = json.dumps(data, separators=(",", ":")).encode()
        payload += b" " * ((-len(payload)) % 4)
        with output.open("wb") as dst:
            dst.write(struct.pack("<4sIII4s", GLB_MAGIC, 2, 20 + len(payload) + tail, len(payload), JSON_CHUNK))
            dst.write(payload)
            shutil.copyfileobj(src, dst, length=1024 * 1024)
    if level is not None:
        mapping = defaultdict(set)
        actors = {
            item["name"]: item["static_meshes"][0]["mesh"]
            for item in level["actors"] if len(item["static_meshes"]) == 1
            and not item["static_meshes"][0]["mesh"].startswith("/Game/DD2ConceptExportStage/")
        }
        for node in data["nodes"]:
            asset = actors.get(node.get("name"))
            if not asset or "mesh" not in node:
                continue
            faces = data["meshes"][node["mesh"]]["primitives"]
            for section, face in enumerate(faces):
                if "material" in face:
                    name = data["materials"][face["material"]]["name"]
                    mapping[name].add((asset, section, len(faces)))
        request = {key: sorted(values) for key, values in sorted(mapping.items())}
        output.with_suffix(".texture-request.json").write_text(json.dumps(request), encoding="utf-8")
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scene", type=Path)
    parser.add_argument("inventory", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--level", required=True, help="Exact Unreal package path from inventory.json")
    parser.add_argument("--map-id", required=True, help="Unique DD2 map ID, for example creator_court")
    parser.add_argument("--infer-surfaces", action="store_true",
                        help="Use the floor, road, wall, and terrain name heuristic in addition to Unreal flags")
    args = parser.parse_args()
    if not re.fullmatch(r"[a-z][a-z0-9_]{0,47}", args.map_id) or args.map_id in {"main", "gbmap"}:
        parser.error("Choose a new map ID with lowercase letters, digits and underscores.")
    inventory = json.loads(args.inventory.read_text(encoding="utf-8"))
    level = inventory.get(args.level)
    if not isinstance(level, dict) or "error" in level or level.get("geometry") != args.scene.name:
        parser.error("The requested level did not export this GLB according to inventory.json.")
    visual_path = args.output / f"{args.map_id}.glb"
    collision_path = args.output / f"{args.map_id}-collision.glb"
    if args.scene.resolve() in {visual_path.resolve(), collision_path.resolve()}:
        parser.error("Choose an output directory separate from the Unreal export.")
    args.output.mkdir(parents=True, exist_ok=True)
    visual = write_subset(args.scene, visual_path, None, level)
    collision = write_subset(args.scene, collision_path, source_collision(level, args.infer_surfaces),
                             infer_surfaces=args.infer_surfaces)
    print(f"{args.map_id}: {visual} visual mesh instances and {collision} collision mesh instances")


if __name__ == "__main__":
    main()
