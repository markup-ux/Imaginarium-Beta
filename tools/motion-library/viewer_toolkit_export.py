"""Convert a locally decoded DDON player motion into a toolkit document."""

from hashlib import sha256
import re

from retarget_motion import read_glb
from toolkit.adapters import export
from toolkit.ddon_source import document


def build_export(library, asset, path, member, clip, body):
    decoded = library.ddon_animation(path, None, body)
    gltf, binary = read_glb(decoded)
    clips = gltf.get("animations", [])
    index = int(clip)
    if not 0 <= index < len(clips):
        raise ValueError("Select a playable DDON clip to export.")
    animation = clips[index]
    match = re.search(r"\[(\d+)\]", animation["name"])
    events = library.ddon_events(path).get(int(match.group(1)), []) if match else []
    provenance = {"format": "DDON LMT via local Revil", "name": animation["name"], "archive": asset.path,
                  "member": member, "body": body, "sha256": sha256(path.read_bytes()).hexdigest(),
                  "decoder": library.args.revil.name, "decoded": decoded.name}
    return export(document(gltf, binary, animation, events, provenance), "json")
