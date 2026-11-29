"""Prepare local Homecoming player and flight previews from client PIGGs."""

import argparse
from functools import cache
import json
from pathlib import Path
import struct
import sys
from tempfile import TemporaryDirectory
import zlib


ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / "work/coh-wing-flight"
PARTS = {
    "shirt": ("GEO_Chest_Tight",),
    "pants": ("GEO_Hips_Tight",),
    "head": ("GEO_Head_Standard",),
    "hair": ("GEO_Hair_Style_01",),
    "glove": ("GEO_LarmL_Smooth", "GEO_LarmR_Smooth"),
    "boot": ("GEO_LlegL_Smooth", "GEO_LlegR_Smooth"),
}
FLIGHT = {
    "takeoff": "pre_fly", "hover": "hover", "forward": "fly",
    "back": "flyback", "up": "flyup", "down": "flydown",
}
WINGED = {
    "takeoff": "wing_pre_float", "hover": "wing_float_cycle", "forward": "wing_fly_forward",
    "back": "wing_fly_back", "up": "wing_fly_up", "down": "wing_fly_down",
}
WINGS = (
    "skel_wings_flap", "pre_float", "float_cycle", "wing_pre_post_forward",
    "fly_forward", "fly_back", "fly_up", "fly_down", "land",
)
TRANSITIONS = {
    "male": ("f_launch", "comb_postjump"),
    "fem": ("launch", "combat_postjump"),
    "huge": ("f_launch", "combat_postjump"),
}
DEFAULT_COSTUME = {
    "shirt": "chest_tights", "pants": "hips_tights", "head": "face_skin_head_01",
    "hair": "hair_style_01a", "glove": "glove_smooth_01", "boot": "boot_smooth_01",
}
COSTUME_OVERRIDES = {
    "fem": {"shirt": "sf_chest_tights", "pants": "sf_hips_skin_tights", "head": "sf_face_skin_head_01"},
    "huge": {"hair": "hair_skin_01a"},
}
BODY_TEXTURES = {
    "boot_smooth_01": "PLAYERS/AVATAR/Super_Shared/Boots/boot_smooth_01",
    "chest_tights": "PLAYERS/AVATAR/Male/Chest/Tights/Chest_tights",
    "face_skin_head_01": "PLAYERS/AVATAR/Male/Face/face_skin_head_01",
    "glove_smooth_01": "PLAYERS/AVATAR/Super_Shared/Gloves/glove_smooth_01",
    "hair_skin_01a": "PLAYERS/AVATAR/Super_Shared/Hair/hair_skin_01a",
    "hair_style_01a": "PLAYERS/AVATAR/Super_Shared/Hair/Hair_Style_01a",
    "hips_tights": "PLAYERS/AVATAR/Male/Hips/Tights/hips_tights",
    "sf_chest_tights": "PLAYERS/AVATAR/Female/Chest/Tights/sf_chest_tights",
    "sf_face_skin_head_01": "PLAYERS/AVATAR/Female/Face/sf_face_skin_head_01",
    "sf_hips_skin_tights": "PLAYERS/AVATAR/Female/Hips/Tights/sf_hips_skin_tights",
}


def decoder_modules(root):
    sidekick = root / ".local/cox-sidekick/tools"
    paths = (sidekick / "pigg-wrangler", sidekick / "bin-crawler", root / ".local/coh-blender-tools")
    missing = next((path for path in paths if not path.is_dir()), None)
    if missing:
        raise ValueError(f"Missing decoder checkout at {missing}. See HOMECOMING.md.")
    sys.path[:0] = [str(path) for path in paths if str(path) not in sys.path]
    from io_coh_anim.core.bones import bone_id_from_name
    from io_coh_anim.formats import anim_binary, geo
    from pigg_wrangler.pigg import PiggArchive
    from pigg_wrangler.texture import texture_to_png

    return PiggArchive, texture_to_png, bone_id_from_name, anim_binary, geo


def animation_data(animation):
    parents = {}

    def visit(bone, parent):
        while bone != -1:
            if bone in parents or not 0 <= bone < len(animation.hierarchy.bones):
                raise ValueError(f"Invalid skeleton hierarchy in {animation.name}.")
            link = animation.hierarchy.bones[bone]
            parents[bone] = parent
            visit(link.child, bone)
            bone = link.next

    if animation.hierarchy:
        visit(animation.hierarchy.root, None)
    return {
        "last": int(animation.length),
        "parents": parents,
        "tracks": {track.bone_id: [track.rotations, track.positions] for track in animation.bone_tracks},
    }


