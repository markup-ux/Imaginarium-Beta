"""Hub metal for the rooms. Hulls wear a separate armor plate.

Rooms keep the paired ribs, the wide cyan channel, and the amber index.
Ships keep one plate lap, a thin conduit, and lamps in the open paint.
Nothing closes into a square.
"""
from __future__ import annotations

# How the deck is finished. polish is the white halls. wet is the black apron.
GLOSS = {
    "hall": "polish",
    "twin": "polish",
    "capital": "polish",
    "drop": "polish",
    "fluor": "polish",
    "wet": "wet",
    "vault": "polish",
}

# clean: one plate. grid: four plates. lane: a guide cross. glow: a lit seam.
# inset: a dark pad inside a light plate, as in the engine vault.
FLOOR = {
    "hall": "clean",
    "capital": "clean",
    "twin": "clean",
    "wet": "dark",
    "gantry": "lane",
    "red": "lane",
    "drop": "grid",
    "fluor": "lane",
    "depot": "glow",
    "vault": "inset",
    "sky": "glow",
    "pad": "glow",
    "tube": "lane",
    "deck": "grid",
    "wall": "grid",
    "structure": "grid",
    "trim": "grid",
}


def family_of(role: str) -> str:
    if role in FLOOR or role in GLOSS:
        return role
    head = role.split("_", 1)[0]
    if head in FLOOR or head in GLOSS:
        return head
    if role.startswith("wall"):
        return "wall"
    return "trim"


def surface_kind(role: str) -> str:
    if role == "gantry":
        return "beam"
    if role.endswith("_ceil"):
        return "ceil"
    if role.endswith("_floor") or role in ("deck", "deck_dark"):
        return "floor"
    return "wall"


def finish_for(role: str):
    """Roughness, metal, specular, fresnel, fresnel tint."""
    kind = surface_kind(role)
    if kind == "beam":
        return 0.42, 0.22, 0.2, 0.08, "#FFD0A8"
    if kind == "wall":
        return 0.48, 0.24, 0.2, 0.1, "#D5F0FF"
    if kind == "ceil":
        return 0.46, 0.16, 0.14, 0.04, "#F3E4D0"
    gloss = GLOSS.get(family_of(role), "industrial")
    if gloss == "polish":
        return 0.12, 0.08, 0.42, 0.3, "#E7F6FF"
    if gloss == "wet":
        return 0.06, 0.62, 0.5, 0.4, "#D4F0FF"
    return 0.2, 0.46, 0.3, 0.2, "#D7F3FF"


def _mix(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def _rgba(rgb):
    return rgb + (255,)


def _luma(rgb) -> float:
    return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]


CYAN = (146, 216, 236)
AMBER = (228, 156, 58)


def paint_story(size: int, role: str, fill, seam, line):
    kind = surface_kind(role)
    if kind == "floor":
        return _deck(size, role, fill, line)
    if kind == "ceil":
        return _hub(size, fill, bloom=0.7, rail=0.35, brush=0.01, lights=False)
    if kind == "beam":
        return _hub(size, fill, bloom=0.25, rail=0.7, brush=0.02, lights=False, second=AMBER)
    return _wall_skin(size, fill, line)


def _deck(size, role, fill, line):
    mode = FLOOR.get(family_of(role), "grid")
    if mode == "lane":
        return _hub(size, fill, bloom=0.62, rail=0.85, brush=0.016, lights=False, second=line)
    if mode in ("glow", "dark"):
        return _hub(size, fill, bloom=0.95, rail=0.5, brush=0.02, lights=False)
    return _hub(size, fill, bloom=0.5, rail=0.4, brush=0.014, lights=False)


def _wall_skin(size, fill, line):
    second = line if _luma(line) > 140 else AMBER
    return _hub(size, fill, bloom=0.78, rail=0.62, brush=0.018, lights=True, second=second)


