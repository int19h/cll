#!/usr/bin/env python3
"""Prepare CSS in the EPUB staging directory for Google Play Books."""

from pathlib import Path
import subprocess
import sys
from xml.dom import Node, minidom
from xml.parsers.expat import ExpatError

import tinycss2

CHINESE_SELECTORS = 'p[lang="zh"], em[lang="zh"], span[lang="zh"]'

READIUM = ':root[data-readiumcss="yes"]'
READIUM_POPUP = 'dialog#r2-popup-dialog .r2-footnote-container'
CALIBRE_POPUP = 'body.calibre-footnote-container'
NOTE_ACCENTS = ':is(.epub-word-note-type, .epub-word-note-value)'
UNMODIFIED_COLORS = ':not([style*="--USER__backgroundColor"], [style*="--USER__textColor"])'
POPUPS = (f':is({READIUM} {READIUM_POPUP}, '
          f':root[style*="--calibre-viewer-background-color:"] {CALIBRE_POPUP})')
READER_SELECTORS = {
    # Thorium: invert the dark ink against Readium's standard night palettes.
    (f'{READIUM}[style*="--USER__appearance: readium-night-on;"]'
     ':not([style*="--USER__backgroundColor"]):is( '
     '[style*="--RS__backgroundColor: #121212;"], '
     '[style*="--RS__backgroundColor: #000000;"], '
     '[style*="--RS__backgroundColor: #181842;"] ) img.epub-ink-diagram'),
    # Set separate accent colors for the two note labels in reader popups.
    f'{POPUPS} .epub-word-note-type',
    f'{POPUPS} .epub-word-note-value',
    # Thorium: use the matching accent colors on the stock light and dark pages.
    (f'{READIUM}{UNMODIFIED_COLORS}:is( '
     '[style*="--USER__appearance: readium-default-on;"]'
     ':not([style*="--RS__backgroundColor"], [style*="--RS__textColor"]), '
     '[style*="--USER__appearance: readium-sepia-on;"]'
     '[style*="--RS__backgroundColor: #faf4e8;"][style*="--RS__textColor: black;"] '
     f') {READIUM_POPUP} {NOTE_ACCENTS}'),
    (f'{READIUM}{UNMODIFIED_COLORS}:is( '
     '[style*="--USER__appearance: readium-night-on;"]'
     '[style*="--RS__backgroundColor: #121212;"][style*="--RS__textColor: #fff;"] '
     f') {READIUM_POPUP} {NOTE_ACCENTS}'),
    # Calibre: the parent supplies these stock palettes to the footnote iframe.
    (':root:is( '
     '[style*="--calibre-viewer-background-color: #ffffff;"]'
     '[style*="--calibre-viewer-foreground-color: #000000;"], '
     '[style*="--calibre-viewer-background-color: #F6F3E9;"]'
     '[style*="--calibre-viewer-foreground-color: #39322B;"] '
     f') {CALIBRE_POPUP} {NOTE_ACCENTS}'),
    (':root:is( '
     '[style*="--calibre-viewer-background-color: #000000;"]'
     '[style*="--calibre-viewer-foreground-color: #ffffff;"], '
     '[style*="--calibre-viewer-background-color: #39322B;"]'
     '[style*="--calibre-viewer-foreground-color: #F6F3E9;"] '
     f') {CALIBRE_POPUP} {NOTE_ACCENTS}'),
}


def children(token):
    if token.type == 'function':
        return token.arguments
    if token.type in ('[] block', '() block', '{} block'):
        return token.content
    return ()


def components(tokens):
    for token in tokens:
        yield token
        yield from components(children(token))


def comment_edits(tokens):
    previous = None
    comments = []
    for token in tokens:
        if token.type == 'comment':
            comments.append(token)
            continue
        if comments:
            # Keep two tokens separate when deleting the comment would join them.
            separated = previous is not None and tinycss2.serialize([previous, token]) != (
                previous.serialize() + token.serialize())
            for index, comment in enumerate(comments):
                yield comment, ' ' if separated and index == 0 else ''
            comments.clear()
        yield from comment_edits(children(token))
        previous = token
    for comment in comments:
        yield comment, ''


def offsets(css):
    starts = [0]
    starts.extend(index + 1 for index, char in enumerate(css) if char == '\n')
    return lambda token: starts[token.source_line - 1] + token.source_column - 1


def apply_edits(css, edits):
    for start, end, replacement in sorted(edits, reverse=True):
        css = css[:start] + replacement + css[end:]
    return css


