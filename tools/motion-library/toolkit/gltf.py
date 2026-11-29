"""glTF 2.0 skeletal TRS import and embedded-buffer animation export."""

import base64
import json
import struct
from collections import deque
from urllib.parse import unquote, urlsplit

import numpy as np

from .model import DEFAULTS, WIDTHS, Clip, Document, Joint, Track, validate


def container(raw):
    if raw[:4] != b"glTF":
        return json.loads(raw), None
    if len(raw) < 20 or raw[16:20] != b"JSON" or struct.unpack_from("<II", raw, 4) != (2, len(raw)):
        raise ValueError("Invalid GLB 2 header.")
    chunks = {}
    offset = 12
    while offset < len(raw):
        size, kind = struct.unpack_from("<I4s", raw, offset)
        offset += 8
        if size % 4 or offset + size > len(raw) or kind in chunks:
            raise ValueError("Invalid GLB chunk.")
        chunks[kind] = raw[offset:offset + size]
        offset += size
    return json.loads(chunks[b"JSON"]), chunks.get(b"BIN\x00")


def item_at(values, index, label):
    if type(index) is not int or not 0 <= index < len(values):
        raise ValueError(f"Invalid glTF {label} index.")
    return values[index]


def joint_hierarchy(nodes, included=None):
    if not 0 < len(nodes) <= 4096:
        raise ValueError("glTF must contain 1–4096 nodes.")
    parents = {}
    for index, node in enumerate(nodes):
        for child in node.get("children", []):
            if type(child) is not int or not 0 <= child < len(nodes) or child in parents:
                raise ValueError("glTF nodes must form a tree or forest.")
            parents[child] = index
    ordered = deque(index for index in range(len(nodes)) if index not in parents)
    hierarchy = []
    while ordered:
        index = ordered.popleft()
        hierarchy.append(index)
        ordered.extend(nodes[index].get("children", []))
    if len(hierarchy) != len(nodes):
        raise ValueError("glTF node hierarchy contains a cycle.")
    included = set(hierarchy) if included is None else set(included)
    for index in tuple(included):
        if type(index) is not int or not 0 <= index < len(nodes):
            raise ValueError("Invalid glTF skin joint.")
        while index in parents:
            index = parents[index]
            included.add(index)
    order = [index for index in hierarchy if index in included]
    indices = {index: ordinal for ordinal, index in enumerate(order)}
    if any("matrix" in nodes[index] for index in order):
        raise ValueError("Export the rig with local TRS transforms instead of node matrices.")
    joints = [Joint(nodes[index].get("name") or f"Node {index}", indices.get(parents.get(index)),
                    **{key: tuple(nodes[index].get(key, fallback)) for key, fallback in DEFAULTS.items()})
              for index in order]
    return joints, indices


def read_buffer(data, binary, external, buffers, buffer_index):
    if buffer_index not in buffers:
        entry = item_at(data["buffers"], buffer_index, "buffer")
        if entry["byteLength"] <= 0:
            raise ValueError("Invalid glTF buffer length.")
        uri = entry.get("uri")
        if uri is None:
            content = binary if buffer_index == 0 else None
        elif uri.startswith(("data:application/octet-stream;base64,", "data:application/gltf-buffer;base64,")):
            content = base64.b64decode(uri.split(",", 1)[1], validate=True)
        else:
            parts = urlsplit(uri)
            component = unquote(parts.path)
            if (parts.scheme or parts.netloc or parts.query or parts.fragment
                    or component in {"", ".", ".."} or any(mark in component for mark in "/\\:")):
                raise ValueError("Supply animation buffers from the same folder as the glTF file.")
            content = external.get(component)
        if content is None or len(content) < entry["byteLength"]:
            raise ValueError(f"Missing or truncated animation buffer {uri or buffer_index}.")
        buffers[buffer_index] = memoryview(content)[:entry["byteLength"]]
    return buffers[buffer_index]


