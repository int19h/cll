#!/usr/bin/env python3
"""Checks of the built interlinear examples that wrap (issue #443).

    check-interlinear-reflow.py markup BUILD [BASE]
    check-interlinear-reflow.py css FINAL_CSS online|epub
    check-interlinear-reflow.py self-test

markup reads BUILD/xhtml_no_chunks, BUILD/xhtml_section_chunks and BUILD/epub
(the folders that exist). It fails if an interlinear table has a style
attribute, if a table with word rows has no layout (left plain), or if a
layout class of the HTML has no rule in the stylesheet of its folder. With
BASE, a build of the base revision, it also compares the ePub tables with the
base tables (the same rows and cells, apart from the classes, the cell
wrapper and the forced breaks), and the IDs and link targets of every page.

css checks the guard of the layout rules in a built stylesheet. self-test
breaks a correct stylesheet in each guarded way and makes sure that the css
check rejects each one.
"""

import copy
import re
import sys
from pathlib import Path
from xml.etree import ElementTree

import tinycss2

XHTML = '{http://www.w3.org/1999/xhtml}'
WORD_ROWS = {'jbo', 'gloss'}
LAYOUT_CLASS = re.compile(r'\A(rf|rfw|rfe|rfo|rfs|s|w|o|x|c|m\d+|w\d+|n\d+|[de]\d+-\d+|[ghk]\d+-\d+)\Z')
SIZE_CLASS = re.compile(r'\.[ghk]\d+-\d+')
VIEWPORT = re.compile(r'\d(vh|vw|vmin|vmax|[dsl]v[hw]|vi|vb)\b')
NEUTRAL = {
    # Properties that act only on a flex container or a flex item.
    'flex-wrap': None, 'flex-grow': None, 'flex-shrink': None, 'flex': None,
    'align-content': None, 'align-items': None, 'z-index': None,
    'overflow-x': {'auto'}, 'overflow-y': {'hidden'}, 'overflow': {'clip visible', 'visible visible'},
    'text-align': {'left'}, 'box-sizing': {'border-box'},
    'border-left-style': {'dotted'}, 'border-right-style': {'dotted'},
    'border-left-color': None, 'border-right-color': None,
    'overflow-wrap': {'break-word'},
    # The row is normal, and the text repeats the italic or the bold of the row.
    'font-style': {'normal', 'italic'}, 'font-weight': {'normal', 'bold'},
    'break-inside': {'avoid'}, 'page-break-inside': {'avoid'},
    # Only on .math-keep in a cell. It came to every engine years after
    # flexbox (Chrome 130, Firefox 124, Safari 17.4).
    'text-wrap-mode': {'wrap'},
}
ALLOWED_FEATURES = {'orientation', 'max-device-width'}


def classes(element):
    return element.get('class', '').split()


def local(element):
    return element.tag.rsplit('}', 1)[-1]


def interlinear_tables(root):
    for table in root.iter(XHTML + 'table'):
        if {'interlinear-gloss', 'interlinear-gloss-itemized'} & set(classes(table)):
            yield table


def table_rows(table):
    rows = [child for child in table if local(child) == 'tr']
    for child in table:
        if local(child) == 'tbody':
            rows.extend(grand for grand in child if local(grand) == 'tr')
    return rows


def word_rows(table):
    return [row for row in table_rows(table) if WORD_ROWS & set(classes(row))]


def pages(folder):
    for path in sorted(folder.rglob('*.html')) + sorted(folder.rglob('*.xhtml')):
        if 'assets' in path.relative_to(folder).parts:
            continue
        text = path.read_text(encoding='utf-8')
        if '<html xmlns=' not in text:
            continue
        yield path, ElementTree.fromstring(text)


# The CSS side.

def rule_list(css):
    return tinycss2.parse_stylesheet(css, skip_whitespace=True, skip_comments=True)


def declarations(rule):
    return [d for d in tinycss2.parse_blocks_contents(rule.content, skip_whitespace=True, skip_comments=True)
            if d.type == 'declaration']


def text(tokens):
    return ' '.join(tinycss2.serialize(tokens).split())


def selector_classes(css):
    names = set()

    def walk(rules):
        for rule in rules:
            if rule.type == 'qualified-rule':
                names.update(re.findall(r'\.([A-Za-z][\w-]*)', tinycss2.serialize(rule.prelude)))
            elif rule.type == 'at-rule' and rule.content is not None:
                walk(tinycss2.parse_blocks_contents(rule.content, skip_whitespace=True, skip_comments=True))
    walk(rule_list(css))
    return names


