"""Compare locally decoded Homecoming flight tracks with a DD2 retarget."""

from dataclasses import replace
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.spatial.transform import Rotation

from preview_ffxi import motion_keys
from preview_mesh import Part, packed_mesh, skin_vertices
from preview_motion import ROLES, scene_html, target_pose, world_matrices
from retarget_motion import sample
from viewer_materials import Material, image_uri


FLIGHT_CLIPS = {
    "sequence": ("Full flight sequence", None),
    "takeoff": ("Takeoff", "pre_float"),
    "hover": ("Hover", "float_cycle"),
    "forward_transition": ("Forward launch", "wing_pre_post_forward"),
    "forward": ("Fly forward", "fly_forward"),
    "back": ("Fly backward", "fly_back"),
    "up": ("Ascend", "fly_up"),
    "down": ("Descend", "fly_down"),
    "land": ("Landing", "land"),
}
# Male player sequencer entries from READIES_AIR.INC and MOTION_FLY.INC.
# Each row gives the sequencer rule, decoded action key, source name and inclusive range.
MYSTIC_CLIPS = {
    "hover": ("Idle hover", "FLYREADY", "hover", "MALE/FLOAT2", 1, 0),
    "forward_transition": ("Forward launch", "FLYPRE_LAUNCH", "forward_transition", "MALE/F_LAUNCH", 3, 0),
    "enter_forward": ("Enter forward flight", "FLYPRE", "forward", "MALE/FLY", 1, 25),
    "forward": ("Fly forward", "FLY", "forward", "MALE/FLY", 25, 81),
    "return_idle": ("Return to flight idle", "FLYPOST", "forward", "MALE/FLY", 82, 0),
    "enter_back": ("Enter backward flight", "BACKFLYPRE", "back", "MALE/FLYBACK", 3, 13),
    "back": ("Fly backward", "BACKFLYCYCLE", "back", "MALE/FLYBACK", 14, 63),
    "end_back": ("Return from backward flight", "BACKFLYPOST", "back", "MALE/FLYBACK", 64, 0),
    "up": ("Ascend", "FLYUPCYCLE", "up", "MALE/FLYUP", 36, 93),
}
SOURCE = Path(__file__).resolve().parent / "work/coh-wing-flight/source"
SOURCE_FILES = ("decoded.json", "wing_v_angel_01.png", "wing_v_angel_01_mask.png")
BODY_LABELS = {"male": "Male", "fem": "Female", "huge": "Huge"}
MYSTIC_TRACKS = SOURCE / "characters" / "male_mystic_flight.json"
TRANSITION_TRACKS = SOURCE / "characters" / "flight_transitions.json"
FLIGHT_SEQUENCE = ("takeoff", "hover", "forward_transition", "forward", "down", "land")
LOOP_PREVIEW_TICKS = {"hover": 45, "forward": 45, "down": 30}
BLEND_TICKS = 6
READY_TICKS = 12
FLIGHT_STYLES = {"mystic": "Mystic Flight", "winged": "Angel Wings flight"}
COH_BACK = 48
FACING = np.diag([-1., 1., 1.])
BONES = {
    "Hip": 0, "Spine_0": 1, "Spine_2": 2, "Neck_0": 3, "Head_0": 4,
    "R_Arm_Clavicle": 5, "L_Arm_Clavicle": 6, "R_Arm_Upper": 7, "L_Arm_Upper": 8,
    "R_Arm_Lower": 9, "L_Arm_Lower": 10, "R_Arm_Hand": 11, "L_Arm_Hand": 12,
    "R_Leg_Upper": 23, "L_Leg_Upper": 24, "R_Leg_Lower": 25, "L_Leg_Lower": 26,
    "R_Leg_Ankle": 27, "L_Leg_Ankle": 28, "R_Leg_Toes": 29, "L_Leg_Toes": 30,
}


def available_clips():
    if not all((SOURCE / filename).is_file() for filename in SOURCE_FILES):
        return []
    return [{"key": key, "name": title} for key, (title, _) in FLIGHT_CLIPS.items()
            if key not in {"sequence", "forward_transition", "land"} or TRANSITION_TRACKS.is_file()]


