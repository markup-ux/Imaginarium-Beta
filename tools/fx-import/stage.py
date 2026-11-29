"""Normalize a local effect bundle into a DD2 staging directory."""

import argparse
from io import BytesIO
import json
import math
from pathlib import Path
from shutil import copyfile
import struct
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image

FIRST_SLOT = 128
SLOT_COUNT = 64
RUNTIME = Path(__file__).resolve().parent / "runtime"


def quantity(value, label, low, high):
    if type(value) not in (float, int) or not math.isfinite(value) or not low <= value <= high:
        raise ValueError(f"{label} must be a number between {low} and {high}")
    return value


def vector(value, label, count, low, high):
    if not isinstance(value, list) or len(value) != count:
        raise ValueError(f"{label} needs {count} components")
    return [quantity(item, label, low, high) for item in value]


def wrap_texture(path):
    with Image.open(path) as image:
        width, height = image.size
        if not (1 <= width <= 1024 and 1 <= height <= 1024):
            raise ValueError(f"{path.name} must be at most 1024 by 1024 pixels")
        cached = BytesIO()
        image.convert("RGBA").save(cached, format="DDS", pixel_format="DXT5")
    dds = bytearray(cached.getvalue())
    size = ((width + 3) // 4) * ((height + 3) // 4) * 16
    if dds[:4] != b"DDS " or dds[84:88] != b"DXT5" or len(dds) != 128 + size:
        raise ValueError("DDS encoder did not produce a single BC3 mip. Use Pillow 12.")
    struct.pack_into("<I", dds, 28, 1)
    return struct.pack("<4I16x", 32, len(dds), width, height) + dds


def obj_vertices(path):
    points, uvs = [], []
    output = bytearray()
    for number, line in enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1):
        words = line.partition("#")[0].split()
        if not words:
            continue
        kind, *values = words
        try:
            if kind == "v":
                points.append(vector([float(value) for value in values[:3]], "position", 3, -1000, 1000))
            elif kind == "vt":
                uvs.append(vector([float(value) for value in values[:2]], "UV", 2, -1000, 1000))
            elif kind == "f":
                if len(values) != 3:
                    raise ValueError("triangulate the mesh before exporting")
                for token in values:
                    fields = token.split("/")
                    pos, uv = int(fields[0]), int(fields[1])
                    if pos <= 0 or uv <= 0:
                        raise ValueError("use positive position and UV indices")
                    u, v = uvs[uv - 1]
                    output.extend(struct.pack("<5f", *points[pos - 1], u, 1 - v))
        except (IndexError, ValueError) as error:
            raise ValueError(f"{path.name}:{number}: {error}") from error
    if not output or len(output) > 4 * 1024 * 1024:
        raise ValueError(f"{path.name} needs at least one triangle and at most 4 MiB of vertex data")
    return output


def compile_effects(effects, slots):
    if not isinstance(effects, list) or not 1 <= len(effects) <= 64:
        raise ValueError("Provide between 1 and 64 effects")
    result = []
    names = set()
    for effect in effects:
        name = effect["name"].strip()
        if not name or name in names:
            raise ValueError("Effect names must be nonempty and unique")
        names.add(name)
        cues = []
        for cue in effect["cues"]:
            slot, kind, mesh = slots[cue["asset"]]
            start = quantity(cue.get("at", 0), "at", 0, 60)
            duration = quantity(cue.get("duration", 1), "duration", .05, 60)
            entry = {"slot": slot, "kind": kind, "at": start, "duration": duration}
            if kind == "sound":
                entry["gain"] = quantity(cue.get("gain", 1), "gain", 0, 1)
                entry["loop"] = cue.get("loop", False)
                if type(entry["loop"]) is not bool:
                    raise ValueError("loop must be true or false")
            else:
                mode = cue.get("placement", "world" if mesh else "billboard")
                if mode not in ("world", "billboard", "ground") or (mesh and mode != "world"):
                    raise ValueError("Use world placement for meshes, or billboard, ground or world for sprites")
                entry["placement"] = mode
                entry["offset"] = vector(cue.get("offset", [0, 0, 0]), "offset", 3, -100, 100)
                entry["end_offset"] = vector(cue.get("end_offset", entry["offset"]), "end_offset", 3, -100, 100)
                entry["scale"] = quantity(cue.get("scale", 1), "scale", .001, 100)
                entry["end_scale"] = quantity(cue.get("end_scale", entry["scale"]), "end_scale", .001, 100)
                entry["tint"] = vector(cue.get("tint", [1, 1, 1, 1]), "tint", 4, 0, 1)
                entry["end_tint"] = vector(cue.get("end_tint", entry["tint"]), "end_tint", 4, 0, 1)
            cues.append(entry)
        if not 1 <= len(cues) <= 64:
            raise ValueError(f"{name} needs between 1 and 64 cues")
        result.append({"name": name, "cues": cues})
    return result


def stage(manifest, output, ffmpeg):
    spec = json.loads(manifest.read_text(encoding="utf-8-sig"))
    assets = spec["assets"]
    if spec["version"] != 1 or not isinstance(assets, dict) or not 1 <= len(assets) <= SLOT_COUNT:
        raise ValueError("Expected a version 1 manifest with 1 to 64 assets")
    base = manifest.parent
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise FileExistsError(f"Choose a new staging directory: {output}")
    with TemporaryDirectory(prefix="fx-import-", dir=output.parent) as scratch:
        overlay = Path(scratch) / "overlay"
        data = overlay / "reframework/data/coh-direct-fx/imports"
        data.mkdir(parents=True)
        slots = {}
        for offset, (name, asset) in enumerate(assets.items()):
            slot = FIRST_SLOT + offset
            mesh = asset.get("mesh")
            kind = asset["kind"]
            slots[name] = (slot, kind, bool(mesh))
            if kind == "sound":
                wave = data / f"{slot}.wav"
                subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-i", str(base / asset["file"]),
                                "-map", "0:a:0", "-map_metadata", "-1", "-ar", "48000", "-ac", "2",
                                "-c:a", "pcm_s16le", str(wave)], check=True)
                if wave.stat().st_size > 12 * 1024 * 1024:
                    raise ValueError(f"{name} exceeds the 12 MiB PCM limit")
            elif kind == "visual":
                blend = asset.get("blend", "alpha")
                if blend not in ("alpha", "additive"):
                    raise ValueError(f"{name} uses an unknown blend mode")
                (data / f"{slot}.texture").write_bytes(wrap_texture(base / asset["texture"]))
                if mesh:
                    (data / f"{slot}.vertices").write_bytes(obj_vertices(base / mesh))
                (data / f"{slot}.flags").write_bytes(bytes([bool(mesh) | (2 if blend == "additive" else 0)]))
            else:
                raise ValueError(f"Unknown asset kind {kind}")
        effects = compile_effects(spec["effects"], slots)
        (data / "effects.json").write_text(json.dumps(effects, ensure_ascii=False), encoding="utf-8")
        autorun = overlay / "reframework/autorun"
        autorun.mkdir()
        for script in ("dd2_fx_import.lua", "dd2_fx_volume.lua"):
            copyfile(RUNTIME / script, autorun / script)
        overlay.rename(output)
    print(f"Staged {len(assets)} assets and {len(effects)} effects in {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    args = parser.parse_args()
    try:
        stage(args.manifest, args.output, args.ffmpeg)
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"FX staging failed: {error}\n")
