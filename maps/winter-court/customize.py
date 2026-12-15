"""Bake gallery PNGs, screen animations and light changes into an independent DD2 release."""
import argparse
from hashlib import sha256
import json
from math import isfinite
from pathlib import Path
import shutil
import struct
from tempfile import TemporaryDirectory

import install

ROOT = Path("payload") / install.NATIVE / install.HALL
COVER = {f"cover{i:02d}": "music" for i in range(1, 19)}
ART = {Path(name).name.split(".")[0]: "art" for name in install.ART
       if "/art/" in name and "_mask." not in name}
SLOTS = {**COVER, **ART}
SRGB_JXL = "87948cdb39dc5fe2044fa8a340b09b27ad06a3a0795f6eed5b8ef4cbcf6ea051"
HEADER = struct.Struct("<4sIHHHBBII16s")
LEVEL = struct.Struct("<QII")


def read_png(path):
    from PIL import Image
    with path.open("rb") as f:
        header = f.read(26)
    if header[:8] != b"\x89PNG\r\n\x1a\n" or header[24:26] not in (b"\x08\x02", b"\x08\x06"):
        raise ValueError(f"{path.name} must be an 8-bit RGB or RGBA PNG. No conversion performed.")
    with Image.open(path) as im:
        icc = im.info.get("icc_profile")
        if ((icc and sha256(icc).hexdigest() != SRGB_JXL)
                or (im.info.get("chromaticity") and "srgb" not in im.info and not icc)
                or abs(im.info.get("gamma", .45455) - .45455) > .0001
                or "transparency" in im.info or im.n_frames != 1
                or im.mode not in ("RGB", "RGBA") or max(im.size) > 16384):
            raise ValueError(f"{path.name} has an unsupported format, profile or size. Original unchanged.")
        return im.copy()


def tex_header(width, height, levels, fmt):
    cursor = HEADER.size + levels * LEVEL.size
    result = HEADER.pack(b"TEX\0", 251211553, width, height, 1, 1, levels * LEVEL.size,
                         fmt, 0xffffffff, bytes(16))
    for i in range(levels):
        stride = (max(1, width >> i) * 4 + 255) & ~255
        size = stride * max(1, height >> i)
        result += LEVEL.pack(cursor, stride, size)
        cursor += size
    return result


def gallery_texture(image, target, mask=False):
    from PIL import Image
    w, h = image.size
    count = max(w, h).bit_length()
    # The native shader reads uncompressed sRGB RGBA or linear data for decal coverage.
    base = image.convert("RGBA") if image.mode == "RGB" else image
    if mask:
        flat = Image.new("L", (w, h), 128)
        base = Image.merge("RGBA", (flat, flat, base.getchannel("A"), flat))
    header = tex_header(w, h, count, 28 if mask else 29)
    with target.open("wb") as out:
        out.write(header)
        for i in range(count):
            x, y = max(1, w >> i), max(1, h >> i)
            # Always write the native-resolution source before the optional sampling pyramid.
            mip = base if i == 0 else base.resize((x, y), Image.Resampling.BOX)
            rows = memoryview(mip.tobytes())
            pad = bytes((-x * 4) % 256)
            for row in range(y):
                out.write(rows[row*x*4:(row+1)*x*4])
                out.write(pad)
    pixels = base.tobytes()
    with target.open("rb") as f:
        if f.read(len(header)) != header:
            raise ValueError(f"Bad header in {target.name}")
        for row in range(h):
            if f.read((4*w + 255) & ~255)[:4*w] != pixels[row*4*w:(row+1)*4*w]:
                raise ValueError(f"Pixel mismatch in {target.name} at row {row}")