def is_layout_selector(selector):
    return bool(re.search(r'\.rfw?\b', selector))


def layout_blocks(parsed):
    """The top-level at-rules that hold layout rules, with their rules and
    the preludes of the media queries inside them."""
    blocks = []
    for rule in parsed:
        if rule.type != 'at-rule' or rule.content is None:
            continue
        inner = tinycss2.parse_blocks_contents(rule.content, skip_whitespace=True, skip_comments=True)
        flat = []
        queries = []
        stack = list(inner)
        while stack:
            item = stack.pop(0)
            if item.type == 'qualified-rule':
                flat.append(item)
            elif item.type == 'at-rule' and item.content is not None:
                if item.lower_at_keyword == 'media':
                    queries.append(text(item.prelude))
                stack.extend(tinycss2.parse_blocks_contents(
                    item.content, skip_whitespace=True, skip_comments=True))
        if any(is_layout_selector(text(item.prelude)) for item in flat):
            blocks.append((rule, inner, flat, queries))
    return blocks


def media_features(prelude):
    return set(re.findall(r'\(\s*([a-z-]+)\s*:', prelude))


def check_css(css, edition):
    """Return the guard faults of a built stylesheet."""
    faults = []
    parsed = rule_list(css)
    blocks = layout_blocks(parsed)
    if not blocks:
        return ['no layout rules']
    first_rule, first_inner, first_rules, _ = blocks[0]
    prelude = text(first_rule.prelude)
    if first_rule.lower_at_keyword != 'media' or prelude != 'screen':
        faults.append(f'the first block is @{first_rule.lower_at_keyword} {prelude}, not @media screen')
    if not any(text(r.prelude) in ('table.rf', 'table.rf.rf') and any(d.lower_name == 'display' for d in declarations(r))
               for r in first_rules):
        faults.append('the first block does not hold the table rule')
    for item in first_inner:
        if item.type == 'at-rule':
            faults.append(f'the first block holds @{item.lower_at_keyword}')
    first_selectors = {}
    for rule in first_rules:
        selector = text(rule.prelude)
        if '[' in selector:
            faults.append(f'attribute selector in the first block: {selector}')
        first_selectors[SIZE_CLASS.sub('.SIZE', selector)] = rule
        for decl in declarations(rule):
            value = text(decl.value)
            name = decl.lower_name
            if name == 'display':
                # flow-root keeps the formatting context of a box that is no
                # scroll box any more. Only the boxes of the ePub around a
                # wrapper may have it.
                box = edition == 'epub' and selector in ('div.rfe.rfe', 'div.rfo.rfo')
                if value not in ('flex', 'contents') and not (value == 'flow-root' and box):
                    faults.append(f'{selector}: display: {value}')
                continue
            if 'flex' in name or 'flex' in value or 'calc(' in value or 'clamp(' in value:
                continue
            allowed = NEUTRAL.get(name, False)
            if allowed is False or (allowed is not None and value not in allowed):
                faults.append(f'{selector}: unguarded declaration {name}: {value}')
    later = blocks[1:]
    for rule, _, rules, _ in later:
        keyword = rule.lower_at_keyword
        prelude = text(rule.prelude)
        if keyword == 'media' and prelude == 'amzn-kf8':
            continue
        if keyword == 'supports':
            continue
        if keyword != 'media':
            faults.append(f'layout rules inside @{keyword} {prelude}')
            continue
        for item in rules:
            selector = text(item.prelude)
            if SIZE_CLASS.sub('.SIZE', selector) not in first_selectors:
                faults.append(f'{prelude}: {selector} has no counterpart in the first block')
            for decl in declarations(item):
                if 'clamp(' not in text(decl.value):
                    faults.append(f'{prelude}: {selector}: {decl.lower_name} without clamp()')
    # Media features and viewport units of every layout rule.
    for rule, _, rules, queries in blocks:
        if rule.lower_at_keyword == 'media':
            queries = queries + [text(rule.prelude)]
        for query in queries:
            bad = media_features(query) - ALLOWED_FEATURES
            if bad:
                faults.append(f'@media {query}: feature {", ".join(sorted(bad))}')
        for item in rules:
            for decl in declarations(item):
                if VIEWPORT.search(text(decl.value)):
                    faults.append(f'{text(item.prelude)}: viewport unit in {decl.lower_name}')
    # Rules outside the layout blocks that touch an interlinear table.
    layout_ids = {id(rule) for rule, _, _, _ in blocks}
    for rule, where in all_rules(parsed, layout_ids):
        selector = text(rule.prelude)
        if not touches_interlinear(selector):
            continue
        for decl in declarations(rule):
            if decl.lower_name in ('display', 'position', 'float', 'white-space'):
                faults.append(f'outside the layout blocks{where}: {selector}: {decl.lower_name}')
    # The rules of the boxes around a wrapper. master.css makes div.example,
    # div.informaltable and div.table scroll boxes, which Chromium and
    # Firefox do not split across pages. The ePub clips the box of an
    # example (rfe) and shows what the box of an outer table (rfo) does not
    # hold. Both editions keep the least width of a table with the layout
    # out of the cell of an outer table. The Kindle block sets it all back.
    def has(rules, selector, name, value):
        return any(text(r.prelude) == selector and any(d.lower_name == name and text(d.value) == value
                                                       for d in declarations(r)) for r in rules)
    kindle_rules = [r for rule, _, rules, _ in later
                    if rule.lower_at_keyword == 'media' and text(rule.prelude) == 'amzn-kf8' for r in rules]
    required = [('div.rfo > table', 'width', 'calc(100%)'),
                ('div.rfo td div.rfw.rfw', 'width', 'calc(0px)'),
                ('div.rfo td div.rfw.rfw', 'min-width', 'calc(100%)')]
    if edition == 'epub':
        required += [('div.rfe.rfe', 'overflow', 'clip visible'), ('div.rfo.rfo', 'overflow', 'visible visible'),
                     ('div.rfe.rfe', 'display', 'flow-root'), ('div.rfo.rfo', 'display', 'flow-root')]
    for selector, name, value in required:
        if not has(first_rules, selector, name, value):
            faults.append(f'the first block lacks {selector} {{ {name}: {value} }}')
    if edition == 'epub':
        for selector, name, value in [('div.rfe.rfe.rfe', 'overflow-x', 'auto'), ('div.rfo.rfo.rfo', 'overflow-x', 'auto'),
                                      ('div.rfo.rfo.rfo > table', 'width', 'auto'),
                                      ('div.rfo.rfo.rfo td div.rfw.rfw.rfw', 'width', 'auto'),
                                      ('div.rfo.rfo.rfo td div.rfw.rfw.rfw', 'min-width', '0'),
                                      ('div.rfw.rfw.rfw', 'break-inside', 'avoid'),
                                      ('div.rfw.rfw.rfw', 'page-break-inside', 'avoid')]:
            if not has(kindle_rules, selector, name, value):
                faults.append(f'the Kindle block does not set {selector} {{ {name} }} back')
        # WebKit misplaces a table that fits on the page when the wrapper and
        # the table both avoid a break. The @supports block lets the wrapper
        # break, and only there: a reader without flexbox shows a plain table.
        supports_rules = [r for rule, _, rules, _ in later if rule.lower_at_keyword == 'supports' for r in rules]
        for name in ('break-inside', 'page-break-inside'):
            if not has(supports_rules, 'div.rfw.rfw', name, 'auto'):
                faults.append(f'the @supports block lacks div.rfw.rfw {{ {name}: auto }}')
    if edition == 'online' and any(re.search(r'\.rf[eo]\b', text(r.prelude)) and
                                   any(d.lower_name.startswith('overflow') for d in declarations(r)) for r in first_rules):
        faults.append('the online stylesheet changes the scroll boxes (div.rfe, div.rfo)')
    if edition == 'online':
        for rule, _, _, _ in later:
            if not (rule.lower_at_keyword == 'media' and text(rule.prelude) == 'screen'):
                faults.append(f'the online stylesheet has @{rule.lower_at_keyword} {text(rule.prelude)}')
    return faults


