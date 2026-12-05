#!/usr/bin/env python3

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile

CHECKER = Path(__file__).with_name('check-mathml-output.py')
MATH = '<math xmlns="http://www.w3.org/1998/Math/MathML"><mi>x</mi></math>'
BOX = f'<span class="math-nobreak">{MATH}</span>'
GROUP = f'<span class="math-keep">“{BOX}”.</span>'
HTML = '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>{}</p></body></html>'


class MathMLCheckTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.cards = self.root / 'assets/scripts/words-data.js'
        self.cards.parent.mkdir(parents=True)

    def check(self, path, *args, failure=None):
        result = subprocess.run([sys.executable, str(CHECKER), *args, str(path)],
                                capture_output=True, text=True)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, int(failure is not None), output)
        if failure:
            self.assertIn(failure, output)

    def page(self, markup):
        (self.root / 'index.html').write_text(HTML.format(markup), encoding='utf-8')

    def test_inline_checks_work_from_both_directions(self):
        display = MATH.replace('<math ', '<math display="block" ')
        self.page(f'{GROUP} {display}')
        self.check(self.root)
        for mutation, failure in [
            (GROUP.replace('math-nobreak', 'lost-box'), 'without a math-nobreak box'),
            (GROUP.replace('math-keep', 'lost-group'), 'without a shared math-keep group'),
            (f'<em>“</em>{BOX}', 'without a shared math-keep group'),
            (f'<span class="math-keep">{BOX}”</span>.', 'without a shared math-keep group'),
            (BOX.replace('</math>', '</math>,'), 'content other than one math element'),
            (BOX.replace('</math>', '<mn>1</mn></math>'), 'multiple top-level children'),
        ]:
            with self.subTest(mutation=mutation):
                self.page(mutation)
                self.check(self.root, failure=failure)

    def test_html_fixture_requires_pages_and_card_table_independently(self):
        self.page(GROUP)
        self.check(self.root, '--expect-cards', failure='no inline MathML in cards')
        self.cards.write_text('function other() {}', encoding='utf-8')
        self.check(self.root, '--expect-cards', failure='expected the generated word card table')
        self.cards.write_text('window.CLL_WORDS = {};', encoding='utf-8')
        self.check(self.root, '--expect-cards', failure='no inline MathML in cards')
        table = json.dumps({'test': {'definition': GROUP}})
        self.cards.write_text(f'window.CLL_WORDS = {table};', encoding='utf-8')
        self.check(self.root, '--expect-cards')
        self.page('No page math')
        self.check(self.root, '--expect-cards', failure='no inline MathML in pages')

    def test_epub_fixture_requires_notes_and_validates_their_math(self):
        path = self.root / 'book.epub'
        for note, failure in [
            (None, 'no inline MathML in notes'),
            ('An empty note', 'no inline MathML in notes'),
            (GROUP.replace('math-nobreak', 'lost-box'), 'without a math-nobreak box'),
            (GROUP.replace('math-keep', 'lost-group'), 'without a shared math-keep group'),
            (GROUP, None),
        ]:
            with self.subTest(note=note), ZipFile(path, 'w') as epub:
                epub.writestr('OEBPS/chapter.xhtml', HTML.format(GROUP))
                if note is not None:
                    epub.writestr('OEBPS/word-notes.xhtml', HTML.format(note))
            self.check(path, '--expect-notes', failure=failure)


if __name__ == '__main__':
    unittest.main()
