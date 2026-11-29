"""Render selected Bless ActorX samples with the existing offline scene renderer."""
from collections import defaultdict
import struct

import numpy as np
from scipy.spatial.transform import Rotation

from preview_mesh import Part, packed_mesh, skin_vertices
from preview_motion import CHAINS, ROLES, target_pose, world_matrices
from preview_ffxi import motion_keys
from viewer_materials import Material

DISPLAY = np.array([[0, 1, 0], [0, 0, 1], [1, 0, 0]])
AX_HEADER = struct.Struct("<20sIII")
BONE = struct.Struct("<64s3i11f")
KEY = np.dtype([("position", "<f4", (3,)), ("quaternion", "<f4", (4,)), ("time", "<f4")])
WEDGE = np.dtype([("point", "<u4"), ("uv", "<f4", (2,)), ("material", "u1"), ("padding", "u1", (3,))])
FACE = np.dtype([("wedges", "<u2", (3,)), ("material", "u1"), ("aux", "u1"), ("smoothing", "<u4")])


def name(raw):
    return raw.partition(b"\0")[0].decode("ascii", "replace")


def chunks(path):
    data = memoryview(path.read_bytes())
    sections = {}
    pos = 0
    while pos < len(data):
        raw, _, size, count = AX_HEADER.unpack_from(data, pos)
        pos += AX_HEADER.size
        end = pos + size * count
        key = name(raw)
        if end > len(data) or key in sections:
            raise ValueError(f"Invalid {key} block in {path.name}")
        sections[key] = size, count, data[pos:end]
        pos = end
    return sections


def array(sections, tag, dtype):
    size, count, raw = sections[tag]
    if size != dtype.itemsize:
        raise ValueError(f"Unexpected {tag} entry size {size}")
    return np.frombuffer(raw, dtype, count)


def sequences(section):
    size, count, raw = section
    if size != 168:
        raise ValueError("Unexpected ActorX animation info size")
    for pos in range(0, size * count, size):
        fields = struct.unpack_from("<4i3f3i", raw, pos + 128)
        yield {"clip": name(bytes(raw[pos:pos + 64])), "bones": fields[0],
               "fps": fields[6], "first": fields[8], "frames": fields[9]}


def local_matrices(positions, quats):
    matrices = np.tile(np.eye(4), positions.shape[:-1] + (1, 1))
    matrices[..., :3, 3] = positions
    expected = quats.shape[:-1]
    rotations = Rotation.from_quat(quats.reshape(-1, 4)).as_matrix()
    matrices[..., :3, :3] = rotations.reshape(expected + (3, 3)).swapaxes(-1, -2)
    return matrices


