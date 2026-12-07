#!/usr/bin/env python3
"""Build the reader test for issue #443 (interlinear examples that reflow).

The script writes one test page for the online HTML and one test ePub. Both
hold the five cases of the design mock, plus one case with MathML place names.
The markup and the style rules follow the specification in issue #443. The
widths come from Linux Libertine through fontTools, without kerning.

Usage:
    make_fixture.py BUILD_DIR OUT_DIR

BUILD_DIR is a finished book build (it holds cll.epub and
xhtml_section_chunks/). OUT_DIR receives html/, epub/ and reader-test.epub.
"""

import math
import re
import shutil
import sys
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

from fontTools.ttLib import TTFont

HERE = Path(__file__).resolve().parent
MATHML = 'http://www.w3.org/1998/Math/MathML'
XHTML = 'http://www.w3.org/1999/xhtml'

LIMIT_CH = 20.0      # Longest line of a cell, before the margin.
MARGIN = 1.05        # Safety margin on a column width.
LINE_EM = 1.25       # Line height of a cell.

# Each case: id, title, rows, translation. A row is (class, [cell XML]).
# Rows of class "informalequation" are full-width rows (class x).
CASES = [
    ('case-joined', 'Example 10.14 (two source lines joined into one table)', [
        ('jbo', ['lo', 'nanmu', "ca'u", 'vi', "ni'a", 'va', "ri'u", 'vu',
                 "ne'i", 'batci', 'lo', 'gerku']),
        ('gloss', ['The', 'man', '[front]', '[short]', '[down]', '[medium]',
                   '[right]', '[long]', '[within]', 'bites', 'the', 'dog.']),
    ], 'Within a place a long distance to the right of a place which is a medium '
       'distance downward from a place a short distance in front of me, the man '
       'bites the dog.'),
    ('case-long-gloss', 'A long gloss (broken by the build at 20ch)', [
        ('jbo', ['mi', 'viska', 'le', 'gerku', '.i', "la'edi'u", 'cu', 'fasnu']),
        ('gloss', ['I', 'see', 'one-or-more-specific-things-each-of-which-I-describe-as',
                   'dog.', '', 'is-an-event-which-is-referred-to-by-the-last-sentence.',
                   '', 'occurs']),
    ], 'A made-up example for the test, with two real long glosses from the book.'),
    ('case-three-rows', 'Three word rows (two Lojban rows and a gloss row)', [
        ('jbo', ['ke', 'melbi', '', 'cmalu', 'bo', 'nixli', "ke'e", 'je', 'ckule']),
        ('jbo', ['', 'melbi', 'bo', 'cmalu', 'bo', 'nixli', '', 'je', 'ckule']),
        ('gloss', ['(', 'pretty', 'type-of', '(little', 'type-of', 'girl', '))',
                   'and', 'school']),
    ], None),
    ('case-equation', 'An equation row', [
        ('jbo', ['li', 're', "su'i", 'je', "pi'i", 're', 'du', 'li', 'vo']),
        ('gloss', ['The-number', 'two', 'plus', 'and', 'times', 'two', 'equals',
                   'the-number', 'four.']),
        ('informalequation', ['<div class="informalequation"><span class="mathphrase">'
                              '2 + 2 = 4 and 2 × 2 = 4.</span></div>']),
    ], None),
    ('case-single', 'A single word row', [
        ('jbo', ['mi', 'tavla', 'do', "zo'e", "zo'e", '.i', 'do', 'tavla', 'mi', 'ta',
                 "zo'e", '.i', 'mi', 'tavla', "zo'e", 'tu', 'ti']),
    ], None),
    ('case-math', 'MathML place names in the gloss row (extra case)', [
        ('jbo', ['fa', 'mi', 'cu', 'klama', 'fi', 'la .atlantas.', 'fe', 'la',
                 '.bastn.', 'fu', 'lo', 'karce']),
        ('gloss', ['<span class="math-keep"><span class="math-nobreak math-compact">'
                   f'<math xmlns="{MATHML}"><msub><mi>x</mi><mn>1</mn></msub></math></span>=</span>',
                   'I', '', 'go', '<span class="math-keep"><span class="math-nobreak math-compact">'
                   f'<math xmlns="{MATHML}"><msub><mi>x</mi><mn>3</mn></msub></math></span>=</span>',
                   'Atlanta', '<span class="math-keep"><span class="math-nobreak math-compact">'
                   f'<math xmlns="{MATHML}"><msub><mi>x</mi><mn>2</mn></msub></math></span>=</span>',
                   '', 'Boston', '<span class="math-keep"><span class="math-nobreak math-compact">'
                   f'<math xmlns="{MATHML}"><msub><mi>x</mi><mn>5</mn></msub></math></span>=</span>',
                   'the', 'car.']),
    ], 'I go to Atlanta from Boston by car.'),
]


