"""Dispatch authorized local interchange inputs to source adapters."""

import json
from hashlib import sha256
from pathlib import Path

from . import bvh, gltf
from .model import Document


def load(name, content, companions=None, scale=1):
    suffix = Path(name).suffix.lower()
    if suffix == ".bvh":
        document = bvh.load(content, name, scale)
    elif suffix in {".glb", ".gltf"}:
        document = gltf.load(content, name, companions or {})
    elif suffix == ".json":
        return Document.from_payload(json.loads(content))
    else:
        raise ValueError("Choose BVH, glTF, GLB, or a toolkit document.")
    digest = sha256(content).hexdigest()
    if suffix == ".json":
        document.provenance = {**document.provenance, "importedDocument": {"name": name, "sha256": digest}}
    else:
        document.provenance["sha256"] = digest
    if companions:
        document.provenance["companionHashes"] = {key: sha256(value).hexdigest() for key, value in companions.items()}
    return document


def export(document, kind):
    if kind == "gltf":
        return gltf.dump(document)
    if kind == "json":
        return json.dumps(document.payload(), allow_nan=False, separators=(",", ":")).encode()
    raise ValueError("Choose glTF or toolkit JSON.")
