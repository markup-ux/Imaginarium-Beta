"""Build the optional Ice Control animation PAK from the installed games."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
from shutil import copyfile
import subprocess
import sys
from tempfile import TemporaryDirectory

import numpy as np
from scipy.spatial.transform import Rotation, Slerp

LIBRARY = Path(__file__).resolve().parents[1] / "motion-library"
PAYLOAD = LIBRARY.parents[1] / "payload/reframework"
sys.path.insert(0, str(LIBRARY))

from dd2_bind_pose import read_bind_pose
from preview_coh import (BONES, FACING, MYSTIC_CLIPS, SOURCE, fit_neck_tracks, leg_width_goals,
                         limb_alignment, mystic_actions, pose, relaxed_finger_tracks)
from preview_ffxi import motion_keys
from preview_motion import target_pose
from viewer_coh_catalog import FPS, catalog, decoded_tracks, retarget_player_motion
from viewer_codecs.pak import Pak, game_pak_paths, write_pak
from viewer_dd2_export import TEMPLATE


CASTS = (
    ("chilblain", "magic_l", .50),
    ("block_of_ice", "wall", .57),
    ("frostbite", "stop", .55),
    ("arctic_air", "sky_summon", .60),
    ("shiver", "energy_torrent", .54),
    ("ice_slick", "telekinesis", .53),
    ("flash_freeze", "windblast", .55),
    ("glacier", "radiuseffect", .61),
    ("jack_frost", "levitate", .61),
)
BLAST_CASTS = (
    ("ice_blast_palmcast", "palmcast", .36),
    ("ice_blast_throw", "wm_throwknife", .40),
    ("ice_blast_disc", "frisbee", .40),
)
FLIGHT_MOTIONS = {
    "hover": "ready_neck", "up": "ascend_neck", "enter_forward": "enter_forward",
    "forward": "forward", "return_idle": "return_idle",
    "enter_back": "enter_back", "back": "back", "end_back": "end_back",
}
BODY = "natives/stm/character/_kit/body/body_000_m/body_000_m.mesh.260421070"
BUILD = "20261017_8623"


def game_member(paks, member):
    for pak in paks:
        if pak.has(member) and (data := pak.read(member)):
            return data
    raise ValueError(f"Missing installed DD2 resource {member}")


def encode_motion(args, work, template, key, motion):
    keys = work / f"{key}.json"
    keys.write_text(json.dumps(motion, allow_nan=False), encoding="utf-8")
    motlist = work / f"{key}.motlist.1057"
    subprocess.run([str(args.python315), "-B", str(LIBRARY / "encode_probe.py"),
                    "--reasy", str(args.reasy), "--name", key, str(keys),
                    str(template), str(motlist)], check=True)
    return motlist.read_bytes()


def flight_keys(joints, rest, rig, source, label):
    motion = motion_keys(joints, rest, source, bones=BONES, facing=FACING, label=label,
                         alignment=limb_alignment(joints, rest))
    fit_neck_tracks(joints, motion, rest, source)
    relaxed_finger_tracks(joints, motion, source, rest, rig)
    world, indices = target_pose(joints, motion)
    scale = joints[indices["Hip"]]["world_matrix"][13] / rest[0, 1, 3]
    fitted, _ = target_pose(joints, motion, limb_targets=leg_width_goals(world, indices, source, scale))
    ids = {row["id"]: index for index, row in enumerate(joints)}
    legs = {f"{side}_Leg_{role}" for side in "RL" for role in ("Upper", "Lower", "Ankle")}
    frames = np.arange(len(source))
    ticks = np.arange(2 * len(source) - 1) / 2
    for track in motion["tracks"]:
        name = track["joint"]
        if name in legs:
            index = indices[name]
            local = np.linalg.solve(fitted[:, ids[joints[index]["parent"]]], fitted[:, index])
            track["rotation"] = Rotation.from_matrix(local[:, :3, :3]).as_quat().tolist()
        if "rotation" in track:
            track["rotation"] = Slerp(frames, Rotation.from_quat(track["rotation"]))(ticks).as_quat().tolist()
        if "translation" in track:
            track["translation"] = np.column_stack([
                np.interp(ticks, frames, values) for values in np.asarray(track["translation"]).T
            ]).tolist()
    motion["frames"] = list(range(len(ticks)))
    return motion


def build_flight(args, work, template, joints, rig):
    actions = mystic_actions()
    hover = actions.get("hover", {})
    if hover.get("source") != "MALE/FLOAT2" or hover.get("last") != 50:
        raise ValueError("Mystic Flight requires the 50-frame male FLOAT2 hover source.")
    rest = pose(rig, rig, [0.])[0]
    payload = {}
    for key, suffix in FLIGHT_MOTIONS.items():
        label, _, action_key, _, first, last = MYSTIC_CLIPS[key]
        action = actions[action_key]
        source = pose(rig, action, np.arange(first, (last or action["last"]) + 1))
        stem = f"coh_mystic_flight_{suffix}"
        motion = flight_keys(joints, rest, rig, source, label)
        payload[f"natives/stm/animation/ddon_reborn/{stem}.motlist.1057"] = encode_motion(
            args, work, template, stem, motion)
    return payload


def build(args):
    hc = catalog()
    if hc is None:
        raise ValueError("Run the Motion Library Homecoming preparation first.")
    build_id = hc.archives["live", "bin.pigg"].extract("data.ver").decode("ascii").strip()
    if build_id != BUILD:
        raise ValueError(f"Recheck the power-to-sequencer mapping for Homecoming {build_id}.")
    paks = [Pak(path) for path in reversed(game_pak_paths(args.dd2))]
    joints = read_bind_pose(game_member(paks, BODY))["joints"]
    bind = json.loads((SOURCE / "characters/male.json").read_text(encoding="utf-8"))["anim"]["rest"]
    args.output.mkdir(parents=True, exist_ok=True)
    payload = {}
    metadata = {}
    with TemporaryDirectory(dir=args.output) as scratch:
        work = Path(scratch)
        template = work / Path(TEMPLATE).name
        template.write_bytes(game_member(paks, TEMPLATE))
        if args.power == "mystic-flight":
            payload = build_flight(args, work, template, joints, bind)
        casts = {"ice-control": CASTS, "ice-blast": BLAST_CASTS, "mystic-flight": ()}[args.power]
        for key, action, release in casts:
            clip = f"male/{action}"
            source = hc.animation(clip)
            rig = hc.rig_for(clip, source)
            end_frame = round((source.length - 1.) * 60 / FPS)
            if end_frame < 12:
                raise ValueError(f"Ice Control cast {clip} is unexpectedly short.")
            times = np.linspace(1., source.length, end_frame + 1)
            source_pose = pose(rig, {"tracks": decoded_tracks(source)}, times)
            motion, _ = retarget_player_motion(joints, rig, bind, source_pose, key)
            motion["fps"] = 60
            resource = f"natives/stm/animation/ddon_reborn/coh_ice_control/{key}.motlist.1057"
            payload[resource] = encode_motion(args, work, template, key, motion)
            archive, entry = hc.clips[clip]
            metadata[key] = {"archive": Path(archive.pigg_path).name, "member": entry.path,
                             "sha256": sha256(archive.extract(entry)).hexdigest(),
                             "release": round(end_frame * release), "end_frame": end_frame}
    name = {"ice-control": "Ice_Control_Test", "ice-blast": "Ice_Blast_Test",
            "mystic-flight": "Mystic_Flight"}[args.power]
    destination = args.output / f"pak_mods/DDON_Reborn_CoH_{name}.pak"
    write_pak(payload, destination)
    pak = Pak(destination)
    for resource, data in payload.items():
        if pak.read(resource) != data:
            raise ValueError(f"Encoded PAK failed readback for {resource}")
    if args.power == "mystic-flight":
        for rel in ("autorun/ddon_reborn_coh_flight_probe.lua", "autorun/coh_power_actions.lua",
                    "data/ddon_reborn_flight_controls.json"):
            target = args.output / "reframework" / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            copyfile(PAYLOAD / rel, target)
    if metadata:
        (args.output / f"{args.power}-cast-sources.json").write_text(
            json.dumps({"homecoming": build_id, "powers": metadata}, indent=2) + "\n", encoding="utf-8")
    print(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dd2", type=Path, help="installed DD2 game directory")
    parser.add_argument("output", type=Path, help="local staging directory")
    parser.add_argument("--python315", type=Path, required=True)
    parser.add_argument("--reasy", type=Path, default=LIBRARY / ".local/reasy-v0.8.0")
    parser.add_argument("--power", choices=("ice-control", "ice-blast", "mystic-flight"), default="ice-control")
    build(parser.parse_args())