class Fonts:
    def __init__(self, font_dir, math_font):
        def load(name):
            font = TTFont(str(font_dir / name))
            return font.getBestCmap(), font['hmtx'].metrics, font['head'].unitsPerEm
        self.faces = {
            'regular': load('LinLibertine_R.otf'),
            'italic': load('LinLibertine_RI.otf'),
            'bold': load('LinLibertine_RB.otf'),
        }
        font = TTFont(str(math_font))
        self.math = (font.getBestCmap(), font['hmtx'].metrics, font['head'].unitsPerEm)
        self.zero = self.em('0', 'regular')

    @staticmethod
    def _em(face, text):
        cmap, metrics, upm = face
        total = 0
        for char in text:
            glyph = cmap.get(ord(char))
            if glyph is None:
                raise KeyError(f'no glyph for {char!r}')
            total += metrics[glyph][0]
        return total / upm

    def em(self, text, face):
        return self._em(self.faces[face], text)

    def math_em(self, text):
        return self._em(self.math, text)


def parse_cell(xml):
    return ET.fromstring(f'<td xmlns="{XHTML}">{xml}</td>')


def measure(node, fonts, face, scale=1.0):
    """Width of the content of node in em, in the given face."""
    width = 0.0
    tag = node.tag.split('}')[-1]
    if node.tag.startswith('{' + MATHML):
        if tag == 'mi' and len(node.text or '') == 1 and node.text.isalpha():
            # A single-letter mi is mathematical italic.
            char = chr(0x1D44E + ord(node.text) - ord('a')) if node.text.islower() else node.text
            return fonts.math_em(char) * scale
        if tag in ('mi', 'mn', 'mo'):
            return fonts.math_em(node.text or '') * scale
        children = list(node)
        for index, child in enumerate(children):
            sub = 0.71 if tag in ('msub', 'msup') and index > 0 else 1.0
            width += measure(child, fonts, face, scale * sub)
        return width
    if node.text:
        width += fonts.em(node.text, face) * scale
    for child in node:
        width += measure(child, fonts, face, scale)
        if child.tail:
            width += fonts.em(child.tail, face) * scale
    return width


def break_text(text, fonts, face):
    """Break a plain-text cell into lines of at most LIMIT_CH."""
    pieces = re.findall(r'[^-/  ]*[-/  ]|[^-/  ]+$', text)
    lines, current = [], ''
    for piece in pieces:
        if current and fonts.em(current + piece, face) / fonts.zero > LIMIT_CH:
            lines.append(current)
            current = piece
        else:
            current += piece
    if current or not lines:
        lines.append(current)
    return lines


def esc(text):
    return text.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')


