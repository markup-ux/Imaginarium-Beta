"""Beveled craft for Ship Hangar. Vertices are stored in Blender's Z-up space
so the glTF export lands on the game's Y-up yard without moving the collision.
"""
from __future__ import annotations

import math
import os
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

SPEC = Path(__file__).resolve().parent
if str(SPEC) not in sys.path:
    sys.path.insert(0, str(SPEC))
from lance_spec import PLAN_V0, SIDE_V, STATIONS, X0, X1, Y0, Y1, Z0, Z1, section, wing_sample

TAU = math.tau
SURFACES = Path(sys.argv[sys.argv.index("--") + 1]) if "--" in sys.argv else SPEC / "surfaces"
MADE = []


def game_to_blender(x, y, z):
    return (x, -z, y)


class Frame:
    def __init__(self, x, y, z, yaw=0.0):
        self.x, self.y, self.z = x, y, z
        self.c, self.s = math.cos(yaw), math.sin(yaw)

    def p(self, x, y, z):
        return game_to_blender(
            self.x + self.c * x - self.s * z,
            self.y + y,
            self.z + self.s * x + self.c * z,
        )


def material(role):
    found = bpy.data.materials.get(role)
    if found:
        return found
    item = bpy.data.materials.new(role)
    item.diffuse_color = (0.7, 0.72, 0.75, 1)
    return item


def covered(x, y, z, boxes):
    return any(a <= x <= b and c <= y <= d and e <= z <= f for a, b, c, d, e, f in boxes)


def emit(name, role, bm, bevel=0.045, project=None, seal=False):
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    obj.data.materials.append(material(role))
    bpy.context.scene.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    if bevel > 0 and len(mesh.polygons) > 8:
        modifier = obj.modifiers.new("Bevel", "BEVEL")
        modifier.width = bevel
        modifier.segments = 2
        modifier.limit_method = "ANGLE"
        modifier.angle_limit = math.radians(42)
        modifier.harden_normals = True
        bpy.ops.object.modifier_apply(modifier="Bevel")
    if seal:
        # A thick shell. The outside stays put, and a doorway shows the inner skin.
        shell = obj.modifiers.new("Shell", "SOLIDIFY")
        shell.thickness = 0.1
        shell.offset = -1
        shell.use_even_offset = True
        shell.use_quality_normals = True
        bpy.ops.object.modifier_apply(modifier="Shell")
    bpy.ops.object.shade_smooth()
    if project:
        project(mesh)
    elif role.startswith("hull_"):
        tile(mesh, 3.6)
    elif role == "glass":
        tile(mesh, 0.85)
    else:
        tile(mesh)
    obj.select_set(False)
    MADE.append(obj)
    return obj


def project_lance(mesh, frame):
    """Orthographic unwrap. Side elevation occupies the lower half, plan the upper."""
    mesh.uv_layers.new(name="UVMap")
    layer = mesh.uv_layers.active.data
    for poly in mesh.polygons:
        normal = poly.normal
        gnx, gny, gnz = normal.x, normal.z, -normal.y
        lnx = frame.c * gnx + frame.s * gnz
        lny = gny
        lnz = -frame.s * gnx + frame.c * gnz
        dominant = max(abs(lnx), abs(lny), abs(lnz))
        for index in poly.loop_indices:
            co = mesh.vertices[mesh.loops[index].vertex_index].co
            gx, gy, gz = co.x, co.z, -co.y
            dx, dz = gx - frame.x, gz - frame.z
            lx = frame.c * dx + frame.s * dz
            ly = gy - frame.y
            lz = -frame.s * dx + frame.c * dz
            u = (lx - X0) / (X1 - X0)
            if dominant == abs(lny) and lny > 0:
                v = PLAN_V0 + (1.0 - PLAN_V0) * (lz - Z0) / (Z1 - Z0)
            elif dominant == abs(lny):
                v = 0.02 + 0.08 * (lz - Z0) / (Z1 - Z0)
            else:
                v = SIDE_V * (ly - Y0) / (Y1 - Y0)
            layer[index].uv = (min(0.998, max(0.002, u)), min(0.998, max(0.002, v)))


def tile(mesh, scale=3.6):
    mesh.uv_layers.new(name="UVMap")
    layer = mesh.uv_layers.active.data
    for poly in mesh.polygons:
        normal = poly.normal
        game = (normal.x, normal.z, -normal.y)
        axis = max(range(3), key=lambda i: abs(game[i]))
        for index in poly.loop_indices:
            vertex = mesh.vertices[mesh.loops[index].vertex_index].co
            gx, gy, gz = vertex.x, vertex.z, -vertex.y
            if axis == 0:
                layer[index].uv = (gz / scale, gy / scale)
            elif axis == 1:
                layer[index].uv = (gx / scale, gz / scale)
            else:
                layer[index].uv = (gx / scale, gy / scale)


def face(bm, verts):
    try:
        bm.faces.new(verts)
    except ValueError:
        return


def section_point(kind, angle, cy, ry, rz):
    """Ellipse for rounded craft. Wedge for angular hulls. Chisel for the capital ship."""
    cosine, sine = math.cos(angle), math.sin(angle)
    if kind == "chisel":
        above = abs(cosine) ** 0.5
        across = abs(sine) ** 0.42
        norm = above + across or 1.0
        crown = 1.0 if cosine >= 0 else 0.36
        return cy + ry * math.copysign(above / norm, cosine) * crown, rz * math.copysign(across / norm, sine)
    if kind != "wedge":
        return cy + ry * cosine, rz * sine
    power = 0.38
    along = abs(cosine) ** power
    across = abs(sine) ** power
    norm = along + across or 1.0
    height = 0.62 if cosine < 0 else 1.0
    return cy + ry * math.copysign(along / norm, cosine) * height, rz * math.copysign(across / norm, sine)


