#!/usr/bin/env python3
"""Make assets/fonts/crisa-cll.otf from sources/fonts/crisa-regular.otf.

Adds a dotted circle (U+25CC) so that a bare Zbalermorna vowel mark can be
shown on it (issue #617). The circle glyph is twelve small circles on a ring.
The new glyph gets a mark anchor in each GPOS mark-to-base lookup (so every
vowel mark attaches to it, above and below), and it joins the backtrack class
of the GSUB rule that would otherwise insert a period (denpabu) before a
vowel mark that follows no Crisa letter.

The input must be the pinned upstream file: the script checks its SHA-256
and stops with a clear message otherwise. The output is deterministic with
the pinned fontTools (scripts/epub-font-requirements.txt): the font is
opened with recalcTimestamp off, so no run-dependent data is written.

Usage: make-crisa-cll.py [INPUT [OUTPUT]]
Defaults: sources/fonts/crisa-regular.otf -> assets/fonts/crisa-cll.otf
"""

import hashlib
import math
import sys
from pathlib import Path

EXPECTED_SHA256 = "ef36e1fb84c82f0902ccca282204bb2e7476dd20bd1490775a519750cebb41b9"
GLYPH_NAME = "uni25CC"
CODEPOINT = 0x25CC

# Circle geometry (font units): twelve small circles on a ring.
ADVANCE = 560
CENTER_X, CENTER_Y = 280, 250
RING_RADIUS, DOT_RADIUS = 225, 26
DOTS = 12

# The ten vowel marks, as glyph names. The first six are single marks; the
# last four are the diphthong marks, which ligature rules build from pairs.
VOWEL_MARKS = ["abu", "ebu", "ibu", "obu", "ubu",
               "ybu", "aibu", "eibu", "oibu", "aubu"]
# The marks that sit below a letter, as glyph names.
BELOW_MARKS = ["patonga", "retonga", "citonga", "votonga", "bahebu",
               "tcenabu", "bahebu_bahebu", "bahebu_bahebu_bahebu"]
# Anchor heights on the circle: vowel marks sit above it, at y 657 (the
# height the font uses for marks over a letter), the marks below at y 0.
ABOVE_ANCHOR_Y = 657
BELOW_ANCHOR_Y = 0

NOTE = (" Added a dotted circle (U+25CC) with mark anchors for the bare "
        "Zbalermorna vowel marks, and renamed to Crisa CLL, by the CLL "
        "project (scripts/make-crisa-cll.py).")


def find_mark_base_lookups(font):
    """The two GPOS mark-to-base subtables, each found by its own marks.

    Returns {"above": subtable, "below": subtable}: the one that positions
    exactly the ten vowel marks (they sit above a letter), and the one that
    positions exactly the marks below a letter.
    """
    found = {}
    for lookup in font["GPOS"].table.LookupList.Lookup:
        if lookup.LookupType != 4:
            continue
        for subtable in lookup.SubTable:
            marks = set(subtable.MarkCoverage.glyphs)
            if marks == set(VOWEL_MARKS):
                found["above"] = subtable
            elif marks == set(BELOW_MARKS):
                found["below"] = subtable
    return found


def find_period_rule(font):
    """The one GSUB subtable that keeps a period off a vowel mark.

    Several chain-context subtables take the vowel marks as their input.
    The one to change is the one whose backtrack class holds the consonant
    letters (glyphs such as py, ty, ky): it is the rule that decides what
    may stand before a vowel mark without a period being inserted. Adding
    the circle to that backtrack class gives a mark on the circle the same
    standing, so it gets no extra period.
    """
    for lookup in font["GSUB"].table.LookupList.Lookup:
        if lookup.LookupType != 6:
            continue
        for subtable in lookup.SubTable:
            inputs = getattr(subtable, "InputCoverage", None)
            if not inputs or set(inputs[0].glyphs) != set(VOWEL_MARKS):
                continue
            backtrack = getattr(subtable, "BacktrackCoverage", None)
            if backtrack and "py" in backtrack[0].glyphs:
                return subtable
    return None