def all_rules(parsed, skip):
    def walk(rules, where):
        for rule in rules:
            if id(rule) in skip:
                continue
            if rule.type == 'qualified-rule':
                yield rule, where
            elif rule.type == 'at-rule' and rule.content is not None:
                yield from walk(tinycss2.parse_blocks_contents(rule.content, skip_whitespace=True, skip_comments=True),
                                f'{where} @{rule.lower_at_keyword} {text(rule.prelude)}')
    yield from walk(parsed, '')


def touches_interlinear(selector):
    for part in selector.split(','):
        part = part.strip()
        if re.search(r'interlinear|\.rfw?\b|\btr\.(jbo|gloss)\b|\.c\b', part):
            return True
        # A selector whose subject is a bare table element.
        last = re.split(r'[\s>+~]+', part)[-1]
        if re.fullmatch(r'(table|tbody|tr|td|th)(:[\w-]+(\([^)]*\))?)*', last):
            return True
    return False


# The markup side.

def strip_layout(element):
    """A canonical form of a table without the layout markup."""
    def canon(node):
        tag = local(node)
        names = [name for name in classes(node) if not LAYOUT_CLASS.match(name)]
        attrs = {k: v for k, v in node.attrib.items() if k != 'class'}
        if names:
            attrs['class'] = ' '.join(names)
        parts = [tag, sorted(attrs.items())]
        kids = []
        if node.text:
            kids.append(node.text)
        for child in node:
            if local(child) == 'br' and child.get('class') is None:
                kids.append(child.tail or '')
                continue
            if local(child) in ('span', 'div') and 'c' in classes(child):
                if child.text:
                    kids.append(child.text)
                for grand in child:
                    if local(grand) == 'br' and grand.get('class') is None:
                        kids.append(grand.tail or '')
                    else:
                        kids.append(canon(grand))
                        if grand.tail:
                            kids.append(grand.tail)
                if child.tail:
                    kids.append(child.tail)
                continue
            kids.append(canon(child))
            if child.tail:
                kids.append(child.tail)
        merged = []
        for kid in kids:
            if isinstance(kid, str):
                if merged and isinstance(merged[-1], str):
                    merged[-1] += kid
                else:
                    merged.append(kid)
            else:
                merged.append(kid)
        merged = [' '.join(k.split()) if isinstance(k, str) else k for k in merged]
        merged = [k for k in merged if k != '']
        parts.append(merged)
        return parts
    return canon(element)