def build_table(rows, fonts, rf=True):
    """Return the XHTML of one interlinear table in the new markup."""
    word_rows = [(cls, cells) for cls, cells in rows if cls in ('jbo', 'gloss')]
    other_rows = [(cls, cells) for cls, cells in rows if cls not in ('jbo', 'gloss')]
    n = len(word_rows)
    face = {'jbo': 'italic', 'gloss': 'bold'}
    # Lines and widths of each cell.
    layout = []
    for cls, cells in word_rows:
        row = []
        for cell in cells:
            if '<' in cell:
                width = measure(parse_cell(cell), fonts, face[cls]) / fonts.zero
                row.append(([cell], [width], True))
            else:
                lines = break_text(cell, fonts, face[cls])
                widths = [fonts.em(line, face[cls]) / fonts.zero for line in lines]
                row.append(([esc(line) for line in lines], widths, False))
        layout.append(row)
    columns = max(len(row) for row in layout)
    width = []
    for i in range(columns):
        widest = max((max(row[i][1]) for row in layout if i < len(row)), default=0.0)
        width.append(math.ceil(widest * MARGIN * 100 - 1e-9) / 100)
    out = []
    table_class = f'interlinear-gloss rf n{n}' if rf else 'interlinear-gloss'
    out.append(f'<div class="informaltable{" rfw" if rf else ""}">')
    out.append(f'<table class="{table_class}">')
    for r, (cls, cells) in enumerate(word_rows):
        classes = [cls]
        if rf:
            classes += ['w', f'r{r + 1}'] + (['a'] if r < n - 1 else [])
        lang = ' lang="jbo" xml:lang="jbo"' if cls == 'jbo' else ''
        tds = []
        for i, (lines, _, _) in enumerate(layout[r]):
            style = []
            if rf and n > 1:
                style.append(f'width:{width[i]:.2f}ch')
                counts = [len(row[i][0]) if i < len(row) else 1 for row in layout]
                extra = sum(c - 1 for c in counts)
                if extra:
                    above = sum(c - 1 for c in counts[:r])
                    style.append(f'padding-top:{0.2 + LINE_EM * above:.2f}em')
                    style.append(f'height:{LINE_EM * (1 + extra) - LINE_EM * above:.2f}em')
            attr = f' style="{";".join(style)}"' if style else ''
            content = '<br/>'.join(lines)
            if rf:
                content = f'<span class="c">{content}</span>'
            tds.append(f'<td{attr}>{content}</td>')
        # One space between cells, and one after the last: both rows must hold the same white space.
        out.append(f'<tr class="{" ".join(classes)}"{lang}>' + ' '.join(tds) + ' </tr>')
    for cls, cells in other_rows:
        classes = [cls] + (['x'] if rf else [])
        out.append(f'<tr class="{" ".join(classes)}"><td colspan="{columns}">{cells[0]}</td></tr>')
    out.append('</table>')
    out.append('</div>')
    return '\n'.join(out)


def build_today(rows):
    """Today's markup: the source lines of Example 10.14 as the build prints them."""
    return '\n'.join([
        '<div class="informaltable"><table class="interlinear-gloss">',
        '<tr class="jbo" lang="jbo" xml:lang="jbo">' + ''.join(
            f'<td>{c}</td>' for c in rows[0][1][:8]) + '</tr>',
        '<tr class="gloss">' + ''.join(f'<td>{c}</td>' for c in rows[1][1][:8]) + '</tr>',
        '<tr class="jbo" lang="jbo" xml:lang="jbo">' + ''.join(
            f'<td>{c}</td>' for c in rows[0][1][8:]) + '</tr>',
        '<tr class="gloss">' + ''.join(f'<td>{c}</td>' for c in rows[1][1][8:]) + '</tr>',
        '</table></div>'])


def build_examples(fonts, rf=True):
    parts = []
    for number, (case_id, title, rows, translation) in enumerate(CASES, 1):
        parts.append(f'<div class="interlinear-gloss-example example" id="{case_id}">')
        parts.append(f'<div class="example-title">Case {number}. {esc(title)}</div>')
        parts.append('<div class="interlinear-gloss-example example-contents">')
        parts.append(build_table(rows, fonts, rf))
        if translation:
            parts.append('<div class="informaltable"><table class="interlinear-gloss">'
                         '<tr class="para"><td colspan="1"><p class="natlang">'
                         f'{esc(translation)}</p></td></tr></table></div>')
        parts.append('</div></div><br class="interlinear-gloss-example example-break" />')
        parts.append('<p>A paragraph after the example. It must start below the last line of the example.</p>')
    return '\n'.join(parts)


INTRO = ('<p>Test page for issue #443. Each example is one table. At a narrow width the words '
         'wrap, and each gloss stays under its Lojban word. The dotted lines separate the columns. '
         'No dotted line shows at the start of a wrapped line.</p>')


