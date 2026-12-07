#!/usr/bin/env python3
"""Write comparison pages with the reading bar for the browser test.

Each page links the published screen stylesheet of one release, kept in
tests/fixtures/release-css, as a real comparison page does. Releases
1.3.2 to 1.3.7 pin the root font to 9pt, while the bar follows the
reader's text size.

Usage: diff-bar-fixtures.py OUTDIR
"""
import importlib.util
from pathlib import Path
import shutil
import sys

here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('docbook_diff', here.parent / 'scripts' / 'docbook-diff.py')
docbook_diff = importlib.util.module_from_spec(spec)
spec.loader.exec_module(docbook_diff)

CHAPTERS, SECTIONS = 14, 9
TEXT = ('The quick brown fox jumps over the lazy dog, and the reader follows '
        'it through another paragraph of plain text. ') * 6


def page():
    toc, body = [], []
    for c in range(1, CHAPTERS + 1):
        toc.append(f'<dt><span class="chapter"><a href="#chapter-{c}">{c}. Chapter number {c}</a></span></dt><dd><dl>')
        body.append(f'<div class="chapter"><h2 class="title" id="chapter-{c}">Chapter {c}. Chapter number {c}</h2>')
        for s in range(1, SECTIONS + 1):
            toc.append(f'<dt><span class="section"><a href="#section-{c}-{s}">{c}.{s}. Section {s} of chapter {c}</a></span></dt>')
            body.append(f'<div class="section"><h3 class="title" id="section-{c}-{s}">{c}.{s}. Section {s} of chapter {c}</h3>'
                        f'<p>{TEXT}</p><p>{TEXT}</p></div>')
        toc.append('</dl></dd>')
        body.append('</div>')
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            '<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en"><head>'
            '<meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />'
            '<title>Comparison</title><link rel="stylesheet" type="text/css" href="final.css" /></head>'
            '<body><div class="book"><div class="toc"><p><strong>Table of Contents</strong></p><dl class="toc">'
            + ''.join(toc) + '</dl></div>' + ''.join(body) + '</div></body></html>\n')


def main():
    out = Path(sys.argv[1])
    for css in sorted((here / 'fixtures' / 'release-css').glob('*.css')):
        folder = out / css.stem
        folder.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(css, folder / 'final.css')
        html = docbook_diff.reading_bar(page(), 'Changes from the previous release to ' + css.stem)
        (folder / 'difference.html').write_text(html, encoding='utf-8')
        print(folder / 'difference.html')


main()
