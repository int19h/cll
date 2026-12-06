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

    def test_checks_the_whole_unspaced_run(self):
        for suffix in ('(s)', '—more', '…', 'word', '🄰'):
            with self.subTest(suffix=suffix):
                for markup in (f'{BOX} <em>{suffix}</em>', f'<em>{suffix}</em> {BOX}',
                               f'<span class="math-keep">{BOX}<em>{suffix}</em></span>'):
                    self.page(markup)
                    self.check(self.root)
                for markup in (f'{BOX}<em>{suffix}</em>', f'<em>{suffix}</em>{BOX}'):
                    self.page(markup)
                    self.check(self.root, failure='without a shared math-keep group')
        # The first character is joined. The rest of the run must be joined too.
        self.page(f'<span class="math-keep">{BOX}(</span><em>s)</em>')
        self.check(self.root, failure='without a shared math-keep group')

    def test_epub_block_math_must_be_in_a_math_only_box(self):
        display = MATH.replace('<math ', '<math display="block" ')
        inline_display = MATH.replace('<math ', '<math displaystyle="true" ')
        box = BOX.replace(MATH, inline_display)
        for expression, failure in [
            (display, 'EPUB block MathML without a math-nobreak box'),
            (inline_display, 'EPUB block MathML without a math-nobreak box'),
            (BOX.replace(MATH, display), 'without inline display-style layout'),
            (box.replace('</math>', '</math>,'), 'content other than one math element'),
            (box, None),
        ]:
            with self.subTest(expression=expression):
                for name in ('book.epub', 'page.xhtml'):
                    markup = HTML.replace('<p>{}</p>', '{}').format(
                        f'<p>{GROUP}</p><div class="informalequation">{expression}</div>')
                    path = self.root / name
                    if path.suffix == '.epub':
                        with ZipFile(path, 'w') as epub:
                            epub.writestr('chapter.xhtml', markup)
                    else:
                        path.write_text(markup.replace('<body>', '<body class="epub">'), encoding='utf-8')
                    self.check(path, failure=failure)

    def test_epub_display_fraction_rows_and_clause_boundaries(self):
        path = self.root / 'page.xhtml'
        layout = HTML.replace('<body><p>{}</p>', f'<body class="epub"><p>{GROUP}</p>{{}}')
        for content, failure in (
            ('<mfrac><mrow><mi>x</mi><mi>y</mi></mrow><mn>2</mn></mfrac>', 'with an unboxed fraction row'),
            ('<mfrac><mpadded><mrow><mi>x</mi><mi>y</mi></mrow></mpadded><mn>2</mn></mfrac>', None),
            ('<mrow><mn>1</mn><mo>, then </mo><mn>2</mn></mrow>', 'with an unsplit if/then boundary'),
        ):
            with self.subTest(content=content):
                formula = BOX.replace('<math ', '<math displaystyle="true" ').replace('<mi>x</mi>', content)
                path.write_text(layout.format(f'<div class="informalequation">{formula}</div>'), encoding='utf-8')
                self.check(path, failure=failure)

    def test_epub_inline_fraction_rows_are_protected(self):
        path = self.root / 'page.xhtml'
        layout = HTML.replace('<body>', '<body class="epub">')
        compound = '<mrow><mi>x</mi><mi>y</mi></mrow>'
        for parts in ((compound, '<mn>2</mn>'), ('<mn>2</mn>', compound)):
            formula = f'<mfrac>{parts[0]}{parts[1]}</mfrac>'
            with self.subTest(formula=formula):
                path.write_text(layout.format(BOX.replace('<mi>x</mi>', formula)), encoding='utf-8')
                self.check(path, failure='with an unboxed fraction row')
                protected = formula.replace(compound, f'<mpadded>{compound}</mpadded>')
                path.write_text(layout.format(BOX.replace('<mi>x</mi>', protected)), encoding='utf-8')
                self.check(path)

    def test_epub_invisible_operators_require_a_zero_width_box(self):
        epub_page = self.root / 'book.epub'
        failure = 'an invisible operator outside its zero-width box'
        for codepoint in range(0x2061, 0x2065):
            token = f'&#{codepoint};'
            operator = f'<mo lspace="0" rspace="0">{token}</mo>'
            for content, expected in (
                (f'<mo>{token}</mo>', failure),
                (operator, failure),
                (f'<mpadded>{operator}</mpadded>', failure),
                (f'<mpadded width="1em">{operator}</mpadded>', failure),
                (f'<mpadded width="0">{operator}<mi>y</mi></mpadded>', failure),
                (f'<mpadded width="0"><mo>{token}</mo></mpadded>', failure),
                (f'<mpadded width="0">{operator}</mpadded>', None),
            ):
                with self.subTest(codepoint=hex(codepoint), content=content):
                    expression = BOX.replace('<mi>x</mi>', f'<mrow><mi>x</mi>{content}<mi>y</mi></mrow>')
                    self.page(expression)
                    self.check(self.root)
                    with ZipFile(epub_page, 'w') as epub:
                        epub.writestr('toc.xhtml', HTML.format(expression))
                    self.check(epub_page, failure=expected)

    def test_epub_reflow_preserves_each_source_equation(self):
        source = self.root / 'source'
        source.mkdir()
        page = HTML.replace('<p>{}</p>', '<p>' + GROUP + '</p>{}')
        operator = '<mpadded width="0"><mo lspace="0" rspace="0">&#x2062;</mo></mpadded>'
        numerator = '<mrow><mi>x</mi><mo>&#x2062;</mo><mi>y</mi></mrow>'
        spaced_numerator = f'<mrow><mi>x</mi>{operator}<mi>y</mi></mrow>'
        reordered = f'<mrow><mi>y</mi>{operator}<mi>x</mi></mrow>'
        source_fraction = f'<mfrac>{numerator}<mn>2</mn></mfrac>'
        fraction = f'<mfrac><mpadded>{spaced_numerator}</mpadded><mn>2</mn></mfrac>'
        source_row = f'<mrow><mn>1</mn><mo>, then </mo>{source_fraction}</mrow>'
        src_math = MATH.replace('<math ', '<math display="block" ').replace('<mi>x</mi>', source_row)
        (source / 'chapter.xhtml').write_text(page.format(src_math), encoding='utf-8')
        first = '<mrow><mn>1</mn><mo>,</mo><mspace depth="0.65em"/></mrow>'
        second = f'<mrow><mo>then </mo>{fraction}</mrow>'
        rows = ''.join(f'<mtr><mtd><mstyle displaystyle="true">{row}</mstyle></mtd></mtr>' for row in (first, second))

        def boxed_display(content):
            return BOX.replace('<math ', '<math displaystyle="true" ').replace('<mi>x</mi>', content)

        complete = boxed_display(f'<mtable>{rows}</mtable>')
        mismatch = 'EPUB display equations do not match the source math objects and tokens'
        output = self.root / 'book.epub'
        for math, failure in (
            (complete, None),
            (boxed_display(first) + boxed_display(second), 'with multiple MathML objects'),
            (boxed_display(first), mismatch),
            (complete.replace('<mn>2</mn>', ''), mismatch),
            (complete.replace(spaced_numerator, reordered), mismatch),
            (complete.replace(operator, ''), mismatch),
            (complete.replace('<mfrac>', '<mrow>').replace('</mfrac>', '</mrow>'), mismatch),
            ('', mismatch),
        ):
            with self.subTest(math=math):
                with ZipFile(output, 'w') as epub:
                    epub.writestr('chapter.xhtml', page.format(f'<div class="informalequation">{math}</div>'))
                self.check(output, '--epub-source', str(source), failure=failure)
        with ZipFile(output, 'w') as epub:
            epub.writestr('other.xhtml', page.format(''))
        self.check(output, '--epub-source', str(source), failure='no EPUB page for source display equation')

    def test_equals_sign_must_share_a_group_with_both_formulas(self):
        other = BOX.replace('<mi>x</mi>', '<mi>y</mi>')
        self.page(f'<span class="math-keep">{BOX}={other}</span>')
        self.check(self.root)
        for markup in (f'<span class="math-keep">{BOX}=</span>{other}',
                       f'{BOX}<span class="math-keep">={other}</span>'):
            self.page(markup)
            self.check(self.root, failure='without a shared math-keep group')

    def test_non_xml_whitespace_is_content_inside_math_boxes(self):
        self.page(BOX.replace(MATH, f' \n{MATH}\t '))
        self.check(self.root)
        for space in ('&#160;', '&#8239;', '&#8195;'):
            for content in (space + MATH, MATH + space):
                with self.subTest(content=content):
                    self.page(BOX.replace(MATH, content))
                    self.check(self.root, failure='content other than one math element')

    def test_html_fixture_requires_pages_and_card_table_independently(self):
        self.page(GROUP)
        self.check(self.root, '--expect-cards', failure='no inline MathML in cards')
        self.cards.write_text('function other() {}', encoding='utf-8')
        self.check(self.root, '--expect-cards', failure='expected the generated word card table')
        self.cards.write_text('window.CLL_WORDS = {};', encoding='utf-8')
        self.check(self.root, '--expect-cards', failure='no inline MathML in cards')
        stale_table = json.dumps({'test': {'notes': GROUP}})
        self.cards.write_text(f'window.CLL_WORDS = {stale_table};', encoding='utf-8')
        self.check(self.root, '--expect-cards', failure='no inline MathML in cards')
        table = json.dumps({'test': {'definition': GROUP}})
        self.cards.write_text(f'window.CLL_WORDS = {table};', encoding='utf-8')
        self.check(self.root, '--expect-cards')
        self.page('No page math')
        self.check(self.root, '--expect-cards', failure='no inline MathML in pages')

    def test_standalone_print_input_checks_before_rename(self):
        path = self.root / 'cll_processed_xhtml_pdf.html.tmp'
        path.write_text(HTML.format(GROUP), encoding='utf-8')
        self.check(path)
        path.write_text(HTML.format(f'<a href="#note">{BOX}</a>,'), encoding='utf-8')
        self.check(path, failure='without a shared math-keep group')

    def test_epub_fixture_requires_glossary_targets_and_validates_their_math(self):
        path = self.root / 'book.epub'
        for note, failure in [
            (None, 'no inline MathML in glossary'),
            ('An empty definition', 'no inline MathML in glossary'),
            (GROUP.replace('math-nobreak', 'lost-box'), 'without a math-nobreak box'),
            (GROUP.replace('math-keep', 'lost-group'), 'without a shared math-keep group'),
            (GROUP, None),
        ]:
            with self.subTest(note=note), ZipFile(path, 'w') as epub:
                epub.writestr('OEBPS/chapter.xhtml', HTML.format(GROUP))
                if note is not None:
                    target = ('<div xmlns:epub="http://www.idpf.org/2007/ops" '
                              'id="def-valsi-cmatce" epub:type="footnote">' + note + '</div>')
                    epub.writestr('OEBPS/glossary.xhtml', HTML.format(target))
            self.check(path, '--expect-glossary', failure=failure)


if __name__ == '__main__':
    unittest.main()
