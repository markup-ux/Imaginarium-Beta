"""Resolve DD2 catalog names from installed resource identifiers and tables."""

import argparse
from collections import defaultdict
import json
from pathlib import Path
import re
import struct


# DD2 4.2.0.0 player motion banks, cross-checked with the installed job messages.
DD2_MOTION_VOCATIONS = {
    "000": "Shared player motions",
    "001": "Fighter",
    "002": "Archer",
    "003": "Mage",
    "004": "Thief",
    "005": "Warrior",
    "006": "Sorcerer",
    "007": "Mystic Spearhand",
    "008": "Magick Archer",
    "009": "Trickster",
}
DD2_PLAYER_MOTION = re.compile(r"^natives/stm/animation/ch/ch00/(?:[^/]+/)*ch00_(\d{3})_", re.IGNORECASE)


def dd2_motion_vocation(path):
    match = DD2_PLAYER_MOTION.match(path)
    return DD2_MOTION_VOCATIONS.get(match[1], "") if match else ""


EQUIPMENT_SWAP = {
    2: ("helm", "8757888a", (("", "Helm"),)),
    3: ("tops", "321e62c6", (("Bd", "TopsBd"), ("Wb", "TopsWb"), ("Am", "TopsAm"), ("Bt", "TopsBt"))),
    4: ("pants", "649ddc1c", (("Lg", "PantsLg"), ("Wl", "PantsWl"))),
    5: ("mantle", "d2ad46df", (("", "Mantle"),)),
    7: ("facewear", "488b6304", (("", "Facewear"),)),
}


def unpack(fmt, data, offset):
    return struct.unpack_from("<" + fmt, data, offset)


def cached_resource(work, filename):
    matches = sorted((work / "library-cache").glob(f"*-{filename}"))
    if len(matches) != 1:
        raise ValueError(f"expected one extracted {filename}, found {len(matches)}")
    return matches[0].read_bytes()


def english_messages(data, key):
    version, magic, _, count, _, languages, _, text, _, lang, _, _ = unpack("I4sQ4I5Q", data, 0)
    if (version, magic) != (24, b"GMSG"):
        raise ValueError("expected a GMSG 24 table")
    english = unpack(f"{languages}I", data, lang).index(1)
    encrypted = data[text:]
    plain = bytes(a ^ b ^ key[i % len(key)] for i, (a, b) in enumerate(zip(b"\0" + encrypted, encrypted)))

    def read(offset):
        start = offset - text
        end = start
        while end + 1 < len(plain) and plain[end:end + 2] != b"\0\0":
            end += 2
        return plain[start:end].decode("utf-16-le")

    return {read(unpack("Q", data, entry + 24)[0]): read(unpack("Q", data, entry + 40 + 8 * english)[0])
            for entry in unpack(f"{count}Q", data, 72)}


def read_params(data, schema, token):
    base, = unpack("Q", data, 32)
    if data[base:base + 4] != b"RSZ\0":
        raise ValueError("expected an RSZ resource")
    count, = unpack("I", data, base + 12)
    table, start, _ = unpack("3Q", data, base + 24)
    pos = base + start
    for code in unpack(f"{count * 2}I", data, base + table)[2:-2:2]:
        if code != int(token, 16):
            raise ValueError(f"unexpected DD2 table row {code:x}")
        row = {}
        for field in schema[token]["fields"]:
            align, size, kind = field["align"], field["size"], field["type"]
            pos = (pos + align - 1) & -align
            if field["array"]:
                length, = unpack("I", data, pos)
                pos = (pos + 4 + align - 1) & -align
                pos += length * size
            elif kind == "String":
                length, = unpack("I", data, pos)
                pos += 4
                row[field["name"]] = data[pos:pos + length * 2].decode("utf-16-le").rstrip("\0")
                pos += length * 2
            else:
                row[field["name"]] = int.from_bytes(data[pos:pos + size], "little", signed=kind.startswith("S"))
                pos += size
            if pos > len(data):
                raise ValueError("truncated DD2 equipment table")
        yield row


