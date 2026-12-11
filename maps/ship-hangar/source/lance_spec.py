"""Shared silhouette for the AXNAIN fighter on the red-bay stands.

The side plate is the hangar painting: nose forward, white upper shell,
red lower hull and swept wings, a row of dark canopies, and a red fin
with a white cap. Bounds are the UV projection the mesh and the albedo share.
"""
from __future__ import annotations

from pathlib import Path

# Local ship space. Nose is +X, up is +Y, right is +Z.
# (x, y_top, y_bot, half_width)
STATIONS = (
    (7.35, 0.78, 0.62, 0.04),
    (6.55, 0.98, 0.48, 0.22),
    (5.55, 1.22, 0.36, 0.48),
    (4.35, 1.50, 0.30, 0.78),
    (2.85, 1.74, 0.26, 1.02),
    (1.15, 1.80, 0.24, 1.12),
    (-0.55, 1.64, 0.26, 1.06),
    (-2.25, 1.42, 0.30, 0.88),
    (-3.85, 1.20, 0.36, 0.58),
    (-5.25, 1.00, 0.44, 0.28),
    (-6.35, 0.82, 0.52, 0.06),
)
CHINE = 0.40
X0, X1 = -6.75, 7.60
Y0, Y1 = 0.10, 3.40
Z0, Z1 = -5.60, 5.60
SIDE_V = 0.48
PLAN_V0 = 0.52

RED = (228, 32, 36, 255)
RED_DEEP = (176, 16, 24, 255)
WHITE = (244, 247, 250, 255)
BLACK = (16, 18, 22, 255)
CANOPY = (8, 12, 18, 255)
LINE = (28, 32, 38, 255)
CYAN = (80, 210, 255, 255)


def chine_y(y_bot, y_top):
    return y_bot + (y_top - y_bot) * CHINE


def section(half, y_bot, y_top):
    """Cross-section (z, y) from the keel, up the right side, over the top."""
    chine = chine_y(y_bot, y_top)
    right = (
        (0.0, y_bot),
        (half * 0.62, y_bot + (chine - y_bot) * 0.35),
        (half * 0.96, y_bot + (chine - y_bot) * 0.74),
        (half, chine),
        (half * 0.68, chine + (y_top - chine) * 0.42),
        (half * 0.28, y_top - (y_top - chine) * 0.16),
        (0.0, y_top),
    )
    return right + tuple((-z, y) for z, y in reversed(right[1:-1]))


def wing_sample(t, s):
    """t is root to tip, s is leading edge to trailing edge. Returns x, y, z, half_thickness."""
    z = 0.82 + (5.42 - 0.82) * t
    x_le = 6.15 + (-1.55 - 6.15) * (t ** 0.86)
    x_te = -1.05 + (-2.55 - -1.05) * t
    x = x_le + (x_te - x_le) * s
    y = 0.66 - 0.14 * t
    thick = 0.20 * (1.0 - t) + 0.04
    return x, y, z, thick


def _u(x):
    return (x - X0) / (X1 - X0)


def _v_side(y):
    return SIDE_V * (y - Y0) / (Y1 - Y0)


def _v_plan(z):
    return PLAN_V0 + (1.0 - PLAN_V0) * (z - Z0) / (Z1 - Z0)


