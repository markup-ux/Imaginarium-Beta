"""Blend the full-body FFXI Geomancer cast with native DD2 standing idle."""

import numpy as np
from PIL import ImageOps
from scipy.spatial.transform import Rotation

from preview_legs import fit_limb
from preview_mesh import static_dd2
from preview_motion import target_pose
from preview_ffxi import motion_keys, race_bones
from viewer_materials import image_uri


def eased_interval(frames, start, end):
    t = np.clip((frames - start) / (end - start), 0, 1)
    return t**3 * (10 + t * (-15 + 6 * t))


def interpolate_rotation(start, end, weight):
    return start * Rotation.from_rotvec((start.inv() * end).as_rotvec() * weight[:, None])


def quaternion_samples(rotation):
    values = rotation.as_quat()
    flips = np.cumprod(np.r_[1., np.where(np.sum(values[1:] * values[:-1], axis=1) < 0, -1., 1.)])
    return (values * flips[:, None]).tolist()


def geomancer_motion(joints, gltf, race, rest, source, idle, release, frames):
    """Ease the whole source performance in and out, with grounded chant footwork."""
    by_name = {row["name"]: i for i, row in enumerate(joints)}
    ids = {row["id"]: i for i, row in enumerate(joints)}
    parents = {i: ids[row["parent"]] for i, row in enumerate(joints) if row["parent"] is not None}
    bind = np.asarray([row["local_matrix"] for row in joints]).reshape(-1, 4, 4).transpose(0, 2, 1)
    count = len(source)
    timeline = np.arange(count)
    intro = eased_interval(timeline, 0, min(48, max(1, release)))
    outro = 1 - eased_interval(timeline, max(0, count - 29), max(1, count - 1))
    weight = intro * outro
    tracks = {row["joint"]: {key: value if key == "joint" else value[:1] * count
                             for key, value in row.items()}
              for row in idle["tracks"] if row["joint"] in by_name}
    mapped = motion_keys(joints, rest, source, bones=race_bones(race, gltf["nodes"]), fit_ffxi_hands=True)
    for row in mapped["tracks"]:
        name = row["joint"]
        track = tracks.setdefault(name, {"joint": name})
        local = bind[by_name[name]]
        if "rotation" in row:
            neutral = Rotation.from_matrix(local[:3, :3]).as_quat()
            base = Rotation.from_quat(track.get("rotation", np.broadcast_to(neutral, (count, 4))))
            target = Rotation.from_quat(row["rotation"])
            track["rotation"] = quaternion_samples(interpolate_rotation(base, target, weight))
        if "translation" in row:
            base = np.asarray(track.get("translation", np.broadcast_to(local[:3, 3], (count, 3))))
            target = np.asarray(row["translation"])
            track["translation"] = (base + (target - target[0]) * weight[:, None]).tolist()

    motion = {**mapped, "source_clip": "Geomancer Cast", "tracks": list(tracks.values())}
    idle_world, _ = target_pose(joints, idle)
    pose, _ = target_pose(joints, motion)
    hip, spine, head = (by_name[name] for name in ("Hip", "Spine_0", "Head_0"))
    chant_weight = 1 - eased_interval(timeline, release, release + 12)
    posture = intro * chant_weight
    pelvis = Rotation.from_matrix(pose[:, hip, :3, :3])
    idle_pelvis = Rotation.from_matrix(idle_world[0, hip, :3, :3])
    forward = (pelvis * idle_pelvis.inv()).apply([0., 0., 1.])
    forward[:, 1] = 0.
    forward /= np.maximum(1e-6, np.linalg.norm(forward, axis=1, keepdims=True))
    right = np.cross([0., 1., 0.], forward)
    trunk = pose[:, head, :3, 3] - pose[:, hip, :3, 3]
    lean = np.arctan2(np.sum(trunk * forward, axis=1), trunk[:, 1])
    tilt = Rotation.from_rotvec(right * (-.62 * np.maximum(lean - np.deg2rad(6), 0.) * posture)[:, None])

    def rotate_local(name, world_rotation, parent_pose):
        index = by_name[name]
        parent = Rotation.from_matrix(parent_pose[:, parents[index], :3, :3])
        local = Rotation.from_quat(tracks[name]["rotation"])
        tracks[name]["rotation"] = quaternion_samples(parent.inv() * world_rotation * parent * local)

    rotate_local("Spine_0", tilt, pose)
    pose, _ = target_pose(joints, motion)
    idle_head = Rotation.from_matrix(idle_world[0, head, :3, :3])
    gaze = (Rotation.from_matrix(pose[:, head, :3, :3]) * idle_head.inv()).apply([0., 0., 1.])
    elevation = np.arctan2(gaze[:, 1], np.linalg.norm(gaze[:, (0, 2)], axis=1))
    lift = Rotation.from_rotvec(right * (np.minimum(0., elevation + np.deg2rad(12)) * posture)[:, None])
    rotate_local("Head_0", lift, pose)
    pose, _ = target_pose(joints, motion)

    # Plant the feet through the chant while the hips, knees and upper body
    # carry the original weight shift. Gradually hand control back at release.
    contact = slice(0, min(count, release + 12))
    planting = chant_weight[contact]
    local = bind.copy()
    legs = []
    for side in "RL":
        names = tuple(f"{side}_Leg_{part}" for part in ("Upper", "Lower", "Ankle", "Toes"))
        upper, lower, ankle, toes = (by_name[name] for name in names)
        for i in (lower, ankle):
            local[i] = np.linalg.solve(idle_world[0, parents[i]], idle_world[0, i])
        goals = pose[contact, ankle, :3, 3] + (
            idle_world[0, ankle, :3, 3] - pose[contact, ankle, :3, 3]) * planting[:, None]
        ankles = interpolate_rotation(Rotation.from_matrix(pose[contact, ankle, :3, :3]),
                                       Rotation.from_matrix(idle_world[0, ankle, :3, :3]), planting)
        legs.append((names, (upper, lower, ankle, toes), goals, ankles.as_matrix()))

    # A small downward shift of the pelvis keeps the planted ankles within
    # leg reach. Use native segment lengths to avoid stretching the model.
    drop = np.zeros(len(planting))
    for _, (upper, lower, ankle, _), goals, _ in legs:
        reach = np.linalg.norm(local[[lower, ankle], :3, 3], axis=1).sum()
        span = pose[contact, upper, :3, 3] - goals
        limit = np.sqrt(np.maximum(0., reach**2 - np.sum(span[:, (0, 2)]**2, axis=1)))
        drop = np.maximum(drop, span[:, 1] - limit)
    adjustment = np.column_stack((np.zeros(len(drop)), -drop * planting, np.zeros(len(drop))))
    hip_track = np.asarray(tracks["Hip"]["translation"])
    hip_track[contact] += np.linalg.solve(pose[contact, parents[hip], :3, :3], adjustment[..., None])[..., 0]
    tracks["Hip"]["translation"] = hip_track.tolist()
    pose, _ = target_pose(joints, motion)

    def bake_rotation(name, index, interval):
        relative = np.linalg.solve(pose[interval, parents[index], :3, :3], pose[interval, index, :3, :3])
        values = np.asarray(tracks[name]["rotation"])
        values[interval] = Rotation.from_matrix(relative).as_quat()
        tracks[name]["rotation"] = quaternion_samples(Rotation.from_quat(values))

    for names, (upper, lower, ankle, toes), goals, rotations in legs:
        fit_limb(pose[contact], local, parents, upper, lower, ankle, goals, rotations=rotations)
        for name, index in zip(names[:3], (upper, lower, ankle), strict=True):
            bake_rotation(name, index, contact)
        if names[-1] in tracks:
            values = Rotation.from_quat(tracks[names[-1]]["rotation"])
            original = np.linalg.solve(idle_world[0, parents[toes], :3, :3], idle_world[0, toes, :3, :3])
            tracks[names[-1]]["rotation"] = quaternion_samples(
                interpolate_rotation(values, Rotation.from_matrix(original), chant_weight))

    # The cast action is sampled once even for individual stage previews,
    # giving its beginning and end the same blend as in the full timeline.
    sample = np.clip(np.asarray(frames, dtype=int), 0, count - 1)
    return {**motion, "frames": list(range(len(sample))),
            "tracks": [{key: value if key == "joint" else [value[i] for i in sample]
                        for key, value in row.items()} for row in tracks.values()]}