def strip_comments(css):
    # CSS token positions use normalized line endings.
    css = css.replace('\r\n', '\n').replace('\r', '\n').replace('\f', '\n')
    position = offsets(css)
    edits = []
    for token, replacement in comment_edits(tinycss2.parse_component_value_list(css)):
        start = position(token)
        end = css.find('*/', start + 2)
        edits.append((start, len(css) if end == -1 else end + 2, replacement))
    return apply_edits(css, edits)


def edit_css(css, *, chinese_font=False):
    css = strip_comments(css)
    if not chinese_font:
        return css
    # Read selector offsets from the CSS after the comment edits.
    position = offsets(css)
    edits = []
    for rule in tinycss2.parse_stylesheet(css, skip_whitespace=True):
        if rule.type != 'qualified-rule' or selector_text(rule.prelude) != CHINESE_SELECTORS:
            continue
        for token in rule.prelude:
            if token.type == '[] block':
                start = position(token)
                edits.append((start, css.index(']', start) + 1, '.lang-zh'))
    return apply_edits(css, edits)

def selector_text(tokens):
    return ' '.join(tinycss2.serialize(tokens).split())


def selectors(rules):
    for rule in rules:
        if rule.type == 'qualified-rule' or (
            rule.type == 'at-rule' and rule.lower_at_keyword in ('scope', 'nest')
        ):
            yield rule.prelude
        if rule.type == 'at-rule':
            for token in components(rule.prelude):
                if token.type == 'function' and token.lower_name == 'selector':
                    yield token.arguments
        if rule.type in ('at-rule', 'qualified-rule') and rule.content is not None:
            yield from selectors(tinycss2.parse_blocks_contents(rule.content))


def check_css(css, location, *, inline=False):
    tokens = tinycss2.parse_component_value_list(css)
    if any(token.type == 'comment' for token in components(tokens)):
        raise ValueError(f'{location}: CSS comment')
    if inline:
        return
    for selector in selectors(tinycss2.parse_stylesheet(tokens)):
        if any(token.type == '[] block' for token in components(selector)):
            text = selector_text(selector)
            if text not in READER_SELECTORS:
                raise ValueError(f'{location}: unsupported attribute selector: {text}')


def edit_document(path):
    document = minidom.parseString(path.read_bytes())
    changed = False
    for node in document.getElementsByTagName('*'):
        lang = (node.getAttribute('lang') or
                node.getAttributeNS('http://www.w3.org/XML/1998/namespace', 'lang')).lower()
        if lang == 'zh' and node.localName in ('p', 'em', 'span'):
            classes = node.getAttribute('class').split()
            if 'lang-zh' not in classes:
                node.setAttribute('class', ' '.join([*classes, 'lang-zh']))
                changed = True
        if node.localName == 'style':
            parts = [child for child in node.childNodes
                     if child.nodeType in (Node.TEXT_NODE, Node.CDATA_SECTION_NODE)]
            css = ''.join(part.data for part in parts)
            edited = edit_css(css)
            check_css(edited, f'{path}: <style>')
            if edited != css:
                for part in parts:
                    node.removeChild(part)
                node.appendChild(document.createTextNode(edited))
                changed = True
        if node.hasAttribute('style'):
            css = node.getAttribute('style')
            edited = edit_css(css)
            check_css(edited, f'{path}: style attribute', inline=True)
            if edited != css:
                node.setAttribute('style', edited)
                changed = True
    if changed:
        markup = document.toxml(encoding='utf-8')
        if path.suffix in ('.html', '.xhtml'):
            # Keep the EPUB contract for empty HTML elements and the preamble.
            util = Path(__file__).resolve().with_name('util.rb')
            markup = subprocess.run(
                ['ruby', '-r', 'nokogiri', '-r', str(util), '-e',
                 'doc = Nokogiri::XML(STDIN.read) { |config| config.strict.nonet }; '
                 'print serialize_page(doc, mode: :epub)'],
                input=markup, stdout=subprocess.PIPE, check=True,
            ).stdout
        path.write_bytes(markup)


def prepare(package):
    for path in sorted(package.rglob('*')):
        if path.suffix == '.css':
            css = path.read_text(encoding='utf-8')
            edited = edit_css(css, chinese_font=path.parent == package and path.name == 'final.css')
            check_css(edited, path)
            if edited != css:
                path.write_text(edited, encoding='utf-8')
        elif path.suffix in ('.html', '.xhtml', '.svg'):
            edit_document(path)


if __name__ == '__main__':
    try:
        prepare(Path(sys.argv[1]))
    except (OSError, ValueError, ExpatError, subprocess.CalledProcessError) as error:
        sys.exit(f'EPUB CSS: {error}')