def paint(path: Path, size: int = 2048):
    from PIL import Image, ImageDraw

    image = Image.new("RGBA", (size, size), (12, 14, 18, 255))
    draw = ImageDraw.Draw(image)

    def px(u, v):
        return (u * (size - 1), (1.0 - v) * (size - 1))

    chines = [chine_y(row[2], row[1]) for row in STATIONS]
    draw.polygon(
        [px(_u(row[0]), _v_side(row[2])) for row in STATIONS]
        + [px(_u(row[0]), _v_side(row[1])) for row in reversed(STATIONS)],
        fill=RED,
    )
    draw.polygon(
        [px(_u(row[0]), _v_side(chine)) for row, chine in zip(STATIONS, chines)]
        + [px(_u(row[0]), _v_side(row[1])) for row in reversed(STATIONS)],
        fill=WHITE,
    )
    # Belly shadow, shared by the underside projection.
    draw.polygon(
        [px(_u(row[0]), _v_side(row[2])) for row in STATIONS]
        + [px(_u(row[0]), _v_side(row[2] + 0.10)) for row in reversed(STATIONS)],
        fill=RED_DEEP,
    )
    draw.rectangle([px(0, 0.12), px(1, 0.0)], fill=RED_DEEP)
    for row, nxt in zip(STATIONS, STATIONS[1:]):
        draw.line(
            [px(_u(row[0]), _v_side(row[2])), px(_u(row[0]), _v_side(row[1]))],
            fill=LINE,
            width=3,
        )
    draw.line(
        [px(_u(row[0]), _v_side(chine)) for row, chine in zip(STATIONS, chines)],
        fill=LINE,
        width=4,
    )

    fin = ((-5.70, 1.02), (-3.40, 1.08), (-3.92, 2.48), (-4.28, 3.16), (-5.00, 3.22))
    draw.polygon([px(_u(x), _v_side(y)) for x, y in fin], fill=RED)
    cap = ((-4.55, 2.62), (-4.02, 2.55), (-4.28, 3.16), (-5.00, 3.22))
    draw.polygon([px(_u(x), _v_side(y)) for x, y in cap], fill=WHITE)
    draw.line([px(_u(x), _v_side(y)) for x, y in fin], fill=LINE, width=3)

    # Black nose on the side elevation.
    nose = [row for row in STATIONS if row[0] >= 6.35]
    if len(nose) >= 2:
        draw.polygon(
            [px(_u(row[0]), _v_side(row[2])) for row in nose]
            + [px(_u(row[0]), _v_side(row[1])) for row in reversed(nose)]
            + [px(_u(7.55), _v_side(0.70))],
            fill=BLACK,
        )

    def blot(x0, x1, y, ry, rz, fill, plan=True, side=True):
        if side:
            draw.ellipse(
                [px(_u(x0), _v_side(y + ry)), px(_u(x1), _v_side(y - ry))],
                fill=fill,
            )
        if plan:
            draw.ellipse(
                [px(_u(x0), _v_plan(rz)), px(_u(x1), _v_plan(-rz))],
                fill=fill,
            )

    for x0, x1, y, ry, rz in (
        (3.55, 5.65, 1.38, 0.14, 0.34),
        (0.85, 3.15, 1.62, 0.14, 0.32),
        (-2.35, 0.15, 1.38, 0.12, 0.26),
    ):
        blot(x0, x1, y, ry, rz, CANOPY)
    blot(4.25, 5.45, 0.96, 0.16, 0.0, CANOPY, plan=False)
    blot(1.45, 2.55, 1.02, 0.12, 0.0, CANOPY, plan=False)
    blot(4.55, 5.15, 0.66, 0.06, 0.0, CYAN, plan=False)

    # Plan view. Wings first, then the white spine over the root.
    for sign in (1, -1):
        samples = (0.0, 0.22, 0.48, 0.74, 1.0)
        leading = [wing_sample(t, 0) for t in samples]
        trailing = [wing_sample(t, 1) for t in samples]
        poly = [px(_u(x), _v_plan(sign * z)) for x, y, z, thick in leading]
        poly += [px(_u(x), _v_plan(sign * z)) for x, y, z, thick in reversed(trailing)]
        draw.polygon(poly, fill=RED)
        edge = [px(_u(x), _v_plan(sign * z)) for x, y, z, thick in leading]
        draw.line(edge, fill=RED_DEEP, width=8)
    draw.polygon(
        [px(_u(row[0]), _v_plan(row[3])) for row in STATIONS]
        + [px(_u(row[0]), _v_plan(-row[3])) for row in reversed(STATIONS)],
        fill=WHITE,
    )
    if len(nose) >= 2:
        draw.polygon(
            [px(_u(row[0]), _v_plan(row[3])) for row in nose]
            + [px(_u(row[0]), _v_plan(-row[3])) for row in reversed(nose)],
            fill=BLACK,
        )
    for x0, x1, y, ry, rz in (
        (3.55, 5.65, 1.38, 0.14, 0.34),
        (0.85, 3.15, 1.62, 0.14, 0.32),
        (-2.35, 0.15, 1.38, 0.12, 0.26),
    ):
        blot(x0, x1, y, ry, rz, CANOPY, side=False)
    for t in (0.28, 0.55, 0.82):
        x, y, z, thick = wing_sample(t, 0)
        x2, y2, z2, thick2 = wing_sample(t, 1)
        draw.line([px(_u(x), _v_plan(z)), px(_u(x2), _v_plan(z2))], fill=LINE, width=3)
        draw.line([px(_u(x), _v_plan(-z)), px(_u(x2), _v_plan(-z2))], fill=LINE, width=3)
    draw.line(
        [px(_u(row[0]), _v_plan(0)) for row in STATIONS],
        fill=(180, 186, 194, 255),
        width=3,
    )
    image.save(path)
    return path