def page(title, body, head, *, epub=False, math=False):
    body_class = ' class="epub"' if epub else ''
    if epub:
        preamble = '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'
        html = (f'<html xmlns="{XHTML}" xmlns:epub="http://www.idpf.org/2007/ops" '
                'lang="en" xml:lang="en">')
    else:
        preamble = '<!DOCTYPE html>\n'
        html = f'<html xmlns="{XHTML}" lang="en" xml:lang="en">'
    return (f'{preamble}{html}\n<head>\n<meta charset="utf-8" />\n<title>{esc(title)}</title>\n'
            f'{head}\n</head>\n<body{body_class}>\n<section class="section" id="test">\n'
            f'<h2 class="title">{esc(title)}</h2>\n{body}\n</section>\n</body>\n</html>\n')


def rf_css(guard):
    css = (HERE / 'rf.css').read_text(encoding='utf-8')
    if guard != 'real':
        # The fallback copy: a guard that no reader passes.
        css = css.replace('@supports (width: 1ch) and (width: calc(1em - 1px))',
                          '@supports (display: none-such) and (width: calc(1em - 1px))')
    return css


def build_html(build, out, fonts):
    site = build / 'xhtml_section_chunks'
    html = out / 'html'
    if html.exists():
        shutil.rmtree(html)
    (html / 'assets' / 'css').mkdir(parents=True)
    (html / 'assets' / 'scripts').mkdir(parents=True)
    shutil.copy(site / 'final.css', html / 'final.css')
    for name in ('theme.css', 'forced-colors.css'):
        shutil.copy(site / 'assets' / 'css' / name, html / 'assets' / 'css' / name)
    shutil.copy(site / 'assets' / 'scripts' / 'theme.js', html / 'assets' / 'scripts' / 'theme.js')
    shutil.copytree(site / 'assets' / 'fonts', html / 'assets' / 'fonts')
    (html / 'rf.css').write_text(rf_css('real'), encoding='utf-8')
    (html / 'rf-fallback.css').write_text(rf_css('fallback'), encoding='utf-8')
    head = ('<link rel="stylesheet" type="text/css" href="final.css" />\n'
            '<meta name="viewport" content="width=device-width, initial-scale=1" />\n'
            '<meta name="color-scheme" content="light dark" />\n'
            '<style>:root { color-scheme: light; }</style>\n'
            '<script src="assets/scripts/theme.js"></script>\n'
            '<link rel="stylesheet" href="assets/css/theme.css" media="screen" />\n'
            '<link rel="stylesheet" href="assets/css/forced-colors.css" media="screen" />\n')
    nav = ('<p>Pages: <a href="index.html">wrapped layout</a> · '
           '<a href="fallback.html">fallback (guard fails)</a></p>')
    (html / 'index.html').write_text(page(
        'Interlinear reflow test (issue #443)',
        nav + INTRO + build_examples(fonts),
        head + '<link rel="stylesheet" href="rf.css" />'), encoding='utf-8')
    today = build_today(CASES[0][2])
    (html / 'fallback.html').write_text(page(
        'Interlinear reflow test: fallback (issue #443)',
        nav + '<p>The same markup with a guard that fails. This is what a reader without '
        'the guarded features shows.</p>' + build_examples(fonts) +
        '<p>For comparison, today\'s markup of Example 10.14:</p>' + today,
        head + '<link rel="stylesheet" href="rf-fallback.css" />'), encoding='utf-8')


