"""Build the local FFXI Hume Male Fast Blade retarget proof."""

import argparse
import json
from pathlib import Path
from types import SimpleNamespace

import numpy as np
from PIL import Image
from scipy.spatial.transform import Rotation

from preview_mesh import packed_mesh, source_mesh
from preview_motion import CHAINS, ROLES, scene_html, source_pose
from retarget_motion import accessor
from viewer_materials import Material, image_uri
from toolkit.ffxi_source import RACES, clip_duration, combine_tracks, read_clip


FPS = 60
DD2_UNDERWEAR = "natives/stm/character/_kit/_equipment/underwear/000/underwear_000_m.mesh.260421070"
FACING = Rotation.from_euler("y", -90, degrees=True).as_matrix()
# Hume Male joint indices verified against the source bind hierarchy.
BONES = {
    "Hip": 2, "Spine_0": 48, "Spine_1": 50, "Spine_2": 51, "Neck_0": 52, "Head_0": 53,
    "R_Arm_Clavicle": 60, "R_Arm_Upper": 64, "R_Arm_Lower": 65, "R_Arm_Hand": 66,
    "L_Arm_Clavicle": 74, "L_Arm_Upper": 78, "L_Arm_Lower": 79, "L_Arm_Hand": 80,
    "R_Leg_Upper": 27, "R_Leg_Lower": 29, "R_Leg_Ankle": 30, "R_Leg_Toes": 31,
    "L_Leg_Upper": 33, "L_Leg_Lower": 35, "L_Leg_Ankle": 36, "L_Leg_Toes": 37,
}
# The Hume hand mesh uses three skinned finger groups on each side.
for side, (thumb, index_middle, ring_pinky) in {"R": (69, 70, 71), "L": (82, 83, 84)}.items():
    for finger, source in (("Thumb", thumb), ("Index", index_middle), ("Middle", index_middle),
                           ("Ring", ring_pinky), ("Pinky", ring_pinky)):
        BONES[f"{side}_Hand_{finger}F_1"] = source
AIMS = {f"{side}_{a}": f"{side}_{b}" for side in "RL" for a, b in (
    ("Arm_Upper", "Arm_Lower"), ("Arm_Lower", "Arm_Hand"),
    ("Leg_Upper", "Leg_Lower"), ("Leg_Lower", "Leg_Ankle"),
    ("Leg_Ankle", "Leg_Toes"),
)}


# The race rigs use different indices. The rows group hip and spine, right
# arm, left arm, right leg, then left leg in the same order as BONES.
# The two Tarutaru variants share a skeleton.
_RACE_BODY = {
    "HumeFemale":   (2, 26, 28, 29, 30, 31, 57, 60, 61, 62, 42, 45, 46, 47, 7, 9, 10, 11, 13, 15, 16, 17),
    "ElvaanMale":  (2, 26, 27, 28, 29, 30, 43, 45, 46, 47, 57, 59, 60, 61, 5, 7, 8, 9, 11, 13, 14, 15),
    "ElvaanFemale": (2, 53, 55, 56, 57, 58, 71, 72, 73, 74, 85, 86, 87, 88, 11, 13, 14, 15, 5, 7, 8, 9),
    "TaruMale":    (2, 3, 4, 5, 6, 7, 32, 34, 35, 36, 18, 20, 21, 22, 73, 75, 76, 77, 78, 80, 81, 82),
    "Mithra":      (2, 36, 38, 39, 40, 41, 68, 71, 72, 73, 53, 56, 57, 58, 11, 13, 14, 15, 5, 7, 8, 9),
    "Galka":       (2, 36, 38, 39, 40, 41, 49, 51, 52, 53, 63, 64, 65, 66, 5, 8, 9, 10, 12, 15, 16, 17),
}
_RACE_FINGERS = {
    "HumeFemale": (67, 65, 64, 52, 50, 51),
    "ElvaanMale": (52, 50, 49, 66, 64, 65),
    "ElvaanFemale": (76, 77, 78, 90, 91, 92),
    "TaruMale": (38, 39, 41, 24, 25, 27),
    "Mithra": (78, 76, 75, 63, 60, 61),
    "Galka": (58, 57, 56, 69, 70, 71),
}