def mystic_actions():
    if not MYSTIC_TRACKS.is_file():
        return {}
    actions = json.loads(MYSTIC_TRACKS.read_text(encoding="utf-8"))
    if TRANSITION_TRACKS.is_file():
        actions.update(json.loads(TRANSITION_TRACKS.read_text(encoding="utf-8")).get("male", {}))
    return actions


def available_mystic_clips():
    actions = mystic_actions()
    if actions.get("hover", {}).get("source") != "MALE/FLOAT2":
        return []
    return [{"key": key, "name": f"{label} · {rule}"}
            for key, (label, rule, action, _, _, _) in MYSTIC_CLIPS.items() if action in actions]


def available_bodies():
    return [{"key": key, "name": label} for key, label in BODY_LABELS.items()
            if (SOURCE / "characters" / f"{key}.json").is_file()]


def available_styles():
    return [{"key": key, "name": label} for key, label in FLIGHT_STYLES.items()
            if key != "mystic" or MYSTIC_TRACKS.is_file()]


def pose(base, action, ticks):
    hierarchy = {int(bone): parent for bone, parent in base["parents"].items()}
    tracks = action["tracks"]
    matrices = np.tile(np.eye(4), (len(ticks), max(hierarchy) + 1, 1, 1))
    for bone in hierarchy:
        rotations, positions = tracks.get(str(bone), base["tracks"].get(str(bone), ([], [])))
        if rotations:
            rotations = np.asarray(rotations)
            times = np.arange(len(rotations), dtype=float)
            # CoH track keys rotate in the opposite direction from our column-vector matrices.
            matrices[:, bone, :3, :3] = Rotation.from_quat(
                sample(times, rotations, ticks, "rotation", "LINEAR")
            ).inv().as_matrix()
        if positions:
            positions = np.asarray(positions)
            times = np.arange(len(positions), dtype=float)
            matrices[:, bone, :3, 3] = sample(times, positions, ticks, "translation", "LINEAR")
    return world_matrices(matrices, hierarchy)


def blend_poses(base, first, second):
    parents = {int(bone): parent for bone, parent in base["parents"].items() if parent is not None}
    children = list(parents)
    ancestors = list(parents.values())
    endpoints = np.stack((first, second))
    endpoints[:, children] = np.linalg.solve(endpoints[:, ancestors], endpoints[:, children])
    quats = Rotation.from_matrix(endpoints[..., :3, :3].reshape(-1, 3, 3)).as_quat()
    start, end = quats.reshape(2, len(first), 4)
    end[np.sum(start * end, axis=1) < 0] *= -1
    weight = np.arange(1, BLEND_TICKS + 1) / (BLEND_TICKS + 1)
    weight = (weight * weight * (3 - 2 * weight))[:, None, None]
    local = np.tile(np.eye(4), (BLEND_TICKS, len(first), 1, 1))
    local[..., :3, 3] = (1 - weight) * endpoints[0, :, :3, 3] + weight * endpoints[1, :, :3, 3]
    blend = (1 - weight) * start + weight * end
    local[..., :3, :3] = Rotation.from_quat(blend.reshape(-1, 4)).as_matrix().reshape(BLEND_TICKS, -1, 3, 3)
    return world_matrices(local, parents)


