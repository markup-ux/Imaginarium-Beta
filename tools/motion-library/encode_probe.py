"""Encode and read back the isolated DDON playback probe using REasy v0.8.0."""

import argparse
import json
import math
from pathlib import Path
import struct
import sys


MOTION_NAME = "ddon_reborn_fighter_probe"
MOTION_ID = 1


def sample_track(values, frame, field):
    a = int(frame)
    fraction = frame - a
    first, second = values[a], values[a + 1]
    if field == "rotation" and sum(x * y for x, y in zip(first, second)) < 0:
        second = [-x for x in second]
    value = [(1 - fraction) * x + fraction * y for x, y in zip(first, second)]
    if field == "rotation":
        norm = math.sqrt(sum(x * x for x in value))
        value = [x / norm for x in value]
    return value


def retime_chant(keys, release, chant_frames):
    """Resample the chant while retaining every release and recovery sample."""
    if not 0 < release < len(keys["frames"]) or chant_frames < 1:
        raise ValueError("invalid chant interval")
    if release == chant_frames:
        return keys
    # Preserve the lift on normal and long casts. Short casts speed up the lift
    # as well, leaving enough frames at the top for the seal to read.
    preserve = min(60, release - 1) if chant_frames >= 90 else 0
    samples = [frame if frame < preserve else
               preserve + (frame - preserve) * (release - preserve) / (chant_frames - preserve)
               for frame in range(chant_frames)]
    tracks = []
    for track in keys["tracks"]:
        result = {"joint": track["joint"]}
        for field, values in track.items():
            if field == "joint":
                continue
            retimed = [sample_track(values, frame, field) for frame in samples]
            result[field] = retimed + values[release:]
        tracks.append(result)
    return {**keys, "frames": list(range(chant_frames + len(keys["frames"]) - release)), "tracks": tracks}


HOLD_FRAMES = 120


def hold_chant(keys, release):
    """Cycle through late chant samples with zero speed at the loop seam."""
    end = release - 1
    span = min(26, end)
    frames = list(range(HOLD_FRAMES + 1))
    samples = [end - span * (.5 - .5 * math.cos(2 * math.pi * frame / HOLD_FRAMES))
               for frame in frames]
    tracks = []
    for row in keys["tracks"]:
        track = {"joint": row["joint"]}
        for field, values in row.items():
            if field != "joint":
                track[field] = [sample_track(values, sample, field) for sample in samples]
        tracks.append(track)
    return {**keys, "frames": frames, "tracks": tracks}


def encode(keys, template_bytes, name=MOTION_NAME):
    return encode_bank([(MOTION_ID, name, keys)], template_bytes, name)


def encode_bank(variants, template_bytes, name):
    from file_handlers.motion.decode import read_motlist
    from file_handlers.motion.encode import write_motlist
    from file_handlers.motion.model import JointChannels, Motion, MotionList, MotionListEntry, Track
    from utils.hash_util import murmur3_hash_utf16le

    template = read_motlist(template_bytes)
    if template.version != 1057:
        raise ValueError("expected a DD2 MOTLIST 1057 template")
    native, = (entry.item for entry in template.entries if entry.motion_id == 0)
    if native.version != 993 or native.skeleton is None:
        raise ValueError("template motion 0 must expose the DD2 MOT 993 skeleton")
    entries = {joint.name: joint for joint in native.skeleton.joints}
    entries_out = []
    for motion_id, clip_name, keys in variants:
        frames = keys["frames"]
        if frames != list(range(len(frames))) or len(frames) < 2 or keys["fps"] != native.fps:
            raise ValueError("expected contiguous sample frames at the template frame rate")

        def track(row, field, kind, width):
            if field not in row:
                return None
            samples = row[field]
            if len(samples) != len(frames) or any(
                len(value) != width or not all(math.isfinite(c) for c in value) for value in samples
            ):
                raise ValueError(f"invalid {field} samples for {row['joint']}")
            data = b"".join(struct.pack(f"<{width}f", *value) for value in samples)
            return Track(kind, frames, 0, (), data, frames[-1])

        channels = []
        for row in keys["tracks"]:
            joint = entries[row["joint"]]
            channels.append(JointChannels(
                joint.joint_id, murmur3_hash_utf16le(joint.name),
                translation=track(row, "translation", "vector3", 3),
                rotation=track(row, "rotation", "quaternion", 4),
            ))
        motion = Motion(
            native.version, clip_name, end_frame=frames[-1], raw_end_frame=frames[-1],
            fps=native.fps, joint_count=len(native.skeleton.joints), skeleton=native.skeleton,
            channels=channels,
        )
        entries_out.append(MotionListEntry(motion_id, motion))

    output = write_motlist(MotionList(template.version, name, entries_out))
    decoded = read_motlist(output)
    if decoded.version != template.version or len(decoded.entries) != len(entries_out):
        raise ValueError("generated motion-list metadata did not round trip")
    for expected_entry, actual_entry in zip(entries_out, decoded.entries, strict=True):
        motion, actual = expected_entry.item, actual_entry.item
        if (
            actual_entry.motion_id != expected_entry.motion_id
            or actual.version != native.version or actual.fps != motion.fps
            or actual.end_frame != motion.end_frame or len(actual.channels) != len(motion.channels)
            or actual.skeleton is None or len(actual.skeleton.joints) != len(native.skeleton.joints)
        ):
            raise ValueError("generated probe metadata did not round trip")
        for expected, channel in zip(motion.channels, actual.channels, strict=True):
            if (channel.joint_id, channel.name_hash) != (expected.joint_id, expected.name_hash):
                raise ValueError("generated probe joint IDs did not round trip")
            for field in ("translation", "rotation"):
                original, restored = getattr(expected, field), getattr(channel, field)
                if original is None and restored is None:
                    continue
                if original is None or restored is None:
                    raise ValueError("generated probe track presence did not round trip")
                if (original.frames, original.data) != (restored.frames, restored.data):
                    raise ValueError("generated probe track samples did not round trip")
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reasy", type=Path, required=True, help="REasy v0.8.0 source root")
    parser.add_argument("--name", default=MOTION_NAME, help="internal motion and list name")
    parser.add_argument("--chant-variants", nargs="+", type=int, metavar="FRAME",
                        help="source release frame followed by chant lengths for a multi-entry motion list")
    parser.add_argument("--hold-chant", action="store_true", help="append alternating hold motions")
    parser.add_argument("keys", type=Path)
    parser.add_argument("template", type=Path)
    parser.add_argument("output", type=Path, help="new MOTLIST path in ignored storage")
    args = parser.parse_args()
    sys.path.insert(0, str(args.reasy.resolve(strict=True)))
    keys = json.loads(args.keys.read_text(encoding="utf-8"))
    template = args.template.read_bytes()
    if args.chant_variants:
        release, *lengths = args.chant_variants
        if not lengths:
            parser.error("--chant-variants requires at least one target duration")
        variants = [(i, f"{args.name}_{length:03d}", retime_chant(keys, release, length))
                    for i, length in enumerate(lengths, start=1)]
        if args.hold_chant:
            loop = hold_chant(keys, release)
            variants.extend((len(lengths) + i, f"{args.name}_hold_{i}", loop) for i in (1, 2))
        output = encode_bank(variants, template, args.name)
    else:
        output = encode(keys, template, args.name)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("xb") as destination:
        destination.write(output)
    print(f"Wrote and read back {len(output)} bytes: {args.output}")


if __name__ == "__main__":
    main()
