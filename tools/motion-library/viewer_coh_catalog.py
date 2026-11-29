"""Index and preview skeletal clips from the installed City of Heroes Homecoming client."""

from collections import defaultdict
from functools import cached_property, lru_cache
import json
import math
from pathlib import Path
import re
import struct
import sys
import zlib

import numpy as np
from scipy.spatial.transform import Rotation

from preview_coh import (BONES, BODY_LABELS, FACING, SOURCE, frame_view, limb_alignment,
                         native_parts, pose, relaxed_finger_tracks)
from preview_ffxi import dd2_underwear, motion_keys
from preview_motion import CHAINS, ROLES, scene_html, target_pose


ROOT = Path(__file__).resolve().parent
SETTINGS = ROOT / "work/coh-wing-flight/catalog-settings.json"
FPS = 30
PLAYER_ARC = "PLAYER.TXT"
ANIMATION_PREFIX = "player_library/animations/"
POWER_STAGES = (0, 2, 5, 6, 7, 8, 9)
IMPLICIT_BITS = {0, 6, 8, 19, 20}
GENERIC_WEAPON_BIT = 138
DECODE_ERRORS = (OSError, ValueError, IndexError, KeyError, struct.error, zlib.error)


@lru_cache(maxsize=1)
def decoder_modules():
    """Use the standalone local decoder checkouts without bundling their code."""
    tools = ROOT / ".local/cox-sidekick/tools"
    paths = (tools / "pigg-wrangler", tools / "bin-crawler", ROOT / ".local/coh-blender-tools")
    sys.path[:0] = [str(path) for path in paths if str(path) not in sys.path]
    from pigg_wrangler.pigg import PiggArchive
    from bin_crawler.parser._classes import parse_classes
    from bin_crawler.parser._reader import open_parse7
    from io_coh_anim.formats import anim_binary
    return PiggArchive, parse_classes, open_parse7, anim_binary


def records(reader):
    count = reader.read_u4()
    if count > reader.remaining() // 4:
        raise ValueError("Invalid Homecoming struct array count.")
    for _ in range(count):
        size = reader.read_u4()
        if size > reader.remaining():
            raise ValueError("Homecoming record extends beyond its container.")
        yield reader.sub_reader(size)
        reader.skip(size)


def anim_key(name):
    return name.replace("\\", "/").lower().removeprefix(ANIMATION_PREFIX).removesuffix(".anim")


def label(name):
    return name.replace("_", " ").title()


def sequencer_moves(reader):
    reader.read_u4()  # data block size
    for seq in records(reader):
        if seq.read_string().replace("\\", "/").upper().rsplit("/", 1)[-1] != PLAYER_ARC:
            continue
        seq.skip_struct_array()  # body types
        seq.skip_struct_array()  # interrupt groups
        moves, emotes = {}, defaultdict(set)
        for move in records(seq):
            name = move.read_string()
            move.skip(16)  # move rate, interpolation, priority, scale
            move.skip_struct_array()  # authored next and cycle links
            move.skip_struct_array()
            graphics = {}
            for gfx in records(move):
                body = gfx.read_string().lower()
                graphics[body] = [anim_key(anim.read_string()) for anim in records(gfx)]
            move.read_string()  # wind
            membership = move.read_string_array()
            for _ in range(6):
                move.read_string_array()  # remaining textual state/interrupt directives
            if (name.upper().startswith(("EMOTE_", "A_EMOTE_")) or
                    "<IRQEMOTESCOMBAT>" in membership and "<IRQEMOTESRIGHTHAND>" in membership
                    and "<IRQEMOTESLEFTHAND>" in membership and "<IRQEMOTESDUALHAND>" in membership):
                for body, clips in graphics.items():
                    if body in BODY_LABELS:
                        for clip in clips:
                            emotes[clip].add(label(name.removeprefix("A_").removeprefix("EMOTE_")))
            if move.remaining() != 216:
                raise ValueError("Unrecognized Homecoming player sequencer record layout.")
            # Compiled layout on 20261017_8623: nine 32-bit next/cycle slots,
            # then a count and 12 serialized 32-bit required state IDs.
            move.skip(4)  # flags
            index, next_count, cycle_count = (move.read_u4() for _ in range(3))
            if next_count > 4 or cycle_count > 5:
                raise ValueError("Invalid Homecoming sequencer transition count.")
            following = [move.read_u4() for _ in range(4)][:next_count]
            following += [move.read_u4() for _ in range(5)][:cycle_count]
            count = move.read_u4()
            if count > 12:
                raise ValueError("Invalid Homecoming sequencer state count.")
            bits = frozenset(move.read_u4() for _ in range(count))
            moves[index] = bits, graphics, following
        return moves, emotes
    raise ValueError("Homecoming PLAYER.TXT sequencer is unavailable.")


