"""Adapt already decoded, locally supplied DDON motion data."""

from hashlib import sha256

import numpy as np

from .dense_glb import accessor
from .gltf import container, joint_hierarchy
from .model import Clip, Document, Track, WIDTHS, validate


def document(gltf, binary, animation, events, provenance):
    nodes = gltf["nodes"]
    channel_nodes = {channel["target"]["node"] for channel in animation["channels"]}
    included = channel_nodes.union(*(skin["joints"] for skin in gltf.get("skins", [])))
    joints, indices = joint_hierarchy(nodes, included)
    tracks = []
    for channel in animation["channels"]:
        target = channel["target"]
        path = target["path"]
        if path not in WIDTHS:
            raise ValueError(f"DDON bridge does not support the {path} channel.")
        sampler = animation["samplers"][channel["sampler"]]
        times = accessor(gltf, binary, sampler["input"])[:, 0]
        values = accessor(gltf, binary, sampler["output"])
        interpolation = sampler.get("interpolation", "LINEAR")
        if interpolation not in {"LINEAR", "STEP"}:
            raise ValueError(f"DDON bridge does not support {interpolation} interpolation.")
        if path == "rotation":
            # Use the same unit-quaternion projection as the existing DDON preview.
            norms = np.linalg.norm(values, axis=1, keepdims=True)
            if np.any(norms == 0):
                raise ValueError("Decoded DDON rotation contains a zero quaternion.")
            values /= norms
        tracks.append(Track(indices[target["node"]], path, times.tolist(), values.tolist(), interpolation))
    root = next((index for index, joint in enumerate(joints) if joint.name == "reference"), None)
    events = [{**event, "name": f'DDON event group {event["group"]}'} for event in events]
    return Document(joints, [Clip(animation["name"], tracks, root=root, events=events)], provenance)



def load(raw, name):
    gltf, binary = container(raw)
    if binary is None or gltf["asset"]["version"] != "2.0" or not gltf.get("animations"):
        raise ValueError("Choose a decoded DDON motion GLB with animation data.")
    if "KHR_mesh_quantization" not in gltf.get("extensionsUsed", []) or not any(
        skin.get("name") == "Animation Group" for skin in gltf.get("skins", [])
    ):
        raise ValueError("This GLB does not identify the expected Revil DDON motion layout.")
    clips = gltf["animations"]
    if len(clips) > 1024:
        raise ValueError("The DDON motion list exceeds the clip limit.")
    components = 0
    for animation in clips:
        for channel in animation["channels"]:
            sampler = animation["samplers"][channel["sampler"]]
            width = WIDTHS[channel["target"]["path"]]
            for direction, size in (("input", 1), ("output", width)):
                index = sampler[direction]
                if type(index) is not int or not 0 <= index < len(gltf["accessors"]):
                    raise ValueError("Invalid DDON accessor index.")
                entry = gltf["accessors"][index]
                if type(entry["count"]) is not int or entry["count"] <= 0:
                    raise ValueError("Invalid DDON accessor count.")
                if entry["type"] != {1: "SCALAR", 3: "VEC3", 4: "VEC4"}[size]:
                    raise ValueError("Unexpected DDON channel width.")
                components += entry["count"] * size
                if components > 3_000_000:
                    raise ValueError("The DDON file exceeds the decoded key budget.")
    provenance = {"format": "DDON via decoded Revil GLB", "name": name,
                  "sha256": sha256(raw).hexdigest(),
                  "warnings": ["The GLB carries animation tracks. Native LMT event records are separate."]}
    decoded = [document(gltf, binary, clip, [], provenance) for clip in clips]
    rig = decoded[0].joints
    if any(item.joints != rig for item in decoded):
        raise ValueError("The motion list contains more than one rig layout. Export each rig separately.")
    return validate(Document(rig, [item.clips[0] for item in decoded], provenance))
