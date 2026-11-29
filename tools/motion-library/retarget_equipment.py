"""Export local FFXI equipment as a DD2 replacement PAK, without installing it."""

import argparse
from io import BytesIO
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path
import re
import struct
import subprocess
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from zipfile import ZipFile, ZIP_DEFLATED

import numpy as np
from PIL import Image
from scipy.spatial.transform import Rotation

from dd2_bind_pose import read_bind_pose
from preview_ffxi import BONES, DD2_UNDERWEAR, FACING, read_clip
from preview_motion import source_pose
from retarget_motion import accessor
from viewer_codecs import equipment_re as native, mesh_re, pak, tex
from viewer_ffxi import FfxiLibrary, normalize_dat


RACE = "HumeMale"
RIG_DAT = "ROM/27/82"
EXPORT_DAT = "ROM/76/30"
DD2_MALE_BODY = "natives/stm/character/_kit/body/body_000_m/body_000_m.mesh.260421070"
DD2_MALE_HEAD = "natives/stm/character/_kit/head/head_000_m/head_000_m.mesh.260421070"
TARGETS = {
    "head": "character/_kit/_equipment/helm/001/helm_001_m",
    "body": "character/_kit/_equipment/tops/001/tops_001_bd_m",
    "hands": "character/_kit/_equipment/tops/001/tops_001_am_m",
    "legs": "character/_kit/_equipment/pants/001/pants_001_wl_m",
    "feet": "character/_kit/_equipment/pants/001/pants_001_lg_m",
    "main": "character/wp/wp00/001/wp00_001",
}
TARGET_NAMES = {
    "head": "Iron Helm",
    "body": "Guardian Plate Armor (chest)",
    "hands": "Guardian Plate Armor (arms)",
    "legs": "Guardian Leg Plates (leggings)",
    "feet": "Guardian Leg Plates (boots)",
    "main": "Iron Sword",
}
ARMOR_ANCHORS = {bone: joint for joint, bone in reversed(list(BONES.items()))} | {
    0: "root", 25: "Hip", 62: "R_Arm_Upper", 76: "L_Arm_Upper",
}
TORSO_ANCHORS = {"Hip", "Spine_0", "Spine_1", "Spine_2", "Neck_0", "L_Arm_Clavicle", "R_Arm_Clavicle"}
PAULDRON_HELPERS = {"bone0062", "bone0076"}
ALIGN_TO_CHILD = {64: 65, 65: 66, 78: 79, 79: 80, 27: 29, 29: 30, 33: 35, 35: 36, 30: 31, 36: 37}
# The sampled Hume Male sword extends along +X from the FFXI grip.
# DD2 wp00_001 extends along +Y from the Rot attachment.
SWORD_AXES = np.array([[0, 0, 1], [1, 0, 0], [0, 1, 0]])