def loft(frame, samples, role, name, n=12, openings=(), bevel=0.05, section="ellipse"):
    bm = bmesh.new()
    rings = []
    local = []
    for x, cy, ry, rz in samples:
        ring = []
        coords = []
        for k in range(n):
            angle = TAU * k / n
            y, z = section_point(section, angle, cy, ry, rz)
            coords.append((y, z))
            ring.append(bm.verts.new(frame.p(x, y, z)))
        rings.append(ring)
        local.append(coords)
    bm.verts.ensure_lookup_table()
    for i in range(len(rings) - 1):
        x0, x1 = samples[i][0], samples[i + 1][0]
        for k in range(n):
            nxt = (k + 1) % n
            cy = sum(item[0] for item in (local[i][k], local[i][nxt], local[i + 1][k], local[i + 1][nxt])) / 4
            cz = sum(item[1] for item in (local[i][k], local[i][nxt], local[i + 1][k], local[i + 1][nxt])) / 4
            if covered((x0 + x1) / 2, cy, cz, openings):
                continue
            face(bm, (rings[i][k], rings[i][nxt], rings[i + 1][nxt], rings[i + 1][k]))
    for index, sign in ((0, -1), (-1, 1)):
        hub = bm.verts.new(frame.p(samples[index][0], samples[index][1], 0))
        ring = rings[index]
        for k in range(n):
            nxt = (k + 1) % n
            if sign > 0:
                face(bm, (hub, ring[k], ring[nxt]))
            else:
                face(bm, (hub, ring[nxt], ring[k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    emit(name, role, bm, bevel, seal=True)


def delta_wing(frame, corners, y, root_t, tip_t, role, name):
    """Swept wing, thick at the root and sharp at the tip. Corners run root, root, tip, tip."""
    bm = bmesh.new()
    thick = (root_t, root_t, tip_t, tip_t)
    top = [bm.verts.new(frame.p(x, y + t, z)) for (x, z), t in zip(corners, thick)]
    bot = [bm.verts.new(frame.p(x, y, z)) for x, z in corners]
    face(bm, top)
    face(bm, list(reversed(bot)))
    for i in range(4):
        j = (i + 1) % 4
        face(bm, (bot[i], bot[j], top[j], top[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    emit(name, role, bm, 0.04)


def panel(frame, corners, y, thick, role, name):
    bm = bmesh.new()
    top = [bm.verts.new(frame.p(x, y + thick, z)) for x, z in corners]
    bot = [bm.verts.new(frame.p(x, y, z)) for x, z in corners]
    face(bm, top)
    face(bm, list(reversed(bot)))
    for i in range(4):
        j = (i + 1) % 4
        face(bm, (bot[i], bot[j], top[j], top[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    emit(name, role, bm, 0.03)


def plating(frame, x0, x1, y, half, name, dark="hull_black"):
    """Panel ribs and a spine, the breaks visible on the hulls in the plates."""
    span = x1 - x0
    count = max(2, int(abs(span) / 1.6))
    for i in range(count + 1):
        x = x0 + span * i / count
        box(frame, x - 0.035, x + 0.035, y, y + 0.05, -half, half, dark, f"{name}_rib_{i}", 0.0)
    box(frame, min(x0, x1), max(x0, x1), y + 0.02, y + 0.07, -0.045, 0.045, dark, name + "_spine", 0.0)


def box(frame, x0, x1, y0, y1, z0, z1, role, name, bevel=0.03):
    panel_corners = ((x0, z0), (x1, z0), (x1, z1), (x0, z1))
    bm = bmesh.new()
    top = [bm.verts.new(frame.p(x, y1, z)) for x, z in panel_corners]
    bot = [bm.verts.new(frame.p(x, y0, z)) for x, z in panel_corners]
    face(bm, top)
    face(bm, list(reversed(bot)))
    for i in range(4):
        j = (i + 1) % 4
        face(bm, (bot[i], bot[j], top[j], top[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    emit(name, role, bm, bevel)


def ramp(frame, x0, x1, y, z0, z1, name):
    bm = bmesh.new()
    verts = [
        bm.verts.new(frame.p(x0, 0.04, z1)),
        bm.verts.new(frame.p(x0, y, z0)),
        bm.verts.new(frame.p(x1, y, z0)),
        bm.verts.new(frame.p(x1, 0.04, z1)),
    ]
    face(bm, verts)
    face(bm, (
        bm.verts.new(frame.p(x0, 0.0, z1)),
        verts[0], verts[3],
        bm.verts.new(frame.p(x1, 0.0, z1)),
    ))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    emit(name, "caution", bm, 0.02)


def climb(frame, axis, span_high, span_low, width0, width1, y_high, y_low, name, role="caution"):
    """Same stair as the collision: 16 cm rise, 30 cm tread, top overlapping the deck."""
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
    bm = bmesh.new()
    for i in range(count):
        t0, t1 = i / count, (i + 1) / count
        a = span_low + (land - span_low) * t0
        b = span_low + (land - span_low) * t1
        yb = y_low + (y_high - y_low) * t1
        if axis == "x":
            corners = ((a, width0), (a, width1), (b, width1), (b, width0))
            verts = [bm.verts.new(frame.p(x, yb, z)) for x, z in corners]
        else:
            corners = ((width0, a), (width1, a), (width1, b), (width0, b))
            verts = [bm.verts.new(frame.p(x, yb, z)) for x, z in corners]
        face(bm, verts)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    emit(name, role, bm, 0.0)


def canopy(frame, x0, x1, y, ry, rz, role, name):
    samples = []
    for i in range(5):
        t = i / 4
        bulge = math.sin(t * math.pi)
        samples.append((x0 + (x1 - x0) * t, y, ry * (0.35 + 0.65 * bulge), rz * (0.4 + 0.6 * bulge)))
    loft(frame, samples, role, name, n=10, bevel=0.02)


def engine(frame, x, y, z, radius, length, body, glow, name):
    samples = [
        (x, y, radius, radius),
        (x + length * 0.55, y, radius * 0.92, radius * 0.92),
        (x + length, y, radius * 0.62, radius * 0.62),
    ]
    loft(frame, samples, body, name, n=10, bevel=0.03)
    bm = bmesh.new()
    hub = bm.verts.new(frame.p(x - 0.02, y, z))
    ring = [bm.verts.new(frame.p(x - 0.02, y + radius * 0.72 * math.cos(i * TAU / 10), z + radius * 0.72 * math.sin(i * TAU / 10))) for i in range(10)]
    for i, vert in enumerate(ring):
        face(bm, (hub, ring[(i + 1) % 10], vert))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    emit(name + "_glow", glow, bm, 0.0)


def fighter(name, x, z, yaw, length, beam, lift, height, wings, body, accent, door, nose):
    frame = Frame(x, 0, z, yaw)
    nose_x, tail = length * 0.52, -length * 0.48
    floor = lift - height + 0.28
    if door == "-z":
        opening = (-0.4, 2.2, floor - 0.05, floor + 2.0, -beam * 1.25, -beam * 0.55)
    elif door == "+z":
        opening = (-0.4, 2.2, floor - 0.05, floor + 2.0, beam * 0.55, beam * 1.25)
    else:
        opening = (nose_x - 2.2, nose_x - 0.2, floor - 0.05, floor + 1.7, -0.7, 0.7)
    samples = []
    for i in range(9):
        t = i / 8
        if t < 0.16:
            scale = 0.28 + 0.72 * (t / 0.16)
        elif t > 0.78:
            scale = max(0.12, 1 - (t - 0.78) / 0.22)
        else:
            scale = 1
        samples.append((tail + (nose_x - tail) * t, lift, height * scale, beam * scale))
    loft(frame, samples, body, name, openings=(opening,), section="wedge")
    loft(frame, [(s[0], s[1] + height * 0.35, s[2] * 0.28, s[3] * 0.42) for s in samples[2:-1]],
         "hull_white" if body != "hull_white" else accent, name + "_spine", n=8, bevel=0.03)
    for side in (1, -1):
        panel(frame, [(-1.4, side * beam * 0.7), (3.6, side * beam * 0.7), (1.2, side * wings), (-0.6, side * wings)],
              lift - 0.02, 0.16, accent, f"{name}_wing_{side}")
        if accent == "hull_orange":
            box(frame, 0.2, 2.4, lift - 0.05, lift + 0.1, side * (beam * 0.85), side * (beam * 0.85 + 0.1),
                "light_orange", f"{name}_slash_{side}", 0.0)
            engine(frame, -0.4, lift, side * (beam + 0.35), 0.34, 1.3, "hull_black", "light_orange", f"{name}_intake_{side}")
    panel(frame, [(tail + 0.3, -0.12), (tail + 1.8, -0.12), (tail + 1.4, 0.12), (tail + 0.3, 0.12)],
          lift + height * 0.15, height * 0.85, accent, name + "_fin")
    plating(frame, tail + 1.0, -0.8, lift + height * 0.98, beam * 0.22, name + "_aft")
    plating(frame, 3.7, nose_x - 0.9, lift + height * 0.35, beam * 0.16, name + "_fore")
    canopy(frame, 2.7, nose_x - 0.4, lift + height * 0.95, height * 0.28, beam * 0.38, "glass", name + "_glass")
    for side in (1, -1):
        box(frame, 3.8, 5.1, lift + 0.05, lift + height * 0.45, side * beam * 0.55, side * (beam * 0.55 + 0.08),
            "hull_black", f"{name}_cheek_{side}", 0.0)
        box(frame, -2.4, -1.3, lift - height * 0.55, lift - height * 0.15, side * 0.35, side * 0.55,
            "hull_black", f"{name}_gear_{side}", 0.01)
    engine(frame, tail - 0.15, lift, beam * 0.42, 0.36, 1.05, "hull_black", "light_red", name + "_engine_a")
    engine(frame, tail - 0.15, lift, -beam * 0.42, 0.36, 1.05, "hull_black", "light_red", name + "_engine_b")
    box(frame, nose_x - 0.2, nose_x + 0.08, lift - 0.12, lift + 0.12, -0.12, 0.12, nose, name + "_nose", 0.0)
    box(frame, -0.45, 3.35, floor - 0.06, floor, -0.9, 0.9, "interior", name + "_deck", 0.0)
    if door == "nose":
        climb(frame, "x", 3.35, 6.75, -0.7, 0.7, floor, 0, name + "_steps")
        box(frame, 0.35, 1.15, floor, floor + 0.42, -0.34, 0.34, "seat", name + "_seat", 0.02)
    else:
        near = -0.9 if door == "-z" else 0.9
        sign = -1 if door == "-z" else 1
        climb(frame, "z", near, near + sign * 3.5, 0.1, 1.7, floor, 0, name + "_steps")
        box(frame, 2.35, 3.1, floor, floor + 0.42, -0.34, 0.34, "seat", name + "_seat", 0.02)


def lumen():
    """Atrium plate: blunt nose intake facing the door, swept wings, side nacelles, open belly."""
    frame = Frame(0, 0, 3.2, math.pi / 2)
    # +X is north, away from the door. The intake sits on the south end.
    samples = [(-6.6, 3.05, 1.05, 1.25), (-4.2, 3.25, 1.45, 1.9), (-1.2, 3.15, 1.55, 2.35),
               (2.4, 2.85, 1.15, 1.7), (5.2, 2.55, 0.55, 0.7), (7.2, 2.45, 0.16, 0.22)]
    loft(frame, samples, "hull_white", "Lumen", openings=(
        (-1.4, 2.6, 0.45, 1.82, -0.8, 0.8),
    ))
    loft(frame, [(-7.15, 3.05, 1.15, 1.15), (-6.55, 3.05, 0.78, 0.78)], "hull_black", "Lumen_lip", n=12, bevel=0.02)
    engine(frame, -6.7, 3.05, 0, 0.95, 2.2, "hull_white", "light_white", "Lumen_nose")
    for index, x in enumerate((-4.4, -2.8, -1.2)):
        canopy(frame, x - 0.42, x + 0.55, 4.55, 0.2, 0.42, "glass", f"Lumen_window_{index}")
    wing = [(-1.4, 1.7), (2.6, 2.15), (5.4, 11.4), (0.2, 12.2)]
    for side in (1, -1):
        corners = [(x, side * z) for x, z in wing]
        delta_wing(frame, corners, 2.05, 0.62, 0.07, "hull_white", f"Lumen_wing_{side}")
        edge = [(-1.7, 1.55), (-0.6, 1.85), (0.55, 12.35), (-0.15, 12.55)]
        delta_wing(frame, [(x, side * z) for x, z in edge], 2.55, 0.08, 0.03, "hull_black", f"Lumen_edge_{side}")
        engine(frame, -5.45, 1.85, side * 3.35, 0.92, 0.4, "hull_black", "hull_black", f"Lumen_nacelle_lip_{side}")
        engine(frame, -5.05, 1.85, side * 3.35, 0.7, 3.3, "hull_white", "hull_black", f"Lumen_nacelle_{side}")
        box(frame, -4.2, -3.85, 0.08, 1.7, side * 3.15, side * 3.55, "hull_black", f"Lumen_strut_{side}", 0.02)
        box(frame, -4.55, -3.5, 0.02, 0.16, side * 2.85, side * 3.85, "hull_black", f"Lumen_foot_{side}", 0.02)
    panel(frame, [(5.4, -0.1), (7.6, -0.06), (6.8, 0.06), (4.9, 0.1)], 2.7, 3.6, "hull_white", "Lumen_fin")
    box(frame, -1.8, 2.4, 2.15, 2.45, -1.35, 1.35, "hull_black", "Lumen_bay", 0.0)
    box(frame, -1.2, 4.4, 1.66, 1.72, -1.05, 1.05, "interior", "Lumen_deck", 0.0)
    climb(frame, "x", -1.05, -7.6, -0.75, 0.75, 1.72, 0, "Lumen_steps", "hull_red")
    box(frame, 1.6, 2.5, 1.72, 2.14, 0.5, 1.0, "seat", "Lumen_seat_a", 0.02)
    box(frame, 1.6, 2.5, 1.72, 2.14, -1.0, -0.5, "seat", "Lumen_seat_b", 0.02)


def twin():
    frame = Frame(-44, 0, 66, -math.pi / 2)
    for index, side in enumerate((-1, 1)):
        pod = Frame(*frame.p(0, 0, side * 2.15)[:0], 0) if False else None
        origin = frame.p(0, 0, side * 2.15)
        # frame.p returns blender coords. Rebuild the pod frame in game space.
        gx, gy, gz = origin[0], origin[2], -origin[1]
        pod = Frame(gx, gy, gz, -math.pi / 2)
        loft(pod, [(-5.2, 2.15, 0.45, 0.7), (-2, 2.2, 0.95, 1.25), (1.5, 2.25, 0.9, 1.2),
                   (4.2, 2.3, 0.7, 0.9), (6.2, 2.2, 0.22, 0.28)], "hull_white", f"Pair_{index}")
        canopy(pod, 2.6, 5.6, 2.7, 0.36, 0.55, "glass", f"Pair_glass_{index}")
        panel(pod, [(4.8, -0.7), (5.5, -0.15), (4.8, 0.55), (4.15, 0)], 2.35, 0.08, "hull_red", f"Pair_chevron_{index}")
        engine(pod, -5.6, 2.15, 0, 0.4, 0.7, "hull_black", "light_cyan", f"Pair_engine_{index}")
        plating(pod, -2.4, 3.6, 3.2, 0.35, f"Pair_skin_{index}")
        box(pod, 1.6, 3.4, 1.15, 1.45, -0.7, 0.7, "hull_black", f"Pair_gear_{index}", 0.02)
        box(pod, 3.6, 5.2, 1.7, 1.9, -0.9, 0.9, "light_red", f"Pair_glow_{index}", 0.0)
    box(frame, -2.2, 4.6, 1.55, 2.35, -0.28, 0.28, "hull_black", "Pair_keel", 0.02)
    box(frame, -1.8, 3.6, 4.05, 4.16, -1.05, 1.05, "hull_white", "Pair_roof", 0.02)
    box(frame, -1.8, 3.6, 1.79, 1.85, -1.05, 1.05, "interior", "Pair_deck", 0.0)
    climb(frame, "x", -1.65, -5.6, -0.75, 0.75, 1.85, 0, "Pair_steps")
    box(frame, 1.2, 2.1, 1.85, 2.27, 0.5, 1.0, "seat", "Pair_seat_a", 0.02)
    box(frame, 1.2, 2.1, 1.85, 2.27, -1.0, -0.5, "seat", "Pair_seat_b", 0.02)


def lance_shell(bm, frame):
    rings = []
    for x, y_top, y_bot, half in STATIONS:
        rings.append([bm.verts.new(frame.p(x, y, z)) for z, y in section(half, y_bot, y_top)])
    count = len(rings[0])
    for i in range(len(rings) - 1):
        for k in range(count):
            nxt = (k + 1) % count
            face(bm, (rings[i][k], rings[i][nxt], rings[i + 1][nxt], rings[i + 1][k]))
    nose = bm.verts.new(frame.p(7.58, 0.70, 0))
    for k in range(count):
        face(bm, (nose, rings[0][(k + 1) % count], rings[0][k]))
    tail = bm.verts.new(frame.p(-6.55, 0.66, 0))
    last = rings[-1]
    for k in range(count):
        face(bm, (tail, last[k], last[(k + 1) % count]))
    span, chord = 8, 5
    for sign in (1, -1):
        top, bot = [], []
        for i in range(span):
            row_top, row_bot = [], []
            for j in range(chord):
                x, y, z, thick = wing_sample(i / (span - 1), j / (chord - 1))
                row_top.append(bm.verts.new(frame.p(x, y + thick, sign * z)))
                row_bot.append(bm.verts.new(frame.p(x, y - thick * 0.65, sign * z)))
            top.append(row_top)
            bot.append(row_bot)
        for i in range(span - 1):
            for j in range(chord - 1):
                face(bm, (top[i][j], top[i][j + 1], top[i + 1][j + 1], top[i + 1][j]))
                face(bm, (bot[i][j], bot[i + 1][j], bot[i + 1][j + 1], bot[i][j + 1]))
            face(bm, (bot[i][0], bot[i + 1][0], top[i + 1][0], top[i][0]))
            face(bm, (top[i][-1], top[i + 1][-1], bot[i + 1][-1], bot[i][-1]))
        for j in range(chord - 1):
            face(bm, (top[-1][j], bot[-1][j], bot[-1][j + 1], top[-1][j + 1]))
            face(bm, (bot[0][j], top[0][j], top[0][j + 1], bot[0][j + 1]))
    fin = ((-5.70, 1.02), (-3.40, 1.08), (-3.92, 2.48), (-4.28, 3.16), (-5.00, 3.22))
    thickness = 0.055
    side_a = [bm.verts.new(frame.p(x, y, thickness)) for x, y in fin]
    side_b = [bm.verts.new(frame.p(x, y, -thickness)) for x, y in fin]
    face(bm, side_a)
    face(bm, list(reversed(side_b)))
    for i in range(len(fin)):
        j = (i + 1) % len(fin)
        face(bm, (side_a[i], side_b[i], side_b[j], side_a[j]))


def delta(name, x, z):
    frame = Frame(x, 2.2, z, math.pi)
    bm = bmesh.new()
    lance_shell(bm, frame)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    emit(name + "_hull", "lance_paint", bm, 0.028, project=lambda mesh, ship=frame: project_lance(mesh, ship))
    canopy(frame, 3.55, 5.65, 1.42, 0.20, 0.34, "glass", name + "_glass_a")
    canopy(frame, 0.85, 3.15, 1.66, 0.18, 0.32, "glass", name + "_glass_b")
    canopy(frame, -2.35, 0.15, 1.40, 0.16, 0.26, "glass", name + "_glass_c")
    for sign in (1, -1):
        box(frame, 4.20, 5.50, 0.78, 1.16, sign * 0.78, sign * 1.02, "glass", f"{name}_cheek_{sign}", 0.01)
        box(frame, 1.40, 2.60, 0.86, 1.16, sign * 0.92, sign * 1.16, "glass", f"{name}_cheek_b_{sign}", 0.01)
        box(frame, 4.50, 5.20, 0.58, 0.72, sign * 0.88, sign * 1.08, "light_cyan", f"{name}_glow_{sign}", 0.0)
        box(frame, 2.6, 4.4, 0.40, 0.58, sign * 0.9, sign * 1.35, "hull_black", f"{name}_intake_{sign}", 0.01)
        box(frame, -0.55, 0.15, -2.15, 0.42, sign * 3.05, sign * 3.45, "hull_red", f"{name}_gear_{sign}", 0.02)
    box(frame, 6.15, 6.55, 0.58, 0.74, -0.08, 0.08, "light_cyan", name + "_nose", 0.0)
    box(frame, 0.5, 1.3, 0.0, 0.42, 0.55, 1.15, "seat", name + "_seat_a", 0.02)
    box(frame, 0.5, 1.3, 0.0, 0.42, -1.15, -0.55, "seat", name + "_seat_b", 0.02)
    world = Frame(x, 0, z, 0)
    box(world, -2.4, 2.4, 0, 0.35, -2.2, 2.2, "hull_red", name + "_base", 0.04)
    for sx, sz in ((-1.7, -1.75), (-1.7, 1.75), (1.7, -1.75), (1.7, 1.75)):
        box(world, sx - 0.16, sx + 0.16, 0.35, 2.15, sz - 0.16, sz + 0.16, "hull_red", f"{name}_post_{sx}_{sz}", 0.02)
    box(world, -2.2, 2.6, 2.12, 2.28, -2.2, 2.2, "hull_red", name + "_deck", 0.02)
    climb(world, "x", 2.6, 6.8, -0.75, 0.75, 2.2, 0, name + "_steps")


def skiff(name, x, z, yaw):
    frame = Frame(x, 0, z, yaw)
    loft(frame, [(-2.6, 0.55, 0.38, 1.25), (-0.4, 0.7, 0.48, 1.4), (1.6, 0.85, 0.42, 1.15), (3.0, 0.7, 0.16, 0.4)],
         "hull_black", name + "_chassis", n=8, bevel=0.04)
    loft(frame, [(-2.1, 1.15, 0.28, 1.05), (0.2, 1.25, 0.46, 1.15), (2.4, 1.15, 0.18, 0.45)],
         "hull_yellow", name + "_shell", n=8, openings=((-0.2, 1.8, 1.35, 2.1, -0.4, 0.4),))
    box(frame, -1.5, 1.9, 0.66, 0.72, -0.85, 0.85, "interior", name + "_deck", 0.0)
    box(frame, 0.55, 1.25, 0.72, 1.14, -0.32, 0.32, "seat", name + "_seat", 0.02)
    box(frame, 1.4, 1.7, 1.0, 1.25, -0.35, 0.35, "light_cyan", name + "_lamp", 0.0)
    plating(frame, -1.6, 1.8, 1.72, 0.45, name + "_skin")
    for side in (1, -1):
        box(frame, -0.4, 0.8, 1.15, 1.4, side * 0.85, side * 1.05, "hull_black", f"{name}_port_{side}", 0.0)
    for gz in (-0.9, 0.9):
        box(frame, -1.5, -1.1, 0, 0.7, gz - 0.16, gz + 0.16, "hull_black", f"{name}_leg_a_{gz}", 0.02)
        box(frame, 1.2, 1.6, 0, 0.7, gz - 0.16, gz + 0.16, "hull_black", f"{name}_leg_b_{gz}", 0.02)
    climb(frame, "z", -0.85, -3.2, -0.7, 0.7, 0.72, 0, name + "_steps")


def pods():
    for index, z in enumerate((90.5, 114)):
        frame = Frame(-50, 0, z, 0)
        box(frame, -1.6, 1.6, 0, 0.12, -1.5, 1.5, "hull_orange", f"Pod_floor_{index}", 0.0)
        box(frame, -1.6, 1.6, 2.55, 2.8, -1.5, 1.5, "hull_orange", f"Pod_roof_{index}", 0.02)
        box(frame, -1.6, -1.35, 0, 2.6, -1.5, 1.5, "hull_orange", f"Pod_west_{index}", 0.02)
        box(frame, 1.35, 1.6, 0, 2.6, -1.5, 1.5, "hull_orange", f"Pod_east_{index}", 0.02)
        box(frame, -1.6, 1.6, 0, 2.6, 1.25, 1.5, "hull_orange", f"Pod_north_{index}", 0.02)
        box(frame, -1.6, -0.7, 0, 2.6, -1.5, -1.25, "hull_orange", f"Pod_south_a_{index}", 0.02)
        box(frame, 0.7, 1.6, 0, 2.6, -1.5, -1.25, "hull_orange", f"Pod_south_b_{index}", 0.02)
        box(frame, -0.7, 0.7, 2.05, 2.6, -1.5, -1.25, "hull_orange", f"Pod_lintel_{index}", 0.02)
        box(frame, -1.15, -0.45, 0.12, 0.54, 0.35, 1.1, "seat", f"Pod_seat_{index}", 0.02)
        box(frame, -0.25, 0.25, 2.3, 2.5, -0.25, 0.25, "light_white", f"Pod_lamp_{index}", 0.0)
        box(frame, -0.7, 0.7, 1.15, 2.05, 1.42, 1.52, "hull_black", f"Pod_port_{index}", 0.0)
        box(frame, -1.35, 1.35, 0.35, 0.48, -1.2, 1.2, "hull_black", f"Pod_belt_{index}", 0.0)


def hauler():
    frame = Frame(48, 0, -22, 0)
    loft(frame, [(-8, 1.6, 1.1, 2.4), (-3, 2.1, 1.7, 3.2), (-1.1, 2.14, 1.67, 3.14),
                 (1.1, 2.17, 1.64, 3.06), (3, 2.2, 1.6, 3.0), (7, 1.8, 1.1, 2.2), (9.4, 1.3, 0.4, 0.8)],
         "hull_black", "Hauler", n=12, openings=((-0.9, 0.9, 0.42, 2.45, -3.6, -2.5),), section="wedge")
    for side in (1, -1):
        panel(frame, [(-6, side * 1.6), (6, side * 1.6), (4, side * 5.2), (-4, side * 4.6)],
              2.2, 0.24, "hull_white", f"Hauler_pod_{side}")
    engine(frame, 8.5, 2.1, 1.3, 0.5, 1.0, "hull_black", "light_orange", "Hauler_engine_a")
    engine(frame, 8.5, 2.1, -1.3, 0.5, 1.0, "hull_black", "light_orange", "Hauler_engine_b")
    for side in (1, -1):
        engine(frame, -3.2, 1.55, side * 2.15, 0.72, 1.7, "hull_black", "light_orange", f"Hauler_intake_{side}")
        box(frame, -5.2, -0.6, 2.45, 2.62, side * 1.55, side * 1.75, "hull_white", f"Hauler_slash_a_{side}", 0.0)
        box(frame, -0.4, 3.4, 2.62, 2.8, side * 1.75, side * 1.95, "hull_white", f"Hauler_slash_b_{side}", 0.0)
        box(frame, 3.2, 6.2, 2.4, 2.58, side * 1.5, side * 1.7, "hull_white", f"Hauler_slash_c_{side}", 0.0)
    plating(frame, -6.5, 6.5, 3.85, 0.9, "Hauler")
    canopy(frame, 5.4, 8.4, 2.3, 0.55, 1.1, "glass", "Hauler_glass")
    climb(frame, "z", -2.3, -5.8, -0.8, 0.8, 0.42, 0, "Hauler_steps")
    box(frame, 7.15, 7.95, 0.42, 0.84, 0.4, 1.05, "seat", "Hauler_seat_a", 0.02)
    box(frame, 7.15, 7.95, 0.42, 0.84, -1.05, -0.4, "seat", "Hauler_seat_b", 0.02)


def kiln():
    frame = Frame(28, 0, -58, 0)
    loft(frame, [(-6.5, 2.3, 0.7, 0.9), (-2, 2.4, 1.15, 1.45), (3, 2.45, 1.05, 1.3), (8, 2.3, 0.25, 0.3)],
         "hull_silver", "Kiln", openings=((-3.8, -2.8, 1.5, 3.2, -0.85, 0.85),))
    for side in (1, -1):
        panel(frame, [(-1, side * 1.0), (3.2, side * 1.0), (1.2, side * 6.4), (-1.6, side * 5.2)],
              2.35, 0.16, "hull_silver", f"Kiln_wing_{side}")
        engine(frame, -8.4, 2.35, side * 1.55, 0.85, 1.6, "hull_black", "light_red", f"Kiln_bell_{side}")
    box(frame, -3.4, 4.6, 3.55, 3.66, -1.1, 1.1, "hull_silver", "Kiln_roof", 0.02)
    box(frame, -3.4, 4.6, 1.29, 1.35, -1.1, 1.1, "interior", "Kiln_deck", 0.0)
    climb(frame, "x", -3.25, -7.2, -0.75, 0.75, 1.35, 0, "Kiln_steps")
    box(frame, 1.4, 2.3, 1.35, 1.77, 0.5, 1.05, "seat", "Kiln_seat_a", 0.02)
    box(frame, 1.4, 2.3, 1.35, 1.77, -1.05, -0.5, "seat", "Kiln_seat_b", 0.02)
    canopy(frame, 2.4, 6.6, 3.0, 0.4, 0.7, "glass", "Kiln_glass")
    plating(frame, -4.5, 2.2, 3.62, 0.45, "Kiln")
    for side in (1, -1):
        box(frame, -1.2, 1.4, 2.2, 2.7, side * 1.15, side * 1.32, "hull_black", f"Kiln_slot_{side}", 0.0)
        box(frame, 3.4, 5.2, 2.15, 2.45, side * 0.7, side * 0.9, "light_orange", f"Kiln_nose_{side}", 0.0)


def capital():
    """The orange-hall ship. One faceted hull, one stripe, one window band, gear, and two engines."""
    frame = Frame(0, 0, 50, 0)
    samples = [
        (-17.2, 2.7, 0.85, 1.35),
        (-13.5, 3.0, 1.7, 2.8),
        (-7, 3.15, 2.35, 4.4),
        (-1, 3.2, 2.45, 4.7),
        (6, 3.1, 2.05, 3.6),
        (12, 2.85, 1.25, 1.7),
        (16.8, 2.55, 0.28, 0.16),
    ]
    # South flank stays open where the boarding stair meets the hull.
    loft(frame, samples, "cap_hull", "ShipHangar", n=16, section="chisel",
         openings=((-1.2, 4.2, 1.1, 3.5, -5.3, -2.2),))
    box(frame, -6, 13, 5.15, 5.55, -0.55, 0.55, "cap_hull", "ShipHangar_spine", 0.02)
    box(frame, 3.2, 14.4, 5.35, 7.15, -1.4, 1.4, "cap_hull", "ShipHangar_bridge_deck", 0.03)
    for side in (1, -1):
        delta_wing(frame, [
            (8, side * 4.4), (-8, side * 4.8), (-13.2, side * 11.4), (2.2, side * 10.2),
        ], 3.55, 0.42, 0.06, "cap_hull", f"ShipHangar_wing_{side}")
        box(frame, -11, 9, 3.42, 3.72, side * 3.55, side * 4.05, "hull_blue", f"ShipHangar_stripe_{side}", 0.0)
        box(frame, -3, 11, 4.25, 4.62, side * 2.15, side * 2.48, "cap_window", f"ShipHangar_windows_{side}", 0.0)
    canopy(frame, 8.4, 13.6, 7.2, 0.38, 0.7, "glass", "ShipHangar_bridge")
    for x, z, name in ((-5, 1.7, "port"), (-5, -1.7, "starboard"), (10.5, 0, "nose")):
        box(frame, x - 0.16, x + 0.16, 0.32, 1.85, z - 0.16, z + 0.16, "cap_gear", f"ShipHangar_leg_{name}", 0.0)
        box(frame, x - 0.55, x + 0.55, 0.06, 0.28, z - 0.32, z + 0.32, "cap_gear", f"ShipHangar_foot_{name}", 0.0)
    engine(frame, -18.8, 2.75, 1.7, 0.82, 1.7, "cap_gear", "light_red", "ShipHangar_engine_a")
    engine(frame, -18.8, 2.75, -1.7, 0.82, 1.7, "cap_gear", "light_red", "ShipHangar_engine_b")
    climb(frame, "z", -2.4, -8.8, -0.8, 0.8, 3.15, 0, "ShipHangar_steps")
    climb(frame, "x", 9.15, 1.35, -0.75, 0.75, 7.05, 3.15, "ShipHangar_dorsal_steps")
    box(frame, -5.4, -3.6, 3.15, 3.57, 1.35, 2.05, "seat", "ShipHangar_hold_a", 0.02)
    box(frame, -5.4, -3.6, 3.15, 3.57, -2.05, -1.4, "seat", "ShipHangar_hold_b", 0.02)
    box(frame, 12.3, 13.15, 7.05, 7.47, 0.45, 0.95, "seat", "ShipHangar_seat_a", 0.02)
    box(frame, 12.3, 13.15, 7.05, 7.47, -0.95, -0.45, "seat", "ShipHangar_seat_b", 0.02)


def build():
    lumen()
    fighter("Sable", -48, 26, 0, 15, 1.15, 2.15, 0.95, 8.4, "hull_silver", "hull_orange", "-z", "light_red")
    fighter("Ember", -48, -20, 0.15, 15, 1.15, 2.15, 0.95, 8.0, "hull_silver", "hull_orange", "+z", "light_red")
    twin()
    delta("Lance", 40, 12)
    delta("Pike", 52, 28)
    skiff("SkiffA", -48, 98, 0.4)
    skiff("SkiffB", -38, 110, -0.6)
    pods()
    fighter("Halo", 42, 56, math.pi, 15, 1.15, 1.7, 0.95, 8.2, "hull_white", "hull_blue", "nose", "light_cyan")
    hauler()
    fighter("Dart", 0, -52, -math.pi / 2, 13, 0.95, 1.85, 0.9, 4.6, "hull_white", "hull_black", "+z", "light_white")
    kiln()
    fighter("Dusk", -28, -56, math.pi, 15, 1.15, 1.9, 0.95, 8.2, "hull_blue", "hull_white", "-z", "light_cyan")
    capital()


def role_of(obj):
    if obj.type != "MESH" or not obj.data.materials:
        return None
    return obj.data.materials[0].name


def merge():
    heroes = list(MADE)
    roles = sorted({role_of(obj) for obj in heroes if role_of(obj)})
    for role in roles:
        folder = SURFACES / role
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / f"{role}.glb"
        imported = []
        if path.is_file() and path.stat().st_size > 0:
            bpy.ops.import_scene.gltf(filepath=str(path))
            imported = [obj for obj in bpy.context.selected_objects if obj.type == "MESH"]
            for obj in imported:
                obj.data.materials.clear()
                obj.data.materials.append(material(role))
        chosen = [obj for obj in heroes if role_of(obj) == role] + imported
        bpy.ops.object.select_all(action="DESELECT")
        for obj in chosen:
            obj.select_set(True)
        bpy.context.view_layer.objects.active = chosen[0]
        bpy.ops.export_scene.gltf(
            filepath=str(path),
            use_selection=True,
            export_format="GLB",
            export_yup=True,
            export_apply=True,
            export_normals=True,
            export_texcoords=True,
            export_materials="EXPORT",
            export_animations=False,
        )
        for obj in imported:
            bpy.data.objects.remove(obj, do_unlink=True)
        print(f"{role}: {len(chosen)} meshes")


def render_preview():
    folder = SPEC / "lance"
    folder.mkdir(parents=True, exist_ok=True)
    image_path = folder / "lance_albedo.png"
    if image_path.is_file():
        paint = bpy.data.images.load(str(image_path))
        item = material("lance_paint")
        item.use_nodes = True
        nodes = item.node_tree.nodes
        links = item.node_tree.links
        principled = next(node for node in nodes if node.type == "BSDF_PRINCIPLED")
        texture = nodes.new("ShaderNodeTexImage")
        texture.image = paint
        links.new(texture.outputs["Color"], principled.inputs["Base Color"])
    for role, color in {
        "glass": (0.01, 0.02, 0.03, 1),
        "hull_red": (0.72, 0.06, 0.07, 1),
        "hull_black": (0.02, 0.02, 0.025, 1),
        "light_cyan": (0.35, 0.85, 1, 1),
        "seat": (0.12, 0.14, 0.18, 1),
        "caution": (0.75, 0.5, 0.08, 1),
    }.items():
        material(role).diffuse_color = color
        if material(role).use_nodes:
            principled = next((node for node in material(role).node_tree.nodes if node.type == "BSDF_PRINCIPLED"), None)
            if principled:
                principled.inputs["Base Color"].default_value = color
    scene = bpy.context.scene
    scene.render.resolution_x = 1400
    scene.render.resolution_y = 780
    scene.render.engine = "BLENDER_EEVEE" if "BLENDER_EEVEE" in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items.keys() else "BLENDER_EEVEE_NEXT"
    scene.view_settings.view_transform = "Standard"
    world = bpy.data.worlds.new("preview")
    world.color = (0.16, 0.18, 0.2)
    scene.world = world
    sun_data = bpy.data.lights.new("sun", "SUN")
    sun_data.energy = 4.5
    sun = bpy.data.objects.new("sun", sun_data)
    sun.rotation_euler = (0.9, 0.2, 0.6)
    scene.collection.objects.link(sun)
    camera_data = bpy.data.cameras.new("preview")
    camera_data.type = "ORTHO"
    camera = bpy.data.objects.new("preview_cam", camera_data)
    scene.collection.objects.link(camera)
    scene.camera = camera
    shots = {
        "side": ((0.0, -18.0, 3.4), (math.pi / 2, 0, 0), 16.5),
        "top": ((0.0, 0.2, 20.0), (0, 0, 0), 18.0),
        "front": ((-20.0, 0.0, 3.6), (math.pi / 2, 0, -math.pi / 2), 12.0),
    }
    for name, (location, rotation, scale) in shots.items():
        camera.location = location
        camera.rotation_euler = rotation
        camera_data.ortho_scale = scale
        scene.render.filepath = str(folder / f"preview_{name}.png")
        bpy.ops.render.render(write_still=True)
        print(f"preview {name}")


if __name__ == "__main__":
    if os.environ.get("LANCE_PREVIEW") == "1":
        delta("Lance", 0, 0)
        render_preview()
    else:
        build()
        merge()