PLANT_TEXTURE = "vfx/mesh/environment/common/plant/13_env_common_plant_000_00_alba.tex"
PLANT_EFFECT = "vfx/effects/environment/common/plant/13_env_common_plant_000_00.efx"
STOCK_WIND = "vfx/effects/common/wind/13_wind_500_00.efx"
WIND_EFFECT = "vfx/effects/ddon_reborn/geomancer_fullbody_wind_{chant:03d}.efx"
BIRD_MESH = "vfx/mesh/lives/13_crow_001_00.mesh"
BIRD_EFFECT = "vfx/effects/gimmic/gm80/134/13_gm80_134_000_00.efx"
BUTTERFLY_MESH = "vfx/mesh/lives/13_butterfly_001_00.mesh"
BUTTERFLY_EFFECT = "vfx/effects/gimmic/gm80/129/13_gm80_129_000_00.efx"


def wildlife_frames(library, mesh, texture_paths):
    path = library.dd2_file(f"natives/stm/{mesh}.260421070")
    textures = [library.materials.dd2_texture(texture) for texture in texture_paths]
    textures = [np.asarray(image.convert("RGB")) for image in textures if image is not None]
    frames = []
    for part in static_dd2(library.reader, path):
        faces = part.faces.reshape(-1, 3)
        uv = part.uv[faces].mean(axis=1)
        colors = []
        for image in textures:
            height, width = image.shape[:2]
            pixels = np.clip((uv * [width, height]).astype(int), 0, [width - 1, height - 1])
            colors.append(image[pixels[:, 1], pixels[:, 0]].tolist())
        frames.append({"points": part.vertices.round(5).tolist(),
                       "faces": faces.tolist(), "colors": colors})
    return frames


