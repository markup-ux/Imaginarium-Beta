"""Package the Holiday Mage outfit, clear-candle lantern, and Sacred Arbor effects."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "motion-library" / "viewer_codecs"))
from mdf_re import read_mdf
from pak import Pak, write_pak

NATIVE = "natives/stm/"
ALIAS = "character/transmogify/holidaymage/"
TEX_VERSION = ".251211553"
HELM = "character/_kit/_equipment/helm/630/helm_630_m"
SCARF = "character/_kit/_equipment/facewear/026/facewear_026_m"
BODY = "character/_kit/_equipment/tops/051/tops_051_bd_m"
ARMS = "character/_kit/_equipment/tops/051/tops_051_am_m"
WAIST = "character/_kit/_equipment/tops/051/tops_051_wb_m"
WAND = "character/wp/wp07/017/wp07_017"
PANTS = "character/_kit/_equipment/pants/913/pants_913_lg_m_00"
TOPS = "character/_kit/_equipment/tops/051/"
ALBEDO = "BaseDielectricMap"
NORMAL = "NormalRoughnessMap"
GREEN = [.45, 1.3, .49, 1]
SILVER = [1.38, 1.44, 1.54, 1]
GOLD = [1.45, .97, .37, 1]
NEUTRAL = [1, 1, 1, 1]

def build_outfit(pak_dir: Path, output: Path) -> dict:
    packs, assets, materials = {}, {}, {}

    def pack(name):
        if name not in packs:
            packs[name] = Pak(pak_dir / ("BAMage" + name + ".pak"))
        return packs[name]

    def add_texture(source, source_path, name, streaming=False):
        original, alias = source_path.lower() + TEX_VERSION, ALIAS + name + ".tex"
        for root in (NATIVE, NATIVE + "streaming/") if streaming else (NATIVE,):
            assets[root + alias + TEX_VERSION] = pack(source).read(root + original)
        return alias

    def variant(path, name, textures=None, **parameters):
        materials.setdefault(path + ".mdf2", {})[name] = {
            "textures": textures or {}, "parameters": parameters,
        }

    def textures_from(source, path, name, bindings):
        record = next(m for m in read_mdf(pack(source).read(NATIVE + path + ".mdf2.51")) if m.name == name)
        return {slot: add_texture(source, record.textures[slot], alias) for slot, alias in bindings.items()}

    for name in ("hl_630_0_0_Canbas_mat", "hl_630_0_0_Extra_mat"):
        variant(HELM, name, textures_from("HoodTrim", HELM, name, {ALBEDO: "hood"}),
                BaseColor=GREEN, ExtraPatternMap_Color=SILVER)
    variant(HELM, "hl_630_0_1_decal_mat", BaseColor=SILVER)
    name = "facewear_026_0_0_Cotton_mat"
    variant(SCARF, name, textures_from("ScarfTrim", SCARF, name, {ALBEDO: "scarf"}), BaseColor=GREEN)
    name = "bd_051_0_0_Iron_mat"
    variant(BODY, name, textures_from("GoldFittings", BODY, name, {ALBEDO: "rivets", NORMAL: "rivet_polish"}),
            BaseColor=NEUTRAL, Roughness=[.67], SpecularReflectance=[.92])
    robe_texture = add_texture("SurcoatColors", TOPS + "bd_051_0_1_albd.tex", "surcoat", streaming=True)
    emblem = add_texture("ReindeerEmblem", TOPS + "bd_051_embroidery_alba.tex", "reindeer", streaming=True)
    emblem_normal = add_texture("ReindeerEmblem", TOPS + "bd_051_embroidery_nrmr.tex", "reindeer_normal", streaming=True)
    variant(BODY, "bd_051_0_1_Suede_mat", {
        ALBEDO: robe_texture, "ExtraPatternMap_ALBA": emblem, "ExtraPatternMap_NRMR": emblem_normal,
    }, BaseColor=NEUTRAL, ExtraPatternMap_Color=[1.45, 1.45, 1.45, 1])
    variant(BODY, "bd_051_0_2_Iron_mat", BaseColor=SILVER)
    variant(BODY, "bd_051_0_2_Leather_mat", BaseColor=GOLD)
    name = "am_051_0_0_Iron_mat"
    variant(ARMS, name, textures_from("Pauldron", ARMS, name, {ALBEDO: "pauldron"}),
            BaseColor=NEUTRAL, Roughness=[.58], SpecularReflectance=[.95])
    for name in ("am_051_0_1_Iron_mat", "am_051_0_1_Scalemail_mat"):
        variant(ARMS, name, BaseColor=SILVER)
    name = "wb_051_0_0_Leather_mat"
    variant(WAIST, name, textures_from("LeatherWand", WAIST, name, {ALBEDO: "crocodile_leather"}),
            BaseColor=NEUTRAL, Roughness=[.9])
    for name in ("wb_051_0_0_Iron_mat", "wb_051_0_0_Scalemail_mat", "wb_051_0_0_Scalemail_1_mat", "wb_051_0_0_Scales_mat"):
        variant(WAIST, name, BaseColor=SILVER)
    variant(WAIST, "wb_051_0_0_stitch_mat", Stitch_Color=GOLD)
    variant(PANTS, "lg_905_0_0_Iron_mat", BaseColor=SILVER)
    variant(PANTS, "lg_905_0_0_Leather_mat", BaseColor=GOLD)
    variant(PANTS, "lg_901_0_0_Iron_mat", BaseColor=[.19, .17, .15, 1])
    variant(PANTS, "lg_901_0_1_Iron_mat", BaseColor=[1.23, .98, .59, 1],
            Roughness=[.58], SpecularReflectance=[.95])
    for name in ("lg_901_0_1_Leather_mat", "lg_901_0_2_Fur_mat"):
        variant(PANTS, name, BaseColor=[.20, .20, .22, 1])
    name = "wp07_015_0_0_mat"
    variant(WAND, name, textures_from("LeatherWand", WAND, name, {ALBEDO: "candy_cane"}))
    variant(WAND, "wp07_015_0_1_mat", BaseColor=[.88, .82, .69, 1],
            Emissive_Enable=[1], Emissive_Intensity=[2.8], EmissiveAnim_BlendRate=[0],
            EmissiveColor1=[.85, .12, .07, 1], EmissiveColor2=[1, .67, .22, 1])

    write_pak(assets, output)
    result = Pak(output)
    assert len(result.entries) == len(assets)
    assert all(result.read(path) == content for path, content in assets.items())
    return materials


def verify_tree_pack(path):
    pak = Pak(path)
    for shape in ("arbor_emissive_core", "arbor_glass_shell"):
        assert pak.has(NATIVE + f"holiday_photo/{shape}.mesh.260421070")
    effects = ["arbor_glass_shell"]
    for kind, shades in (("warm", 4), ("color", 5)):
        effects.extend(
            f"arbor_{kind}_core_{shade}" + ("" if level == 100 else f"_emit_{level}")
            for shade in range(shades) for level in range(0, 601, 25)
        )
    for name in effects:
        assert pak.has(NATIVE + f"vfx/effects/holiday_photo/{name}.efx.5965310")
        assert pak.has(NATIVE + f"holiday_photo/{name}.mdf2.51")
    return len(effects)


def verify_lantern_pack(path):
    pak = Pak(path)
    family = "character/_kit/_equipment/lantern/lantern_000/lantern_000"
    mesh = pak.read(NATIVE + family + ".mesh.260421070")
    if not mesh.startswith(b"MESH"):
        raise ValueError("The clear-candle lantern mesh is invalid.")
    for root in (NATIVE, NATIVE + "streaming/"):
        for kind in ("albd", "nrmr", "atoc", "wpms"):
            texture = pak.read(root + family + "_" + kind + ".tex" + TEX_VERSION)
            if not texture.startswith(b"TEX\0"):
                raise ValueError(f"The clear-candle lantern {kind} texture is invalid.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path, help="Reference DD2 installation with the authored holiday packs")
    parser.add_argument("output", type=Path, help="Destination ZIP")
    args = parser.parse_args()
    packs = args.game / "pak_mods"
    tree_pack = packs / "SacredArborLayeredLights.pak"
    lantern_pack = packs / "BAMageClearCandleLantern.pak"
    effect_count = verify_tree_pack(tree_pack)
    verify_lantern_pack(lantern_pack)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.output.parent) as directory:
        outfit_pack = Path(directory) / "HolidayMage.pak"
        materials = build_outfit(packs, outfit_pack)
        with ZipFile(args.output, "w", ZIP_DEFLATED) as release:
            for path in sorted((HERE / "payload").rglob("*")):
                if path.is_file():
                    release.write(path, path.relative_to(HERE).as_posix())
            release.write(HERE / "README.md", "README.md")
            release.write(HERE / "preview.png", "preview.png")
            release.write(HERE / "install.py", "install.py")
            release.write(tree_pack, "payload/pak_mods/SacredArborLayeredLights.pak")
            release.write(lantern_pack, "payload/pak_mods/BAMageClearCandleLantern.pak")
            release.write(outfit_pack, "payload/pak_mods/HolidayMage.pak")
            release.writestr("payload/reframework/data/Transmogify/holiday_mage_materials.json",
                             json.dumps(materials, indent=2) + "\n")
    with ZipFile(args.output) as release:
        assert release.testzip() is None
    print(f"Built {args.output} with {len(materials)} outfit material files and {effect_count} tree effects.")


if __name__ == "__main__":
    main()
