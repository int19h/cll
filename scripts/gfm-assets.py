#!/usr/bin/env python3
"""Copy the chapter pictures named in the GFM manifest into the edition.

Usage: gfm-assets.py MANIFEST.json OUTDIR

Paths in the manifest are repository-relative (assets/media/...). A PNG
with transparency (black ink that would vanish on a dark surface) is
composited onto an opaque white backing at its original dimensions.
Already opaque assets are copied byte for byte.
"""
import json
import shutil
import sys
from pathlib import Path

from PIL import Image


def main(argv):
    if len(argv) != 3:
        raise SystemExit("Usage: gfm-assets.py MANIFEST.json OUTDIR")
    manifest = json.loads(Path(argv[1]).read_text(encoding="utf-8"))
    outdir = Path(argv[2])
    copied = 0
    for rel in manifest["media"]:
        src = Path(rel)
        if not src.is_file():
            raise SystemExit(f"gfm-assets: referenced media file is missing: {rel}")
        dest = outdir / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        image = Image.open(src)
        has_alpha = image.mode in ("RGBA", "LA", "PA") or (
            image.mode == "P" and "transparency" in image.info
        )
        if has_alpha:
            rgba = image.convert("RGBA")
            if rgba.getchannel("A").getextrema()[0] < 255:
                backing = Image.new("RGB", rgba.size, "white")
                backing.paste(rgba, mask=rgba.getchannel("A"))
                backing.save(dest)
                copied += 1
                continue
        shutil.copyfile(src, dest)
        copied += 1
    print(f"gfm-assets: copied {copied} media files to {outdir}")


if __name__ == "__main__":
    main(sys.argv)