def mesh_view(mesh_path, anim_path, clip, title, *, additive=False, base_clip=None):
    mesh, animation = chunks(mesh_path), chunks(anim_path)
    bones = list(BONE.iter_unpack(mesh["REFSKELT"][2]))
    anim_bones = {name(row[0]).casefold(): i for i, row in enumerate(BONE.iter_unpack(animation["BONENAMES"][2]))}
    parents = {index: row[3] for index, row in enumerate(bones) if index}
    if any(parent < 0 or parent >= bone for bone, parent in parents.items()):
        raise ValueError("ActorX sample must use a parent-first skeleton")
    bone_names = [name(row[0]) for row in bones]
    clip_info = clip_data(animation, clip)
    frames = clip_info["frames"]
    anim_keys = array(animation, "ANIMKEYS", KEY)
    first = clip_info["first"] * clip_info["bones"]
    keys = anim_keys[first:first + frames * clip_info["bones"]].reshape(frames, -1)
    base_keys = None
    if additive and base_clip:
        try:
            base_info = clip_data(animation, base_clip)
            start = base_info["first"] * base_info["bones"]
            base_keys = anim_keys[start:start + base_info["bones"]]
        except ValueError:
            base_keys = None
    rest_position = np.asarray([row[8:11] for row in bones])
    rest_quats = np.asarray([row[4:8] for row in bones])
    rest_quats[0, :3] *= -1
    rest = local_matrices(rest_position, rest_quats)
    positions = np.tile(rest_position, (frames, 1, 1))
    quats = np.tile(rest_quats, (frames, 1, 1))
    config_path = anim_path.with_suffix(".config")
    rotation_only = False
    use_translation = set()
    force_mesh = set()
    if config_path.is_file():
        section = ""
        for line in config_path.read_text(encoding="ascii", errors="replace").splitlines():
            line = line.strip().casefold()
            if line.startswith("["):
                section = line
            elif line == "banimrotationonly=1":
                rotation_only = True
            elif section == "[usetranslationbonenames]" and line:
                use_translation.add(line)
            elif section == "[forcemeshtranslationbonenames]" and line:
                force_mesh.add(line)
    mapped = set()
    for index, bone in enumerate(bone_names):
        src = anim_bones.get(bone.casefold())
        if src is None:
            continue
        mapped.add(bone.casefold())
        key = bone.casefold()
        translations = (not rotation_only or index == 0 or key in use_translation) and key not in force_mesh
        source_quats = keys["quaternion"][:, src].copy()
        if index == 0:
            source_quats[:, :3] *= -1
        if additive:
            base_quat = rest_quats[index].copy()
            if base_keys is not None:
                base_quat = base_keys["quaternion"][src].copy()
                if index == 0:
                    base_quat[:3] *= -1
                if translations:
                    positions[:, index] = base_keys["position"][src]
            if translations:
                positions[:, index] += keys["position"][:, src]
            # ActorX stores matrices in transposed form. Compose local delta after converting.
            quats[:, index] = (Rotation.from_quat(base_quat) * Rotation.from_quat(source_quats)).as_quat()
        else:
            if translations:
                positions[:, index] = keys["position"][:, src]
            quats[:, index] = source_quats
    if not mapped:
        raise ValueError("Mesh and animation have no matching bones")
    world = world_matrices(local_matrices(positions, quats), parents)
    bind = world_matrices(rest[None], parents)[0]
    points = array(mesh, "PNTS0000", np.dtype([("position", "<f4", (3,))]))["position"]
    wedges = array(mesh, "VTXW0000", WEDGE)
    faces = array(mesh, "FACE0000", FACE)
    influences = defaultdict(list)
    for weight, point, joint in struct.iter_unpack("<fii", mesh["RAWWEIGHTS"][2]):
        influences[point].append((joint, weight))
    width = max(map(len, influences.values()))
    ids = np.zeros((len(points), width), dtype=np.int32)
    weights = np.zeros_like(ids, dtype=float)
    for point, values in influences.items():
        for index, (joint, weight) in enumerate(values):
            ids[point, index], weights[point, index] = joint, weight
    display = DISPLAY * (1.78 / np.ptp(points[:, 2]))
    vertices = skin_vertices(points, ids, weights, world @ np.linalg.inv(bind)) @ display.T
    bind_points = points @ display.T
    origin = np.array([0., np.min(bind_points[:, 1]), 0.])
    vertices -= origin
    if np.max(np.ptp(vertices, axis=1)) > 3.5:
        raise ValueError("Animation stretches the reference mesh beyond its expected dimensions")
    if not np.isfinite(vertices).all():
        raise ValueError("Unexpected non-finite animation vertices")
    parts = []
    shades = [(.44, .48, .53), (.36, .4, .46), (.59, .62, .65), (.28, .31, .35)]
    for material in np.unique(faces["material"]):
        rendered_faces = faces["wedges"][faces["material"] == material]
        used, triangles = np.unique(rendered_faces.ravel(), return_inverse=True)
        parts.append(Part(vertices[:, wedges["point"][used]], triangles, wedges["uv"][used],
                          appearance=Material(base=shades[material % len(shades)], metallic=0, roughness=.8)))
    root = world[:, 0, :3, 3] @ display.T
    root -= root[0].copy()
    view = {"label": title, "mesh": packed_mesh(parts), "root": root.round(5).tolist(),
            "positions": (world[..., :3, 3] @ display.T - origin).round(5).tolist(),
            "chains": [["Joint", [parent, joint]] for joint, parent in parents.items()]}
    return view, clip_info, bind, world, bone_names, mapped, origin @ DISPLAY / display[1, 2], base_keys is not None


def clip_data(animation, clip):
    matches = [row for row in sequences(animation["ANIMINFO"])
               if row["clip"].casefold() == clip.casefold()]
    if len(matches) != 1:
        raise ValueError(f"Expected one exported sequence for {clip}, found {len(matches)}")
    result = matches[0]
    if min(result["frames"], result["bones"]) < 1 or not np.isfinite(result["fps"]) or result["fps"] <= 0:
        raise ValueError(f"Invalid ActorX timing for {clip}")
    return result

BIPED = {"Hip": "Pelvis", "Spine_0": "Spine", "Spine_1": "Spine1", "Spine_2": "Spine2",
         "Neck_0": "Neck", "Head_0": "Head"}
for side in ("L", "R"):
    for target, source in (("Arm_Clavicle", "Clavicle"), ("Arm_Upper", "UpperArm"),
                           ("Arm_Lower", "Forearm"), ("Arm_Hand", "Hand"),
                           ("Leg_Upper", "Thigh"), ("Leg_Lower", "Calf"), ("Leg_Ankle", "Foot"),
                           ("Leg_Toes", "Toe0")):
        BIPED[f"{side}_{target}"] = f"{side}-{source}"
    for digit, finger in enumerate(("Thumb", "Index", "Middle", "Ring", "Pinky")):
        for segment in range(1, 4):
            suffix = str(digit) + (str(segment - 1) if segment > 1 else "")
            BIPED[f"{side}_Hand_{finger}F_{segment}"] = f"{side}-Finger{suffix}"


