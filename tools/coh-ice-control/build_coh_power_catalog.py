"""Index every power record from the locally installed Homecoming build for DD2."""
import argparse
from collections import defaultdict
from hashlib import sha256
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent
DEFAULT_DECODERS = ROOT.parent / "motion-library/.local/cox-sidekick/tools"
SCHEMA = 1
SHARED_CATEGORIES = {"pool", "inherent", "incarnate", "temporary_powers", "prestige", "accolades"}
OPAQUE = re.compile(r"(?:P\d+|[A-Z0-9]{26})\Z")


def generate(source, destination, decoder_root):
    for package in ("pigg-wrangler", "bin-crawler"):
        sys.path.insert(0, str(decoder_root / package))
    from pigg_wrangler.pigg import PiggArchive
    from bin_crawler.parser._classes import parse_classes
    from bin_crawler.parser._messages import load_messages
    from bin_crawler.parser._powersets import parse_powersets
    from bin_crawler.parser._powercats import parse_powercats
    from bin_crawler.parser._reader import open_parse7

    archives = {}
    provenance = {}

    def asset(archive, member):
        if archive not in archives:
            archives[archive] = PiggArchive(source / archive)
        payload = archives[archive].extract(member)
        provenance[member] = dict(archive=archive, sha256=sha256(payload).hexdigest(), bytes=len(payload))
        return payload

    build = asset("bin.pigg", "data.ver").decode("ascii").strip()
    if build != "20261017_8623":
        raise ValueError(f"Validate compiled power layouts for Homecoming {build} first")
    default = "bin.pigg"
    power_archive = "bin_powers.pigg"

    def power_asset(name):
        member = f"bin/{name}.bin"
        for archive in (power_archive, default):
            if archive not in archives:
                archives[archive] = PiggArchive(source / archive)
            if member in archives[archive].list_paths():
                return asset(archive, member)
        raise ValueError(f"No compiled Homecoming {member}")

    messages = load_messages(asset(default, "bin/clientmessages-en.bin"))

    def label(message, key):
        resolved = messages.resolve(message)
        if resolved and not OPAQUE.fullmatch(resolved):
            return resolved
        return key.replace("_", " ")

    roles = defaultdict(set)
    for row in parse_classes(asset(default, "bin/classes.bin")):
        archetype = label(row.display_name, row.name.removeprefix("Class_"))
        for category in (row.primary_category, row.secondary_category, row.pool_category, row.epic_pool_category):
            if category:
                roles[category.casefold()].add(archetype)

    categories = {row.key.casefold(): label(row.display_name, row.key)
                  for row in parse_powercats(power_asset("powercats"))}
    sets = {row.key.casefold(): label(row.display_name, row.key.rsplit(".", 1)[-1])
            for row in parse_powersets(power_asset("powersets"))}
    reader = open_parse7(power_asset("powers"))
    reader.read_u4()
    count = reader.read_u4()
    keys = set()
    powers = []
    for _ in range(count):
        size = reader.read_u4()
        row = reader.sub_reader(size)
        key = row.read_string()
        row.skip(8)
        internal_name = row.read_string()
        row.skip(20)
        display = row.read_string()
        row.skip(48)
        kind = row.read_u4()
        reader.skip(size)
        category, set_name, power = key.split(".", 2)
        cat_key, set_key = category.casefold(), f"{category}.{set_name}".casefold()
        if not (key and internal_name and power) or kind not in range(6) or key.casefold() in keys:
            raise ValueError(f"Invalid or duplicate power record: {key}")
        keys.add(key.casefold())
        powers.append([key, label(display, internal_name), kind, cat_key, set_key])

    if reader.remaining() != 0 or len(powers) != count:
        raise ValueError("Power export did not account for every compiled record")

    known_categories = sorted({power[3] for power in powers})
    known_sets = sorted({power[4] for power in powers})
    powers.sort(key=lambda power: (power[1].casefold(), power[0].casefold()))
    data = {
        "schema": SCHEMA, "build": build, "power_count": count,
        "categories": {key: {"label": categories.get(key, key.replace("_", " ")),
                             "archetypes": sorted(roles[key], key=str.casefold),
                             "player": bool(roles[key]) or key in SHARED_CATEGORIES}
                       for key in known_categories},
        "sets": {key: sets.get(key, key.rsplit(".", 1)[-1].replace("_", " ")) for key in known_sets},
        "powers": powers,
    }
    destination.mkdir(parents=True, exist_ok=True)
    (destination / "powers.json").write_text(json.dumps(data, ensure_ascii=True, separators=(",", ":")),
                                            encoding="utf-8")
    (destination / "source.json").write_text(json.dumps({"build": build, "files": provenance}, indent=2) + "\n",
                                             encoding="utf-8")
    print(f"{count:,} power records, {len(known_sets):,} sets, {len(known_categories):,} categories")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--homecoming-live", type=Path, required=True)
    parser.add_argument("--decoder-root", type=Path, default=DEFAULT_DECODERS)
    args = parser.parse_args()
    generate(args.homecoming_live, args.output, args.decoder_root)