def load(raw, name, external):
    data, binary = container(raw)
    if data["asset"]["version"] != "2.0" or data.get("extensionsRequired"):
        raise ValueError("Expected core glTF 2.0 without required extensions.")
    skins = data.get("skins", [])
    if len(skins) > 1:
        raise ValueError("Import one skin at a time.")
    joints, indices = joint_hierarchy(data.get("nodes", []), skins[0]["joints"] if skins else None)

    buffers = {}
    accessors = {}
    def accessor(index, width):
        if (index, width) in accessors:
            return accessors[index, width]
        item = item_at(data["accessors"], index, "accessor")
        count = item["count"]
        if (item["componentType"] != 5126 or "sparse" in item or item.get("normalized")
                or item["type"] != {1: "SCALAR", 3: "VEC3", 4: "VEC4"}[width]
                or not 0 < count * width <= 2_000_000):
            raise ValueError("Unsupported glTF animation accessor.")
        view = item_at(data["bufferViews"], item["bufferView"], "buffer view")
        if "byteStride" in view:
            raise ValueError("Animation buffer view must be tightly packed.")
        content = read_buffer(data, binary, external, buffers, view["buffer"])
        view_offset, item_offset = view.get("byteOffset", 0), item.get("byteOffset", 0)
        if (min(view_offset, item_offset) < 0 or (view_offset + item_offset) % 4
                or item_offset + count * width * 4 > view["byteLength"]
                or view_offset + view["byteLength"] > len(content)):
            raise ValueError("Animation accessor exceeds its buffer view or is misaligned.")
        array = np.frombuffer(content, "<f4", count * width, view_offset + item_offset)
        result = array.tolist() if width == 1 else array.reshape(count, width).tolist()
        accessors[index, width] = result
        return result

    clips = []
    warnings = []
    components = 0
    for ordinal, animation in enumerate(data.get("animations", [])):
        tracks = []
        extra = animation.get("extras")
        metadata = extra.get("retargetingToolkit", {}) if isinstance(extra, dict) else {}
        for channel in animation["channels"]:
            target = channel["target"]
            node, path = target.get("node"), target["path"]
            if path == "weights" or node not in indices:
                warnings.append(f"Skipped an out-of-scope {path} track in clip {ordinal + 1}.")
                continue
            sampler = item_at(animation["samplers"], channel["sampler"], "sampler")
            times = accessor(sampler["input"], 1)
            values = accessor(sampler["output"], WIDTHS[path])
            components += len(times) + len(values) * WIDTHS[path]
            if components > 3_000_000:
                raise ValueError("glTF animation exceeds the decoded key budget.")
            tracks.append(Track(indices[node], path, times, values, sampler.get("interpolation", "LINEAR")))
        root = indices.get(metadata.get("rootNode"))
        clips.append(Clip(animation.get("name") or f"Animation {ordinal + 1}", tracks,
                          metadata.get("fps"), root, metadata.get("events", [])))
    provenance = {"name": name, "format": "GLB" if raw[:4] == b"glTF" else "glTF", "warnings": warnings}
    extra = data.get("extras")
    if isinstance(extra, dict):
        metadata = extra.get("retargetingToolkit")
        if isinstance(metadata, dict) and isinstance(metadata.get("provenance"), dict):
            provenance["embeddedProvenance"] = metadata["provenance"]
    return validate(Document(joints, clips, provenance))


def dump(document):
    validate(document)
    views, accessors, animations = [], [], []
    buffer = bytearray()

    def pack(values, width, is_time=False):
        array = np.asarray(values, dtype="<f4")
        if not np.isfinite(array).all() or is_time and np.any(np.diff(array) <= 0):
            raise ValueError("Keys cannot be represented in glTF float32.")
        view = len(views)
        raw = array.tobytes()
        views.append({"buffer": 0, "byteOffset": len(buffer), "byteLength": len(raw)})
        buffer.extend(raw)
        item = {"bufferView": view, "componentType": 5126, "count": len(values),
                "type": {1: "SCALAR", 3: "VEC3", 4: "VEC4"}[width]}
        if is_time:
            item.update(min=[float(array[0])], max=[float(array[-1])])
        accessors.append(item)
        return len(accessors) - 1

    nodes = [{"name": joint.name, **{key: getattr(joint, key) for key in DEFAULTS}}
             for joint in document.joints]
    roots = []
    for index, joint in enumerate(document.joints):
        if joint.parent is None:
            roots.append(index)
        else:
            nodes[joint.parent].setdefault("children", []).append(index)
    for clip in document.clips:
        if not clip.tracks:
            raise ValueError(f"{clip.name} has no skeletal channels to export.")
        samplers, channels = [], []
        for track in clip.tracks:
            channels.append({"sampler": len(samplers), "target": {"node": track.joint, "path": track.path}})
            samplers.append({"input": pack(track.times, 1, True), "output": pack(track.values, WIDTHS[track.path]),
                             "interpolation": track.interpolation})
        animations.append({"name": clip.name, "channels": channels, "samplers": samplers,
                           "extras": {"retargetingToolkit": {"fps": clip.fps, "rootNode": clip.root,
                                                             "events": clip.events}}})
    result = {"asset": {"version": "2.0", "generator": "Animation Retargeting Toolkit"},
              "scene": 0, "scenes": [{"nodes": roots}], "nodes": nodes,
              "extras": {"retargetingToolkit": {"provenance": document.provenance}}}
    if animations:
        result.update(animations=animations, accessors=accessors, bufferViews=views,
                      buffers=[{"byteLength": len(buffer), "uri": "data:application/octet-stream;base64,"
                                + base64.b64encode(buffer).decode("ascii")}])
    return json.dumps(result, allow_nan=False, separators=(",", ":")).encode()