def geometry_data(model, root):
    skin = model.bone_info
    bones = ([[skin.bone_ids[index // 3] for index in pair] for pair in skin.matidxs]
             if skin else [[root, root]] * len(model.vertices))
    return {
        "vertices": model.vertices, "faces": model.triangles, "uv": model.uvs,
        "bones": bones, "weights": skin.weights if skin else [1] * len(model.vertices), "root": root,
    }


def select_model(geometry, name):
    model = next((model for model in geometry.models if model.name.casefold() == name.casefold()), None)
    if model is None:
        raise ValueError(f"Missing Homecoming model {name}.")
    return model


def character_parts(body, read_geometry, bone_id):
    models = []
    costume = {**DEFAULT_COSTUME, **COSTUME_OVERRIDES.get(body, {})}
    for part, names in PARTS.items():
        geometry = read_geometry(f"{body}_{part}")
        if body == "huge" and part == "hair":
            names = ("GEO_Hair_Buzzed",)
        for name in names:
            model = select_model(geometry, name)
            root = bone_id(name.split("_")[1])
            groups = []
            start = 0
            for material in model.tex_ids:
                groups.append([start, material.count, costume[part]])
                start += material.count
            if start != len(model.triangles):
                raise ValueError(f"Incomplete material sections for {body}/{name}.")
            models.append({"name": name, **geometry_data(model, root), "materials": groups})
    return models


def write_json(path, data):
    path.write_text(json.dumps(data, separators=(",", ":"), allow_nan=False), encoding="utf-8")


def extract_previews(assets, output, decoders):
    PiggArchive, texture_to_png, bone_id, anim_decoder, geo_decoder = decoders

    @cache
    def archive(layer, name):
        container = PiggArchive(assets / layer / f"{name}.pigg")
        return container, {entry.path.casefold(): entry for entry in container.entries}

    def read(name, member, layer="issue24"):
        container, entries = archive(layer, name)
        entry = entries.get(member.casefold())
        if entry is None:
            raise ValueError(f"Missing {member} in {layer}/{name}.pigg.")
        return container.extract(entry)

    @cache
    def read_animation(body, name):
        raw = read("stage1a", f"player_library/animations/{body}/{name}.anim")
        return animation_data(anim_decoder._parse_anim(raw))

    def read_geometry(name):
        return geo_decoder._parse_geo(read("stage1", f"player_library/{name}.geo"))

    def animate(body, names, include_parents=True):
        actions = {key: read_animation(body, value) for key, value in names.items()}
        if include_parents:
            return actions
        return {key: {"last": action["last"], "tracks": action["tracks"]} for key, action in actions.items()}

    build = read("bin", "data.ver", "live").decode("ascii").strip()
    for name in ("bin_powers", "bin_sequencers"):
        if not (assets / "live" / f"{name}.pigg").is_file():
            raise ValueError(f"Missing live/{name}.pigg. Complete the Homecoming client installation.")
    characters = output / "characters"
    characters.mkdir()
    wing_geometry = read_geometry("v_male_angel_wing")
    wings = [geometry_data(select_model(wing_geometry, name), root)
             for name, root in (("GEO_Hips__Alpha", 0), ("GEO_UarmL__Alpha", 8))]
    wing_actions = animate("FX_wings", {f"fx_{key}": key for key in WINGS})
    wing_actions["wing_pre_post_forward"] = read_animation("male", "wing_pre_post_forward")
    if not wing_actions["fx_skel_wings_flap"]["parents"]:
        raise ValueError("The Angel Wings bind hierarchy is missing.")
    write_json(output / "decoded.json", {"geo": wings, "anim": wing_actions})
    for texture in ("wing_v_angel_01", "wing_v_angel_01_mask"):
        member = f"texture_library/V_PLAYERS/AVATAR/Super_Shared/Wings/{texture}.texture"
        (output / f"{texture}.png").write_bytes(texture_to_png(read("stage1e", member)))

    transitions = {}
    for body, (forward, land) in TRANSITIONS.items():
        parts = character_parts(body, read_geometry, bone_id)
        names = WINGED if body == "male" else FLIGHT
        if body == "fem":
            names = {**names, "down": "fly_down"}
        rest = "skel_ready" if body == "huge" else "skel_ready2"
        actions = animate(body, {"rest": rest, **names})
        if not actions["rest"]["parents"]:
            raise ValueError(f"The {body} bind hierarchy is missing.")
        write_json(characters / f"{body}.json", {"geo": parts, "anim": actions})
        transitions[body] = animate(body, {"forward_transition": forward, "land": land}, include_parents=False)
    write_json(characters / "flight_transitions.json", transitions)
    for texture, source_name in BODY_TEXTURES.items():
        member = f"texture_library/{source_name}.texture"
        (characters / f"{texture}.png").write_bytes(texture_to_png(read("stage1c", member)))

    mystic = animate("male", {**FLIGHT, "hover": "float2", "translocation": "translocation"}, include_parents=False)
    mystic["hover"]["source"] = "MALE/FLOAT2"
    write_json(characters / "male_mystic_flight.json", mystic)
    return build


def prepare(assets, work, decoders):
    work.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="prepare-", dir=work) as scratch:
        staging = Path(scratch)
        build = extract_previews(assets, staging, decoders)
        source = work / "source"
        (source / "characters").mkdir(parents=True, exist_ok=True)
        for path in staging.rglob("*"):
            if path.is_file():
                path.replace(source / path.relative_to(staging))
        settings = staging / "catalog-settings.json"
        write_json(settings, {"assets": str(assets)})
        settings.replace(work / settings.name)
    return build


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("homecoming", type=Path, help="Homecoming client directory or its assets directory")
    args = parser.parse_args()
    root = args.homecoming.resolve()
    assets = root if (root / "issue24").is_dir() else root / "assets"
    if not (assets / "issue24/stage1a.pigg").is_file() or not (assets / "live/bin.pigg").is_file():
        parser.error("Expected assets/issue24/stage1a.pigg and assets/live/bin.pigg in a complete Homecoming client.")
    try:
        build = prepare(assets, WORK, decoder_modules(ROOT))
    except (OSError, ValueError, KeyError, ImportError, struct.error, zlib.error) as error:
        parser.exit(1, f"Homecoming preparation failed: {error}\n")
    print(f"Prepared Homecoming {build} character and flight previews in {WORK}.")


if __name__ == "__main__":
    main()