def armor_fit(gltf, world, joints, *, chest=False):
    target = {joint["name"]: i for i, joint in enumerate(joints)}
    source = {int(match[1]): i for i, node in enumerate(gltf["nodes"])
              if (match := re.fullmatch(r"bone(\d+)", node.get("name", "")))}
    parents = {child: i for i, node in enumerate(gltf["nodes"]) for child in node.get("children", [])}
    candidates = {source[bone]: target[name] for bone, name in ARMOR_ANCHORS.items()
                  if bone in source and name in target}
    source_pivots = world[:, :3, 3] @ FACING.T
    target_pivots = np.array([joint["world_matrix"][12:15] for joint in joints])
    scale = target_pivots[target["Head_0"], 1] / source_pivots[source[53], 1] if "Head_0" in target else 1.0
    shoulders = {}
    source_heights = target_heights = None
    if chest:
        # The rigs place spine joints at different heights relative to the
        # surface of the chest. Use hip and shoulder landmarks for the fit
        # while retaining the original vertices' skeletal influences.
        landmarks = ("Hip", "R_Arm_Clavicle")
        if all(name in target and BONES[name] in source for name in landmarks):
            source_heights = source_pivots[[source[BONES[name]] for name in landmarks], 1]
            target_heights = target_pivots[[target[name] for name in landmarks], 1]
            if source_heights[1] <= source_heights[0] or target_heights[1] <= target_heights[0]:
                raise ValueError("The chest rigs do not provide ordered hip and shoulder landmarks.")
        for side, helper, upper in (("R", 62, 64), ("L", 76, 78)):
            clavicle = target.get(f"{side}_Arm_Clavicle")
            if clavicle is not None and helper in source and source.get(upper) in candidates:
                shoulders[source[helper]] = (clavicle, source[upper])
    fit = {}
    for bone, child in ALIGN_TO_CHILD.items():
        if bone not in source or child not in source:
            continue
        a, b = source[bone], source[child]
        if a not in candidates or b not in candidates:
            continue
        u = source_pivots[b] - source_pivots[a]
        v = target_pivots[candidates[b]] - target_pivots[candidates[a]]
        source_length, target_length = np.linalg.norm(u), np.linalg.norm(v)
        if min(source_length, target_length) < 1e-6:
            continue
        u, v = u / source_length, v / target_length
        rotation, _ = Rotation.align_vectors(v, u)
        stretch = scale * np.eye(3) + (target_length / source_length - scale) * np.outer(u, u)
        fit[a] = rotation.as_matrix() @ stretch

    def resolve(node):
        if node in shoulders:
            # Keep the source pauldron's offset above the shoulder. Its
            # clavicle influence avoids swinging it down with the upper arm.
            index, shoulder = shoulders[node]
            linear = np.eye(3) * scale
            offset = target_pivots[candidates[shoulder]] - linear @ source_pivots[shoulder]
            return index, linear, offset, gltf["nodes"][node]["name"]
        anchor = node
        while anchor not in candidates and anchor in parents:
            anchor = parents[anchor]
        if anchor not in candidates or (candidates[anchor] == target.get("root") and node != anchor):
            raise ValueError(f"No DD2 armor mapping for {gltf['nodes'][node]['name']}.")
        index = candidates[anchor]
        linear = fit.get(anchor, np.eye(3) * scale)
        offset = target_pivots[index] - linear @ source_pivots[anchor]
        return index, linear, offset, gltf["nodes"][anchor]["name"]

    def height(y):
        return y * scale + np.interp(y, source_heights, target_heights - source_heights * scale)

    return resolve, height if source_heights is not None else None


def image_for(gltf, primitive, folder):
    mat = gltf["materials"][primitive["material"]]
    pbr = mat.get("pbrMetallicRoughness", {})
    image_id = gltf["textures"][pbr["baseColorTexture"]["index"]]["source"]
    path = (folder / gltf["images"][image_id]["uri"]).resolve(strict=True)
    if not path.is_relative_to(folder.resolve()):
        raise ValueError("The XI Tools image must be inside its export directory.")
    with Image.open(path) as image:
        return image_id, image.convert("RGBA")


