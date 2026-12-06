#!/usr/bin/env python3
"""Check the MathML shape in built HTML files, directories, and EPUB archives."""

import argparse
from collections import Counter
import json
from pathlib import Path
import xml.etree.ElementTree as ET
from zipfile import ZipFile

EPUB_TYPE = '{http://www.idpf.org/2007/ops}type'
XHTML_BODY = '{http://www.w3.org/1999/xhtml}body'
MATHML = '{http://www.w3.org/1998/Math/MathML}'
MATH = MATHML + 'math'
INVISIBLE_OPERATORS = set('\u2061\u2062\u2063\u2064')
PAGE_EXTENSIONS = {'.html', '.xhtml'}
INLINE = set('a abbr b bdi bdo cite code del em i ins kbd q s samp small span strong sub sup time u var'.split())
XML_WHITESPACE = " \t\r\n"
CARD_FILE = 'assets/scripts/words-data.js'
MATH_TOKENS = {MATHML + name for name in ('mi', 'mn', 'mo', 'ms', 'mtext')}
MATH_LAYOUT = {MATHML + name for name in ('math', 'mrow', 'mtable', 'mtr', 'mtd', 'mpadded', 'mspace')}


def cards(path):
    data = path.read_text(encoding='utf-8').strip()
    prefix = 'window.CLL_WORDS = '
    if not data.startswith(prefix) or not data.endswith(';'):
        raise ValueError('expected the generated word card table')
    table = json.loads(data[len(prefix):-1])
    if not isinstance(table, dict):
        raise ValueError('expected an object keyed by glossary ID')
    for key, card in table.items():
        for field in ('definition', 'notes'):
            if field in card:
                yield 'cards', f'{CARD_FILE}:{key}:{field}', f'<card>{card[field]}</card>'


def documents(path):
    if path.is_dir():
        for page in sorted(path.rglob('*')):
            if page.is_file() and page.suffix in PAGE_EXTENSIONS:
                yield 'pages', str(page.relative_to(path)), page.read_bytes()
        card_file = path / CARD_FILE
        if card_file.is_file():
            try:
                yield from cards(card_file)
            except (ValueError, TypeError) as error:
                raise SystemExit(f'{card_file}: {error}') from error
    elif path.suffix in {'.epub', '.zip'}:
        with ZipFile(path) as archive:
            for member in sorted(archive.namelist()):
                member_path = Path(member)
                if member_path.suffix in PAGE_EXTENSIONS:
                    yield 'pages', member, archive.read(member)
    else:
        yield 'pages', path.name, path.read_bytes()


def classes(node):
    return node.get('class', '').split() if node is not None else ()


def inline_math(node):
    return node.tag == MATH and node.get('display') != 'block'


def display_container(node, parents):
    while node is not None:
        if 'informalequation' in classes(node):
            return node
        node = parents.get(node)
    return None


def display_signature(math):
    """Ignore line layout while preserving tokens and structured operands."""

    def visit(node):
        if node.tag in MATH_TOKENS:
            value = ''.join(node.itertext()).strip()
            if node.tag == MATHML + 'mo' and value == ', then':
                return [(node.tag, ','), (node.tag, 'then')]
            return [(node.tag, value)]
        operands = [visit(child) for child in node if isinstance(child.tag, str)]
        display_style = node.tag == MATHML + 'mstyle' and node.attrib == {'displaystyle': 'true'}
        if node.tag in MATH_LAYOUT or display_style:
            return [part for operand in operands for part in operand]
        return [(node.tag, operands)]

    return visit(math)


def source_displays(path):
    displayed = {}
    for source, name, markup in documents(path):
        if source == 'pages':
            try:
                root = ET.fromstring(markup)
            except ET.ParseError as error:
                raise SystemExit(f'{path}:{name}: {error}') from error
            formulas = [display_signature(node) for node in root.iter(MATH) if not inline_math(node)]
            if formulas:
                displayed[name] = formulas
    return displayed


def flow(node, epub_displays, groups=()):
    """Yield text and atomic formulas in reading order, with their keep groups."""
    if not isinstance(node.tag, str):
        return
    if 'math-keep' in classes(node):
        groups += (node,)
    if node.tag == MATH:
        yield node if inline_math(node) and node not in epub_displays else None, groups
        return
    boundary = node.tag.rsplit('}', 1)[-1] not in INLINE
    if boundary:
        yield None, ()
    if node.text:
        yield node.text, groups
    for child in node:
        yield from flow(child, epub_displays, groups)
        if child.tail:
            yield child.tail, groups
    if boundary:
        yield None, ()


def detached_text(events, index, direction):
    """Follow the adjacent run across text nodes until a real separator."""
    edge = -1 if direction < 0 else 0
    math_groups = events[index][1]
    while 0 <= index + direction < len(events):
        index += direction
        text, groups = events[index]
        if not isinstance(text, str) or text[edge].isspace():
            return False
        if not any(group in groups for group in math_groups):
            return True
        if any(char.isspace() for char in text):
            return False
    return False


