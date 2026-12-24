#!/usr/bin/env python3
"""Make assets/fonts/crisa-cll.otf from sources/fonts/crisa-regular.otf.

Adds a dotted circle (U+25CC) so that a bare Zbalermorna vowel mark can be
shown on it (issue #617). The circle glyph is twelve small circles on a ring,
as in the approved prototype. The new glyph gets a mark anchor in each GPOS
mark-to-base lookup (so every vowel mark attaches to it, above and below),
and it joins the backtrack class of the GSUB rule that would otherwise insert
a period (denpabu) before a vowel mark that follows no Crisa letter.

The input must be the pinned upstream file: the script checks its SHA-256
and stops with a clear message otherwise. The output is deterministic with
the pinned fontTools (scripts/epub-font-requirements.txt): the head
timestamps of the original are kept and no run-dependent data is written.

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

# Circle geometry, as in the approved prototype (font units).
ADVANCE = 560
CENTER_X, CENTER_Y = 280, 250
RING_RADIUS, DOT_RADIUS = 225, 26
DOTS = 12

VOWEL_MARKS = ["abu", "ebu", "ibu", "obu", "ubu",
               "ybu", "aibu", "eibu", "oibu", "aubu"]
MARK_ANCHORS = [(1, 657), (2, 0)]  # (mark class is implicit; y per lookup role)

NOTE = (" Added a dotted circle (U+25CC) with mark anchors for the bare "
        "Zbalermorna vowel marks, and renamed to Crisa CLL, by the CLL "
        "project (scripts/make-crisa-cll.py).")


def find_mark_base_lookups(font):
    """GPOS mark-to-base lookups, found by the marks they position."""
    found = []
    for lookup in font["GPOS"].table.LookupList.Lookup:
        if lookup.LookupType != 4:
            continue
        for subtable in lookup.SubTable:
            marks = set(subtable.MarkCoverage.glyphs)
            if marks and marks.issubset(set(VOWEL_MARKS) | set(subtable.MarkCoverage.glyphs)):
                if set(VOWEL_MARKS) & marks or any(
                        g.endswith("tonga") or g.endswith("bu") for g in marks):
                    found.append((lookup, subtable))
                    break
    return found


def find_period_rule(font):
    """The GSUB chain-context rule whose input is the vowel marks.

    That rule inserts a period before a vowel mark that follows no Crisa
    letter. Returning its subtables lets the caller add the circle to the
    backtrack class, so a mark on the circle gets no extra period.
    """
    found = []
    for lookup in font["GSUB"].table.LookupList.Lookup:
        if lookup.LookupType != 6:
            continue
        for subtable in lookup.SubTable:
            inputs = getattr(subtable, "InputCoverage", None)
            if inputs and set(inputs[0].glyphs) == set(VOWEL_MARKS):
                found.append(subtable)
    return found


def main(argv):
    root = Path(__file__).resolve().parent.parent
    source = Path(argv[1]) if len(argv) > 1 else root / "sources/fonts/crisa-regular.otf"
    output = Path(argv[2]) if len(argv) > 2 else root / "assets/fonts/crisa-cll.otf"
    if len(argv) > 3:
        raise SystemExit(__doc__.splitlines()[-2])

    digest = hashlib.sha256(source.read_bytes()).hexdigest()
    if digest != EXPECTED_SHA256:
        raise SystemExit(
            f"make-crisa-cll: {source} is not the expected Crisa font "
            f"(SHA-256 {digest}, expected {EXPECTED_SHA256}); refusing to patch it.")

    from fontTools.pens.t2CharStringPen import T2CharStringPen
    from fontTools.ttLib import TTFont
    from fontTools.ttLib.tables import otTables as ot

    font = TTFont(source)
    created, modified = font["head"].created, font["head"].modified

    mark_lookups = find_mark_base_lookups(font)
    if len(mark_lookups) != 2:
        raise SystemExit(
            f"make-crisa-cll: expected 2 GPOS mark-to-base lookups in {source}, "
            f"found {len(mark_lookups)}; the input is not the expected font.")
    period_rules = find_period_rule(font)
    if not period_rules:
        raise SystemExit(
            f"make-crisa-cll: no GSUB period rule for the vowel marks in {source}; "
            "the input is not the expected font.")

    # --- New glyph: twelve dots on a ring (the prototype's dotted circle). ---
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

    # --- Mark anchors: one per mark-to-base lookup, at the prototype heights. ---
    for index, (lookup, subtable) in enumerate(mark_lookups):
        y = (657, 0)[index]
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
    # The prototype patches the first matching subtable (the one whose
    # backtrack class lists the consonant bases); keep exactly that scope.
    period_rules[0].BacktrackCoverage[0].glyphs.append(GLYPH_NAME)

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

    font["head"].created, font["head"].modified = created, modified
    font.recalcTimestamp = False  # keep the original timestamps: no run data
    output.parent.mkdir(parents=True, exist_ok=True)
    font.save(output)
    print(f"make-crisa-cll: wrote {output} from {source}")


if __name__ == "__main__":
    main(sys.argv)