def check_markup(build, base=None):
    faults = []
    counts = {}
    for name in ('xhtml_no_chunks', 'xhtml_section_chunks', 'epub'):
        folder = build / name
        if not folder.is_dir():
            continue
        css = (folder / 'final.css').read_text(encoding='utf-8')
        rules = selector_classes(css)
        tables = plain = 0
        for path, root in pages(folder):
            where = f'{name}/{path.relative_to(folder)}'
            parents = {child: parent for parent in root.iter() for child in parent}
            previous = None
            for table in interlinear_tables(root):
                before, previous = previous, table
                for node in table.iter():
                    # MathML keeps its own style attributes (mtd in an
                    # equation row), which the base has too.
                    if node.get('style') is not None and node.tag.startswith(XHTML):
                        faults.append(f'{where}: a style attribute in an interlinear table')
                if not word_rows(table):
                    continue
                if 'rf' not in classes(table):
                    plain += 1
                    faults.append(f'{where}: a table with word rows has no layout')
                    continue
                tables += 1
                # The boxes around the wrapper: rfe on a div.example (the ePub
                # only), rfo on a div.informaltable or div.table.
                node = parents.get(parents.get(table))
                while node is not None:
                    names = set(classes(node))
                    if local(node) == 'div' and 'example' in names and ('rfe' in names) != (name == 'epub'):
                        faults.append(f'{where}: an example around a table has the wrong class rfe')
                    if local(node) == 'div' and names & {'informaltable', 'table'} and 'rfo' not in names:
                        faults.append(f'{where}: an outer table box around a table has no class rfo')
                    node = parents.get(node)
                # Rows that lie over each other must pair word by word, so a
                # Lojban row never follows a gloss row in one table.
                kinds = [next(iter(WORD_ROWS & set(classes(row)))) for row in word_rows(table)]
                if any(a == 'gloss' and b == 'jbo' for a, b in zip(kinds, kinds[1:])):
                    faults.append(f'{where}: a table holds more than one printed line')
                if 'rfs' in classes(table):
                    # A split part starts a printed line: its first word row
                    # is a jbo row, and the table before it ends with a gloss
                    # row.
                    first = word_rows(table)[:1]
                    last = word_rows(before)[-1:] if before is not None else []
                    if not split_follows(table, parents):
                        faults.append(f'{where}: a split part does not follow the wrapper of an interlinear table')
                    elif not (first and 'jbo' in classes(first[0]) and last and 'gloss' in classes(last[0])):
                        faults.append(f'{where}: a split part does not start a printed line')
                nodes = [table] + table_rows(table) + [cell for row in word_rows(table) for cell in row]
                for node in nodes:
                    for cls in classes(node):
                        if re.match(r'\A(m\d+|w\d+|n\d+|[de]\d+-\d+|[ghk]\d+-\d+)\Z', cls) and cls not in rules:
                            faults.append(f'{where}: class {cls} has no rule')
        counts[name] = (tables, plain)
        print(f'{name}: {tables} tables with the layout, {plain} left plain')
    # The ePub does not join, so its pages keep the pairs of the source. The
    # online pages of the same name must have the same word columns.
    if (build / 'xhtml_section_chunks').is_dir() and (build / 'epub').is_dir():
        faults += compare_columns(build / 'xhtml_section_chunks', build / 'epub', 'xhtml_section_chunks against epub')
    if base is not None:
        faults += compare_epub(build / 'epub', base / 'epub')
        for name in ('xhtml_no_chunks', 'xhtml_section_chunks', 'epub'):
            if (build / name).is_dir() and (base / name).is_dir():
                faults += compare_targets(build / name, base / name, name)
                faults += compare_columns(build / name, base / name, name)
    return faults


