"""Decode the locally extracted original Ice Control Ogg samples to PCM for XAudio2."""
import argparse
from pathlib import Path
import subprocess

SOUNDS = ("ice7", "ice1_loop", "chillingtouch3", "coldblast2", "cold_loop", "frost", "chillhands", "blizzard", "ice9", "freezeray2", "ice8", "bittericethrow3")
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("assets", type=Path)
parser.add_argument("output", type=Path)
parser.add_argument("--ffmpeg", default="ffmpeg")
args = parser.parse_args()
inputs = {path.stem.lower(): path for path in args.assets.glob("*.ogg")}
missing = sorted(set(SOUNDS) - inputs.keys())
if missing:
    raise SystemExit("Missing original Homecoming Ogg samples: " + ", ".join(missing))
args.output.mkdir(parents=True, exist_ok=True)
for name in SOUNDS:
    subprocess.run([args.ffmpeg, "-nostdin", "-y", "-v", "error", "-i", str(inputs[name]),
                    "-map", "0:a:0", "-map_metadata", "-1", "-c:a", "pcm_s16le",
                    str(args.output / (name + ".wav"))], check=True)
