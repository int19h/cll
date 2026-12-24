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


# The ten distinct dotted-circle strings of section 3.12: U+ED9A, U+25CC
# and each of the ten vowel marks (the diphthongs are mark pairs). The i
# and u strings also occur in the prose, for twelve uses in all.
CIRCLE_STRINGS = [
    "\ued9a\u25cc" + mark
    for mark in ("\ueda0", "\ueda1", "\ueda2", "\ueda3", "\ueda4", "\ueda5",
                 "\ueda0\ueda4", "\ueda0\ueda2", "\ueda1\ueda2", "\ueda3\ueda2")
]
CENTER_TOLERANCE = 8  # pixels at the 112px render size


def draw_at(text, font):
    """The ink of a string drawn at a fixed position, as a set of points."""
    image = Image.new("L", (1024, 1024), 255)
    ImageDraw.Draw(image).text((512, 512), text, font=font, fill=0,
                               features=zbale.FEATURES)
    gray = image.point(lambda v: 255 if v < 128 else 0)
    bbox = gray.getbbox()
    assert bbox is not None, f"rendering has no ink for {text!r}"
    return {(x, y) for y in range(bbox[1], bbox[3]) for x in range(bbox[0], bbox[2])
            if gray.getpixel((x, y))}, bbox


def check_circle_strings(font):
    circle, circle_bbox = draw_at("\u25cc", font)
    circle_center = (circle_bbox[0] + circle_bbox[2]) / 2
    for text in CIRCLE_STRINGS:
        image = zbale.render(text, font)
        bbox, size = ink_size(image)
        assert bbox[0] > 0 and bbox[1] > 0 and bbox[2] < image.width and bbox[3] < image.height, \
            f"ink touches the border for {text!r}: {bbox} in {image.size}"
        big = Image.new("RGB", (4096, 1024), "white")
        ImageDraw.Draw(big).text((512, 512), text, font=font, fill="black", features=zbale.FEATURES)
        _, unclipped = ink_size(big)
        assert size == unclipped, f"clipped ink for {text!r}: {size} != {unclipped}"
        # Draw the circle alone and the circle with its mark at the same
        # baseline position. The mark must sit above: the lower edge of
        # the ink stays where the circle's is, all the added ink is above
        # the circle, and the added ink is centred over the circle.
        pair, pair_bbox = draw_at(text, font)
        assert pair_bbox[3] == circle_bbox[3], \
            f"lower ink edge moved for {text!r}: {pair_bbox[3]} != {circle_bbox[3]}"
        added = pair - circle
        assert added, f"the mark added no ink for {text!r}"
        assert max(y for _, y in added) < circle_bbox[1], \
            f"added ink is not all above the circle for {text!r}: " \
            f"lowest added ink at y {max(y for _, y in added)} >= {circle_bbox[1]}"
        added_center = sum(x for x, _ in added) / len(added)
        assert abs(added_center - circle_center) <= CENTER_TOLERANCE, \
            f"mark not centred over the circle for {text!r}: " \
            f"centre {added_center:.1f} vs circle {circle_center:.1f}"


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
