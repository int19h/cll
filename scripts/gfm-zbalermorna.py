#!/usr/bin/env python3
"""Render Zbalermorna strings to small white-backed PNG specimens.

Usage: gfm-zbalermorna.py STRINGS.txt OUTDIR [FONT]

Each line of STRINGS.txt is one whole string. The output filename is the
string's uppercase hex code points joined by hyphens. Rendering uses
Pillow with RAQM shaping and the font features from assets/css/master.css
(liga, clig, dlig, hlig), above display resolution with padding, so the
inline height of 28px in the Markdown downscales a larger rendering.
Fails when shaping is unavailable, a string has no ink, or ink would
touch the edge of its image (clipping).
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, features

FEATURES = ["+liga", "+clig", "+dlig", "+hlig"]
RENDER_SIZE = 112  # 4x the 28px display height
PAD = 24


def filename_for(text):
    return "-".join(format(ord(ch), "04X") for ch in text) + ".png"


def render(text, font):
    probe = Image.new("RGB", (8, 8), "white")
    draw = ImageDraw.Draw(probe)
    bbox = draw.textbbox((0, 0), text, font=font, features=FEATURES)
    width = bbox[2] - bbox[0] + 2 * PAD
    height = bbox[3] - bbox[1] + 2 * PAD
    if width <= 2 * PAD or height <= 2 * PAD:
        raise SystemExit(f"zbalermorna: no ink for U+{[format(ord(c), '04X') for c in text]}")
    image = Image.new("RGB", (width, height), "white")
    draw = ImageDraw.Draw(image)
    draw.text((PAD - bbox[0], PAD - bbox[1]), text, font=font, fill="black", features=FEATURES)
    # Ink must sit entirely inside a white border (no clipping).
    gray = image.convert("L")
    ink = gray.point(lambda v: 255 if v < 128 else 0).getbbox()
    if ink is None:
        raise SystemExit("zbalermorna: rendered string has no ink")
    if ink[0] <= 0 or ink[1] <= 0 or ink[2] >= width or ink[3] >= height:
        raise SystemExit("zbalermorna: ink touches the image edge (clipped)")
    return image


def main(argv):
    if len(argv) not in (3, 4):
        raise SystemExit(__doc__.splitlines()[2])
    if not features.check("raqm"):
        raise SystemExit("zbalermorna: Pillow RAQM shaping support is required")
    strings_path, outdir = Path(argv[1]), Path(argv[2])
    font_path = argv[3] if len(argv) == 4 else "assets/fonts/crisa-regular.otf"
    font = ImageFont.truetype(font_path, RENDER_SIZE)
    texts = [line for line in strings_path.read_text(encoding="utf-8").split("\n") if line != ""]
    outdir.mkdir(parents=True, exist_ok=True)
    for text in texts:
        render(text, font).save(outdir / filename_for(text))
    print(f"zbalermorna: rendered {len(texts)} specimens to {outdir}")


if __name__ == "__main__":
    main(sys.argv)