def race_bones(race, nodes):
    if race == "TaruFemale":
        race = "TaruMale"
    if race == "HumeMale":
        mapping = BONES
    else:
        roles = (role for role in BONES if "_Hand_" not in role)
        mapping = dict(zip(roles, _RACE_BODY[race], strict=True))
        fingers = _RACE_FINGERS[race]
        groups = (0, 1, 1, 2, 2, 3, 4, 4, 5, 5)
        mapping.update(zip((role for role in BONES if "_Hand_" in role),
                           (fingers[group] for group in groups), strict=True))

    indices = {node.get("name"): index for index, node in enumerate(nodes)}
    return {role: indices[f"bone{bone:04d}"] for role, bone in mapping.items()
            if f"bone{bone:04d}" in indices}


def dd2_underwear(gender):
    return DD2_UNDERWEAR.replace("_000_m.", "_000_f.") if gender == "female" else DD2_UNDERWEAR


def paired_phase(folder, phase):
    gltf, binary = combine_tracks(folder / f"b0{phase}0.gltf", folder / f"b0{phase}1.gltf")
    end = clip_duration(gltf, binary)
    times = np.arange(round(end * FPS) + (phase == 2)) / FPS
    world, _ = source_pose(gltf, binary, gltf["animations"][0]["name"], times)
    return gltf, binary, world


def palm_basis(positions, wrist, inner, outer):
    forward = (positions[inner] + positions[outer]) * .5 - positions[wrist]
    normal = np.cross(forward, positions[inner] - positions[outer])
    forward_length, normal_length = np.linalg.norm(forward), np.linalg.norm(normal)
    if forward_length < 1e-6 or normal_length < 1e-8:
        return None
    forward /= forward_length
    normal /= normal_length
    across = np.cross(normal, forward)
    return np.column_stack((forward, across, normal))


def hand_rotations(bones, rest, source, target, bind, local_rot, bind_rot, facing):
    rotations = {}
    for side in "RL":
        hand = f"{side}_Arm_Hand"
        prefix = f"{side}_Hand_"
        index, ring, thumb, pinky = (f"{prefix}{digit}F_1" for digit in ("Index", "Ring", "Thumb", "Pinky"))
        if not {hand, index, ring, thumb} <= bones.keys() or not {hand, index, pinky, thumb} <= target.keys():
            continue

        wrist = bones[hand]
        source_basis = palm_basis(rest[:, :3, 3], wrist, bones[index], bones[ring])
        target_wrist = target[hand]
        target_basis = palm_basis(bind[:, :3, 3], target_wrist, target[index], target[pinky])
        if source_basis is None or target_basis is None:
            continue
        source_wrist = Rotation.from_matrix(source[:, wrist, :3, :3]).as_matrix()
        rest_wrist = Rotation.from_matrix(rest[wrist, :3, :3]).as_matrix()
        palm = facing @ source_wrist @ rest_wrist.T @ source_basis @ target_basis.T
        rotations[hand] = palm @ bind_rot[target_wrist]

        # The thumb lies on the inside of each palm. Positive flexion curls
        # from the palm's forward axis toward that side on either hand.
        source_inward = np.sign((rest[bones[thumb], :3, 3] - rest[wrist, :3, 3]) @ source_basis[:, 2])
        target_inward = np.sign((bind[target[thumb], :3, 3] - bind[target_wrist, :3, 3]) @ target_basis[:, 2])
        source_flex = -source_inward * (rest_wrist.T @ source_basis[:, 1])
        target_flex = -target_inward * target_basis[:, 1]

        def wrist_relative_delta(bone):
            rest_finger = Rotation.from_matrix(rest[bone, :3, :3]).as_matrix()
            animated = Rotation.from_matrix(source[:, bone, :3, :3]).as_matrix()
            return np.swapaxes(source_wrist, -2, -1) @ animated @ rest_finger.T @ rest_wrist

        # FFXI has one hinge per finger group, with a partially closed bind
        # pose. Convert its signed opening into flexion on all three DD2 joints.
        for digits, group, bind_curl in ((("Index", "Middle"), index, 60), (("Ring", "Pinky"), ring, 75)):
            delta = Rotation.from_matrix(wrist_relative_delta(bones[group])).as_rotvec() @ source_flex
            curl = np.clip(np.deg2rad(bind_curl) + delta, 0, np.deg2rad(95))
            for digit in digits:
                for segment, weight in enumerate((.45, .85, .55), start=1):
                    name = f"{prefix}{digit}F_{segment}"
                    if name not in target:
                        continue
                    joint = target[name]
                    axis = bind_rot[joint].T @ target_flex
                    offset = Rotation.from_rotvec(curl[:, None] * weight * axis).as_matrix()
                    # Bring DD2's spread fingers closer to the source's shared
                    # hinge direction while retaining some natural separation.
                    second_name = f"{prefix}{digit}F_2"
                    if segment == 1 and second_name in target:
                        finger = bind[target[second_name], :3, 3] - bind[joint, :3, 3]
                        yaw = np.arctan2(finger @ target_basis[:, 1], finger @ target_basis[:, 0])
                        spread_axis = bind_rot[joint].T @ target_basis[:, 2]
                        offset = Rotation.from_rotvec(-.75 * yaw * spread_axis).as_matrix() @ offset
                    rotations[name] = local_rot[joint] @ offset

        thumb_joint = target[thumb]
        thumb_space = bind_rot[thumb_joint].T @ target_basis @ source_basis.T @ rest_wrist
        rotations[thumb] = local_rot[thumb_joint] @ thumb_space @ wrist_relative_delta(bones[thumb]) @ thumb_space.T

    return rotations


