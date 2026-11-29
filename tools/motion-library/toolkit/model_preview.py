"""Prepare local glTF triangle geometry for the workspace preview."""

import base64
from urllib.parse import unquote, urlsplit

import numpy as np
from scipy.spatial.transform import Rotation

from .gltf import container, item_at, joint_hierarchy, read_buffer


TYPES = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
COMPONENTS = {5121: "u1", 5123: "<u2", 5125: "<u4", 5126: "<f4"}
IMAGE_LIMIT = 12 * 1024 * 1024


def local_file(uri):
    parsed = urlsplit(uri)
    file = unquote(parsed.path)
    if (parsed.scheme or parsed.netloc or parsed.query or parsed.fragment
            or file in {"", ".", ".."} or any(mark in file for mark in "/\\:")):
        raise ValueError("Model textures must use a same-folder filename.")
    return file


def packed(array, dtype):
    return base64.b64encode(np.asarray(array, dtype=dtype).tobytes()).decode("ascii")


def prepare(raw, external):
    data, binary = container(raw)
    return prepare_geometry(data, binary, external)


def prepare_geometry(data, binary, external):
    if not data.get("meshes"):
        return None
    nodes = data["nodes"]
    skins = data.get("skins", [])
    joints, indices = joint_hierarchy(nodes, skins[0]["joints"] if skins else None)
    world = []
    for joint in joints:
        matrix = np.eye(4)
        matrix[:3, :3] = Rotation.from_quat(joint.rotation).as_matrix() * joint.scale
        matrix[:3, 3] = joint.translation
        world.append(matrix if joint.parent is None else world[joint.parent] @ matrix)
    low, high = np.full(3, np.inf), np.full(3, -np.inf)
    buffers = {}
    textures = {}
    bindings = []
    parts = []
    vertices = triangles = image_bytes = 0

    def view(index):
        item = item_at(data["bufferViews"], index, "buffer view")
        offset = item.get("byteOffset", 0)
        length = item["byteLength"]
        buf = read_buffer(data, binary, external, buffers, item["buffer"])
        if offset < 0 or length <= 0 or offset + length > len(buf):
            raise ValueError("Model buffer view exceeds its buffer.")
        return item, buf[offset:offset + length]

    def read(index, shape, allowed):
        item = item_at(data["accessors"], index, "accessor")
        kind = item["componentType"]
        if item["type"] != shape or kind not in allowed or "sparse" in item:
            raise ValueError("Unsupported model accessor format.")
        definition, buf = view(item["bufferView"])
        dtype = np.dtype(COMPONENTS[kind])
        width = TYPES[shape]
        size = width * dtype.itemsize
        offset = item.get("byteOffset", 0)
        count = item["count"]
        stride = definition.get("byteStride", size)
        if (not 0 < count <= 450_000 or stride < size or offset < 0
                or offset + (count - 1)*stride + size > len(buf)):
            raise ValueError("Invalid model accessor bounds.")
        values = np.ndarray((count, width), dtype, buf, offset, strides=(stride, dtype.itemsize))
        if item.get("normalized") and dtype.kind == "u":
            values = values.astype(np.float32) / np.iinfo(dtype).max
        if not np.isfinite(values).all():
            raise ValueError("Model data contains nonfinite values.")
        return values

    def texture(index):
        nonlocal image_bytes
        image_index = item_at(data["textures"], index, "texture").get("source")
        if image_index in textures:
            return image_index
        image = item_at(data["images"], image_index, "image")
        uri = image.get("uri")
        if "bufferView" in image:
            content = view(image["bufferView"])[1]
        elif uri and uri.startswith(("data:image/png;base64,", "data:image/jpeg;base64,")):
            content = base64.b64decode(uri.split(",", 1)[1], validate=True)
        elif uri:
            content = external.get(local_file(uri))
        else:
            content = None
        if not content:
            return None
        image_bytes += len(content)
        if image_bytes > IMAGE_LIMIT:
            raise ValueError("Preview textures exceed the 12 MiB budget.")
        signature = bytes(content[:8])
        if signature == b"\x89PNG\r\n\x1a\n":
            mime = "image/png"
            if len(content) < 24 or not all(0 < int.from_bytes(content[i:i+4], "big") <= 4096 for i in (16, 20)):
                raise ValueError("PNG preview textures must fit within 4096 × 4096.")
        elif signature.startswith(b"\xff\xd8"):
            mime = "image/jpeg"
        else:
            return None
        textures[image_index] = {"mime": mime, "data": base64.b64encode(content).decode("ascii")}
        return image_index

    identity = np.eye(4, dtype=np.float32).ravel().tolist()
    palette = {}
    bind_transforms = []
    for index, node in enumerate(nodes):
        if "mesh" not in node:
            continue
        skin_index = node.get("skin")
        if skin_index is not None:
            if skin_index not in palette:
                skin = item_at(skins, skin_index, "skin")
                inverse = (read(skin["inverseBindMatrices"], "MAT4", {5126}).tolist()
                           if "inverseBindMatrices" in skin else [identity] * len(skin["joints"]))
                if len(inverse) != len(skin["joints"]):
                    raise ValueError("Inverse bind count does not match the model rig.")
                palette[skin_index] = len(bindings)
                bindings.extend((indices[joint], matrix) for joint, matrix in zip(skin["joints"], inverse))
                bind_transforms.extend(world[indices[joint]] @ np.asarray(matrix).reshape(4, 4).T
                                       for joint, matrix in zip(skin["joints"], inverse))
            binding = palette[skin_index]
        else:
            if index not in indices:
                continue
            binding = len(bindings)
            bindings.append((indices[index], identity))
            bind_transforms.append(world[indices[index]])

        mesh = item_at(data["meshes"], node["mesh"], "mesh")
        for primitive in mesh["primitives"]:
            attrs = primitive["attributes"]
            if primitive.get("mode", 4) != 4 or "POSITION" not in attrs:
                continue
            materials = data.get("materials", [])
            material = item_at(materials, primitive["material"], "material") if "material" in primitive else {}
            if material.get("name", "").startswith(("OBJ_Shadow__", "OBJ_Alfa__shadow")):
                continue
            pos = read(attrs["POSITION"], "VEC3", {5126})
            count = len(pos)
            faces = (read(primitive["indices"], "SCALAR", {5121, 5123, 5125}).ravel()
                     if "indices" in primitive else np.arange(count))
            if len(faces) % 3 or not len(faces) or faces.max() >= count:
                raise ValueError("Invalid model triangle indices.")
            vertices += count
            triangles += len(faces) // 3
            if vertices > 180_000 or triangles > 250_000 or len(parts) >= 512:
                raise ValueError("Model exceeds the viewport geometry budget.")
            uv = read(attrs["TEXCOORD_0"], "VEC2", {5121, 5123, 5126}) if "TEXCOORD_0" in attrs else np.zeros((count, 2))
            if len(uv) != count:
                raise ValueError("Model UV count does not match vertex count.")
            if skin_index is not None:
                joint_sets, weight_sets = [], []
                for suffix in ("0", "1"):
                    if f"JOINTS_{suffix}" not in attrs:
                        continue
                    joints = read(attrs[f"JOINTS_{suffix}"], "VEC4", {5121, 5123}).astype(np.int32)
                    weights = read(attrs[f"WEIGHTS_{suffix}"], "VEC4", {5121, 5123, 5126}).astype(np.float32)
                    if (len(joints) != count or len(weights) != count or np.any(weights < 0)
                            or np.any(joints[weights > 0] >= len(skins[skin_index]["joints"]))):
                        raise ValueError("Invalid model skin weights.")
                    joint_sets.append(np.where(weights > 0, joints, 0) + binding)
                    weight_sets.append(weights)
                if not joint_sets:
                    raise ValueError("Skinned model has no vertex influences.")
                joint_ids, weights = np.concatenate(joint_sets, 1), np.concatenate(weight_sets, 1)
                totals = weights.sum(1, keepdims=True)
                if np.any(totals <= 0):
                    raise ValueError("Skinned model contains unweighted vertices.")
                weights /= totals
            else:
                joint_ids = np.full((count, 4), binding, dtype=np.int32)
                weights = np.tile([1, 0, 0, 0], (count, 1))
            transforms = np.asarray(bind_transforms)
            rest_position = np.zeros((count, 3))
            homogeneous = np.column_stack((pos, np.ones(count)))
            for influence in range(weights.shape[1]):
                active = weights[:, influence] > 0
                mats = transforms[joint_ids[active, influence], :3, :]
                rest_position[active] += np.einsum('nij,nj->ni', mats, homogeneous[active]) * weights[active, influence, None]
            if not np.isfinite(rest_position).all():
                raise ValueError('Model bind positions are not finite.')
            low = np.minimum(low, rest_position.min(axis=0))
            high = np.maximum(high, rest_position.max(axis=0))
            if weights.shape[1] == 4:
                weights = np.pad(weights, ((0, 0), (0, 4)))
                joint_ids = np.pad(joint_ids, ((0, 0), (0, 4)))
            pbr = material.get("pbrMetallicRoughness", {})
            tex = pbr.get("baseColorTexture", {})
            texture_index = texture(tex["index"]) if "TEXCOORD_0" in attrs and "index" in tex and tex.get("texCoord", 0) == 0 else None
            color = np.array(pbr.get("baseColorFactor", [.76, .80, .90, 1]), dtype=float)
            if color.shape != (4,) or not np.isfinite(color).all():
                raise ValueError("Invalid model base color.")
            parts.append({
                "positions": packed(pos, "<f4"), "uv": packed(uv, "<f4"), "faces": packed(faces, "<u4"),
                "joints": packed(joint_ids, "<u2"), "weights": packed(weights, "<f4"),
                "color": np.clip(color, 0, 1).tolist(), "texture": texture_index,
                "cutoff": float(material.get("alphaCutoff", .5)) if material.get("alphaMode") == "MASK" else -1,
            })
    if len(bindings) > 4096:
        raise ValueError("Model exceeds the viewport skin palette budget.")
    return {"parts": parts, "bindings": bindings, "textures": textures,
            "bounds": [low.tolist(), high.tolist()]} if parts else None