def geomancer_effects(library, stages):
    """Describe the effect using the same sample frames as the motion."""
    chant = next((stage for stage in stages if stage["name"] == "Chant"), None)
    release = next((stage for stage in stages if stage["name"] == "Release"), None)
    if chant is None and release is None:
        return None
    start = chant["start"] if chant else 0
    release_start = release["start"] if release else (chant["end"] + 1 if chant else 0)
    end = min(release_start + 54, stages[-1]["end"] + 1)

    plant = library.materials.dd2_texture(PLANT_TEXTURE)
    leaves = []
    if plant is not None:
        for box, dark, light in (
            ((0., 0., .25, 1.), "#28460f", "#bfdf76"),
            ((.25, 0., 1., .82), "#153d25", "#a8d673"),
        ):
            tile = plant.crop(tuple(round(coordinate * extent) for coordinate, extent in
                                   zip(box, (*plant.size, *plant.size), strict=True)))
            colored = ImageOps.colorize(tile.convert("L"), dark, light)
            colored.putalpha(tile.getchannel("A"))
            leaves.append(image_uri(colored, preserve_alpha=True))
    return {"start": start, "release": release_start, "end": end, "wind_end": stages[-1]["end"],
            "leaves": leaves,
            "butterfly": wildlife_frames(library, BUTTERFLY_MESH, [
                f"vfx/texture/lives/gm80_129/13_butterfly_001_{variant}_albm.tex" for variant in ("01", "02")]),
            "bird": wildlife_frames(library, BIRD_MESH, [
                "vfx/texture/lives/gm80_134/13_crow_001_01_albm.tex"])}