def split_follows(table, parents):
    """A split part sits in a wrapper right after the wrapper of a table."""
    wrapper = parents.get(table)
    outer = parents.get(wrapper) if wrapper is not None else None
    if outer is None:
        return False
    siblings = list(outer)
    index = siblings.index(wrapper)
    return index > 0 and any(True for _ in interlinear_tables(siblings[index - 1]))


def rejoin(tables):
    """The tables with each split part (class rfs) put back into the table
    before it. Only a split may differ from the base."""
    out = []
    for table in tables:
        if 'rfs' in classes(table) and out:
            into = out[-1]
            body = next((child for child in into if local(child) == 'tbody'), into)
            for row in table_rows(table):
                body.append(copy.deepcopy(row))
        else:
            out.append(copy.deepcopy(table))
    return out


def cell_text(cell):
    return ' '.join(''.join(cell.itertext()).split())


def page_columns(root):
    """The word columns of a page, in order: for each printed line of each
    interlinear table, for each cell position, the texts of its word rows.
    A row shorter than its line gives an empty text. A printed line is a run
    of jbo rows and the gloss rows after it."""
    out = []
    for table in interlinear_tables(root):
        lines = []
        for row in word_rows(table):
            kind = 'jbo' if 'jbo' in classes(row) else 'gloss'
            if not lines or (kind == 'jbo' and lines[-1][-1][0] == 'gloss'):
                lines.append([])
            lines[-1].append((kind, [cell_text(c) for c in row if local(c) in ('td', 'th')]))
        for line in lines:
            width = max(len(cells) for _, cells in line)
            for i in range(width):
                out.append(tuple(cells[i] if i < len(cells) else '' for _, cells in line))
    return out


def compare_columns(head, base, name):
    """Each output keeps the pairs of words and glosses of the base: the
    join, the split and the padding may change the tables, not the columns."""
    faults = []
    base_pages = {path.relative_to(base): root for path, root in pages(base)}
    compared = 0
    for path, root in pages(head):
        other = base_pages.get(path.relative_to(head))
        if other is None:
            continue
        new, old = page_columns(root), page_columns(other)
        compared += len(old)
        where = f'{name}: {path.relative_to(head)}'
        if len(new) != len(old):
            faults.append(f'{where}: {len(new)} word columns, the base has {len(old)}')
        # Each run of differing columns, by its first column.
        previous = False
        for at, (a, b) in enumerate(zip(new, old)):
            if a != b and not previous:
                faults.append(f'{where}: the word columns differ from the base at column {at + 1}: {a} for {b}')
            previous = a != b
    print(f'{name}: {compared} word columns compared')
    return faults


