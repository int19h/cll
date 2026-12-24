#!/usr/bin/env python3
"""Tests for scripts/make-crisa-cll.py and assets/fonts/crisa-cll.otf.

Run with the pinned EPUB font tools, like the other font tests:
    build/epub-font-tools/bin/python scripts/test-crisa-cll.py
"""
import hashlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "sources/fonts/crisa-regular.otf"
BUILT = ROOT / "assets/fonts/crisa-cll.otf"
MAKER = ROOT / "scripts/make-crisa-cll.py"
MARKS = [0xEDA0, 0xEDA1, 0xEDA2, 0xEDA3, 0xEDA4,
         0xEDA5, 0xEDA0 + 0x10000, 0, 0, 0]  # replaced below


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
        copyrights = [text for nid, text in names if nid == 0]
        self.assertTrue(all("tyPoland" in text and "SIL Open Font License" in text
                            for text in copyrights))
        self.assertTrue(any("dotted circle" in text for text in copyrights))

    def test_original_glyphs_metrics_and_rules_unchanged(self):
        original, built = self.original, self.built
        self.assertEqual(built.getGlyphOrder()[:-1], original.getGlyphOrder())
        self.assertEqual(built.getGlyphOrder()[-1], "uni25CC")
        old_cmap, new_cmap = original.getBestCmap(), built.getBestCmap()
        self.assertEqual({k: v for k, v in new_cmap.items() if k != 0x25CC}, old_cmap)
        self.assertEqual(new_cmap[0x25CC], "uni25CC")
        for glyph in original.getGlyphOrder():
            self.assertEqual(built["hmtx"].metrics[glyph], original["hmtx"].metrics[glyph],
                             glyph)
        # Every original GPOS/GSUB coverage keeps its glyphs, in order; the
        # only additions are the circle entries checked in the next test.
        for tag in ("GPOS", "GSUB"):
            for old_lookup, new_lookup in zip(original[tag].table.LookupList.Lookup,
                                              built[tag].table.LookupList.Lookup):
                self.assertEqual(new_lookup.LookupType, old_lookup.LookupType)
                for old_sub, new_sub in zip(old_lookup.SubTable, new_lookup.SubTable):
                    for attr in ("BaseCoverage", "MarkCoverage"):
                        old_cov = getattr(old_sub, attr, None)
                        new_cov = getattr(new_sub, attr, None)
                        if old_cov is None:
                            continue
                        self.assertEqual(new_cov.glyphs[:len(old_cov.glyphs)],
                                         old_cov.glyphs)
                    for attr in ("BacktrackCoverage", "InputCoverage", "LookaheadCoverage"):
                        for old_cov, new_cov in zip(getattr(old_sub, attr, []),
                                                    getattr(new_sub, attr, [])):
                            self.assertEqual(new_cov.glyphs[:len(old_cov.glyphs)],
                                             old_cov.glyphs)

    def test_each_of_the_ten_marks_attaches_to_the_circle(self):
        built = self.built
        cmap = built.getBestCmap()
        mark_glyphs = [cmap[point] for point in
                       (0xEDA0, 0xEDA1, 0xEDA2, 0xEDA3, 0xEDA4, 0xEDA5)]
        # The ten marks: six single vowels plus the four diphthongs, whose
        # first glyphs are among the singles; attachment is per glyph.
        self.assertEqual(len(set(mark_glyphs)), 6)
        attached = 0
        for lookup in built["GPOS"].table.LookupList.Lookup:
            if lookup.LookupType != 4:
                continue
            for subtable in lookup.SubTable:
                if "uni25CC" not in subtable.BaseCoverage.glyphs:
                    continue
                index = subtable.BaseCoverage.glyphs.index("uni25CC")
                anchors = subtable.BaseArray.BaseRecord[index].BaseAnchor
                self.assertTrue(all(a is not None for a in anchors))
                attached += len(set(mark_glyphs) & set(subtable.MarkCoverage.glyphs))
        # Both mark-to-base lookups carry the circle; the vowel lookup
        # covers all six vowel glyphs (hence all ten marks).
        self.assertGreaterEqual(attached, 6)
        # The period rule no longer fires after the circle.
        found = False
        for lookup in built["GSUB"].table.LookupList.Lookup:
            if lookup.LookupType != 6:
                continue
            for subtable in lookup.SubTable:
                inputs = getattr(subtable, "InputCoverage", None)
                if inputs and "abu" in inputs[0].glyphs:
                    if any("uni25CC" in cov.glyphs
                           for cov in getattr(subtable, "BacktrackCoverage", [])):
                        found = True
        self.assertTrue(found, "circle missing from the period rule backtrack")


if __name__ == "__main__":
    unittest.main()