def names_by_resource(work, schema, enums, key):
    paths = (work / "DD2_STM.list").read_text(encoding="utf-8-sig").splitlines()
    meshes = {p.rsplit("/", 1)[-1].partition(".mesh.")[0]: p for p in paths if ".mesh." in p
              and ("/_equipment/" in p or "/character/wp/" in p)}
    materials = defaultdict(list)
    for path in paths:
        if "/_equipment/" in path and path.endswith(".mdf2.51"):
            materials[path.rsplit("/", 1)[-1].partition(".mdf2.")[0]].append(path)

    text = english_messages(cached_resource(work, "itemname.msg.24"), key)
    text.update(english_messages(cached_resource(work, "itemname_end.msg.24"), key))
    names = defaultdict(set)

    def display(param):
        return text.get(f"item_name_{param['_Id']}", "").strip()

    def definitions(enum):
        return {row["value"]: row["name"].casefold() for row in enums[enum] if row["value"]}

    weapon_ids = definitions("app.WeaponID")
    for table in ("itemweapondata", "exitemweapondata"):
        for item in read_params(cached_resource(work, table + ".user.3"), schema, "6f85138e"):
            name = display(item)
            weapon = weapon_ids.get(item["_WeaponId"], "")
            match = re.fullmatch(r"(wp\d{2}_\d{3})(?:_\d{2})?", weapon)
            if match and name and match[1] in meshes:
                names[meshes[match[1]], None].add(name)

    armor = defaultdict(set)
    for table in ("itemarmordata", "exitemarmordata"):
        for item in read_params(cached_resource(work, table + ".user.3"), schema, "fa962830"):
            if name := display(item):
                armor[item["_EquipCategory"], item["_StyleNo"]].add(name)

    for category, (part, token, pieces) in EQUIPMENT_SWAP.items():
        styles = definitions(f"app.{part.title()}Style")
        swaps = list(read_params(cached_resource(work, part + "swapdata.user.3"), schema, token))
        layers = [(prefix, definitions(f"app.CharacterEditDefine.{definition}MeshID"),
                   definitions(f"app.CharacterEditDefine.{definition}SkinID")) for prefix, definition in pieces]
        for row in swaps:
            style_key = "_Style" if part == "facewear" else f"_{part.title()}Style"
            style = styles.get(row[style_key], "")
            match = re.fullmatch(r"[a-z]+_(\d+)", style)
            if not match or not (labels := armor.get((category, int(match[1])))):
                continue
            for prefix, mesh_ids, skin_ids in layers:
                for stem in (prefix, prefix + "Sub"):
                    model = mesh_ids.get(row.get(f"_{stem}MeshID"))
                    if model not in meshes:
                        continue
                    skin = skin_ids.get(row.get(f"_{stem}SkinID"))
                    paths = materials.get(skin, []) or materials.get(f"{skin}_00", [])
                    if skin and skin != model and len(paths) != 1:
                        continue
                    variant = paths[0] if skin and skin != model else None
                    names[meshes[model], variant].update(labels)
    return names


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work", type=Path, default=Path("work/motion-preview"))
    parser.add_argument("--schema", type=Path, default=Path(".local/ree-save-editor-source"))
    parser.add_argument("--enums", type=Path, default=Path(".local/reasy-v0.8.0/resources/data/enums/dd2_enums.json"))
    args = parser.parse_args()
    schema = json.loads((args.schema / "assets/dd2/rszdd2.json").read_text(encoding="utf-8-sig"))
    enums = json.loads(args.enums.read_text(encoding="utf-8-sig"))
    key_text = (args.schema / "src/file/msg.rs").read_text(encoding="utf-8")
    key = bytes(map(int, re.search(r"const KEY: \[u8; 16\] = \[([^\]]+)", key_text)[1].replace(",", " ").split()))
    names = names_by_resource(args.work, schema, enums, key)
    output = args.work / "dd2-equipment-labels.json"
    if output.is_file():
        # Keep earlier verified rows for resources outside the sampled swap tables.
        for entry in json.loads(output.read_text(encoding="utf-8-sig")):
            names[entry["mesh"], entry.get("material")].update(entry["names"])
    rows = [{"mesh": mesh, "material": material, "names": sorted(labels, key=str.casefold)}
            for (mesh, material), labels in sorted(names.items(), key=lambda item: (item[0][0], item[0][1] or ""))]
    temporary = output.with_suffix(".tmp")
    temporary.write_text(json.dumps(rows, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    temporary.replace(output)
    print(f"{len(rows)} named equipment resources or variants")


if __name__ == "__main__":
    main()
