"""Create original, uncompressed Bastok textures in a separate release overlay."""

import argparse
from pathlib import Path
import struct
import sys
import tempfile

import numpy as np

from install import CHUNK

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "motion-library"))
from viewer_codecs.pak import Pak, path_hash


SLOT_PROFILE = {
    "0000": "facade", "0001": "concrete", "0004": "water", "0006": "wall",
    "0007": "timber", "0009": "bronze", "0014": "tiles", "0018": "steel",
    "0020": "cobbles", "0023": "sandstone", "0025": "floorboards",
}
PALETTES = {
    "facade": (.32, .278, .211), "concrete": (.40, .368, .310),
    "wall": (.34, .306, .252), "timber": (.29, .182, .099),
    "bronze": (.39, .205, .104), "tiles": (.34, .32, .26),
    "steel": (.35, .39, .41), "cobbles": (.35, .30, .23),
    "sandstone": (.42, .303, .195), "floorboards": (.203, .114, .060),
    "marble": (.10, .22, .32), "water": (.091, .281, .322),
}
REGULAR_DIRS = ("bastok_marketsout-full-model", "bastok_render_full", "bastok_selection", "bastok_plaza")


def targets():
    names = {}
    for slot, profile in SLOT_PROFILE.items():
        for name in (f"source_color_{slot}", f"pool_albedo_{slot}"):
            names[name] = (profile, False)
        for name in (f"source_detail_{slot}", f"pool_normal_{slot}", f"bastok_normal_roughness_{slot}"):
            names[name] = (profile, True)
    names.update({
        "bastok_metal_0009_albedo": ("bronze", False), "bastok_metal_0009_normal": ("bronze", True),
        "bastok_metal_0018_albedo": ("steel", False), "bastok_metal_0018_normal": ("steel", True),
        "bastok_rock_path_albedo": ("cobbles", False),
        "blue_marble_color": ("marble", False), "blue_marble_detail": ("marble", True),
        "fountain_metal_detail": ("bronze", True),
        "steel_color": ("steel", False), "steel_detail": ("steel", True),
        "bastok_flow_atlas_color": ("water_atlas", False), "bastok_flow_atlas_normal": ("water_atlas", True),
    })
    by_directory = {directory: names for directory in REGULAR_DIRS}
    by_directory["bastok_blue_stairs"] = {
        "albedo_0000": ("marble", False), "bastok_blue_marble_normal": ("marble", True),
    }
    return {
        f"natives/stm/{prefix}concept_zones/{folder}/textures/{name}.tex.251211553": material
        for folder, entries in by_directory.items() for name, material in entries.items()
        for prefix in ("", "streaming/")
    }


def wave(x, y, fx, fy, phase, resolution):
    attenuation = max(0.0, 1.0 - 2.0 * max(abs(fx), abs(fy)) / resolution)
    return attenuation * np.sin(2 * np.pi * (fx * x + fy * y + phase))


