"""Local index and on-demand native animation previews for Bless Online Steam build 3910747."""
from functools import lru_cache
import html
import json
import os
from pathlib import Path
import re
import struct
import subprocess
from threading import Lock

import numpy as np

from preview_bless import BONE, DISPLAY, KEY, array, chunks, clip_data, local_matrices, mesh_view, name, sequences, target_view
from preview_motion import scene_html, world_matrices


ROOT = Path(__file__).resolve().parent
WORK = ROOT / "work/bless-online-probe"
BUILD = "3910747"
INDEX_VERSION = 5
PAGE_SIZE = 100
SETTINGS = WORK / "source-settings.json"
PLAYER = re.compile(r"^AN_PC_(Hum|Elf|Lup|Mas|Pan|Sir|Wit)[a-z]*_([FM])(?:_|$)", re.I)
RACES = {"hum": "HumH", "elf": "ElfF", "lup": "Lups", "mas": "Masq",
         "pan": "Pant", "sir": "Sire", "wit": "WitC"}
RACE_LABELS = {"hum": "Human", "elf": "Elf", "lup": "Lupus", "mas": "Mascu",
               "pan": "Pantera", "sir": "Siren", "wit": "Wit"}
WEAPON_SETS = {
    "OSW_SHI": ("Guardian", "Sword and shield"), "OSW_SLD": ("Guardian", "Sword and shield"),
    "MAC_SHI": ("Paladin", "Mace and shield"), "MAC_SLD": ("Paladin", "Mace and shield"),
    "TAX": ("Berserker", "Two-handed axe"), "SSW_SSW": ("Assassin", "Dual blades"),
    "BOW": ("Ranger", "Bow"), "WND": ("Mage", "Wand"),
    "STF": ("Mystic", "Staff"), "ORB": ("", "Orb"),
}
SKILL_CODE = re.compile(r"^sk[_-]?(\d+)(?=$|[_-])", re.I)
INDEX_LOCK = Lock()
EXPORT_LOCK = Lock()


def source_path(variable, key, default=None):
    value = os.environ.get(variable)
    if not value and SETTINGS.is_file():
        value = json.loads(SETTINGS.read_text(encoding="utf-8-sig")).get(key)
    return Path(value).expanduser().resolve() if value else default


def cooked_root():
    source = source_path("BLESS_ONLINE_ROOT", "game")
    if source is None:
        raise ValueError("Configure Bless Online in work/bless-online-probe/source-settings.json.")
    path = source / "BLGame/CookedContent"
    if not path.is_dir():
        raise ValueError(f"Bless Online packages not found in {path}. Set BLESS_ONLINE_ROOT to the Steam installation folder.")
    return path.resolve()