def fit_neck(joints, motion, source_rest, source_world, bones):
    """Fit the two-link DD2 neck to the source gesture while retaining head orientation."""
    names = ("Spine_2", "Neck_0", "Neck_1", "Head_0")
    bind = {joint["name"]: joint for joint in joints}
    if any(name not in bind for name in names):
        return
    if any(bind[child]["parent"] != bind[parent]["id"] for parent, child in zip(names, names[1:])):
        return

    points = [bind[name]["world_matrix"][12:15] for name in names]
    lengths = np.linalg.norm(np.diff(points, axis=0), axis=1)
    source_neck, source_head = (bones[name] for name in names[1::2])
    source_length = np.linalg.norm(source_rest[source_head, :3, 3] - source_rest[source_neck, :3, 3])
    scale = bind["Hip"]["world_matrix"][13] / source_rest[bones["Hip"], 1, 3]
    ratio = np.clip(source_length * scale / lengths[1:].sum(), .78, 1.0)

    tracks = {track["joint"]: track for track in motion["tracks"]}
    for name in names[2:]:
        if name not in tracks:
            tracks[name] = {"joint": name}
            motion["tracks"].append(tracks[name])
        offset = np.asarray(bind[name]["local_matrix"][12:15]) * ratio
        tracks[name]["translation"] = np.tile(offset, (len(motion["frames"]), 1)).tolist()

    world, indices = target_pose(joints, motion)
    spine, neck, tip, head = (world[:, indices[name]] for name in names)
    spine_axis = neck[:, :3, 3] - spine[:, :3, 3]
    current_axis = head[:, :3, 3] - neck[:, :3, 3]
    source_axis = source_world[:, source_head, :3, 3] - source_world[:, source_neck, :3, 3]

    def unit(vectors, fallback):
        lengths = np.linalg.norm(vectors, axis=1, keepdims=True)
        return np.divide(vectors, lengths, out=fallback.copy(), where=lengths > 1e-8)

    spine_axis = unit(spine_axis, np.broadcast_to([0., 1., 0.], spine_axis.shape))
    current_axis = unit(current_axis, spine_axis)
    source_axis = unit(source_axis, spine_axis)
    turns = np.stack([Rotation.align_vectors([end], [start])[0].as_rotvec()
                      for start, end in zip(spine_axis, source_axis)])
    angles = np.linalg.norm(turns, axis=1, keepdims=True)
    goal = Rotation.from_rotvec(turns * np.minimum(1, np.deg2rad(24) / np.maximum(angles, 1e-8))).apply(spine_axis)
    swing = np.stack([Rotation.align_vectors([end], [start])[0].as_matrix()
                      for start, end in zip(current_axis, goal)])
    for name, parent, desired in (
        ("Neck_0", spine[:, :3, :3], swing @ neck[:, :3, :3]),
        ("Head_0", swing @ tip[:, :3, :3], head[:, :3, :3]),
    ):
        rotation = Rotation.from_matrix(parent.transpose(0, 2, 1) @ desired).as_quat()
        for frame in range(1, len(rotation)):
            if rotation[frame] @ rotation[frame - 1] < 0:
                rotation[frame] *= -1
        tracks[name]["rotation"] = rotation.tolist()


def target_motion(joints, title, info, bind, world, names, mapped, floor):
    target_names = {joint["name"] for joint in joints}
    source_names = {name.casefold(): i for i, name in enumerate(names)}
    bones = {role: source_names[name] for role, suffix in BIPED.items()
             if role in target_names and (name := f"bip01-{suffix}".casefold()) in source_names}
    required = ("Hip", "Spine_2", "Neck_0", "Head_0", "L_Arm_Upper", "R_Arm_Upper", "L_Leg_Upper", "R_Leg_Upper")
    if not all(role in bones and names[bones[role]].casefold() in mapped for role in required):
        return None, None
    # ActorX and DD2 use different distance units. Use the standing hip height above the soles.
    hip = bones["Hip"]
    corrected_bind, corrected_world = bind.copy(), world.copy()
    for matrix in (corrected_bind, corrected_world):
        matrix[..., :3, 3] = (matrix[..., :3, 3] - floor) @ DISPLAY.T
        matrix[..., :3, :3] = DISPLAY @ matrix[..., :3, :3] @ DISPLAY.T
    source_hip = corrected_bind[hip, 1, 3]
    if source_hip <= 1e-6:
        raise ValueError("Source hip position is not above the reference floor")
    motion = motion_keys(joints, corrected_bind, corrected_world, bones=bones, facing=np.eye(3), label=title)
    fit_neck(joints, motion, corrected_bind, corrected_world, bones)
    motion["fps"] = info["fps"]
    target_hip = next(joint["world_matrix"][13] for joint in joints if joint["name"] == "Hip")
    root = (world[:, 0, :3, 3] - world[0, 0, :3, 3]) @ DISPLAY.T * (target_hip / source_hip)
    return motion, root


def target_view(library, gender, title, info, bind, world, names, mapped, floor):
    joints, _, _ = library.base_model(gender)
    motion, root = target_motion(joints, title, info, bind, world, names, mapped, floor)
    if motion is None:
        return library.dd2_reference(gender), False
    view = library.dd2_model_view(gender, motion, f"DD2 retarget · {gender.title()}")
    view["root"] = root.round(5).tolist()
    view["chains"] = [[name, [ROLES.index(role) for role in chain]] for name, chain in CHAINS]
    return view, True