def compare_epub(head, base):
    faults = []
    head_pages = {path.relative_to(head): root for path, root in pages(head)}
    base_pages = {path.relative_to(base): root for path, root in pages(base)}
    if set(head_pages) != set(base_pages):
        faults.append(f'epub: the pages differ: {sorted(set(head_pages) ^ set(base_pages))[:5]}')
    compared = 0
    for name in sorted(set(head_pages) & set(base_pages)):
        new = [strip_layout(t) for t in rejoin(list(interlinear_tables(head_pages[name])))]
        old = [strip_layout(t) for t in interlinear_tables(base_pages[name])]
        if len(new) != len(old):
            faults.append(f'epub/{name}: {len(new)} interlinear tables, the base has {len(old)}')
            continue
        for index, (a, b) in enumerate(zip(new, old)):
            compared += 1
            if a != b:
                faults.append(f'epub/{name}: table {index + 1} differs from the base')
    print(f'epub: {compared} interlinear tables compared with the base')
    return faults


def compare_targets(head, base, name):
    def collect(folder):
        ids, hrefs = set(), set()
        for path, root in pages(folder):
            page = path.relative_to(folder).as_posix()
            for node in root.iter():
                if node.get('id'):
                    ids.add((page, node.get('id')))
                href = node.get('href')
                if href and '#' in href and not href.startswith(('http:', 'https:')):
                    hrefs.add((page, href))
        return ids, hrefs
    new_ids, new_hrefs = collect(head)
    old_ids, old_hrefs = collect(base)
    faults = []
    if new_ids != old_ids:
        faults.append(f'{name}: IDs differ: {len(old_ids - new_ids)} lost, {len(new_ids - old_ids)} new, '
                      f'for example {sorted(old_ids ^ new_ids)[:3]}')
    if new_hrefs != old_hrefs:
        faults.append(f'{name}: link targets differ: {sorted(old_hrefs ^ new_hrefs)[:3]}')
    print(f'{name}: {len(new_ids)} IDs and {len(new_hrefs)} link targets compared with the base')
    return faults


# Self-test of the css check.

MUTATIONS = [
    ('first block not @media screen', lambda c: c.replace('@media screen {\n  div.rfw.rfw', '@media all {\n  div.rfw.rfw', 1)),
    ('at-rule in the first block', lambda c: c.replace('  table.rf > tbody', '  @supports (display: flex) { table.rf { gap: 0; } }\n  table.rf > tbody', 1)),
    ('attribute selector', lambda c: c.replace('  table.rf > tbody', '  table.rf[class] { padding-left: calc(1px); }\n  table.rf > tbody', 1)),
    ('display block', lambda c: c.replace('table.rf > tbody { display: contents; }', 'table.rf > tbody { display: block; }', 1)),
    ('unguarded length', lambda c: c.replace('table.rf tr.x { display: flex;', 'table.rf tr.x { width: 100%; display: flex;', 1)),
    ('unguarded padding', lambda c: re.sub(r'(table\.rf td\.w\d+ \{ flex-basis: calc\([^)]*\);)', r'\1 padding-left: 2px;', c, count=1)),
    ('position outside', lambda c: c + '\ntable.interlinear-gloss tr { position: relative; }\n'),
    ('white-space outside', lambda c: c + '\n@media screen { table.interlinear-gloss td { white-space: nowrap; } }\n'),
    ('later block without clamp', lambda c: re.sub(r'(@media screen and \(orientation: portrait\) and \(max-device-width: 500px\) \{\n  [^\n]*?)\{ ',
                                                     r'\1{ margin-top: calc(1px); ', c, count=1)),
    ('later block without counterpart', lambda c: c.replace('@media screen and (orientation: portrait) {\n',
                                                            '@media screen and (orientation: portrait) {\n  table.rf.h2-100 tr.q { margin-left: clamp(0px, 1px, 2px); }\n', 1)),
    ('viewport unit', lambda c: re.sub(r'(table\.rf\.k\d+-\d+ tr\.o \{ margin-left: clamp\()-100%', r'\1-100vh', c, count=1)),
    ('no example scroll box rule', lambda c: c.replace('div.rfe.rfe { overflow: clip visible; display: flow-root; }', '', 1)),
    ('no flow-root on the example box', lambda c: c.replace('div.rfe.rfe { overflow: clip visible; display: flow-root; }', 'div.rfe.rfe { overflow: clip visible; }', 1)),
    ('no flow-root on the outer box', lambda c: c.replace('div.rfo.rfo { overflow: visible visible; display: flow-root; }', 'div.rfo.rfo { overflow: visible visible; }', 1)),
    ('flow-root on another element', lambda c: c.replace('table.rf > tbody { display: contents; }', 'table.rf > tbody { display: contents; }\n  div.example-contents { display: flow-root; }', 1)),
    ('wrapper rule in the first block', lambda c: c.replace('div.rfo > table { width: calc(100%); }', 'div.rfo > table { width: calc(100%); }\n  div.rfw.rfw.rfw.rfw { break-inside: auto; page-break-inside: auto; }', 1)),
    ('no wrapper rule in @supports', lambda c: c.replace('    div.rfw.rfw { break-inside: auto; page-break-inside: auto; }\n', '', 1)),
    ('no Kindle wrapper break reset', lambda c: c.replace(' break-inside: avoid; page-break-inside: avoid; }\n  div.rfe.rfe.rfe', ' }\n  div.rfe.rfe.rfe', 1)),
    ('no Kindle example reset', lambda c: c.replace('div.rfe.rfe.rfe { overflow: visible; overflow-x: auto; }', '', 1)),
    ('no outer table width', lambda c: c.replace('div.rfo > table { width: calc(100%); }', '', 1)),
    ('no wrapper width in a cell', lambda c: c.replace('div.rfo td div.rfw.rfw { width: calc(0px); min-width: calc(100%); }', '', 1)),
    ('one-value overflow on another rule', lambda c: c.replace('div.rfo > table { width: calc(100%); }', 'div.rfo > table { width: calc(100%); overflow: visible; }', 1)),
    ('outer box visible in one value', lambda c: c.replace('div.rfo.rfo { overflow: visible visible; display: flow-root; }', 'div.rfo.rfo { overflow: visible; display: flow-root; }', 1)),
    ('outer box clipped', lambda c: c.replace('div.rfo.rfo { overflow: visible visible; display: flow-root; }', 'div.rfo.rfo { overflow: clip visible; display: flow-root; }', 1)),
    ('no Kindle wrapper reset', lambda c: c.replace('div.rfo.rfo.rfo td div.rfw.rfw.rfw { width: auto; min-width: 0; }', '', 1)),
    ('height feature', lambda c: c.replace('@media screen and (orientation: portrait) {', '@media screen and (min-height: 600px) {', 1)),
]


