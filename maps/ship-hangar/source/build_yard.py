"""Ship Hangar: a walkable shipyard built from the hangar plates.

Twelve boardable craft share one floor. Service rooms, a catwalk, and the
ship interiors are the parts the pictures do not show. Floors and walls use
original inlaid tiles on the game's standard environment shader.
"""
from __future__ import annotations

import json
import math
import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
GAME = ROOT.parents[3]
KIT = ROOT.parents[1]
ZONE = "ship_hangar"
NAME = "Ship Hangar"
ENTRY = (0.0, 0.0, -11.0)
TH = 0.42
TAU = math.tau

render: dict[str, list] = {}
solid: list[tuple] = []
lights: list[dict] = []
checks: list[tuple] = []
BERTHS: list[dict] = []
SHOW_RENDER = True


def add(role, a, b, c, collision=False):
    if SHOW_RENDER:
        render.setdefault(role, []).append((a, b, c))
    if collision:
        solid.append((a, b, c))


def tri(role, a, b, c, collision=False, double=False):
    add(role, a, b, c, collision)
    if double:
        add(role, a, c, b, collision)


def ny(a, b, c):
    return (b[2] - a[2]) * (c[0] - a[0]) - (b[0] - a[0]) * (c[2] - a[2])


def tri_up(role, a, b, c, collision=False):
    if ny(a, b, c) < 0:
        b, c = c, b
    add(role, a, b, c, collision)


def quad(role, a, b, c, d, collision=False, double=False):
    tri(role, a, b, c, collision, double)
    tri(role, a, c, d, collision, double)


def quad_up(role, a, b, c, d, collision=False):
    if ny(a, b, c) < 0:
        b, d = d, b
    add(role, a, b, c, collision)
    add(role, a, c, d, collision)


class Frame:
    def __init__(self, x, y, z, yaw=0.0):
        self.x, self.y, self.z = x, y, z
        self.c, self.s = math.cos(yaw), math.sin(yaw)

    def p(self, x, y, z):
        return (
            self.x + self.c * x - self.s * z,
            self.y + y,
            self.z + self.s * x + self.c * z,
        )


WORLD = Frame(0, 0, 0)


def q(role, frame, a, b, c, d, collision=False, double=False):
    quad(role, frame.p(*a), frame.p(*b), frame.p(*c), frame.p(*d), collision, double)


def qu(role, frame, a, b, c, d, collision=False):
    quad_up(role, frame.p(*a), frame.p(*b), frame.p(*c), frame.p(*d), collision)