def flight_poses(key, body_type, style, character, animations):
    body_rig = character["anim"]["rest"]
    body_actions = character["anim"]
    if style == "mystic" and body_type == "male":
        body_actions = json.loads(MYSTIC_TRACKS.read_text(encoding="utf-8"))
    if key in {"sequence", "forward_transition", "land"}:
        transitions = json.loads(TRANSITION_TRACKS.read_text(encoding="utf-8"))
        body_actions = {**body_actions, **transitions[body_type]}
        if style == "winged" and body_type == "male":
            body_actions["forward_transition"] = animations["wing_pre_post_forward"]
    wing_rig = animations["fx_skel_wings_flap"]
    sequence = key == "sequence"
    body_samples, wing_samples, stages = [], [], []
    def append_stage(label, body, wings):
        start = stages[-1]["end"] + 1 if stages else 0
        body_samples.append(body)
        wing_samples.append(wings)
        stages.append({"name": label, "start": start, "end": start + len(body) - 1})

    ready_body = pose(body_rig, body_actions["takeoff"], [1])[0] if sequence else None
    ready_wings = pose(wing_rig, wing_rig, [1])[0] if sequence else None
    if sequence:
        append_stage("Ready", np.repeat(ready_body[None], READY_TICKS, axis=0),
                     np.repeat(ready_wings[None], READY_TICKS, axis=0))
    for phase in FLIGHT_SEQUENCE if sequence else (key,):
        label, wing_name = ("Translocation", "float_cycle") if phase == "translocation" else FLIGHT_CLIPS[phase]
        action = body_actions[phase]
        wing_action = animations[f"fx_{wing_name}"]
        end = action["last"]
        if sequence:
            end = min(end, LOOP_PREVIEW_TICKS.get(phase, end))
        # The first source key is a bind sample. Playback begins at the first animated key.
        ticks = np.arange(1, end + 1)
        wing_ticks = ticks
        if style == "mystic" or body_type != "male" or phase in {"forward_transition", "land"}:
            wing_ticks = 1 + (ticks - 1) * (wing_action["last"] - 1) / max(1, action["last"] - 1)
        body_pose = pose(body_rig, action, ticks)
        wing_pose = pose(wing_rig, wing_action, np.minimum(wing_ticks, wing_action["last"]))
        if body_samples:
            append_stage(f"Into {label.lower()}",
                         blend_poses(body_rig, body_samples[-1][-1], body_pose[0]),
                         blend_poses(wing_rig, wing_samples[-1][-1], wing_pose[0]))
        append_stage(label, body_pose, wing_pose)
    if sequence:
        append_stage("Recovery", blend_poses(body_rig, body_samples[-1][-1], ready_body),
                     blend_poses(wing_rig, wing_samples[-1][-1], ready_wings))
        append_stage("Ready", np.repeat(ready_body[None], READY_TICKS, axis=0),
                     np.repeat(ready_wings[None], READY_TICKS, axis=0))
    return np.concatenate(body_samples), np.concatenate(wing_samples), stages


def native_parts(geometries, rest, frames, scale):
    transforms = frames @ np.linalg.inv(rest)
    parts, materials = [], {}
    for geometry in geometries:
        weights = np.asarray(geometry["weights"])
        points = np.asarray(geometry["vertices"]) + rest[geometry["root"], :3, 3]
        vertices = skin_vertices(points, np.asarray(geometry["bones"]),
                                 np.column_stack((weights, 1 - weights)), transforms)
        positions = vertices @ FACING.T * scale
        faces = np.asarray(geometry["faces"])[:, ::-1]
        uv = np.asarray(geometry["uv"])
        for start, count, texture in geometry["materials"]:
            if texture not in materials:
                path = SOURCE / "characters" / f"{texture}.png"
                if "tights" in texture:
                    tint = (.10, .20, .34)
                elif texture in {"boot_smooth_01", "glove_smooth_01"}:
                    tint = (.12, .16, .22)
                else:
                    tint = (1, 1, 1)
                with Image.open(path) as image:
                    materials[texture] = Material(image=image_uri(image.convert("RGB")),
                                                  base=tint, metallic=0, roughness=.85)
            parts.append(Part(positions, faces[start:start + count].ravel(), uv,
                              material=geometry["name"], appearance=materials[texture]))
    return parts


def attach_wings(parts, anchor, rotation, scale):
    return [replace(part, vertices=(part.vertices @ FACING.T * scale) @ rotation.transpose(0, 2, 1)
                    + anchor[:, None, :]) for part in parts]


def frame_view(view, body_parts, wing_parts):
    parts = [*body_parts, *wing_parts]
    if wing_parts:
        wings = np.concatenate([part.vertices for part in wing_parts], axis=1)
        view["span"] = max(2.55, float(np.max(np.ptp(wings[:, :, [0, 2]], axis=1))) + .3)
    else:
        view["span"] = 2.55
    height = max(float(np.max(np.abs(part.vertices[:, :, 1] - .91))) for part in parts)
    view["height"] = max(2.18, 2 * height + .35)
    view["mesh"] = packed_mesh(parts)