def power_states(reader, categories, known_bits):
    """Read the caster state arrays following the local power's VisualFX reference."""
    reader.read_u4()
    table_size = struct.unpack_from("<I", reader._data, reader._strtab_base - 4)[0]
    by_state = defaultdict(set)
    for power in records(reader):
        name = power.read_string()
        classes = categories.get(name.partition(".")[0].lower())
        if not classes:
            continue
        for pos in range(power.pos, power.pos + power.remaining() - 4, 4):
            offset = struct.unpack_from("<I", power._data, pos)[0]
            if not 0 < offset < table_size:
                continue
            source = power._strtab_base + offset
            if power._data[source - 1] != 0 or power._data[source:source + 5] != b"MENU/":
                continue
            probe = power.sub_reader(power.remaining())
            probe.skip(pos - power.pos)
            if not probe.read_string().lower().endswith(".pfx"):
                continue
            try:
                stages = [probe.read_u4_array() for _ in range(10)]
                if any(len(stage) > 32 or any(bit > 4096 for bit in stage) for stage in stages):
                    continue
                fx = [probe.read_u4() for _ in range(16)]
                if any(value and (value >= table_size or
                                  power._data[power._strtab_base + value - 1] != 0) for value in fx):
                    continue
                modes = probe.read_u4_array()
                if len(modes) > 32 or any(bit > 4096 for bit in modes):
                    continue
            except ValueError:
                continue
            for stage in [*map(stages.__getitem__, POWER_STAGES), []]:
                state = frozenset(stage + modes)
                if (state & known_bits) - IMPLICIT_BITS:
                    by_state[state].update(classes)
            # The first validated PFX is VisualFX. Later references belong to
            # tint and costume variants of the same power.
            break
    return by_state


def archetype_mapping(states, moves):
    """Associate player motion files through caster states and move transitions."""
    state_index = defaultdict(list)
    for state, classes in states.items():
        for bit in state - IMPLICIT_BITS:
            state_index[bit].append((state, classes))
    assignments = defaultdict(set)
    # A weapon-ready state alone is shared by unrelated powers. Match a
    # specific caster state first, then follow the compiled move chain.
    for index, (bits, _, _) in moves.items():
        required = bits - IMPLICIT_BITS
        distinguishing = required - {GENERIC_WEAPON_BIT}
        if not distinguishing:
            continue
        pivot = min(distinguishing, key=lambda bit: len(state_index.get(bit, ())))
        classes = set().union(*(matches for state, matches in state_index.get(pivot, ()) if required <= state))
        if not classes:
            continue
        seen, pending = set(), [index]
        while pending:
            next_move = pending.pop()
            if next_move in seen or next_move not in moves:
                continue
            seen.add(next_move)
            next_bits, graphics, following = moves[next_move]
            if next_move != index and not (next_bits & (required | {GENERIC_WEAPON_BIT})):
                continue
            for body, clips in graphics.items():
                if body in BODY_LABELS:
                    for key in clips:
                        assignments[key].update(classes)
            pending.extend(following)
    return {key: sorted(values, key=str.casefold) for key, values in assignments.items()}


