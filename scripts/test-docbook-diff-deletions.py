#!/usr/bin/env python3
"""Regressions for deleted material in DocBook comparisons (issue #165)."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

SCRIPT = Path(__file__).with_name('docbook-diff.py')
KEEP = 'Keep this sentence unchanged across the two versions.'
DELETED = 'DELETED_SENTINEL This explanation must remain in the comparison.'


class DeletionTests(unittest.TestCase):
    def compare(self, old, new):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        for name, content in [('old', old), ('new', new)]:
            chapter = root / name / 'chapters' / '01.xml'
            chapter.parent.mkdir(parents=True)
            chapter.write_text('<chapter xml:id="chapter-a"><title>Chapter</title>'
                               '<section xml:id="section-a"><title>Section</title>'
                               + content + '</section></chapter>')
        output = root / 'out' / 'chapters' / '01.xml'
        output.parent.mkdir(parents=True)
        output.write_text('OUTPUT_UNTOUCHED')
        result = subprocess.run([sys.executable, str(SCRIPT), str(root / 'old'),
                                 str(root / 'new'), str(root / 'out')],
                                capture_output=True, text=True)
        return result, output.read_text()

    def assert_deleted(self, old, new, order):
        result, output = self.compare(old, new)
        self.assertEqual(result.returncode, 0, result.stderr)
        root = ET.fromstring(output)
        marked = [''.join(el.itertext()) for el in root.iter()
                  if el.get('revisionflag') == 'deleted']
        self.assertTrue(any(DELETED in text for text in marked), output)
        text = ''.join(root.itertext())
        self.assertEqual([text.index(value) for value in order],
                         sorted(text.index(value) for value in order))
        self.assertNotIn('unplaced', json.loads(result.stdout)['stats'])

    def test_removed_preceding_wrapper(self):
        self.assert_deleted('<blockquote><informalexample><para>' + KEEP
                            + '</para></informalexample><para>' + DELETED
                            + '</para></blockquote>',
                            '<blockquote><para>' + KEEP + '</para></blockquote>',
                            [KEEP, DELETED])

    def test_removed_following_wrapper(self):
        self.assert_deleted('<blockquote><para>' + DELETED
                            + '</para><informalexample><para>' + KEEP
                            + '</para></informalexample></blockquote>',
                            '<blockquote><para>' + KEEP + '</para></blockquote>',
                            [DELETED, KEEP])

    def test_multiple_deletions_keep_order(self):
        self.assert_deleted('<blockquote><informalexample><para>' + KEEP
                            + '</para></informalexample><para>' + DELETED
                            + '</para><para>SECOND_DELETION</para></blockquote>',
                            '<blockquote><para>' + KEEP + '</para></blockquote>',
                            [KEEP, DELETED, 'SECOND_DELETION'])

    def test_nearest_surviving_section(self):
        self.assert_deleted('<blockquote><informalexample><para>' + KEEP
                            + '</para></informalexample><para>' + DELETED
                            + '</para></blockquote>', '<para>' + KEEP + '</para>',
                            [KEEP, DELETED])

    def test_removed_own_text_with_surviving_nested_comment(self):
        # Issue #606: the old natlang is removed and the new one inserted,
        # but the nested comment stays. The old natlang's own formula must
        # still appear, marked as removed; the comment must appear once,
        # unmarked.
        old = ('<example xml:id="e1"><title>Ex</title><interlinear-gloss>'
               '<jbo>ci\'i no</jbo><natlang>infinity zero</natlang>'
               '<natlang><dbinlinemath>ALEF<subscript>0</subscript></dbinlinemath> '
               '<comment>(a transfinite cardinal)</comment></natlang>'
               '</interlinear-gloss></example>')
        new = ('<example xml:id="e1"><title>Ex</title><interlinear-gloss>'
               '<jbo>ci\'i no</jbo><natlang>infinity zero</natlang>'
               '<natlang><mmlinlinemath><msub><mi>ALEF</mi><mn>0</mn></msub></mmlinlinemath> '
               '<comment>(a transfinite cardinal)</comment></natlang>'
               '</interlinear-gloss></example>')
        result, output = self.compare(old, new)
        self.assertEqual(result.returncode, 0, result.stderr)
        root = ET.fromstring(output)
        deleted = [el for el in root.iter() if el.get('revisionflag') == 'deleted']
        self.assertTrue(any(el.find('.//dbinlinemath') is not None for el in deleted),
                        output)
        added = [el for el in root.iter() if el.get('revisionflag') == 'added']
        self.assertTrue(any(el.find('.//msub') is not None for el in added), output)
        text = ''.join(root.itertext())
        self.assertEqual(text.count('(a transfinite cardinal)'), 1, output)
        for el in root.iter():
            if el.get('revisionflag') in ('deleted', 'added'):
                self.assertNotIn('(a transfinite cardinal)', ''.join(el.itertext()),
                                 output)
        order = [text.index('ALEF'), text.index('(a transfinite cardinal)')]
        self.assertEqual(order, sorted(order), output)

    def test_removed_own_text_around_surviving_nested_block(self):
        # Own text on both sides of a nested block that stays: both sides
        # are removed text and must appear marked as removed, once.
        old = ('<para>KEEP SENTENCE HERE.</para>'
               '<natlang>BEFOREDEL <comment>SHAREDNOTE</comment> AFTERDEL</natlang>')
        new = ('<para>KEEP SENTENCE HERE.</para>'
               '<natlang>REPLACEMENT <comment>SHAREDNOTE</comment></natlang>')
        result, output = self.compare(old, new)
        self.assertEqual(result.returncode, 0, result.stderr)
        root = ET.fromstring(output)
        deleted_text = ' '.join(''.join(el.itertext()) for el in root.iter()
                                if el.get('revisionflag') == 'deleted')
        self.assertIn('BEFOREDEL', deleted_text, output)
        self.assertIn('AFTERDEL', deleted_text, output)
        text = ''.join(root.itertext())
        self.assertEqual(text.count('SHAREDNOTE'), 1, output)
        self.assertEqual(text.count('BEFOREDEL'), 1, output)
        self.assertEqual(text.count('AFTERDEL'), 1, output)

    def test_removed_row_own_text_with_surviving_cell(self):
        # A removed table row whose cell text survives in the new row:
        # the row's own removed text must appear as a deleted row, and
        # the surviving cell text must not be duplicated in it.
        old = ('<informaltable><tr><td><valsi>OLDVALSI</valsi></td>'
               '<td><para>SHAREDCELL</para></td></tr></informaltable>'
               '<para>NEWVALSI</para>')
        new = ('<informaltable><tr><td><valsi>NEWVALSI</valsi></td>'
               '<td><para>SHAREDCELL</para></td></tr></informaltable>')
        result, output = self.compare(old, new)
        self.assertEqual(result.returncode, 0, result.stderr)
        root = ET.fromstring(output)
        deleted_text = ' '.join(''.join(el.itertext()) for el in root.iter()
                                if el.get('revisionflag') == 'deleted')
        self.assertIn('OLDVALSI', deleted_text, output)
        text = ''.join(root.itertext())
        self.assertEqual(text.count('SHAREDCELL'), 1, output)

    def test_removed_own_text_leaves_no_empty_container(self):
        # The removed para's own text surrounded a list whose item
        # stays: the copy must show the text, must not duplicate the
        # item, and must not leave an empty list behind (#606).
        old = ('<para>OLD INTRO WORDS <simplelist><member>SURVIVING MEMBER</member>'
               '</simplelist> OLD TAIL.</para><para>KEEP SENTENCE HERE.</para>')
        new = ('<para>NEW INTRO WORDS <simplelist><member>SURVIVING MEMBER</member>'
               '</simplelist></para><para>KEEP SENTENCE HERE.</para>')
        result, output = self.compare(old, new)
        self.assertEqual(result.returncode, 0, result.stderr)
        root = ET.fromstring(output)
        for el in root.iter():
            if isinstance(el.tag, str) and el.tag == 'simplelist':
                self.assertTrue(len(el), 'empty simplelist in output:\n' + output)
        deleted_text = ' '.join(''.join(el.itertext()) for el in root.iter()
                                if el.get('revisionflag') == 'deleted')
        self.assertIn('OLD INTRO WORDS', deleted_text, output)
        self.assertIn('OLD TAIL.', deleted_text, output)
        self.assertEqual(''.join(root.itertext()).count('SURVIVING MEMBER'), 1,
                         output)

    def test_unplaceable_structure_fails_before_writes(self):
        result, output = self.compare(
            '<informaltable><tbody><tr><td>' + KEEP + '</td></tr>'
            '<tr><td>' + DELETED + '</td></tr></tbody></informaltable>',
            '<para>' + KEEP + '</para>')
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn('01.xml', result.stderr)
        self.assertIn('tr', result.stderr)
        self.assertIn('DELETED_SENTINEL', result.stderr)
        self.assertEqual(output, 'OUTPUT_UNTOUCHED')

    def test_unplaceable_words_fail_before_writes(self):
        result, output = self.compare(
            '<interlinear-gloss-itemized><jbo>' + KEEP
            + ' DELETED_WORD</jbo></interlinear-gloss-itemized>',
            '<interlinear-gloss-itemized><jbo>' + KEEP
            + '</jbo></interlinear-gloss-itemized>')
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn('01.xml', result.stderr)
        self.assertIn('jbo', result.stderr)
        self.assertIn('DELETED_WORD', result.stderr)
        self.assertEqual(output, 'OUTPUT_UNTOUCHED')


if __name__ == '__main__':
    unittest.main()
