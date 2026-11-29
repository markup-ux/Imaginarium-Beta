"""Read and sample local DD2 MOT data with the external REasy motion codec."""

import json
import math
from pathlib import Path
import struct
import sys


def motion_list_index(data):
    from file_handlers.motion.decode import _ListReader

    reader = _ListReader(data)
    header = reader.header
    pointers = reader._pointers(header["motions"], header["count"])
    rows = reader.profile.records["row"].decode_table(data, header["rows"], header["count"])
    return reader, pointers, rows


def motion_catalog(data):
    """Read only the names, IDs and timing from the codec's format tables."""
    from file_handlers.motion.decode import _flag, utf16z
    from file_handlers.motion.rules import mot_profile

    def clip_row(index, name, kind, duration=None):
        return {"key": str(index) if kind == "motion" else "", "name": name,
                "kind": kind, "duration": duration}

    def motion_row(offset, index, prefix=""):
        version = struct.unpack_from("<I", data, offset)[0]
        header = mot_profile(version).rules.header.decode(data, offset)
        name = utf16z(data, offset + header["name"]) if header["name"] else f"Clip {index}"
        seconds = header["end_frame"] / header["fps"] if header["fps"] > 0 else None
        if seconds is not None and (seconds < 0 or not math.isfinite(seconds)):
            seconds = None
        kind = "motion" if header["animation_count"] else "unsupported"
        return clip_row(index, prefix + name, kind, seconds)

    if data[4:8] == b"mot ":
        return [motion_row(0, 0)]
    if data[4:8] != b"mlst":
        raise ValueError("Expected a DD2 motion or motion list.")
    reader, pointers, rows = motion_list_index(data)
    reference_flag = _flag("ElementFlags", "Flags_RefPath")
    clips = []
    for i, (offset, row) in enumerate(zip(pointers, rows, strict=True)):
        prefix = f"{row['motion_id']} · "
        if not offset:
            clip = clip_row(i, prefix + "Empty slot", "empty")
        elif row["flags"] & reference_flag:
            reference = utf16z(data, offset + reader.profile.records["reference"].size)
            clip = clip_row(i, prefix + reference, "reference")
        elif data[offset + 4:offset + 8] == b"mot ":
            try:
                clip = motion_row(offset, i, prefix)
            except (ValueError, KeyError, struct.error):
                clip = clip_row(i, prefix + "Unreadable clip", "unsupported")
        elif data[offset + 4:offset + 8] == b"mtre":
            clip = clip_row(i, prefix + "Motion tree", "tree")
        else:
            clip = clip_row(i, prefix + "Unsupported entry", "unsupported")
        clips.append(clip)
    return clips


def stream_catalog():
    stream = sys.stdin.buffer
    while header := stream.read(8):
        size, = struct.unpack("<Q", header)
        data = stream.read(size)
        if len(data) != size:
            raise EOFError("Truncated DD2 motion catalog request.")
        try:
            reply = {"clips": motion_catalog(data)}
        except (ValueError, KeyError, IndexError, struct.error) as error:
            reply = {"error": str(error)}
        print(json.dumps(reply, allow_nan=False), flush=True)


def selected_motion(data, selected):
    from file_handlers.motion.decode import _MotReader, read_file
    from file_handlers.motion.model import Motion
    from file_handlers.motion.rules import mot_profile

    if data[4:8] != b"mlst":
        motion = read_file(data)
        if selected != "0" or not isinstance(motion, Motion):
            raise ValueError("Unknown standalone motion.")
        return motion, motion.name, motion.skeleton
    reader, pointers, rows = motion_list_index(data)
    index = int(selected)
    if not 0 <= index < len(pointers):
        raise ValueError("Unknown clip in the DD2 motion list.")
    row, offset = rows[index], pointers[index]
    motion = reader._item(offset, row) if offset else None
    if not isinstance(motion, Motion):
        raise ValueError("This entry references another resource or a motion tree.")
    skeleton = motion.skeleton
    if skeleton is None:
        for pointer in dict.fromkeys(pointers):
            if not pointer or data[pointer + 4:pointer + 8] != b"mot ":
                continue
            try:
                version = struct.unpack_from("<I", data, pointer)[0]
                other = _MotReader(data, pointer, mot_profile(version), standalone=False)
                header = other.header
                if header["skeleton"] and not header["master_size"]:
                    skeleton = other._skeleton(header["skeleton"], header["joint_count"])
                    if skeleton:
                        break
            except (ValueError, KeyError, struct.error):
                continue
    return motion, f"{row['motion_id']} · {motion.name}", skeleton


def main():
    reasy, source, action, selected = sys.argv[1:]
    sys.path.insert(0, reasy)
    if action == "catalog-stream":
        stream_catalog()
        return None
    if action == "list":
        clips = motion_catalog(Path(source).read_bytes())
        return {"clips": clips, "slots": len(clips), "unavailable": sum(not row["key"] for row in clips)}
    import numpy as np
    from file_handlers.motion.keys import Curve
    from file_handlers.motion.rules import encoding, mot_profile

    motion, name, skeleton = selected_motion(Path(source).read_bytes(), selected)
    if not skeleton:
        raise ValueError("The motion has no embedded skeleton.")
    names = {entry.joint_id: entry.name for entry in skeleton.joints}
    end = float(motion.end_frame)
    count = 1 if action == "pose" else max(1, min(81, 1 + math.ceil(end)))
    fps = (count - 1) * motion.fps / end if count > 1 and end > 0 else motion.fps
    times = np.linspace(0, end, count)
    family = mot_profile(motion.version).keys
    tracks = []
    for channel in motion.channels:
        name_by_id = names.get(channel.joint_id)
        if not name_by_id:
            continue
        track = {"joint": name_by_id}
        for field in ("translation", "rotation", "scale"):
            value = getattr(channel, field)
            if value is None:
                continue
            curve = Curve(value, encoding(family, value.kind, value.encoding))
            samples = np.asarray([curve.sample(frame) for frame in times])
            if np.isfinite(samples).all() and (field != "rotation" or np.all(np.linalg.norm(samples, axis=1) > 1e-10)):
                track[field] = samples.tolist()
        tracks.append(track)
    if not tracks:
        raise ValueError("This motion has no CPU joint tracks supported by the preview.")
    result = {"source_clip": name, "frames": list(range(count)), "fps": fps, "tracks": tracks}
    if action == "sample-rig":
        indices = {id(joint): i for i, joint in enumerate(skeleton.joints)}
        result["skeleton"] = [{"id": i, "name": joint.name, "parent": indices.get(id(joint.parent)),
                               "translation": joint.translation, "rotation": joint.rotation}
                              for i, joint in enumerate(skeleton.joints)]
    return result


if __name__ == "__main__":
    # The subprocess protocol is always UTF-8, including localized clip names.
    sys.stdout.reconfigure(encoding="utf-8")
    result = main()
    if result is not None:
        print(json.dumps(result, allow_nan=False))