def package_metadata(path):
    """Read standard little-endian UE3 export tables and leading property tags."""
    with path.open("rb") as stream:
        head = stream.read(256)
        if len(head) < 64 or struct.unpack_from("<I", head)[0] != 0x9E2A83C1:
            raise ValueError("Unrecognized package tag")
        version, licensee = struct.unpack_from("<HH", head, 4)
        if (version, licensee) != (864, 9):
            raise ValueError(f"Unsupported package version {version}/{licensee}")
        folder, = struct.unpack_from("<i", head, 12)
        offset = 20 + (folder if folder >= 0 else -folder * 2)
        nc, no, ec, eo, ic, io, deps = struct.unpack_from("<7i", head, offset)
        if not (0 <= nc <= 2_000_000 and 0 <= ec <= 2_000_000 and 0 <= ic <= 2_000_000):
            raise ValueError("Invalid table counts")
        if not nc or not ec:
            return [], []
        if not 0 < no <= io <= eo <= deps <= path.stat().st_size:
            raise ValueError("Unexpected package table layout")
        stream.seek(no)
        data = stream.read(io - no)
        if b"AnimSequence\0" not in data and "AnimSequence\0".encode("utf-16le") not in data:
            return [], []
        names = []
        pos = 0
        for _ in range(nc):
            length, = struct.unpack_from("<i", data, pos)
            size = length if length >= 0 else -2 * length
            names.append(data[pos + 4:pos + 4 + size].decode(
                "utf-8" if length >= 0 else "utf-16le", errors="replace").rstrip("\0"))
            pos += 12 + size

        def fname(index, instance):
            return names[index] + (f"_{instance - 1}" if instance else "")

        stream.seek(io)
        data = stream.read(deps - io)
        imports = [fname(*struct.unpack_from("<2i", data, i * 28 + 20)) for i in range(ic)]
        exports = []
        pos = eo - io
        for _ in range(ec):
            cls, _, outer, idx, instance, _, _, _, size, start, _, net = struct.unpack_from("<12i", data, pos)
            exports.append((cls, outer, fname(idx, instance), size, start))
            pos += 68 + 4 * net

        def class_name(ref):
            if ref < 0:
                return imports[-ref - 1]
            return exports[ref - 1][2] if ref else ""

        def property_prefix(prop, kind):
            if prop in names and kind in names:
                return struct.pack("<4i", names.index(prop), 0, names.index(kind), 0)
            return None

        sequence_tag = property_prefix("SequenceName", "NameProperty")
        sets_tag = property_prefix("Sequences", "ArrayProperty")
        additive_tag = property_prefix("bIsAdditive", "BoolProperty")
        base_tag = property_prefix("AdditiveRefName", "NameProperty")

        def name_property(raw, tag):
            if tag:
                pos = raw.find(tag + struct.pack("<2i", 8, 0))
                if 0 <= pos <= len(raw) - 32:
                    idx, instance = struct.unpack_from("<2i", raw, pos + 24)
                    if 0 <= idx < len(names) and 0 <= instance <= 1_000_000:
                        return fname(idx, instance)
            return None
        owners = {}
        meshes = []
        candidates = []
        for index, (cls, outer, obj, size, start) in enumerate(exports, 1):
            kind = class_name(cls)
            if kind == "SkeletalMesh":
                meshes.append(obj)
            elif kind == "AnimSequence" and not obj.startswith("Default__"):
                candidates.append((index, outer, obj, size, start))
            elif kind == "AnimSet" and sets_tag:
                stream.seek(start)
                raw = stream.read(min(size, 262144))
                pos = raw.find(sets_tag)
                if pos >= 0 and pos + 28 <= len(raw):
                    length, array_index, count = struct.unpack_from("<3i", raw, pos + 16)
                    if array_index == 0 and length == 4 + 4 * count and 0 <= count <= (len(raw) - pos - 28) // 4:
                        for ref, in struct.iter_unpack("<i", raw[pos + 28:pos + 28 + 4 * count]):
                            owners.setdefault(ref, obj)

        results = []
        for index, outer, obj, size, start in candidates:
            owner = owners.get(index)
            if owner is None and 0 < outer <= len(exports) and class_name(exports[outer - 1][0]) == "AnimSet":
                owner = exports[outer - 1][2]
            raw = b""
            if start >= deps and size >= 32:
                stream.seek(start)
                raw = stream.read(min(size, 4096))
            title = name_property(raw, sequence_tag)
            flag = raw.find(additive_tag + bytes(8)) if additive_tag else -1
            additive = 0 <= flag < len(raw) - 24 and raw[flag + 24] == 1
            base_clip = name_property(raw, base_tag) if additive else None
            results.append((index, title or obj, owner, title is not None, additive, base_clip))
        return results, meshes


def localized_labels(root, table):
    path = root.parent / "Localization/ENG" / f"{table}.ENG"
    if not path.is_file():
        return {}
    pattern = re.compile(rf"^\$\*{table}-(.+?)-local_name=(.+)$", re.I | re.M)
    raw = path.read_bytes()
    encoding = "utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig"
    return {match[1].casefold(): match[2].strip()
            for match in pattern.finditer(raw.decode(encoding, errors="replace")) if match[2].strip()}