def self_test(css):
    failures = []
    if check_css(css, 'epub'):
        failures.append(f'the correct stylesheet fails: {check_css(css, "epub")[:3]}')
    for name, mutate in MUTATIONS:
        broken = mutate(css)
        if broken == css:
            failures.append(f'{name}: the mutation did not apply')
        elif not check_css(broken, 'epub'):
            failures.append(f'{name}: the check accepts the broken stylesheet')
        else:
            print(f'rejects: {name}')
    return failures


def sample_stylesheet():
    """The ePub rules for a small page, from the real generator."""
    import subprocess
    root = Path(__file__).resolve().parent
    script = r'''
      require_relative 'interlinear_reflow_css'
      doc = Nokogiri::XML(%q{<html xmlns="http://www.w3.org/1999/xhtml"><body><div class="example" id="e"><div class="example-contents">
        <div class="informaltable"><table class="interlinear-gloss"><tr class="jbo"><td>mi</td><td>le</td><td>gerku</td></tr>
        <tr class="gloss"><td>I</td><td>one-or-more-specific-things-each-of-which-I-describe-as</td><td>dog.</td></tr>
        <tr class="informalequation"><td colspan="3">x</td></tr></table></div></div></div></body></html>})
      InterlinearReflow.transform!(doc, :epub)
      usage = InterlinearReflow::Usage.new
      usage.add_document(doc, 'sample')
      print "table td { border-left: 1px dotted grey; }\n" + InterlinearReflow.stylesheet(usage, :epub)
    '''
    return subprocess.run(['ruby', '-I', str(root), '-e', script], cwd=root, check=True,
                          capture_output=True, text=True).stdout


def main(argv):
    if len(argv) >= 2 and argv[0] == 'markup':
        faults = check_markup(Path(argv[1]), Path(argv[2]) if len(argv) > 2 else None)
    elif len(argv) == 3 and argv[0] == 'css':
        faults = check_css(Path(argv[1]).read_text(encoding='utf-8'), argv[2])
    elif argv == ['self-test']:
        faults = self_test(sample_stylesheet())
    else:
        print(__doc__, file=sys.stderr)
        return 2
    for fault in faults[:50]:
        print(f'FAIL: {fault}')
    if len(faults) > 50:
        print(f'... and {len(faults) - 50} more')
    print('OK' if not faults else f'{len(faults)} faults')
    return 1 if faults else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
