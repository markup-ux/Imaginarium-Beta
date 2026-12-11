"""Authored color maps for the yard. Each tile repeats every 3.6 m.

Floors and walls are hangar plates: large panels, thin seams, a guide line
only where that bay's picture has one. Ship hulls keep their own coats.
Walls stay 2048. Floors are 4096.
"""
from __future__ import annotations

from pathlib import Path

SIZE = 2048
FLOOR_SIZE = 4096

# role, fill, seam, line, seam fraction
PANELS = (
    ("deck", (132, 138, 146), (22, 24, 28), (168, 174, 182), 0.075),
    ("deck_dark", (28, 32, 38), (6, 7, 9), (64, 72, 82), 0.08),
    ("structure", (72, 78, 88), (14, 16, 20), (120, 128, 138), 0.08),
    ("gantry", (188, 68, 16), (48, 14, 4), (255, 150, 70), 0.07),
    ("wall_white", (186, 192, 198), (28, 32, 38), (220, 224, 228), 0.08),
    # s1 atrium. Lit floor and blue-gray frame, sampled from the plate.
    ("hall_floor", (236, 240, 244), (48, 56, 66), (250, 252, 253), 0.08),
    ("hall_wall", (154, 168, 180), (40, 52, 64), (210, 220, 228), 0.07),
    ("hall_frame", (48, 62, 82), (16, 22, 32), (110, 132, 156), 0.1),
    # s9 capital. Pale deck, dark walls. The orange is the ceiling, not the floor.
    ("capital_floor", (198, 194, 188), (58, 56, 52), (120, 200, 210), 0.04),
    ("capital_wall", (32, 36, 42), (12, 14, 16), (90, 96, 104), 0.06),
    ("capital_ceil", (176, 64, 22), (48, 16, 8), (255, 150, 70), 0.08),
    # s14 gantry. Gray deck, yellow lane, dark walls. Orange stays on the truss.
    ("gantry_floor", (170, 174, 178), (36, 40, 44), (214, 168, 48), 0.04),
    ("gantry_wall", (44, 48, 54), (16, 18, 22), (210, 110, 36), 0.06),
    # s12 wet apron. Near-black floor, gray walls, yellow joint in the ceiling.
    ("wet_floor", (24, 22, 20), (8, 8, 8), (70, 64, 58), 0.08),
    ("wet_wall", (53, 59, 63), (16, 18, 20), (110, 116, 120), 0.07),
    ("wet_ceil", (32, 34, 33), (14, 16, 14), (180, 150, 40), 0.06),
    # s13 twin dock. White walls, light floor, gray coffered ceiling.
    ("twin_floor", (196, 198, 196), (40, 42, 44), (230, 232, 230), 0.08),
    ("twin_wall", (226, 226, 220), (80, 82, 84), (245, 245, 242), 0.06),
    ("twin_ceil", (70, 70, 76), (28, 28, 32), (210, 216, 220), 0.07),
    # s10 depot. Gray metal plates, cyan seam, orange joint on the wall.
    ("depot_floor", (158, 168, 174), (24, 32, 36), (72, 206, 216), 0.04),
    ("depot_wall", (52, 58, 64), (18, 22, 26), (220, 120, 36), 0.06),
    ("depot_ceil", (42, 56, 64), (16, 22, 26), (190, 230, 236), 0.08),
    # s11 red-fighter bay. Gray deck, yellow lanes, dark walls.
    ("red_floor", (138, 146, 154), (24, 28, 34), (206, 170, 64), 0.04),
    ("red_wall", (26, 34, 46), (10, 14, 20), (90, 170, 206), 0.06),
    ("red_ceil", (26, 42, 54), (10, 18, 26), (200, 230, 240), 0.06),
    # s4 fluorescent bay. Gray deck, white guide lines, dark walls.
    ("fluor_floor", (154, 164, 176), (28, 36, 46), (226, 232, 238), 0.04),
    ("fluor_wall", (36, 44, 56), (14, 20, 30), (180, 196, 214), 0.06),
    ("fluor_ceil", (28, 42, 60), (12, 22, 36), (220, 230, 236), 0.06),
    # s2 drop bay. Gray deck with light seams. The yellow circle is a separate pad.
    ("drop_floor", (166, 172, 180), (214, 220, 226), (214, 220, 226), 0.04),
    ("drop_wall", (48, 44, 40), (16, 14, 12), (100, 92, 84), 0.07),
    ("drop_ceil", (22, 24, 26), (10, 10, 10), (80, 86, 90), 0.06),
    # s8 launch tube shell. The floor keeps its own map.
    ("tube_wall", (73, 89, 122), (16, 29, 50), (190, 204, 220), 0.07),
    ("tube_ceil", (78, 85, 106), (16, 31, 52), (210, 224, 236), 0.06),
    # s7 engine vault. Light floor, dark ribs.
    ("vault_floor", (196, 198, 200), (18, 20, 22), (230, 232, 234), 0.05),
    ("vault_wall", (42, 46, 52), (12, 14, 16), (160, 140, 100), 0.07),
    ("vault_ceil", (32, 36, 42), (12, 14, 16), (200, 210, 214), 0.06),
    # s5 sky pad. Dark blue shell, cyan joint for the lit pad.
    ("sky_floor", (58, 76, 98), (20, 24, 28), (140, 210, 226), 0.08),
    ("sky_wall", (44, 56, 68), (14, 16, 18), (90, 110, 128), 0.07),
    ("sky_ceil", (40, 54, 68), (14, 18, 22), (160, 200, 220), 0.06),
    # Exterior landing pad. Blue station steel, separate from the hangar decks.
    ("pad_floor", (34, 44, 56), (6, 8, 12), (92, 214, 228), 0.06),
    ("pad_trim", (22, 28, 36), (6, 8, 12), (92, 214, 228), 0.08),
    ("wall_dark", (40, 44, 52), (8, 9, 12), (88, 96, 106), 0.08),
    ("trim", (28, 32, 38), (6, 7, 9), (90, 98, 108), 0.1),
    # Ship skin. Dark seams so the plate breaks read the way they do on the plates.
    ("hull_white", (228, 232, 236), (42, 48, 56), (206, 212, 218), 0.05),
    ("hull_silver", (168, 176, 186), (38, 42, 50), (214, 220, 226), 0.05),
    ("hull_red", (186, 28, 36), (42, 8, 12), (230, 90, 90), 0.05),
    ("hull_orange", (204, 78, 14), (48, 16, 4), (255, 160, 70), 0.05),
    ("hull_yellow", (206, 158, 28), (48, 30, 8), (240, 210, 90), 0.05),
    ("hull_blue", (32, 88, 118), (8, 22, 36), (140, 196, 220), 0.05),
    ("hull_black", (18, 20, 24), (4, 5, 6), (96, 104, 114), 0.05),
    # Capital ship only. Flat coats, so the shape reads instead of a repeated photo.
    ("cap_hull", (232, 236, 240), (180, 188, 196), (248, 250, 252), 0.04),
    ("cap_window", (10, 14, 20), (4, 6, 10), (40, 56, 72), 0.02),
    ("cap_gear", (42, 46, 52), (16, 18, 22), (90, 96, 104), 0.06),
    ("interior", (52, 58, 66), (28, 32, 38), (96, 104, 112), 0.04),
    ("glass", (14, 24, 34), (6, 12, 18), (70, 110, 130), 0.02),
)