def _hub(size, fill, bloom, rail, brush, lights, second=AMBER, lamps=16, lamp_scale=240):
    """Lengthwise metal. A cyan channel, an amber or bay-colored index, dark reveals."""
    import numpy as np
    from PIL import Image, ImageDraw

    arr = np.empty((size, size, 4), np.float32)
    base = np.array(fill, np.float32)
    arr[:, :, 0], arr[:, :, 1], arr[:, :, 2] = base
    arr[:, :, 3] = 255
    axis = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None, None]
    # One full cycle, matched at the join, so the shade does not restart as a patch.
    drift = np.sin(axis * np.pi * 2.0) * 0.5 + 0.5
    cool = np.array(_mix(fill, (176, 206, 220), 0.22), np.float32)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - 0.1 * drift) + cool * (0.1 * drift)
    dark = np.array(_mix(fill, (6, 8, 12), 0.82), np.float32)
    for center in (0.2, 0.8):
        trench = np.exp(-((axis - center) ** 2) / 0.00009)
        arr[:, :, :3] = arr[:, :, :3] * (1.0 - trench) + dark * trench
    cyan = np.array(CYAN, np.float32)
    band = np.exp(-((axis - 0.5) ** 2) / 0.0024)
    core = np.exp(-((axis - 0.5) ** 2) / 0.00005)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - bloom * 0.62 * band) + cyan * (bloom * 0.62 * band)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - core * bloom) + np.array((232, 248, 255), np.float32) * (core * bloom)
    hot = np.array(second, np.float32)
    index = np.exp(-((axis - 0.62) ** 2) / 0.000035)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - rail * index) + hot * (rail * index)
    yy = np.arange(size, dtype=np.float32)[:, None, None]
    arr[:, :, :3] *= 1.0 + brush * np.sin(yy * 0.05 + axis * 0.0)
    arr[:, :, :3] += np.sin((yy * 0.41)) * 1.15
    image = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")
    if not lights:
        return image
    draw = ImageDraw.Draw(image)
    step = size / lamps
    radius = max(2, size // lamp_scale)
    y = int(size * 0.5)
    for i in range(lamps):
        x = step * (i + 0.5)
        color = CYAN if i % 4 else AMBER
        draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=_rgba(color))
    return image


def paint_ship(size: int, role: str, fill, seam, line):
    """Armor, not architecture. One plate lap, a thin conduit, lamps in the open paint."""
    if role in ("cap_window", "glass"):
        return _canopy_skin(size, fill, line)
    if role in ("hull_red", "hull_orange", "hull_yellow"):
        family = "paint"
    elif role in ("hull_black", "cap_gear"):
        family = "carbon"
    elif role == "hull_blue":
        family = "tide"
    else:
        family = "shell"
    return _armor(size, fill, family)


