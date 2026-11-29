"""Write DD2 4.2.0.0 replacement equipment using native MESH and MDF donors."""

from dataclasses import dataclass
import struct

import numpy as np
from PIL import Image

from dd2_bind_pose import read_bind_pose
from viewer_codecs import mdf_re, mesh_re, pak, tex


MESH_SUFFIX = ".mesh.260421070"
MDF_SUFFIX = ".mdf2.51"
TEX_SUFFIX = ".251211553"
WHITE = "systems/rendering/NullWhite.tex"
NORMAL = "systems/rendering/NullNormalRoughness.tex"
BLACK = "systems/rendering/NullBlack.tex"


@dataclass
class EquipmentPart:
    points: np.ndarray
    normals: np.ndarray
    uv: np.ndarray
    faces: np.ndarray
    weights: np.ndarray
    image: Image.Image


def append(data, payload, alignment=16):
    data.extend(bytes(-len(data) % alignment))
    offset = len(data)
    data.extend(payload)
    return offset


def normal_stream(points, normals, uv, faces):
    """Build a DD2 signed-normal/tangent frame from the source UVs."""
    tri = points[faces]
    st = uv[faces]
    a, b = tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]
    s, t = st[:, 1] - st[:, 0], st[:, 2] - st[:, 0]
    determinant = s[:, 0] * t[:, 1] - s[:, 1] * t[:, 0]
    reciprocal = np.divide(1.0, determinant, out=np.zeros_like(determinant), where=abs(determinant) > 1e-10)
    tangent = np.zeros_like(points)
    bitangent = np.zeros_like(points)
    for corners in faces.T:
        np.add.at(tangent, corners, (a * t[:, 1, None] - b * s[:, 1, None]) * reciprocal[:, None])
        np.add.at(bitangent, corners, (b * s[:, 0, None] - a * t[:, 0, None]) * reciprocal[:, None])
    tangent -= (tangent * normals).sum(axis=1, keepdims=True) * normals
    short = np.linalg.norm(tangent, axis=1) < 1e-8
    basis = np.eye(3)[np.abs(normals[short]).argmin(axis=1)]
    tangent[short] = np.cross(basis, normals[short])
    tangent /= np.linalg.norm(tangent, axis=1, keepdims=True)
    sign = np.where((np.cross(normals, tangent) * bitangent).sum(axis=1) < 0, -1, 1)
    return np.rint(np.column_stack((normals, np.zeros(len(points)), tangent, sign)) * 127).astype("i1")


def packed_weights(weights):
    """Quantize all influences together and allocate the rounding remainder."""
    indices = np.argsort(-weights, axis=1, kind="stable")[:, :8]
    values = np.take_along_axis(weights, indices, axis=1)
    if np.any(np.count_nonzero(weights, axis=1) > 8) or np.any(values.sum(axis=1) <= 0):
        raise ValueError("DD2 equipment requires one to eight mapped influences per vertex.")
    scaled = values * (255 / values.sum(axis=1, keepdims=True))
    quantized = np.floor(scaled).astype(np.uint8)
    order = np.argsort(-(scaled - quantized), axis=1, kind="stable")
    for row, count in enumerate(255 - quantized.sum(axis=1)):
        quantized[row, order[row, :count]] += 1
    padding = ((0, 0), (0, 8 - quantized.shape[1]))
    quantized = np.pad(quantized, padding)
    indices = np.pad(indices, padding)
    indices = np.where(quantized > 0, indices, indices[:, :1])
    return np.column_stack((indices, quantized)).astype(np.uint8)


