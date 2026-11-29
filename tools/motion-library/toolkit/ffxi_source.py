"""Shared catalog and decoding pipeline for locally installed FFXI motion DATs."""

import csv
from collections import defaultdict
from copy import deepcopy
from functools import cached_property, lru_cache
from hashlib import file_digest, sha256
import json
import os
from pathlib import Path
import re
import struct
import subprocess
from tempfile import TemporaryDirectory

from .dense_glb import accessor
from .gltf import load as load_gltf
from .model import Document, validate
from .model_preview import IMAGE_LIMIT, local_file, prepare_geometry


RACES = {
    "HumeMale": ("HumeM", "Hume Male"), "HumeFemale": ("HumeF", "Hume Female"),
    "ElvaanMale": ("ElvaanM", "Elvaan Male"), "ElvaanFemale": ("ElvaanF", "Elvaan Female"),
    "TaruMale": ("Tarutaru", "Tarutaru Male"), "TaruFemale": ("Tarutaru", "Tarutaru Female"),
    "Mithra": ("Mithra", "Mithra"), "Galka": ("Galka", "Galka"),
}
JOBS = dict(zip(
    "war mnk whm blm rdm thf pld drk bst brd rng sam nin drg smn blu cor pup dnc sch geo run".split(),
    ("Warrior", "Monk", "White Mage", "Black Mage", "Red Mage", "Thief", "Paladin", "Dark Knight",
     "Beastmaster", "Bard", "Ranger", "Samurai", "Ninja", "Dragoon", "Summoner", "Blue Mage",
     "Corsair", "Puppetmaster", "Dancer", "Scholar", "Geomancer", "Rune Fencer"),
))
WEAPONS = {
    "hand_to_hand": "Hand-to-Hand", "dagger": "Dagger", "sword": "Sword", "club": "Club",
    "axe": "Axe", "katana": "Katana", "great_sword": "Great Sword", "staff": "Staff",
    "great_axe": "Great Axe", "great_katana": "Great Katana", "scythe": "Scythe",
    "polearm": "Polearm", "archery": "Archery", "marksmanship": "Marksmanship",
}
CAST_FAMILIES = {
    "mb": ("Black Magic Cast", ("blm", "rdm", "drk", "sch", "geo"), ("Chant", "Release", "Follow-through")),
    "mw": ("White Magic Cast", ("whm", "rdm", "pld", "sch", "geo", "run"), ("Chant", "Release", "Follow-through")),
    "ma": ("Blue Magic Cast", ("blu",), ("Chant", "Release", "Follow-through")),
    "mn": ("Ninjutsu Cast", ("nin",), ("Chant", "Release", "Follow-through")),
    "ms": ("Summoning Cast", ("smn",), ("Chant", "Release", "Follow-through")),
    "sk": ("Bard Singing", ("brd",), ("Singing", "Finish")),
    "sf": ("Bard Flute", ("brd",), ("Windup", "Playing", "Finish")),
    "sh": ("Bard String Instrument", ("brd",), ("Windup", "Playing", "Finish")),
    "gc": ("Geomancy Cast", ("geo",), ("Windup", "Chant", "Finish")),
    "gh": ("Geomancy Handbell", ("geo",), ("Windup", "Playing", "Finish")),
}
ROM = re.compile(r"(?:ROM(?:[1-9][0-9]*)?/)?[0-9]+/[0-9]+", re.I)
SPAN = re.compile(r"(?:(\d+)/)?(\d+)(?:-(?:(\d+)/)?(\d+))?")


RANGED_GROUPS = {"archery", "marksmanship"}
MELEE_GROUPS = {"battle", "handtohand", "dagger", "sword", "club", "axe", "katana", "gsword", "gaxe",
                "gkatana", "staff", "scythe", "polearm"}


def motion_category(item):
    group = name_key(item["group"])
    name = item["name"].casefold()
    weapons = set(item.get("weapons", ()))
    if item.get("family") or group == "casting":
        return "Casting"
    if group == "emote":
        return "Emotes"
    if re.search(r"\b(idle|standing idle)\b", name):
        return "Idle"
    if re.search(r"\b(walk|walking|run|running|sprint|jump|swim|climb)\b", name):
        return "Movement"
    if re.search(r"\b(dodge|guard|parry|block|evade)\b", name):
        return "Defense"
    if group in RANGED_GROUPS or weapons and weapons <= RANGED_GROUPS:
        return "Ranged"
    if group in MELEE_GROUPS:
        return "Melee"
    if group in {"ability", "dancer"}:
        return "Abilities"
    if re.search(r"\b(open|close|sit|mount|dismount|interact)\b", name):
        return "Interactions"
    return "Misc"