def limb_alignment(joints, body_rest):
    """Match anatomical axes despite the different CoH and DD2 bind poses."""
    source = body_rest[..., :3, 3] @ FACING.T
    target = {joint["name"]: np.asarray(joint["world_matrix"]).reshape(4, 4).T for joint in joints}
    aligned = {}

    def frame(forward, lateral):
        forward = forward / np.linalg.norm(forward)
        normal = np.cross(forward, lateral)
        normal /= np.linalg.norm(normal)
        return np.column_stack((forward, np.cross(normal, forward), normal))

    def align(name, source_forward, source_side, target_forward, target_side):
        source_frame = frame(source_forward, source_side)
        target_frame = frame(target_forward, target_side)
        bind_rotation = Rotation.from_matrix(target[name][:3, :3]).as_matrix()
        aligned[name] = source_frame @ target_frame.T @ bind_rotation

    for side, finger, thumb in (("R", 15, 21), ("L", 16, 22)):
        hand = f"{side}_Arm_Hand"
        palm = target[hand][:3, 3]
        origin = source[BONES[hand]]
        source_thumb = source[thumb] - origin
        target_thumb = target[f"{side}_Hand_ThumbF_1"][:3, 3] - palm
        align(hand, source[finger] - origin, source_thumb,
              target[f"{side}_Hand_MiddleF_1"][:3, 3] - palm, target_thumb)
        forearm = f"{side}_Arm_Lower"
        align(forearm, origin - source[BONES[forearm]], source_thumb,
              palm - target[forearm][:3, 3], target_thumb)

        names = [f"{side}_Leg_{joint}" for joint in ("Upper", "Lower", "Ankle", "Toes")]
        src_leg = np.diff([source[BONES[name]] for name in names], axis=0)
        dst_leg = np.diff([target[name][:3, 3] for name in names], axis=0)
        src_hinge = np.cross(src_leg[0], src_leg[1])
        dst_hinge = np.cross(dst_leg[0], dst_leg[1])
        for name, before, after in zip(names[:3], src_leg, dst_leg, strict=True):
            align(name, before, src_hinge, after, dst_hinge)
        align(names[-1], src_leg[-1], src_hinge, dst_leg[-1], dst_hinge)
    return aligned


def fit_neck_tracks(joints, motion, source_rest, source_motion=None):
    """Match the neck span and limit forward craning without pitching the head down."""
    names = ("Spine_2", "Neck_0", "Neck_1", "Head_0")
    bind = {row["name"]: row for row in joints}
    target_points = [bind[name]["world_matrix"][12:15] for name in names]
    lengths = np.linalg.norm(np.diff(target_points, axis=0), axis=1)
    source_points = source_rest[[BONES[name] for name in ("Spine_2", "Neck_0", "Head_0")], :3, 3]
    source_length = np.linalg.norm(np.diff(source_points, axis=0), axis=1).sum()
    scale = bind["Hip"]["world_matrix"][13] / source_rest[BONES["Hip"], 1, 3]
    ratio = np.clip((source_length * scale - lengths[0]) / lengths[1:].sum(), .58, 1)
    if source_motion is not None:
        # Keep clearance between the jaw and shoulders while preserving the source neck gesture.
        ratio = max(ratio, .78)
    tracks = {track["joint"]: track for track in motion["tracks"]}
    for name in names[2:]:
        if name not in tracks:
            track = {"joint": name}
            motion["tracks"].append(track)
            tracks[name] = track
        offset = np.asarray(bind[name]["local_matrix"][12:15]) * ratio
        tracks[name]["translation"] = np.tile(offset, (len(motion["frames"]), 1)).tolist()
    posed, indices = target_pose(joints, motion)
    neck, neck_tip, head = (posed[:, indices[name]] for name in names[1:])
    spine = posed[:, indices["Spine_2"]]
    spine_axis = neck[:, :3, 3] - spine[:, :3, 3]
    neck_axis = head[:, :3, 3] - neck[:, :3, 3]
    spine_axis /= np.linalg.norm(spine_axis, axis=1, keepdims=True)
    neck_axis /= np.linalg.norm(neck_axis, axis=1, keepdims=True)
    if source_motion is None:
        goal = .88 * spine_axis + .12 * neck_axis
    else:
        goal = (source_motion[:, BONES["Head_0"], :3, 3] -
                source_motion[:, BONES["Neck_0"], :3, 3]) @ FACING.T
        goal /= np.linalg.norm(goal, axis=1, keepdims=True)
        # The two rigs have different shoulders. Limit extreme neck bends on the DD2 rig.
        turns = Rotation.from_matrix([
            Rotation.align_vectors([end], [start])[0].as_matrix()
            for start, end in zip(spine_axis, goal, strict=True)
        ]).as_rotvec()
        angle = np.linalg.norm(turns, axis=1, keepdims=True)
        bounded = turns * np.minimum(1, np.deg2rad(40) / np.maximum(angle, 1e-8))
        goal = Rotation.from_rotvec(bounded).apply(spine_axis)
    swivel = np.stack([Rotation.align_vectors([end], [start])[0].as_matrix()
                       for start, end in zip(neck_axis, goal, strict=True)])
    neck_world = swivel @ neck[:, :3, :3]
    tip_world = swivel @ neck_tip[:, :3, :3]
    for name, relative in (("Neck_0", spine[:, :3, :3].transpose(0, 2, 1) @ neck_world),
                           ("Head_0", tip_world.transpose(0, 2, 1) @ head[:, :3, :3])):
        tracks[name]["rotation"] = Rotation.from_matrix(relative).as_quat().tolist()