def screens(folder, target):
    # Same row-major grid and border texels as the two original 72-frame screen shaders.
    from PIL import Image
    expected = [f"{i:03}.png" for i in range(1, 73)]
    if sorted(p.name for p in folder.iterdir()) != expected:
        raise ValueError(f"Expected exactly 001.png through 072.png in {folder}")
    w, h = 8688, 6576
    pitch = (4*w + 255) & ~255
    header = tex_header(w, h, 1, 29)
    hashes = []
    with target.open("wb") as f:
        f.write(header)
        for row in range(12):
            band = Image.new("RGBA", (w, 548))
            for col in range(6):
                frame = read_png(folder / expected[row*6+col])
                if frame.size != (1440, 540) or frame.mode != "RGBA":
                    raise ValueError("Screen frames must be 1440 x 540 RGBA8. No conversion performed.")
                hashes.append(sha256(frame.tobytes()).digest())
                x = col * 1448
                band.paste(frame, (x+4, 4))
                for i in range(4):
                    band.paste(frame.crop((0, 0, 1, 540)), (x+i, 4))
                    band.paste(frame.crop((1439, 0, 1440, 540)), (x+1444+i, 4))
            for i in range(4):
                band.paste(band.crop((0, 4, w, 5)), (0, i))
                band.paste(band.crop((0, 543, w, 544)), (0, 544+i))
            pixels = memoryview(band.tobytes())
            for i in range(548):
                f.write(pixels[i*w*4:(i+1)*w*4])
                f.write(bytes(pitch-4*w))
    with target.open("rb") as f:
        if f.read(len(header)) != header:
            raise ValueError("Invalid screen header")
        for row in range(12):
            checks = [sha256() for _ in range(6)]
            f.seek(len(header)+(row*548+4)*pitch)
            for _ in range(540):
                line = f.read(pitch)
                for col, check in enumerate(checks):
                    offset = (col * 1448 + 4) * 4
                    check.update(line[offset:offset+1440*4])
            if [x.digest() for x in checks] != hashes[row*6:row*6+6]:
                raise ValueError("Atlas readback failed")


def edit_lights(package, source):
    file = Path("payload") / install.LIGHTS
    lights = install.read_json((package/file).read_bytes())
    changes = install.read_json(source.read_bytes())
    if not isinstance(changes, dict) or not changes:
        raise ValueError("Expected an object keyed by one-based light number")
    for index, values in changes.items():
        if not index.isdigit() or not 1 <= int(index) <= len(lights) or str(int(index)) != index:
            raise ValueError(f"Invalid light number {index}")
        if not isinstance(values, dict) or not values or set(values) - {"color", "intensity", "range_m"}:
            raise ValueError(f"Unknown light parameter at {index}")
        for key, value in values.items():
            vals = value if key == "color" else [value]
            if (not isinstance(vals, list) or len(vals) != (3 if key == "color" else 1)
                    or any(type(v) not in (int, float) or not isfinite(v)
                           or v < 0 or v > (1 if key == "color" else 100) for v in vals)
                    or (key == "range_m" and value == 0)):
                raise ValueError(f"Invalid {key} for light {index}")
        lights[int(index)-1].update(values)
    (package/file).write_text(json.dumps(lights, indent=2, allow_nan=False)+"\n", encoding="utf8")
    return [file]


def build(base, edits, destination):
    base, edits, destination = base.resolve(strict=True), edits.resolve(strict=True), destination.resolve()
    if destination.exists() or any(destination.is_relative_to(p) for p in (base, edits)):
        raise ValueError("Choose a new destination outside both input folders")
    files = install.verify_package(base)
    jobs = sorted(edits.iterdir())
    if not jobs:
        raise ValueError("The edits folder is empty")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=destination.parent, prefix="winter-") as scratch:
        project = Path(scratch) / "WinterCourt"
        for relative in files:
            dst = project/relative
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(base/relative, dst)
        modified = []
        for item in jobs:
            if item.name == "lights.json":
                modified.extend(edit_lights(project, item))
            elif item.name in ("study_l_panel", "study_h_panel") and item.is_dir():
                rel = ROOT/"offices"/(item.name + install.TEX)
                screens(item, project/rel)
                modified.append(rel)
            elif item.stem in SLOTS and item.suffix == ".png":
                picture = read_png(item)
                roles = [item.stem] + (["art_guest_mask"] if item.stem == "art_guest" else [])
                for name in roles:
                    rel = ROOT/SLOTS[item.stem]/(name + install.TEX)
                    gallery_texture(picture, project/rel, name.endswith("_mask"))
                    modified.append(rel)
            else:
                raise ValueError(f"Unknown edit {item.name}. See CUSTOMIZE.md.")
        for rel in modified:
            entry = files[rel.as_posix()]
            entry.update(bytes=(project/rel).stat().st_size, sha256=install.digest(project/rel))
        (project/install.CHECKSUMS).write_text(json.dumps({"version": 1, "files": files},
                indent=2, sort_keys=True)+"\n", encoding="utf8")
        install.verify_package(project)
        project.rename(destination)
    print(f"Verified {len(modified)} updated files in {destination}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", type=Path, help="Extracted original Winter Court mod")
    parser.add_argument("edits", type=Path, help="Replacement PNGs, display folders or lights.json")
    parser.add_argument("destination", type=Path, help="A new folder for the verified mod")
    args = parser.parse_args()
    build(args.base, args.edits, args.destination)