def architecture(role: str) -> bool:
    """Surfaces that show an original tile instead of a flat coat or a ship skin."""
    if role.startswith(("hull_", "cap_")) or role in ("glass", "interior"):
        return False
    if _kind(role) in ("floor", "wall"):
        return True
    return role.endswith("_ceil") or role in ("pad_trim", "hall_frame", "gantry")


def _kind(role: str) -> str:
    if role == "glass":
        return "glass"
    if role.startswith("hull_"):
        return "hull"
    if role.endswith("_floor") or role in ("deck", "deck_dark"):
        return "floor"
    if role.endswith("_wall") or role in ("wall_white", "wall_dark", "structure", "trim"):
        return "wall"
    return "plate"


def _shade(rgb, delta):
    return tuple(max(0, min(255, channel + delta)) for channel in rgb)


def _gutter(draw, size, band, color):
    paint = color + (255,)
    draw.rectangle((0, 0, size, band), fill=paint)
    draw.rectangle((0, size - band, size, size), fill=paint)
    draw.rectangle((0, 0, band, size), fill=paint)
    draw.rectangle((size - band, 0, size, size), fill=paint)


def _bolts(draw, size, inset, seam, line):
    radius = max(5, size // 150)
    core = max(2, radius // 2)
    for x, y in (
        (inset, inset), (size - inset, inset),
        (inset, size - inset), (size - inset, size - inset),
    ):
        draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=seam + (255,))
        draw.ellipse((x - core, y - core, x + core, y + core), fill=line + (255,))


def _plate(size, role, fill, seam, line, fraction):
    from PIL import Image, ImageDraw

    image = Image.new("RGBA", (size, size), fill + (255,))
    draw = ImageDraw.Draw(image)
    kind = _kind(role)
    band = max(4, int(size * (0.045 if kind == "hull" else max(fraction, 0.045))))
    _gutter(draw, size, band, seam)
    if kind == "glass":
        frame = max(band * 4, size // 16)
        paint = seam + (255,)
        draw.rectangle((0, 0, size, frame), fill=paint)
        draw.rectangle((0, size - frame, size, size), fill=paint)
        draw.rectangle((0, 0, frame, size), fill=paint)
        draw.rectangle((size - frame, 0, size, size), fill=paint)
        mullion = max(5, size // 140)
        mid = size // 2
        draw.rectangle((mid - mullion, frame, mid + mullion, size - frame), fill=paint)
        draw.rectangle((frame, mid - mullion, size - frame, mid + mullion), fill=line + (255,))
        return image
    if kind == "hull":
        # The hull shape is the mesh. The coat stays clean of panel lines.
        draw.rectangle((0, 0, size, size), fill=fill + (255,))
        _coating(image, role, fill)
        return image
    bevel = max(8, size // 70)
    hi = _shade(fill, 48) + (255,)
    lo = _shade(fill, -42) + (255,)
    draw.rectangle((band, band, size - band, band + bevel), fill=hi)
    draw.rectangle((band, band, band + bevel, size - band), fill=hi)
    draw.rectangle((band, size - band - bevel, size - band, size - band), fill=lo)
    draw.rectangle((size - band - bevel, band, size - band, size - band), fill=lo)
    inset = band + bevel + size // 28
    stroke = max(3, size // 360)
    _bolts(draw, size, inset, seam, line)
    if kind == "wall":
        mid = size // 2
        gap = max(band, size // 28)
        draw.rectangle((0, mid - gap // 2, size, mid + gap // 2), fill=seam + (255,))
        draw.rectangle((inset, inset, size - inset, mid - gap), outline=line + (255,), width=stroke)
        draw.rectangle((inset, mid + gap, size - inset, size - inset), outline=line + (255,), width=stroke)
    elif kind == "floor":
        mid = size // 2
        groove = max(4, size // 180)
        draw.rectangle((inset, inset, size - inset, size - inset), outline=line + (255,), width=stroke)
        if role in ("gantry_floor", "red_floor"):
            lane = (206, 158, 28, 255)
            width = max(8, size // 90)
            draw.rectangle((inset, mid - width, size - inset, mid + width), fill=lane)
            draw.rectangle((mid - width, inset, mid + width, size - inset), fill=lane)
        elif role == "fluor_floor":
            width = max(6, size // 140)
            paint = (226, 232, 236, 255)
            draw.rectangle((inset, mid - width, size - inset, mid + width), fill=paint)
            draw.rectangle((mid - width, inset, mid + width, size - inset), fill=paint)
        else:
            draw.rectangle((inset, mid - groove, size - inset, mid + groove), fill=seam + (255,))
            draw.rectangle((mid - groove, inset, mid + groove, size - inset), fill=seam + (255,))
    else:
        draw.rectangle((inset, inset, size - inset, size - inset), outline=line + (255,), width=stroke)
    return image


def _coating(image, role, fill):
    """A little grain, and a brush on bare metal, so the skin is a coating rather than a flat fill."""
    from PIL import Image, ImageChops, ImageDraw

    size = image.width
    grain = Image.effect_noise((size, size), 7).convert("L")
    grain = grain.point(lambda value: max(0, min(255, 244 + (value - 128) // 12)))
    coated = ImageChops.multiply(image.convert("RGB"), Image.merge("RGB", (grain, grain, grain)))
    if role in ("hull_silver", "hull_black"):
        brush = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        pen = ImageDraw.Draw(brush)
        tone = _shade(fill, 22 if role == "hull_silver" else 14) + (42,)
        for y in range(0, size, 4):
            pen.line((0, y, size, y), fill=tone, width=1)
        coated = coated.convert("RGBA")
        coated.alpha_composite(brush)
    image.paste(coated.convert("RGBA"))


def _hangar_floor(size, role, fill, seam, line):
    """Coated metal deck. One tile is 3.6 m, painted at 4K so the plates hold up underfoot."""
    from PIL import Image, ImageDraw

    image = Image.new("RGBA", (size, size), seam + (255,))
    draw = ImageDraw.Draw(image)
    plates = 2
    gutter = max(14, size // 80)
    bevel = max(10, size // 160)
    hi = _shade(fill, 26)
    lo = _shade(fill, -34)
    inner_line = line + (255,)
    for row in range(plates):
        for col in range(plates):
            x0, y0 = col * size // plates, row * size // plates
            x1, y1 = (col + 1) * size // plates, (row + 1) * size // plates
            face = (x0 + gutter, y0 + gutter, x1 - gutter - 1, y1 - gutter - 1)
            draw.rectangle(face, fill=fill + (255,))
            draw.rectangle((face[0], face[1], face[2], face[1] + bevel), fill=hi + (255,))
            draw.rectangle((face[0], face[1], face[0] + bevel, face[3]), fill=hi + (255,))
            draw.rectangle((face[0], face[3] - bevel, face[2], face[3]), fill=lo + (255,))
            draw.rectangle((face[2] - bevel, face[1], face[2], face[3]), fill=lo + (255,))
            inset = gutter + bevel + size // 36
            draw.rectangle((x0 + inset, y0 + inset, x1 - inset, y1 - inset), outline=inner_line, width=max(3, size // 500))
            nest = inset + size // 14
            draw.rectangle((x0 + nest, y0 + nest, x1 - nest, y1 - nest), outline=seam + (255,), width=max(2, size // 800))
            _bolt_run(draw, x0 + inset, y0 + inset, x1 - inset, y1 - inset, seam, line, max(90, size // 22))
    _floor_wear(image, fill)
    _floor_lane(draw, size, role)
    return image


def _bolt_run(draw, x0, y0, x1, y1, seam, line, step):
    radius = max(7, step // 10)
    core = max(3, radius // 3)
    posts = []
    x = x0
    while x <= x1:
        posts.append((x, y0))
        posts.append((x, y1))
        x += step
    y = y0 + step
    while y < y1:
        posts.append((x0, y))
        posts.append((x1, y))
        y += step
    for x, y in posts:
        draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=seam + (255,))
        draw.ellipse((x - core, y - core, x + core, y + core), fill=line + (255,))


def _floor_wear(image, fill):
    from PIL import Image, ImageChops, ImageDraw

    size = image.width
    grain = Image.effect_noise((size, size), 14).convert("L")
    grain = grain.point(lambda value: 228 + (value - 128) // 8)
    tint = Image.merge("RGB", (grain, grain, grain))
    worn = ImageChops.multiply(image.convert("RGB"), tint)
    marks = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    pen = ImageDraw.Draw(marks)
    scuff = _shade(fill, 42) + (56,)
    grime = _shade(fill, -50) + (40,)
    for index in range(28):
        y = (index * 577) % size
        drift = ((index * 97) % 240) - 120
        pen.line((0, y, size, y + drift), fill=scuff if index % 3 else grime, width=1 + index % 2)
    worn = worn.convert("RGBA")
    worn.alpha_composite(marks)
    image.paste(worn)


def _floor_lane(draw, size, role):
    if role not in ("gantry_floor", "red_floor", "fluor_floor"):
        return
    mid = size // 2
    if role == "fluor_floor":
        paint = (226, 232, 236, 255)
        width = max(8, size // 140)
    else:
        paint = (206, 158, 28, 255)
        width = max(12, size // 90)
    inset = size // 8
    draw.rectangle((inset, mid - width, size - inset, mid + width), fill=paint)
    draw.rectangle((mid - width, inset, mid + width, size - inset), fill=paint)


def _station_deck(size):
    """Landing-pad steel. Cool plates, a cyan service channel, amber corner lamps."""
    from PIL import Image, ImageDraw

    seam = (6, 8, 12, 255)
    face = (34, 44, 56, 255)
    hi = (86, 104, 120, 255)
    lo = (14, 18, 26, 255)
    cyan = (92, 214, 228, 255)
    amber = (232, 148, 42, 255)
    image = Image.new("RGBA", (size, size), seam)
    draw = ImageDraw.Draw(image)
    gutter = max(18, size // 70)
    bevel = max(12, size // 140)
    for row in range(2):
        for col in range(2):
            x0, y0 = col * size // 2, row * size // 2
            x1, y1 = (col + 1) * size // 2 - 1, (row + 1) * size // 2 - 1
            plate = (x0 + gutter, y0 + gutter, x1 - gutter, y1 - gutter)
            draw.rectangle(plate, fill=face)
            draw.rectangle((plate[0], plate[1], plate[2], plate[1] + bevel), fill=hi)
            draw.rectangle((plate[0], plate[1], plate[0] + bevel, plate[3]), fill=hi)
            draw.rectangle((plate[0], plate[3] - bevel, plate[2], plate[3]), fill=lo)
            draw.rectangle((plate[2] - bevel, plate[1], plate[2], plate[3]), fill=lo)
            inset = gutter + bevel + size // 28
            draw.rectangle((x0 + inset, y0 + inset, x1 - inset, y1 - inset), outline=cyan, width=max(4, size // 420))
            radius = max(8, size // 180)
            for px, py in (
                (x0 + inset, y0 + inset), (x1 - inset, y0 + inset),
                (x0 + inset, y1 - inset), (x1 - inset, y1 - inset),
            ):
                draw.ellipse((px - radius, py - radius, px + radius, py + radius), fill=amber)
            hatch = inset + size // 10
            draw.rectangle((x0 + hatch, y0 + hatch, x1 - hatch, y1 - hatch), outline=lo, width=max(3, size // 640))
    _floor_wear(image, (34, 44, 56))
    return image


def _station_trim(size):
    """Pylon and curb metal, with one cyan band."""
    from PIL import Image, ImageDraw

    image = Image.new("RGBA", (size, size), (18, 24, 32, 255))
    draw = ImageDraw.Draw(image)
    band = max(10, size // 18)
    draw.rectangle((0, size // 2 - band, size, size // 2 + band), fill=(72, 196, 214, 255))
    draw.rectangle((band, band, size - band, size // 2 - band * 2), outline=(70, 86, 102, 255), width=max(4, size // 200))
    return image


def _hull_luma(size):
    """The hull photo, scaled up to cover the tile. Never shrink the source."""
    from PIL import Image

    cached = getattr(_hull_luma, "cache", None)
    if cached is not None and cached.size[0] == size:
        return cached
    source = Image.open(Path(__file__).with_name("sources") / "spacecraft-hull.jpg").convert("RGB")
    scale = max(size / source.width, size / source.height)
    if scale < 1:
        raise ValueError(f"Floor tile {size} would shrink the {source.size} hull photo.")
    scaled = source.resize((round(source.width * scale), round(source.height * scale)), Image.Resampling.LANCZOS)
    left = max(0, (scaled.width - size) // 2)
    top = max(0, (scaled.height - size) // 2)
    canvas = scaled.crop((left, top, left + size, top + size))
    _hull_luma.cache = canvas
    return canvas


def _tinted_hull(size, fill):
    """Hull plates, bolts, and scratches, recolored so the average is this floor's color."""
    import numpy as np
    from PIL import Image

    luma = np.asarray(_hull_luma(size).convert("L"), np.float32)
    mean = float(luma.mean()) or 1.0
    # Room color follows the photo's brightness. The added term keeps bolts visible on pale and dark floors.
    detail = (luma - mean) * 0.18
    color = np.array(fill, np.float32)
    rgb = np.clip(color * (luma / mean)[..., None] + detail[..., None], 0, 255).astype(np.uint8)
    return Image.fromarray(rgb, "RGB").convert("RGBA")


BODY_HULLS = {"hull_white", "hull_silver", "hull_black"}


def _body_photo():
    """Main hull photo. The preview banner is cropped off. The metal pixels are not scaled."""
    from PIL import Image

    source = Image.open(Path(__file__).with_name("sources") / "spacecraft-body.jpg").convert("RGBA")
    side = min(source.size)
    return source.crop((0, 0, side, side))


def paint_all(folder: Path, size: int = SIZE) -> list[Path]:
    from story_maps import paint_ship, paint_story, surface_kind

    folder.mkdir(parents=True, exist_ok=True)
    written = []
    for role, fill, seam, line, fraction in PANELS:
        ship = role.startswith(("hull_", "cap_")) or role == "glass"
        edge = FLOOR_SIZE if surface_kind(role) == "floor" or ship else size
        if ship:
            image = paint_ship(edge, role, fill, seam, line)
        elif architecture(role):
            image = paint_story(edge, role, fill, seam, line)
        else:
            image = _plate(edge, role, fill, seam, line, fraction)
        path = folder / f"{role}.png"
        image.save(path)
        written.append(path)
    written.append(_caution(folder, size))
    written.append(_seat(folder, size))
    return written


def _caution(folder: Path, size: int) -> Path:
    from PIL import Image, ImageDraw

    image = Image.new("RGBA", (size, size), (18, 18, 20, 255))
    draw = ImageDraw.Draw(image)
    band = size // 8
    yellow = (232, 176, 32, 255)
    black = (18, 18, 20, 255)
    for index in range(8):
        draw.rectangle((0, index * band, size, (index + 1) * band), fill=yellow if index % 2 == 0 else black)
    path = folder / "caution.png"
    image.save(path)
    return path


def _seat(folder: Path, size: int) -> Path:
    from PIL import Image, ImageDraw

    image = Image.new("RGBA", (size, size), (36, 48, 64, 255))
    draw = ImageDraw.Draw(image)
    for y in range(0, size, 8):
        shade = (48, 62, 80, 255) if (y // 8) % 2 == 0 else (32, 42, 56, 255)
        draw.rectangle((0, y, size, y + 4), fill=shade)
    path = folder / "seat.png"
    image.save(path)
    return path
