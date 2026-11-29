"""Read local FFXI catalog metadata and preview player DAT motion in the library."""

from functools import cached_property, lru_cache
from hashlib import sha256
import json
import os
from pathlib import Path
import re
from shutil import copyfileobj
import struct
import subprocess
from tempfile import TemporaryDirectory
from zipfile import BadZipFile, ZipFile

import numpy as np
from PIL import Image, ImageOps

from preview_ffxi import (DD2_UNDERWEAR, FACING, FPS, clip_duration, combine_tracks, dd2_underwear, motion_keys, race_bones,
                          read_clip, source_materials, source_view)
from preview_geomancer import geomancer_effects, geomancer_motion
from preview_mesh import packed_mesh, rigid_vertices, source_mesh, static_dd2
from preview_motion import scene_html, source_pose
from viewer_materials import Material, data_uri, dd2_alpha_cutoffs, image_uri


from toolkit.ffxi_source import CAST_FAMILIES, FfxiMotions, RACES, ROM, name_key, normalize_dat, rows


XI_GEAR_SLOTS = ("face", "head", "body", "hands", "legs", "feet", "main", "sub", "range")


class FfxiLibrary(FfxiMotions):
    def __init__(self, library):
        self.library = library
        cache = library.args.work / "ffxi-cache"
        config = json.loads((library.args.work / "ffxi-settings.json").read_text(encoding="utf-8-sig"))
        dd2 = getattr(library.args, "dd2", None)
        if dd2 and cache.resolve().is_relative_to(dd2.resolve()):
            raise ValueError("Use an FFXI work directory outside both game installations.")
        super().__init__(config["game"], config["catalog"], config["converter"], cache, library.args.work)
        self.viewer = Path(config["viewer"]).expanduser().resolve() if config.get("viewer") else None
        self.viewer_process = None

    @cached_property
    def gear_tables(self):
        catalog = {}
        for race, (folder, _) in RACES.items():
            slots = {}
            for slot in XI_GEAR_SLOTS:
                path = self.lists / "PC" / folder / (slot.title() + ".csv")
                items = {}
                if path.is_file():
                    for row in rows(path):
                        if len(row) < 2 or not row[1] or not ROM.fullmatch(row[0]):
                            continue
                        dat = normalize_dat(row[0])
                        if (self.game / (dat + ".DAT")).is_file():
                            items.setdefault(dat, row[1])
                slots[slot] = items
            catalog[race] = slots
        return catalog

    @cached_property
    def main_swords(self):
        catalog = self.lists / "PC" / RACES["HumeMale"][0] / "Main.csv"
        result = set()
        sword = False
        for row in rows(catalog):
            if not row:
                continue
            if row[0].startswith("@"):
                sword = name_key(row[0][1:]) in {"sword", "swords"}
            if sword and ROM.fullmatch(row[0]):
                result.add(normalize_dat(row[0]))
        return result

    def gear_options(self, race, game, slot, query):
        if game == "FFXI":
            from retarget_equipment import TARGET_NAMES, eligible

            rows = [{"id": dat, "name": name,
                     "replacement": TARGET_NAMES.get(slot) if eligible(self, race, slot, dat) else None}
                    for dat, name in self.gear_tables[race][slot].items()]
        elif game == "DD2" and race == "HumeMale":
            rows = []
            for idx, asset in enumerate(self.library.catalog):
                if asset.game != "DD2":
                    continue
                if slot == "weapon":
                    match = asset.kind == "weapon"
                else:
                    match = (self.library.armor_regions.get(idx) == slot and
                             not re.search(r"_f\.mesh\.", asset.path, re.I))
                if match:
                    rows.append({"id": str(idx), "name": asset.label or Path(asset.path).name})
        else:
            raise ValueError("The DD2 equipment picker is available for Hume Male.")
        words = query.casefold().split()
        return sorted((row for row in rows if all(word in f"{row['name']} {row['id']}".casefold() for word in words)),
                      key=lambda row: row["name"].casefold())

    def mesh_look(self, race, outfit):
        if not outfit:
            return None
        tables = self.gear_tables[race]
        paths = []
        for slot in XI_GEAR_SLOTS:
            dat = outfit.get(slot)
            if dat and dat not in tables[slot]:
                raise ValueError("Select an installed FFXI item for this race and slot.")
            if not dat and slot in XI_GEAR_SLOTS[:6]:
                dat = next(iter(tables[slot]), None)
            if dat:
                paths.append(dat)
        return ",".join(paths)

    def sample_clip(self, race, dat, clip, family, look=None):
        groups = self.clip_groups(race, dat, family, look)[clip]
        phases = [combine_tracks(*files) if len(files) == 2 else read_clip(files[0]) for files in groups]
        durations = [clip_duration(gltf, binary) for gltf, binary in phases]
        if any(end <= 0 for end in durations) or sum(durations) > 30:
            raise ValueError("This preview supports FFXI clips up to 30 seconds.")
        cast = CAST_FAMILIES.get(family)
        stages = []
        world_parts = []
        position = 0
        for i, ((phase, data), duration) in enumerate(zip(phases, durations)):
            count = max(1, round(duration * FPS)) + (i == len(phases) - 1)
            times = np.arange(count) / FPS
            posed, _ = source_pose(phase, data, phase["animations"][0]["name"], times)
            world_parts.append(posed)
            name = f"Phase {i+1}"
            if cast and clip == "full":
                name = cast[2][i]
            elif family == "mn":
                name = cast[2][int(clip[-1])]
            stages.append({"name": name, "start": position, "end": position + count - 1})
            position += count
        world = np.concatenate(world_parts)
        gltf, binary = phases[0]
        path = groups[0][0]
        return gltf, binary, path, world, stages

    def clip_scene(self, race, dat, clip, family="", xi_outfit=None, dd2_outfit=None,
                   converted=True, idle=False, enhanced=False):
        look = self.mesh_look(race, xi_outfit or {})
        stages = []
        cast = CAST_FAMILIES.get(family)
        geomancer = family == "mn" and not idle
        if idle:
            dat = self.base_dats[RACES[race][0]]
            tracks = self.exports(race, dat, look, animation="idl0")
            path = next(iter(tracks.values()), None)
            if path is None:
                raise ValueError("The FFXI standing idle could not be decoded for this race.")
            gltf, binary = read_clip(path)
            world, _ = source_pose(gltf, binary, gltf["animations"][0]["name"], [0.0])
            if race == "HumeMale" and (xi_outfit or {}).get("main"):
                # The unarmed idle leaves the main weapon at the root. Place
                # the FFXI grip between the wrist and palm for this still pose.
                world[:, 5, :3, 3] = (world[:, 66, :3, 3] + world[:, 67, :3, 3]) / 2
        else:
            gltf, binary, path, world, stages = self.sample_clip(race, dat, clip, family, look)
        parts = source_mesh(gltf, binary, world, source_materials(gltf, path.parent))
        bones = race_bones(race, gltf["nodes"])
        mesh = packed_mesh([part.moved(part.vertices @ FACING.T) for part in parts])
        views = [source_view(race, world, bones, mesh)]
        note = f"{dat} · Standing idle" if idle else dat
        try:
            gender = "female" if race.endswith("Female") or race == "Mithra" else "male"
            if not idle and not {"Hip", "Head_0", "R_Arm_Upper", "L_Arm_Upper", "R_Leg_Upper", "L_Leg_Upper"} <= bones.keys():
                views.append(self.library.dd2_reference(gender))
                note += " · Source rig has insufficient joints for DD2 retargeting."
            else:
                from viewer_library import armor_region

                joints, body, head = self.library.base_model(gender)
                if idle:
                    motion = self.library.dd2_standing_idle
                    note += " · DD2: " + motion["source_clip"].split(" · ", 1)[1]
                else:
                    if geomancer:
                        source_gltf, source_binary, source_world, source_stages = gltf, binary, world, stages
                        if clip != "full":
                            source_gltf, source_binary, _, source_world, source_stages = self.sample_clip(
                                race, dat, "full", family, look)
                        release = next((stage["start"] for stage in source_stages if stage["name"] == "Release"),
                                       len(source_world))
                        offset = next(stage["start"] for stage in source_stages if stage["name"] == stages[0]["name"])
                        rest, _ = source_pose(source_gltf, source_binary, None, [0.])
                        motion = geomancer_motion(joints, source_gltf, race, rest[0],
                                                  source_world, self.library.dd2_standing_idle,
                                                  release, np.arange(offset, offset + len(world)))
                    else:
                        rest, _ = source_pose(gltf, binary, None, [0.])
                        motion = motion_keys(joints, rest[0], world, bones=bones, fit_ffxi_hands=True)
                armor, skins, weapon = self.target_outfit(dd2_outfit or {})
                replacements, sword, names, errors = ({}, None, [], [])
                if converted and race == "HumeMale":
                    replacements, sword, names, errors = self.converted_outfit(race, xi_outfit or {}, enhanced=enhanced)
                if replacements:
                    replaced_regions = {armor_region(self.library.dd2_origins[path]) for path in replacements}
                    # The FFXI chest DAT supplies the torso and sleeves together.
                    # DD2's stock padded clothing and arms can cover the conversion.
                    if "chest" in replaced_regions:
                        replaced_regions.update(("body", "arms"))
                    armor = [path for path in armor if armor_region(self.library.dd2_origins[path]) not in replaced_regions]
                    armor.extend(replacements)
                if not any(armor_region(self.library.dd2_origins[path]) == "body" for path in armor):
                    armor.insert(0, self.library.dd2_file(dd2_underwear(gender)))
                if idle:
                    label = "DD2 · Native idle" + (" · Converted equipment" if names else "")
                elif geomancer:
                    label = "DD2 · Geomancer Cast"
                else:
                    label = "DD2 · Converted equipment" if names else "DD2 · Experimental retarget"
                view, geometry, grip = self.library.dd2_preview(
                    lambda _: "", armor, joints, body, head,
                    [(motion, None)], label, skins=skins, replacements=replacements, match_head_skin=True,
                )
                if sword:
                    path, mesh, materials = sword
                    parts = static_dd2(self.library.reader, path, materials, data=mesh)
                    geometry.extend(part.moved(rigid_vertices(part.vertices, grip)) for part in parts)
                elif weapon:
                    asset, path = weapon
                    parts = self.library.static_model_geometry("DD2", path, asset.material)
                    geometry.extend(part.moved(rigid_vertices(part.vertices, grip)) for part in parts)
                target = {**{key: view[key] for key in ("label", "root", "positions")}, "mesh": packed_mesh(geometry)}
                if geomancer and (casting_fx := geomancer_effects(self.library, source_stages)):
                    target["geomancer"] = {**casting_fx, "offset": offset}
                    target["span"] = views[0]["span"] = 3.12
                views.append(target)
                if names:
                    note += " · DD2 equipment: " + ", ".join(names)
                    if enhanced:
                        note += " · Enhanced materials"
                if errors:
                    note += " · " + " · ".join(errors)
                if geomancer:
                    note += " · DD2 Geomancer casting preview"
                elif not idle and not names and not errors:
                    note += " · Experimental bone mapping. Some DATs split an action across several tracks."
        except (OSError, ValueError, KeyError, IndexError, RuntimeError, struct.error,
                np.linalg.LinAlgError, subprocess.SubprocessError) as error:
            note += f" · Animated DD2 preview unavailable ({error})"
            try:
                views.append(self.library.dd2_reference(gender))
            except (OSError, ValueError, KeyError, IndexError, RuntimeError, struct.error,
                    np.linalg.LinAlgError, subprocess.SubprocessError) as reference_error:
                note += f" · DD2 reference unavailable ({reference_error})"
        name = "Idle pose" if idle else cast[0] if cast else "Complete motion" if clip == "full" else clip
        return scene_html(name, FPS, list(range(len(world))), views,
                          heading=f"FFXI · {name}", note=note, stages=stages if geomancer or len(stages) > 1 else None)

    def world_scene(self, movement="idle"):
        if movement not in {"idle", "walk", "run"}:
            raise ValueError("Choose idle, walk or run for the world preview.")
        folder = self.library.args.work.parent / "ffxi-equipment"
        selection = folder / "world-preview-package.json"
        package_name = json.loads(selection.read_text(encoding="utf-8"))["package"]
        if not re.fullmatch(r"[a-zA-Z0-9_-]+\.zip", package_name):
            raise ValueError("The world preview needs a local equipment ZIP filename.")
        package = folder / package_name
        package = package.resolve(strict=True)
        if not package.is_relative_to(folder.resolve()):
            raise ValueError("The world preview ZIP must be inside the local equipment folder.")
        revision = package.stat()
        label, target, motion, views = self.world_package_pose(package, revision.st_mtime_ns, revision.st_size, movement)
        return scene_html(label, motion["fps"], motion["frames"], views, False,
                          heading=label + " · World preview", note="Offline lighting · " + target + " replacement PAK",
                          world=movement)

    @lru_cache(maxsize=2)
    def world_package_mesh(self, package, modified, size):
        from viewer_codecs import equipment_re, pak

        try:
            with ZipFile(package) as bundle, TemporaryDirectory(dir=package.parent) as scratch:
                manifest = json.loads(bundle.read("manifest.json"))
                if (manifest.get("source_slot") != "body" or manifest.get("source_race") != "HumeMale"
                        or not manifest.get("material_detail")):
                    raise ValueError("Choose an enhanced Hume Male chest replacement for this preview.")
                mesh_path, = (path for path in manifest["replaces"] if path.endswith(equipment_re.MESH_SUFFIX))
                mdf_path, = (path for path in manifest["replaces"] if path.endswith(equipment_re.MDF_SUFFIX))
                entry, = (n for n in bundle.namelist() if re.fullmatch(r"pak_mods/FFXI_[a-f0-9]+\.pak", n))
                local = Path(scratch) / "preview.pak"
                with bundle.open(entry) as source, local.open("wb") as out:
                    copyfileobj(source, out)
                archive = pak.Pak(local)

                def fetch(path):
                    payload = archive.read(path)
                    if sha256(payload).hexdigest() != manifest["sha256"].get(path):
                        raise ValueError("The world preview PAK failed resource verification.")
                    return payload

                mesh = fetch(mesh_path)
                materials = self.converted_materials(fetch, mdf_path, enhanced=True)
        except BadZipFile as error:
            raise ValueError("The world preview package is not a readable ZIP.") from error

        return manifest["item"], manifest["dd2_item"], self.library.dd2_file(mesh_path), mesh, materials

    @lru_cache(maxsize=3)
    def world_package_pose(self, package, modified, size, movement):
        label, target, path, mesh, materials = self.world_package_mesh(package, modified, size)
        resource = self.library.dd2_file("natives/stm/animation/ch/ch00/motlist/ch00_000_com.motlist.1057")
        expected = {"idle": "0", "walk": "100", "run": "200"}[movement] + f" · ch00_000_com_{movement}_loop"
        selected, = (row["key"] for row in self.library.native(resource, "list")["clips"]
                     if row["name"] == expected and row["key"])
        motion = self.library.native(resource, "sample", selected)
        joints, body, head = self.library.base_model("male")
        outfit = [self.library.dd2_file(DD2_UNDERWEAR), path]
        views = []
        for outfit_name, replacements in ((f"FFXI · {label} on DD2", {path: (mesh, materials)}),
                                          (f"DD2 · {target}", None)):
            view, geometry, _ = self.library.dd2_preview(
                lambda _: "", outfit, joints, body, head, [(motion, None)], outfit_name,
                replacements=replacements, match_head_skin=True,
            )
            views.append({"label": view["label"], "root": view["root"], "mesh": packed_mesh(geometry)})
        return label, target, motion, views

    @lru_cache(maxsize=8)
    def converted_piece(self, race, slot, dat, enhanced, source_revision):
        # The source revision invalidates this cache after a local DAT update.
        from retarget_equipment import encode_equipment

        def fetch(path):
            return self.library.dd2_file(path).read_bytes()

        _, files, manifest = encode_equipment(self, race, slot, dat, fetch,
                                              texture_size=4096 if enhanced else 0)
        mesh_path, mdf_path = manifest["replaces"]
        return self.library.dd2_file(mesh_path), files[mesh_path], self.converted_materials(
            files.__getitem__, mdf_path, enhanced=enhanced,
        )

    @staticmethod
    def converted_materials(read, mdf_path, *, enhanced):
        from viewer_codecs import equipment_re, mdf_re, tex

        materials = {}
        mdf = read(mdf_path)
        rows = mdf_re.read_mdf(mdf)
        for mat, cutoff in zip(rows, dd2_alpha_cutoffs(mdf, mdf_re, rows), strict=True):
            def texture(binding):
                path = mat.textures[binding].casefold()
                return tex.to_image(read(f"natives/stm/{path}{equipment_re.TEX_SUFFIX}"))

            albd = texture("BaseDielectricMap")
            mask = texture("AlphaTranslucentOcclusionCavityMap")
            image = albd.convert("RGB")
            if cutoff is not None:
                alpha = mask.getchannel("R")
                image.putalpha(alpha.point([255 if value / 255 >= cutoff else 0 for value in range(256)]))
            if enhanced:
                nrmr = texture("NormalRoughnessMap")
                surface = Image.merge("RGB", (ImageOps.invert(albd.getchannel("A")),
                                               nrmr.getchannel("A"), mask.getchannel("B")))
                materials[mat.name] = Material(
                    image=data_uri(image, lossless_webp=True),
                    normal=data_uri(nrmr.convert("RGB"), lossless_webp=True),
                    surface=data_uri(surface, lossless_webp=True),
                    studio_reflections=True,
                )
            else:
                materials[mat.name] = Material(image=image_uri(image, preserve_alpha=True), metallic=0)
        return materials

    def converted_outfit(self, race, outfit, *, enhanced=False):
        from retarget_equipment import eligible

        armor, sword, names, errors = {}, None, [], []
        for slot, dat in outfit.items():
            if not eligible(self, race, slot, dat):
                continue
            name = self.gear_tables[race][slot][dat]
            try:
                source = (self.game / (dat + ".DAT")).stat()
                path, mesh, materials = self.converted_piece(race, slot, dat, enhanced,
                                                              (source.st_mtime_ns, source.st_size))
                if slot == "main":
                    sword = (path, mesh, materials)
                else:
                    armor[path] = (mesh, materials)
                names.append(name)
            except (OSError, ValueError, KeyError, IndexError, RuntimeError, struct.error, subprocess.SubprocessError) as error:
                errors.append(f"{name} could not be converted for preview ({error}).")
        return armor, sword, names, errors

    def target_outfit(self, outfit):
        armor = []
        skins = {}
        weapon = None
        for slot, ref in outfit.items():
            asset, path, _ = self.library.selected_member(ref, "0", {"weapon"} if slot == "weapon" else {"armor"})
            if asset.game != "DD2" or (slot != "weapon" and self.library.armor_regions.get(int(ref)) != slot):
                raise ValueError("Select a DD2 item for the matching slot.")
            if slot == "weapon":
                weapon = (asset, path)
            else:
                armor.append(path)
                if asset.material:
                    skins[path] = asset.material
        return armor, skins, weapon

    def launch_viewer(self):
        if self.viewer is None or not self.viewer.is_file():
            raise ValueError("Set viewer in ffxi-settings.json to an installed XI Model Viewer executable.")
        if self.viewer_process and self.viewer_process.poll() is None:
            return {"started": False}
        self.viewer_process = subprocess.Popen([str(self.viewer)], cwd=self.viewer.parent,
                                               env={**os.environ, "FFXI_DIR": str(self.game),
                                                    "XI_GAME_DIR": str(self.game), "XI_CLI": str(self.converter)})
        return {"started": True}
