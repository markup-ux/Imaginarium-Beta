"""Stage exact Homecoming archive members for the direct FX reader."""
import argparse
from hashlib import sha256
import json
import sys
from pathlib import Path

PIGG_TOOLS = Path(__file__).resolve().parents[1] / "motion-library/.local/cox-sidekick/tools/pigg-wrangler"


SOURCES = {
    "fxinfo.bin": ("live/bin_fxinfo.pigg", "bin/fxinfo.bin"),
    "particles.bin": ("live/bin_particles.pigg", "bin/particles.bin"),
    "behaviors.bin": ("live/bin.pigg", "bin/behaviors.bin"),
    "tricks.bin": ("live/bin.pigg", "bin/tricks.bin"),
    "IceHands.bin": ("issue24/stage1.pigg",
                     "geobin/object_library/fx/Super_Powers/ColdControl/IceHands/IceHands.bin"),
    "IceHands.geo": ("issue24/stage1.pigg",
                     "object_library/FX/SUPER_POWERS/ColdControl/IceHands/IceHands.geo"),
}
for texture, directory in {
    "IceCrystal03": "SUPER_POWERS/Cold_Control",
    "IceCrystal02": "SUPER_POWERS/Cold_Control",
    "Generic_glow1": "SUPER_POWERS/GENERIC_BIN",
    "mist2": "WORLD",
    "snow_flake": "SUPER_POWERS/Cold_Control",
    "FrostHead": "SUPER_POWERS/Cold_Control",
    "icearmor": "SUPER_POWERS/Cold_Control",
    "icearmor_sheen": "SUPER_POWERS/Cold_Control",
    "Glow_03_funkycloud": "SUPER_POWERS/GENERIC_BIN",
    "glow": "SUPER_POWERS",
    "smoke": "SUPER_POWERS/particles/gdc",
    "electricring1copy": "WORLD",
}.items():
    member = f"texture_library/FX/{directory}/{texture}.texture"
    SOURCES[texture + ".texture"] = ("issue24/stage1b.pigg", member)


SOURCES.update({
    "DeepFreeze.geo": ("issue24/stage1.pigg", "object_library/FX/SUPER_POWERS/ColdControl/DeepFreeze/DeepFreeze.geo"),
    "IceSlick.texture": ("issue24/stage1b.pigg", "texture_library/FX/SUPER_POWERS/Cold_Control/IceSlick.texture"),
    "Glacier.texture": ("issue24/stage1b.pigg", "texture_library/FX/SUPER_POWERS/Cold_Control/Glacier.texture"),
    "Splat_ElectricRing.texture": ("issue24/stage1b.pigg", "texture_library/FX/Splat_ElectricRing.texture"),
    "chillhands.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/chillhands.ogg"),
    "chillingtouch3.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/chillingtouch3.ogg"),
    "Coldblast2.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/Coldblast2.ogg"),
    "cold_loop.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/cold_loop.ogg"),
    "frost.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/frost.ogg"),
    "Ice1_loop.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/Ice1_loop.ogg"),
    "Ice7.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/Ice7.ogg"),
    "IceArmor.geo": ("issue24/stage1.pigg", "object_library/FX/SUPER_POWERS/ColdControl/IceArmor/IceArmor.geo"),
    "TempCtrl.geo": ("issue24/stage1.pigg", "object_library/FX/SUPER_POWERS/ColdControl/TempCtrl/TempCtrl.geo"),
    "IceArmorWind1.texture": ("issue24/stage1b.pigg", "texture_library/FX/SUPER_POWERS/Cold_Control/IceArmorWind1.texture"),
    "blizzard.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/blizzard.ogg"),
})


SOURCES.update({
    "IceBlast.geo": ("issue24/stage1.pigg", "object_library/FX/SUPER_POWERS/ColdControl/IceBolt/IceBlast.geo"),
    "IceBolt.geo": ("issue24/stage1.pigg", "object_library/FX/SUPER_POWERS/ColdControl/IceBolt/IceBolt.geo"),
    "Ember01.texture": ("issue24/stage1b.pigg", "texture_library/FX/SUPER_POWERS/Ember01.texture"),
    "Ember02.texture": ("issue24/stage1b.pigg", "texture_library/FX/SUPER_POWERS/Ember02.texture"),
    "Generic_HitFlash.texture": ("issue24/stage1b.pigg", "texture_library/FX/SUPER_POWERS/GENERIC_BIN/Generic_HitFlash.texture"),
    "Freezeray2.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/Freezeray2.ogg"),
    "Ice8.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/Ice8.ogg"),
    "Ice9.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/Ice9.ogg"),
    "bittericethrow3.ogg": ("issue24/stage2b.pigg", "sound/Ogg/Powers/bittericethrow3.ogg"),
})


def stage(root, output):
    sys.path.insert(0, str(PIGG_TOOLS))
    from pigg_wrangler.pigg import PiggArchive

    main_archive = "live/bin.pigg"
    archives = {main_archive: PiggArchive(root / main_archive)}
    build = archives[main_archive].extract("data.ver").decode("ascii").strip()
    payload = {}
    for name, (archive, member) in SOURCES.items():
        if archive not in archives:
            archives[archive] = PiggArchive(root / archive)
        original = archives[archive].extract(member)
        payload[name] = (original, archive, member)
    output.mkdir(parents=True, exist_ok=True)
    manifest = {}
    for name, (original, archive, member) in payload.items():
        target = output / name
        target.write_bytes(original)
        digest = sha256(original).hexdigest()
        if sha256(target.read_bytes()).hexdigest() != digest:
            raise ValueError(f"Failed verifying original bytes for {name}.")
        manifest[name] = {"archive": archive, "member": member,
                          "bytes": len(original), "sha256": digest}
    (output / "source.json").write_text(json.dumps({"build": build, "files": manifest}, indent=2) + "\n",
                                       encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--homecoming-assets", type=Path, required=True)
    args = parser.parse_args()
    stage(args.homecoming_assets, args.output)