def fields(profile, x, y, resolution, time):
    def w(fx, fy, phase):
        return wave(x, y, fx, fy, phase, resolution)

    grain = .32*w(9, 7, .31) + .18*w(-21, 11, .17) + .12*w(49, 53, .79) + .08*w(123, -149, .23)
    if profile == "water":
        height = .42*w(4, 7, time) + .23*w(-7, 12, -2*time) + .10*w(24, 33, 3*time)
        foam = np.clip((height + .07*grain - .38)*3, 0, 1)
        return height, .65*foam + .12*grain, .16 + .18*foam
    if profile in ("timber", "floorboards"):
        count = 7 if profile == "timber" else 10
        plank = np.floor(x * count) % count
        edge = np.abs(x * count - np.rint(x * count))
        seam = np.exp(-edge * 85) * min(1, resolution/64)
        curl = .3*w(3, 2, .41) + .16*w(-4, 3, .57)
        lines = .24*w(124, 1, .12) + .21*w(47, 2, curl)
        tint = .29*np.sin(plank * 2.2) + .34*lines + .13*grain - .53*seam
        return .15*grain + lines*.22 - .27*seam, tint, .57 + .13*(grain + seam)
    if profile == "marble":
        curve = .36*w(2, 3, .21) + .28*w(3, -4, .57) + .12*w(17, 9, .83)
        veins = np.exp(-12*np.abs(w(4, 2, curve)))
        signal = .85*veins + .25*grain
        return .035*grain + .065*veins, signal, .28 + .16*veins
    if profile in ("bronze", "steel"):
        grooves = .23*w(3, 0, .23) + .12*w(29, 1, .49) + .11*w(173, 2, .31)
        patina = .36*w(6, 8, .58) + .25*grain
        return .22*grooves + .07*grain, .29*grooves + patina, .43 + .21*patina
    if profile in ("concrete", "sandstone"):
        return .15*grain, grain*.5, .73 + .11*grain
    columns, rows = {"facade": (4, 8), "wall": (7, 11), "tiles": (5, 6), "cobbles": (7, 8)}[profile]
    row = np.floor(y * rows) % rows
    bx = columns*x + .5*(row % 2) + .07*w(2, 3, .61)
    by = rows*y + .045*w(4, 4, .11)
    mortar = np.exp(-25*np.minimum(np.abs(bx-np.rint(bx)), np.abs(by-np.rint(by))))
    tint = .32*np.sin(2.5*(np.floor(bx) % columns) + row*2.1) + .38*grain - .40*mortar
    return .2*grain - .31*mortar, tint, .69 + .12*mortar + .08*grain


def pixels(profile, detail, x, y, resolution, fmt, time=0.0):
    height, signal, roughness = fields(profile, x, y, resolution, time)
    rgba = np.empty(height.shape + (4,), dtype=np.float32)
    if detail:
        step = 1 / max(128, resolution)
        du = (fields(profile, x+step, y, resolution, time)[0] - height) * 1.4
        dv = (fields(profile, x, y+step, resolution, time)[0] - height) * 1.4
        normal_length = np.sqrt(1 + du*du + dv*dv)
        rgba[..., 0] = .5 - .5*du/normal_length
        rgba[..., 1] = .5 + .5*dv/normal_length
        rgba[..., 2] = .5 + .5/normal_length
        rgba[..., 3] = roughness
    else:
        palette = np.array(PALETTES[profile], dtype=np.float32)
        linear = palette * (1 + signal[..., None] * .66)
        if profile in ("marble", "water"):
            linear += np.maximum(signal[..., None], 0) * np.array((.20, .21, .23), dtype=np.float32)
        rgb = np.clip(linear, 0, 1)
        if fmt == 29:
            rgb = np.where(rgb <= .0031308, rgb*12.92, 1.055*rgb**(1/2.4)-.055)
        rgba[..., :3] = rgb
        rgba[..., 3] = 1
    if fmt == 10:
        return rgba.astype("<f2")
    return np.rint(np.clip(rgba, 0, 1) * 255).astype(np.uint8)


def texture_mip(target, width, height, pitch, fmt, profile, detail, level):
    if profile == "water_atlas":
        if width != 4096 >> level or height != width or level >= 4:
            raise ValueError("Unexpected Bastok water atlas dimensions.")
        frame = 256 >> level
        pad = 16 >> level
        cell = frame + 2*pad
        grid = (np.arange(frame, dtype=np.float32)+.5)/frame
        for row in range(13):
            strip = np.zeros((cell, pitch), dtype=np.uint8)
            image = strip[:, :width*4].reshape(cell, width, 4)
            for column in range(13):
                index = min(row*13+column, 159)
                tile = pixels("water", detail, grid[None, :], grid[:, None], frame, fmt, index/160)
                image[:, column*cell:(column+1)*cell] = np.pad(tile, ((pad, pad), (pad, pad), (0, 0)), mode="edge")
            target.write(strip.tobytes())
        target.write(bytes((height - 13*cell)*pitch))
        return
    u = (np.arange(width, dtype=np.float32)[None, :]+.5)/width
    for start in range(0, height, 64):
        stop = min(height, start+64)
        v = (np.arange(start, stop, dtype=np.float32)[:, None]+.5)/height
        image = pixels(profile, detail, u, v, max(width, height), fmt)
        raw = image.view(np.uint8).reshape(stop-start, -1)
        stride = raw.shape[1]
        if pitch < stride:
            raise ValueError("Invalid native texture pitch.")
        if pitch != stride:
            raw = np.pad(raw, ((0, 0), (0, pitch-stride)))
        target.write(raw.tobytes())


