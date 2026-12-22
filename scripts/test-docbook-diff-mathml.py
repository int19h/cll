#!/usr/bin/env python3
"""Tests for MathML, SVG, and restricted-content handling in docbook-diff.py (issue #368)."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile

REPO = Path(__file__).resolve().parent.parent
SCRIPT = Path(__file__).with_name('docbook-diff.py')
HEADER = (REPO / 'scripts' / 'header.xml').read_text(encoding='utf-8')
XSL_ZIP = REPO / 'xml' / 'docbook-xsl-1.78.1.zip'

MML_NS = 'http://www.w3.org/1998/Math/MathML'
SVG_NS = 'http://www.w3.org/2000/svg'
XLINK_NS = 'http://www.w3.org/1999/xlink'
DOCBOOK_NS = 'http://docbook.org/ns/docbook'
ET.register_namespace('xlink', XLINK_NS)
ET.register_namespace('svg', SVG_NS)
FOREIGN_ROOTS = {'mmlmath', 'mmlinlinemath', 'math', 'svg'}


def local(tag):
    return tag.split('}', 1)[1] if isinstance(tag, str) and '}' in tag else tag


def has_nokogiri():
    if shutil.which('ruby') is None:
        return False
    r = subprocess.run(['ruby', '-rnokogiri', '-e', 'exit 0'],
                       capture_output=True, text=True)
    return r.returncode == 0


def preprocess_cll_custom(chapter_xml):
    """Mirror xml_preprocess.rb's math/interlinear/cmavo-list transforms in pure
    Python so DTD validation works even when Ruby/Nokogiri is not installed.

    Enforces the same contracts as xml_preprocess.rb:
    - interlinear-gloss only accepts jbo/jbophrase/gloss/dbmath/mmlmath/natlang/para;
    - mmlmath and mmlinlinemath drop their own attributes when replaced;
    - cmavo-list/title becomes table/caption.
    """
    root = ET.fromstring(chapter_xml)

    def transform(parent):
        children = list(parent)
        for idx, el in enumerate(children):
            t = local(el.tag)
            if t == 'interlinear-gloss':
                allowed = {'jbo', 'jbophrase', 'gloss', 'dbmath', 'mmlmath', 'natlang', 'para'}
                rows = []
                for ch in list(el):
                    ct = local(ch.tag)
                    if ct not in allowed:
                        raise AssertionError(
                            'Bad element %s as child of interlinear-gloss' % ct)
                    el.remove(ch)
                    tr = ET.Element('tr', {'class': ct})
                    td = ET.SubElement(tr, 'td', {'colspan': '0'})
                    if ct in ('jbo', 'gloss', 'natlang'):
                        ch.tag = 'para'
                        ch.set('role', ct)
                    td.append(ch)
                    rows.append(tr)
                el.tag = 'informaltable'
                el.set('class', 'interlinear-gloss')
                for r in rows:
                    el.append(r)
                transform(el)
                continue
            if t == 'cmavo-list':
                cap = None
                rows = []
                for ch in list(el):
                    ct = local(ch.tag)
                    el.remove(ch)
                    if ct == 'title':
                        ch.tag = 'caption'
                        cap = ch
                    elif ct == 'cmavo-entry':
                        tr = ET.Element('tr')
                        for gc in list(ch):
                            ch.remove(gc)
                            td = ET.SubElement(tr, 'td')
                            gc.tag = 'para'
                            td.append(gc)
                        rows.append(tr)
                el.tag = 'table' if cap is not None else 'informaltable'
                if cap is not None:
                    el.append(cap)
                el.append(ET.Element('colgroup'))
                for r in rows:
                    el.append(r)
                transform(el)
                continue
            if t == 'mmlmath':
                # xml_preprocess.rb drops attributes on mmlmath on purpose; verify
                # docbook-diff never relies on revisionflag directly on mmlmath.
                eq = ET.Element('informalequation', {'role': 'mmlmath'})
                math = ET.SubElement(eq, 'math', {'display': 'block'})
                math.text = el.text
                for ch in list(el):
                    el.remove(ch)
                    math.append(ch)
                eq.tail = el.tail
                parent.remove(el)
                parent.insert(idx, eq)
                continue
            if t == 'mmlinlinemath':
                eq = ET.Element('inlineequation', {'role': 'mmlinlinemath'})
                math = ET.SubElement(eq, 'math')
                math.text = el.text
                for ch in list(el):
                    el.remove(ch)
                    math.append(ch)
                eq.tail = el.tail
                parent.remove(el)
                parent.insert(idx, eq)
                continue
            transform(el)

    transform(root)
    return ET.tostring(root, encoding='unicode')


class MathMLAndRestrictedContentTests(unittest.TestCase):
    def setUp(self):
        if shutil.which('xmllint') is None:
            self.skipTest('xmllint is required for DTD validation')

    def run_diff(self, old_body, new_body, chapter_attrs='', renderer=None):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        for name, body in (('old', old_body), ('new', new_body)):
            chapter = root / name / 'chapters' / '01.xml'
            chapter.parent.mkdir(parents=True)
            chapter.write_text(
                '<chapter xml:id="c1"%s><title>Chapter</title>'
                '<section xml:id="s1"><title>Section</title>%s</section></chapter>\n'
                % (chapter_attrs, body),
                encoding='utf-8')
        (root / 'out' / 'chapters').mkdir(parents=True)
        stats_path = root / 'stats.json'
        command = [sys.executable, str(SCRIPT), '--stats', str(stats_path)]
        if renderer:
            command += ['--gloss-cells', renderer]
        res = subprocess.run(command + [str(root / 'old'), str(root / 'new'), str(root / 'out')],
                             capture_output=True, text=True)
        self.assertEqual(res.returncode, 0, res.stderr)
        out_xml = (root / 'out' / 'chapters' / '01.xml').read_text(encoding='utf-8')
        stats = json.loads(stats_path.read_text(encoding='utf-8'))
        return out_xml, stats

    def test_historical_place_name_and_prose_edit(self):
        # The observative paragraph in edition 1.3.7, chapter 2.
        old = """<para role="indent">
      Omitting the x<subscript>1</subscript> adds emphasis to the selbri relation, which has become first in the sentence. This kind of sentence is termed an observative, because it is often used when someone first observes or takes note of the relationship, and wishes to quickly communicate it to someone else. Commonly understood English observatives include
      <quote>Smoke!</quote>
      upon seeing smoke or smelling the odor, or
      <quote>Car!</quote>
      to a person crossing the street who might be in danger. Any Lojban selbri can be used as an observative if no sumti appear before the selbri.
    </para>"""
        new = old.replace('x<subscript>1</subscript>', '<place>x1</place>').replace(
            'is often used', 'suits the moment')
        xml, _ = self.run_diff(old, new)
        para = ET.fromstring(xml).find('.//para')
        self.assertEqual([(p.text, p.get('revisionflag')) for p in para.findall('.//place')],
                         [('x1', None)])
        self.assertEqual([p.text for p in para.findall('.//phrase[@revisionflag="deleted"]')],
                         ['is often used'])
        self.assertEqual([p.text for p in para.findall('.//phrase[@revisionflag="added"]')],
                         ['suits the moment'])

        xml, _ = self.run_diff(old, new.replace('<place>x1</place>', '<place>x2</place>'))
        para = ET.fromstring(xml).find('.//para')
        self.assertEqual(para.findtext('.//phrase[@revisionflag="deleted"]/place'), 'x1')
        self.assertEqual(para.findtext('.//place[@revisionflag="added"]'), 'x2')

    def gloss_renderer(self):
        renderer = os.environ.get('CLL_GLOSS_CELLS')
        if not renderer:
            self.skipTest('Set CLL_GLOSS_CELLS to the edition’s scripts/gloss-cells.rb')
        return renderer

    def render_gloss_document(self, xml, renderer):
        command = ['ruby', '-r', renderer, '-e', """
            doc = Nokogiri::XML(STDIN.read) { |config| config.strict.nonet }
            doc.xpath('//interlinear-gloss/jbo | //interlinear-gloss/gloss').each do |row|
              table_row_by_words(row)
            end
            print doc.to_xml
        """]
        result = subprocess.run(command, input=xml, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        return ET.fromstring(result.stdout)

    def render_gloss_rows(self, xml, renderer):
        return self.render_gloss_document(xml, renderer).find('.//interlinear-gloss')

    def test_place_edits_keep_renderer_gloss_cells(self):
        renderer = self.gloss_renderer()

        def row(place_column):
            return ('<interlinear-gloss><jbo>mi klama tavla</jbo>'
                    f'<gloss>I {place_column} speak</gloss></interlinear-gloss>')

        for before, after in (
            ('[x<subscript>1</subscript>=]', '[<place>x2</place>=]'),
            ('[swap--<place>x1</place>/<place>x3</place>]', '[use--<place>x2</place>/<place>x3</place>]'),
            ('<place>x1</place>=', '<place>x2</place>='),
            ('The-<place>x1</place>-place', 'Its-<place>x2</place>-slot'),
        ):
            with self.subTest(before=before, after=after):
                xml, _ = self.run_diff(row(before), row(after), renderer=renderer)
                table = self.render_gloss_rows(xml, renderer)
                self.assertEqual(len(table.find('tr[@class="jbo"]')), 3)
                cells = table.find('tr[@class="gloss"]')
                self.assertEqual(len(cells), 3, xml)
                self.assertEqual(''.join(cells[0].itertext()).strip(), 'I')
                self.assertEqual(''.join(cells[2].itertext()).strip(), 'speak')
                self.assertIsNone(cells[2].find('.//*[@revisionflag]'))
                self.assertEqual(cells[1].findtext('.//phrase[@revisionflag="deleted"]/place'), 'x1')
                self.assertEqual(cells[1].findtext('.//place[@revisionflag="added"]'), 'x2')

    def test_row_equality_preserves_cell_boundaries(self):
        renderer = self.gloss_renderer()
        cases = [
            ('gloss', 'I - see it', 'I see - it', 4),
            ('gloss', 'I see--it now', 'I see it now', 4),
            ('gloss', 'I [<place>x1</place>=] - go', 'I - [<place>x1</place>=] go', 4),
            ('jbo', 'mi - klama lo', 'mi klama - lo', 4),
            ('gloss', 'I see it', 'I - see it', 4),
        ]
        for tag, before, after, count in cases:
            with self.subTest(tag=tag, before=before, after=after):
                def row(text):
                    if tag == 'jbo':
                        return f'<interlinear-gloss><jbo>{text}</jbo><gloss>I see - it</gloss></interlinear-gloss>'
                    return f'<interlinear-gloss><jbo>mi klama lo zdani</jbo><gloss>{text}</gloss></interlinear-gloss>'

                xml, stats = self.run_diff(row(before), row(after), renderer=renderer)
                self.assertEqual(stats['stats'].get('changed_blocks'), 1, stats)
                cells = self.render_gloss_rows(xml, renderer).find(f'tr[@class="{tag}"]')
                self.assertEqual(len(cells), count, xml)
                self.assertIsNotNone(cells.find('.//*[@revisionflag]'), xml)

    def test_parallel_row_keeps_both_readings_in_each_column(self):
        renderer = self.gloss_renderer()
        for before, after in (
            ('<place>x1</place> <place>x2</place>', '<place>x2</place> <place>x1</place>'),
            ('[<place>x1</place>=] [<place>x2</place>=]', '[<place>x2</place>=] [<place>x1</place>=]'),
            ('x1 x2', 'x2 x1'),
            ('[x1=] [x2=]', '[x2=] [x1=]'),
            ('onomatopoeic characterization', 'east south'),
        ):
            with self.subTest(before=before, after=after):
                def row(text):
                    return ('<interlinear-gloss><jbo>mi klama tavla nelci</jbo>'
                            f'<gloss>I {text} speak</gloss></interlinear-gloss>')

                xml, _ = self.run_diff(row(before), row(after), renderer=renderer)
                cells = self.render_gloss_rows(xml, renderer).find('tr[@class="gloss"]')
                self.assertEqual(len(cells), 4, xml)
                for index, old, new in zip((1, 2), before.split(), after.split()):
                    for flag, word in (('deleted', old), ('added', new)):
                        readings = [''.join(el.itertext()).strip()
                                    for el in cells[index].findall(f'.//*[@revisionflag="{flag}"]')]
                        self.assertEqual(readings, [re.sub(r'<[^>]*>|[\[=\]]', '', word)], xml)
                self.assertEqual(''.join(cells[3].itertext()).strip(), 'speak')
                self.assertIsNone(cells[3].find('.//*[@revisionflag]'), xml)

    def test_row_without_parallel_tokens_tracks_an_inserted_cell(self):
        renderer = self.gloss_renderer()

        def example(jbo, gloss):
            return f'<interlinear-gloss>{jbo}<gloss>{gloss}</gloss></interlinear-gloss>'

        for tag, old_jbo, new_jbo, before, after in (
            ('jbo', '<jbo>mi klama</jbo>', '<jbo>mi cu klama</jbo>',
             'I go', 'I go'),
            ('gloss', '<jbophrase>mi klama</jbophrase>', '<jbophrase>mi klama</jbophrase>',
             'I go', 'I often go'),
        ):
            with self.subTest(tag=tag):
                xml, _ = self.run_diff(example(old_jbo, before), example(new_jbo, after),
                                       renderer=renderer)
                cells = self.render_gloss_rows(xml, renderer).find(f'tr[@class="{tag}"]')
                self.assertEqual(len(cells), 3, xml)
                self.assertEqual(''.join(cells[2].itertext()).strip(), 'klama' if tag == 'jbo' else 'go')
                self.assertIsNone(cells[2].find('.//*[@revisionflag]'), xml)
                self.assertEqual(len(cells[1].findall('.//*[@revisionflag="added"]')), 1, xml)

    def test_partial_parallel_rows_anchor_historical_glosses(self):
        renderer = self.gloss_renderer()
        examples = [
            # Example 16.49 compared with 1.3.7.
            ("ro da zo'u da go klama lo zarci", "ro da zo'u ganai da klama lo zarci",
             'For-every X : X if-and-only-if it-is-a-goer-to the store',
             'For-every X : if X goes-to the store,',
             [(5, 'it-is-a-goer-to', 'goes-to')], [(6, 'the')]),
            # Example 14.115 compared with official CLL 1.1.
            ("ti liste mi ce'o do ce'o la djan.", "ti liste do ce'o mi ce'o la .djan.",
             'This is-a-list-of me and-sequence you and-sequence that-named John.',
             'This is-a-list-of you and-sequence me and-sequence that-named John.',
             [(2, 'me', 'you'), (4, 'you', 'me')], [(3, 'and-sequence'), (5, 'and-sequence')]),
        ]
        for old_jbo, new_jbo, old_gloss, new_gloss, changes, unmarked in examples:
            with self.subTest(old_jbo=old_jbo):
                def row(jbo, gloss):
                    return f'<interlinear-gloss><jbo>{jbo}</jbo><gloss>{gloss}</gloss></interlinear-gloss>'

                xml, _ = self.run_diff(row(old_jbo, old_gloss), row(new_jbo, new_gloss),
                                       renderer=renderer)
                cells = self.render_gloss_rows(xml, renderer).find('tr[@class="gloss"]')
                for index, before, after in changes:
                    self.assertEqual(cells[index].findtext('.//*[@revisionflag="deleted"]'),
                                     before, xml)
                    self.assertEqual(cells[index].findtext('.//*[@revisionflag="added"]'),
                                     after, xml)
                for index, text in unmarked:
                    self.assertEqual(''.join(cells[index].itertext()).strip(), text)
                    self.assertIsNone(cells[index].find('.//*[@revisionflag]'), xml)

    def test_shifted_gloss_does_not_move_lojban_marks(self):
        renderer = self.gloss_renderer()
        cases = [
            # Example 19.33 versus official CLL 1.1.
            ("la djan. xipa cusku lu mi'enai do li'u la djan. xire",
             "la .djan. xipa cusku lu mi'enai do li'u la .djan. xire",
             '- John <subscript>1</subscript> expresses [quote] I-am-not you [unquote] '
             'to - John <subscript>2</subscript>.',
             '- John <phrase><subscript>1</subscript></phrase> expresses [quote] I-am-not '
             'you [unquote] to John <phrase><subscript>2</subscript>.</phrase>',
             (1, 9)),
            # Example 19.77 versus official CLL 1.1 and unCLL.
            ('zo .bab. se cmene zo si si si la bab.', 'zo .bab. se cmene zo si si la .bab.',
             'The-word <quote>Bob</quote> is-the-name-of the word <valsi>si</valsi>, er, er, Bob.',
             'The-word <quote>Bob</quote> - is-the-name-of the-word- '
             '<phrase><valsi>si</valsi>,</phrase> er, - Bob.',
             (8,)),
        ]
        for old_jbo, new_jbo, old_gloss, new_gloss, marked in cases:
            with self.subTest(new_jbo=new_jbo):
                def row(jbo, gloss):
                    return f'<interlinear-gloss><jbo>{jbo}</jbo><gloss>{gloss}</gloss></interlinear-gloss>'

                xml, _ = self.run_diff(row(old_jbo, old_gloss), row(new_jbo, new_gloss),
                                       renderer=renderer)
                cells = self.render_gloss_rows(xml, renderer).find('tr[@class="jbo"]')
                self.assertEqual(len(cells), len(new_jbo.split()), xml)
                marked_cells = tuple(i for i, cell in enumerate(cells)
                                     if cell.find('.//*[@revisionflag]') is not None)
                self.assertEqual(marked_cells, marked, xml)
                for i in marked:
                    self.assertIsNotNone(cells[i].find('.//*[@revisionflag="deleted"]'), xml)
                    self.assertIsNotNone(cells[i].find('.//*[@revisionflag="added"]'), xml)
                for i, word in enumerate(new_jbo.split()):
                    if i not in marked:
                        self.assertEqual(''.join(cells[i].itertext()).strip(), word, xml)

    def test_split_lojban_rows_keep_separate_glosses(self):
        renderer = self.gloss_renderer()
        # c10e12d15 against official CLL 1.1.
        old_lojban = 'mi morsi ba le nu mi jmive'
        new_lojban = 'la .berger. cu cliva lo kumfa ba lo nu la .klark. cu tavla'
        old_gloss = 'I am-dead [future] the event-of I live.'
        new_gloss = '- Berger - leaves the room [future] the event-of - Clark - speaks.'

        def example(prefix, lojban, gloss):
            return ('<example xml:id="example-random-id-xAb2"><title>Future</title>'
                    f'<interlinear-gloss>{prefix}<jbo>{lojban}</jbo><gloss>{gloss}</gloss>'
                    '<natlang>Future example.</natlang></interlinear-gloss></example>')

        def readings(text):
            return tuple('' if word == '-' else word for word in text.split())

        for old_prefix, new_prefix in (
            ('', ''),
            ('<jbo>coi do</jbo><gloss>one one</gloss>',
             '<jbo>coi mi</jbo><gloss>xyz xyz</gloss>'),
        ):
            with self.subTest(old_prefix=old_prefix):
                xml, stats = self.run_diff(example(old_prefix, old_lojban, old_gloss),
                                           example(new_prefix, new_lojban, new_gloss),
                                           renderer=renderer)
                root = self.render_gloss_document(xml, renderer)
                pairs, neighboring_glosses = [], []
                for group in root.findall('.//interlinear-gloss'):
                    lojban = None
                    for row in group.findall('tr'):
                        cells = tuple(''.join(cell.itertext()).strip() for cell in row)
                        if row.get('class') == 'jbo':
                            lojban = cells
                        else:
                            self.assertIsNotNone(lojban, xml)
                            if lojban[0] == 'coi':
                                neighboring_glosses.append(cells)
                            else:
                                pairs.append((lojban, cells))
                self.assertCountEqual(pairs, [(readings(old_lojban), readings(old_gloss)),
                                              (readings(new_lojban), readings(new_gloss))], xml)
                expected_neighbors = [('one', 'one'), ('xyz', 'xyz')] if old_prefix else []
                self.assertCountEqual(neighboring_glosses, expected_neighbors, xml)
                self.assertEqual(stats['stats'].get('glosses_split_with_lojban'), 1, xml)

    def test_swaps_keep_anchors_with_edited_extra_and_multiple_rows(self):
        renderer = self.gloss_renderer()
        variants = [
            ('mi', 'do', '', '', ''),
            ('mi', 'mi', ' again', ' again', ''),
            ('mi', 'mi', '', '', '<jbo>do cadzu</jbo><gloss>you walk</gloss>'),
            ('mi', 'mi', ' again', '', ''),
        ]
        for old_first, new_first, old_tail, new_tail, extra_pair in variants:
            with self.subTest(variant=(old_first, new_first, old_tail, new_tail, extra_pair)):
                def row(first, x, y, tail):
                    return ('<interlinear-gloss>'
                            f'<jbo>{first} klama tavla nelci</jbo>'
                            f'<gloss>I [<place>x{x}</place>=] [<place>x{y}</place>=] speak{tail}</gloss>'
                            f'{extra_pair}</interlinear-gloss>')

                xml, _ = self.run_diff(row(old_first, 1, 2, old_tail),
                                       row(new_first, 2, 1, new_tail), renderer=renderer)
                table = self.render_gloss_rows(xml, renderer)
                cells = table.find('tr[@class="gloss"]')
                self.assertEqual(len(cells), 5 if new_tail else 4, xml)
                for index, before, after in ((1, 'x1', 'x2'), (2, 'x2', 'x1')):
                    self.assertEqual(cells[index].findtext('.//*[@revisionflag="deleted"]/place'),
                                     before, xml)
                    self.assertEqual(cells[index].findtext('.//place[@revisionflag="added"]'),
                                     after, xml)
                self.assertEqual(''.join(cells[3].itertext()).strip(), 'speak')
                self.assertIsNone(cells[3].find('.//*[@revisionflag]'), xml)
                if old_tail and not new_tail:
                    self.assertEqual(table.findtext('para/phrase[@revisionflag="deleted"]'),
                                     old_tail.strip(), xml)

    def test_cell_keys_keep_inline_meaning(self):
        renderer = self.gloss_renderer()
        cases = [
            ('<place>x1</place>', '<phrase>x<superscript>1</superscript></phrase>',
             './/place', 'x1', './/superscript/phrase[@revisionflag="added"]', '1'),
            ('<glossterm linkend="s1">reader</glossterm>',
             '<glossterm linkend="c1">reader</glossterm>',
             './/glossterm[@linkend="s1"]', 'reader',
             './/glossterm[@linkend="c1"]', 'reader'),
        ]
        for before, after, old_path, old_text, new_path, new_text in cases:
            for parallel in (True, False):
                for other_edit in (True, False):
                    with self.subTest(before=before, parallel=parallel, other_edit=other_edit):
                        def row(text, when):
                            jbo = '<jbo>mi klama tavla nelci</jbo>' if parallel else ''
                            return (f'<interlinear-gloss>{jbo}<gloss>I {text} speak {when}'
                                    '</gloss></interlinear-gloss>')

                        xml, stats = self.run_diff(row(before, 'today'),
                                                   row(after, 'tomorrow' if other_edit else 'today'),
                                                   renderer=renderer)
                        self.assertEqual(stats['stats'].get('changed_blocks'), 1, stats)
                        cells = self.render_gloss_rows(xml, renderer).find('tr[@class="gloss"]')
                        for flag, path, text in (('deleted', old_path, old_text),
                                                 ('added', new_path, new_text)):
                            marks = cells[1].findall(f'.//*[@revisionflag="{flag}"]')
                            expected = cells[1].find(path)
                            self.assertIsNotNone(expected, xml)
                            self.assertEqual(expected.text, text)
                            self.assertTrue(any(expected in mark.iter() for mark in marks), xml)
                        self.assertIsNone(cells[2].find('.//*[@revisionflag]'), xml)

    def test_gloss_key_matches_legacy_place_with_semantic_place(self):
        renderer = self.gloss_renderer()
        old = '<interlinear-gloss><gloss>[x<subscript>1</subscript>=] today</gloss></interlinear-gloss>'
        new = old.replace('x<subscript>1</subscript>', '<place>x1</place>').replace('today', 'tomorrow')
        xml, _ = self.run_diff(old, new, renderer=renderer)
        cells = self.render_gloss_rows(xml, renderer).find('tr[@class="gloss"]')
        self.assertEqual(cells[0].findtext('.//place'), 'x1')
        self.assertIsNone(cells[0].find('.//*[@revisionflag]'), xml)
        self.assertEqual(cells[1].findtext('.//*[@revisionflag="deleted"]'), 'today')

    def assert_no_docbook_inside_foreign(self, xml_text):
        """No <phrase>, <anchor>, or revisionflag anywhere inside MathML/SVG."""
        root = ET.fromstring(xml_text)

        def check_inside(el):
            for ch in el:
                if not isinstance(ch.tag, str):
                    continue
                t = local(ch.tag)
                self.assertNotEqual(t, 'phrase',
                                    'DocBook <phrase> found inside foreign subtree:\n' + xml_text)
                self.assertNotEqual(t, 'anchor',
                                    'DocBook <anchor> found inside foreign subtree:\n' + xml_text)
                self.assertIsNone(ch.get('revisionflag'),
                                  'revisionflag found inside foreign subtree:\n' + xml_text)
                check_inside(ch)

        def walk(el):
            if not isinstance(el.tag, str):
                return
            t = local(el.tag)
            ns = el.tag[1:].split('}', 1)[0] if el.tag.startswith('{') else None
            if t in FOREIGN_ROOTS or (ns is not None and ns != DOCBOOK_NS):
                self.assertIsNone(el.get('revisionflag'),
                                  'revisionflag placed directly on foreign root <%s>:\n%s'
                                  % (t, xml_text))
                check_inside(el)
                return
            for ch in el:
                walk(ch)

        walk(root)

    def assert_valid_dtd(self, chapter_xml, run_real_preprocess=True):
        """Validate preprocessed chapter against the book's DocBook + MathML DTD."""
        processed_py = preprocess_cll_custom(chapter_xml)
        self._xmllint_postvalid(processed_py)
        if run_real_preprocess and has_nokogiri():
            with tempfile.TemporaryDirectory() as td:
                p = Path(td)
                book = p / 'cll.xml'
                book.write_text(
                    '<?xml version="1.0" encoding="utf-8"?>\n'
                    '<book xmlns:xlink="http://www.w3.org/1999/xlink">'
                    '<title>T</title>%s</book>\n' % chapter_xml,
                    encoding='utf-8')
                proc = subprocess.run(
                    ['ruby', str(REPO / 'scripts' / 'xml_preprocess.rb'), str(book)],
                    cwd=str(REPO), capture_output=True, text=True)
                self.assertEqual(proc.returncode, 0,
                                 'xml_preprocess.rb failed:\n' + proc.stderr)
                self._xmllint_postvalid(proc.stdout, already_has_header=True)

    def _xmllint_postvalid(self, xml_text, already_has_header=False):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td)
            (p / 'dtd').symlink_to(REPO / 'dtd')
            (p / 'xml').symlink_to(REPO / 'xml')
            doc = p / 'doc.xml'
            if already_has_header:
                doc.write_text(xml_text, encoding='utf-8')
            else:
                doc.write_text(
                    HEADER + '<title>T</title>' + xml_text + '</book>\n',
                    encoding='utf-8')
            r = subprocess.run(['xmllint', '--noout', '--postvalid', str(doc)],
                               capture_output=True, text=True)
            self.assertEqual(
                r.returncode, 0,
                'xmllint --postvalid failed (rc=%d):\n%s\nXML:\n%s'
                % (r.returncode, r.stderr, doc.read_text(encoding='utf-8')))

    # ---- MathML tests ----

    def test_block_mmlmath_token_text_change_in_interlinear_gloss(self):
        """Regression for #368: minus sign change in quadratic formula inside interlinear-gloss."""
        old = (
            '<example xml:id="e1"><title>Quad</title><interlinear-gloss>'
            '<jbo>li xy. du</jbo><gloss>the-number x equals</gloss>'
            '<mmlmath><mml:mrow><mml:mi>x</mml:mi><mml:mo>=</mml:mo>'
            '<mml:mfrac><mml:mrow><mml:mrow><mml:mo>-</mml:mo><mml:mi>b</mml:mi></mml:mrow>'
            '<mml:mo>±</mml:mo><mml:msqrt><mml:mrow><mml:msup><mml:mi>b</mml:mi><mml:mn>2</mml:mn></mml:msup>'
            '<mml:mo>-</mml:mo><mml:mrow><mml:mn>4</mml:mn><mml:mi>a</mml:mi><mml:mi>c</mml:mi></mml:mrow>'
            '</mml:mrow></mml:msqrt></mml:mrow><mml:mrow><mml:mn>2</mml:mn><mml:mi>a</mml:mi></mml:mrow>'
            '</mml:mfrac></mml:mrow></mmlmath>'
            '</interlinear-gloss></example>'
        )
        new = (
            '<example xml:id="e1"><title>Quad</title><interlinear-gloss>'
            '<jbo>li xy. du</jbo><gloss>the-number x equals</gloss>'
            '<mmlmath><mrow><mi>x</mi><mo>=</mo>'
            '<mfrac><mrow><mrow><mo form="prefix" lspace="0" rspace="0">&#x2212;</mo><mi>b</mi></mrow>'
            '<mo>±</mo><msqrt><mrow><msup><mi>b</mi><mn>2</mn></msup>'
            '<mo>&#x2212;</mo><mrow><mn>4</mn><mi>a</mi><mi>c</mi></mrow>'
            '</mrow></msqrt></mrow><mrow><mn>2</mn><mi>a</mi></mrow>'
            '</mfrac></mrow></mmlmath>'
            '</interlinear-gloss></example>'
        )
        out, stats = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        del_paras = [e for e in root.iter('para') if e.get('revisionflag') == 'deleted']
        add_paras = [e for e in root.iter('para') if e.get('revisionflag') == 'added']
        self.assertEqual(len(del_paras), 1, out)
        self.assertEqual(len(add_paras), 1, out)
        self.assertIn('-', ''.join(del_paras[0].itertext()))
        self.assertIn('\u2212', ''.join(add_paras[0].itertext()))
        self.assertIn('s1', stats['sections'])
        self.assertEqual(stats['sections']['s1']['status'], 'changed')

    def test_block_mmlmath_token_text_change_in_example(self):
        old = (
            '<example xml:id="e1"><title>Expr</title>'
            '<mmlmath><mrow><mn>3</mn><mi>x</mi><mo>-</mo><mn>2</mn><mi>y</mi></mrow></mmlmath>'
            '</example>'
        )
        new = (
            '<example xml:id="e1"><title>Expr</title>'
            '<mmlmath><mrow><mn>3</mn><mi>x</mi><mo>&#x2212;</mo><mn>2</mn><mi>y</mi></mrow></mmlmath>'
            '</example>'
        )
        out, stats = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        eqs = list(root.iter('informalequation'))
        self.assertEqual([e.get('revisionflag') for e in eqs], ['deleted', 'added'], out)
        self.assertIn('s1', stats['sections'])

    def test_block_mathml_structural_change_same_text(self):
        """Structural change (<mfrac> -> <msup>) with identical token text must be detected."""
        old = (
            '<example xml:id="e1"><title>Frac</title>'
            '<mmlmath><mfrac><mn>2</mn><mn>7</mn></mfrac></mmlmath>'
            '</example>'
            '<informalequation><math display="block">'
            '<mfrac><mi>a</mi><mi>b</mi></mfrac></math></informalequation>'
        )
        new = (
            '<example xml:id="e1"><title>Frac</title>'
            '<mmlmath><msup><mn>2</mn><mn>7</mn></msup></mmlmath>'
            '</example>'
            '<informalequation><math display="block">'
            '<msup><mi>a</mi><mi>b</mi></msup></math></informalequation>'
        )
        out, stats = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        eqs = list(root.iter('informalequation'))
        self.assertEqual(
            [e.get('revisionflag') for e in eqs],
            ['deleted', 'added', 'deleted', 'added'],
            out)
        self.assertIn('s1', stats['sections'])

    def test_unchanged_mathml_left_alone_across_prefixes_and_indentation(self):
        old = (
            '<example xml:id="e1"><title>Same</title>'
            '<mmlmath>\n  <mml:mfrac>\n    <mml:mn>2</mml:mn>\n    <mml:mn>7</mml:mn>\n  </mml:mfrac>\n</mmlmath>'
            '</example>'
            '<para>Inline <mmlinlinemath><mml:mrow><mml:mn>3</mml:mn><mml:mi>x</mml:mi></mml:mrow></mmlinlinemath>'
            ' and <inlineequation><mml:math><mml:mi>y</mml:mi></mml:math></inlineequation>.</para>'
            '<informalequation><mml:math display="block"><mml:mi>z</mml:mi></mml:math></informalequation>'
        )
        new = (
            '<example xml:id="e1"><title>Same</title>'
            '<mmlmath><mfrac><mn>2</mn><mn>7</mn></mfrac></mmlmath>'
            '</example>'
            '<para>Inline <mmlinlinemath><mrow><mn>3</mn><mi>x</mi></mrow></mmlinlinemath>'
            ' and <inlineequation><math><mi>y</mi></math></inlineequation>.</para>'
            '<informalequation><math display="block"><mi>z</mi></math></informalequation>'
        )
        out, stats = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        self.assertNotIn('revisionflag', out)
        self.assertNotIn('s1', stats['sections'])

    def test_inline_mathml_token_and_structural_changes(self):
        old = (
            '<para>First <mmlinlinemath><mml:mrow><mml:mi>a</mml:mi><mml:mo>-</mml:mo><mml:mi>b</mml:mi></mml:mrow></mmlinlinemath>'
            ' and second <inlineequation><math><mfrac><mn>1</mn><mn>2</mn></mfrac></math></inlineequation>.</para>'
        )
        new = (
            '<para>First <mmlinlinemath><mrow><mi>a</mi><mo>&#x2212;</mo><mi>b</mi></mrow></mmlinlinemath>'
            ' and second <inlineequation><math><msup><mn>1</mn><mn>2</mn></msup></math></inlineequation>.</para>'
        )
        out, stats = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        deleted = [e for e in root.iter() if e.get('revisionflag') == 'deleted']
        added = [e for e in root.iter() if e.get('revisionflag') == 'added']
        self.assertEqual(len(deleted), 2, out)
        self.assertEqual(len(added), 2, out)
        self.assertIn('s1', stats['sections'])

    def test_block_equation_with_mathphrase_and_title(self):
        old = (
            '<equation xml:id="eq1"><title>Power law</title>'
            '<mathphrase><math><mfrac><mi>x</mi><mn>2</mn></mfrac></math></mathphrase>'
            '</equation>'
        )
        new = (
            '<equation xml:id="eq1"><title>Power law</title>'
            '<mathphrase><math><msup><mi>x</mi><mn>2</mn></msup></math></mathphrase>'
            '</equation>'
        )
        out, stats = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        mps = list(root.iter('mathphrase'))
        self.assertEqual([e.get('revisionflag') for e in mps], ['deleted', 'added'], out)
        self.assertIn('s1', stats['sections'])

    def test_wholly_added_and_deleted_mmlmath(self):
        old = (
            '<example xml:id="e1"><title>Ex</title><interlinear-gloss>'
            '<jbo>re fi\'u ze</jbo><gloss>two fraction seven</gloss>'
            '<mmlmath><mfrac><mn>2</mn><mn>7</mn></mfrac></mmlmath>'
            '</interlinear-gloss></example>'
            '<example xml:id="e2"><title>Ex2</title><para>Intro.</para></example>'
        )
        new = (
            '<example xml:id="e1"><title>Ex</title><interlinear-gloss>'
            '<jbo>re fi\'u ze</jbo><gloss>two fraction seven</gloss>'
            '</interlinear-gloss></example>'
            '<example xml:id="e2"><title>Ex2</title><para>Intro.</para>'
            '<mmlmath><mfrac><mn>1</mn><mn>7</mn></mfrac></mmlmath></example>'
        )
        out, _ = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        self.assertTrue(any(e.tag == 'para' and e.get('revisionflag') == 'deleted'
                            for e in root.iter()), out)
        self.assertTrue(any(e.tag == 'informalequation' and e.get('revisionflag') == 'added'
                            for e in root.iter()), out)

    # ---- Fixed-arity MathML tests (issue #608) ----

    FIXED_ARITY = {'msub': 2, 'msup': 2, 'msubsup': 3, 'mfrac': 2,
                   'mroot': 2, 'munder': 2, 'mover': 2, 'munderover': 3}
    MATHML_NAMES = {'math', 'mrow', 'mi', 'mn', 'mo', 'mtext', 'mspace',
                    'msub', 'msup', 'msubsup', 'munder', 'mover', 'munderover',
                    'mfrac', 'msqrt', 'mroot', 'mstyle', 'merror', 'mphantom',
                    'mpadded', 'mfenced', 'menclose', 'mtable', 'mtr', 'mtd',
                    'mlabeledtr', 'mmultiscripts', 'mprescripts', 'none',
                    'mglyph', 'maction', 'mlongdiv', 'msgroup', 'msrow',
                    'mscarriers', 'msline', 'mstack', 'maligngroup',
                    'malignmark'}

    def assert_mathml_arity(self, xml_text):
        """Every fixed-arity MathML element keeps its exact number of
        children, and no change mark ever lands inside MathML."""
        root = ET.fromstring(xml_text)
        for el in root.iter():
            if not isinstance(el.tag, str):
                continue
            t = local(el.tag)
            if t in self.FIXED_ARITY:
                kids = [c for c in el if isinstance(c.tag, str)]
                self.assertEqual(len(kids), self.FIXED_ARITY[t],
                                 'wrong number of children for <%s>:\n%s'
                                 % (t, xml_text))
            if t in self.MATHML_NAMES:
                for d in el.iter():
                    if d is el or not isinstance(d.tag, str):
                        continue
                    self.assertNotEqual(local(d.tag), 'phrase',
                                        'DocBook <phrase> inside MathML:\n' + xml_text)
                    self.assertIsNone(d.get('revisionflag'),
                                      'revisionflag inside MathML:\n' + xml_text)

    def test_bare_fixed_arity_mathml_is_marked_as_a_whole(self):
        # MathML written bare (no mmlmath/math wrapper, no namespace):
        # a change inside an msub/mfrac/msup must mark the whole formula
        # part, never a part inside it (#608).
        for old, new, tag in [
            ('<para>Value <msub><mi>x</mi><mn>1</mn></msub> here today.</para>',
             '<para>Value <msub><mi>x</mi><mn>2</mn></msub> here tomorrow.</para>',
             'msub'),
            ('<para>Rate <mfrac><mn>1</mn><mn>2</mn></mfrac> now.</para>',
             '<para>Rate <mfrac><mn>1</mn><mn>3</mn></mfrac> now.</para>',
             'mfrac'),
            ('<natlang>Power <msup><mn>10</mn><mn>6</mn></msup> units.</natlang>',
             '<natlang>Power <msup><mn>10</mn><mn>9</mn></msup> units.</natlang>',
             'msup'),
        ]:
            with self.subTest(tag=tag):
                out, _ = self.run_diff(old, new)
                self.assert_mathml_arity(out)
                root = ET.fromstring(out)
                deleted = [e for e in root.iter()
                           if e.get('revisionflag') == 'deleted']
                added = [e for e in root.iter()
                         if e.get('revisionflag') == 'added']
                self.assertTrue(any(e.find('.//' + tag) is not None
                                    for e in deleted), out)
                self.assertTrue(any(e.find('.//' + tag) is not None
                                    for e in added), out)

    def test_bare_nested_mathml_is_marked_as_a_whole(self):
        # The smallest part that can carry the mark is the outermost
        # MathML element: a subscript change inside a bare <mrow> marks
        # the whole row, keeping every msub inside it intact (#608).
        old = ('<para><mrow><msub><mi>x</mi><mn>1</mn></msub><mo>+</mo>'
               '<mn>3</mn></mrow> total.</para>')
        new = ('<para><mrow><msub><mi>x</mi><mn>2</mn></msub><mo>+</mo>'
               '<mn>3</mn></mrow> total.</para>')
        out, _ = self.run_diff(old, new)
        self.assert_mathml_arity(out)
        root = ET.fromstring(out)
        self.assertEqual(
            [e.find('.//mn').text for e in root.iter()
             if e.get('revisionflag') == 'deleted' and e.find('.//msub') is not None],
            ['1'], out)
        self.assertEqual(
            [e.find('.//mn').text for e in root.iter()
             if e.get('revisionflag') == 'added' and e.find('.//msub') is not None],
            ['2'], out)

    # ---- Foreign-namespace SVG tests ----

    def test_svg_never_receives_docbook_markup(self):
        old = (
            '<mediaobject><imageobject>'
            '<svg xmlns="http://www.w3.org/2000/svg" width="10"><text>Old label</text></svg>'
            '</imageobject><textobject><phrase>Diagram</phrase></textobject></mediaobject>'
            '<para>Inline icon <svg xmlns="http://www.w3.org/2000/svg" width="5"><rect width="5"/></svg>.</para>'
        )
        new = (
            '<mediaobject><imageobject>'
            '<svg xmlns="http://www.w3.org/2000/svg" width="10"><text>New label</text></svg>'
            '</imageobject><textobject><phrase>Diagram</phrase></textobject></mediaobject>'
            '<para>Inline icon <svg xmlns="http://www.w3.org/2000/svg" width="5"><rect width="8"/></svg>.</para>'
        )
        out, stats = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        root = ET.fromstring(out)
        imgs = [e for e in root.iter() if local(e.tag) == 'imageobject']
        self.assertEqual([e.get('revisionflag') for e in imgs], ['deleted', 'added'], out)
        svgs = [e for e in root.iter() if local(e.tag) == 'svg']
        self.assertEqual(len(svgs), 4, out)
        self.assertIn('s1', stats['sections'])

    # ---- Restricted DocBook content model tests ----

    def test_restricted_docbook_elements_validate(self):
        old = (
            '<table><caption>Example tanru</caption><tr><td>one</td></tr></table>'
            '<cmavo-list><title>Old cmavo title</title>'
            '<cmavo-entry><cmavo>nu</cmavo><description>event</description></cmavo-entry></cmavo-list>'
            '<para>Run <computeroutput>old-cmd</computeroutput> on <date>2025</date>.</para>'
            '<informalequation><alt>x plus y</alt>'
            '<math display="block"><mrow><mi>x</mi><mo>+</mo><mi>y</mi></mrow></math>'
            '</informalequation>'
        )
        new = (
            '<table><caption>Sample tanru</caption><tr><td>one</td></tr></table>'
            '<cmavo-list><title>New cmavo title</title>'
            '<cmavo-entry><cmavo>nu</cmavo><description>event</description></cmavo-entry></cmavo-list>'
            '<para>Run <computeroutput>new-cmd</computeroutput> on <date>2026</date>.</para>'
            '<informalequation><alt>x minus y</alt>'
            '<math display="block"><mrow><mi>x</mi><mo>&#x2212;</mo><mi>y</mi></mrow></math>'
            '</informalequation>'
        )
        out, _ = self.run_diff(old, new)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)

    # ---- Round 2 regression tests (PR #369 review findings 1-5) ----

    def test_reinsert_deleted_sibling_around_changed_formula(self):
        """Finding 1: deleted siblings before/after replaced or wrapped formulas."""
        # 1a. Block mmlmath replaced with informalequation + deleted following para
        old_after = (
            '<example xml:id="e1"><title>Example</title>'
            '<mmlmath><mrow><mi>x</mi><mo>+</mo><mn>1</mn></mrow></mmlmath>'
            '<para>Omitted material.</para></example>'
        )
        new_after = (
            '<example xml:id="e1"><title>Example</title>'
            '<mmlmath><mrow><mi>x</mi><mo>-</mo><mn>1</mn></mrow></mmlmath></example>'
        )
        out, _ = self.run_diff(old_after, new_after)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        ex_kids = [local(c.tag) for c in root.find('.//example')]
        self.assertEqual(ex_kids, ['title', 'informalequation', 'informalequation', 'para'], out)
        self.assertEqual(root.find('.//example/para').get('revisionflag'), 'deleted', out)

        # 1b. Deleted preceding para must go BEFORE the deleted/added formula pair
        old_before = (
            '<example xml:id="e1"><title>Example</title>'
            '<para>Omitted before.</para>'
            '<informalequation><math display="block"><mrow><mi>x</mi><mo>+</mo><mn>1</mn></mrow></math></informalequation>'
            '</example>'
        )
        new_before = (
            '<example xml:id="e1"><title>Example</title>'
            '<informalequation><math display="block"><mrow><mi>x</mi><mo>-</mo><mn>1</mn></mrow></math></informalequation>'
            '</example>'
        )
        out, _ = self.run_diff(old_before, new_before)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        ex_kids = [(local(c.tag), c.get('revisionflag')) for c in root.find('.//example')]
        self.assertEqual(
            ex_kids,
            [('title', None), ('para', 'deleted'),
             ('informalequation', 'deleted'), ('informalequation', 'added')],
            out)

        # 1c. Wrapped mmlmath inside interlinear-gloss + deleted following natlang
        old_ig = (
            '<example xml:id="e1"><title>Example</title><interlinear-gloss>'
            '<jbo>coi</jbo><gloss>hello</gloss>'
            '<mmlmath><mrow><mi>x</mi><mo>+</mo><mn>1</mn></mrow></mmlmath>'
            '<natlang>Hello.</natlang></interlinear-gloss></example>'
        )
        new_ig = (
            '<example xml:id="e1"><title>Example</title><interlinear-gloss>'
            '<jbo>coi</jbo><gloss>hello</gloss>'
            '<mmlmath><mrow><mi>x</mi><mo>-</mo><mn>1</mn></mrow></mmlmath>'
            '</interlinear-gloss></example>'
        )
        out, _ = self.run_diff(old_ig, new_ig)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        ig_kids = [(local(c.tag), c.get('revisionflag')) for c in root.find('.//interlinear-gloss')]
        self.assertEqual(
            ig_kids,
            [('jbo', None), ('gloss', None), ('para', 'deleted'),
             ('para', 'added'), ('natlang', 'deleted')],
            out)

    def test_mixed_caption_and_restricted_block_roots(self):
        """Finding 2: per-run wrapping in mixed captions and NO_PHRASE block roots."""
        # 2a. Mixed caption edited (direct text + existing <para>)
        old_cap = '<table><caption>A version<para>Separate detail.</para></caption><tr><td>x</td></tr></table>'
        new_cap = '<table><caption>B version<para>Separate detail.</para></caption><tr><td>x</td></tr></table>'
        out, stats = self.run_diff(old_cap, new_cap)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        cap = root.find('.//caption')
        self.assertEqual([local(c.tag) for c in cap], ['para', 'para'], out)
        self.assertIn('s1', stats['sections'])

        # 2b. Mixed caption wholly added inside surviving table
        old_cap_add = '<table><tr><td>Keep this row unchanged.</td></tr></table>'
        new_cap_add = (
            '<table><caption>Intro text<para>Separate detail.</para></caption>'
            '<tr><td>Keep this row unchanged.</td></tr></table>'
        )
        out, _ = self.run_diff(old_cap_add, new_cap_add)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        cap = root.find('.//caption')
        self.assertEqual([(local(c.tag), c.get('revisionflag')) for c in cap],
                         [('para', 'added'), ('para', 'added')], out)

        # 2c. <date> as block root inside <info>: edited and added
        old_info_edit = '<info><date>2026-09-18</date></info><para>Same.</para>'
        new_info_edit = '<info><date>2026-09-19</date></info><para>Same.</para>'
        out, stats = self.run_diff(old_info_edit, new_info_edit)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        dates = list(root.iter('date'))
        self.assertEqual([(d.get('revisionflag'), d.text) for d in dates],
                         [('deleted', '2026-09-18'), ('added', '2026-09-19')], out)
        self.assertNotIn('<phrase', out)
        self.assertIn('s1', stats['sections'])

        old_info_add = '<info><title>Section info</title></info><para>Same.</para>'
        new_info_add = '<info><title>Section info</title><date>2026-09-19</date></info><para>Same.</para>'
        out, stats = self.run_diff(old_info_add, new_info_add)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        dates = list(root.iter('date'))
        self.assertEqual([(d.get('revisionflag'), d.text) for d in dates],
                         [('added', '2026-09-19')], out)
        self.assertNotIn('<phrase', out)
        self.assertIn('s1', stats['sections'])

    def test_differences_beneath_atomic_boundaries_are_detected(self):
        """Finding 3: link targets inside computeroutput and alt-only equation edits."""
        # 3a. External xlink:href change inside computeroutput
        old_href = '<para>Use <computeroutput><link xlink:href="https://example.org/a">manual</link></computeroutput> now.</para>'
        new_href = '<para>Use <computeroutput><link xlink:href="https://example.org/b">manual</link></computeroutput> now.</para>'
        out, stats = self.run_diff(old_href, new_href, chapter_attrs=' xmlns:xlink="http://www.w3.org/1999/xlink"')
        self.assert_valid_dtd(out)
        self.assertIn('s1', stats['sections'])
        self.assertIn('https://example.org/a', out)
        self.assertIn('https://example.org/b', out)
        self.assertIn('diff-link-destination', out)

        # 3b. Internal linkend change inside computeroutput
        old_le = '<para>Use <computeroutput><link linkend="s1">manual</link></computeroutput> now.</para>'
        new_le = '<para>Use <computeroutput><link linkend="c1">manual</link></computeroutput> now.</para>'
        out, stats = self.run_diff(old_le, new_le)
        self.assert_valid_dtd(out)
        self.assertIn('s1', stats['sections'])
        self.assertIn('#s1', out)
        self.assertIn('#c1', out)

        # 3c. alt-only edit on informalequation
        old_alt = '<informalequation><alt>speed</alt><math><mi>v</mi></math></informalequation>'
        new_alt = '<informalequation><alt>velocity</alt><math><mi>v</mi></math></informalequation>'
        out, stats = self.run_diff(old_alt, new_alt)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        root = ET.fromstring(out)
        eqs = list(root.iter('informalequation'))
        self.assertEqual([e.get('revisionflag') for e in eqs], ['deleted', 'added'], out)
        self.assertIn('s1', stats['sections'])

    def test_comment_tail_retained_in_foreign_signature(self):
        """Finding 4: skipping a comment inside MathML/SVG must keep its tail text."""
        old_m = '<para><mmlinlinemath><mn><!--number-->12</mn></mmlinlinemath></para>'
        new_m = '<para><mmlinlinemath><mn><!--number-->13</mn></mmlinlinemath></para>'
        out, stats = self.run_diff(old_m, new_m)
        self.assert_no_docbook_inside_foreign(out)
        self.assert_valid_dtd(out)
        self.assertIn('s1', stats['sections'])
        self.assertIn('12', out)
        self.assertIn('13', out)

        old_svg = '<para><svg xmlns="http://www.w3.org/2000/svg"><text><!--n-->Alpha<tspan>X</tspan></text></svg></para>'
        new_svg = '<para><svg xmlns="http://www.w3.org/2000/svg"><text><!--n-->Beta<tspan>X</tspan></text></svg></para>'
        out, stats = self.run_diff(old_svg, new_svg)
        self.assert_no_docbook_inside_foreign(out)
        self.assertIn('s1', stats['sections'])
        self.assertIn('Alpha', out)
        self.assertIn('Beta', out)

    def test_deleted_formula_copy_strips_mathml_id(self):
        """Finding 5: deleted copy must not duplicate MathML id attributes."""
        for old, new in [
            (
                '<example xml:id="e1"><title>Ex</title><mmlmath><mi id="variable-x">x</mi><mn>1</mn></mmlmath></example>',
                '<example xml:id="e1"><title>Ex</title><mmlmath><mi id="variable-x">x</mi><mn>2</mn></mmlmath></example>',
            ),
            (
                '<para><mmlinlinemath><mi id="variable-x">x</mi><mn>1</mn></mmlinlinemath></para>',
                '<para><mmlinlinemath><mi id="variable-x">x</mi><mn>2</mn></mmlinlinemath></para>',
            ),
        ]:
            out, _ = self.run_diff(old, new)
            self.assert_no_docbook_inside_foreign(out)
            self.assert_valid_dtd(out)
            self.assertEqual(out.count('id="variable-x"'), 1, out)
            root = ET.fromstring(out)
            for el in root.iter():
                if el.get('revisionflag') == 'deleted':
                    for d in el.iter():
                        self.assertIsNone(d.get('id'), out)
                        self.assertIsNone(d.get('{http://www.w3.org/XML/1998/namespace}id'), out)

    # ---- End-to-end XSL render check ----

    def test_xsl_renders_changed_block_and_inline_mathml(self):
        if shutil.which('xsltproc') is None:
            self.skipTest('xsltproc is required for XSL render check')
        old = (
            '<example xml:id="e1"><title>Quad</title><interlinear-gloss>'
            '<jbo>li xy.</jbo><gloss>x</gloss>'
            '<mmlmath><mml:mrow><mml:mo>-</mml:mo><mml:mi>b</mml:mi></mml:mrow></mmlmath>'
            '</interlinear-gloss></example>'
            '<para>See <inlineequation><math><mrow><mi>a</mi><mo>-</mo><mi>b</mi></mrow></math></inlineequation>.</para>'
        )
        new = (
            '<example xml:id="e1"><title>Quad</title><interlinear-gloss>'
            '<jbo>li xy.</jbo><gloss>x</gloss>'
            '<mmlmath><mrow><mo>&#x2212;</mo><mi>b</mi></mrow></mmlmath>'
            '</interlinear-gloss></example>'
            '<para>See <inlineequation><math><mrow><mi>a</mi><mo>&#x2212;</mo><mi>b</mi></mrow></math></inlineequation>.</para>'
        )
        out, _ = self.run_diff(old, new)
        self.assert_valid_dtd(out)
        processed = preprocess_cll_custom(out)
        with tempfile.TemporaryDirectory() as td:
            p = Path(td)
            (p / 'dtd').symlink_to(REPO / 'dtd')
            (p / 'xml').symlink_to(REPO / 'xml')
            doc = p / 'book.xml'
            doc.write_text(HEADER + '<title>B</title>' + processed + '</book>\n',
                           encoding='utf-8')
            with zipfile.ZipFile(XSL_ZIP) as z:
                z.extractall(p / 'xsl')
            for fname in ('docbook-diff.xsl', 'docbook-diff-html5.xsl', 'docbook-diff-style.xsl'):
                (p / 'xsl' / fname).write_text(
                    (REPO / 'scripts' / fname).read_text(encoding='utf-8'),
                    encoding='utf-8')
            for driver in ('docbook-diff.xsl', 'docbook-diff-html5.xsl'):
                r = subprocess.run(['xsltproc', '--nonet', str(p / 'xsl' / driver), str(doc)],
                                   cwd=str(p), capture_output=True, text=True)
                self.assertEqual(r.returncode, 0, driver + ': ' + r.stderr)
                html = r.stdout
                self.assertIn('<div class="deleted"><div class="informalequation"><math', html)
                self.assertIn('<div class="added"><div class="informalequation"><math', html)
                self.assertIn('<span class="deleted"><span class="phrase"><math', html)
                self.assertIn('<span class="added"><math', html)
                self.assertNotIn('<span class="added">-</span>', html)


if __name__ == '__main__':
    unittest.main()
