#!/usr/bin/env python3
"""Tests for scripts/make-crisa-cll.py and assets/fonts/crisa-cll.otf.

Run with the pinned EPUB font tools, like the other font tests:
    build/epub-font-tools/bin/python scripts/test-crisa-cll.py

The main proof compares the whole tables of the original and the built
font after the added circle entries are removed from the built font, and
compares the outline and width of every original glyph. Three mutation
tests change one outline, one anchor and one look-ahead class in a copy
and check that the comparison reports the change, so the proof cannot
pass vacuously.
"""
import copy
import io
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "sources/fonts/crisa-regular.otf"
BUILT = ROOT / "assets/fonts/crisa-cll.otf"
MAKER = ROOT / "scripts/make-crisa-cll.py"
GLYPH = "uni25CC"
# The ten marks of the book: six single vowels and four diphthongs.
SINGLES = ["abu", "ebu", "ibu", "obu", "ubu", "ybu"]
DIPHTHONGS = {"aubu": ("abu", "ubu"), "aibu": ("abu", "ibu"),
              "eibu": ("ebu", "ibu"), "oibu": ("obu", "ibu")}


def strip_circle(font):
    """A copy of the built font with every added circle entry removed."""
    # Load every table first: a deep copy of a font with lazy tables would
    # share the file reader and lose glyphs.
    for tag in list(font.keys()):
        font[tag]
    font = copy.deepcopy(font)
    order = [g for g in font.getGlyphOrder() if g != GLYPH]
    font.setGlyphOrder(order)
    font["maxp"].numGlyphs = len(order)
    del font["hmtx"].metrics[GLYPH]
    for table in font["cmap"].tables:
        if table.isUnicode():
            table.cmap.pop(0x25CC, None)
    font["GDEF"].table.GlyphClassDef.classDefs.pop(GLYPH, None)
    for lookup in font["GPOS"].table.LookupList.Lookup:
        for subtable in lookup.SubTable:
            coverage = getattr(subtable, "BaseCoverage", None)
            if coverage is not None and GLYPH in coverage.glyphs:
                index = coverage.glyphs.index(GLYPH)
                coverage.glyphs.pop(index)
                subtable.BaseArray.BaseRecord.pop(index)
                subtable.BaseArray.BaseCount = len(subtable.BaseArray.BaseRecord)
    for lookup in font["GSUB"].table.LookupList.Lookup:
        for subtable in lookup.SubTable:
            for attr in ("BacktrackCoverage", "InputCoverage", "LookAheadCoverage"):
                for coverage in getattr(subtable, attr, []):
                    if GLYPH in coverage.glyphs:
                        coverage.glyphs.remove(GLYPH)
    top = font["CFF "].cff.topDictIndex[0]
    del top.CharStrings.charStrings[GLYPH]
    if GLYPH in top.charset:
        top.charset.remove(GLYPH)
    return font


def table_text(font):
    """The XML dump of every table except name and CFF (checked apart)."""
    from fontTools.misc.xmlWriter import XMLWriter
    parts = {}
    for tag in font.keys():
        # GlyphOrder is compared separately in the tests; dumping it here
        # would also disturb fontTools' shared glyph-order state.
        if tag in ("name", "CFF ", "GlyphOrder"):
            continue
        buffer = io.BytesIO()
        writer = XMLWriter(buffer)
        font[tag].toXML(writer, font)
        writer.close()
        text = buffer.getvalue()
        if tag == "head":
            # checkSumAdjustment is recomputed over the whole font file on
            # every save, so it differs whenever the file differs at all.
            text = b"\n".join(line for line in text.split(b"\n")
                              if b"checkSumAdjustment" not in line)
        if tag == "hhea":
            # numberOfHMetrics is derived from the glyph count on save
            # (the original packs 111 glyphs into 109 metrics).
            text = b"\n".join(line for line in text.split(b"\n")
                              if b"numberOfHMetrics" not in line)
        parts[tag] = text
    return parts


def outlines(font):
    """(width, outline) for every glyph, drawn through a recording pen."""
    from fontTools.pens.recordingPen import RecordingPen
    glyph_set = font.getGlyphSet()
    result = {}
    for name in font.getGlyphOrder():
        pen = RecordingPen()
        glyph_set[name].draw(pen)
        result[name] = (glyph_set[name].width, pen.value)
    return result


def differences(original, built):
    """Names of the tables and glyphs in which a built font differs."""
    diffs = []
    stripped = strip_circle(built)
    old_tables = table_text(original)
    new_tables = table_text(stripped)
    diffs += [tag for tag in old_tables if old_tables[tag] != new_tables.get(tag)]
    old_outlines = outlines(original)
    new_outlines = outlines(stripped)
    diffs += [g for g in old_outlines if old_outlines[g] != new_outlines.get(g)]
    return diffs