def normalize_dat(dat):
    return dat.upper() if dat.upper().startswith("ROM") else "ROM/" + dat


def name_key(label):
    return re.sub(r"[^a-z0-9]+", "", label.casefold())


WEAPON_GROUPS = {name_key(name): key for key, name in WEAPONS.items()} | {
    "hand": "hand_to_hand", "gsword": "great_sword", "gaxe": "great_axe",
    "gkatana": "great_katana", "bow": "archery", "marksman": "marksmanship",
}
JOB_GROUPS = {name_key(name): key for key, name in JOBS.items()}


def rows(path):
    binary = path.read_bytes()
    try:
        source = binary.decode("utf-8-sig")
    except UnicodeDecodeError:
        source = binary.decode("cp932", errors="replace")
    yield from ([cell.strip() for cell in row] for row in csv.reader(source.splitlines()))


def expand_paths(spec):
    folder = None
    for part in spec.split(";"):
        match = SPAN.fullmatch(part.strip())
        if not match:
            continue
        start_folder, start, end_folder, end = match.groups()
        if start_folder:
            folder = int(start_folder)
        if folder is None:
            continue
        finish = int(end_folder) if end_folder else folder
        low, high = folder * 128 + int(start), finish * 128 + int(end or start)
        if 0 <= high - low <= 1024:
            for value in range(low, high + 1):
                yield f"ROM/{value // 128}/{value % 128}"
        folder = finish


def read_clip(file):
    gltf = json.loads(file.read_text(encoding="utf-8"))
    binary = (file.parent / gltf["buffers"][0]["uri"]).read_bytes()
    return gltf, binary


def combine_tracks(first, second):
    gltf, binary = read_clip(first)
    companion, tail = read_clip(second)
    animation, = gltf["animations"]
    overlay = deepcopy(companion["animations"][0])
    if [n.get("name") for n in gltf["nodes"]] != [n.get("name") for n in companion["nodes"]]:
        raise ValueError("Fast Blade's paired tracks use different skeletons.")
    def channels(track):
        return {(row["target"]["node"], row["target"]["path"]) for row in track["channels"]}

    if channels(animation) & channels(overlay):
        raise ValueError("Fast Blade's paired tracks overlap.")
    offset = len(binary)
    view_base = len(gltf["bufferViews"])
    access_base = len(gltf["accessors"])
    sampler_base = len(animation["samplers"])
    for view in companion["bufferViews"]:
        gltf["bufferViews"].append({**view, "byteOffset": offset + view.get("byteOffset", 0)})
    for item in companion["accessors"]:
        gltf["accessors"].append({**item, "bufferView": view_base + item["bufferView"]})
    for item in overlay["samplers"]:
        animation["samplers"].append({**item, "input": access_base + item["input"], "output": access_base + item["output"]})
    for item in overlay["channels"]:
        animation["channels"].append({**item, "sampler": sampler_base + item["sampler"]})
    return gltf, binary + tail


def clip_duration(gltf, binary):
    animation, = gltf["animations"]
    return max(accessor(gltf, binary, item["input"])[-1, 0] for item in animation["samplers"])