def _armor(size, fill, family):
    """A hull plate. The wall's paired ribs and wide pool stay off this skin."""
    import numpy as np
    from PIL import Image, ImageDraw

    arr = np.empty((size, size, 4), np.float32)
    base = np.array(fill, np.float32)
    arr[:, :, 0], arr[:, :, 1], arr[:, :, 2] = base
    arr[:, :, 3] = 255
    axis = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None, None]
    drift = np.sin(axis * np.pi * 2.0) * 0.5 + 0.5
    cool = np.array(_mix(fill, (160, 188, 204), 0.16), np.float32)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - 0.07 * drift) + cool * (0.07 * drift)
    lap = {"shell": 0.16, "paint": 0.22, "carbon": 0.2, "tide": 0.14}[family]
    groove = np.exp(-((axis - lap) ** 2) / 0.000045)
    lip = np.exp(-((axis - (lap + 0.03)) ** 2) / 0.000018)
    dark = np.array(_mix(fill, (6, 8, 12), 0.9), np.float32)
    lit = np.array(_mix(fill, (255, 255, 255), 0.62), np.float32)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - groove) + dark * groove
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - 0.7 * lip) + lit * (0.7 * lip)
    vein_at = {"shell": 0.42, "paint": 0.5, "carbon": 0.36, "tide": 0.46}[family]
    vein_sig = {"shell": 0.00007, "paint": 0.000045, "carbon": 0.000055, "tide": 0.00028}[family]
    vein_amt = {"shell": 0.78, "paint": 0.34, "carbon": 0.42, "tide": 0.88}[family]
    vein = np.exp(-((axis - vein_at) ** 2) / vein_sig)
    core = np.exp(-((axis - vein_at) ** 2) / (vein_sig * 0.18))
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - vein_amt * vein) + np.array(CYAN, np.float32) * (vein_amt * vein)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - 0.5 * vein_amt * core) + np.array((226, 246, 255), np.float32) * (0.5 * vein_amt * core)
    # One soft falloff, kept off both edges so the repeat does not grow a second rib.
    shade = np.exp(-((axis - 0.74) ** 2) / 0.003)
    arr[:, :, :3] *= 1.0 - (0.22 if family == "carbon" else 0.1) * shade
    yy = np.arange(size, dtype=np.float32)[:, None, None]
    brush = 0.04 if family == "carbon" else 0.016
    arr[:, :, :3] *= 1.0 + brush * np.sin(yy * 0.09)
    image = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")
    draw = ImageDraw.Draw(image)
    lap_y = int(size * lap)
    tick = max(6, size // 28)
    clip = _rgba(_mix(fill, (4, 6, 8), 0.75))
    for frac in (0.08, 0.27, 0.49, 0.71, 0.9):
        x = int(size * frac)
        draw.line((x, lap_y - tick // 5, x, lap_y + tick), fill=clip, width=max(2, size // 220))
    if family == "paint":
        y = int(size * 0.64)
        radius = max(3, size // 160)
        dash = size // 18
        step = size / 4
        for i in range(4):
            x = step * (i + 0.5)
            draw.rectangle((x - dash, y - radius, x + dash, y + radius), fill=_rgba(AMBER))
    elif family == "tide":
        y = int(size * 0.62)
        radius = max(4, size // 70)
        step = size / 4
        for i in range(4):
            x = step * (i + 0.5)
            draw.ellipse((x - radius, y - radius // 2, x + radius, y + radius // 2), fill=_rgba(CYAN))
    elif family == "carbon":
        y = int(size * 0.56)
        radius = max(4, size // 90)
        step = size / 5
        for i in range(5):
            x = step * (i + 0.5)
            draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=_rgba(AMBER))
    else:
        y = int(size * 0.3)
        half_h = max(3, size // 180)
        half_w = max(8, size // 70)
        step = size / 6
        for i in range(6):
            x = step * (i + 0.5)
            draw.rectangle((x - half_w, y - half_h, x + half_w, y + half_h), fill=(232, 246, 255, 255))
    return image


def _canopy_skin(size, fill, line):
    """Cockpit glass. A bright pane that falls off toward the rim, with no rib and no index line."""
    import numpy as np
    from PIL import Image

    arr = np.empty((size, size, 4), np.float32)
    pane = np.array(_mix(fill, (16, 58, 86), 0.62), np.float32)
    arr[:, :, 0], arr[:, :, 1], arr[:, :, 2] = pane
    arr[:, :, 3] = 255
    axis = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None, None]
    glow = np.exp(-((axis - 0.46) ** 2) / 0.018)
    core = np.exp(-((axis - 0.46) ** 2) / 0.00035)
    cyan = np.array(CYAN, np.float32)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - 0.82 * glow) + cyan * (0.82 * glow)
    arr[:, :, :3] = arr[:, :, :3] * (1.0 - 0.9 * core) + np.array((214, 242, 255), np.float32) * (0.9 * core)
    edge = np.clip((np.abs(axis - 0.5) - 0.28) / 0.22, 0.0, 1.0)
    arr[:, :, :3] *= 1.0 - 0.45 * edge
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")


