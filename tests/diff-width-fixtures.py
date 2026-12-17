#!/usr/bin/env python3
"""Write comparison pages with wide content for the browser width test.

Each case is a kind of content that made a published comparison page
wider than the window (issue #486). The pages go through
`docbook-diff.py finish`, as a real comparison page does, and link the
screen stylesheet of one release, kept in tests/fixtures/release-css.
Each case is a div with an id that starts with "case-", so the test can
check that the case runs past the window without the fix.

Usage: diff-width-fixtures.py OUTDIR
"""
from pathlib import Path
import shutil
import subprocess
import sys

here = Path(__file__).resolve().parent
SCRIPT = here.parent / 'scripts' / 'docbook-diff.py'

NBSP = '&#160;'
PEG = ('CMAVO &lt;- A / BAI / BAhE / BE / BEI / BEhO / BIhE / BIhI / BO / BOI / BU / BY / '
       'CAhA / CAI / CEI / CEhE / CO / COI / CU / CUhE / DAhO / DOI / DOhU / FA / FAhA / '
       'FAhO / FEhE / FEhU / FIhO / FOI / FUhA / FUhE / FUhO / GA / GAhO / GEhU / GI / GIhA')


def added(html, tag='span'):
    return '<%s class="added">%s</%s>' % (tag, html, tag)


def deleted(html, tag='span'):
    return '<%s class="deleted">%s</%s>' % (tag, html, tag)


def phrase(text):
    return '<span class="phrase">%s</span>' % text


def lojban(html):
    return ('<span class="foreignphrase"><em class="foreignphrase" lang="jbo">%s</em></span>'
            % html)


def simplelist(rows):
    return ('<table class="simplelist" border="0" summary="Simple list">%s</table>'
            % ''.join('<tr>%s</tr>' % ''.join('<td>%s</td>' % c for c in row) for row in rows))


LIST_ROWS = [['attitudinal', 'intensity-word', 'modifier', 'intensity-word', '(possibly repeated)'],
             ['logjybangygirzu', 'lojbangygirzu', 'logjybangygirz', 'logjybangygir', 'lojbangirzu']]
LINE = (NBSP * 4).join(['Affirmations' + NBSP + '(positive)', 'Negations' + NBSP + '(negative)',
                        'Excellent', 'Good', 'Fair', 'Poor', 'Awful'])

CASES = {
    # A long line of a program listing: the PEG grammar listing of the
    # first releases reached 9,232 px.
    'pre': added('<pre class="programlisting"># ___ MORPHOLOGY ___\n\n%s\n</pre>' % PEG, 'div'),
    # A literallayout line, spaced with no-break spaces.
    'literallayout': '<div class="literallayout"><p>%s<br />%s</p></div>' % (LINE, LINE),
    # Standalone simplelists, unmarked and inside a deleted block.
    'simplelist': '<p>The forms are:</p>' + simplelist(LIST_ROWS),
    'simplelist-deleted': deleted(simplelist(LIST_ROWS), 'div'),
    # A Lojban phrase in prose, which older releases keep on one line.
    'foreignphrase': '<p>Consider %s, where the quantifier comes first.</p>' % lojban(
        "su'o da poi klama lo zarci ku'o naku cadzu lo foldi gi'e citka lo plise"),
    # Changes inside a Lojban phrase in prose.
    'foreignphrase-changes': '<p>So %s.</p>' % lojban(
        'la ' + deleted(phrase('drezdn')) + added(phrase('.drezdn.')) + " bi'i la "
        + deleted(phrase('frankfurt')) + added(phrase('.frankfurt.')) + " .e la "
        + deleted(phrase('djordj')) + added(phrase('.djordj.'))),
    # A run of adjacent changes with no space, in a heading.
    'heading': '<div class="titlepage"><div><div><h2 class="title">%s</h2></div></div></div>' % (
        deleted(phrase('Morphologicalism')) + added(phrase('orthographies'))
        + deleted(phrase('Abstraction')) + added(phrase('Bibliography'))),
}


def page():
    toc = ('<div class="toc"><p><strong>Table of Contents</strong></p><dl class="toc">'
           '<dt><span class="chapter"><a href="#c1">1. Wide content</a></span></dt></dl></div>')
    body = ''.join('<div class="section" id="case-%s"><h3 class="title">%s</h3>%s</div>'
                   % (name, name, html) for name, html in CASES.items())
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            '<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en"><head>'
            '<meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />'
            '<title>Comparison</title><link rel="stylesheet" type="text/css" href="final.css" />'
            '<meta name="viewport" content="width=device-width, initial-scale=1" /></head>'
            '<body><div class="book">' + toc + '<div class="chapter"><h2 class="title" id="c1">'
            'Chapter 1. Wide content</h2>' + body + '</div></div></body></html>\n')


def main():
    out = Path(sys.argv[1])
    for css in sorted((here / 'fixtures' / 'release-css').glob('*.css')):
        folder = out / css.stem
        folder.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(css, folder / 'final.css')
        (folder / 'index.html').write_text(page(), encoding='utf-8')
        subprocess.run([sys.executable, str(SCRIPT), 'finish', str(folder / 'index.html'),
                        str(folder), '--old-label', 'the previous release',
                        '--new-label', css.stem], check=True)
        for name in ('difference.html', 'difference_prefixed.html'):
            print(folder / name)


main()
