"""Read a single-root BVH hierarchy and its original motion clock."""

import re

import numpy as np
from scipy.spatial.transform import Rotation

from .model import Clip, Document, Joint, Track, validate


def load(raw, name, scale=1.0):
    if not np.isfinite(scale) or scale <= 0:
        raise ValueError("BVH unit scale must be positive.")
    tokens = iter(re.findall(r"[{}:]|[^\s{}:]+", raw.decode("utf-8-sig")))
    joints, channels = [], []
    axes = "XYZ"

    def take(expected=None):
        token = next(tokens, None)
        if token is None or expected is not None and token != expected:
            raise ValueError(f"Expected BVH {expected or 'token'}, found {token!r}.")
        return token

    def hierarchy(parent, end=False):
        if len(joints) >= 4096:
            raise ValueError("BVH skeleton exceeds 4096 joints.")
        name = f"{joints[parent].name} End Site" if end else take()
        take("{")
        take("OFFSET")
        offset = tuple(float(take()) * scale for _ in axes)
        index = len(joints)
        joints.append(Joint(name, parent, offset))
        if end:
            take("}")
            return
        take("CHANNELS")
        count = int(take())
        if not 0 <= count <= 6:
            raise ValueError("Invalid BVH channel count.")
        local = [take() for _ in range(count)]
        valid = {axis + kind for axis in axes for kind in ("rotation", "position")}
        if len(set(local)) != count or set(local) - valid:
            raise ValueError(f"Invalid BVH channels for {name}.")
        channels.extend((index, channel) for channel in local)
        while (kind := take()) != "}":
            if kind == "End":
                take("Site")
                hierarchy(index, end=True)
            elif kind == "JOINT":
                hierarchy(index)
            else:
                raise ValueError(f"Unexpected BVH hierarchy token {kind!r}.")

    take("HIERARCHY")
    take("ROOT")
    hierarchy(None)
    take("MOTION")
    take("Frames")
    take(":")
    frames = int(take())
    take("Frame")
    take("Time")
    take(":")
    step = float(take())
    if not 0 < frames <= 100_000 or not np.isfinite(step) or step <= 0 or frames * len(channels) > 2_000_000:
        raise ValueError("Invalid or oversized BVH motion.")
    samples = np.fromiter((float(token) for token in tokens), dtype=float)
    if samples.size != frames * len(channels):
        raise ValueError("BVH motion values do not match the declared frames and channels.")
    samples = samples.reshape(frames, len(channels))
    if not np.isfinite(samples).all():
        raise ValueError("BVH contains a nonfinite sample.")
    times = (np.arange(frames) * step).tolist()
    groups = {}
    for column, (joint, channel) in enumerate(channels):
        groups.setdefault((joint, channel[1:]), []).append((channel[0], column))
    tracks = []
    for (joint, kind), entries in groups.items():
        if kind == "position":
            values = np.tile(joints[joint].translation, (frames, 1))
            for axis, column in entries:
                values[:, axes.index(axis)] += samples[:, column] * scale
            tracks.append(Track(joint, "translation", times, values.tolist()))
        else:
            order = "".join(axis for axis, _ in entries)
            values = samples[:, [column for _, column in entries]]
            rotations = Rotation.from_euler(order, values, degrees=True)
            tracks.append(Track(joint, "rotation", times, rotations.as_quat().tolist()))
    return validate(Document(joints, [Clip(name, tracks, 1 / step, 0)],
                             {"name": name, "format": "BVH", "unitScale": scale}))
