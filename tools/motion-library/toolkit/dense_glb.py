"""Read dense GLB tracks emitted by local game adapters."""

import json
import struct

import numpy as np


def read_glb(path):
    data = path.read_bytes()
    if struct.unpack_from("<4sII", data) != (b"glTF", 2, len(data)):
        raise ValueError("expected a complete glTF 2.0 binary")
    length, kind = struct.unpack_from("<I4s", data, 12)
    end = 20 + length
    bin_length, bin_kind = struct.unpack_from("<I4s", data, end)
    if kind != b"JSON" or bin_kind != b"BIN\0" or end + 8 + bin_length != len(data):
        raise ValueError("expected JSON and binary chunks")
    return json.loads(data[20:end]), memoryview(data)[end + 8:]


def accessor(gltf, binary, index):
    entry = gltf["accessors"][index]
    view = gltf["bufferViews"][entry["bufferView"]]
    dtype = np.dtype({5120: "i1", 5121: "u1", 5122: "<i2", 5123: "<u2", 5125: "<u4", 5126: "<f4"}[
        entry["componentType"]
    ])
    components = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[entry["type"]]
    stride = view.get("byteStride", components * dtype.itemsize)
    offset = view.get("byteOffset", 0) + entry.get("byteOffset", 0)
    if view.get("buffer", 0) != 0 or "sparse" in entry:
        raise ValueError("expected a dense accessor in the GLB buffer")
    values = np.ndarray(
        (entry["count"], components), dtype=dtype, buffer=binary, offset=offset,
        strides=(stride, dtype.itemsize),
    ).astype(float)
    if entry.get("normalized") and dtype.kind in "iu":
        values = np.maximum(values / np.iinfo(dtype).max, -1.0)
    if not np.all(np.isfinite(values)):
        raise ValueError("invalid non-finite animation samples")
    return values