def invisible_operator_is_boxed(operator, parent):
    return (parent.tag == MATHML + 'mpadded' and parent.attrib == {'width': '0'} and list(parent) == [operator]
            and not (parent.text or '').strip(XML_WHITESPACE) and not (operator.tail or '').strip(XML_WHITESPACE)
            and operator.get('lspace') == '0' and operator.get('rspace') == '0')


def check(path, required, expected_displays=None):
    counts = Counter()
    sources = Counter()
    first = {}
    remaining = None if expected_displays is None else dict(expected_displays)
    for source, name, markup in documents(path):
        def problem(message):
            counts[message] += 1
            first.setdefault(message, name)

        try:
            root = ET.fromstring(markup, parser=ET.XMLParser(
                target=ET.TreeBuilder(insert_comments=True, insert_pis=True)))
        except ET.ParseError as error:
            raise SystemExit(f'{path}:{name}: {error}') from error
        epub_page = path.suffix == '.epub' or 'epub' in classes(root.find(XHTML_BODY))
        parents = {child: parent for parent in root.iter() for child in parent}
        epub_displays = set()
        display_containers = Counter()
        packed_displays = []
        if 'glossary' in required:
            for target in root.iter():
                if target.get('id', '').startswith('def-valsi-') and target.get(EPUB_TYPE) == 'footnote':
                    sources['glossary'] += sum(inline_math(node) for node in target.iter(MATH))
        for node in root.iter():
            if node.tag == MATH:
                counts['MathML'] += 1
                if sum(isinstance(child.tag, str) for child in node) > 1:
                    problem('MathML with multiple top-level children')
                box = 'math-nobreak' in classes(parents.get(node))
                equation = display_container(node, parents) if epub_page else None
                if epub_page and node.find(f'.//{MATHML}mfrac/{MATHML}mrow') is not None:
                    problem('EPUB MathML with an unboxed fraction row')
                if epub_page:
                    for operator in node.iter(MATHML + 'mo'):
                        token = ''.join(operator.itertext()).strip(XML_WHITESPACE)
                        if token in INVISIBLE_OPERATORS and not invisible_operator_is_boxed(operator, parents[operator]):
                            problem('EPUB MathML with an invisible operator outside its zero-width box')
                if epub_page and (not inline_math(node) or equation is not None):
                    epub_displays.add(node)
                    if remaining is not None:
                        packed_displays.append(display_signature(node))
                    if equation is not None:
                        display_containers[equation] += 1
                    if not box:
                        problem('EPUB block MathML without a math-nobreak box')
                    if node.get('display') not in (None, 'inline') or node.get('displaystyle') != 'true':
                        problem('EPUB block MathML without inline display-style layout')
                    if any((op.text or '').strip() == ', then'
                           for op in node.findall(f'{MATHML}mrow/{MATHML}mo')):
                        problem('EPUB block MathML with an unsplit if/then boundary')
                elif inline_math(node):
                    sources[source] += 1
                    if not box:
                        problem('inline MathML without a math-nobreak box')
            if 'math-nobreak' in classes(node):
                counts['math-nobreak'] += 1
                if (len(node) != 1 or node[0].tag != MATH or (node.text or '').strip(XML_WHITESPACE)
                        or (node[0].tail or '').strip(XML_WHITESPACE)):
                    problem('math-nobreak with content other than one math element')
        for amount in display_containers.values():
            if amount != 1:
                problem('EPUB display equation with multiple MathML objects')
        if remaining is not None and source == 'pages' and packed_displays != remaining.pop(name, []):
            problem('EPUB display equations do not match the source math objects and tokens')
        counts['EPUB display'] += len(epub_displays)
        events = list(flow(root, epub_displays))
        for i, (node, _) in enumerate(events):
            if isinstance(node, ET.Element):
                for direction in (-1, 1):
                    if detached_text(events, i, direction):
                        problem('attached text beside inline MathML without a shared math-keep group')
    print(f"{path}: {counts['MathML']} MathML expressions and {counts['math-nobreak']} math-only boxes"
          f" ({sources['pages']} page, {sources['cards']} card and {sources['glossary']} glossary pop-up inline formulas"
          f", {counts['EPUB display']} EPUB display equations)")
    for label, name in first.items():
        print(f'  {counts[label]} × {label} (first in {name})')
    missing = [source for source in required if not sources[source]]
    for source in missing:
        print(f'  no inline MathML in {source}')
    for name in remaining or ():
        print(f'  no EPUB page for source display equation: {name}')
    return not first and not missing and not remaining


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--expect-cards', action='store_true', help='require math in the HTML card table')
    cli.add_argument('--expect-glossary', action='store_true', help='require math in EPUB glossary pop-up targets')
    cli.add_argument('--epub-source', type=Path, help='compare EPUB display equations with the input XHTML directory')
    cli.add_argument('output', type=Path, nargs='+')
    args = cli.parse_args()
    required = ['pages']
    if args.expect_cards:
        required.append('cards')
    if args.expect_glossary:
        required.append('glossary')
    if args.epub_source is not None and not args.epub_source.is_dir():
        cli.error('--epub-source requires an XHTML directory')
    expected_displays = None if args.epub_source is None else source_displays(args.epub_source)
    raise SystemExit(0 if all([check(path, required, expected_displays) for path in args.output]) else 1)
