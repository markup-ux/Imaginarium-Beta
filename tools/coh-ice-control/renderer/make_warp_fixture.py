"""Build a test-only vertex stream from the original staged IceHands.geo."""
import argparse
import struct
import sys
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("geometry", type=Path)
parser.add_argument("output", type=Path)
parser.add_argument("--decoder", type=Path, required=True)
parser.add_argument("--model", choices=("IceRoot", "IceRootFlashFreeze", "Fx_Glacier"), default="IceRoot")
args = parser.parse_args()
sys.path.insert(0, str(args.decoder))
from io_coh_anim.formats.geo import read_geo

geometry = read_geo(args.geometry)
mesh, = (model for model in geometry.models if model.name == args.model + "__Ice")
texture, = mesh.tex_ids
expected = {"IceRoot": (68, 147, "icearmor.tga"),
            "IceRootFlashFreeze": (70, 145, "icearmor.tga"),
            "Fx_Glacier": (69, 47, "glacier.tga")}
if (mesh.tri_count, mesh.vert_count, geometry.tex_names[texture.id].lower()) != expected[args.model]:
    raise ValueError("Unexpected source IceRoot mesh")
args.output.write_bytes(b"".join(
    struct.pack("<5f", *mesh.vertices[index], *mesh.uvs[index])
    for triangle in mesh.triangles for index in triangle
))