def describe(row, stem, skills, actions):
    name = row["name"]
    key = name.casefold()
    player = PLAYER.match(stem)
    race = body = job = weapon = ""
    set_name = row["set"] or ""
    if player:
        race = RACE_LABELS[player[1].lower()]
        body = "Female" if player[2].upper() == "F" else "Male"
        set_body = PLAYER.match(set_name)
        if set_body:
            suffix = set_name[set_body.end():].upper().removesuffix("_AS")
            suffix = suffix.removesuffix("_FACIAL")
            job, weapon = WEAPON_SETS.get(suffix, ("", ""))
    # Common motion names also occur as unrelated localization keys.
    skill = skills.get(key, "") if "_" in key else ""
    action = actions.get(key, "")
    code = SKILL_CODE.match(key)
    if row["additive"]:
        kind = "Additive"
    elif "facial" in set_name.casefold():
        kind = "Facial"
    elif key.startswith("sc-") or action:
        kind = "Emotes & actions"
    elif skill or code or key.startswith(("skill", "sk_")) or "_sk_" in key:
        kind = "Skills"
    elif "mount" in key or "ride" in key:
        kind = "Mounts & riding"
    elif key.startswith(("walk", "run", "sprint", "dash", "jump", "idle", "swim", "combat_walk", "turn", "fall", "fly")):
        kind = "Movement & idle"
    elif key.startswith(("atk", "attack", "dmg", "hit", "down", "dead", "die", "get_up", "def", "guard", "parry", "block")):
        kind = "Combat & reactions"
    else:
        kind = "Other"
    display = skill or action or name
    if not skill and code:
        display = "Skill " + code[1].zfill(2) + name[code.end():].replace("_", " ")
    return {**row, "race": race, "body": body, "class": job, "weapon": weapon, "kind": kind,
            "skill": skill, "display": display,
            "default": stem.casefold() == "an_pc_hum_m" and set_name.casefold() == "an_pc_hum_m_as" and key == "idle"}


def build_index(root):
    rows, packages, skipped, references = [], {}, {}, {}
    scanned = 0
    skills = {**localized_labels(root, "PCSkillInfo"), **localized_labels(root, "NPCSkillInfo")}
    actions = {**localized_labels(root, "SocialActionInfo"), **localized_labels(root, "VoluntaryActionInfo")}
    for path in sorted(root.rglob("*")):
        if path.suffix.lower() not in {".upk", ".umap", ".u"} or not path.is_file():
            continue
        scanned += 1
        package = path.relative_to(root).as_posix()
        if path.stem.casefold().endswith("_referencebody"):
            references[path.stem.casefold()] = package
        try:
            sequences_found, meshes = package_metadata(path)
        except (OSError, ValueError, IndexError, struct.error) as error:
            skipped[package] = str(error)
            continue
        if not sequences_found:
            continue
        packages[package] = meshes
        family = "Player" if PLAYER.match(path.stem) else "NPC" if "_NPC_" in path.stem.upper() else "Other"
        rows.extend(describe({"id": f"{package}:{idx}", "name": title, "package": package, "set": owner,
                              "family": family, "named": named, "additive": additive, "base": base},
                             path.stem, skills, actions)
                    for idx, title, owner, named, additive, base in sequences_found)
    rows.sort(key=lambda row: (row["name"].casefold(), row["package"].casefold(), row["id"]))
    return {"version": INDEX_VERSION, "root": str(root), "build": BUILD, "rows": rows,
            "packages": packages, "references": references, "scanned": scanned, "skipped": skipped}


@lru_cache(maxsize=1)
def index():
    with INDEX_LOCK:
        return read_index(cooked_root())


@lru_cache(maxsize=1)
def read_index(root):
    WORK.mkdir(parents=True, exist_ok=True)
    path = WORK / "library-index.json"
    if path.is_file():
        data = json.loads(path.read_text(encoding="utf-8"))
        if (data.get("version"), data.get("root"), data.get("build")) == (INDEX_VERSION, str(root), BUILD):
            return data, {row["id"]: row for row in data["rows"]}
    data = build_index(root)
    temp = path.with_name(f"library-index-{os.getpid()}.tmp")
    temp.write_text(json.dumps(data, separators=(",", ":")), encoding="utf-8")
    temp.replace(path)
    return data, {row["id"]: row for row in data["rows"]}


def catalog(query="", family="", page=0, *, race="", body="", job="", kind="", order=""):
    data, _ = index()
    terms = query.casefold().split()
    filters = {"family": family, "race": race, "body": body, "class": job, "kind": kind}
    rows = []
    for row in data["rows"]:
        if any(value and row[field] != value for field, value in filters.items()):
            continue
        if terms:
            search = " ".join(str(row[field] or "") for field in
                              ("name", "display", "package", "set", "race", "body", "class", "weapon", "kind")).casefold()
            if not all(term in search for term in terms):
                continue
        rows.append(row)
    if order in {"skill", "class", "race", "kind", "name"}:
        field = "display" if order == "skill" else order
        rows.sort(key=lambda row: (order == "skill" and row["kind"] != "Skills",
                                   order == "skill" and not row["skill"],
                                   order == "skill" and not SKILL_CODE.match(row["name"]),
                                   not row[field], row[field].casefold(), row["display"].casefold()))
    else:
        rows.sort(key=lambda row: (not row["default"], row["display"].casefold()))
    start = page * PAGE_SIZE
    choices = {field: sorted({row[field] for row in data["rows"] if row[field]})
               for field in ("race", "body", "class", "kind")}
    return {"rows": rows[start:start + PAGE_SIZE], "count": len(rows), "total": len(data["rows"]),
            "pageSize": PAGE_SIZE, "build": BUILD, "scanned": data["scanned"], "choices": choices,
            "skipped": len(data["skipped"])}


