"""Write an original texture and sound for the example bundle."""

import argparse
import math
from pathlib import Path
from shutil import copyfile
import struct
import wave

from PIL import Image


def make_example(output):
    output.mkdir(parents=True, exist_ok=True)
    example = Path(__file__).resolve().parent / "example"
    for name in ("effect.json", "triangle.obj"):
        copyfile(example / name, output / name)
    glow = Image.new("RGBA", (64, 64))
    for y in range(64):
        for x in range(64):
            distance = math.hypot(x - 31.5, y - 31.5) / 31.5
            glow.putpixel((x, y), (255, 255, 255, round(255 * max(0, 1 - distance) ** 2)))
    glow.save(output / "glow.png")
    rate = 24000
    samples = bytearray()
    for index in range(rate // 3):
        time = index / rate
        envelope = min(1, time * 200) * math.exp(-12 * time)
        samples.extend(struct.pack("<h", round(13000 * envelope * math.sin(2 * math.pi * 740 * time))))
    with wave.open(str(output / "chime.wav"), "wb") as destination:
        destination.setparams((1, 2, rate, 0, "NONE", "not compressed"))
        destination.writeframes(samples)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    make_example(parser.parse_args().output)