def decode_animation(data, decoder):
    # Homecoming stores a variable-size hierarchy before the track table.
    # Give the standalone decoder the fixed-width hierarchy it expects
    # without reading track headers or keys as nonexistent links.
    hierarchy = struct.unpack_from("<I", data, 540)[0]
    if hierarchy:
        tracks = struct.unpack_from("<I", data, 524)[0]
        size = 4 + decoder.BONES_ON_DISK * decoder.SIZEOF_BONE_LINK
        actual = tracks - hierarchy
        if not 4 <= actual <= size or hierarchy >= len(data) or tracks > len(data) or (actual - 4) % 12:
            raise ValueError("Invalid Homecoming animation hierarchy size.")
        if actual < size:
            links = struct.pack("<iii", -1, -1, -1) * ((size - actual) // 12)
            updated = bytearray(data)
            struct.pack_into("<I", updated, 540, len(updated))
            updated.extend(data[hierarchy:tracks])
            updated.extend(links)
            data = updated
    return decoder._parse_anim(data)


def decoded_tracks(animation):
    return {str(track.bone_id): [track.rotations, track.positions] for track in animation.bone_tracks}


def decoded_rig(animation):
    parents = {}

    def visit(bone, parent):
        while bone != -1:
            if not 0 <= bone < len(animation.hierarchy.bones) or bone in parents or animation.hierarchy.bones[bone].id != bone:
                raise ValueError("Invalid Homecoming skeleton hierarchy.")
            parents[bone] = parent
            link = animation.hierarchy.bones[bone]
            visit(link.child, bone)
            bone = link.next

    visit(animation.hierarchy.root, None)
    return {"parents": parents, "tracks": decoded_tracks(animation)}


@lru_cache(maxsize=3)
def player_character(body):
    path = SOURCE / "characters" / f"{body}.json"
    return json.loads(path.read_text(encoding="utf-8")) if path.is_file() else None


def matching_body_bones(rig, reference):
    expected = {int(bone): parent for bone, parent in reference["parents"].items()}
    return {name: bone for name, bone in BONES.items()
            if bone in expected and bone in rig["parents"] and expected[bone] == rig["parents"][bone]}


class CohCatalog:
    def __init__(self, assets):
        self.assets = assets

    @cached_property
    def archives(self):
        pigg, _, _, _ = decoder_modules()
        return {(layer, path.name.lower()): pigg(path)
                for layer in ("issue24", "live") for path in sorted((self.assets / layer).glob("*.pigg"))}

    @cached_property
    def clips(self):
        result = {}
        for archive in self.archives.values():
            for entry in archive.entries:
                if entry.path.lower().endswith(".anim"):
                    result[anim_key(entry.path)] = (archive, entry)
        return result

    @lru_cache(maxsize=24)
    def animation(self, key):
        archive, entry = self.clips[key]
        return decode_animation(archive.extract(entry), decoder_modules()[3])

    def rig_for(self, key, action):
        base = action
        visited = {key}
        while base.hierarchy is None:
            base_key = anim_key(base.base_anim_name)
            if base_key in visited or base_key not in self.clips:
                raise ValueError("The client archive has no matching skeleton.")
            base = self.animation(base_key)
            visited.add(base_key)
        return decoded_rig(base)

    @cached_property
    def player_sequences(self):
        _, _, open_parse7, _ = decoder_modules()
        archive = self.archives["live", "bin_sequencers.pigg"]
        return sequencer_moves(open_parse7(archive.extract("bin/sequencers.bin")))

    @cached_property
    def classification(self):
        _, parse_classes, open_parse7, _ = decoder_modules()

        def read(archive, filename):
            return self.archives["live", archive + ".pigg"].extract("bin/" + filename + ".bin")

        categories = defaultdict(set)
        archetypes = []
        for row in parse_classes(read("bin", "classes")):
            name = row.name.removeprefix("Class_").replace("_", " ")
            archetypes.append(name)
            for group in (row.primary_category, row.secondary_category, row.epic_pool_category):
                if group:
                    categories[group.lower()].add(name)
        for group in ("pool", "inherent", "incarnate", "temporary_powers"):
            categories[group].add("Shared powers")
        moves, _ = self.player_sequences
        known_bits = set().union(*(bits for bits, _, _ in moves.values()))
        states = power_states(open_parse7(read("bin_powers", "powers")), categories, known_bits)
        if len(states) < 10:
            raise ValueError("Homecoming power state table could not be verified.")
        return sorted(archetypes, key=str.casefold), archetype_mapping(states, moves)

    def rows(self):
        try:
            archetypes, assignments = self.classification
            warning = ""
        except DECODE_ERRORS as error:
            archetypes, assignments = [], {}
            warning = f"Archetype filters unavailable. {error}"
        try:
            _, emotes = self.player_sequences
        except DECODE_ERRORS:
            emotes = {}
        clips = []
        for key in sorted(self.clips):
            body, _, name = key.partition("/")
            if not name:
                body, name = "", body
            group = body if body in BODY_LABELS else "other"
            clips.append({"key": key, "name": label(name), "rig": body, "body": group,
                          "archetypes": assignments.get(key, []), "emotes": sorted(emotes.get(key, ()))})
        build = self.archives["live", "bin.pigg"].extract("data.ver").decode("ascii").strip()
        return {"clips": clips, "archetypes": archetypes, "build": build, "warning": warning}

    def scene(self, library, key):
        if key not in self.clips:
            raise ValueError("Unknown Homecoming animation.")
        try:
            action = self.animation(key)
            rig = self.rig_for(key, action)
            if not math.isfinite(action.length) or action.length < 0:
                raise ValueError("Invalid Homecoming clip duration.")
            ticks = np.arange(int(action.length) + 1, dtype=float)
            if action.length > ticks[-1]:
                ticks = np.append(ticks, action.length)
            frames = pose(rig, {"tracks": decoded_tracks(action)}, ticks)
            body = key.partition("/")[0]
            character = player_character(body) if body in BODY_LABELS else None
            view, native_geometry, target_bind = {}, [], None
            if character:
                bind = character["anim"]["rest"]
                if set(map(int, bind["parents"])).issubset(rig["parents"]):
                    rest = pose(bind, bind, [0])[0]
                    scale = .9667 / rest[0, 1, 3]
                    native_geometry = native_parts(character["geo"], rest, frames[:, :len(rest)], scale)
                    frame_view(view, native_geometry, [])
                expected_parents = {int(bone): parent for bone, parent in bind["parents"].items()}
                mapped_bones = set(BONES.values()) | {13, 14, 15, 16, 21, 22}
                if all(bone in expected_parents and bone in rig["parents"] and
                       expected_parents[bone] == rig["parents"][bone] for bone in mapped_bones):
                    target_bind = bind
            reference = character or player_character("male")
            bones = matching_body_bones(rig, reference["anim"]["rest"]) if reference else {}
            core = {name for name in BONES if not name.endswith("_Toes")}
            if not native_geometry:
                extent = float(np.max(np.ptp(frames[0, list(rig["parents"]), :3, 3], axis=0)))
                scale = 1.65 / max(extent, .001)
            points = frames[..., :3, 3] @ FACING.T * scale
            root = next(bone for bone, parent in rig["parents"].items() if parent is None)
            if not native_geometry:
                rest_points = points[0, list(rig["parents"])]
                points[:, :, 1] -= rest_points[:, 1].min() - .08
            base_motion = points[:, root] - points[0, root]
            title = label(key.rsplit("/", 1)[-1])
            view.update(label=f"Homecoming · {BODY_LABELS.get(body, label(body))}",
                        root=base_motion.round(5).tolist(), positions=points.round(5).tolist(),
                        chains=[["Joint", [bone] if parent is None else [parent, bone]]
                                for bone, parent in rig["parents"].items()])
            archive, entry = self.clips[key]
            path = Path(archive.pigg_path)
            provenance = f"{path.parent.name}/{path.name} · {entry.path}"
            views = [view]
            if target_bind is not None or core <= bones.keys():
                try:
                    target = dd2_comparison(library, body, rig, target_bind, frames, title, base_motion / scale,
                                            bones=bones, seat_neck=key.endswith("/emote_dance_billyjeans"))
                    views.append(target)
                    for dimension in ("height", "span"):
                        view[dimension] = target[dimension] = max(view.get(dimension, 0), target[dimension])
                except (*DECODE_ERRORS, RuntimeError) as error:
                    provenance += f" · DD2 preview unavailable ({error})"
            if len(views) == 1:
                try:
                    views.append(library.dd2_reference("female" if body == "fem" else "male"))
                    provenance += " · DD2 reference for this source rig."
                except (*DECODE_ERRORS, RuntimeError) as error:
                    provenance += f" · DD2 reference unavailable ({error})"
            return scene_html(title, FPS, ticks.tolist(), views, skeletal=False, note=provenance)
        except DECODE_ERRORS as error:
            raise ValueError(f"Could not preview {key}. {error}") from error


def retarget_player_motion(joints, source_rig, bind, source_frames, title, *, seat_neck=False):
    source_rest = pose(source_rig, source_rig, [0.])[0]
    motion = motion_keys(joints, source_rest, source_frames, bones=BONES, facing=FACING,
                         label=title, alignment=limb_alignment(joints, source_rest))
    relaxed_finger_tracks(joints, motion, source_frames, source_rest, bind)
    world, indices = target_pose(joints, motion)
    rotation = Rotation.from_matrix(world[..., :3, :3].reshape(-1, 3, 3)).as_matrix()
    rotation = rotation.reshape(world.shape[:2] + (3, 3))
    bind_world = np.asarray([joint["world_matrix"] for joint in joints]).reshape(-1, 4, 4).transpose(0, 2, 1)
    source = source_frames[..., :3, 3] @ FACING.T

    # DD2 has one more joint in both the spine and the neck. Follow the
    # source joint directions and retain the transferred head orientation.
    for joint_name, child_name, start, end in (
        ("Spine_0", "Spine_1", "Hip", "Spine_0"),
        ("Spine_1", "Spine_2", "Spine_0", "Spine_2"),
        ("Spine_2", "Neck_0", "Spine_2", "Neck_0"),
        ("Neck_0", "Neck_1", "Neck_0", "Head_0"),
        ("Neck_1", "Head_0", "Neck_0", "Head_0"),
    ):
        index, child = indices[joint_name], indices[child_name]
        axis = world[:, child, :3, 3] - world[:, index, :3, 3]
        desired = source[:, BONES[end]] - source[:, BONES[start]]
        if seat_neck and start == "Neck_0":
            chest = indices["Spine_2"]
            collar, head = (indices[name] for name in ("Neck_0", "Head_0"))
            neutral = bind_world[head, :3, 3] - bind_world[collar, :3, 3]
            neutral /= np.linalg.norm(neutral)
            bind_chest = Rotation.from_matrix(bind_world[chest, :3, :3]).as_matrix()
            supported = rotation[:, chest] @ (bind_chest.T @ neutral)
            direction = desired / np.maximum(np.linalg.norm(desired, axis=1, keepdims=True), 1e-8)
            desired = .86 * supported + .14 * direction
        for frame in np.flatnonzero(np.linalg.norm(desired, axis=1) > 1e-6):
            swing, _ = Rotation.align_vectors([desired[frame]], [axis[frame]])
            rotation[frame, index] = swing.as_matrix() @ rotation[frame, index]

    ids = {row["id"]: i for i, row in enumerate(joints)}
    tracks = {track["joint"]: track for track in motion["tracks"]}
    for name in ("Spine_1", "Neck_1"):
        tracks[name] = {"joint": name}
        motion["tracks"].append(tracks[name])
    for name, track in tracks.items():
        index = indices[name]
        parent = ids[joints[index]["parent"]]
        relative = rotation[:, parent].transpose(0, 2, 1) @ rotation[:, index]
        quaternions = Rotation.from_matrix(relative).as_quat()
        signs = np.where(np.sum(quaternions[1:] * quaternions[:-1], axis=1) < 0, -1, 1)
        quaternions[1:] *= np.cumprod(signs)[:, None]
        track["rotation"] = quaternions.tolist()

    neck_id, head_id = BONES["Neck_0"], BONES["Head_0"]
    scale = joints[indices["Hip"]]["world_matrix"][13] / source_rest[BONES["Hip"], 1, 3]
    desired_length = scale * np.linalg.norm(source[:, head_id] - source[:, neck_id], axis=1)
    offsets = [np.asarray(joints[indices[name]]["local_matrix"][12:15]) for name in ("Neck_1", "Head_0")]
    # Keep the head seated on the DD2 shoulders during the deepest bends.
    ratio = np.full(len(source), .68) if seat_neck else np.clip(
        desired_length / sum(np.linalg.norm(offset) for offset in offsets), .52, 1.)
    for name, offset in zip(("Neck_1", "Head_0"), offsets, strict=True):
        tracks[name]["translation"] = (ratio[:, None] * offset).tolist()
    return motion, scale


def dd2_comparison(library, body, source_rig, bind, source_frames, title, source_displacement, *,
                   bones=None, seat_neck=False):
    gender = "female" if body == "fem" else "male"
    joints, body_mesh, head = library.base_model(gender)
    if bind is not None:
        motion, scale = retarget_player_motion(joints, source_rig, bind, source_frames, title, seat_neck=seat_neck)
    else:
        rest = pose(source_rig, source_rig, [0.])[0]
        hip_height = rest[bones["Hip"], 1, 3]
        if hip_height <= 1e-6:
            raise ValueError("Source rig has no standing hip height.")
        motion = motion_keys(joints, rest, source_frames, bones=bones, facing=FACING, label=title)
        scale = next(joint["world_matrix"][13] for joint in joints if joint["name"] == "Hip") / hip_height

    clothing = library.dd2_file(dd2_underwear(gender))
    view, geometry, _ = library.dd2_preview(lambda _: "", [clothing], joints, body_mesh, head,
                                           [(motion, None)], f"DD2 retarget · {gender.title()}",
                                           match_head_skin=True)
    view.pop("between_palms", None)
    view.pop("equipment", None)
    view["root"] = (source_displacement * scale).round(5).tolist()
    view["chains"] = [[name, [ROLES.index(role) for role in chain]] for name, chain in CHAINS]
    frame_view(view, geometry, [])
    return view


@lru_cache(maxsize=1)
def catalog():
    if not SETTINGS.is_file():
        return None
    assets = Path(json.loads(SETTINGS.read_text(encoding="utf-8-sig"))["assets"]).expanduser().resolve()
    if not (assets / "live/bin.pigg").is_file():
        return None
    try:
        decoder_modules()
    except ImportError:
        return None
    return CohCatalog(assets)