def source_view(race, world, bones, mesh):
    roles = [role for role in ROLES if role in bones]
    chains = [[label, [roles.index(role) for role in chain if role in bones]] for label, chain in CHAINS]
    points = world[..., :3, 3][:, [bones[role] for role in roles]] @ FACING.T
    return {"label": "FFXI · " + RACES[race][1], "root": [[0, 0, 0]] * len(world), "mesh": mesh,
            "positions": np.round(points, 5).tolist(), "chains": chains}


def motion_keys(joints, rest, source, *, bones=BONES, facing=FACING, label="Fast Blade", alignment=None,
                fit_ffxi_hands=False):
    target = {row["name"]: idx for idx, row in enumerate(joints)}
    ids = {row["id"]: idx for idx, row in enumerate(joints)}
    local = np.asarray([row["local_matrix"] for row in joints]).reshape(-1, 4, 4).transpose(0, 2, 1)
    bind = np.asarray([row["world_matrix"] for row in joints]).reshape(-1, 4, 4).transpose(0, 2, 1)
    local_rot = Rotation.from_matrix(local[:, :3, :3]).as_matrix()
    bind_rot = Rotation.from_matrix(bind[:, :3, :3]).as_matrix()
    hands = hand_rotations(bones, rest, source, target, bind, local_rot, bind_rot, facing) if fit_ffxi_hands else {}
    result = {}
    tracks = []
    for idx, row in enumerate(joints):
        name = row["name"]
        parent = np.eye(3) if row["parent"] is None else result[ids[row["parent"]]]
        if name not in bones and name not in hands:
            result[idx] = parent @ local_rot[idx]
            continue
        bone = bones.get(name)
        base = bind_rot[idx]
        if name in hands:
            desired = parent @ hands[name] if "_Hand_" in name else hands[name]
        else:
            animated = Rotation.from_matrix(source[:, bone, :3, :3]).as_matrix()
            rest_rot = Rotation.from_matrix(rest[bone, :3, :3]).as_matrix()
            delta = facing @ animated @ rest_rot.T @ facing.T
            rest_basis = alignment.get(name, base) if alignment is not None else base
            desired = delta @ rest_basis
        if AIMS.get(name) in bones:
            child = AIMS[name]
            target_axis = bind[target[child], :3, 3] - bind[idx, :3, 3]
            source_direction = (source[:, bones[child], :3, 3] - source[:, bone, :3, 3]) @ facing.T
            current_direction = desired @ (base.T @ target_axis)
            for frame, (observed, current) in enumerate(zip(source_direction, current_direction)):
                length = np.linalg.norm(observed)
                if length < 1e-6:
                    continue
                correction, _ = Rotation.align_vectors([observed / length], [current / np.linalg.norm(current)])
                desired[frame] = correction.as_matrix() @ desired[frame]
        result[idx] = desired
        rotations = Rotation.from_matrix(np.swapaxes(parent, -2, -1) @ result[idx]).as_quat()
        for frame in range(1, len(rotations)):
            if rotations[frame] @ rotations[frame - 1] < 0:
                rotations[frame] *= -1
        track = {"joint": name, "rotation": rotations.tolist()}
        if name == "Hip":
            displacement = (source[:, bone, :3, 3] - rest[bone, :3, 3]) @ facing.T
            hip_scale = bind[idx, 1, 3] / rest[bone, 1, 3]
            parent_bind = bind_rot[ids[row["parent"]]]
            track["translation"] = (local[idx, :3, 3] + hip_scale * (displacement @ parent_bind)).tolist()
        tracks.append(track)
    return {"source_clip": label, "fps": FPS, "frames": list(range(len(source))), "tracks": tracks}


