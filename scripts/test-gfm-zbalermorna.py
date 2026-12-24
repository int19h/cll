#!/usr/bin/env python3
"""Check the Zbalermorna specimen renderer on three fixed strings:
a single letter (U+ED80), the vowel marks U+EDB0..U+EDB4, and the full
joined name string used in chapter 3. Each rendering must have ink
entirely inside its white border, with the same ink bounding-box size
as an unclipped rendering on a large canvas in the same environment.
"""
import importlib.util
import sys
from pathlib import Path

sys.dont_write_bytecode = True

from PIL import Image, ImageDraw, ImageFont, features

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("zbale", ROOT / "scripts" / "gfm-zbalermorna.py")
zbale = importlib.util.module_from_spec(spec)
spec.loader.exec_module(zbale)

STRINGS = [
    "\ued80",
    "\uedb0\uedb1\uedb2\uedb3\uedb4",
    "\ued82\uedb0\ued81\ued94\uedb2\ued97\uedb0\ued85",
]


def ink_size(image):
    bbox = image.convert("L").point(lambda v: 255 if v < 128 else 0).getbbox()
    assert bbox is not None, "rendering has no ink"
    return bbox, (bbox[2] - bbox[0], bbox[3] - bbox[1])


# The twelve dotted-circle strings of section 3.12: U+ED9A, U+25CC and
# each of the ten vowel marks (the diphthongs are mark pairs).
CIRCLE_STRINGS = [
    "\ued9a\u25cc" + mark
    for mark in ("\ueda0", "\ueda1", "\ueda2", "\ueda3", "\ueda4", "\ueda5",
                 "\ueda0\ueda4", "\ueda0\ueda2", "\ueda1\ueda2", "\ueda3\ueda2")
] + ["\ued9a\u25cc\ueda2", "\ued9a\u25cc\ueda4"]


def check_circle_strings(font):
    _, circle_size = ink_size(zbale.render("\u25cc", font))
    for text in CIRCLE_STRINGS:
        image = zbale.render(text, font)
        bbox, size = ink_size(image)
        assert bbox[0] > 0 and bbox[1] > 0 and bbox[2] < image.width and bbox[3] < image.height, \
            f"ink touches the border for {text!r}: {bbox} in {image.size}"
        big = Image.new("RGB", (4096, 1024), "white")
        ImageDraw.Draw(big).text((512, 512), text, font=font, fill="black", features=zbale.FEATURES)
        _, unclipped = ink_size(big)
        assert size == unclipped, f"clipped ink for {text!r}: {size} != {unclipped}"
        # The mark attaches above the circle: the pair is no wider than
        # the circle alone, and taller, because the mark sits on top.
        assert size[0] == circle_size[0], \
            f"mark does not attach to the circle for {text!r}: width {size[0]} != {circle_size[0]}"
        assert size[1] > circle_size[1], \
            f"no mark above the circle for {text!r}: height {size[1]} <= {circle_size[1]}"


def main():
    assert features.check("raqm"), "Pillow RAQM shaping support is required"
    font = ImageFont.truetype(str(ROOT / "assets" / "fonts" / "crisa-cll.otf"), 112)
    check_circle_strings(font)
    for text in STRINGS:
        image = zbale.render(text, font)
        bbox, size = ink_size(image)
        assert bbox[0] > 0 and bbox[1] > 0 and bbox[2] < image.width and bbox[3] < image.height, \
            f"ink touches the border for {text!r}: {bbox} in {image.size}"
        big = Image.new("RGB", (4096, 1024), "white")
        ImageDraw.Draw(big).text((512, 512), text, font=font, fill="black", features=zbale.FEATURES)
        _, unclipped = ink_size(big)
        assert size == unclipped, f"clipped ink for {text!r}: {size} != {unclipped}"
        assert len(set(image.convert("L").getdata())) > 2, "rendering is not antialiased text"
    print(f"zbalermorna fixtures OK ({len(STRINGS)} strings)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
