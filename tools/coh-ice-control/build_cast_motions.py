"""Build the optional Ice Control animation PAK from the installed games."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import numpy as np

LIBRARY = Path(__file__).resolve().parents[1] / "motion-library"
sys.path.insert(0, str(LIBRARY))

from dd2_bind_pose import read_bind_pose
from preview_coh import SOURCE, pose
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
BODY = "natives/stm/character/_kit/body/body_000_m/body_000_m.mesh.260421070"
BUILD = "20261017_8623"


def game_member(paks, member):
    for pak in paks:
        if pak.has(member) and (data := pak.read(member)):
            return data
    raise ValueError(f"Missing installed DD2 resource {member}")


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
        for key, action, release in CASTS:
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
            keys = work / f"{key}.json"
            keys.write_text(json.dumps(motion, allow_nan=False), encoding="utf-8")
            motlist = work / f"{key}.motlist.1057"
            subprocess.run([str(args.python315), "-B", str(LIBRARY / "encode_probe.py"),
                            "--reasy", str(args.reasy), "--name", key, str(keys),
                            str(template), str(motlist)], check=True)
            resource = f"natives/stm/animation/ddon_reborn/coh_ice_control/{motlist.name}"
            payload[resource] = motlist.read_bytes()
            archive, entry = hc.clips[clip]
            metadata[key] = {"archive": Path(archive.pigg_path).name, "member": entry.path,
                             "sha256": sha256(archive.extract(entry)).hexdigest(),
                             "release": round(end_frame * release), "end_frame": end_frame}
    destination = args.output / "pak_mods/DDON_Reborn_CoH_Ice_Control_Test.pak"
    write_pak(payload, destination)
    pak = Pak(destination)
    for resource, data in payload.items():
        if pak.read(resource) != data:
            raise ValueError(f"Encoded PAK failed readback for {resource}")
    (args.output / "cast-sources.json").write_text(
        json.dumps({"homecoming": build_id, "powers": metadata}, indent=2) + "\n", encoding="utf-8")
    print(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dd2", type=Path, help="installed DD2 game directory")
    parser.add_argument("output", type=Path, help="local staging directory")
    parser.add_argument("--python315", type=Path, required=True)
    parser.add_argument("--reasy", type=Path, default=LIBRARY / ".local/reasy-v0.8.0")
    build(parser.parse_args())