def retarget_parts(path, skeleton, slot):
    gltf, binary = read_clip(path)
    world = source_pose(gltf, binary, None, [0])[0][0]
    joints = read_bind_pose(skeleton)["joints"]
    is_sword = slot == "main"
    if is_sword:
        rot = next((i for i, joint in enumerate(joints) if joint["name"] == "Rot"), None)
        if rot is None:
            raise ValueError("The DD2 sword donor needs a Rot attachment joint.")
    else:
        resolve, chest_height = armor_fit(gltf, world, joints, chest=slot == "body")
    mapped = {}
    parts = defaultdict(list)
    for node in gltf["nodes"]:
        if "mesh" not in node:
            continue
        skin = gltf["skins"][node["skin"]]
        inverse = accessor(gltf, binary, skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
        skin_nodes = np.asarray(skin["joints"])
        transform = world[skin_nodes] @ inverse
        for primitive in gltf["meshes"][node["mesh"]]["primitives"]:
            if primitive.get("mode", 4) != 4:
                raise ValueError("XI Tools equipment must use triangle primitives.")
            attrs = primitive["attributes"]
            positions = accessor(gltf, binary, attrs["POSITION"])
            normals = accessor(gltf, binary, attrs["NORMAL"])
            uv = accessor(gltf, binary, attrs["TEXCOORD_0"])
            if "indices" in primitive:
                faces = accessor(gltf, binary, primitive["indices"]).astype(int).reshape(-1, 3)
            else:
                faces = np.arange(len(positions)).reshape(-1, 3)
            if not len(faces) or faces.min() < 0 or faces.max() >= len(positions):
                raise ValueError("Invalid FFXI equipment triangle indices.")
            vertex_ids, indices = np.unique(faces, return_inverse=True)
            faces = indices.reshape(-1, 3)
            positions, normals, uv = positions[vertex_ids], normals[vertex_ids], uv[vertex_ids]
            sets = [i for i in range(2) if f"JOINTS_{i}" in attrs]
            ids = np.concatenate([accessor(gltf, binary, attrs[f"JOINTS_{i}"])[vertex_ids] for i in sets], axis=1).astype(int)
            values = np.concatenate([accessor(gltf, binary, attrs[f"WEIGHTS_{i}"])[vertex_ids] for i in sets], axis=1)
            if np.any(values < 0) or np.any(values.sum(axis=1) <= 0):
                raise ValueError("Invalid FFXI equipment skin weights.")
            values /= values.sum(axis=1, keepdims=True)
            weights = np.zeros((len(positions), len(joints)))
            fitted = np.zeros_like(positions)
            directions = np.zeros_like(normals)
            if is_sword:
                if any(gltf["nodes"][skin_nodes[i]]["name"] != "bone0005" for i in np.unique(ids[values > 0])):
                    raise ValueError("This FFXI sword does not use the verified Hume Male main-hand attachment.")
                fitted = positions @ SWORD_AXES.T
                directions = normals @ SWORD_AXES.T
                weights[:, rot] = 1
                mapped["bone0005"] = {"anchor": "bone0005", "joint": "Rot"}
            else:
                for source in np.unique(ids[values > 0]):
                    source_node = skin_nodes[source]
                    index, linear, offset, anchor = resolve(source_node)
                    mapped[gltf["nodes"][source_node]["name"]] = {"anchor": anchor, "joint": joints[index]["name"]}
                    amount = np.where(ids == source, values, 0).sum(axis=1)
                    matrix = transform[source]
                    bind_points = (positions @ matrix[:3, :3].T + matrix[:3, 3]) @ FACING.T
                    bind_normals = normals @ matrix[:3, :3].T @ FACING.T
                    aligned = bind_points @ linear.T + offset
                    if chest_height and joints[index]["name"] in TORSO_ANCHORS and anchor not in PAULDRON_HELPERS:
                        aligned[:, 1] = chest_height(bind_points[:, 1])
                    fitted += aligned * amount[:, None]
                    directions += (bind_normals @ np.linalg.inv(linear)) * amount[:, None]
                    weights[:, index] += amount
            length = np.linalg.norm(directions, axis=1, keepdims=True)
            if np.any(length < 1e-8):
                raise ValueError("The fitted equipment has invalid vertex normals.")
            image_id, image = image_for(gltf, primitive, path.parent)
            parts[image_id].append(native.EquipmentPart(fitted, directions / length, uv, faces, weights, image))
    if not parts:
        raise ValueError("XI Tools did not export any equipment triangles.")

    merged = []
    for group in parts.values():
        faces, offset = [], 0
        for part in group:
            faces.append(part.faces + offset)
            offset += len(part.points)
        merged.append(native.EquipmentPart(
            np.concatenate([p.points for p in group]), np.concatenate([p.normals for p in group]),
            np.concatenate([p.uv for p in group]), np.concatenate(faces),
            np.concatenate([p.weights for p in group]), group[0].image))
    return merged, mapped


def subdivide_equipment(part):
    """Give the garment's long faces mid-edge vertices for surface fitting."""
    faces = part.faces
    edges = np.sort(faces[:, ((0, 1), (1, 2), (2, 0))], axis=2)
    edges, midpoints = np.unique(edges.reshape(-1, 2), axis=0, return_inverse=True)
    a, b, c = faces.T
    ab, bc, ca = (midpoints.reshape(-1, 3) + len(part.points)).T
    faces = np.column_stack((a, ab, ca, ab, b, bc, ca, bc, c, ab, bc, ca)).reshape(-1, 3)

    def interpolate(values):
        return np.concatenate((values, values[edges].mean(axis=1)))

    normals = interpolate(part.normals)
    lengths = np.linalg.norm(normals, axis=1, keepdims=True)
    collapsed = lengths[len(part.normals):, 0] < 1e-8
    normals[len(part.normals) + np.flatnonzero(collapsed)] = part.normals[edges[collapsed, 0]]
    normals /= np.linalg.norm(normals, axis=1, keepdims=True)
    return native.EquipmentPart(interpolate(part.points), normals, interpolate(part.uv), faces,
                                interpolate(part.weights), part.image)


def clear_surface(triangles, points, radius, padding):
    """Push interior vertices outward in slices perpendicular to local Y."""
    lower = triangles[:, :, 1].min(axis=1)
    upper = triangles[:, :, 1].max(axis=1)
    a = triangles[:, 0]
    ab, ac = triangles[:, 1] - a, triangles[:, 2] - a
    normal = np.cross(ab, ac)
    aa = (ab * ab).sum(axis=1)
    bb = (ac * ac).sum(axis=1)
    ab_ac = (ab * ac).sum(axis=1)
    area = aa * bb - ab_ac ** 2
    adjusted = points.copy()
    for index, point in enumerate(points):
        origin = np.array([0., point[1], 0.])
        ray = point - origin
        length = np.linalg.norm(ray)
        if length < 1e-4 or length >= radius + padding:
            continue
        tris = np.flatnonzero((lower <= origin[1]) & (origin[1] <= upper) & (area > 1e-14))
        dot = normal[tris] @ ray
        valid = abs(dot) > 1e-10
        tris = tris[valid]
        distance = ((a[tris] - origin) * normal[tris]).sum(axis=1) / dot[valid]
        delta = origin + distance[:, None] * ray - a[tris]
        along_ab = (delta * ab[tris]).sum(axis=1)
        along_ac = (delta * ac[tris]).sum(axis=1)
        u = (bb[tris] * along_ab - ab_ac[tris] * along_ac) / area[tris]
        v = (aa[tris] * along_ac - ab_ac[tris] * along_ab) / area[tris]
        hit = distance[(distance > 0) & (distance * length < radius)
                       & (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1 + 1e-6)]
        if len(hit):
            adjusted[index] = origin + max(1., hit.max() + padding / length) * ray
    return adjusted


def fit_chest(parts, body, underwear, head, *, front_clearance=0, back_clearance=0, arm_clearance=0):
    body_mesh = mesh_re.read_mesh(body)
    surface = next((sub for sub in body_mesh.submeshes if sub.name == "body_mat"), None)
    if surface is None:
        raise ValueError("Could not find the DD2 male body surface.")
    skin = surface.positions[surface.indices].astype(float)
    neck = next((sub for sub in mesh_re.read_mesh(head).submeshes if sub.name == "head_mat"), None)
    if neck is None:
        raise ValueError("Could not find the DD2 male neck surface.")
    neck_skin = np.concatenate((skin, neck.positions[neck.indices]))
    neck_skin = neck_skin[(np.min(neck_skin[:, :, 1], axis=1) >= 1.42)
                          & (np.max(neck_skin[:, :, 1], axis=1) <= 1.66)
                          & (np.max(np.abs(neck_skin[:, :, 0]), axis=1) < .28)]
    underlayers = mesh_re.read_mesh(underwear).submeshes
    shirt_surface = np.concatenate([skin, *(sub.positions[sub.indices] for sub in underlayers)])
    torso_surface = shirt_surface[np.max(np.abs(shirt_surface[:, :, 0]), axis=1) < 0.28]
    joints = read_bind_pose(body)["joints"]
    indices = {joint["name"]: i for i, joint in enumerate(joints)}
    pivots = np.array([joint["world_matrix"][12:15] for joint in joints])
    torso = [indices[name] for name in TORSO_ANCHORS if name in indices]
    pauldrons = [indices[f"{side}_Arm_Clavicle"] for side in ("R", "L")]
    neck_center = np.array([0., 0., pivots[indices["Neck_0"], 2]])
    neck_skin -= neck_center
    sleeves = []
    for side in ("R", "L"):
        for start, end in (("Upper", "Lower"), ("Lower", "Hand")):
            index = indices[f"{side}_Arm_{start}"]
            origin = pivots[index]
            axis = pivots[indices[f"{side}_Arm_{end}"]] - origin
            length = np.linalg.norm(axis)
            y_axis = axis / length
            x_axis = np.cross(y_axis, [0., 0., 1.])
            x_axis /= np.linalg.norm(x_axis)
            basis = np.column_stack((x_axis, y_axis, np.cross(x_axis, y_axis)))
            triangles = (skin - origin) @ basis
            distance = np.linalg.norm(triangles[:, :, [0, 2]], axis=2)
            triangles = triangles[np.max(distance, axis=1) < .13]
            sleeves.append((index, origin, basis, length, triangles))

    for part in parts:
        points = part.points
        x, y, _ = points.T
        torso_weight = part.weights[:, torso].sum(axis=1)
        inside = (abs(x) < .27) & (y >= .68) & (y <= 1.46) & (torso_weight > .45)
        points[inside] = clear_surface(torso_surface, points[inside], .29, .018)

        # Fit the collar and the adjoining shoulder opening as one surface.
        # Taper the lift across both regions so a vertex just outside the
        # neck does not stay below its neighbor on the same collar panel.
        collar = (abs(x) < .231) & (y > 1.43) & (y < 1.62) & (torso_weight > .45)
        upper = points[collar] - neck_center
        lift = np.clip((upper[:, 1] - 1.43) / .08, 0, 1)
        lateral = abs(upper[:, 0])
        width = np.clip((.231 - lateral) / .044, 0, 1)
        shoulder = np.clip((lateral - .085) / .065, 0, 1)
        upper[:, 1] += (.017 + .012 * shoulder) * lift * width
        cleared = clear_surface(neck_skin, upper, .28, .024)
        blend = np.clip((y[collar] - 1.43) / .032, 0, 1) * width
        points[collar] = upper + (cleared - upper) * blend[:, None] + neck_center
        # Give the overlapping shoulder plates clearance over the fitted mail.
        plate_weight = part.weights[:, pauldrons].sum(axis=1)
        plate_height = np.clip((y - 1.415) / .075, 0, 1)
        points[:, 1] += .010 * plate_weight * plate_height
        if front_clearance or back_clearance:
            x, y, z = points.T
            centerline = np.clip((.218 - abs(x)) / .085, 0, 1)
            height = np.clip((y - 1.25) / .105, 0, 1) * np.clip((1.53 - y) / .069, 0, 1)
            coverage = centerline * height * np.clip((torso_weight - .4) / .4, 0, 1)
            # Blend the front and back allowances into the collar and waist.
            ac = coverage * np.clip((abs(z) - .025) / .065, 0, 1)
            depth = np.where(z > 0, front_clearance, -back_clearance)
            points[:, 2] += depth * ac**2 * (3 - 2 * ac)
        if arm_clearance:
            # Pauldrons follow clavicles while the sleeves follow upper and
            # lower arm axes. Allow room around each without widening the neck.
            x, y, z = points.T
            shoulder = np.clip((abs(x) - .105) / .095, 0, 1)
            lift = np.clip((y - 1.31) / .115, 0, 1)
            allowance = arm_clearance * shoulder * lift * np.clip((plate_weight - .25) / .65, 0, 1)
            points[:, 0] += np.sign(x) * .55 * allowance
            points[:, 1] += .45 * allowance
            points[:, 2] += np.clip(z / .075, -1, 1) * .85 * allowance
        dominant = np.argmax(part.weights, axis=1)
        for index, origin, basis, length, triangles in sleeves:
            candidates = np.flatnonzero(dominant == index)
            local = (points[candidates] - origin) @ basis
            sleeve = (local[:, 1] > -.024) & (local[:, 1] < length + .05)
            section = local[sleeve]
            fitted = clear_surface(triangles, section, .108 + arm_clearance, .016)
            if arm_clearance:
                radial = fitted[:, [0, 2]]
                radius = np.linalg.norm(radial, axis=1)
                extra = np.clip((radius - .012) / .03, 0, 1)
                fitted[:, [0, 2]] += radial * (arm_clearance * extra / np.maximum(radius, .012))[:, None]
            points[candidates[sleeve]] = fitted @ basis.T + origin


def eligible(ffxi, race, slot, dat):
    if race != RACE or slot not in TARGETS:
        return False
    name = ffxi.gear_tables[race][slot].get(dat)
    return bool(name and name.casefold() not in {"none", "invisible"} and (slot != "main" or dat in ffxi.main_swords))


def equipped_chest_target(report, labels):
    gender = report.get("gender")
    if not isinstance(gender, int) or gender & 0xffffffff != 2776536455:
        raise ValueError("The fitted Adaman chest currently supports a male Arisen.")
    name = report.get("name")
    if not isinstance(name, str) or not name.strip():
        raise ValueError("The runtime report does not contain an equipped chest name.")
    candidates = {
        (row["mesh"], row.get("material") or row["mesh"].removesuffix(native.MESH_SUFFIX) + native.MDF_SUFFIX)
        for row in labels
        if name.casefold() in {label.casefold() for label in row["names"]}
        and re.fullmatch(r"natives/stm/character/_kit/_equipment/tops/\d+/tops_\d+_bd_m\.mesh\.260421070",
                         row["mesh"])
    }
    if len(candidates) != 1:
        raise ValueError(f"Expected one indexed male chest resource for {name}, found {len(candidates)}.")
    mesh, material = candidates.pop()
    if not re.fullmatch(r"natives/stm/character/_kit/_equipment/tops/\d+/tops_\d+_bd_m(?:_\d+)?\.mdf2\.51",
                        material):
        raise ValueError(f"Unsupported chest material resource for {name}.")
    return name, mesh, material


def encode_equipment(ffxi, race, slot, dat, fetch_dd2, *, texture_size=0, chest_target=None,
                     visibility_group=0, front_clearance=0, back_clearance=0, arm_clearance=0):
    clearances = (front_clearance, back_clearance, arm_clearance)
    if slot != "body" and (visibility_group or any(clearances)):
        raise ValueError("Chest visibility and clearance options require the body slot.")
    if not 0 <= visibility_group <= 255 or not all(0 <= allowance <= .10 for allowance in clearances):
        raise ValueError("Choose a visibility group from 0 to 255 and clearance from 0 to 0.10 metres.")
    if not eligible(ffxi, race, slot, dat):
        raise ValueError("Choose Hume Male armor or a Hume Male main-hand sword from the FFXI equipment list.")
    name = ffxi.gear_tables[race][slot][dat]
    sources = {resource: (ffxi.game / (resource + ".DAT")).resolve(strict=True)
               for resource in (dat, RIG_DAT, EXPORT_DAT)}
    if any(not file.is_relative_to(ffxi.game) for file in sources.values()):
        raise ValueError("FFXI inputs must be inside the configured installation.")
    source_hashes = {resource: sha256(file.read_bytes()).hexdigest() for resource, file in sources.items()}
    xi_exports = ffxi.exports(race, EXPORT_DAT, dat, freshness=":".join(source_hashes.values()))
    if not xi_exports:
        raise ValueError("XI Tools did not export an equipment model.")
    gltf_path = next(iter(xi_exports.values()))

    target = "natives/stm/" + TARGETS[slot]
    mesh_path, mdf_path = target + native.MESH_SUFFIX, target + native.MDF_SUFFIX
    target_name = TARGET_NAMES[slot]
    if chest_target is not None:
        if slot != "body":
            raise ValueError("An equipped chest target requires the body slot.")
        target_name, mesh_path, mdf_path = chest_target
    mesh, mdf = fetch_dd2(mesh_path), fetch_dd2(mdf_path)
    template = fetch_dd2("natives/stm/" + native.WHITE.lower() + native.TEX_SUFFIX)
    if tex.header(template)["version"] != 251211553:
        raise ValueError("The installed DD2 texture template uses a different revision.")
    body = fetch_dd2(DD2_MALE_BODY) if slot == "body" else None
    parts, joint_map = retarget_parts(gltf_path, body if body is not None else mesh, slot)
    fit_sources = {}
    if body is not None:
        underwear, head = fetch_dd2(DD2_UNDERWEAR), fetch_dd2(DD2_MALE_HEAD)
        fit_sources = {path: sha256(data).hexdigest() for path, data in
                       ((DD2_MALE_BODY, body), (DD2_UNDERWEAR, underwear), (DD2_MALE_HEAD, head))}
        parts = [subdivide_equipment(part) for part in parts]
        fit_chest(parts, body, underwear, head, front_clearance=front_clearance,
                  back_clearance=back_clearance, arm_clearance=arm_clearance)
    source_identity = f"{race}:{slot}:{dat}:{source_hashes[dat]}"
    if chest_target is not None:
        source_identity += f":target:{mesh_path}:{mdf_path}"
    if visibility_group or any(clearances):
        source_identity += f":chest-fit:{visibility_group}:{front_clearance}"
    if back_clearance or arm_clearance:
        source_identity += f":back-and-arms:{back_clearance}:{arm_clearance}"
    material_detail = None
    material_profile = "adaman-hauberk" if dat == "ROM/123/124" and slot == "body" else ""
    if texture_size:
        from viewer_codecs.ffxi_materials import (
            BRUSHED_SHEET, CHAINMAIL_SHEET, DETAIL_SHEET, LEATHER_SHEET, PATINA_SHEET,
        )

        sheets = (DETAIL_SHEET, LEATHER_SHEET, PATINA_SHEET)
        if material_profile:
            sheets += (BRUSHED_SHEET, CHAINMAIL_SHEET)
        detail_hashes = {path.name: sha256(path.read_bytes()).hexdigest() for path in sheets}
        source_identity += f":pbr:{texture_size}:{material_profile}:{':'.join(detail_hashes.values())}"
        if material_profile:
            source_identity += ":satin-plate"
        material_detail = {"longest_side": texture_size, "detail_sha256": detail_hashes,
                           "classification": material_profile or "FFXI atlas color and trim adjacency",
                           "palette": "FFXI atlas material colors with reconstructed surface textures",
                           "maps": ["base color/inverse metalness", "normal/roughness", "opacity"]}
    identity = sha256(source_identity.encode()).hexdigest()[:16]
    materials = [f"ffxi_{identity}_{i:02d}" for i in range(len(parts))]
    texture_root = f"ddon_reborn/equipment/ffxi/{identity}"
    encoded_mesh = native.write_mesh(mesh, parts, materials, skeleton=body, visibility_group=visibility_group)
    encoded_mdf, textures = native.write_materials(mdf, template, parts, materials, texture_root,
                                                  texture_size=texture_size, material_profile=material_profile)
    files = {mesh_path: encoded_mesh, mdf_path: encoded_mdf, **textures}
    manifest = {
        "item": name, "source_game": "FFXI", "source_race": race, "source_slot": slot, "source_dat": dat,
        "source_dat_sha256": source_hashes, "extractor": "XI Tools anim export with the selected piece only",
        "extractor_sha256": sha256(ffxi.converter.read_bytes()).hexdigest(),
        "dd2_layout": {"mesh": 260421070, "mesh_internal": 251205828, "mdf2": 51, "tex": 251211553},
        "dd2_item": target_name,
        "replaces": {mesh_path: sha256(mesh).hexdigest(), mdf_path: sha256(mdf).hexdigest()},
        "fitting_body": fit_sources,
        "visibility_group": visibility_group, "front_clearance_m": front_clearance,
        "back_clearance_m": back_clearance, "arm_clearance_m": arm_clearance,
        "material_detail": material_detail,
        "source_joint_mapping": joint_map, "vertices": sum(len(p.points) for p in parts),
        "triangles": sum(len(p.faces) for p in parts), "materials": len(parts),
        "sha256": {path: sha256(payload).hexdigest() for path, payload in files.items()},
        "verification": "Offline mesh, material, texture and PAK readback. DD2 runtime pending.",
    }
    return identity, files, manifest


def build_package(ffxi, race, slot, dat, fetch_dd2, *, enhanced=False, chest_target=None,
                  visibility_group=0, front_clearance=0, back_clearance=0, arm_clearance=0):
    identity, files, manifest = encode_equipment(ffxi, race, slot, dat, fetch_dd2,
                                                 texture_size=4096 if enhanced else 0, chest_target=chest_target,
                                                 visibility_group=visibility_group, front_clearance=front_clearance,
                                                 back_clearance=back_clearance, arm_clearance=arm_clearance)
    name = manifest["item"]
    target = Path(next(iter(manifest["replaces"]))).name.removesuffix(native.MESH_SUFFIX)
    readme = f"""FFXI {name} for DD2

Equip {manifest["dd2_item"]} to test the {target} replacement.
Armor targets the DD2 male body. Gameplay data comes from the DD2 item.

For a local test, close DD2 and place the included PAK under pak_mods in a
disposable DD2 setup with REFramework PAK loading enabled. Restart DD2.
Remove the PAK while DD2 is closed to revert. Only install one replacement
for each DD2 resource at a time. Runtime fit and materials need verification.
"""
    archive = BytesIO()
    with TemporaryDirectory(prefix="ffxi-equipment-", dir=ffxi.work) as scratch:
        output = Path(scratch) / f"FFXI_{identity}.pak"
        pak.write_pak(files, output)
        check = pak.Pak(output)
        if any(check.read(path) != payload for path, payload in files.items()):
            raise ValueError("The DD2 equipment PAK failed resource readback.")
        with ZipFile(archive, "w", ZIP_DEFLATED) as bundle:
            bundle.write(output, f"pak_mods/{output.name}")
            bundle.writestr("manifest.json", json.dumps(manifest, indent=2) + "\n")
            bundle.writestr("README.txt", readme)
    return archive.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work", type=Path, default=Path("work/motion-preview"),
                        help="local Motion Library work directory with ffxi-settings.json")
    parser.add_argument("--dd2", required=True, type=Path, help="read-only DD2 installation")
    parser.add_argument("--slot", required=True, choices=TARGETS)
    parser.add_argument("--materials-4k", action="store_true", help="generate material-aware 4K maps")
    parser.add_argument("--equipped-chest", type=Path, help="local JSON report with the DD2 chest item name and body type")
    parser.add_argument("--visibility-group", type=int, default=0, help="DD2 chest donor group to draw")
    parser.add_argument("--chest-front-clearance", type=float, default=0, help="extra upper-chest depth in metres")
    parser.add_argument("--chest-back-clearance", type=float, default=0, help="extra upper-back depth in metres")
    parser.add_argument("--chest-arm-clearance", type=float, default=0, help="extra shoulder and sleeve radius in metres")
    parser.add_argument("dat", help="installed Hume Male gear DAT, for example ROM/28/9")
    parser.add_argument("output", type=Path, help="new ZIP path under ignored local storage")
    args = parser.parse_args()
    try:
        args.output = args.output.resolve()
        game = args.dd2.resolve(strict=True)
        local = args.work.resolve(strict=True)
        ffxi = FfxiLibrary(SimpleNamespace(args=SimpleNamespace(work=local, dd2=game)))
        if args.output.is_relative_to(game) or args.output.is_relative_to(ffxi.game):
            raise ValueError("Write the package outside both game installations.")
        if args.output.exists():
            raise ValueError("Choose a new output ZIP path.")
        paks = [pak.Pak(path) for path in reversed(pak.game_pak_paths(game))]

        def fetch(path):
            for archive in paks:
                if archive.has(path):
                    return archive.read(path)
            raise ValueError(f"Missing installed DD2 resource {path}.")

        chest_target = None
        if args.equipped_chest:
            report = json.loads(args.equipped_chest.read_text(encoding="utf-8"))
            labels = json.loads((local / "dd2-equipment-labels.json").read_text(encoding="utf-8-sig"))
            chest_target = equipped_chest_target(report, labels)
        payload = build_package(ffxi, RACE, args.slot, normalize_dat(args.dat), fetch,
                                enhanced=args.materials_4k, chest_target=chest_target,
                                visibility_group=args.visibility_group, front_clearance=args.chest_front_clearance,
                                back_clearance=args.chest_back_clearance, arm_clearance=args.chest_arm_clearance)
        with args.output.open("xb") as output:
            output.write(payload)
    except (OSError, ValueError, KeyError, IndexError, struct.error, subprocess.SubprocessError) as error:
        parser.exit(2, f"error: {error}\n")
    print(args.output)


if __name__ == "__main__":
    main()