def box(role, x0, x1, y0, y1, z0, z1, collision=False, double=False, skip=""):
    if x1 - x0 < 1e-4 or y1 - y0 < 1e-4 or z1 - z0 < 1e-4:
        return
    faces = {
        "py": ((x0, y1, z0), (x0, y1, z1), (x1, y1, z1), (x1, y1, z0)),
        "ny": ((x0, y0, z1), (x0, y0, z0), (x1, y0, z0), (x1, y0, z1)),
        "px": ((x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (x1, y0, z1)),
        "nx": ((x0, y0, z1), (x0, y1, z1), (x0, y1, z0), (x0, y0, z0)),
        "pz": ((x0, y0, z1), (x0, y1, z1), (x1, y1, z1), (x1, y0, z1)),
        "nz": ((x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z0)),
    }
    for name, face in faces.items():
        if name in skip:
            continue
        quad(role, *face, collision, double)


def lbox(role, frame, x0, x1, y0, y1, z0, z1, collision=False, double=False, skip=""):
    if x1 - x0 < 1e-4 or y1 - y0 < 1e-4 or z1 - z0 < 1e-4:
        return
    faces = {
        "py": ((x0, y1, z0), (x0, y1, z1), (x1, y1, z1), (x1, y1, z0)),
        "ny": ((x0, y0, z1), (x0, y0, z0), (x1, y0, z0), (x1, y0, z1)),
        "px": ((x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (x1, y0, z1)),
        "nx": ((x0, y0, z1), (x0, y1, z1), (x0, y1, z0), (x0, y0, z0)),
        "pz": ((x0, y0, z1), (x0, y1, z1), (x1, y1, z1), (x1, y0, z1)),
        "nz": ((x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z0)),
    }
    for name, face in faces.items():
        if name in skip:
            continue
        q(role, frame, *face, collision=collision, double=double)


def disc(role, x, z, y, radius, n=28):
    hub = (x, y, z)
    ring = [(x + radius * math.cos(i * TAU / n), y, z + radius * math.sin(i * TAU / n)) for i in range(n)]
    for i, point in enumerate(ring):
        tri_up(role, hub, point, ring[(i + 1) % n])


def ring_band(role, x, z, y, inner, outer, n=20, thickness=0.18):
    for i in range(n):
        a0, a1 = i * TAU / n, (i + 1) * TAU / n
        for radius in (inner, outer):
            pass
        points = []
        for radius, angle in ((inner, a0), (inner, a1), (outer, a1), (outer, a0)):
            points.append((x + radius * math.cos(angle), y, z + radius * math.sin(angle)))
        quad_up(role, *points)
        quad(role, *[ (p[0], y + thickness, p[2]) for p in points], double=True)


def merge_gaps(gaps):
    merged = []
    for a, b, height in sorted(gaps):
        if b - a < 0.05:
            continue
        if merged and a <= merged[-1][1] + 0.02:
            pa, pb, ph = merged[-1]
            merged[-1] = (pa, max(pb, b), max(ph, height))
        else:
            merged.append((a, b, height))
    return merged


def segments(start, end, gaps):
    cursor = start
    for a, b, height in merge_gaps(gaps):
        a, b = max(a, start), min(b, end)
        if b <= a:
            continue
        if a > cursor + 0.04:
            yield "solid", cursor, a, None
        yield "gap", a, b, height
        cursor = b
    if end > cursor + 0.04:
        yield "solid", cursor, end, None


ROOMS = [
    ("atrium", -16, 16, -14, 16, 14, "hall_wall", "hall_floor", "wall_white", "nsew",
     {"n": [(-12, 12, 12)], "s": [(-4, 4, 5.5)], "e": [(-4, 4, 5.5)], "w": [(-4, 4, 5.5)]}),
    ("capital", -26, 26, 16, 84, 16, "capital_wall", "capital_floor", "capital_ceil", "new",
     {"n": [(-12, 12, 12)], "e": [(18, 34, 6), (46, 62, 6)], "w": [(20, 32, 6), (52, 74, 6)]}),
    ("west_link", -26, -16, -38, 16, 8, "gantry_wall", "gantry_floor", "gantry", "w",
     {"w": [(-34, -6, 5.5), (2, 14, 5.5)]}),
    ("gantry", -68, -26, 0, 48, 12, "gantry_wall", "gantry_floor", "gantry", "nw",
     {"n": [(-54, -38, 6)], "w": [(14, 24, 5), (32, 48, 8)]}),
    ("wet", -68, -26, -38, 0, 10, "wet_wall", "wet_floor", "wet_ceil", "nsw",
     {"n": [(-58, -36, 5.5)], "s": [(-42, -30, 5.5)], "w": [(-28, -12, 8)]}),
    ("twin", -62, -26, 48, 84, 12, "twin_wall", "twin_floor", "twin_ceil", "nw",
     {"n": [(-52, -36, 6)], "w": [(56, 74, 8)]}),
    ("depot", -62, -26, 84, 118, 10, "depot_wall", "depot_floor", "depot_ceil", "new",
     {"e": [(86, 92, 6), (94, 102, 6), (106, 113, 6), (113.4, 118, 6)]}),
    ("east_link", 16, 26, -40, 16, 8, "red_wall", "red_floor", "red_ceil", "e",
     {"e": [(-36, -6, 5.5), (2, 14, 5.5)]}),
    ("red", 26, 64, 0, 42, 12, "red_wall", "red_floor", "red_ceil", "ne",
     {"n": [(34, 48, 6)], "e": [(4, 18, 8), (22, 38, 8)]}),
    ("fluor", 26, 58, 42, 72, 10, "fluor_wall", "fluor_floor", "fluor_ceil", "ne",
     {"n": [(36, 54, 8)], "e": [(50, 60, 4.5)]}),
    ("drop", 26, 68, -40, 0, 12, "drop_wall", "drop_floor", "drop_ceil", "ne",
     {"n": [(36, 52, 6)], "e": [(-30, -14, 8)]}),
    ("tube", -8, 8, -90, -14, 7.5, "tube_wall", "tube_floor", "tube_ceil", "ew",
     {"w": [(-68, -46, 5.5)], "e": [(-70, -46, 5.5)]}),
    ("vault", 8, 68, -76, -40, 11, "vault_wall", "vault_floor", "vault_ceil", "nes",
     {"n": [(34, 50, 6)], "e": [(-66, -50, 8)]}),
    ("sky", -48, -8, -76, -38, 12, "sky_wall", "sky_floor", "sky_ceil", "nsw",
     {"w": [(-66, -48, 8)]}),
    ("ready", 58, 78, 46, 68, 5.5, "wall_white", "interior", "structure", "nse",
     {"e": [(50, 62, 5)]}),
    ("cage", -82, -68, 8, 32, 5.5, "structure", "deck", "structure", "nsw",
     {"w": [(12, 26, 5)]}),
    ("pad", -40, 40, 118, 174, 10, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("taxi", -26, 54, 84, 118, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("apron", -20, 20, -132, -90, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("west_run", -110, -82, -132, 118, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("east_run", 78, 100, -90, 118, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("south_run", -110, 100, -148, -132, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("east_south", 78, 100, -132, -90, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("north_east", 40, 100, 118, 136, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("north_west", -110, -40, 118, 136, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("sable_out", -82, -68, 32, 48, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("ember_out", -82, -68, -28, -12, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("twin_out", -82, -62, 56, 74, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("dusk_out", -82, -48, -66, -48, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("drop_out", 68, 78, -30, -14, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("kiln_out", 68, 78, -66, -50, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("lance_out", 64, 78, 4, 18, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("pike_out", 64, 78, 22, 38, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
    ("halo_out", 34, 54, 72, 84, 8, "pad_trim", "pad_floor", "pad_trim", "", {}),
]


def room_by_name(name):
    for room in ROOMS:
        if room[0] == name:
            return room
    raise KeyError(name)


def lamp(x0, x1, y, z0, z1, glow, room):
    box("trim", x0, x1, y, y + 0.16, z0, z1)
    box(glow, x0 + 0.06, x1 - 0.06, y - 0.05, y + 0.03, z0 + 0.05, z1 - 0.05, double=True)
    lights.append({"x": (x0 + x1) / 2, "y": y - 0.4, "z": (z0 + z1) / 2, "room": room})


def cornice(x0, x1, z0, z1, height):
    box("trim", x0, x1, 0, 0.28, z0, z1, True, True)
    box("trim", x0, x1, height - 0.55, height - 0.18, z0, z1)


def build_plates():
    """The ceiling, wall, and floor language of each hangar plate."""
    # Orange crane hall. Beams run the length of the bay, the way the plate does.
    for x in (-62, -50, -38):
        box("gantry", x, x + 1.15, 8.4, 11.5, 3, 45, True, True)
        box("gantry", x - 0.35, x + 1.5, 10.85, 11.55, 3, 45)
    for z in (8, 24, 40):
        box("gantry", -66, -28, 9.3, 10.3, z, z + 0.7, True, True)
    for z in (14, 20, 32, 36):
        for x0, x1 in ((-60, -51.4), (-48.5, -39.4), (-36.5, -30)):
            lamp(x0, x1, 10.15, z, z + 0.42, "light_white", "gantry")
    for z in range(4, 44, 6):
        box("light_white", -67.55, -67.15, 7.4, 9.6, z, z + 2.2, double=True)
    for x in range(-64, -30, 8):
        stripe(x, x + 0.12, 4, 44, "hull_yellow")
    stripe(-66, -30, 22.6, 23.15)
    # Wet apron: dark floor already, plus a service tug and a hotter pool.
    disc("light_orange", -48, -20, 0.015, 11)
    box("hull_black", -38, -34.5, 0, 1.15, -28, -25.2, True, True)
    box("hull_orange", -37.6, -34.9, 1.15, 1.7, -27.6, -25.6)
    box("light_orange", -36.2, -35.2, 0.7, 1.0, -27.8, -25.4, double=True)
    # Twin dock: white pilasters, coffered ceiling, red underglow.
    for z in (52, 60, 68, 76):
        box("trim", -61.7, -61.35, 0.3, 10.6, z, z + 0.28, True, True)
    cornice(-61.6, -61.2, 50, 82, 12)
    for x in range(-58, -30, 6):
        for z in range(52, 80, 6):
            lamp(x, x + 3.2, 11.35, z, z + 0.7, "light_white", "twin")
    box("light_red", -50, -38, 0.03, 0.1, 62, 70, double=True)
    # Red fighter bay: high windows, blue guide lights, a plaque behind the sign.
    box("trim", 63.15, 63.45, 5.2, 9.4, 12, 30, True, True)
    for z in range(2, 38, 5):
        box("light_white", 63.2, 63.55, 8.8, 10.6, z, z + 2.4, double=True)
        box("trim", 63.05, 63.25, 8.65, 10.8, z - 0.12, z + 2.55)
    for x in (32, 46, 58):
        lamp(x, x + 6, 11.15, 4, 4.4, "light_white", "red")
        lamp(x, x + 6, 11.15, 34, 34.4, "light_white", "red")
    for z in (6, 20, 34):
        box("light_cyan", 28, 60, 0.02, 0.07, z, z + 0.16, double=True)
    # Capital hall reads from the oculus and the long floor slots.
    for z in (28, 40, 58, 72):
        stripe(-18, -6, z, z + 0.16, "light_cyan")
        stripe(6, 18, z, z + 0.16, "light_cyan")
    for x in (-20, 20):
        for z in (24, 42, 60, 76):
            lamp(x - 2.2, x + 2.2, 15.2, z, z + 0.4, "light_white", "capital")
    build_tube()
    # Engine vault: transverse ribs and oval skylights.
    for x in (16, 28, 40, 52, 64):
        box("trim", x, x + 0.45, 7.4, 10.6, -74, -42, True, True)
        box("trim", x - 0.2, x + 0.7, 10.15, 10.7, -74, -42)
    for x in (22, 36, 50):
        box("light_white", x, x + 3.5, 10.55, 10.85, -64, -58, double=True)
        box("light_white", x, x + 3.5, 10.55, 10.85, -52, -46, double=True)
    # Sky pad: the ship sits in a pool of blue under the open aperture.
    disc("light_cyan", -28, -56, 0.03, 8.2)
    disc("hull_blue", -28, -56, 0.02, 5.4)
    box("trim", -46, -10, 11.2, 11.7, -74, -40)
    # Drop bay crane and the fluorescent hall's wall frames.
    box("structure", 30, 64, 10.4, 11.3, -22.4, -21.6, True, True)
    box("gantry", 30, 64, 9.5, 10.15, -22.2, -21.8)
    for z in (48, 56, 64):
        box("trim", 26.4, 26.7, 0.4, 8.8, z, z + 0.22, True, True)
    # Atrium skylight frame, so the hole reads as architecture.
    box("trim", -5.1, 5.1, 13.7, 14.15, -1.35, -1.0)
    box("trim", -5.1, 5.1, 13.7, 14.15, 7.0, 7.35)
    box("trim", -5.1, -4.6, 13.7, 14.15, -1.0, 7.0)
    box("trim", 4.6, 5.1, 13.7, 14.15, -1.0, 7.0)
    for x in (-10, 10):
        lamp(x - 1.5, x + 1.5, 13.2, -10, -9.4, "light_white", "atrium")
        lamp(x - 1.5, x + 1.5, 13.2, 12, 12.6, "light_white", "atrium")
    build_white_hall()
    build_signatures()


def span_box(role, x0, x1, y0, y1, z0, z1, hole=None):
    """A beam. If it crosses the skylight, keep only the parts outside the hole."""
    if x1 - x0 < 0.05 or z1 - z0 < 0.05:
        return
    if hole is None:
        box(role, x0, x1, y0, y1, z0, z1)
        return
    hx0, hx1, hz0, hz1 = hole
    if x1 <= hx0 or x0 >= hx1 or z1 <= hz0 or z0 >= hz1:
        box(role, x0, x1, y0, y1, z0, z1)
        return
    if x0 < hx0:
        box(role, x0, hx0, y0, y1, z0, z1)
    if x1 > hx1:
        box(role, hx1, x1, y0, y1, z0, z1)
    if z0 < hz0:
        box(role, max(x0, hx0), min(x1, hx1), y0, y1, z0, hz0)
    if z1 > hz1:
        box(role, max(x0, hx0), min(x1, hx1), y0, y1, hz1, z1)


def floor_grid(x0, x1, z0, z1, step=4.0, role="hall_frame"):
    x = x0 + step
    while x < x1 - 0.5:
        qu(role, WORLD, (x - 0.07, 0.02, z0 + 0.4), (x - 0.07, 0.02, z1 - 0.4),
           (x + 0.07, 0.02, z1 - 0.4), (x + 0.07, 0.02, z0 + 0.4))
        x += step
    z = z0 + step
    while z < z1 - 0.5:
        qu(role, WORLD, (x0 + 0.4, 0.02, z - 0.07), (x0 + 0.4, 0.02, z + 0.07),
           (x1 - 0.4, 0.02, z + 0.07), (x1 - 0.4, 0.02, z - 0.07))
        z += step


def wall_frames(x0, x1, z, into, height, gaps, along_x, role="hall_frame"):
    """Pilasters and a rail on one wall. `into` points from the wall into the room."""
    rail_y0, rail_y1 = 3.15, 3.42
    if along_x:
        for kind, a, b, _height in segments(x0 + 0.6, x1 - 0.6, gaps):
            if kind != "solid":
                continue
            box(role, a, b, rail_y0, rail_y1, min(z, z + into), max(z, z + into))
            t = a + 2.0
            while t < b - 0.4:
                box(role, t - 0.16, t + 0.16, 0.35, height - 0.55, min(z, z + into), max(z, z + into))
                t += 4.0
    else:
        for kind, a, b, _height in segments(x0, x1, gaps):
            if kind != "solid":
                continue
            box(role, min(z, z + into), max(z, z + into), rail_y0, rail_y1, a, b)
            t = a + 2.0
            while t < b - 0.4:
                box(role, min(z, z + into), max(z, z + into), 0.35, height - 0.55, t - 0.16, t + 0.16)
                t += 4.0


def build_white_hall():
    """Atrium and the capital hall: a beamed ceiling. Walls and floors are dressed later."""
    # s1: a dark floor border and a ring duct under the bright roof.
    box("trim", -15.6, 15.6, 0.015, 0.045, -13.6, -12.4)
    box("trim", -15.6, 15.6, 0.015, 0.045, 13.2, 14.4)
    box("trim", -15.6, -14.2, 0.015, 0.045, -13.6, 14.4)
    box("trim", 14.2, 15.6, 0.015, 0.045, -13.6, 14.4)
    for x0, x1, z0, z1 in ((-12, 12, 9.2, 10.6), (-12, 12, -8.6, -7.2), (-13.4, -12.0, -8.6, 10.6), (12.0, 13.4, -8.6, 10.6)):
        box("hall_wall", x0, x1, 10.4, 11.7, z0, z1)
    hole = (-5.2, 5.2, -1.4, 7.4)
    z = -10
    while z < 14:
        span_box("hall_frame", -14.5, 14.5, 12.7, 13.45, z, z + 0.42, hole)
        if not (hole[2] < z + 2.2 and z + 0.7 < hole[3]):
            box("light_white", -1.2, 1.2, 13.22, 13.36, z + 0.9, z + 1.3, double=True)
        z += 4
    x = -12
    while x < 14:
        span_box("hall_frame", x, x + 0.42, 12.85, 13.55, -12, 14, hole)
        x += 4
    z = 20
    while z < 82:
        box("capital_ceil", -23.5, 23.5, 14.55, 15.35, z, z + 0.42)
        box("light_white", -1.4, 1.4, 15.12, 15.26, z + 0.9, min(z + 1.4, 82), double=True)
        lights.append({"x": 0, "y": 13.6, "z": z + 1.6, "room": "capital"})
        z += 4
    box("capital_ceil", -16.2, -15.7, 14.7, 15.45, 18, 82)
    box("capital_ceil", 15.7, 16.2, 14.7, 15.45, 18, 82)


def build_signatures():
    """The one shape that makes each plate readable, in that room only."""
    # Door jambs at eye height, so the next hangar's color is visible from the atrium.
    box("capital_ceil", -12, -5.2, 0.2, 8.2, 15.35, 15.95)
    box("capital_ceil", 5.2, 12, 0.2, 8.2, 15.35, 15.95)
    box("capital_ceil", -5.5, -4.7, 0.3, 7.8, 16.2, 16.85)
    box("capital_ceil", 4.7, 5.5, 0.3, 7.8, 16.2, 16.85)
    box("capital_ceil", -5.5, 5.5, 6.8, 7.8, 16.2, 16.85)
    box("red_wall", 16.2, 16.85, 0.3, 5.3, -4.5, -3.6)
    box("red_wall", 16.2, 16.85, 0.3, 5.3, 3.6, 4.5)
    box("red_ceil", 16.2, 16.85, 4.6, 5.3, -4.5, 4.5)
    box("gantry_wall", -16.85, -16.2, 0.3, 5.3, -4.5, -3.6)
    box("gantry_wall", -16.85, -16.2, 0.3, 5.3, 3.6, 4.5)
    box("gantry", -16.85, -16.2, 4.6, 5.3, -4.5, 4.5)
    # s2 drop bay: yellow pad under the hauler, black ceiling of light panels.
    disc("hull_yellow", 48, -22, 0.02, 7.2)
    z = -36.0
    while z < -6:
        x = 30.0
        while x < 62:
            box("light_white", x, x + 2.8, 11.35, 11.58, z, z + 0.55, double=True)
            x += 6.4
        z += 4.2
    # s4 fluorescent bay: red service alcove on the east wall.
    box("hull_red", 56.4, 57.9, 0.3, 4.4, 48, 66)
    box("light_red", 57.05, 57.7, 1.1, 3.4, 50, 64, double=True)
    # s10 depot: yellow pad and cyan ceiling panels.
    disc("hull_yellow", -44, 100, 0.02, 7.5)
    for x in (-58, -46, -34):
        for z in (90, 102, 112):
            box("light_cyan", x, x + 4.2, 9.35, 9.58, z, z + 1.8, double=True)
    # s12 wet apron: yellow crane beams over the dark floor.
    for z in (-32, -20, -8):
        box("hull_yellow", -66, -28, 9.15, 9.48, z, z + 0.32)
    # s13 twin dock: coffer panels in the ceiling.
    for x in range(-56, -30, 8):
        for z in range(52, 80, 8):
            box("light_white", x, x + 2.6, 11.5, 11.72, z, z + 1.5, double=True)
    # s7 vault: black floor inserts between the light panels.
    for z in (-70, -60, -50):
        qu("hull_black", WORLD, (16, 0.02, z), (16, 0.02, z + 5), (32, 0.02, z + 5), (32, 0.02, z))
        qu("hull_black", WORLD, (42, 0.02, z), (42, 0.02, z + 5), (60, 0.02, z + 5), (60, 0.02, z))


PANEL = 3.6
PROUD = 0.09
# Dark joint on a light floor, light frame on a dark wall, so the plate grid reads.
FLOOR_JOINT = {
    "hall_floor": "hall_frame",
    "capital_floor": "capital_wall",
    "gantry_floor": "trim",
    "wet_floor": "wet_wall",
    "twin_floor": "trim",
    "depot_floor": "trim",
    "red_floor": "trim",
    "fluor_floor": "fluor_wall",
    "drop_floor": "drop_wall",
    "vault_floor": "vault_wall",
    "sky_floor": "structure",
    "interior": "trim",
    "deck": "trim",
}
WALL_FRAME = {
    "hall_wall": "hall_frame",
    "capital_wall": "structure",
    "gantry_wall": "trim",
    "wet_wall": "trim",
    "twin_wall": "trim",
    "depot_wall": "trim",
    "red_wall": "structure",
    "fluor_wall": "structure",
    "drop_wall": "structure",
    "vault_wall": "structure",
    "sky_wall": "structure",
    "wall_white": "trim",
    "structure": "trim",
}


def _floor_joints(x0, x1, z0, z1, role):
    x = math.ceil((x0 + 0.4) / PANEL) * PANEL
    while x < x1 - 0.4:
        stripe(x - 0.07, x + 0.07, z0 + 0.35, z1 - 0.35, role)
        x += PANEL
    z = math.ceil((z0 + 0.4) / PANEL) * PANEL
    while z < z1 - 0.4:
        stripe(x0 + 0.35, x1 - 0.35, z - 0.07, z + 0.07, role)
        z += PANEL


def _wall_courses(side, x0, x1, z0, z1, height, gaps, role):
    """Base, waist, and head rails, plus a mullion on every plate."""
    courses = ((0.02, 0.2), (height * 0.42, height * 0.42 + 0.14), (height - 0.22, height - 0.06))
    if side == "n":
        span0, span1 = x0, x1
        face0, face1 = z1 - TH - PROUD, z1 - TH - 0.012
    elif side == "s":
        span0, span1 = x0, x1
        face0, face1 = z0 + TH + 0.012, z0 + TH + PROUD
    elif side == "e":
        span0, span1 = z0, z1
        face0, face1 = x1 - TH - PROUD, x1 - TH - 0.012
    else:
        span0, span1 = z0, z1
        face0, face1 = x0 + TH + 0.012, x0 + TH + PROUD
    if face1 - face0 < 0.02:
        return

    def member(a, b, y0, y1):
        if side in "ns":
            box(role, a, b, y0, y1, face0, face1)
        else:
            box(role, face0, face1, y0, y1, a, b)

    for y0, y1 in courses:
        for kind, a, b, open_h in segments(span0 + 0.2, span1 - 0.2, gaps):
            if kind == "solid" or (open_h is not None and y0 >= open_h - 0.02):
                member(a, b, y0, y1)
    for kind, a, b, _open in segments(span0, span1, gaps):
        if kind != "solid" or b - a < 1.2:
            continue
        t = math.ceil((a + 0.5) / PANEL) * PANEL
        while t < b - 0.5:
            member(t - 0.08, t + 0.08, 0.2, height - 0.22)
            t += PANEL


def dress_shells():
    """Joints and mullions were drawn lines, not the shapes in the plates."""
    return
    for name, x0, x1, z0, z1, height, wall, floor, _ceiling, sides, gaps in ROOMS:
        if name == "tube":
            continue
        _floor_joints(x0, x1, z0, z1, FLOOR_JOINT.get(floor, "trim"))
        frame = WALL_FRAME.get(wall, "trim")
        for side in sides:
            _wall_courses(side, x0, x1, z0, z1, height, gaps.get(side, []), frame)


def build_rooms():
    rects = [(name, x0, x1, z0, z1) for name, x0, x1, z0, z1, *_ in ROOMS]
    for i, (name, ax0, ax1, az0, az1) in enumerate(rects):
        for other, bx0, bx1, bz0, bz1 in rects[i + 1:]:
            if ax0 < bx1 - 1e-4 and bx0 < ax1 - 1e-4 and az0 < bz1 - 1e-4 and bz0 < az1 - 1e-4:
                raise ValueError(f"Floors overlap: {name} and {other}")
    for name, x0, x1, z0, z1, height, wall, floor, ceiling, sides, gaps in ROOMS:
        qu(floor, WORLD, (x0, 0, z0), (x0, 0, z1), (x1, 0, z1), (x1, 0, z0), True)
        box("structure", x0 - 0.6, x1 + 0.6, -0.35, -0.03, z0 - 0.6, z1 + 0.6)
        checks.append(((x0 + x1) / 2, (z0 + z1) / 2, 0.0, f"{name} center"))
        if name == "atrium":
            hole = (-12, 12, -4.0, 11.0)
            slabs = [
                (x0, x1, z0, hole[2]), (x0, x1, hole[3], z1),
                (x0, hole[0], hole[2], hole[3]), (hole[1], x1, hole[2], hole[3]),
            ]
            for sx0, sx1, sz0, sz1 in slabs:
                box(ceiling, sx0, sx1, height - 0.08, height + 0.28, sz0, sz1, True, True)
            box("sky_day", hole[0], hole[1], height + 0.45, height + 0.62, hole[2], hole[3], double=True)
        elif name == "capital":
            hole = (-14, 14, 34, 66)
            slabs = [
                (x0, x1, z0, hole[2]), (x0, x1, hole[3], z1),
                (x0, hole[0], hole[2], hole[3]), (hole[1], x1, hole[2], hole[3]),
            ]
            for sx0, sx1, sz0, sz1 in slabs:
                box(ceiling, sx0, sx1, height - 0.08, height + 0.28, sz0, sz1, True, True)
            box(ceiling, hole[0], hole[1], height - 1.4, height - 0.08, hole[2], hole[2] + 1.15, True, True)
            box(ceiling, hole[0], hole[1], height - 1.4, height - 0.08, hole[3] - 1.15, hole[3], True, True)
            box(ceiling, hole[0], hole[0] + 1.15, height - 1.4, height - 0.08, hole[2], hole[3], True, True)
            box(ceiling, hole[1] - 1.15, hole[1], height - 1.4, height - 0.08, hole[2], hole[3], True, True)
            box("light_white", hole[0] + 1.5, hole[1] - 1.5, height - 0.42, height - 0.16, hole[2] + 1.5, hole[3] - 1.5, double=True)
            for cx, cz in ((-20, 28), (-20, 72), (20, 28), (20, 72)):
                box("structure", cx - 0.6, cx + 0.6, 0, height - 0.15, cz - 0.6, cz + 0.6, True, True)
        elif name == "sky":
            hole = (-34, -22, -64, -50)
            slabs = [
                (x0, x1, z0, hole[2]), (x0, x1, hole[3], z1),
                (x0, hole[0], hole[2], hole[3]), (hole[1], x1, hole[2], hole[3]),
            ]
            for sx0, sx1, sz0, sz1 in slabs:
                box(ceiling, sx0, sx1, height - 0.08, height + 0.28, sz0, sz1, True, True)
            box("sky_dusk", hole[0], hole[1], height + 0.5, height + 0.7, hole[2], hole[3], double=True)
        elif name in ("pad", "apron", "taxi", "west_run", "east_run", "south_run",
                      "east_south", "north_east", "north_west", "sable_out", "ember_out",
                      "twin_out", "dusk_out", "drop_out", "kiln_out", "lance_out", "pike_out", "halo_out"):
            pass
        else:
            box(ceiling, x0, x1, height - 0.08, height + 0.28, z0, z1, True, True)
        for side in sides:
            span0, span1 = (x0, x1) if side in "ns" else (z0, z1)
            if side == "n":
                wx0, wx1, wz0, wz1, along = x0, x1, z1 - TH, z1, "x"
            elif side == "s":
                wx0, wx1, wz0, wz1, along = x0, x1, z0, z0 + TH, "x"
            elif side == "e":
                wx0, wx1, wz0, wz1, along = x1 - TH, x1, z0, z1, "z"
            else:
                wx0, wx1, wz0, wz1, along = x0, x0 + TH, z0, z1, "z"
            for kind, a, b, open_h in segments(span0, span1, gaps.get(side, [])):
                if along == "x":
                    ix0, ix1, iz0, iz1 = a, b, wz0, wz1
                else:
                    ix0, ix1, iz0, iz1 = wx0, wx1, a, b
                if kind == "solid":
                    box(wall, ix0, ix1, 0, height, iz0, iz1, True, True)
                elif open_h < height - 0.25:
                    box(wall, ix0, ix1, open_h, height, iz0, iz1, True, True)
            for a, b, _height in gaps.get(side, []):
                mid = (max(a, span0) + min(b, span1)) / 2
                if side == "n":
                    pair = ((mid, z1 - 0.9), (mid, z1 + 0.9))
                elif side == "s":
                    pair = ((mid, z0 + 0.9), (mid, z0 - 0.9))
                elif side == "e":
                    pair = ((x1 - 0.9, mid), (x1 + 0.9, mid))
                else:
                    pair = ((x0 + 0.9, mid), (x0 - 0.9, mid))
                for px, pz in pair:
                    checks.append((px, pz, 0.0, f"{name} {side} door"))
        step = 7.5
        x = x0 + 3
        while x < x1 - 2:
            z = z0 + 3
            while z < z1 - 2:
                lights.append({"x": x, "y": height - 1.15, "z": z, "room": name})
                z += step
            x += step
    # Fighter door in the tube mouth. The lintel stays above a 6 m opening.
    box("structure", -8, -5, 0, 7.5, -90.2, -89.55, True, True)
    box("structure", 5, 8, 0, 7.5, -90.2, -89.55, True, True)
    box("structure", -5, 5, 6, 7.5, -90.2, -89.55, True, True)
    dress_shells()


def build_pad():
    """Open pads past the capital door and the tube mouth, clear for a ship to roll out and lift."""
    def curb(x0, x1, z0, z1):
        box("pad_trim", x0, x1, 0, 0.42, z0, z1, True, True)

    def pylon(x, z, room):
        box("pad_trim", x - 0.7, x + 0.7, 0, 5.4, z - 0.7, z + 0.7, True, True)
        box("light_cyan", x - 0.45, x + 0.45, 5.4, 5.7, z - 0.45, z + 0.45, double=True)
        lights.append({"x": x, "y": 6.4, "z": z, "room": room})

    # Capital's own lane, clear of the depot doors on the west and Halo's lane on the east.
    curb(-12.85, -12.05, 88, 114)
    curb(12.05, 12.85, 88, 114)
    curb(53.15, 54, 90, 118)
    curb(-40, -26, 118, 119.0)
    curb(-40, -39.15, 118, 174)
    curb(39.15, 40, 118, 174)
    curb(-40, 40, 173.15, 174)
    # Outer edge of the shared ring. Mouths onto the pads stay open.
    curb(-110, -109.15, -132, 118)
    curb(99.15, 100, -132, 118)
    curb(-110, 100, -148, -147.15)
    curb(-110, -40, 135.15, 136)
    curb(40, 100, 135.15, 136)
    ring_band("light_cyan", 0, 146, 0.04, 15.2, 16.4, 28, 0.08)
    disc("pad_trim", 0, 146, 0.03, 4.2)
    disc("light_cyan", 0, 146, 0.05, 1.3)
    for x, z in ((-32, 130), (32, 130), (-32, 162), (32, 162)):
        pylon(x, z, "pad")

    # South apron. The south edge joins the shared ring.
    curb(-20, -19.15, -132, -90)
    curb(19.15, 20, -132, -90)
    curb(-9.2, -8.4, -128, -118)
    curb(8.4, 9.2, -128, -118)
    curb(-9.2, -8.4, -104, -94)
    curb(8.4, 9.2, -104, -94)
    ring_band("light_cyan", 0, -111, 0.04, 8.2, 9.2, 24, 0.08)
    disc("pad_trim", 0, -111, 0.03, 2.6)
    disc("light_cyan", 0, -111, 0.05, 0.9)
    for x in (-14, 14):
        pylon(x, -124, "apron")
    # Jambs on each private exit so the spur reads apart from the shared ring.
    for x0, x1, z0, z1, across in (
        (-82, -68, 32, 48, "z"),
        (-82, -68, -28, -12, "z"),
        (-82, -62, 56, 74, "z"),
        (-82, -48, -66, -48, "z"),
        (68, 78, -30, -14, "z"),
        (68, 78, -66, -50, "z"),
        (64, 78, 4, 18, "z"),
        (64, 78, 22, 38, "z"),
        (34, 54, 72, 84, "x"),
    ):
        if across == "z":
            curb(x0, x1, z0, z0 + 0.55)
            curb(x0, x1, z1 - 0.55, z1)
        else:
            curb(x0, x0 + 0.55, z0, z1)
            curb(x1 - 0.55, x1, z0, z1)


def build_tube():
    """Launch tube from its plate: chevron walls, a paneled floor, ceiling light slots."""
    doors = {"-": (-68, -46), "+": (-70, -46)}
    z = -86
    while z < -18:
        far, near = z, z + 3.6
        for sign, side in ((-1, "-"), (1, "+")):
            door = doors[side]
            if not (far < door[1] and door[0] < near):
                outer, inner = sign * 7.55, sign * 6.62
                quad("wall_white",
                     (outer, 0.45, far), (outer, 5.35, far),
                     (inner, 4.65, near), (inner, 1.05, near), double=True)
                quad("wall_dark",
                     (outer, 0.4, far), (outer, 5.5, far),
                     (outer, 5.5, far + 0.28), (outer, 0.4, far + 0.28), double=True)
                lo, hi = sorted((sign * 6.72, sign * 6.95))
                box("light_red", lo, hi, 0.55, 0.68, near - 0.7, near, double=True)
                lo, hi = sorted((sign * 6.85, sign * 7.35))
                box("light_white", lo, hi, 5.15, 5.32, far + 0.4, near - 0.3, double=True)
        z += 4.2
    for x in (-3.5, -1.15, 1.15, 3.5):
        z = -86
        while z < -18:
            box("light_white", x - 0.22, x + 0.22, 7.02, 7.26, z, z + 6.4, double=True)
            lights.append({"x": x, "y": 6.2, "z": z + 3.2, "room": "tube"})
            z += 7.6
    box("light_white", -5.2, 5.2, 6.85, 7.22, -88.6, -82.5, double=True)
    lights.append({"x": 0, "y": 6.0, "z": -85, "room": "tube"})


def stripe(x0, x1, z0, z1, role="caution"):
    qu(role, WORLD, (x0, 0.02, z0), (x0, 0.02, z1), (x1, 0.02, z1), (x1, 0.02, z0))


def build_markings():
    # The atrium plate is a clean white floor. The lane starts at the north door.
    stripe(-14, -5.2, 15.2, 15.9)
    stripe(5.2, 14, 15.2, 15.9)
    stripe(15.2, 15.9, -3.2, 3.2)
    stripe(-15.9, -15.2, -3.2, 3.2)
    disc("caution", 48, -22, 0.025, 9.2)
    disc("trim", 48, -22, 0.03, 7.4)
    disc("light_orange", -46, -20, 0.02, 6.5)
    for z in range(-34, -4, 4):
        stripe(-64, -30, z, z + 0.16, "light_orange")
    for x in range(-60, -30, 5):
        for z in range(52, 80, 5):
            box("light_white", x, x + 2.4, 11.35, 11.52, z, z + 0.18, double=True)


def build_bridge():
    y = 6.35
    qu("deck", WORLD, (-36, y, 11.15), (-36, y, 14.7), (36, y, 14.7), (36, y, 11.15), True)
    checks.append((0, 12.9, y, "gallery"))
    for z in (11.15, 14.35):
        box("structure", -36, 36, y, y + 1.05, z, z + 0.12, True, True)
    box("structure", -36, -35.7, y, y + 1.05, 11.15, 14.7, True, True)
    box("structure", 35.7, 36, y, y + 1.05, 11.15, 14.7, True, True)
    # Leave stair openings in the rails.
    stairs_world(-44, -36, 11.4, 14.4, 0, y, "caution")
    stairs_world(44, 36, 11.4, 14.4, 0, y, "caution")
    checks.append((-40, 12.9, y * 0.5, "west gallery stair"))
    checks.append((40, 12.9, y * 0.5, "east gallery stair"))
    for x in (-6, -2, 2, 6):
        box("hull_black", x - 0.7, x + 0.7, y, y + 0.95, 13.3, 14.35)
        box("light_cyan", x - 0.55, x + 0.55, y + 0.72, y + 0.9, 13.25, 13.4, double=True)
    lights.append({"x": 0, "y": y + 2.2, "z": 12.9, "room": "gallery"})


def stairs_world(x0, x1, z0, z1, y0, y1, role):
    steps = max(2, round(abs(y1 - y0) / 0.16))
    for i in range(steps):
        t0, t1 = i / steps, (i + 1) / steps
        xa = x0 + (x1 - x0) * t0
        xb = x0 + (x1 - x0) * t1
        y = y0 + (y1 - y0) * t1
        qu(role, WORLD, (xa, y, z0), (xa, y, z1), (xb, y, z1), (xb, y, z0), True)
        box("trim", min(xa, xb), max(xa, xb), y0 + (y1 - y0) * t0, y, z0, z0 + 0.08, double=True)


def stairs_local(frame, x0, x1, z0, z1, y0, y1, role):
    steps = max(2, round(abs(y1 - y0) / 0.16))
    for i in range(steps):
        t0, t1 = i / steps, (i + 1) / steps
        xa = x0 + (x1 - x0) * t0
        xb = x0 + (x1 - x0) * t1
        ya = y0 + (y1 - y0) * t0
        yb = y0 + (y1 - y0) * t1
        qu(role, frame, (xa, yb, z0), (xa, yb, z1), (xb, yb, z1), (xb, yb, z0), True)
        q("trim", frame, (xa, ya, z0), (xa, yb, z0), (xa, yb, z1), (xa, ya, z1), double=True)


def covered(x, y, z, openings):
    return any(a <= x <= b and c <= y <= d and e <= z <= f for a, b, c, d, e, f in openings)


def loft(role, frame, sections, openings=()):
    for (x0, ring0), (x1, ring1) in zip(sections, sections[1:]):
        for i, p0 in enumerate(ring0):
            p1 = ring0[(i + 1) % len(ring0)]
            q0 = ring1[i]
            q1 = ring1[(i + 1) % len(ring1)]
            cx = (x0 + x1) / 2
            cy = (p0[0] + p1[0] + q0[0] + q1[0]) / 4
            cz = (p0[1] + p1[1] + q0[1] + q1[1]) / 4
            if covered(cx, cy, cz, openings):
                continue
            q(role, frame, (x0, *p0), (x0, *p1), (x1, *q1), (x1, *q0), double=True)
    for x, ring, sign in ((sections[0][0], sections[0][1], -1), (sections[-1][0], sections[-1][1], 1)):
        cy = sum(p[0] for p in ring) / len(ring)
        cz = sum(p[1] for p in ring) / len(ring)
        center = frame.p(x, cy, cz)
        world = [frame.p(x, y, z) for y, z in ring]
        for i, a in enumerate(world):
            b = world[(i + 1) % len(world)]
            if sign > 0:
                tri(role, center, a, b, double=True)
            else:
                tri(role, center, b, a, double=True)


def sections(x0, x1, lift, ry, rz, n=10, count=8, profile=None):
    profile = profile or (lambda t: 1.0)
    out = []
    for i in range(count):
        t = i / (count - 1)
        scale = profile(t)
        x = x0 + (x1 - x0) * t
        ring = []
        for k in range(n):
            angle = k * TAU / n
            ring.append((lift + ry * scale * math.cos(angle), rz * scale * math.sin(angle)))
        out.append((x, ring))
    return out


def fighter_profile(t):
    if t < 0.14:
        return 0.22 + 0.78 * (t / 0.14)
    if t > 0.8:
        return max(0.06, 1 - (t - 0.8) / 0.2)
    return 1.0


def panel(role, frame, corners, y, thick=0.08):
    top = [(x, y + thick, z) for x, z in corners]
    bot = [(x, y, z) for x, z in corners]
    q(role, frame, top[0], top[1], top[2], top[3], double=True)
    q(role, frame, bot[3], bot[2], bot[1], bot[0], double=True)
    for i in range(4):
        j = (i + 1) % 4
        q(role, frame, bot[i], bot[j], top[j], top[i], double=True)


def swept_wing(frame, x_root_tail, x_root_nose, x_tip, z_root, z_tip, y, role, thick=0.1):
    chord = (x_root_nose - x_root_tail) * 0.42
    corners = [
        (x_root_tail, z_root), (x_root_nose, z_root),
        (x_tip, z_tip), (x_tip - chord, z_tip),
    ]
    panel(role, frame, corners, y, thick)
    panel("hull_orange" if role != "hull_orange" else "hull_black", frame,
          [corners[0], corners[1],
           ((corners[1][0] + corners[2][0]) / 2, (corners[1][1] + corners[2][1]) / 2),
           ((corners[0][0] + corners[3][0]) / 2, (corners[0][1] + corners[3][1]) / 2)],
          y + thick + 0.01, 0.02)


def engine(frame, x, y, z, radius, length, body, glow):
    loft(body, frame, sections(x, x + length, y, radius, radius, 8, 3, lambda t: 1 - 0.25 * t))
    disc_local(glow, frame, x, y, z, radius * 0.72)


def disc_local(role, frame, x, y, z, radius, n=10):
    hub = frame.p(x, y, z)
    ring = [frame.p(x, y + radius * math.cos(i * TAU / n), z + radius * math.sin(i * TAU / n)) for i in range(n)]
    for i, point in enumerate(ring):
        tri(role, hub, point, ring[(i + 1) % n], double=True)


def climb(frame, axis, span_high, span_low, width0, width1, y_high, y_low, role="caution"):
    """Stairs with a 16 cm rise and at least a 30 cm tread. The top overlaps the deck."""
    rise = abs(y_high - y_low)
    count = max(2, math.ceil(rise / 0.16 - 1e-9))
    need = count * 0.30
    if abs(span_low - span_high) < need - 1e-6:
        sign = span_low - span_high
        span_low = span_high + math.copysign(need, sign if abs(sign) > 1e-6 else -1)
    if abs(width1 - width0) < 1.4:
        mid = (width0 + width1) / 2
        width0, width1 = mid - 0.7, mid + 0.7
    land = span_high + math.copysign(0.16, span_high - span_low if abs(span_high - span_low) > 1e-6 else 1)
    for i in range(count):
        t0, t1 = i / count, (i + 1) / count
        a = span_low + (land - span_low) * t0
        b = span_low + (land - span_low) * t1
        yb = y_low + (y_high - y_low) * t1
        if axis == "x":
            qu(role, frame, (a, yb, width0), (a, yb, width1), (b, yb, width1), (b, yb, width0), True)
        else:
            qu(role, frame, (width0, yb, a), (width1, yb, a), (width1, yb, b), (width0, yb, b), True)
    return span_low


def berth(frame, x0, x1, y, z0, z1, face_x, face_z):
    """A 42 cm cushion with room to stand in front of it and sit."""
    x0, x1 = min(x0, x1), max(x0, x1)
    z0, z1 = min(z0, z1), max(z0, z1)
    lbox("seat", frame, x0, x1, y, y + 0.42, z0, z1, True)
    cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
    point = frame.p(cx, y, cz)
    fx = frame.c * face_x - frame.s * face_z
    fz = frame.s * face_x + frame.c * face_z
    length = math.hypot(fx, fz) or 1.0
    BERTHS.append({
        "x": round(point[0], 3),
        "floor": round(point[1], 3),
        "z": round(point[2], 3),
        "height": 0.42,
        "facing_x": round(fx / length, 4),
        "facing_z": round(fz / length, 4),
    })


def cabin_shell(frame, x0, x1, y0, y1, z0, z1, door, floor_role="interior"):
    """Standing cabin: 2.2 m of headroom and a door 1.4 m wide by 2.0 m tall."""
    y1 = max(y1, y0 + 2.2)
    qu(floor_role, frame, (x0, y0, z0), (x0, y0, z1), (x1, y0, z1), (x1, y0, z0), True)
    lbox("interior", frame, x0, x1, y1, y1 + 0.1, z0, z1, True, True)
    side, gap0, gap1 = door
    wall0, wall1 = (x0, x1) if side in ("nz", "pz") else (z0, z1)
    if gap1 < gap0:
        gap0, gap1 = gap1, gap0
    if gap1 - gap0 < 1.4 and wall1 - wall0 >= 1.9:
        mid = (gap0 + gap1) / 2
        gap0 = max(wall0 + 0.25, mid - 0.7)
        gap1 = min(wall1 - 0.25, gap0 + 1.4)
    lintel = min(y0 + 2.0, y1 - 0.08)
    walls = {
        "px": (x1, x1 + TH, y0, y1, z0, z1, "x"),
        "nx": (x0 - TH, x0, y0, y1, z0, z1, "x"),
        "pz": (x0, x1, y0, y1, z1, z1 + TH, "z"),
        "nz": (x0, x1, y0, y1, z0 - TH, z0, "z"),
    }
    for name, (a0, a1, b0, b1, c0, c1, axis) in walls.items():
        if name != side:
            lbox("interior", frame, a0, a1, b0, b1, c0, c1, True, True)
            continue
        if axis == "z":
            lbox("interior", frame, x0, gap0, y0, y1, c0, c1, True, True)
            lbox("interior", frame, gap1, x1, y0, y1, c0, c1, True, True)
            lbox("interior", frame, gap0, gap1, lintel, y1, c0, c1, True, True)
        else:
            lbox("interior", frame, a0, a1, y0, y1, z0, gap0, True, True)
            lbox("interior", frame, a0, a1, y0, y1, gap1, z1, True, True)
            lbox("interior", frame, a0, a1, lintel, y1, gap0, gap1, True, True)


def cockpit(frame, floor_y, door):
    """Open cockpit a person can walk into and sit in. Walls stop at the shoulder."""
    x0, x1, z0, z1 = -0.45, 3.35, -0.9, 0.9
    wall = floor_y + 1.2
    qu("interior", frame, (x0, floor_y, z0), (x0, floor_y, z1), (x1, floor_y, z1), (x1, floor_y, z0), True)
    lbox("interior", frame, x0 - 0.12, x0, floor_y, wall, z0, z1, True, True)
    opening0, opening1 = 0.1, 1.7
    if door == "nose":
        lbox("interior", frame, x0, x1, floor_y, wall, z0 - 0.12, z0, True, True)
        lbox("interior", frame, x0, x1, floor_y, wall, z1, z1 + 0.12, True, True)
        lbox("interior", frame, x1, x1 + 0.12, floor_y, wall, z0, -0.7, True, True)
        lbox("interior", frame, x1, x1 + 0.12, floor_y, wall, 0.7, z1, True, True)
        climb(frame, "x", x1, x1 + 3.4, -0.7, 0.7, floor_y, 0)
        berth(frame, 0.35, 1.15, floor_y, -0.34, 0.34, 1, 0)
    else:
        lbox("interior", frame, x1, x1 + 0.12, floor_y, wall, z0, z1, True, True)
        sign = -1 if door == "-z" else 1
        near, far = (z0, z0 - 0.12) if sign < 0 else (z1, z1 + 0.12)
        closed0, closed1 = (z1, z1 + 0.12) if sign < 0 else (z0 - 0.12, z0)
        lbox("interior", frame, x0, x1, floor_y, wall, min(closed0, closed1), max(closed0, closed1), True, True)
        lbox("interior", frame, x0, opening0, floor_y, wall, min(near, far), max(near, far), True, True)
        lbox("interior", frame, opening1, x1, floor_y, wall, min(near, far), max(near, far), True, True)
        climb(frame, "z", near, near + sign * 3.5, opening0, opening1, floor_y, 0)
        berth(frame, 2.35, 3.1, floor_y, -0.34, 0.34, 1, 0)


def fighter(name, x, z, yaw, length=15, beam=1.15, height=0.95, lift=2.15,
            body="hull_silver", accent="hull_orange", glass="glass", door="-z",
            wings=8.2, stand=0.0, nose_light="light_red", spine=None):
    frame = Frame(x, stand, z, yaw)
    nose, tail = length * 0.52, -length * 0.48
    door_x0, door_x1 = -1.1, 2.2
    if door == "-z":
        opening = (door_x0 - 0.4, door_x1 + 0.4, lift - height, lift + height * 0.85, -beam - 0.2, -beam * 0.15)
        ramp_z = (-beam * 0.15, -beam - 3.4)
        shell_door = ("nz", door_x0, door_x1)
    elif door == "+z":
        opening = (door_x0 - 0.4, door_x1 + 0.4, lift - height, lift + height * 0.85, beam * 0.15, beam + 0.2)
        ramp_z = (beam * 0.15, beam + 3.4)
        shell_door = ("pz", door_x0, door_x1)
    else:
        opening = (nose - 3.2, nose + 0.4, lift - height * 0.2, lift + height, -0.9, 0.9)
        ramp_z = None
        shell_door = ("px", -0.7, 0.7)
    loft(body, frame, sections(tail, nose, lift, height, beam, profile=fighter_profile), (opening,))
    if spine:
        loft(spine, frame, sections(tail + 1.4, nose - 1.1, lift + height * 0.62, height * 0.28, beam * 0.48, 6, 5, fighter_profile))
    swept_wing(frame, -1.2, 3.4, 1.1, beam * 0.75, wings, lift + 0.05, accent, 0.16)
    swept_wing(frame, -1.2, 3.4, 1.1, -beam * 0.75, -wings, lift + 0.05, accent, 0.16)
    # Leading-edge glow, the orange slash on the gantry and wet-apron ships.
    if accent == "hull_orange":
        for side in (-1, 1):
            lbox("light_orange", frame, 0.4, 2.6, lift + 0.02, lift + 0.14, side * beam * 0.9, side * (beam * 0.9 + 0.12), double=True)
            lbox("hull_black", frame, -0.2, 1.4, lift - 0.15, lift + 0.2, side * (beam + 0.15), side * (beam + 0.55))
            lbox("light_orange", frame, 0.05, 1.05, lift - 0.05, lift + 0.12, side * (beam + 0.22), side * (beam + 0.48), double=True)
    panel(accent, frame, [(tail + 0.2, -0.15), (tail + 1.6, -0.15), (tail + 1.3, 0.15), (tail + 0.2, 0.15)], lift + height + 0.2, 1.15)
    loft(glass, frame, sections(0.6, nose - 0.8, lift + height * 0.72, height * 0.48, beam * 0.62, 8, 4,
                                lambda t: 0.35 + 0.65 * math.sin(t * math.pi)))
    engine(frame, tail - 0.2, lift, beam * 0.45, 0.38, 1.1, "hull_black", "light_red")
    engine(frame, tail - 0.2, lift, -beam * 0.45, 0.38, 1.1, "hull_black", "light_red")
    box_light = frame.p(nose - 0.05, lift, 0)
    lbox(nose_light, frame, nose - 0.15, nose + 0.05, lift - 0.12, lift + 0.12, -0.12, 0.12, double=True)
    if stand <= 0.01:
        for gx, gz in ((-1.4, beam * 0.7), (-1.4, -beam * 0.7), (2.4, 0)):
            lbox("hull_black", frame, gx - 0.08, gx + 0.08, 0.15, lift - height + 0.05, gz - 0.08, gz + 0.08)
            lbox("hull_black", frame, gx - 0.28, gx + 0.28, 0.05, 0.28, gz - 0.12, gz + 0.12)
    floor_y = lift - height + 0.28
    cockpit(frame, floor_y, "nose" if door == "nose" else door)
    seat_x = frame.p(1.5, floor_y, 0)
    checks.append((seat_x[0], seat_x[2], floor_y, name))
    lights.append({"x": box_light[0], "y": box_light[1] + 0.4, "z": box_light[2], "room": "engine"})
    return frame


def build_lumen():
    """White atrium ship. The belly stair faces the arrival pad."""
    frame = Frame(0, 0, 3.2, math.pi / 2)
    lift, height, beam, length = 2.55, 1.05, 1.25, 13
    nose, tail = length * 0.5, -length * 0.5
    opening = (-5.2, -0.8, 0.2, 1.9, -0.85, 0.85)
    loft("hull_white", frame, sections(tail, nose, lift, height, beam, profile=fighter_profile), (opening,))
    swept_wing(frame, -2.4, 4.6, -0.2, beam * 0.55, 10.2, lift - 0.05, "hull_white", 0.22)
    swept_wing(frame, -2.4, 4.6, -0.2, -beam * 0.55, -10.2, lift - 0.05, "hull_white", 0.22)
    panel("hull_white", frame, [(tail + 0.2, -0.16), (tail + 2.8, -0.16), (tail + 2.2, 0.16), (tail + 0.4, 0.16)],
          lift + height * 0.15, 2.15)
    loft("hull_blue", frame, sections(-0.4, 2.8, lift + 0.15, 0.22, 0.85, 6, 3, lambda t: 1))
    loft("glass", frame, sections(0.4, nose - 1.2, lift + 0.85, 0.48, 0.7, 8, 4, lambda t: 0.4 + 0.6 * math.sin(math.pi * t)))
    floor_y = 1.72
    cabin_shell(frame, -1.2, 4.4, floor_y, floor_y + 2.2, -1.05, 1.05, ("nx", -0.7, 0.7))
    climb(frame, "x", -1.05, -7.6, -0.75, 0.75, floor_y, 0)
    berth(frame, 1.6, 2.5, floor_y, 0.5, 1.0, 1, 0)
    berth(frame, 1.6, 2.5, floor_y, -1.0, -0.5, 1, 0)
    checks.append((frame.p(-1.05, floor_y, 0)[0], frame.p(-1.05, floor_y, 0)[2], floor_y, "Lumen stair"))
    checks.append((frame.p(0.4, floor_y, 0)[0], frame.p(0.4, floor_y, 0)[2], floor_y, "Lumen"))
    for gz in (-1.5, 1.5):
        lbox("hull_black", frame, -1.2, -1.0, 0, lift - height, gz - 0.1, gz + 0.1)
        lbox("hull_black", frame, 2.2, 2.4, 0, lift - height, -0.1, 0.1)


def build_twin():
    """Front-facing twin pod. The hatch is the slot between the pods."""
    frame = Frame(-44, 0, 66, -math.pi / 2)
    for side in (-1, 1):
        pod = Frame(frame.p(0, 0, side * 2.15)[0], 0, frame.p(0, 0, side * 2.15)[2], -math.pi / 2)
        loft("hull_white", pod, sections(-5.2, 6.2, 2.2, 0.85, 1.15, profile=fighter_profile))
        loft("glass", pod, sections(2.4, 5.4, 2.7, 0.38, 0.55, 8, 3, lambda t: 0.45 + 0.55 * math.sin(math.pi * t)))
        lbox("hull_red", pod, 4.6, 5.5, 2.35, 3.15, -0.7 * side, 0.15 * side if False else -0.2, double=True)
        # Red chevron on the nose.
        a = pod.p(5.7, 2.5, -0.55)
        b = pod.p(6.5, 2.15, 0)
        c = pod.p(5.7, 2.5, 0.55)
        d = pod.p(5.15, 2.15, 0)
        tri("hull_red", a, b, d, double=True)
        tri("hull_red", d, b, c, double=True)
        engine(pod, -5.5, 2.15, 0, 0.42, 0.8, "hull_black", "light_cyan")
    floor_y = 1.85
    cabin_shell(frame, -1.8, 3.6, floor_y, floor_y + 2.2, -1.05, 1.05, ("nx", -0.7, 0.7))
    climb(frame, "x", -1.65, -5.6, -0.75, 0.75, floor_y, 0)
    berth(frame, 1.2, 2.1, floor_y, 0.5, 1.0, 1, 0)
    berth(frame, 1.2, 2.1, floor_y, -1.0, -0.5, 1, 0)
    checks.append((frame.p(-0.4, floor_y, 0)[0], frame.p(-0.4, floor_y, 0)[2], floor_y, "Pair"))


def build_capital():
    """Long white ship. Cargo ramp, hold, then a dorsal deck and bridge."""
    frame = Frame(0, 0, 50, 0)
    # Faceted house-shaped hull.
    def house(x, scale_y, scale_z):
        shape = [(0.15, 1), (0.62, 1), (1, 0.28), (1, -0.28), (0.62, -1), (0.15, -1)]
        return x, [(3.15 + y * 3.4 * scale_y, z * 4.3 * scale_z) for y, z in shape]
    stations = [house(x, s, s) for x, s in ((-16, 0.55), (-12, 0.92), (-4, 1), (8, 1), (14, 0.72), (17, 0.28))]
    door = (-2.2, 3.4, 2.4, 5.6, -4.6, -2.6)
    loft("hull_white", frame, stations, (door,))
    for side in (-1, 1):
        panel("hull_white", frame, [(-13, side * 1.2), (6, side * 1.2), (2, side * 9.5), (-8, side * 8.2)], 4.3, 0.16)
    engine(frame, -17.2, 4.3, 1.6, 0.7, 1.4, "hull_black", "light_red")
    engine(frame, -17.2, 4.3, -1.6, 0.7, 1.4, "hull_black", "light_red")
    lbox("hull_blue", frame, -12, 13, 4.85, 5.35, -4.55, -4.2, double=True)
    lbox("hull_blue", frame, -12, 13, 4.85, 5.35, 4.2, 4.55, double=True)
    lbox("glass", frame, 9.2, 15.4, 5.6, 6.7, -1.35, 1.35, double=True)
    floor_y = 3.15
    # Hold with a south door and an east stair opening in the ceiling, modeled as walls.
    qu("interior", frame, (-7, floor_y, -2.4), (-7, floor_y, 2.4), (9, floor_y, 2.4), (9, floor_y, -2.4), True)
    # Ceiling stays open over the stair, from the door to the dorsal landing.
    lbox("interior", frame, -7, 1.15, 5.55, 5.75, -2.4, 2.4, True, True)
    lbox("interior", frame, 1.15, 9.3, 5.55, 5.75, -2.4, -1.05, True, True)
    lbox("interior", frame, 1.15, 9.3, 5.55, 5.75, 1.05, 2.4, True, True)
    for x in (-7, 8.7):
        lbox("interior", frame, x, x + 0.3, floor_y, 5.6, -2.4, 2.4, True, True)
    lbox("interior", frame, -7, -2.4, floor_y, 5.6, -2.7, -2.4, True, True)
    lbox("interior", frame, 3.6, 9, floor_y, 5.6, -2.7, -2.4, True, True)
    lbox("interior", frame, -2.4, 3.6, 5.15, 5.6, -2.7, -2.4, True, True)
    lbox("interior", frame, -7, 9, floor_y, 5.6, 2.4, 2.7, True, True)
    climb(frame, "z", -2.4, -8.8, -0.8, 0.8, floor_y, 0)
    berth(frame, -5.4, -3.6, floor_y, 1.35, 2.05, 1, 0)
    berth(frame, -5.4, -3.6, floor_y, -2.05, -1.4, 1, 0)
    # Dorsal walk and bridge. The stair lands on the nose side of the deck.
    dorsal = 7.05
    qu("hull_white", frame, (-12, dorsal, -1.35), (-12, dorsal, 1.35), (1.2, dorsal, 1.35), (1.2, dorsal, -1.35), True)
    qu("hull_white", frame, (9.15, dorsal, -1.35), (9.15, dorsal, 1.35), (12, dorsal, 1.35), (12, dorsal, -1.35), True)
    qu("hull_white", frame, (1.2, dorsal, -1.35), (1.2, dorsal, -1.05), (9.15, dorsal, -1.05), (9.15, dorsal, -1.35), True)
    qu("hull_white", frame, (1.2, dorsal, 1.05), (1.2, dorsal, 1.35), (9.15, dorsal, 1.35), (9.15, dorsal, 1.05), True)
    for z in (-1.35, 1.2):
        lbox("structure", frame, -12, 1.2, dorsal, dorsal + 1.0, z, z + 0.12, True, True)
        lbox("structure", frame, 9.15, 12, dorsal, dorsal + 1.0, z, z + 0.12, True, True)
    climb(frame, "x", 9.15, 1.35, -0.75, 0.75, dorsal, floor_y)
    hold = frame.p(-4.2, floor_y, 0)
    checks.append((hold[0], hold[2], floor_y, "Ship Hangar hold"))
    checks.append((frame.p(10.4, dorsal, 0)[0], frame.p(10.4, dorsal, 0)[2], dorsal, "Ship Hangar dorsal"))
    lbox("glass", frame, 10.5, 14.5, dorsal, dorsal + 2.15, -1.15, 1.15, double=True)
    qu("interior", frame, (10.6, dorsal, -1.05), (10.6, dorsal, 1.05), (14.2, dorsal, 1.05), (14.2, dorsal, -1.05), True)
    lbox("interior", frame, 14.2, 14.5, dorsal, dorsal + 2.15, -1.15, 1.15, True, True)
    lbox("interior", frame, 10.5, 14.5, dorsal + 2.15, dorsal + 2.28, -1.15, 1.15, True, True)
    berth(frame, 12.3, 13.15, dorsal, 0.45, 0.95, 1, 0)
    berth(frame, 12.3, 13.15, dorsal, -0.95, -0.45, 1, 0)
    lbox("light_cyan", frame, 13.8, 14.3, dorsal + 1.15, dorsal + 1.35, -0.8, 0.8, double=True)
    checks.append((frame.p(11.2, dorsal, 0)[0], frame.p(11.2, dorsal, 0)[2], dorsal, "Ship Hangar bridge"))


def build_hauler():
    """Black-and-white dropship. The side bay is open at deck level."""
    frame = Frame(48, 0, -22, 0)
    stations = []
    for x, scale in ((-8, 0.7), (-4, 1), (3, 1), (7, 0.8), (9.5, 0.4)):
        shape = [(1.15, 1.3), (2.6, 1.6), (3.5, 0.4), (3.5, -0.4), (2.4, -1.5), (0.7, -1.2)]
        stations.append((x, [(y * scale, z * 2.3 * scale) for y, z in shape]))
    # Open the west flank.
    opening = (-8.5, -1.5, 0.2, 3.2, -4.2, -1.6)
    loft("hull_black", frame, stations, (opening,))
    panel("hull_white", frame, [(-6, -2.2), (6, -2.2), (5, -5.4), (-4, -5.0)], 2.3, 0.2)
    panel("hull_white", frame, [(-6, 2.0), (6, 2.0), (4, 5.2), (-4, 4.6)], 2.5, 0.2)
    engine(frame, 8.6, 2.2, 1.3, 0.55, 1.0, "hull_black", "light_orange")
    engine(frame, 8.6, 2.2, -1.3, 0.55, 1.0, "hull_black", "light_orange")
    floor_y = 0.42
    qu("interior", frame, (-6.5, floor_y, -2.3), (-6.5, floor_y, 2.2), (6.5, floor_y, 2.2), (6.5, floor_y, -2.3), True)
    lbox("interior", frame, -6.5, 6.5, 3.15, 3.35, -2.3, 2.2, True, True)
    lbox("interior", frame, 6.2, 6.5, floor_y, 3.2, -2.3, 2.2, True, True)
    lbox("interior", frame, -6.5, -0.8, floor_y, 3.2, -2.55, -2.3, True, True)
    lbox("interior", frame, 0.8, 6.5, floor_y, 3.2, -2.55, -2.3, True, True)
    lbox("interior", frame, -0.8, 0.8, 2.45, 3.2, -2.55, -2.3, True, True)
    lbox("interior", frame, -6.5, 6.5, floor_y, 3.2, 2.2, 2.45, True, True)
    lbox("interior", frame, -6.8, -6.5, floor_y, 3.2, -2.3, -0.2, True, True)
    lbox("interior", frame, -6.8, -6.5, floor_y, 3.2, 0.9, 2.2, True, True)
    climb(frame, "z", -2.3, -5.8, -0.8, 0.8, floor_y, 0)
    qu("interior", frame, (6.5, floor_y, -1.3), (6.5, floor_y, 1.3), (8.4, floor_y, 1.3), (8.4, floor_y, -1.3), True)
    lbox("glass", frame, 6.6, 8.6, floor_y + 1.15, floor_y + 2.3, -1.35, 1.35, double=True)
    berth(frame, 7.15, 7.95, floor_y, 0.4, 1.05, 1, 0)
    berth(frame, 7.15, 7.95, floor_y, -1.05, -0.4, 1, 0)
    cargo = frame.p(0, floor_y, 0)
    pit = frame.p(7.5, floor_y, 0)
    checks.append((cargo[0], cargo[2], floor_y, "Hauler"))
    checks.append((pit[0], pit[2], floor_y, "Hauler cockpit"))


def build_stands():
    """Two red-and-white fighters on maintenance stands, canopies open to the stairs."""
    for index, (x, z) in enumerate(((40, 12), (52, 28))):
        frame = Frame(x, 2.2, z, math.pi)
        box("hull_red", x - 2.4, x + 2.4, 0, 0.35, z - 1.6, z + 1.6, True, True)
        for sx, sz in ((-1.7, -1.75), (-1.7, 1.75), (1.7, -1.75), (1.7, 1.75)):
            box("hull_red", x + sx - 0.16, x + sx + 0.16, 0.35, 2.2, z + sz - 0.16, z + sz + 0.16, True, True)
        qu("hull_red", WORLD, (x - 2.2, 2.2, z - 2.2), (x - 2.2, 2.2, z + 2.2), (x + 2.6, 2.2, z + 2.2), (x + 2.6, 2.2, z - 2.2), True)
        stairs_world(x + 6.8, x + 2.6, z - 0.75, z + 0.75, 0, 2.2, "caution")
        # Wide red delta with a white spine, the AXNAIN fighters on their stands.
        panel("hull_red", frame, [(6.4, -0.4), (6.4, 0.4), (-5.2, 4.8), (-5.2, -4.8)], 0.22, 0.2)
        panel("hull_white", frame, [(5.6, -0.55), (5.6, 0.55), (-3.4, 1.25), (-3.4, -1.25)], 0.42, 0.34)
        panel("hull_red", frame, [(-2.2, 0.55), (4.2, 0.4), (1.5, 4.8), (-4.4, 4.2)], 0.28, 0.1)
        panel("hull_red", frame, [(-2.2, -0.55), (4.2, -0.4), (1.5, -4.8), (-4.4, -4.2)], 0.28, 0.1)
        panel("hull_white", frame, [(-5.4, -0.18), (-3.2, -0.18), (-3.6, 0.18), (-5.4, 0.18)], 0.7, 1.35)
        for cx, cz in ((4.4, 0), (1.5, 0), (-1.1, 0)):
            loft("glass", frame, sections(cx - 0.85, cx + 0.7, 1.05, 0.28, 0.48, 8, 4,
                                          lambda t: 0.4 + 0.6 * math.sin(math.pi * t)))
        lbox("light_cyan", frame, 5.85, 6.35, 0.55, 0.82, -0.16, 0.16, double=True)
        q("glass", frame, (1.6, 1.55, -0.55), (1.6, 1.55, 0.55), (4.8, 2.85, 0.4), (4.8, 2.85, -0.4), double=True)
        berth(frame, 0.5, 1.3, 0.0, 0.55, 1.15, 1, 0)
        berth(frame, 0.5, 1.3, 0.0, -1.15, -0.55, 1, 0)
        lbox("light_cyan", frame, 1.5, 2.2, 0.55, 0.72, -0.4, 0.4, double=True)
        pit = frame.p(0.6, 0.15, 0)
        # World y includes the stand because Frame y is 2.2 and local y is 0.15.
        checks.append((pit[0], pit[2], pit[1], "Lance" if index == 0 else "Pike"))
        top = (x + 4.5, 1.1, z)
        checks.append((top[0], top[2], top[1], "stand stair"))


def build_skiffs():
    for index, (x, z, yaw) in enumerate(((-48, 98, 0.4), (-38, 110, -0.6))):
        frame = Frame(x, 0, z, yaw)
        loft("hull_black", frame, sections(-2.6, 3.2, 0.55, 0.42, 1.35, 6, 4, lambda t: 0.85))
        loft("hull_yellow", frame, sections(-2.2, 2.8, 1.15, 0.48, 1.15, 8, 5, fighter_profile))
        floor_y = 0.72
        qu("interior", frame, (-1.5, floor_y, -0.85), (-1.5, floor_y, 0.85), (1.9, floor_y, 0.85), (1.9, floor_y, -0.85), True)
        lbox("hull_black", frame, -1.5, 1.9, floor_y, floor_y + 1.15, -1.05, -0.85, True, True)
        lbox("hull_black", frame, -1.5, 1.9, floor_y, floor_y + 1.15, 0.85, 1.05, True, True)
        lbox("hull_black", frame, 1.7, 1.95, floor_y, floor_y + 1.15, -0.85, 0.85, True, True)
        lbox("hull_black", frame, -1.5, -0.7, floor_y, floor_y + 1.15, -0.85, 0.85, True, True)
        lbox("light_cyan", frame, 1.5, 1.75, floor_y + 0.7, floor_y + 0.9, -0.35, 0.35, double=True)
        berth(frame, 0.55, 1.25, floor_y, -0.32, 0.32, 1, 0)
        for gz in (-0.85, 0.85):
            lbox("hull_black", frame, -1.6, -1.15, 0, 0.7, gz - 0.18, gz + 0.18)
            lbox("hull_black", frame, 1.3, 1.75, 0, 0.7, gz - 0.18, gz + 0.18)
        climb(frame, "z", -0.85, -3.2, -0.7, 0.7, floor_y, 0)
        spot = frame.p(0.4, floor_y, 0)
        checks.append((spot[0], spot[2], floor_y, "Skiff"))
        disc("hull_yellow", x, z, 0.03, 3.4)
        disc("trim", x, z, 0.04, 2.5)


def build_pods():
    """Walk-in orange service pods along the depot wall. Replaces the sealed boxes."""
    # The earlier sealed boxes remain as solid shells. Build the real pods clear of them.
    for index, (x, z) in enumerate(((-54, 92), (-54, 112))):
        # These overlap the mistaken solids if those used -56. They don't: solids were at -56.
        pass
    # Remove the sealed attempt by not having emitted a door. Rebuild at free spots.
    for x, z in ((-50, 90.5), (-50, 114)):
        box("hull_orange", x - 1.6, x + 1.6, 0, 0.12, z - 1.5, z + 1.5, True)
        box("hull_orange", x - 1.6, x + 1.6, 2.55, 2.8, z - 1.5, z + 1.5, True, True)
        box("hull_orange", x - 1.6, x - 1.35, 0, 2.6, z - 1.5, z + 1.5, True, True)
        box("hull_orange", x + 1.35, x + 1.6, 0, 2.6, z - 1.5, z + 1.5, True, True)
        box("hull_orange", x - 1.6, x + 1.6, 0, 2.6, z + 1.25, z + 1.5, True, True)
        box("hull_orange", x - 1.6, x - 0.7, 0, 2.6, z - 1.5, z - 1.25, True, True)
        box("hull_orange", x + 0.7, x + 1.6, 0, 2.6, z - 1.5, z - 1.25, True, True)
        box("hull_orange", x - 0.7, x + 0.7, 2.05, 2.6, z - 1.5, z - 1.25, True, True)
        qu("interior", WORLD, (x - 1.3, 0.12, z - 1.2), (x - 1.3, 0.12, z + 1.2), (x + 1.3, 0.12, z + 1.2), (x + 1.3, 0.12, z - 1.2), True)
        berth(WORLD, x - 1.15, x - 0.45, 0.12, z + 0.35, z + 1.1, 0, -1)
        box("light_white", x - 0.3, x + 0.3, 2.35, 2.5, z - 0.3, z + 0.3, double=True)
        checks.append((x, z, 0.12, "Pod"))
        lights.append({"x": x, "y": 2.2, "z": z, "room": "depot"})


def build_kiln():
    """Engine-first ship. The ramp runs between the bells into engineering."""
    frame = Frame(28, 0, -58, 0)
    loft("hull_silver", frame, sections(-7, 8, 2.4, 1.15, 1.45, profile=fighter_profile),
         ((-7.4, -3.2, 0.6, 3.4, -1.3, 1.3),))
    swept_wing(frame, -1, 3.2, 1.2, 1.1, 6.4, 2.5, "hull_silver")
    swept_wing(frame, -1, 3.2, 1.2, -1.1, -6.4, 2.5, "hull_silver")
    for side in (-1, 1):
        engine(frame, -8.2, 2.35, side * 1.55, 0.85, 1.5, "hull_black", "light_red")
    floor_y = 1.35
    cabin_shell(frame, -3.4, 4.6, floor_y, floor_y + 2.2, -1.1, 1.1, ("nx", -0.7, 0.7))
    climb(frame, "x", -3.25, -7.2, -0.75, 0.75, floor_y, 0)
    berth(frame, 1.4, 2.3, floor_y, 0.5, 1.05, 1, 0)
    berth(frame, 1.4, 2.3, floor_y, -1.05, -0.5, 1, 0)
    checks.append((frame.p(-1.2, floor_y, 0)[0], frame.p(-1.2, floor_y, 0)[2], floor_y, "Kiln"))


def build_dressing():
    # Orange gantry trusses.
    for x in range(-64, -28, 6):
        box("gantry", x, x + 0.35, 8.2, 11.4, 2, 46, True, True)
        box("gantry", x, x + 5.6, 10.7, 11.05, 2, 46)
        box("light_orange", x + 0.4, x + 5.2, 10.35, 10.55, 8, 8.25, double=True)
        box("light_orange", x + 0.4, x + 5.2, 10.35, 10.55, 24, 24.25, double=True)
        box("light_orange", x + 0.4, x + 5.2, 10.35, 10.55, 38, 38.25, double=True)
    # AXNAIN, east wall of the red bay.
    glyphs = {
        "A": ("01110", "10001", "10001", "11111", "10001", "10001", "10001"),
        "X": ("10001", "01010", "00100", "00100", "00100", "01010", "10001"),
        "N": ("10001", "11001", "10101", "10011", "10001", "10001", "10001"),
        "I": ("11111", "00100", "00100", "00100", "00100", "00100", "11111"),
    }
    cursor = 14.2
    for char in "AXNAIN":
        rows = glyphs[char]
        for row, bits in enumerate(rows):
            for col, bit in enumerate(bits):
                if bit == "1":
                    box("light_white", 63.35, 63.62, 11.5 - row * 0.42, 11.86 - row * 0.42,
                        cursor + col * 0.36, cursor + col * 0.36 + 0.3, double=True)
        cursor += 2.3
    # Ready room and parts cage, the rooms with no plate of their own.
    for z in (50, 55, 60, 65):
        box("hull_white", 74.6, 77.4, 0, 2.1, z, z + 0.35, True, True)
        box("interior", 74.8, 77.2, 0.4, 1.9, z + 0.35, z + 0.55)
    box("seat", 60, 68, 0.42, 0.9, 62, 66.5)
    for x, z in ((-78, 12), (-74, 14), (-78, 22), (-73, 26)):
        box("hull_orange", x, x + 1.4, 0, 0.8, z, z + 1.1, True, True)
        box("hull_black", x + 0.15, x + 1.25, 0.8, 1.35, z + 0.1, z + 1.0)
    box("hull_yellow", -80.2, -76.5, 0, 1.6, 16, 17.2, True, True)
    # Capital columns and the overhead ring.
    for x, z in ((-14, 34), (14, 34), (-14, 66), (14, 66)):
        box("capital_wall", x - 0.45, x + 0.45, 0, 16, z - 0.45, z + 0.45, True, True)
        box("light_cyan", x - 0.55, x + 0.55, 3.2, 3.45, z - 0.55, z + 0.55, double=True)
    ring_band("hull_orange", 0, 50, 15.15, 7.2, 11.4, n=16, thickness=0.35)
    disc("light_cyan", 0, 50, 15.55, 6.6, 24)
    for angle in range(0, 360, 45):
        rad = math.radians(angle)
        lights.append({"x": round(7.4 * math.cos(rad), 2), "y": 14.2, "z": round(50 + 7.4 * math.sin(rad), 2), "room": "capital"})
    # Fluorescent bay: housed tubes, not bare strips.
    z = 46.0
    while z < 70:
        box("trim", 30, 54, 9.35, 9.62, z, z + 0.55)
        box("light_white", 30.4, 53.6, 9.22, 9.38, z + 0.08, z + 0.47, double=True)
        z += 2.4
    # Sky-pad viewport, a round opening in the west wall seen past Dusk's nose.
    disc("sky_dusk", -47.7, -56, 4.6, 3.4)
    box("light_orange", -47.9, -47.5, 1.4, 7.8, -59.6, -52.4, double=True)


def build_ships():
    """Collision for every craft. The visible hulls come from Blender."""
    global SHOW_RENDER
    SHOW_RENDER = False
    try:
        _build_ship_collision()
    finally:
        SHOW_RENDER = True


def _build_ship_collision():
    build_lumen()
    fighter("Sable", -48, 26, 0, body="hull_silver", accent="hull_orange", door="-z", wings=8.4, spine="hull_white")
    fighter("Ember", -48, -20, 0.15, body="hull_silver", accent="hull_orange", door="+z", wings=8.0, spine="hull_white")
    build_twin()
    build_stands()
    build_skiffs()
    build_pods()
    fighter("Halo", 42, 56, math.pi, body="hull_white", accent="hull_blue", door="nose", wings=8.2, lift=1.7,
            spine="hull_blue", nose_light="light_cyan")
    build_hauler()
    fighter("Dart", 0, -52, -math.pi / 2, body="hull_white", accent="hull_black", door="+z",
            wings=4.6, length=13, beam=0.95, lift=1.85, spine="hull_white", nose_light="light_white")
    build_kiln()
    fighter("Dusk", -28, -56, math.pi, body="hull_blue", accent="hull_white", door="-z", wings=8.2, lift=1.9,
            spine="hull_white", nose_light="light_cyan")
    build_capital()


def floor_at(x, z, low, high):
    best = None
    for a, b, c in solid:
        ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
        vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
        det = ux * vz - uz * vx
        if abs(det) <= 1e-8:
            continue
        u = ((x - a[0]) * vz - (z - a[2]) * vx) / det
        v = (ux * (z - a[2]) - uz * (x - a[0])) / det
        y = a[1] + u * uy + v * vy
        if u >= -1e-4 and v >= -1e-4 and u + v <= 1.0001 and low <= y <= high:
            best = y if best is None else max(best, y)
    return best


def verify():
    failed = []
    for x, z, expected, label in checks:
        found = floor_at(x, z, expected - 0.35, expected + 0.35)
        if found is None or abs(found - expected) > 0.28:
            failed.append(f"{label}: expected {expected:.2f} at ({x:.2f}, {z:.2f}), found {found}")
    for dx, dz in ((0, 0), (0.35, 0), (-0.35, 0), (0, 0.35), (0, -0.35)):
        found = floor_at(ENTRY[0] + dx, ENTRY[2] + dz, -0.2, 0.2)
        if found is None:
            failed.append(f"entry sample {(dx, dz)} has no floor")
    if failed:
        raise SystemExit("Footing check failed:\n" + "\n".join(failed[:40]))


def export(groups, destination: Path):
    binary = bytearray()
    doc = dict(asset={"version": "2.0"}, scene=0, scenes=[{"nodes": []}],
               nodes=[], meshes=[], materials=[], bufferViews=[], accessors=[])

    def accessor(values, typ, dims):
        offset = len(binary)
        for value in values:
            binary.extend(struct.pack("<" + "f" * dims, *value))
        doc["bufferViews"].append(dict(buffer=0, byteOffset=offset, byteLength=len(binary) - offset, target=34962))
        item = dict(bufferView=len(doc["bufferViews"]) - 1, componentType=5126, count=len(values), type=typ)
        if typ == "VEC3":
            item.update(min=list(map(min, zip(*values))), max=list(map(max, zip(*values))))
        doc["accessors"].append(item)
        return len(doc["accessors"]) - 1

    index = 0
    for name, faces in groups.items():
        if not faces:
            continue
        points, uvs = [], []
        for a, b, c in faces:
            edge_u = [b[i] - a[i] for i in range(3)]
            edge_v = [c[i] - a[i] for i in range(3)]
            normal = (
                edge_u[1] * edge_v[2] - edge_u[2] * edge_v[1],
                edge_u[2] * edge_v[0] - edge_u[0] * edge_v[2],
                edge_u[0] * edge_v[1] - edge_u[1] * edge_v[0],
            )
            if normal[0] * normal[0] + normal[1] * normal[1] + normal[2] * normal[2] < 1e-12:
                continue
            axis = max(range(3), key=lambda i: abs(normal[i]))
            s, t = ((2, 1), (0, 2), (0, 1))[axis]
            points.extend((a, b, c))
            if name == "tube_floor":
                uvs.extend((((point[0] + 8) / 16, (point[2] + 90) / 76) for point in (a, b, c)))
            else:
                uvs.extend((point[s] / 3.6, point[t] / 3.6) for point in (a, b, c))
        if not points:
            continue
        material = len(doc["materials"])
        doc["materials"].append({"name": name})
        attributes = {"POSITION": accessor(points, "VEC3", 3), "TEXCOORD_0": accessor(uvs, "VEC2", 2)}
        doc["meshes"].append(dict(name=name, primitives=[dict(attributes=attributes, material=material)]))
        doc["nodes"].append(dict(name=name, mesh=material))
        doc["scenes"][0]["nodes"].append(material)
        index += 1
    if not doc["meshes"]:
        raise ValueError(f"No triangles for {destination.name}")
    doc["buffers"] = [dict(byteLength=len(binary))]
    raw = json.dumps(doc, separators=(",", ":")).encode()
    raw += b" " * ((-len(raw)) % 4)
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(
        struct.pack("<4sII", b"glTF", 2, 28 + len(raw) + len(binary))
        + struct.pack("<I4s", len(raw), b"JSON") + raw
        + struct.pack("<I4s", len(binary), b"BIN\0") + binary)


def linear(hex_color):
    value = hex_color.lstrip("#")
    out = []
    for offset in (0, 2, 4):
        code = int(value[offset:offset + 2], 16) / 255
        out.append(code / 12.92 if code <= 0.04045 else ((code + 0.055) / 1.055) ** 2.4)
    out.append(1.0)
    return out


FINISH = {
    "deck": ("metal", "#6E767E", "#A8B0B8", 0.86, 0.02, 0.06, 0),
    "deck_dark": ("metal", "#14181C", "#2C343C", 0.74, 0.04, 0.08, 0),
    "tube_floor": ("solid", "#FFFFFF", "#FFFFFF", 0.88, 0.0, 0.04, 0),
    "caution": ("solid", "#C48A12", "#FFD15A", 0.88, 0.0, 0.04, 0.15),
    "structure": ("metal", "#2A3038", "#66717C", 0.88, 0.0, 0.04, 0),
    "gantry": ("metal", "#C24A08", "#FF8A32", 0.88, 0.0, 0.04, 0.16),
    "wall_white": ("metal", "#D5DCE2", "#F4F7F8", 0.88, 0.0, 0.04, 0),
    "wall_dark": ("metal", "#1A1E24", "#3E4650", 0.88, 0.0, 0.04, 0),
    "trim": ("metal", "#14181E", "#3A424C", 0.88, 0.0, 0.04, 0),
    "hall_floor": ("solid", "#FFFFFF", "#FFFFFF", 0.9, 0.0, 0.03, 0),
    "hall_wall": ("solid", "#FFFFFF", "#FFFFFF", 0.9, 0.0, 0.03, 0),
    "hall_frame": ("solid", "#FFFFFF", "#FFFFFF", 0.9, 0.0, 0.03, 0),
    "hull_white": ("metal", "#E4EAF0", "#FFFFFF", 0.88, 0.0, 0.04, 0),
    "hull_silver": ("metal", "#C5CED6", "#F7FBFD", 0.88, 0.0, 0.04, 0),
    "hull_red": ("metal", "#9A1218", "#FF4A52", 0.88, 0.0, 0.04, 0),
    "hull_orange": ("metal", "#D24E08", "#FF9340", 0.88, 0.0, 0.04, 0.14),
    "hull_yellow": ("metal", "#E0A810", "#FFE58A", 0.88, 0.0, 0.04, 0.08),
    "hull_blue": ("metal", "#1C5878", "#A8D8EE", 0.88, 0.0, 0.04, 0),
    "hull_black": ("metal", "#0A0C10", "#2A3038", 0.88, 0.0, 0.04, 0),
    "lance_paint": ("solid", "#FFFFFF", "#FFFFFF", 0.88, 0.0, 0.04, 0),
    "glass": ("crystal", "#102838", "#C5E4F4", 0.82, 0.0, 0.04, 0),
    "interior": ("plaster", "#343A42", "#6E7680", 0.9, 0.0, 0.04, 0),
    "seat": ("linen", "#243044", "#4E6278", 0.92, 0.0, 0.03, 0),
    "light_white": ("solid", "#F4F8FF", "#FFFFFF", 0.8, 0.0, 0.04, 1.4),
    "light_cyan": ("solid", "#7FE7FF", "#E8FBFF", 0.8, 0.0, 0.04, 1.8),
    "light_orange": ("solid", "#FF8A3A", "#FFD0A8", 0.8, 0.0, 0.04, 1.6),
    "light_red": ("solid", "#FF3030", "#FFB0A8", 0.8, 0.0, 0.04, 2.0),
    "sky_day": ("solid", "#D7ECFF", "#FFFFFF", 0.8, 0.0, 0.04, 1.3),
    "sky_dusk": ("solid", "#E07020", "#FFC080", 0.8, 0.0, 0.04, 1.35),
}


def _panel_finish():
    sys.path.insert(0, str(ROOT))
    from maps_paint import PANELS
    # This shader blends LowColor and HighColor. White on both throws the
    # texture hue away, so the material color is the palette fill.
    for role, fill, _seam, _line, _fraction in PANELS:
        if role.startswith("hull_") or role == "glass":
            continue
        color = "#{:02X}{:02X}{:02X}".format(*fill)
        FINISH[role] = ("solid", color, color, 0.9, 0.0, 0.03, 0)


SHIP_CLEARCOAT = {}


def _ship_materials():
    # Thermal paint, bare titanium, carbon, and canopy glass.
    # Black to white keeps the coating map. Floors are set separately.
    coats = {
        "hull_white": (0.18, 0.02, 0.48, 0.32, "#F7FBFF"),
        "hull_silver": (0.24, 0.82, 0.5, 0.18, "#E4EAF0"),
        "hull_red": (0.14, 0.0, 0.46, 0.3, "#FFE4E4"),
        "hull_orange": (0.15, 0.0, 0.44, 0.26, "#FFE6CC"),
        "hull_yellow": (0.16, 0.0, 0.4, 0.22, "#FFF3D0"),
        "hull_blue": (0.16, 0.08, 0.44, 0.28, "#D7EEFF"),
        "hull_black": (0.22, 0.4, 0.36, 0.14, "#C8D0D8"),
        "glass": (0.02, 0.0, 0.94, 0.88, "#EAF6FF"),
        "lance_paint": (0.08, 0.0, 0.62, 0.58, "#FFF2F2"),
    }
    SHIP_CLEARCOAT.clear()
    for role, (rough, metal, specular, fresnel, tint) in coats.items():
        FINISH[role] = ("solid", "#000000", "#FFFFFF", rough, metal, specular, 0)
        SHIP_CLEARCOAT[role] = (fresnel, tint)


def _floor_materials():
    # Black to white lets the 4K deck through. Satin metal, not a sky mirror.
    from maps_paint import PANELS, _kind
    for role, *_rest in PANELS:
        if _kind(role) != "floor":
            continue
        FINISH[role] = ("solid", "#000000", "#FFFFFF", 0.38, 0.36, 0.16, 0)
    FINISH["tube_floor"] = ("solid", "#000000", "#FFFFFF", 0.42, 0.24, 0.14, 0)


def _story_materials():
    """Black to white lets the hangar plate through. White halls are glossier."""
    from maps_paint import PANELS, architecture
    from story_maps import finish_for

    for role, *_rest in PANELS:
        if not architecture(role):
            continue
        rough, metal, specular, fresnel, tint = finish_for(role)
        FINISH[role] = ("solid", "#000000", "#FFFFFF", rough, metal, specular, 0)
        SHIP_CLEARCOAT[role] = (fresnel, tint)
    rough, metal, specular, fresnel, tint = finish_for("tube_floor")
    FINISH["tube_floor"] = ("solid", "#000000", "#FFFFFF", rough, metal, specular, 0)
    SHIP_CLEARCOAT["tube_floor"] = (fresnel, tint)


_panel_finish()
_ship_materials()
_floor_materials()
_story_materials()
FINISH["pad_floor"] = ("solid", "#000000", "#FFFFFF", 0.32, 0.58, 0.32, 0)
FINISH["pad_trim"] = ("solid", "#000000", "#FFFFFF", 0.4, 0.46, 0.24, 0)
SHIP_CLEARCOAT["pad_floor"] = (0.16, "#D5F4FF")
SHIP_CLEARCOAT["pad_trim"] = (0.1, "#C5E6F2")
FINISH["cap_hull"] = ("solid", "#000000", "#FFFFFF", 0.2, 0.04, 0.44, 0)
FINISH["cap_window"] = ("solid", "#000000", "#FFFFFF", 0.04, 0.0, 0.7, 0)
FINISH["cap_gear"] = ("solid", "#000000", "#FFFFFF", 0.36, 0.72, 0.32, 0)
SHIP_CLEARCOAT["cap_hull"] = (0.26, "#F4F8FF")
SHIP_CLEARCOAT["cap_window"] = (0.5, "#C5DFF5")
SHIP_CLEARCOAT["cap_gear"] = (0.08, "#D0D6DE")
for role, emission in (
    ("capital_ceil", 0.12),
    ("gantry", 0.08),
):
    texture, dark, light, rough, metal, specular, _old = FINISH[role]
    FINISH[role] = (texture, dark, light, rough, metal, specular, emission)

TEXTURES = {
    "flagstone": (
        "MaterialLibrary/Megascans/Custom/surface/rock_jagged_sm2jefdp/MS_sm2jefdp_ALBD.tex",
        "MaterialLibrary/Megascans/Custom/surface/rock_jagged_sm2jefdp/MS_sm2jefdp_nrrc.tex",
    ),
    "metal": (
        "MaterialLibrary/Textures/Capcom/Surface/CC_metal_painted_rmtufe1p_01/1M/TITLE_CC_metal_painted_rmtufe1p_01_1M_ALBD.tex",
        "systems/rendering/NullNormal.tex",
    ),
    "plaster": (
        "MaterialLibrary/Textures/Megascans/Surface/wall_plaster_th4qadwaw/1M/TITLE_MS_th4qadwaw_1M_ALBD.tex",
        "MaterialLibrary/Textures/Megascans/Surface/wall_plaster_th4qadwaw/1M/TITLE_MS_th4qadwaw_1M_nrra.tex",
    ),
    "wall": (
        "MaterialLibrary/Megascans/Custom/surface/Stone_Wall_terkbbhp/MS_terkbbhp_ALBD.tex",
        "MaterialLibrary/Megascans/Custom/surface/Stone_Wall_terkbbhp/MS_terkbbhp_nrrc.tex",
    ),
    "linen": (
        "Character/_kit/_equipment/pants/249/Detail_Linen_249_ALBD.tex",
        "Character/_kit/_equipment/pants/249/Detail_Linen_249_nrrc.tex",
    ),
    "crystal": (
        "Environment/Props/sm0X/sm02/sm02_492/CrystalGround_ALBD.tex",
        "Environment/Props/sm0X/sm02/sm02_492/CrystalGround_nrra.tex",
    ),
    "solid": ("systems/rendering/NullWhite.tex", "systems/rendering/NullNormal.tex"),
}


def lighting_groups():
    groups = {
        "Atrium": ([0.96, 0.98, 1.0], 18, 4.8),
        "Capital": ([1.0, 0.72, 0.45], 14, 2.2),
        "Gantry": ([1.0, 0.48, 0.16], 16, 6),
        "Wet apron": ([1.0, 0.50, 0.18], 14, 5),
        "Twin dock": ([0.90, 0.92, 0.95], 14, 6),
        "Depot": ([0.65, 0.88, 1.0], 14, 5),
        "Red bay": ([0.70, 0.82, 1.0], 14, 4),
        "Fluor bay": ([0.68, 0.80, 1.0], 14, 5),
        "Drop bay": ([0.90, 0.90, 0.92], 14, 5),
        "Launch tube": ([0.62, 0.74, 1.0], 12, 4),
        "Vault": ([0.80, 0.74, 0.66], 14, 3.5),
        "Sky pad": ([1.0, 0.52, 0.22], 16, 4),
        "Landing pad": ([0.72, 0.88, 1.0], 22, 5.5),
        "Links": ([0.70, 0.74, 0.80], 10, 3),
    }
    rooms = {
        "atrium": "Atrium", "capital": "Capital", "gantry": "Gantry",
        "wet": "Wet apron", "twin": "Twin dock", "depot": "Depot",
        "red": "Red bay", "fluor": "Fluor bay", "drop": "Drop bay",
        "tube": "Launch tube", "vault": "Vault", "sky": "Sky pad",
        "pad": "Landing pad", "taxi": "Landing pad", "apron": "Landing pad",
        "west_run": "Landing pad", "east_run": "Landing pad", "south_run": "Landing pad",
        "east_south": "Landing pad", "north_east": "Landing pad", "north_west": "Landing pad",
        "sable_out": "Landing pad", "ember_out": "Landing pad", "twin_out": "Landing pad",
        "dusk_out": "Landing pad", "drop_out": "Landing pad", "kiln_out": "Landing pad",
        "lance_out": "Landing pad", "pike_out": "Landing pad", "halo_out": "Landing pad",
        "west_link": "Links", "east_link": "Links", "ready": "Links", "cage": "Links",
    }
    buckets = {name: [] for name in groups}
    for light in lights:
        buckets[rooms.get(light["room"], "Links")].append(
            {"x": round(light["x"], 3), "y": round(light["y"], 3), "z": round(light["z"], 3)})
    payload = []
    for name, (color, reach, intensity) in groups.items():
        if buckets[name]:
            payload.append({"actor": name, "color": color, "range_m": reach,
                            "intensity": intensity, "lights": buckets[name]})
    return payload


def paint_tube_floor(path: Path, size: int = 4096):
    from story_maps import paint_story

    paint_story(size, "tube_floor", (28, 36, 46), (10, 16, 28), (170, 190, 210)).save(path)


def own_map_roles():
    sys.path.insert(0, str(ROOT))
    from maps_paint import PANELS
    return {row[0] for row in PANELS} | {"caution", "seat"}


def prepare_own_maps():
    sys.path.insert(0, str(ROOT))
    from maps_paint import paint_all
    folder = ROOT / "maps"
    pairs = []
    for png in paint_all(folder):
        pairs.extend((str(png), str(png.with_name(png.stem + ".tex.251211553"))))
    packer = ROOT / "lancepack" / "LancePack.csproj"
    subprocess.check_call(["dotnet", "run", "--project", str(packer), "-c", "Release", "--", *pairs])


def prepare_lance_albedo():
    sys.path.insert(0, str(ROOT))
    from lance_spec import paint
    folder = ROOT / "lance"
    folder.mkdir(parents=True, exist_ok=True)
    png = folder / "lance_albedo.png"
    paint(png)
    tex = folder / "lance_albedo.tex.251211553"
    packer = ROOT / "lancepack" / "LancePack.csproj"
    subprocess.check_call(["dotnet", "run", "--project", str(packer), "-c", "Release", "--", str(png), str(tex)])
    tube = ROOT / "tube"
    tube.mkdir(parents=True, exist_ok=True)
    tube_png = tube / "tube_floor.png"
    paint_tube_floor(tube_png)
    tube_tex = tube / "tube_floor.tex.251211553"
    subprocess.check_call(["dotnet", "run", "--project", str(packer), "-c", "Release", "--", str(tube_png), str(tube_tex)])
    return tex


def compile_and_install():
    prepare_lance_albedo()
    prepare_own_maps()
    import importlib.util
    compiler = KIT / "staging/compiler-foliage/ConceptCompiler.dll"
    template = (KIT / "staging/city-studies/bastok-full-build/render-recovery/plaza-surfaces/mdf"
                / "bastok_blue_stairs_surface_000.mdf2.51")
    if not compiler.is_file() or not template.is_file():
        raise FileNotFoundError("Concept compiler or the DD2 surface template is missing.")
    spec = importlib.util.spec_from_file_location("hp_bind", KIT / "staging/homepoint47/bind_materials.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    native = ROOT / "native" / ZONE
    surfaces = ROOT / "native" / "surfaces"
    collider = ROOT / "native" / "collider-build" / ZONE
    native.mkdir(parents=True, exist_ok=True)
    if surfaces.exists():
        for child in surfaces.iterdir():
            if child.is_dir():
                for item in child.iterdir():
                    item.unlink()
    for role, faces in sorted(render.items()):
        if not faces:
            continue
        folder = surfaces / role
        folder.mkdir(parents=True, exist_ok=True)
        export({role: faces}, folder / f"{role}.glb")
    blender = Path(r"C:\Program Files\Blender Foundation\Blender 5.3\blender.exe")
    subprocess.check_call([str(blender), "--background", "--python", str(ROOT / "heroes.py"), "--", str(surfaces)])
    parts = []
    for folder in sorted(path for path in surfaces.iterdir() if (path / f"{path.name}.glb").is_file()):
        role = folder.name
        if role not in FINISH:
            raise KeyError(role)
        source = folder / f"{role}.glb"
        for item in folder.iterdir():
            if item.suffix != ".glb":
                item.unlink()
        subprocess.check_call(["dotnet", str(compiler), "--render-supplement", str(source), str(template), str(folder)])
        made = json.loads((folder / "parts.json").read_text(encoding="utf-8"))
        texture, dark, light, rough, metal, specular, emission = FINISH[role]
        albedo, _mapped_normal = TEXTURES[texture]
        normal = TEXTURES["solid"][1]
        emission_color = {
            "capital_floor": "#BE4E1C",
            "red_floor": "#1C4078",
            "drop_floor": "#C4921C",
        }.get(role, light)
        if role == "lance_paint":
            albedo = "concept_zones/lance_paint/textures/lance_albedo.tex"
        elif role == "tube_floor" or role in own_map_roles():
            albedo = f"concept_zones/{role}/textures/{role}.tex"
        white, flat = TEXTURES["solid"]
        for part in made:
            compiled = folder / f"{part['name']}.mdf2.51"
            bound, _slot = module.bind_surface(compiled.read_bytes(), {
                "BaseDielectricMap1": albedo,
                "NormalRoughnessMap1": normal,
                "BaseDielectricMap2": white,
                "NormalRoughnessMap2": flat,
            }, {
                "LowColor_BaseMap1": linear(dark),
                "HighColor_BaseMap1": linear(light),
                "Roughness": [rough],
                "Metallic": [metal],
                "SpecularReflectance": [specular],
                "Use_GlobalParameter": [1],
                "Emission_Rate": [emission],
                "EmissionColor": linear(emission_color),
                "Use_Map2": [0],
                "BlendRate_Maps": [0],
                "BlendRate_BaseColor_Fresnel": [SHIP_CLEARCOAT.get(role, (0.0, "#FFFFFF"))[0]],
                "Color_Fresnel": linear(SHIP_CLEARCOAT.get(role, (0.0, "#FFFFFF"))[1]),
            })
            mesh_name = part["name"] + ".mesh.260421070"
            (native / mesh_name).write_bytes((folder / mesh_name).read_bytes())
            (native / f"{part['name']}.mdf2.51").write_bytes(bound)
            part["role"] = role
            parts.append(part)
    (native / "parts.json").write_text(json.dumps(parts, indent=2), encoding="utf-8")
    dummy = collider / f"{ZONE}.glb"
    collider.mkdir(parents=True, exist_ok=True)
    export({"pad": [((0, 0, 0), (0, 0.2, 0), (0.2, 0, 0))]}, dummy)
    export({"floor": solid}, collider / "collision.glb")
    subprocess.check_call(["dotnet", str(compiler), str(dummy), str(collider / "collision.glb"), str(template), str(collider)])
    packer = ROOT / "floorpack" / "FloorPack.csproj"
    schema = KIT / "native_floor_rsz.json"
    subprocess.check_call([
        "dotnet", "run", "--project", str(packer), "-c", "Release", "--",
        ZONE, str(collider), str(schema),
    ])
    install(parts, native, collider)


def install(parts, native: Path, collider: Path):
    sys.path.insert(0, str(GAME / "dd_model_viewer"))
    from ddview.pak import write_pak
    staging = GAME / "natives/stm/concept_zones" / ZONE
    staging.mkdir(parents=True, exist_ok=True)
    payload = {}
    manifest_parts = []
    for part in parts:
        stem = f"concept_zones/{ZONE}/{part['name']}"
        for suffix in (".mesh.260421070", ".mdf2.51"):
            data = (native / f"{part['name']}{suffix}").read_bytes()
            target = staging / f"{part['name']}{suffix}"
            target.write_bytes(data)
            payload[f"natives/stm/{stem}{suffix}"] = data
        manifest_parts.append({
            "name": part["name"],
            "min_x": part["min_x"], "min_z": part["min_z"],
            "max_x": part["max_x"], "max_z": part["max_z"],
            "path": stem,
            "mesh_path": stem + ".mesh",
            "material_path": stem + ".mdf2",
        })
    floor_names = [
        f"{ZONE}.mcol.29030",
        f"{ZONE}-floor.pfb.18",
        f"{ZONE}-floor.coco.11",
        f"{ZONE}-floor-terrain.mcol.29030",
    ]
    for name in floor_names:
        data = (collider / name).read_bytes()
        (staging / name).write_bytes(data)
        payload[f"natives/stm/concept_zones/{ZONE}/{name}"] = data
    texture_files = [
        (ROOT / "lance" / "lance_albedo.tex.251211553", "natives/stm/concept_zones/lance_paint/textures/lance_albedo.tex.251211553"),
        (ROOT / "tube" / "tube_floor.tex.251211553", "natives/stm/concept_zones/tube_floor/textures/tube_floor.tex.251211553"),
    ]
    for tex in sorted((ROOT / "maps").glob("*.tex.251211553")):
        role = tex.name.split(".tex", 1)[0]
        texture_files.append((tex, f"natives/stm/concept_zones/{role}/textures/{role}.tex.251211553"))
    for source, rel in texture_files:
        if not source.is_file():
            raise FileNotFoundError(source)
        data = source.read_bytes()
        target = GAME / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        payload[rel] = data
    pak_path = GAME / "pak_mods/ShipHangar.pak"
    write_pak(payload, pak_path)
    floor_only = {
        key: value for key, value in payload.items()
        if key.endswith(("-floor.pfb.18", "-floor.coco.11", "-floor-terrain.mcol.29030"))
    }
    write_pak(floor_only, GAME / "pak_mods/ShipHangar_Floor.pak")
    write_pak(floor_only, collider.parent / "ShipHangar_Floor.pak")
    lighting = lighting_groups()
    lighting_name = "concept_zones/ship-hangar-lighting.json"
    (GAME / "reframework/data" / lighting_name).write_text(json.dumps(lighting, indent=2), encoding="utf-8")
    seat_name = "concept_zones/ship-hangar-seats.json"
    (GAME / "reframework/data" / seat_name).write_text(json.dumps(BERTHS, indent=2), encoding="utf-8")
    overlay = {
        "maps": {
            ZONE: {
                "parts": manifest_parts,
                "collision": f"concept_zones/{ZONE}/{ZONE}.mcol.29030",
                "floor_prefab": f"concept_zones/{ZONE}/{ZONE}-floor.pfb",
                "local_lighting": lighting_name,
                "terrace_seats": "concept_zones/ship-hangar-seats.json",
            }
        },
        "entries": [{"name": NAME, "map": ZONE, "x": ENTRY[0], "y": ENTRY[1], "z": ENTRY[2]}],
    }
    overlay_path = GAME / "reframework/data/concept_zones/ship_hangar_manifest.json"
    overlay_path.write_text(json.dumps(overlay, indent=2), encoding="utf-8")
    (GAME / "reframework/data/concept_zones/enter.json").write_text(
        json.dumps({"map": ZONE, "consumed": False}, indent=2), encoding="utf-8")
    print(f"Installed {len(manifest_parts)} surfaces, {len(solid)} collision triangles, {sum(len(group['lights']) for group in lighting)} lights.")
    print(f"Entry {ENTRY} on {NAME}.")


def main():
    build_rooms()
    build_pad()
    build_markings()
    build_bridge()
    build_ships()
    build_dressing()
    build_plates()
    verify()
    counts = {role: len(faces) for role, faces in sorted(render.items())}
    print(f"Geometry ready: {sum(counts.values())} triangles across {len(counts)} materials, {len(solid)} collision triangles, {len(checks)} footing samples.")
    if "--check" in sys.argv:
        return
    compile_and_install()


if __name__ == "__main__":
    main()