def write_mesh(donor, parts, names, *, skeleton=None, visibility_group=0):
    if donor[:8] != struct.pack("<4sI", b"MESH", mesh_re.DD2_V3):
        raise ValueError("Expected a DD2 MESH 260421070 donor.")
    h = mesh_re._read_header(donor, 13)
    buf = mesh_re._read_buffer(donor, h["mesh"], 13)
    streams = {kind: stride for kind, stride, _ in buf["headers"]}
    required = {0: 12, 1: 8, 2: 4, 3: 4, 4: 16}
    if (h["buffer_count"] != 1 or not h["bounds"] or not h["bones"]
            or streams not in (required, {**required, 5: 4})
            or buf["extra"] or not h["streaming"] or any(donor[h["streaming"]:h["streaming"] + 16])
            or any(h[key] for key in ("shadow", "occluder", "blend", "sf6_1", "sf6_4"))):
        raise ValueError("The DD2 donor has an unsupported equipment mesh layout.")
    if not 1 <= len(parts) == len(names) <= 255:
        raise ValueError("Invalid equipment material count.")

    skeleton = donor if skeleton is None else skeleton
    joints = read_bind_pose(skeleton)["joints"]
    rig = mesh_re._read_header(skeleton, 13)
    weights = np.concatenate([part.weights for part in parts])
    if weights.shape[1] != len(joints):
        raise ValueError("The equipment weights do not match its skeleton.")
    points = np.concatenate([part.points for part in parts]).astype("<f4")
    used = np.flatnonzero(np.any(weights > 0, axis=0))
    if len(used) > 256 or len(points) > 65535 or any(len(p.points) < 3 for p in parts):
        raise ValueError("This equipment exceeds the supported DD2 vertex or skin limits.")

    # Keep the skeleton's native table offsets and the equipment donor header.
    data = bytearray(skeleton[:rig["mesh"]])
    data[:176] = donor[:176]
    bone_header = bytearray(skeleton[rig["bones"]:rig["bones"] + 48])
    struct.pack_into("<I", bone_header, 4, len(used))
    bones_at = append(data, bone_header + used.astype("<u2").tobytes())
    inverse = np.asarray([joints[i]["inverse_bind_matrix"] for i in used]).reshape(-1, 4, 4)
    bounds = bytearray()
    for column, mat in enumerate(inverse):
        local = points[weights[:, used[column]] > 0] @ mat[:3, :3] + mat[3, :3]
        bounds.extend(struct.pack("<8f", *local.min(axis=0), 1, *local.max(axis=0), 1))
    bounds_at = append(data, bytes(16) + bounds)
    struct.pack_into("<QQ", data, bounds_at, len(used), bounds_at + 16)
    offsets = list(struct.unpack_from(f"<{rig['name_count']}Q", skeleton, rig["names"]))
    material_indices = np.arange(len(names), dtype="<u2") + rig["name_count"]
    material_at = append(data, material_indices.tobytes())
    offsets.extend(append(data, name.encode("ascii") + b"\0", 1) for name in names)
    names_at = append(data, struct.pack(f"<{len(offsets)}Q", *offsets))

    normals = np.concatenate([normal_stream(p.points, p.normals, p.uv, p.faces) for p in parts])
    uv = np.concatenate([p.uv for p in parts]).astype("<f2")
    entries = bytearray()
    vertices = bytearray()
    skin = packed_weights(weights[:, used])
    for kind, values in ((0, points), (1, normals), (2, uv), (3, uv), (4, skin)):
        entries.extend(struct.pack("<HHI", kind, values[0].nbytes, len(vertices)))
        vertices.extend(values.tobytes())
    if 5 in streams:
        entries.extend(struct.pack("<HHI", 5, 4, len(vertices)))
        vertices.extend(b"\xff" * len(points) * 4)

    faces = bytearray()
    subs = bytearray()
    vertex_start = 0
    for index, part in enumerate(parts):
        subs.extend(struct.pack(mesh_re._submesh_fmt(13), index, 0, 0, 0, part.faces.size,
                                len(faces) // 2, vertex_start, 0, 0, 0))
        faces.extend(part.faces.astype("<u2").tobytes())
        faces.extend(bytes(-len(faces) % 4))
        vertex_start += len(part.points)
    # Keep both offset tables inline with their headers, as in the native
    # equipment meshes. The pointed-to headers and records are aligned to 16.
    lods = append(data, bytes(64))
    lod_table = append(data, bytes(8), 8)
    donor_lod_table, = struct.unpack_from("<Q", donor, h["lods"] + 56)
    donor_lod, = struct.unpack_from("<Q", donor, donor_lod_table)
    lod = append(data, bytes([1]) + donor[donor_lod + 1:donor_lod + 8] + bytes(8))
    groups = append(data, bytes(8), 8)
    donor_groups = struct.unpack_from("<Q", donor, donor_lod + 8)[0]
    donor_group_ids = {donor[offset] for offset in
                       struct.unpack_from(f"<{donor[donor_lod]}Q", donor, donor_groups)}
    if visibility_group and visibility_group not in donor_group_ids:
        raise ValueError(f"The DD2 donor does not define visibility group {visibility_group}.")
    group = append(data, struct.pack("<BB6xII", visibility_group, len(parts), len(points), len(faces) // 2) + subs)
    struct.pack_into("<Q", data, lod_table, lod)
    struct.pack_into("<Q", data, lod + 8, groups)
    struct.pack_into("<Q", data, groups, group)
    lo, hi = points.min(axis=0), points.max(axis=0)
    center = (lo + hi) / 2
    radius = np.linalg.norm(points - center, axis=1).max()
    lo_tag, hi_tag = (struct.unpack_from("<I", donor, h["lods"] + offset)[0] for offset in (36, 52))
    struct.pack_into("<4BHBB7fI3fIQ", data, lods, 1, len(parts), 2, donor[h["lods"] + 3],
                     len(parts), 0, 0, *center, radius, *lo, lo_tag, *hi, hi_tag, lod_table)

    mesh_at = append(data, bytes(80))
    streaming_at = append(data, bytes(16))
    elem_at = append(data, entries)
    vert_at = append(data, vertices + faces)
    data.extend(bytes(-len(data) % 16))
    total = len(data) - vert_at
    vertex_size = len(vertices)
    struct.pack_into("<QQQIIHH", data, mesh_at, elem_at, vert_at, 0, total, vertex_size,
                     len(entries) // 8, len(entries) // 8)
    struct.pack_into("<IIiiiII", data, mesh_at + 52, total, total, -vert_at, -vert_at, -vert_at, 0, 0)
    struct.pack_into("<I", data, 8, len(data))
    struct.pack_into("<HH", data, 20, len(offsets), h["flags"] & ~0x88)
    struct.pack_into("<17Q", data, 40, vert_at, lods, 0, 0, 0, 0, mesh_at, 0, 0,
                     bounds_at, bones_at, material_at, rig["bone_index"], 0, names_at, streaming_at, 0)

    checked = mesh_re.read_mesh(data)
    if (checked.material_names != names or read_bind_pose(data)["joints"] != joints
            or len(checked.submeshes) != len(parts)):
        raise ValueError("The equipment mesh failed material or skeleton readback.")
    read_header = mesh_re._read_header(data, 13)
    read_buffer = mesh_re._read_buffer(data, read_header["mesh"], 13)
    palette = struct.unpack_from(f"<{len(used)}H", data, read_header["bones"] + 48)
    _, skin_stride, skin_offset = next(entry for entry in read_buffer["headers"] if entry[0] == 4)
    skin_at = read_buffer["vert_off"] + skin_offset
    if (tuple(used) != palette or skin_stride != required[4]
            or bytes(data[skin_at:skin_at + skin.nbytes]) != skin.tobytes()):
        raise ValueError("The equipment mesh failed skin weight readback.")
    for submesh, part in zip(checked.submeshes, parts):
        if (not np.array_equal(submesh.positions, part.points.astype("<f4"))
                or not np.array_equal(submesh.indices, part.faces)):
            raise ValueError("The equipment mesh failed geometry readback.")
    return bytes(data)


def texture_payload(image, template, srgb):
    encoded = bytearray(tex.from_image(image, template))
    struct.pack_into("<I", encoded, 16, tex.RGBA8_SRGB if srgb else tex.RGBA8)
    if tex.to_image(encoded).tobytes() != image.tobytes():
        raise ValueError("The equipment texture failed pixel readback.")
    return bytes(encoded)


def write_materials(donor, texture_template, parts, names, texture_root, *,
                    texture_size=0, material_profile=""):
    rows = mdf_re.read_mdf(donor)
    if len(parts) > len(rows):
        raise ValueError(f"This DD2 donor has {len(rows)} material slots. The source needs {len(parts)}.")
    data = bytearray(donor)
    files = {}
    cursor = 16
    for row in rows:
        entry, end = mdf_re._read_header(donor, cursor, 51)
        if end - cursor != 108:
            raise ValueError("Expected the DD2 4.2.0.0 MDF 51 layout.")
        if {"BaseDielectricMap", "NormalRoughnessMap", "AlphaTranslucentOcclusionCavityMap"} <= row.textures.keys():
            break
        cursor = end
    else:
        raise ValueError("The DD2 donor lacks the equipment color, normal and cutout bindings.")

    params = {"BaseColor": (1, 1, 1, 1), "Ignore_AlphaMap": (0,), "AlphaTestRef": (0.5,),
              "Metallic": (int(bool(texture_size)),), "Roughness": (1,), "Detail_RoughnessBlend": (0,),
              "Detail_NormalBlend": (0,)}
    for param in row.params:
        values = params.get(param.name)
        if values and len(values) == len(param.values):
            struct.pack_into(f"<{len(values)}f", data, param.offset, *values)

    template = donor[cursor:end]
    stride = 108
    for index, (part, name) in enumerate(zip(parts, names)):
        color_path = f"{texture_root}/{index:02d}_albd.tex"
        mask_path = f"{texture_root}/{index:02d}_atoc.tex"
        normal_path = NORMAL
        if texture_size:
            from viewer_codecs.ffxi_materials import enhanced_atlas

            color, normal, mask = enhanced_atlas(part.image, texture_size, material_profile)
            normal_path = f"{texture_root}/{index:02d}_nrmr.tex"
            files[f"natives/stm/{normal_path}{TEX_SUFFIX}"] = texture_payload(normal, texture_template, False)
        else:
            color = part.image.convert("RGB").convert("RGBA")
            white = Image.new("L", color.size, 255)
            mask = Image.merge("RGBA", (part.image.getchannel("A"), Image.new("L", color.size), white, white))
        files[f"natives/stm/{color_path}{TEX_SUFFIX}"] = texture_payload(color, texture_template, True)
        files[f"natives/stm/{mask_path}{TEX_SUFFIX}"] = texture_payload(mask, texture_template, False)
        paths = {"BaseDielectricMap": color_path, "AlphaTranslucentOcclusionCavityMap": mask_path,
                 "NormalRoughnessMap": normal_path, "MaskMap": BLACK, "DetailMap": WHITE,
                 "EquiipmentVfxMap": BLACK}
        tex_table = bytearray(donor[entry["tex_header"]:entry["tex_header"] + entry["tex_count"] * 32])
        for offset in range(0, len(tex_table), 32):
            kind = mdf_re._offset_wstr(data, entry["tex_header"] + offset)[0]
            if kind in paths:
                string_at = append(data, (paths[kind] + "\0").encode("utf-16le"), 2)
                struct.pack_into("<Q", tex_table, offset + 16, string_at)
        tex_at = append(data, tex_table)
        start = 16 + stride * index
        data[start:start + stride] = template
        encoded = name.encode("utf-16le")
        name_at = append(data, encoded + b"\0\0", 2)
        struct.pack_into("<QI", data, start, name_at, pak.murmur3(encoded))
        flags, = struct.unpack_from("<I", template, 40)
        # XI Tools emits double-sided materials. Use DD2's base two-sided
        # and alpha-test flags for the source geometry and its cutout mask.
        struct.pack_into("<I", data, start + 40, flags | 3)
        struct.pack_into("<Q", data, start + 68, tex_at)
    struct.pack_into("<H", data, 6, len(parts))
    checked = mdf_re.read_mdf(data)
    if [row.name for row in checked] != names or any(
            f"natives/stm/{row.textures['BaseDielectricMap']}{TEX_SUFFIX}" not in files for row in checked):
        raise ValueError("The equipment material failed binding readback.")
    return bytes(data), files