def source_materials(gltf, folder):
    materials = {}
    for item in gltf["materials"]:
        entry = item.get("pbrMetallicRoughness", {}).get("baseColorTexture")
        if entry:
            image = gltf["images"][gltf["textures"][entry["index"]]["source"]]
            with Image.open(folder / image["uri"]) as texture:
                materials[item["name"]] = Material(image=image_uri(texture, preserve_alpha=True))
    return materials


def main():
    from viewer_library import Library
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="FFXI Fast Blade paired glTF tracks")
    parser.add_argument("--settings", type=Path, default=Path("work/desktop/viewer-settings.json"))
    parser.add_argument("--work", type=Path, default=Path("work/motion-preview"))
    args = parser.parse_args()
    paths = json.loads(args.settings.read_text(encoding="utf-8-sig"))
    library = Library(SimpleNamespace(work=args.work, **{
        key: Path(paths[field]) for key, field in
        (("ddon", "Ddon"), ("dd2", "Dd2"), ("skilltool", "Skilltool"), ("revil", "Revil"))
    }))
    phases = [paired_phase(args.source, phase) for phase in range(3)]
    gltf, binary, _ = phases[0]
    source_world = np.concatenate([phase[2] for phase in phases])
    rest, _ = source_pose(gltf, binary, None, np.array([0.0]))
    joints, body, head = library.base_model("male")
    motion = motion_keys(joints, rest[0], source_world, fit_ffxi_hands=True)
    target_view, target_geometry, _ = library.dd2_preview(
        lambda _: "", [library.dd2_file(DD2_UNDERWEAR)], joints, body, head,
        [(motion, None)], "DD2 · Experimental retarget", match_head_skin=True,
    )
    target_view.pop("between_palms", None)
    target_view.pop("equipment", None)
    target_view["mesh"] = packed_mesh(target_geometry)
    source_geometry = source_mesh(gltf, binary, source_world, source_materials(gltf, args.source))
    source_mesh_data = packed_mesh([part.moved(part.vertices @ FACING.T) for part in source_geometry])
    hume_view = source_view("HumeMale", source_world, race_bones("HumeMale", gltf["nodes"]), source_mesh_data)
    note = "Local rig test. Fast Blade’s three DAT phases play in order. Weapon grip, foot contacts, and effects need in-game testing."
    bounds = np.cumsum([0, *(len(phase[2]) for phase in phases)])
    stages = [{"name": f"Phase {i+1}", "start": int(bounds[i]), "end": int(bounds[i+1]-1)} for i in range(3)]
    preview = scene_html("Fast Blade", FPS, motion["frames"], [hume_view, target_view],
                         heading="FFXI → DD2 · Fast Blade", note=note, stages=stages)
    (args.work / "ffxi-fast-blade.html").write_text(preview, encoding="utf-8")
    args.source.joinpath("dd2-fast-blade-keys.json").write_text(json.dumps(motion, allow_nan=False), encoding="utf-8")
    print(f"Fast Blade: {len(motion['frames'])} samples, {len(motion['tracks'])} mapped joints")


if __name__ == "__main__":
    main()
