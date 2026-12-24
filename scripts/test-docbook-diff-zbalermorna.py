#!/usr/bin/env python3
"""A Zbalermorna run is one token, and Crisa keeps its ligatures in a change."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

HERE = Path(__file__).parent
SCRIPT = HERE / 'docbook-diff.py'
STYLE = (HERE / 'docbook-diff-style.xsl').read_text(encoding='utf-8')

def zlm(*codes):
    return ''.join(chr(code) for code in codes)


OLD_RUN = zlm(0xED9A, 0xED9A, 0xEDA0)
NEW_RUN = zlm(0xED9A, 0x25CC, 0xEDA0)
# A diphthong pair: two vowel marks the liga feature joins into one mark.
PAIR_OLD = zlm(0xED9A, 0xEDA0, 0xEDA2)
PAIR_NEW = zlm(0xED9A, 0x25CC, 0xEDA0, 0xEDA2)


def load_diff():
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location('docbook_diff', SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class TokenTests(unittest.TestCase):
    def test_run_is_one_token_in_both_patterns(self):
        diff = load_diff()
        for pattern in (diff.TOK, diff.WORDTOK):
            self.assertEqual(pattern.findall(OLD_RUN), [OLD_RUN])
            self.assertEqual(pattern.findall(NEW_RUN), [NEW_RUN])
            self.assertEqual(pattern.findall(PAIR_NEW), [PAIR_NEW])
            self.assertEqual(pattern.findall('word ' + NEW_RUN + ' word'),
                             ['word', ' ', NEW_RUN, ' ', 'word'])

    def test_change_marks_the_whole_run(self):
        old = ('<para>Before <foreignphrase xml:lang="zlm">%s</foreignphrase>'
               ' after.</para>' % OLD_RUN)
        new = ('<para>Before <foreignphrase xml:lang="zlm">%s</foreignphrase>'
               ' after.</para>' % NEW_RUN)
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for name, content in (('old', old), ('new', new)):
                chapter = root / name / 'chapters' / '01.xml'
                chapter.parent.mkdir(parents=True)
                chapter.write_text(
                    '<chapter xml:id="c1"><title>Chapter</title>'
                    '<section xml:id="s1"><title>Section</title>'
                    + content + '</section></chapter>')
            out = root / 'out' / 'chapters' / '01.xml'
            out.parent.mkdir(parents=True)
            result = subprocess.run(
                [sys.executable, str(SCRIPT), str(root / 'old'),
                 str(root / 'new'), str(root / 'out')],
                capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            output = out.read_text()
            tree = ET.fromstring(output)
            marked = {}
            for el in tree.iter():
                flag = el.get('revisionflag')
                if flag in ('added', 'deleted'):
                    marked.setdefault(flag, []).append(''.join(el.itertext()))
            self.assertIn(OLD_RUN, marked.get('deleted', []), output)
            self.assertIn(NEW_RUN, marked.get('added', []), output)
            # No fragment of the run is marked on its own.
            for flag, texts in marked.items():
                for text in texts:
                    for fragment in (OLD_RUN[1], NEW_RUN[1]):
                        self.assertNotEqual(text, fragment, output)


class StyleTests(unittest.TestCase):
    def test_zbalermorna_inside_a_change_keeps_book_ligatures(self):
        # The general rule still turns ligatures off in changed text.
        self.assertIn('"liga" 0', STYLE)
        # The exception restores the book's Crisa settings for a phrase
        # that stands completely inside the change, in either nesting
        # order and for both spellings of the Zbalermorna marker.
        for selector in (
                ':is(span.added, span.deleted) :is(.zbalermorna, [lang="zlm"])',
                ':is(.zbalermorna, [lang="zlm"]) :is(span.added, span.deleted)',
                ':is(span.added, span.deleted) :is(.zbalermorna, [lang="zlm"]) *',
                ':is(.zbalermorna, [lang="zlm"]) :is(span.added, span.deleted) *'):
            self.assertIn(selector, STYLE)
        self.assertIn('font-feature-settings: "liga" 1, "clig" 1, '
                      '"dlig" 1, "hlig" 1 !important', STYLE)

    def test_face_applies_once_to_the_outer_old_phrase(self):
        # The book wraps an old phrase in a span and an em with the same
        # attributes. The Crisa face rule must reach the outer element
        # only, so the 110% size cannot multiply down the nesting, and
        # no size may ride on the ligature rule.
        self.assertIn('[lang="zlm"]:not(.zbalermorna):not([lang="zlm"] *)', STYLE)
        self.assertIn('font-family: "Crisa CLL", "crisa-regular1"', STYLE)
        self.assertEqual(STYLE.count('font-size: 110%'), 1)
        ligature_rule = STYLE.split(':is(span.added, span.deleted) '
                                    ':is(.zbalermorna, [lang="zlm"]),', 1)[1]
        ligature_rule = ligature_rule.split('}', 1)[0]
        self.assertNotIn('font-size', ligature_rule)
        self.assertNotIn('font-family', ligature_rule)


if __name__ == '__main__':
    unittest.main()