def leg_width_goals(target, indexes, source, scale):
    """Compensate for the different hip widths without scaling either leg."""
    target = target[..., :3, 3]
    source = source[..., :3, 3] @ FACING.T
    hip_names = ("R_Leg_Upper", "L_Leg_Upper")
    ankle_names = ("R_Leg_Ankle", "L_Leg_Ankle")

    def separation(positions, names, lookup):
        right, left = (lookup[name] for name in names)
        return positions[:, left] - positions[:, right]

    def lateral(positions, lookup):
        hips = separation(positions, hip_names, lookup)
        hips[:, 1] = 0
        return hips / np.maximum(np.linalg.norm(hips, axis=1, keepdims=True), 1e-8)

    direction = lateral(target, indexes)
    target_width = np.sum(direction * separation(target, ankle_names, indexes), axis=1)
    source_width = np.sum(lateral(source, BONES) * separation(source, ankle_names, BONES), axis=1) * scale
    excess = np.maximum(np.abs(target_width) - np.abs(source_width), 0) * np.sign(target_width)
    shift = direction * excess[:, None] * .5
    root = target[:, indexes["root"]]
    return {name.replace("_Leg_", "_"): (target[:, indexes[name]] - root + sign * shift, None)
            for name, sign in zip(ankle_names, (1, -1), strict=True)}


def relaxed_finger_tracks(joints, motion, source, source_rest, source_rig):
    bind = {row["name"]: row for row in joints}
    centres = {name: np.asarray(row["world_matrix"][12:15]) for name, row in bind.items()}

    def source_curl(bone):
        parent = source_rig["parents"][str(bone)]
        rest = source_rest[parent, :3, :3].T @ source_rest[bone, :3, :3]
        local = source[:, parent, :3, :3].transpose(0, 2, 1) @ source[:, bone, :3, :3]
        return Rotation.from_matrix(local @ rest.T).magnitude()

    for side, finger, outer, thumb in (("R", 15, 13, 21), ("L", 16, 14, 22)):
        names = {digit: [f"{side}_Hand_{digit}F_{segment}" for segment in (1, 2, 3)]
                 for digit in ("Index", "Middle", "Ring", "Pinky", "Thumb")}
        palm = centres[f"{side}_Arm_Hand"]
        forward = centres[names["Middle"][0]] - palm
        forward /= np.linalg.norm(forward)
        lateral = centres[names["Index"][0]] - centres[names["Pinky"][0]]
        normal = np.cross(forward, lateral)
        normal /= np.linalg.norm(normal)
        lateral = np.cross(normal, forward)
        middle = centres[names["Middle"][1]] - centres[names["Middle"][0]]
        middle_yaw = np.arctan2(middle @ lateral, middle @ forward)
        flex_axis = lateral * -np.sign(middle @ normal)
        def grip(angle):
            amount = np.clip((np.rad2deg(angle) - 22) / 43, 0, 1)
            return amount * amount * (3 - 2 * amount)

        inner_grip, outer_grip = grip(source_curl(finger)), grip(source_curl(outer))
        curls = {"Index": inner_grip, "Middle": inner_grip, "Ring": outer_grip, "Pinky": outer_grip,
                 "Thumb": .65 * inner_grip + .35 * grip(source_curl(thumb))}
        for digit, (knuckle, middle_joint, tip) in names.items():
            axis = centres[middle_joint] - centres[knuckle]
            yaw = np.arctan2(axis @ lateral, axis @ forward)
            splay = (middle_yaw - yaw) * (.16 if digit == "Thumb" else .62)
            strength = curls[digit]
            for joint, curl, spread in ((knuckle, 5 + 48 * strength, splay),
                                        (middle_joint, 8 + 54 * strength, 0.0),
                                        (tip, 3 + 24 * strength, 0.0)):
                if digit == "Thumb":
                    curl *= .35
                bone = bind[joint]
                world = Rotation.from_matrix(np.asarray(bone["world_matrix"]).reshape(4, 4).T[:3, :3])
                local = Rotation.from_matrix(np.asarray(bone["local_matrix"]).reshape(4, 4).T[:3, :3])
                roll = Rotation.from_rotvec(np.deg2rad(curl)[:, None] * world.inv().apply(flex_axis))
                close = Rotation.from_rotvec(world.inv().apply(normal) * spread)
                motion["tracks"].append({"joint": joint, "rotation": (local * close * roll).as_quat().tolist()})