class CrisaCll(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from fontTools.ttLib import TTFont
        cls.TTFont = TTFont
        cls.original = TTFont(SOURCE)
        cls.built = TTFont(BUILT)

    def test_remake_matches_committed_font(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "crisa-cll.otf"
            subprocess.run([sys.executable, str(MAKER), str(SOURCE), str(output)],
                           check=True, capture_output=True, text=True)
            self.assertEqual(output.read_bytes(), BUILT.read_bytes())

    def test_wrong_input_is_refused(self):
        with tempfile.TemporaryDirectory() as directory:
            bad = Path(directory) / "bad.otf"
            bad.write_bytes(b"not a font")
            result = subprocess.run([sys.executable, str(MAKER), str(bad),
                                     str(Path(directory) / "out.otf")],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("is not the expected Crisa font", result.stderr + result.stdout)

    def test_names_and_license_fields(self):
        names = {(n.nameID, n.toStr()) for n in self.built["name"].names}
        self.assertIn((1, "Crisa CLL"), names)
        self.assertIn((4, "Crisa CLL"), names)
        self.assertIn((6, "CrisaCLL"), names)
        self.assertEqual(self.built["CFF "].cff.fontNames, ["CrisaCLL"])
        top = self.built["CFF "].cff.topDictIndex[0]
        self.assertEqual((top.FullName, top.FamilyName), ("Crisa CLL", "Crisa CLL"))
        copyrights = [text for nid, text in names if nid == 0]
        self.assertTrue(all("tyPoland" in text and "SIL Open Font License" in text
                            for text in copyrights))
        self.assertTrue(any("dotted circle" in text for text in copyrights))

    def test_original_tables_and_outlines_unchanged(self):
        self.assertEqual(differences(self.original, self.built), [])
        self.assertEqual(self.built.getGlyphOrder()[:-1], self.original.getGlyphOrder())
        self.assertEqual(self.built.getGlyphOrder()[-1], GLYPH)
        self.assertEqual(self.built.getBestCmap()[0x25CC], GLYPH)

    def test_comparison_catches_an_outline_change(self):
        changed = self.TTFont(BUILT)
        top = changed["CFF "].cff.topDictIndex[0]
        char_string = top.CharStrings["py"]
        char_string.decompile()
        move = char_string.program.index("rmoveto")
        char_string.program[move - 2] += 1  # move the outline by one unit
        self.assertIn("py", differences(self.original, changed))

    def test_comparison_catches_an_anchor_change(self):
        changed = self.TTFont(BUILT)
        subtable = changed["GPOS"].table.LookupList.Lookup[1].SubTable[0]
        subtable.BaseArray.BaseRecord[0].BaseAnchor[0].XCoordinate += 1
        self.assertNotEqual(differences(self.original, changed), [])

    def test_comparison_catches_a_lookahead_change(self):
        changed = self.TTFont(BUILT)
        done = False
        for lookup in changed["GSUB"].table.LookupList.Lookup:
            for subtable in lookup.SubTable:
                for coverage in getattr(subtable, "LookAheadCoverage", []):
                    if coverage.glyphs:
                        coverage.glyphs[0] = "py" if coverage.glyphs[0] != "py" else "ty"
                        done = True
                        break
                if done:
                    break
            if done:
                break
        self.assertTrue(done, "no GSUB look-ahead coverage to mutate")
        self.assertNotEqual(differences(self.original, changed), [])

    def test_each_of_the_ten_marks_attaches_to_the_circle(self):
        built = self.built
        cmap = built.getBestCmap()
        ten = [cmap[point] for point in
               (0xEDA0, 0xEDA1, 0xEDA2, 0xEDA3, 0xEDA4, 0xEDA5)]
        ten += list(DIPHTHONGS)
        self.assertEqual(len(ten), 10)
        # The lookup that positions marks above a letter holds all ten
        # marks and an anchor for the circle.
        above = None
        for lookup in built["GPOS"].table.LookupList.Lookup:
            if lookup.LookupType != 4:
                continue
            for subtable in lookup.SubTable:
                if set(subtable.MarkCoverage.glyphs) == set(SINGLES) | set(DIPHTHONGS):
                    above = subtable
        self.assertIsNotNone(above, "no GPOS lookup positions the ten marks")
        for mark in ten:
            self.assertIn(mark, above.MarkCoverage.glyphs)
        self.assertIn(GLYPH, above.BaseCoverage.glyphs)
        index = above.BaseCoverage.glyphs.index(GLYPH)
        anchors = above.BaseArray.BaseRecord[index].BaseAnchor
        self.assertTrue(anchors and all(a is not None for a in anchors))
        # The ligature rules build each diphthong mark from its pair.
        ligatures = {}
        for lookup in built["GSUB"].table.LookupList.Lookup:
            if lookup.LookupType != 4:
                continue
            for subtable in lookup.SubTable:
                for first, entries in getattr(subtable, "ligatures", {}).items():
                    for entry in entries:
                        ligatures[entry.LigGlyph] = (first, *entry.Component)
        for glyph, pair in DIPHTHONGS.items():
            self.assertEqual(ligatures.get(glyph), pair, glyph)
        # The period rule has the circle in its backtrack class.
        found = False
        for lookup in built["GSUB"].table.LookupList.Lookup:
            if lookup.LookupType != 6:
                continue
            for subtable in lookup.SubTable:
                inputs = getattr(subtable, "InputCoverage", None)
                if inputs and set(inputs[0].glyphs) == set(SINGLES) | set(DIPHTHONGS):
                    if any(GLYPH in cov.glyphs
                           for cov in getattr(subtable, "BacktrackCoverage", [])):
                        found = True
        self.assertTrue(found, "circle missing from the period rule backtrack")


if __name__ == "__main__":
    unittest.main()