def replace_texture(source, target, size, profile, detail):
    start = target.tell()
    header = source.read(40)
    magic, version, width, height, depth, flags, fmt = struct.unpack_from("<4sI4HI", header)
    mip_count = flags >> 12
    if (magic != b"TEX\0" or version != 251211553 or depth != 1 or flags & 0xfff != 1
            or fmt not in (10, 28, 29) or not 1 <= mip_count <= 15
            or profile == "water_atlas" and fmt not in (28, 29)):
        raise ValueError(f"Unsupported texture format: {profile} {width}x{height}, DXGI {fmt}.")
    table = source.read(16*mip_count)
    target.write(header)
    target.write(table)
    for level, (offset, pitch, length) in enumerate(struct.iter_unpack("<QII", table)):
        mip_width, mip_height = max(1, width >> level), max(1, height >> level)
        gap = offset - (target.tell()-start)
        if gap < 0 or length != pitch*mip_height or offset+length > size:
            raise ValueError(f"Unexpected mip layout for {profile}.")
        target.write(bytes(gap))
        texture_mip(target, mip_width, mip_height, pitch, fmt, profile, detail, level)
        if target.tell() - start != offset + length:
            raise ValueError(f"Unexpected generated mip length for {profile}.")
    if target.tell() - start != size:
        raise ValueError(f"Unexpected native texture size for {profile}.")


def copy_span(source, target, length):
    while length:
        chunk = source.read(min(CHUNK, length))
        if not chunk:
            raise ValueError("Unexpected end of PAK.")
        target.write(chunk)
        length -= len(chunk)


def build(game, output):
    specifications = targets()
    hashed = {path_hash(name): (name, spec) for name, spec in specifications.items()}
    report = []
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".bastok-original-", dir=output.parent) as work:
        stage = Path(work)/"overlay"
        (stage/"pak_mods").mkdir(parents=True)
        for archive in sorted((game/"pak_mods").glob("Bastok*.pak")):
            pak = Pak(archive)
            matches = sorted((entry, hashed[key]) for key, entry in pak.entries.items() if key in hashed)
            if not matches:
                continue
            if pak.feature != 0:
                raise ValueError(f"Unsupported PAK layout in {archive.name}.")
            print(f"{archive.name}: {len(matches)} texture entries", flush=True)
            with archive.open("rb") as source, (stage/"pak_mods"/archive.name).open("xb") as target:
                for (offset, length, raw_length, flags), (name, specification) in matches:
                    if offset < source.tell() or flags or length != raw_length:
                        raise ValueError(f"Unexpected PAK entry for {name}.")
                    copy_span(source, target, offset-source.tell())
                    replace_texture(source, target, length, *specification)
                    source.seek(offset+length)
                    report.append(f"{archive.name}\t{name}")
                copy_span(source, target, archive.stat().st_size-source.tell())
        for name, specification in specifications.items():
            path = game/name
            if not path.is_file():
                continue
            destination = stage/name
            destination.parent.mkdir(parents=True, exist_ok=True)
            with path.open("rb") as source, destination.open("xb") as target:
                replace_texture(source, target, path.stat().st_size, *specification)
            report.append(f"Loose\t{name}")
        if not report or not any("bastok_flow_atlas" in row for row in report):
            raise ValueError("Expected city materials and water atlas in the reference build.")
        (stage/"textures-replaced.tsv").write_text("\n".join(report)+"\n", encoding="utf-8")
        stage.rename(output)
    print(f"Wrote {len(report)} original texture entries to {output}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if not (args.game/"DD2.exe").is_file() or args.output.exists():
        parser.error("Choose the reference DD2 install and a new overlay directory.")
    try:
        build(args.game.resolve(), args.output.resolve())
    except (OSError, ValueError, struct.error) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
