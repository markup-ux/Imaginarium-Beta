"""Stage GPU vertices from the original Deep Freeze and Flash Freeze FX models."""
import argparse
from pathlib import Path
import struct
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("assets", type=Path)
parser.add_argument("output", type=Path)
parser.add_argument("--decoder", type=Path, required=True)
args = parser.parse_args()
sys.path.insert(0, str(args.decoder))
from io_coh_anim.formats.geo import read_geo

groups = (
    ("IceHands.geo", ["IceRoot", "IceRootFlashFreeze"], "Ice", "icearmor.tga"),
    ("IceHands.geo", ["Fx_Glacier"], "Ice", "glacier.tga"),
    ("DeepFreeze.geo", [f"FX_IceWall_{i:02}" for i in range(1, 13)], "Ice", "icearmor.tga"),
    ("IceHands.geo", [f"IceChunk_{i:02}" for i in range(1, 14)], "Ice", "icearmor.tga"),
    ("IceArmor.geo", ["FX_IceArmor_" + key for key in
        ("HIPS", "ULEGR", "ULEGL", "LLEGL", "LLEGR", "CHEST", "UARML", "UARMR", "HEAD", "LARMR", "LARML")],
        "Ice", "icearmor.tga"),
    ("TempCtrl.geo", ["FX_TmpCtrlWisp01"], "ColdSwirl", "icearmorwind1.tga"),
    ("IceBlast.geo", ["FX_IceBlast"], "Ice", "icearmor.tga"),
    ("IceBolt.geo", ["FX_IceBolt"], "Ice", "icearmor.tga"),
)
args.output.mkdir(parents=True, exist_ok=True)
for file, models, trick, material in groups:
    source = read_geo(args.assets / file)
    for name in models:
        mesh, = [item for item in source.models if item.name == name + "__" + trick]
        texture, = mesh.tex_ids
        if source.tex_names[texture.id].lower() != material or not mesh.triangles:
            raise ValueError(f"Unexpected original mesh {name}")
        (args.output / (name + ".vertices")).write_bytes(b"".join(
            struct.pack("<5f", *mesh.vertices[vertex], *mesh.uvs[vertex])
            for triangle in mesh.triangles for vertex in triangle
        ))