def exported(root, package, target, suffix):
    import hashlib

    exe = source_path("BLESS_UMODEL", "decoder", WORK / "umodel/umodel_64.exe")
    token = hashlib.sha256(f"{package}\0{target}\0{suffix}".encode()).hexdigest()[:20]
    out = WORK / "library-exports" / token
    source = root / package
    stamp = out / "complete.json"
    signature = [str(source), source.stat().st_mtime_ns, source.stat().st_size]
    with EXPORT_LOCK:
        if stamp.is_file() and json.loads(stamp.read_text(encoding="utf-8")) == signature:
            return sorted(out.rglob(f"*.{suffix}"))
        if not exe.is_file():
            raise ValueError("The local UE Viewer decoder is missing. Set BLESS_UMODEL to its executable.")
        out.mkdir(parents=True, exist_ok=True)
        log = out / "export.log"
        with log.open("wb") as capture:
            result = subprocess.run([str(exe), "-export", "-notex", "-nostat", f"-path={root}",
                                     f"-out={out}", str(source), *([target] if target else [])],
                                    cwd=out, stdout=capture, stderr=subprocess.STDOUT, timeout=180,
                                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        files = sorted(out.rglob(f"*.{suffix}"))
        if result.returncode or not files:
            raise ValueError(f"UE Viewer could not decode {target or source.stem} (see {log.relative_to(ROOT)}).")
        stamp.write_text(json.dumps(signature), encoding="utf-8")
        return files


def mesh_candidates(data, row):
    package = row["package"]
    stem = Path(package).stem
    player = PLAYER.match(stem)
    if player:
        family, gender = player.groups()
        ref = f"AN_PC_{RACES[family.lower()]}_{gender.upper()}"
        ref_path = data["references"].get(f"{ref}_referencebody".lower())
        if ref_path:
            yield ref_path, f"{ref}_Refer"
    meshes = data["packages"][package]
    for mesh in sorted(meshes, key=lambda value: ("_SK_ATR" not in value.upper(), value))[:4]:
        yield package, mesh


def tracks_scene(animation, clip, package, reference=None):
    """Show decoded local translations and rotations when no matching rig is available."""
    blocks = chunks(animation)
    info = clip_data(blocks, clip)
    bones = [name(row[0]) for row in BONE.iter_unpack(blocks["BONENAMES"][2])]
    start = info["first"] * info["bones"]
    keys = array(blocks, "ANIMKEYS", KEY)[start:start + info["frames"] * info["bones"]]
    keys = keys.reshape(info["frames"], info["bones"])
    values = json.dumps({"fps": info["fps"], "bones": bones, "position": keys["position"].round(5).tolist(),
                         "rotation": keys["quaternion"].round(5).tolist()}).replace("<", "\\u003c")
    comparison = ""
    if reference:
        preview = scene_html("Reference pose", info["fps"], [0], [reference], skeletal=False)
        comparison = f'<iframe title="DD2 reference" srcdoc="{html.escape(preview, quote=True)}"></iframe>'
    return f"""<!doctype html><meta charset="utf-8"><title>{html.escape(clip)}</title>
<style>body{{background:#161d28;color:#e9edf5;font:15px system-ui;padding:16px}}
button,select,input{{margin:8px}} pre{{line-height:1.8}}
main{{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(320px,100%),1fr));gap:12px}}
iframe{{border:0;width:100%;min-height:550px}}</style>
<h1>{html.escape(clip)}</h1><p>{html.escape(package)}</p>
<main><section><p>Original decoded joint channels</p>
<label>Joint <select id="joint"></select></label>
<button id="play" type="button">Pause</button><label>Frame <input id="frame" type="range" min="0" value="0"></label>
<pre id="values"></pre></section>{comparison}</main>
<script>
const clip = {values};
const joint = document.querySelector('#joint'), frame = document.querySelector('#frame');
const values = document.querySelector('#values'), play = document.querySelector('#play');
for (const [i, name] of clip.bones.entries()) joint.add(new Option(name, i));
frame.max = clip.position.length - 1;
let start = performance.now(), playing = true;
function show() {{
  const i = Number(frame.value), j = Number(joint.value);
  values.textContent = `Frame ${{i + 1}} / ${{clip.position.length}} · ${{(i / clip.fps).toFixed(3)}} s\n`
    + `Translation (x, y, z)       ${{clip.position[i][j].join(', ')}}\n`
    + `Rotation (quaternion)      ${{clip.rotation[i][j].join(', ')}}`;
}}
play.onclick = () => {{
  playing = !playing;
  start = performance.now() - frame.value * 1000 / clip.fps;
  play.textContent = playing ? 'Pause' : 'Play';
}};
frame.oninput = () => {{ playing = false; play.textContent = 'Play'; show(); }};
joint.onchange = show;
function tick(now) {{
  if (playing) {{ frame.value = Math.floor((now - start) * clip.fps / 1000) % clip.position.length; show(); }}
  requestAnimationFrame(tick);
}}
show(); requestAnimationFrame(tick);
</script>"""


def skeleton_scene(library, animation, clip, row, base_clip=None):
    blocks = chunks(animation)
    info = clip_data(blocks, clip)
    bones = list(BONE.iter_unpack(blocks["BONENAMES"][2]))[:info["bones"]]
    if len(bones) != info["bones"]:
        raise ValueError("ActorX clip has insufficient bone records")
    parents = {i: bone[3] for i, bone in enumerate(bones) if i}
    if any(not 0 <= parent < joint for joint, parent in parents.items()):
        raise ValueError("ActorX sample must use a parent-first skeleton")
    anim_keys = array(blocks, "ANIMKEYS", KEY)
    start = info["first"] * info["bones"]
    keys = anim_keys[start:start + info["frames"] * info["bones"]].reshape(info["frames"], len(bones))
    positions, rotations = keys["position"], keys["quaternion"].copy()
    rotations[:, 0, :3] *= -1
    rest_pos = np.asarray([bone[8:11] for bone in bones])
    rest_quat = np.asarray([bone[4:8] for bone in bones])
    rest_quat[0, :3] *= -1
    animated = local_matrices(positions, rotations)
    has_base = False
    if row["additive"] and base_clip and base_clip.casefold() != clip.casefold():
        try:
            base = clip_data(blocks, base_clip)
            start = base["first"] * base["bones"]
            sample = anim_keys[start:start + base["bones"]]
            if len(sample) == len(bones) and np.all(np.linalg.norm(sample["quaternion"], axis=1) > 1e-6):
                rest_pos = sample["position"]
                rest_quat = sample["quaternion"].copy()
                rest_quat[0, :3] *= -1
                has_base = True
        except ValueError:
            pass
    has_bind = np.all(np.linalg.norm(rest_quat, axis=1) > 1e-6)
    if row["additive"] and not has_bind:
        raise ValueError("ActorX additive clip has no reference pose")
    rest = local_matrices(rest_pos[None], rest_quat[None]) if has_bind else animated[:1]
    bind = world_matrices(rest, parents)[0]
    if row["additive"]:
        animated[..., :3, 3] += rest_pos
        animated[..., :3, :3] = animated[..., :3, :3] @ rest[..., :3, :3]
    world = world_matrices(animated, parents)
    shown = world[..., :3, 3] @ DISPLAY.T
    floor_pose = bind[:, :3, 3] @ DISPLAY.T
    height = np.ptp(floor_pose[:, 1])
    if height < 1e-6:
        floor_pose = shown[0]
        height = np.ptp(floor_pose[:, 1])
    if height < 1e-6:
        raise ValueError("ActorX skeleton has no measurable height")
    floor = np.array([0., floor_pose[:, 1].min(), 0.])
    shown = (shown - floor) * (1.7 / height)
    view = {"label": "Bless Online · Source skeleton", "positions": shown.round(5).tolist(),
            "root": (shown[:, 0] - shown[:1, 0]).round(5).tolist(),
            "chains": [["Joint", [p, j]] for j, p in parents.items()]}
    notes = [row["package"], "Decoded source skeleton"]
    views = [view]
    if library is not None:
        gender = "female" if row["body"] == "Female" else "male"
        if row["additive"]:
            notes.append(f"Additive preview over {base_clip} frame 0" if has_base else
                         "Additive preview over the source bind pose")
        elif not has_bind:
            notes.append("Retarget alignment uses source frame 0")
        names = [name(bone[0]) for bone in bones]
        try:
            target, _ = target_view(library, gender, clip, info, bind, world, names,
                                    {name.casefold() for name in names}, floor @ DISPLAY)
        except (OSError, ValueError, KeyError, IndexError, RuntimeError, struct.error, subprocess.SubprocessError):
            target = library.dd2_reference(gender)
        views.append(target)
    return scene_html(row["display"], info["fps"], list(range(info["frames"])), views, skeletal=False,
                      heading=f"Bless Online · {row['display']}", note=" · ".join(notes))


@lru_cache(maxsize=2)
def scene(library, clip_id):
    data, lookup = index()
    if clip_id not in lookup:
        raise ValueError("Select an animation in the Bless Online catalog.")
    row = lookup[clip_id]
    gender = "female" if row["body"] == "Female" else "male"
    root = Path(data["root"])
    clip = row["name"]
    animations = exported(root, row["package"], row["set"], "psa")
    matches = [(path, info["clip"]) for path in animations for info in sequences(chunks(path)["ANIMINFO"])
               if info["clip"].casefold() in {clip.casefold(), clip[:63].casefold()}]
    if len(matches) != 1:
        raise ValueError(f"UE Viewer returned {len(matches)} matching tracks for {clip} in {row['package']}.")
    animation, exported_name = matches[0]
    notes = [f"Steam build {BUILD}", row["set"] or row["package"], "Untextured Bless reference mesh"]
    clips = {info["clip"].casefold(): info["clip"] for info in sequences(chunks(animation)["ANIMINFO"])}
    base_clip = row["base"] or ("Idle_WP" if "idle_wp" in clips else "Idle")
    for package, target in mesh_candidates(data, row):
        try:
            mesh, *_ = exported(root, package, target, "psk")
            view, info, bind, world, names, mapped, floor, has_base = mesh_view(
                mesh, animation, exported_name, f"Bless Online · {row['race']} {row['body']}".strip()
                if row["race"] else f"Bless Online · {Path(row['package']).stem}",
                additive=row["additive"], base_clip=base_clip)
        except (OSError, ValueError, KeyError, IndexError, struct.error, subprocess.SubprocessError):
            continue
        views = [view]
        if row["additive"]:
            notes.append(f"Additive preview over {base_clip} frame 0" if has_base else "Additive preview over mesh bind pose")
        if library is not None:
            try:
                target, retargeted = target_view(library, gender, clip, info, bind, world, names, mapped, floor)
                views.append(target)
                if not retargeted:
                    notes.append("DD2 reference for this source rig")
            except (OSError, ValueError, KeyError, IndexError, RuntimeError, struct.error, subprocess.SubprocessError) as error:
                notes.append(f"Animated DD2 preview unavailable ({error})")
                try:
                    views.append(library.dd2_reference(gender))
                except (OSError, ValueError, KeyError, IndexError, RuntimeError, struct.error, subprocess.SubprocessError) as reference_error:
                    notes.append(f"DD2 reference unavailable ({reference_error})")
        if row["skill"]:
            notes.append(f"Asset track {clip}")
        frames = list(range(info["frames"]))
        return scene_html(row["display"], info["fps"], frames, views, skeletal=False,
                          heading=f"Bless Online · {row['display']}", note=" · ".join(notes))
    try:
        return skeleton_scene(library, animation, exported_name, row, base_clip)
    except (OSError, ValueError, KeyError, IndexError, RuntimeError, struct.error, subprocess.SubprocessError):
        reference = None
        if library is not None:
            try:
                reference = library.dd2_reference(gender)
            except (OSError, ValueError, KeyError, IndexError, RuntimeError, struct.error, subprocess.SubprocessError):
                pass
        return tracks_scene(animation, exported_name, row["package"], reference)


if __name__ == "__main__":
    data, _ = index()
    from collections import Counter

    print(json.dumps({"scanned": data["scanned"], "unreadable": Counter(data["skipped"].values()),
                      "animation_packages": len(data["packages"]),
                      "clips": Counter(row["family"] for row in data["rows"]),
                      "named": sum(row["named"] for row in data["rows"]),
                      "with_set": sum(bool(row["set"]) for row in data["rows"])}, indent=2))