def wing_mount(library, body, chest_origin, source_rest, scale, contact_points):
    """Seat the feather roots just inside the DD2 upper-back surface."""
    height = (source_rest[COH_BACK, 1, 3] - source_rest[BONES["Spine_2"], 1, 3]) * scale
    skin = library.reader.read_mesh(body.read_bytes(), 260421070)
    vertices = np.concatenate([part.positions for part in skin.submeshes if part.name == "body_mat"])
    vertices = vertices - chest_origin
    band = (np.abs(vertices[:, 0]) < .13) & (np.abs(vertices[:, 1] - height) < .03) & (vertices[:, 2] < 0)
    back = np.percentile(vertices[band, 2], 20)
    contact_depth = np.percentile(np.concatenate(contact_points)[:, 2], 75) * scale
    return np.array([0, height, back - contact_depth + .018])


def flight_scene(library, key, body_type="male", style="winged", wings=True):
    if style not in FLIGHT_STYLES or (style == "mystic" and not MYSTIC_TRACKS.is_file()):
        raise ValueError("That Homecoming flight style is unavailable.")
    translocation = key == "translocation" and style == "mystic" and body_type == "male"
    mystic = MYSTIC_CLIPS.get(key) if style == "mystic" and body_type == "male" else None
    actions = mystic_actions() if mystic else {}
    if mystic and (actions.get("hover", {}).get("source") != "MALE/FLOAT2" or mystic[2] not in actions):
        raise ValueError("That Mystic Flight animation has not been imported.")
    if key not in FLIGHT_CLIPS and not translocation and not mystic:
        raise ValueError("Unknown City of Heroes flight clip.")
    clips = available_clips()
    if not clips:
        raise ValueError("The local City of Heroes Angel Wings import is unavailable.")
    if not translocation and not mystic and not any(clip["key"] == key for clip in clips):
        raise ValueError("That Homecoming flight transition has not been imported.")
    title = mystic[0] if mystic else "Translocation" if translocation else FLIGHT_CLIPS[key][0]
    data = json.loads((SOURCE / "decoded.json").read_text(encoding="utf-8"))
    animations = data["anim"]
    if body_type not in BODY_LABELS:
        raise ValueError("Unknown City of Heroes body type.")
    character_file = SOURCE / "characters" / f"{body_type}.json"
    if not character_file.is_file():
        raise ValueError("That Homecoming body has not been imported.")
    character = json.loads(character_file.read_text(encoding="utf-8"))
    body_rig = character["anim"]["rest"]
    wing_rig = animations["fx_skel_wings_flap"]
    body_rest = pose(body_rig, body_rig, [0])[0]
    if mystic:
        _, rule, action_key, source_name, first, last = mystic
        action = actions[action_key]
        body_motion = pose(body_rig, action, np.arange(first, (last or action["last"]) + 1))
        stages, wings = [], False
    else:
        body_motion, wing_motion, stages = flight_poses(key, body_type, style, character, animations)
        if wings:
            wing_rest = pose(wing_rig, wing_rig, [0])[0]
            wing_transforms = wing_motion @ np.linalg.inv(wing_rest)

    joints, body, head = library.base_model("female" if body_type == "fem" else "male")
    motion = motion_keys(joints, body_rest, body_motion, bones=BONES, facing=FACING, label=title,
                         alignment=limb_alignment(joints, body_rest))
    fit_neck_tracks(joints, motion, body_rest, body_motion if mystic else None)
    relaxed_finger_tracks(joints, motion, body_motion, body_rest, body_rig)
    target, indexes = target_pose(joints, motion)
    hip_bind = joints[indexes["Hip"]]["world_matrix"]
    scale = hip_bind[13] / body_rest[0, 1, 3]
    goals = leg_width_goals(target, indexes, body_motion, scale)
    view, parts, _ = library.dd2_preview(lambda _: "", [], joints, body, head, [(motion, goals)],
                                        "DD2 · Angel Wings" if wings else "DD2 retarget")
    skin = next((part.appearance for part in parts if part.material == "body_mat"), None)
    if skin:
        parts = [replace(part, appearance=skin) if part.material == "head_mat" and not part.appearance.image
                 else part for part in parts]
    view.pop("between_palms", None)
    view.pop("equipment", None)
    chest = target[:, indexes["Spine_2"]]
    # Translate the independently animated wing root onto the upper back.
    chest_bind = np.asarray(joints[indexes["Spine_2"]]["world_matrix"]).reshape(4, 4).T
    chest_rotation = chest[:, :3, :3] @ np.linalg.inv(chest_bind[:3, :3])
    with (Image.open(SOURCE / "wing_v_angel_01.png") as diffuse,
          Image.open(SOURCE / "wing_v_angel_01_mask.png") as mask):
        image = diffuse.convert("RGBA")
        image.putalpha(mask.getchannel("A"))
        material = Material(image=image_uri(image, preserve_alpha=True), metallic=0, roughness=.85)
    wing_parts, contacts = [], []
    for geometry in data["geo"] if wings else ():
        weights = np.asarray(geometry["weights"])
        bind_positions = np.asarray(geometry["vertices"]) + wing_rest[geometry["root"], :3, 3]
        skin_joints = np.asarray(geometry["bones"])
        weights = np.column_stack((weights, 1 - weights))
        vertices = skin_vertices(bind_positions, skin_joints, weights, wing_transforms)
        rooted = np.sum(weights * (skin_joints == 0), axis=1) > .65
        contacts.append(bind_positions[rooted])
        uv = np.asarray(geometry["uv"])
        wing_parts.append(Part(vertices, np.asarray(geometry["faces"])[:, ::-1].ravel(), uv,
                               material="Angel Wings", appearance=material))
    mounted = []
    if wing_parts:
        offset = wing_mount(library, body, chest_bind[:3, 3], body_rest, scale, contacts)
        anchor = chest[:, :3, 3] + chest_rotation @ offset
        mounted = attach_wings(wing_parts, anchor, chest_rotation, scale)
    frame_view(view, parts, mounted)

    native_scale = .9667 / body_rest[0, 1, 3]
    native_geometry = native_parts(character["geo"], body_rest, body_motion, native_scale)
    back = body_motion[:, COH_BACK]
    native_rotation = FACING @ back[:, :3, :3] @ np.linalg.inv(body_rest[COH_BACK, :3, :3]) @ FACING
    native_anchor = back[:, :3, 3] @ FACING.T * native_scale
    native_wings = attach_wings(wing_parts, native_anchor, native_rotation, native_scale)
    roles = {**BONES, "R_PropA": 42}
    source_joints = body_motion[..., :3, 3][:, [roles[role] for role in ROLES]]
    source_view = {"label": f"Homecoming · {BODY_LABELS[body_type]}",
                   "root": [[0, 0, 0]] * len(body_motion),
                   "positions": (source_joints @ FACING.T * native_scale).tolist()}
    frame_view(source_view, native_geometry, native_wings)
    height = max(source_view["height"], view["height"])
    span = max(source_view["span"], view["span"])
    for panel in (source_view, view):
        panel["height"], panel["span"] = height, span
    note = ""
    if mystic:
        note = f"Homecoming {rule} · {source_name}"
    elif style == "mystic":
        note = "Homecoming Translocation cast" if translocation else "Homecoming standard flight locomotion"
        if wings:
            note += " · Angel Wings preview overlay"
    return scene_html(title, 30, motion["frames"], [source_view, view],
                      heading=f"{FLIGHT_STYLES[style]} · {title}", note=note,
                      stages=stages if key == "sequence" else None)