class FfxiMotions:
    def __init__(self, game, catalog, converter, work, metadata=None):
        self.game = Path(game).resolve(strict=True)
        self.lists = Path(catalog).resolve(strict=True)
        self.converter = Path(converter).resolve(strict=True)
        self.work = Path(work).resolve()
        self.metadata = Path(metadata).resolve() if metadata else self.work
        if not (self.game / "FFXiMain.dll").is_file() or not (self.lists / "PC/index.csv").is_file():
            raise ValueError("Configure the FFXI installation and AltanaViewer List folder.")
        if not self.converter.is_file() or self.converter.suffix.lower() != ".exe":
            raise ValueError("Configure the installed XI Tools xi.exe.")
        if self.work.is_relative_to(self.game):
            raise ValueError("Place the animation cache outside the game installation.")
        self.work.mkdir(parents=True, exist_ok=True)

    @cached_property
    def action_tags(self):
        jobs, weapons = defaultdict(set), defaultdict(set)
        abilities = self.metadata / "ffxi-abilities.sql"
        if abilities.is_file():
            job_keys = tuple(JOBS)
            pattern = re.compile(r"^INSERT INTO `abilities` VALUES \(\d+,'([^']+)',(\d+),", re.M)
            for name, index in pattern.findall(abilities.read_text(encoding="utf-8-sig")):
                if 1 <= int(index) <= len(job_keys):
                    jobs[name_key(name)].add(job_keys[int(index) - 1])
        skills = self.metadata / "ffxi-weapon-skills.yaml"
        if skills.is_file():
            source = skills.read_text(encoding="utf-8-sig").partition("\nweapon_skills:\n")[2]
            for block in re.split(r"(?m)^  (?=\w+:\s*$)", source)[1:]:
                name = name_key(block.split(":", 1)[0])
                job_list = re.search(r"(?m)^    jobs:\s*\[([^\]]*)\]", block)
                weapon = re.search(r"(?m)^    skill:\s*(\w+)", block)
                if job_list:
                    jobs[name].update(key for key in re.findall(r"\w+", job_list[1]) if key in JOBS)
                if weapon and weapon[1] in WEAPONS:
                    weapons[name].add(weapon[1])
        return jobs, weapons

    @cached_property
    def base_dats(self):
        return {row[0]: normalize_dat(row[2]) for row in rows(self.lists / "PC" / "index.csv")
                if len(row) >= 3 and ROM.fullmatch(row[2])}

    @cached_property
    def motion_catalog(self):
        catalog = {}
        job_tags, weapon_tags = self.action_tags
        for key, (folder, _) in RACES.items():
            result = {}
            base = self.lists / "PC" / folder
            for file, default in (("Action.csv", "Actions"), ("WS.csv", "Weapon skills"), ("Motion.csv", "Other motions")):
                group = default
                if not (base / file).is_file():
                    continue
                for row in rows(base / file):
                    if not row or not row[0]:
                        continue
                    if row[0].startswith("@"):
                        group = row[0][1:]
                        continue
                    for dat in expand_paths(row[0]):
                        if (self.game / (dat + ".DAT")).is_file():
                            label = row[1] if file != "Motion.csv" and len(row) > 1 and row[1] else dat
                            item = result.setdefault(dat, {"dat": dat, "name": label, "group": group,
                                                           "jobs": set(), "weapons": set(), "aliases": set()})
                            if label != dat:
                                item["aliases"].add(label)
                            item["jobs"].update(job_tags.get(name_key(label), ()))
                            item["weapons"].update(weapon_tags.get(name_key(label), ()))
                            if job := JOB_GROUPS.get(name_key(group)):
                                item["jobs"].add(job)
                            if weapon := WEAPON_GROUPS.get(name_key(group)):
                                item["weapons"].add(weapon)
            for item in result.values():
                for field in ("jobs", "weapons", "aliases"):
                    item[field] = sorted(item[field])
            if (dat := self.base_dats.get(folder)) and (self.game / (dat + ".DAT")).is_file():
                for family, (name, jobs, _) in CAST_FAMILIES.items():
                    result[family] = {"name": name, "dat": dat, "group": "Casting", "family": family,
                                      "jobs": jobs, "weapons": [], "aliases": []}
            catalog[key] = sorted(result.values(), key=lambda row: (row["group"], row["name"].casefold(), row["dat"]))
        return catalog

    def catalog(self, race, query, page, job="", weapon="", order="category", casting=False, library_type=None):
        races = [{"id": key, "name": value[1]} for key, value in RACES.items()]
        motions = self.motion_catalog[race]
        parts = query.casefold().split()
        matches = [item for item in motions if (not job or job in item["jobs"])
                   and (not weapon or weapon in item["weapons"])
                   and (not casting or item.get("family"))
                   and all(word in self.search_text(item) for word in parts)]
        if library_type is not None:
            matches = [{**item, "type": motion_category(item)} for item in matches]
            if library_type:
                matches = [item for item in matches if item["type"] == library_type]
            matches.sort(key=lambda row: (row["type"], row["name"].casefold(), row["dat"]))
        elif order == "name":
            matches.sort(key=lambda row: (row["name"].casefold(), row["dat"]))
        elif order == "job":
            matches.sort(key=lambda row: (min((JOBS[key] for key in row["jobs"]), default="~"), row["name"].casefold()))
        elif order == "weapon":
            matches.sort(key=lambda row: (min((WEAPONS[key] for key in row["weapons"]), default="~"), row["name"].casefold()))
        return {"races": races, "jobs": self.options(JOBS, motions, "jobs"),
                "weapons": self.options(WEAPONS, motions, "weapons"),
                "total": len(matches), "items": matches[page*40:(page+1)*40]}

    @staticmethod
    def options(labels, motions, field):
        available = {key for motion in motions for key in motion[field]}
        return [{"id": key, "name": label} for key, label in sorted(labels.items(), key=lambda item: item[1])
                if key in available]

    @staticmethod
    def search_text(item):
        return " ".join([item["name"], item["group"], item["dat"], *item["aliases"],
                         *(JOBS[key] for key in item["jobs"]), *(WEAPONS[key] for key in item["weapons"])]).casefold()

    def stage_mesh_look(self, sources, scratch):
        """Feed each equipment mesh section to XI Tools with its original texture sections."""
        result = []
        for slot_index, source in enumerate(sources):
            data = (self.game / (source + ".DAT")).read_bytes()
            meshes, textures = [], []
            start = 0
            while start + 16 <= len(data):
                tag, = struct.unpack_from("<I", data, start + 4)
                size = ((tag >> 7) & 0x7FFFF) * 16
                if size == 0:
                    break
                end = start + size
                if end > len(data):
                    raise ValueError(f"Incomplete FFXI equipment DAT section in {source}.")
                kind = tag & 0x7F
                if kind == 0x2A:
                    meshes.append(data[start:end])
                elif kind == 0x20:
                    textures.append(data[start:end])
                start = end
            if len(meshes) <= 1:
                result.append(source)
                continue
            for index, mesh in enumerate(meshes):
                part = scratch / f"equipment-{slot_index}-{index}.DAT"
                part.write_bytes(b"".join((*textures, mesh)))
                result.append(part.relative_to(self.work).as_posix())
        return ",".join(result)

    def exports(self, race, dat, look=None, *, freshness="", animation=None):
        if race not in RACES or not ROM.fullmatch(dat):
            raise ValueError("Choose a valid FFXI race and local DAT path.")
        dat = normalize_dat(dat)
        original = (self.game / (dat + ".DAT")).resolve(strict=True)
        if not original.is_relative_to(self.game):
            raise ValueError("The FFXI DAT must be under the configured game installation.")
        identity = f"{original}:{original.stat().st_mtime_ns}:{race}:{self.converter.stat().st_mtime_ns}"
        sources = look.split(",") if look else []
        if sources:
            inputs = [(self.game / (source + ".DAT")).resolve(strict=True) for source in sources]
            if any(not path.is_relative_to(self.game) for path in inputs):
                raise ValueError("FFXI equipment DATs must be under the configured game installation.")
            timestamps = ",".join(str(path.stat().st_mtime_ns) for path in inputs)
            identity += f":all-mesh-sections:{look}:{timestamps}"
        if freshness:
            identity += ":" + freshness
        tracks = ["--anim", animation] if animation else ["--split-anim"]
        if animation:
            identity += ":animation:" + animation
        target = self.work / sha256(identity.encode()).hexdigest()[:24]
        if not target.is_dir():
            with TemporaryDirectory(prefix="decode-", dir=self.work) as scratch:
                scratch = Path(scratch)
                output = scratch / "clips"
                mesh_look = self.stage_mesh_look(sources, scratch) if sources else None
                result = subprocess.run([
                    str(self.converter), "anim", "export", str(original), "--race", race, *tracks,
                    "--mesh", *([mesh_look] if mesh_look else []), "--output", str(output),
                ], cwd=self.work, env={**os.environ, "FFXI_DIR": str(self.game), "PYTHONUTF8": "1"},
                    capture_output=True, text=True, errors="replace", timeout=90,
                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
                if result.returncode or not output.is_dir():
                    detail = next((line for line in reversed(result.stderr.splitlines()) if line.strip()), "")
                    raise ValueError("XI Tools could not decode this DAT. " + detail)
                try:
                    output.rename(target)
                except OSError:
                    if not target.is_dir():
                        raise
        return {path.stem: path for path in sorted(target.glob("*.gltf"))}

    def clip_groups(self, race, dat, family="", look=None):
        paths = self.exports(race, dat, look)
        if family:
            if family not in CAST_FAMILIES:
                raise ValueError("Unknown FFXI casting family.")
            start = 1 if family == "sk" else 0
            clips = {}
            for phase in range(start, 3):
                prefix = f"{family}{phase}"
                tracks = tuple(paths[key] for key in (prefix + "0", prefix + "1") if key in paths)
                if tracks:
                    clips[prefix] = [tracks]
            if not clips:
                raise ValueError("This race DAT does not contain that casting family.")
            return {"full": [tracks[0] for tracks in clips.values()], **clips}
        groups = {}
        for key, path in paths.items():
            if any(path in phase for phases in groups.values() for phase in phases):
                continue
            other = paths.get(key[:-1] + "1") if key.endswith("0") else None
            if other:
                try:
                    first, first_bytes = read_clip(path)
                    second, second_bytes = read_clip(other)
                    if abs(clip_duration(first, first_bytes) - clip_duration(second, second_bytes)) < 1e-4:
                        combine_tracks(path, other)
                        groups[key] = [(path, other)]
                        continue
                except ValueError:
                    pass
            groups[key] = [(path,)]
        paired = ("b000", "b010", "b020")
        if all(key in groups and len(groups[key][0]) == 2 for key in paired):
            return {"full": [groups[key][0] for key in paired], **groups}
        return groups


    def document(self, race, dat, family, name, preview=False):
        groups = self.clip_groups(race, dat, family)
        clips = []
        rig = None
        model = None
        model_warning = None
        for key, phases in groups.items():
            if key == "full":
                continue
            for files in phases:
                gltf, binary = combine_tracks(*files) if len(files) == 2 else read_clip(files[0])
                gltf["buffers"] = [{"uri": "motion.bin", "byteLength": len(binary)}]
                decoded = load_gltf(json.dumps(gltf).encode("utf-8"), name, {"motion.bin": binary})
                if rig is None:
                    rig = decoded.joints
                    if preview:
                        try:
                            model = self.preview_model(files[0])
                        except (ValueError, OSError, KeyError, IndexError, TypeError) as error:
                            model_warning = str(error)
                if decoded.joints != rig:
                    raise ValueError("These tracks have different skeletons.")
                for clip in decoded.clips:
                    clip.name = key
                    clips.append(clip)
        if not clips:
            raise ValueError("XI Tools found no playable tracks in this DAT.")
        path = (self.game / (normalize_dat(dat) + ".DAT")).resolve(strict=True)
        with path.open("rb") as handle:
            digest = file_digest(handle, "sha256").hexdigest()
        document = validate(Document(rig, clips, {"format": "FFXI DAT via XI Tools", "name": name,
                                                  "dat": normalize_dat(dat), "race": race, "sha256": digest}))
        if preview:
            return {"document": document.payload(), "model": model, "modelWarning": model_warning}
        return document

    @staticmethod
    def preview_model(path):
        data, binary = read_clip(path)
        data["buffers"] = [{"byteLength": len(binary)}]
        images = {}
        total = 0
        for image in data.get("images", []):
            uri = image.get("uri")
            if not uri or uri.startswith("data:"):
                continue
            name = local_file(uri)
            if name in images:
                continue
            file = (path.parent / name).resolve()
            if file.parent != path.parent.resolve() or not file.is_file():
                continue
            total += file.stat().st_size
            if total > IMAGE_LIMIT:
                raise ValueError("Preview textures exceed the 12 MiB budget.")
            images[name] = file.read_bytes()
        return prepare_geometry(data, binary, images)


@lru_cache(maxsize=8)
def configured(settings, revision, directory):
    if not settings.is_file():
        raise ValueError("FFXI browsing needs a local XI Tools and AltanaViewer setup. See the portable setup guide.")
    config = json.loads(settings.read_text(encoding="utf-8-sig"))
    game = config["game"]
    if directory:
        from .source_registry import SOURCES, inspect

        if not inspect(SOURCES["ffxi"], directory)["valid"]:
            raise ValueError("Choose an FFXI folder containing FFXiMain.dll and ROM.")
        game = directory
    root = settings.parent
    working = root.parent / "cache" if root.name == "config" else root
    return FfxiMotions(game, config["catalog"], config["converter"], working / "ffxi-motion-cache", root)