def main(argv):
    root = Path(__file__).resolve().parent.parent
    source = Path(argv[1]) if len(argv) > 1 else root / "sources/fonts/crisa-regular.otf"
    output = Path(argv[2]) if len(argv) > 2 else root / "assets/fonts/crisa-cll.otf"
    if len(argv) > 3:
        raise SystemExit("Usage: make-crisa-cll.py [INPUT [OUTPUT]]")

    digest = hashlib.sha256(source.read_bytes()).hexdigest()
    if digest != EXPECTED_SHA256:
        raise SystemExit(
            f"make-crisa-cll: {source} is not the expected Crisa font "
            f"(SHA-256 {digest}, expected {EXPECTED_SHA256}); refusing to patch it.")

    from fontTools.pens.t2CharStringPen import T2CharStringPen
    from fontTools.ttLib import TTFont
    from fontTools.ttLib.tables import otTables as ot

    font = TTFont(source, recalcTimestamp=False)

    mark_lookups = find_mark_base_lookups(font)
    if set(mark_lookups) != {"above", "below"}:
        raise SystemExit(
            f"make-crisa-cll: expected the two GPOS mark-to-base lookups in "
            f"{source}, found {sorted(mark_lookups)}; the input is not the "
            "expected font.")
    period_rule = find_period_rule(font)
    if period_rule is None:
        raise SystemExit(
            f"make-crisa-cll: no GSUB period rule for the vowel marks in {source}; "
            "the input is not the expected font.")

    # --- New glyph: the dotted circle, twelve dots on a ring. ---
    top = font["CFF "].cff.topDictIndex[0]
    private = top.Private if hasattr(top, "Private") else top.FDArray[0].Private
    glyph_set = font.getGlyphSet()
    pen = T2CharStringPen(ADVANCE - private.nominalWidthX, glyph_set)
    k = 0.5523
    for i in range(DOTS):
        angle = math.radians(30 * i)
        x = CENTER_X + RING_RADIUS * math.cos(angle)
        y = CENTER_Y + RING_RADIUS * math.sin(angle)
        r = DOT_RADIUS
        pen.moveTo((x + r, y))
        pen.curveTo((x + r, y + k * r), (x + k * r, y + r), (x, y + r))
        pen.curveTo((x - k * r, y + r), (x - r, y + k * r), (x - r, y))
        pen.curveTo((x - r, y - k * r), (x - k * r, y - r), (x, y - r))
        pen.curveTo((x + k * r, y - r), (x + r, y - k * r), (x + r, y))
        pen.closePath()
    char_string = pen.getCharString(private, font["CFF "].cff.GlobalSubrs)

    order = font.getGlyphOrder()
    if GLYPH_NAME in order:
        raise SystemExit(f"make-crisa-cll: {source} already has {GLYPH_NAME}.")
    order.append(GLYPH_NAME)
    char_strings = top.CharStrings
    char_strings.charStringsIndex.append(char_string)
    char_strings.charStrings[GLYPH_NAME] = len(char_strings.charStringsIndex) - 1
    if top.charset is not order and GLYPH_NAME not in top.charset:
        top.charset.append(GLYPH_NAME)
    font.setGlyphOrder(list(order))
    font["hmtx"].metrics[GLYPH_NAME] = (ADVANCE, CENTER_X - RING_RADIUS - DOT_RADIUS)
    for table in font["cmap"].tables:
        if table.isUnicode():
            table.cmap[CODEPOINT] = GLYPH_NAME
    font["GDEF"].table.GlyphClassDef.classDefs[GLYPH_NAME] = 1  # base glyph

    # --- Mark anchors: one on the circle in each mark-to-base lookup. ---
    for name, y in (("above", ABOVE_ANCHOR_Y), ("below", BELOW_ANCHOR_Y)):
        subtable = mark_lookups[name]
        anchor = ot.Anchor()
        anchor.Format = 1
        anchor.XCoordinate = CENTER_X
        anchor.YCoordinate = y
        record = ot.BaseRecord()
        record.BaseAnchor = [anchor]
        subtable.BaseCoverage.glyphs.append(GLYPH_NAME)
        subtable.BaseArray.BaseRecord.append(record)
        subtable.BaseArray.BaseCount = len(subtable.BaseArray.BaseRecord)

    # --- No extra period before a mark that sits on the circle. ---
    period_rule.BacktrackCoverage[0].glyphs.append(GLYPH_NAME)

    font["maxp"].numGlyphs = len(order)

    # --- Names: "Crisa CLL" / "CrisaCLL"; copyright and license stay. ---
    for record in font["name"].names:
        if record.nameID in (1, 4, 16):
            record.string = "Crisa CLL"
        elif record.nameID == 6:
            record.string = "CrisaCLL"
        elif record.nameID == 3:
            record.string = "CrisaCLL"
        elif record.nameID in (0, 10):
            text = record.toStr()
            if "dotted circle" not in text:
                record.string = text + NOTE
    font["CFF "].cff.fontNames = ["CrisaCLL"]
    top.FullName = "Crisa CLL"
    top.FamilyName = "Crisa CLL"

    output.parent.mkdir(parents=True, exist_ok=True)
    font.save(output)
    print(f"make-crisa-cll: wrote {output} from {source}")


if __name__ == "__main__":
    main(sys.argv)
