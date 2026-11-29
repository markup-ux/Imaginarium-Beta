"""Versioned skeleton and animation document shared by adapters and exporters."""

from bisect import bisect_right
from dataclasses import asdict, dataclass, field
from math import isfinite, sqrt

import numpy as np
from scipy.spatial.transform import Rotation, Slerp


WIDTHS = {"translation": 3, "rotation": 4, "scale": 3}
DEFAULTS = {"translation": (0, 0, 0), "rotation": (0, 0, 0, 1), "scale": (1, 1, 1)}


@dataclass
class Joint:
    name: str
    parent: int | None
    translation: tuple = DEFAULTS["translation"]
    rotation: tuple = DEFAULTS["rotation"]
    scale: tuple = DEFAULTS["scale"]


@dataclass
class Track:
    joint: int
    path: str
    times: list
    values: list
    interpolation: str = "LINEAR"


@dataclass
class Clip:
    name: str
    tracks: list[Track] = field(default_factory=list)
    fps: float | None = None
    root: int | None = None
    events: list = field(default_factory=list)


@dataclass
class Document:
    joints: list[Joint]
    clips: list[Clip]
    provenance: dict
    version: int = 1

    def payload(self):
        return asdict(self)

    @classmethod
    def from_payload(cls, data):
        document = cls(
            [Joint(**joint) for joint in data["joints"]],
            [Clip(**{**clip, "tracks": [Track(**track) for track in clip["tracks"]]})
             for clip in data["clips"]],
            data["provenance"], data["version"],
        )
        return validate(document)


def duration(clip):
    return max([0, *(track.times[-1] for track in clip.tracks), *(event["time"] for event in clip.events)])


def vector(value, width, rotation=False):
    if len(value) != width or not all(isfinite(component) for component in value):
        raise ValueError("Invalid transform vector.")
    if rotation and abs(sqrt(sum(component * component for component in value)) - 1) > 1e-4:
        raise ValueError("Rotation keys and rest rotations must be unit quaternions.")


def validate(document):
    if document.version != 1 or not 0 < len(document.joints) <= 4096 or not isinstance(document.provenance, dict):
        raise ValueError("Expected a version 1 document with a skeleton and provenance.")
    for index, joint in enumerate(document.joints):
        if not isinstance(joint.name, str) or not joint.name:
            raise ValueError("Each joint must have a name.")
        if joint.parent is not None and (type(joint.parent) is not int or not 0 <= joint.parent < index):
            raise ValueError(f"Joint {joint.name} has an invalid parent.")
        for path, width in WIDTHS.items():
            vector(getattr(joint, path), width, path == "rotation")
    if len(document.clips) > 1024:
        raise ValueError('Document exceeds 1024 clips.')
    components = 0
    for clip in document.clips:
        if len(clip.events) > 10_000:
            raise ValueError('Clip exceeds 10000 events.')
        if not isinstance(clip.name, str) or not clip.name:
            raise ValueError("Each clip must have a name.")
        if clip.fps is not None and (not isfinite(clip.fps) or clip.fps <= 0):
            raise ValueError("Frame rate must be positive.")
        if clip.root is not None and (type(clip.root) is not int or not 0 <= clip.root < len(document.joints)):
            raise ValueError("Invalid root motion joint.")
        for event in clip.events:
            if not isinstance(event.get("name"), str) or not isfinite(event["time"]) or event["time"] < 0:
                raise ValueError("Each event needs a name and nonnegative time.")
        seen = set()
        for track in clip.tracks:
            key = (track.joint, track.path)
            if type(track.joint) is not int or not 0 <= track.joint < len(document.joints) or key in seen:
                raise ValueError("Invalid joint index or duplicate track.")
            seen.add(key)
            if track.path not in WIDTHS or track.interpolation not in {"STEP", "LINEAR", "CUBICSPLINE"}:
                raise ValueError("Unsupported animation channel or interpolation.")
            if (not track.times or not all(isfinite(time) and time >= 0 for time in track.times)
                    or any(a >= b for a, b in zip(track.times, track.times[1:]))):
                raise ValueError("Key times must be finite, nonnegative and strictly increasing.")
            cubic = track.interpolation == "CUBICSPLINE"
            components += len(track.times) + len(track.values) * WIDTHS[track.path]
            if components > 3_000_000:
                raise ValueError("Document exceeds the decoded key budget.")
            if cubic and len(track.times) < 2:
                raise ValueError("Cubic tracks require at least two keys.")
            if len(track.values) != len(track.times) * (3 if cubic else 1):
                raise ValueError("Key time and output counts disagree.")
            for index, value in enumerate(track.values):
                vector(value, WIDTHS[track.path], track.path == "rotation" and (not cubic or index % 3 == 1))
    return document


def sample(track, time):
    times = track.times
    first = max(0, bisect_right(times, time) - 1)
    last = min(first + 1, len(times) - 1)
    cubic = track.interpolation == "CUBICSPLINE"
    a = np.asarray(track.values[3*first + 1 if cubic else first])
    if first == last or time <= times[first] or track.interpolation == "STEP":
        return a
    length = times[last] - times[first]
    t = (time - times[first]) / length
    b = np.asarray(track.values[3*last + 1 if cubic else last])
    if cubic:
        outgoing, incoming = np.asarray(track.values[3 * first + 2]), np.asarray(track.values[3 * last])
        value = ((2*t**3 - 3*t**2 + 1) * a + (t**3 - 2*t**2 + t) * length * outgoing
                 + (-2*t**3 + 3*t**2) * b + (t**3 - t**2) * length * incoming)
        if track.path == "rotation":
            norm = np.linalg.norm(value)
            if not norm:
                raise ValueError("Cubic rotation evaluates to a zero quaternion.")
            value /= norm
        return value
    if track.path == "rotation":
        return Slerp([0, 1], Rotation.from_quat([a, b]))(t).as_quat()
    return a + t * (b - a)