def build_epub(build, out, fonts):
    stage = out / 'epub'
    if stage.exists():
        shutil.rmtree(stage)
    (stage / 'META-INF').mkdir(parents=True)
    with zipfile.ZipFile(build / 'cll.epub') as book:
        final_css = book.read('final.css').decode('utf-8')
        names = [n for n in book.namelist() if n.startswith('assets/fonts/') and not n.endswith('/')]
        for name in names:
            target = stage / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(book.read(name))
    (stage / 'mimetype').write_text('application/epub+zip', encoding='ascii')
    (stage / 'META-INF' / 'container.xml').write_text(
        '<?xml version="1.0"?>\n<container version="1.0" '
        'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">\n<rootfiles>\n'
        '<rootfile full-path="content.opf" media-type="application/oebps-package+xml"/>\n'
        '</rootfiles>\n</container>\n', encoding='utf-8')
    (stage / 'final.css').write_text(final_css + '\n' + rf_css('real'), encoding='utf-8')
    (stage / 'final-fallback.css').write_text(final_css + '\n' + rf_css('fallback'), encoding='utf-8')
    head = '<link rel="stylesheet" type="text/css" href="{}" />'
    (stage / 'wrapped.html').write_text(page(
        '1. Wrapped layout', INTRO + build_examples(fonts),
        head.format('final.css'), epub=True), encoding='utf-8')
    (stage / 'fallback.html').write_text(page(
        '2. Fallback (guard fails)',
        '<p>The same markup with a guard that fails. This is what a reader without the '
        'guarded features shows.</p>' + build_examples(fonts),
        head.format('final-fallback.css'), epub=True), encoding='utf-8')
    (stage / 'today.html').write_text(page(
        '3. Today\'s markup of Example 10.14',
        '<p>The source lines as the book prints them today, for comparison.</p>' +
        build_today(CASES[0][2]), head.format('final.css'), epub=True), encoding='utf-8')
    (stage / 'nav.xhtml').write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'
        f'<html xmlns="{XHTML}" xmlns:epub="http://www.idpf.org/2007/ops" lang="en" xml:lang="en">\n'
        '<head><meta charset="utf-8" /><title>Contents</title></head>\n<body>\n'
        '<nav epub:type="toc" id="toc"><h1>Contents</h1><ol>\n'
        '<li><a href="wrapped.html">1. Wrapped layout</a></li>\n'
        '<li><a href="fallback.html">2. Fallback (guard fails)</a></li>\n'
        '<li><a href="today.html">3. Today\'s markup</a></li>\n'
        '</ol></nav>\n</body>\n</html>\n', encoding='utf-8')
    fonts_items = '\n'.join(
        f'<item id="font{i}" href="{n}" media-type="{"font/otf" if n.endswith(".otf") else "text/plain"}"/>'
        for i, n in enumerate(sorted(names)))
    (stage / 'content.opf').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" xml:lang="en" unique-identifier="book-id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>Interlinear reflow reader test (issue 443)</dc:title>
<dc:identifier id="book-id">urn:uuid:4a3f0b52-8c55-4c0e-9f43-443443443443</dc:identifier>
<dc:language>en</dc:language>
<meta property="dcterms:modified">2026-12-07T00:00:00Z</meta>
</metadata>
<manifest>
<item id="nav" properties="nav" href="nav.xhtml" media-type="application/xhtml+xml"/>
<item id="css" href="final.css" media-type="text/css"/>
<item id="css-fallback" href="final-fallback.css" media-type="text/css"/>
<item id="wrapped" href="wrapped.html" media-type="application/xhtml+xml" properties="mathml"/>
<item id="fallback" href="fallback.html" media-type="application/xhtml+xml" properties="mathml"/>
<item id="today" href="today.html" media-type="application/xhtml+xml"/>
{fonts_items}
</manifest>
<spine>
<itemref idref="wrapped"/>
<itemref idref="fallback"/>
<itemref idref="today"/>
</spine>
</package>
''', encoding='utf-8')
    epub = out / 'reader-test.epub'
    with zipfile.ZipFile(epub, 'w') as archive:
        archive.write(stage / 'mimetype', 'mimetype', compress_type=zipfile.ZIP_STORED)
        for path in sorted(stage.rglob('*')):
            if path.is_file() and path.name != 'mimetype':
                archive.write(path, path.relative_to(stage).as_posix(),
                              compress_type=zipfile.ZIP_DEFLATED)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    build, out = Path(sys.argv[1]), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(build / 'cll.epub') as book:
        (out / 'LibertinusMath-Regular.otf').write_bytes(
            book.read('assets/fonts/libertinus-math/LibertinusMath-Regular.otf'))
    fonts = Fonts(build / 'xhtml_section_chunks' / 'assets' / 'fonts' / 'linux-libertine',
                  out / 'LibertinusMath-Regular.otf')
    build_html(build, out, fonts)
    build_epub(build, out, fonts)


if __name__ == '__main__':
    main()
