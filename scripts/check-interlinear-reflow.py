#!/usr/bin/env python3
"""Checks of the built interlinear examples that wrap (issue #443).

    check-interlinear-reflow.py markup BUILD [BASE]
    check-interlinear-reflow.py css FINAL_CSS online|epub
    check-interlinear-reflow.py self-test
    check-interlinear-reflow.py golden BUILD

The layout: each example is one or more boxes (class ix) of word rows (r)
of cells (k).
The online HTML uses div and span elements, and the ePub uses table, tr and
td elements. Each box, row and cell has the ARIA role table, row or cell.

markup reads BUILD/xhtml_no_chunks, BUILD/xhtml_section_chunks, BUILD/epub,
BUILD/epub-tables and BUILD/epub-ruby (the folders that exist). The ePub
folders have the same box markup: epub joins split examples as the online
HTML does, and epub-tables (the table ePub) keeps each printed line a box.
epub-ruby (the ruby ePub) joins each example that ruby can hold and turns
it into paragraphs of words with ruby (p.exr), each gloss in the ruby text
over its word, and keeps each other example as in epub-tables. It fails if none of them exists, if BASE lacks one of them, or if a
page does not parse. It fails if an XHTML element inside a
box has a style attribute (MathML elements keep theirs), if a table with
word rows has no layout (left plain), if a box does not have
the exact markup of its edition, or if a class of a box has no rule in the
stylesheet of its folder. The count classes must agree with the content:
the line count nN of a cell with its forced breaks (one line more than
breaks), the room classes of a row with the line counts of the rows, the
width wN with the other cells of its column, and the width group mN with
the widest column. The cell td.kr of an ePub box holds one no-break space
and no other class over two rows of one line each; otherwise it holds one
em space and the class ptN of its top padding. The stylesheet must hold
exactly one rule of each rule family member that a box needs (the width of
a column, the margins of the empty lines for each count and each pair of
width and count, the room of a row in each group of its box, the padding
of a td.kr in the Kindle block), and no member that no box needs. The
word columns of the section pages equal those of both ePub folders, and
the boxes of the section pages equal those of epub. With BASE, a build of
the base revision, it also compares the examples of epub-tables with the
base tables of epub-tables, or of epub if BASE has no epub-tables (the
same rows and cells, apart from the classes, the cell wrapper and the
forced breaks), the word columns of each output, and the IDs and links of
every page with their counts (a link as its destination and its text).
In epub-ruby, a box stays a box only for MathML in a word cell, more than
one Lojban row, no Lojban row, a row before the Lojban row, a row of full
width before a word row, or a ruby pair of more than 26 characters (a pair
cannot break, and Kindle cuts it at the page edge). An example in which an
online box has such a reason keeps the boxes of epub-tables for that
example, one for each printed line, and markup fails if they differ. Any
other example of epub-ruby must equal the online example: the same words in
order, each gloss (two gloss rows as "g1 / g2") over its word, and each row
of full width as a block div.exx after the ruby paragraph. markup fails on
an example with both ruby and boxes, on a ruby text without one no-break
space at each end, on rb, rtc, a ruby inside a ruby, MathML inside a ruby
or a br inside a ruby text (forms that Kindle turns into fixed pages or
drops), on a ruby text that is not the last child of its ruby, has no
lang="en" or does not hold exactly one span.g, on a ruby paragraph without
lang="jbo", and on a class without a rule.

css checks the guard of the layout rules in a built stylesheet. In the
ePub, outside the Kindle and KOReader blocks, which use plain lengths, each
width, height, margin and padding (with their min-, max- and side forms) of
a structure rule (a selector that names .ix or .kr) stands inside max(),
which Kindle does not apply, unless it is auto, none, inherit, initial or
unset. Each padding of such a rule also has !important. Each rule with
generated content stands directly in "@media not amzn-kf8", except the forced
break, which stands at the top level once. The rules of a column width
(wN), a row room (dI-A, eJ-B, nN), a width group (mN) and a size group
(gW-H, hW-H, kW-H) and the top padding of a td.kr (ptN, directly in the
Kindle block, with no padding on the sides) have the exact values that the generator writes for their
class names, also as members of a selector list. A rule of empty
lines (a selector that ends in .bN::after, with no content) must have a
single selector, and the exact margins and priority of its classes. Each
other layout rule in each block (a fixed rule) has the exact
declarations, in order and with their priority, of
interlinear-reflow-fixed-EDITION.css next to this script, and the fixed
rules stand in the order of that file. A layout rule that is neither fails
as a rule that the guard cannot classify. A selector list that mixes
numbered and other selectors also fails. The size groups stand in the
order g, h, k (ordinary screen, upright, upright phone). In any block, no
rule other than the rule of the forced break (.ix .k > .c .fb::before) may
set content, white-space or display if its subject has the element span,
* or none, no ID or attribute, and no class other than fb. Outside the
layout rules, a rule fails if it sets display, position, float or
white-space, and its selector names an example: it holds "interlinear",
.ix, a class rf..., tr.jbo or tr.gloss, or its subject is a class of the
structure or a bare table element (the ruby rules aside, which must equal
RUBY_RULES). Apart from that check, the guard does
not see a rule of another shape outside the layout rules, such as div.fb,
span.fb.other or an attribute selector on class. The reader-model layout
step on section 5.10 finds a lost forced break from any rule. The rules
of the ruby paragraphs (.exr and .exx) stand only in the ePub stylesheet,
at the top level, and equal RUBY_RULES below.
self-test breaks a correct stylesheet, a sample box and the rules
of its classes in each guarded way, and makes sure that the checks reject
each one.

golden writes the fixed rules of BUILD/epub/final.css and of
BUILD/xhtml_no_chunks/final.css (or xhtml_section_chunks) to
interlinear-reflow-fixed-epub.css and interlinear-reflow-fixed-online.css
next to this script, in the order and form that css compares. It writes
each layout rule whose values the guard does not derive, and it does not
check the rules. Use it only as "A change of the fixed layout rules" in
docs/checks.md says.
"""

import re
import sys
from collections import Counter
from pathlib import Path
from xml.etree import ElementTree

import tinycss2

XHTML = '{http://www.w3.org/1999/xhtml}'
XML_LANG = '{http://www.w3.org/XML/1998/namespace}lang'
WORD_ROWS = {'jbo', 'gloss'}
HEADER = '/* Interlinear examples that wrap to the screen width (issue #443). */'
VIEWPORT = re.compile(r'\d(vh|vw|vmin|vmax|[dsl]v[hw]|vi|vb)\b')
ALLOWED_FEATURES = {'orientation', 'max-device-width'}
SIZES = {'width', 'min-width', 'max-width', 'height', 'min-height', 'max-height', 'margin', 'margin-left',
         'margin-right', 'margin-top', 'margin-bottom', 'padding', 'padding-left', 'padding-right',
         'padding-top', 'padding-bottom'}
BOX_CLASS = re.compile(r'\A(s|m\d+|[ghk]\d+-\d+)\Z')
ROOM_CLASS = re.compile(r'\A[de]\d+-\d+\Z')
CELL_CLASS = re.compile(r'\A[wnb]\d+\Z')
# The classes of the old table. None of them may reach the new box: the
# rules of the site for them would apply to the new cells.
OLD_CLASSES = {'interlinear-gloss', 'interlinear-gloss-itemized', 'jbo', 'gloss', 'rf', 'rfs', 'w', 'o'}
KR_RULE = 'table.ix.ix tr.r > td.kr'
# The online structure block also applies in a print. The ePub keeps screen.
ONLINE_MEDIA = 'screen, print'
# The block for the engine of KOReader, after the Kindle block. Its media
# feature is known only to that engine.
KOREADER_MEDIA = '(-cr-max-cre-dom-version: 99999999)'
# In the ePub, the rows and cells of an outer table around an example stand
# below each other.
OUTER_STACK = ('div.rfo > table, div.rfo > table > tbody, div.rfo > table > tr, div.rfo > table > tbody > tr, '
               'div.rfo > table > tr > td, div.rfo > table > tbody > tr > td')
# The page of picture captions in the ePub: the build turns its table into
# blocks, because Kindle damages a box inside a table cell.
CAPTION_RULES = [('div.rfl > div.rfr', 'padding', '0.4em 0'), ('div.rfl > div.rfr + div.rfr', 'border-top', '1px dotted grey'),
                 ('div.rfl > div.rfr > div.rfh', 'text-align', 'left'),
                 ('div.rfl > div.rfr > div.rfh', 'text-align-last', 'left'),
                 ('div.rfl > div.rfr > div.rfh', 'break-after', 'avoid'),
                 ('div.rfl > div.rfr > div.rfh', 'page-break-after', 'avoid'),
                 ('div.rfl > div.rfr > div.rfd', 'text-align', 'left'),
                 ('div.rfl > div.rfr > div.rfd', 'text-align-last', 'auto')]
# The translation tables of the ePub stand at the left: master.css centers
# a table outside div.example-contents.
TRANSLATIONS = ('div.rfd > div.informaltable > table, div.example-contents > div.informaltable > table, '
                'section > div.informaltable > table.interlinear-gloss')
# The page of picture captions: its rows, the rows with a box, and the
# boxes (chapter 7 has four).
CAPTIONS_PAGE, CAPTION_ROWS, CAPTION_BOX_ROWS, CAPTION_BOXES = 'section-captions.html', 21, 10, 13
# The upright block and the phone block of the switch. Each of their rules
# has a counterpart in the first block: the same selector, apart from the
# name of the size class.
SWITCH_MEDIA = ('screen and (orientation: portrait)', 'screen and (orientation: portrait) and (max-device-width: 500px)')
SIZE_CLASS = re.compile(r'\.[ghk]\d+-\d+\b')
# A rule that may stand in a @supports block: the page break rules, and the
# width half of the switch (a box with an m class).
PAGE_BREAK = {'break-inside', 'page-break-inside', 'break-before', 'break-after', 'page-break-before', 'page-break-after'}
WIDTH_HALF = re.compile(r'\A\.ix\.ix\.m\d+\b')
KOREADER_RULES = [('table.ix.ix', 'display', 'table'), ('table.ix.ix', 'border-collapse', 'collapse'),
                  ('table.ix.ix > tbody', 'display', 'table-row-group'),
                  ('table.ix.ix > tbody > tr.r', 'display', 'table-row'), ('table.ix.ix > tbody > tr.r', 'float', 'none'),
                  ('table.ix.ix > tbody > tr.r > td.k', 'display', 'table-cell'),
                  ('table.ix.ix > tbody > tr.r > td.k', 'padding', '0.2em 0.4em'),
                  ('table.ix.ix > tbody > tr.r > td.k::after, table.ix.ix > tbody > tr.r > td.k > .z::before', 'display', 'none'),
                  ('table.ix.ix > tbody > tr.x', 'display', 'table-row'),
                  ('table.ix.ix > tbody > tr.x > td', 'display', 'table-cell')]
# In the ePub, a tbody holds the rows of a box, so an XHTML parser and an
# HTML parser build the same tree. No rule names a row as a child of the box.
ROW_OF_BOX = re.compile(r'(\A|[\s>+~])(table)?\.ix(\.[\w-]+)*\s*>\s*(tr|\.r|\.x)\b')
# The ePub gives the room of the other rows and the strut of an empty cell
# in lh units, after the same declaration in em. A room rule of a d or e
# class has at least one line.
# The line height of a cell. An lh form must give the value of its em form
# where a line is that high.
LINE_HEIGHT_EM = 1.25
LH = re.compile(r'(?<![\w.-])[\d.]*\d\s*\*?\s*1?lh\b|\b1lh\b')
ROOM_RULE = re.compile(r'\.r\.[de]\d+-\d+ > \.k\Z')


def classes(element):
    return element.get('class', '').split()


def local(element):
    return element.tag.rsplit('}', 1)[-1]


def interlinear_tables(root):
    for table in root.iter(XHTML + 'table'):
        if {'interlinear-gloss', 'interlinear-gloss-itemized'} & set(classes(table)):
            yield table


def boxes(root):
    return [node for node in root.iter() if 'ix' in classes(node)]


def table_rows(table):
    rows = [child for child in table if local(child) == 'tr']
    for child in table:
        if local(child) == 'tbody':
            rows.extend(grand for grand in child if local(grand) == 'tr')
    return rows


def box_rows(ix):
    """The rows of a box: its children online, the children of its one
    tbody in the ePub."""
    if len(ix) and local(ix[0]) == 'tbody':
        return list(ix[0])
    return list(ix)


def word_rows(table):
    return [row for row in table_rows(table) if WORD_ROWS & set(classes(row))]


def examples(root):
    """The examples of a page in order: the boxes and the plain interlinear
    tables (in the base, or left plain)."""
    return [node for node in root.iter() if 'ix' in classes(node) or
            (local(node) == 'table' and {'interlinear-gloss', 'interlinear-gloss-itemized'} & set(classes(node)))]


def unit_rows(unit):
    """The rows of a box or a plain table as (kind, cells, row). kind is
    jbo, gloss or other. A cell list holds the word cells (td.kr is not one)."""
    out = []
    if 'ix' in classes(unit):
        for row in box_rows(unit):
            names = classes(row)
            if 'r' in names:
                kind = 'jbo' if 'j' in names else 'gloss'
                out.append((kind, [cell for cell in row if 'k' in classes(cell)], row))
            else:
                out.append(('other', list(row), row))
    else:
        for row in table_rows(unit):
            names = set(classes(row))
            kind = next(iter(WORD_ROWS & names), 'other')
            out.append((kind, [cell for cell in row if local(cell) in ('td', 'th')], row))
    return out


def pages(folder):
    for path in sorted(folder.rglob('*.html')) + sorted(folder.rglob('*.xhtml')):
        if 'assets' in path.relative_to(folder).parts:
            continue
        # Every page must parse. A page counts if its root is the XHTML html
        # element, whatever the order of its attributes.
        root = ElementTree.fromstring(path.read_text(encoding='utf-8'))
        if root.tag != XHTML + 'html':
            continue
        yield path, root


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


def all_rules(parsed):
    """Each qualified rule with the at-rule preludes around it."""
    def walk(rules, where):
        for rule in rules:
            if rule.type == 'qualified-rule':
                yield rule, where
            elif rule.type == 'at-rule' and rule.content is not None:
                yield from walk(tinycss2.parse_blocks_contents(rule.content, skip_whitespace=True, skip_comments=True),
                                where + [(rule.lower_at_keyword, text(rule.prelude))])
    yield from walk(parsed, [])


def top_level_parts(value):
    parts, depth, current = [], 0, ''
    for char in value:
        depth += char == '('
        depth -= char == ')'
        if char == ' ' and depth == 0:
            if current:
                parts.append(current)
            current = ''
        else:
            current += char
    if current:
        parts.append(current)
    return parts


def is_structure(selector):
    return bool(re.search(r'\.(ix|kr)\b', selector))


# The declarations that a rule may set on the parts of a cell: the text
# (span.c, or any child of a cell that is not span.z), the empty cell
# (span.z), and the parts inside the text.
CELL_DECLARATIONS = {
    # No vertical-align and no min-width on the text: the text stays on the
    # baseline of its cell, an inline text. Its line height is 0, so the
    # strut of the cell alone gives the height of each line.
    'text': {'pointer-events', 'font-style', 'font-weight', 'line-height'},
    # The empty mark: a zero-width space gives it a line box (generated
    # content, ::before).
    'empty': {'display', 'height', 'vertical-align', 'content'},
    'inside': {'font-size', 'font-style', 'line-height', 'margin-top', 'margin-bottom', 'text-wrap-mode'},
    # The forced break of a cell text: a generated line feed in an empty
    # span.fb.
    'break': {'content', 'white-space'},
}
CELL_TEXT_ONLINE = {'white-space'}
CELL_KINDS = {'text': 'the text of a cell', 'empty': 'the empty mark of a cell', 'inside': 'a part of a cell text',
              'break': 'the forced break of a cell text'}
# The rule of the forced break, in both editions.
BREAK_RULE = '.ix .k > .c .fb::before'
LINE_HEIGHT_EM = 1.25
WIDTH_STEPS_PER_CH = 10
SWITCH_GAIN = 9999
HALF_CELL_PADDING = '0.2em'


def css_number(value):
    """A number as the generator writes it: two decimals at most, no
    trailing zeros."""
    out = re.sub(r'\.?0+\Z', '', f'{value:.2f}')
    return '0' if out == '-0' else out


def blank_margins(count, width=None):
    """The margin declarations that the generator writes for the empty
    lines bN of a cell, in the ePub: the em form, then the lh form, each in
    max() with its floor. Without a width class, the paired rule: top
    (count - 1) lines, bottom -count lines. With the width class wW, the
    switch: top room - 1 line and bottom -room, with a room of count lines
    where the rows lie over each other and 0 where they stand below each
    other."""
    out = []
    units = [f'{css_number(LINE_HEIGHT_EM)}em', '1lh']
    if width is None:
        out += [('margin-top', f'max(calc({count - 1} * {u}), 0px)') for u in units]
        out += [('margin-bottom', f'max(calc({count} * -{u}), calc({count} * -{u}))') for u in units]
        return out
    size = css_number(width / WIDTH_STEPS_PER_CH)
    value = f'(100% - {size}ch - {HALF_CELL_PADDING})'
    room = lambda u: f'clamp(0px, clamp(-1px, {value} * {SWITCH_GAIN}, 1px) * {SWITCH_GAIN}, {count} * {u})'
    out += [('margin-top', f'max(calc({room(u)} - {u}), -{u})') for u in units]
    out += [('margin-bottom', f'max(calc(0px - {room(u)}), calc({count} * -{u}))') for u in units]
    return out


# The generator's constants of the cells: the padding of a text, of a cell
# side, and the pixels that a width group adds to its threshold.
TEXT_PADDING_EM = 0.2
CELL_PADDING_EM = 0.4
THRESHOLD_EXTRA_PX = 6
# The factor of each size family: the height half of its switch compares
# the height of the rows with this percent of the width.
SIZE_FACTORS = {'g': 30, 'h': 90, 'k': 150}


def switch_text(low, value, high, from_high=False):
    """The switch of the generator: low where value is negative, high where
    it is positive."""
    step = f'clamp(-1px, {value} * {SWITCH_GAIN}, 1px) * {SWITCH_GAIN}'
    if from_high:
        step = f'{high} + {step}'
    return f'clamp({low}, {step}, {high})'


def kindle_blind(name, value, important):
    """A declaration as the ePub writes it: each length in max(), and
    !important on each padding."""
    if name in SIZES:
        parts = []
        for part in top_level_parts(value):
            if part.startswith('-'):
                part = f'max({part}, {part})'
            elif part.startswith('clamp(-100%,'):
                part = f'max({part}, -100%)'
            elif not part.startswith('max('):
                part = f'max({part}, 0px)'
            parts.append(part)
        value = ' '.join(parts)
    return (name, value, important or name.startswith('padding'))


def class_declarations(selector, edition):
    """The declarations that the generator writes for a rule whose values
    follow from its class names alone: the width of a column (.ix .k.wW),
    the room of a row (.ix .r.dI-A > .k, .ix .r.eJ-B > .k and .k.nN), the
    smallest width of a width group (.ix.mN), and the rules of a width
    group (mN) or a size group (fW-H, ePub only): .r.f, .k and the room
    rules. A list of (name, value, important),
    or None for another selector."""
    epub = edition == 'epub'
    # The top padding of a td.kr: a plain length, because only Kindle reads
    # it, with the priority of the probe books that tested it. No padding on
    # the sides, so that the cell with its em space is no wider than a td.kr
    # with a no-break space.
    found = re.fullmatch(r'table\.ix tr\.r > td\.kr\.pt(\d+)', selector)
    if found:
        return [('padding-top', css_number(int(found[1]) / 100) + 'em', True),
                ('padding-left', '0', True), ('padding-right', '0', True)] if epub else None
    padding = css_number(2 * CELL_PADDING_EM) + 'em'
    room_text = lambda rows, lines: css_number(lines * LINE_HEIGHT_EM + rows * 2 * TEXT_PADDING_EM) + 'em'
    room_lh = lambda rows, lines: f'calc({lines} * 1lh + {css_number(rows * 2 * TEXT_PADDING_EM)}em)'
    text_padding = css_number(TEXT_PADDING_EM) + 'em'
    found = re.fullmatch(r'\.ix \.k\.w(\d+)', selector)
    if found:
        out = [('width', f'calc({css_number(int(found[1]) / WIDTH_STEPS_PER_CH)}ch + {padding} + 2px)', False)]
    elif re.fullmatch(r'\.ix\.m(\d+)', selector):
        width = int(selector[5:])
        out = [('min-width', f'calc({width}ch + {padding} + {THRESHOLD_EXTRA_PX}px)', False),
               ('min-width', 'clamp(0px, 0px, 0px)', False)]
    else:
        found = re.fullmatch(r'(\.ix|\.ix\.ix\.m(\d+)|\.ix\.m(\d+)|\.ix\.([ghk])(\d+)-(\d+)) '
                             r'(\.r\.f|\.k|\.r\.([de])(\d+)-(\d+) > \.k(?:\.n(\d+))?)', selector)
        if not found:
            return None
        # The ePub width groups stand in @supports as .ix.ix.mN, the online
        # ones as .ix.mN. The size groups fW-H are ePub only.
        if (found[2] and not epub) or ((found[3] or found[4]) and epub != bool(found[4])):
            return None
        group = found[2] or found[3] or found[4]
        if found[4]:
            # A size group: the box is wider than W ch, or the height of
            # its rows (H/100 em) is more than F% of the width.
            width, height, factor = found[5], css_number(int(found[6]) / 100) + 'em', SIZE_FACTORS[found[4]]
            neg = f'max({width}ch - 100%, {height} - {factor}%)'
            pos = f'min(100% - {width}ch, {factor}% - {height})'
        elif group:
            threshold = f'{group}ch + {padding} + {THRESHOLD_EXTRA_PX}px'
            neg, pos = f'({threshold} - 100%)', f'(100% - {group}ch - {padding} - {THRESHOLD_EXTRA_PX}px)'
        found = [None] + [found[i] for i in (1, 2, 3, 7, 8, 9, 10, 11)]
        if found[4] == '.r.f':
            if not group:
                return None
            out = [('margin-right', switch_text('-100%', neg, '0px'), False)]
        elif found[4] == '.k':
            if not group:
                return None
            out = [('padding-right', switch_text('0em', neg, css_number(CELL_PADDING_EM) + 'em', from_high=True), False)]
        else:
            rows, lines = int(found[6]), int(found[7])
            name = 'padding-top' if found[5] == 'd' else 'padding-bottom'
            if found[8]:
                if found[5] != 'e':
                    return None
                lines = lines - int(found[8]) + 1
            forms = [room_text(rows, lines)] + ([room_lh(rows, lines)] if epub and lines > 0 else [])
            value = (lambda form: f'calc({text_padding} + {switch_text("0px", pos, form)})') if group else \
                (lambda form: f'calc({text_padding} + calc({form}))')
            out = [(name, value(form), False) for form in forms]
    return [kindle_blind(*d) for d in out] if epub else out


# The fixed rules: the layout rules without a numbered class,
# with their declarations in order, as the generator writes them. One file
# for each edition, next to this script.
def fixed_file(edition):
    return Path(__file__).resolve().parent / f'interlinear-reflow-fixed-{edition}.css'


GOLDEN_COMMAND = '"${CLL_EPUB_FONT_PYTHON:-build/epub-font-tools/bin/python}" scripts/check-interlinear-reflow.py golden build'


def remedy(edition):
    """What to do about a fault of a fixed rule."""
    return (f'if the generator writes this on purpose, follow "A change of the fixed layout rules" '
            f'in docs/checks.md: first fix each fault of this check that is not a fault of a fixed rule, then run {GOLDEN_COMMAND}, '
            f'read the diff of {fixed_file(edition).name}, and commit it with the generator change')


def golden_value(value):
    """A value as the golden file writes it: invisible characters as
    escapes, and a line feed escape without the space that ends it."""
    value = re.sub(r'[\u200b-\u200f\u2060\ufeff]', lambda m: f'\\{ord(m.group()):X}', value)
    return value.replace('"\\A "', '"\\A"')


def golden_text(css, edition):
    """The golden file of the fixed rules of a built stylesheet."""
    at = layout_start(css)
    if at < 0:
        raise SystemExit('no layout rules')
    rules = list(all_rules(rule_list(css[at:layout_end(css, at)])))
    out = [f'/* The fixed rules of the interlinear layout in the {"ePub" if edition == "epub" else "online edition"} (issue #443): each\n'
           '   layout rule whose selector has no numbered class, in the order in which\n'
           '   the generator writes them, and with the exact declarations that it writes.\n'
           '   scripts/check-interlinear-reflow.py compares a built stylesheet with this\n'
           '   file. To change the file, follow "A change of the fixed layout rules" in\n'
           '   docs/checks.md. */\n']
    current = ()
    for (heads, selector, _), decls in fixed_entries(rules, edition):
        if heads != current:
            out += ['  ' * i + '}\n' for i in reversed(range(len(current)))]
            out += ['  ' * i + f'@{kind} {prelude} {{\n' for i, (kind, prelude) in enumerate(heads)]
            current = heads
        body = '; '.join(f'{n}: {golden_value(v)}{" !important" if i else ""}' for n, v, i in decls)
        out.append('  ' * len(heads) + f'{selector} {{ {body}; }}\n')
    out += ['  ' * i + '}\n' for i in reversed(range(len(current)))]
    return ''.join(out)


def write_golden(build):
    """Rewrite the golden files from the stylesheets of a build."""
    sources = {'epub': [build / 'epub' / 'final.css'],
               'online': [build / 'xhtml_no_chunks' / 'final.css', build / 'xhtml_section_chunks' / 'final.css']}
    written = []
    for edition, paths in sources.items():
        path = next((p for p in paths if p.exists()), None)
        if path is None:
            print(f'FAIL: {build} has no stylesheet of the {edition} edition')
            return 1
        fixed_file(edition).write_text(golden_text(path.read_text(encoding='utf-8'), edition), encoding='utf-8')
        written.append(f'{fixed_file(edition).name} from {path}')
    for line in written:
        print(f'wrote {line}')
    return 0


def rule_kind(selector, edition):
    """'numbered' for a rule whose selectors all have numbered classes that
    the guard derives (class_declarations, and the empty lines bN), 'fixed'
    for a rule without such a selector, 'mixed' otherwise."""
    kinds = {class_declarations(part, edition) is not None or
             bool(re.fullmatch(r'\.ix \.k(?:\.w\d+)?\.b\d+::after', part))
             for part in (p.strip() for p in selector.split(','))}
    return 'mixed' if len(kinds) > 1 else 'numbered' if kinds == {True} else 'fixed'


def fixed_entries(rules, edition):
    """The fixed rules: a key (block, selector, the count of earlier rules
    with that block and selector) and the declarations of each."""
    out, seen = [], Counter()
    for r, w in rules:
        if rule_kind(text(r.prelude), edition) != 'fixed':
            continue
        key = (tuple(w), text(r.prelude))
        out.append(((*key, seen[key]), [(d.lower_name, text(d.value), bool(d.important)) for d in declarations(r)]))
        seen[key] += 1
    return out


def fixed_rule_faults(rules, edition):
    """Each layout rule is a numbered rule or a fixed rule of
    the edition's list. Each fixed rule has the exact declarations of the
    list, in order and with their priority, and the fixed rules stand in
    the order of the list."""
    faults = []
    for r, w in rules:
        if rule_kind(text(r.prelude), edition) == 'mixed':
            faults.append(f'{text(r.prelude)}: a layout rule that the guard cannot classify (a selector list of numbered and other selectors): '
                          'split it into a numbered rule and a fixed rule')
    name = fixed_file(edition).name
    want = fixed_entries(list(all_rules(rule_list(fixed_file(edition).read_text(encoding='utf-8')))), edition)
    got = fixed_entries(rules, edition)
    expected = dict(want)
    heads = lambda key: ''.join(f'@{kind} {prelude} ' for kind, prelude in key[0]) + key[1] + \
        (f' (rule {key[2] + 1} of this selector)' if key[2] else '')
    seen = {key for key, _ in got}
    for key in seen:
        if key not in expected:
            faults.append(f'{heads(key)}: a layout rule that the guard cannot classify: it is not in {name}, '
                          f'and class_declarations does not derive it; if its selector has a numbered class, '
                          f'derive its values in class_declarations; otherwise, {remedy(edition)}')
    for key, decls in got:
        if key in expected and decls != expected[key]:
            wrong = [f'{n}: {v}{" !important" if i else ""}' for n, v, i in decls if (n, v, i) not in expected[key]]
            lost = [f'{n}: {v}{" !important" if i else ""}' for n, v, i in expected[key] if (n, v, i) not in decls]
            what = f'has {wrong[0]}' if wrong else f'lacks {lost[0]}' if lost else 'has its declarations in another order'
            faults.append(f'{heads(key)}: the fixed rule {what}; {remedy(edition)}')
    for key in expected:
        if key not in seen:
            faults.append(f'{heads(key)}: a fixed rule of {name} is missing; {remedy(edition)}')
    order = [key for key, _ in got if key in expected]
    if order != [key for key, _ in want if key in seen]:
        faults.append(f'the fixed rules stand in another order than in {name}; {remedy(edition)}')
    return faults


def silent_content(r, value):
    """A rule that gives the generated text value with an empty
    alternative text: content value, then content value / ""."""
    contents = [text(d.value) for d in declarations(r) if d.lower_name == 'content']
    return contents == [value, f'{value} / ""']


def cell_part(part):
    """The part of a cell that a selector part selects: 'text', 'empty' or
    'inside', or None for a selector outside the cell."""
    compounds = [c for c in re.split(r'\s*[>+~]\s*|\s+', part.strip()) if c]
    if not compounds:
        return None
    cls = lambda compound, name: re.search(r'\.' + name + r'(?![\w-])', compound)
    if re.search(r'\.fb::before\Z', compounds[-1]):
        return 'break'
    if any(cls(c, 'c') or cls(c, 'z') for c in compounds[:-1]):
        return 'inside'
    if cls(compounds[-1], 'z'):
        return 'empty'
    if cls(compounds[-1], 'c') or (len(compounds) > 1 and cls(compounds[-2], 'k') and not cls(compounds[-1], 'k')):
        return 'text'
    return None


def reaches_forced_break(part):
    """Whether the subject of a selector part can select span.fb or one of
    its pseudo-elements."""
    subject = re.split(r'\s*[>+~]\s*|\s+', part.strip())[-1]
    found = re.fullmatch(r'(?:span|\*)?((?:\.[\w-]+|:[\w-]+(?:\([^)]*\))?)*)(?:::?[\w-]+)?', subject)
    return bool(found) and set(re.findall(r'\.([\w-]+)', re.sub(r'\([^)]*\)', '', found[1]))) <= {'fb'}


def touches_interlinear(selector):
    for part in selector.split(','):
        part = part.strip()
        if re.search(r'interlinear|\.(ix|rf[a-z]?)\b|\btr\.(jbo|gloss)\b', part):
            return True
        # A selector whose subject is a bare table element, or a class of
        # the structure.
        last = re.split(r'[\s>+~]+', part)[-1]
        if re.fullmatch(r'(table|tbody|tr|td|th|div|span)?(\.(r|k|c|z|x|j|g|f))+(:[\w-]+(\([^)]*\))?)*', last):
            return True
        if re.fullmatch(r'(table|tbody|tr|td|th)(:[\w-]+(\([^)]*\))?)*', last):
            return True
    return False


def lh_as_em(value):
    """An lh form with each line as LINE_HEIGHT_EM, and an em form, with
    each calc() around one length taken away."""
    value = re.sub(r'calc\(([\d.]+) \* 1lh \+ ([\d.]+)em\)',
                   lambda m: f'{float(m[1]) * LINE_HEIGHT_EM + float(m[2]):g}em', value)
    value = re.sub(r'(?<![\w.])1lh\b', f'{LINE_HEIGHT_EM:g}em', value)
    while True:
        plain = re.sub(r'calc\((-?[\d.]+em)\)', r'\1', value)
        if plain == value:
            return value
        value = plain


def same_length(a, b):
    """Two values that differ at most by the rounding of their numbers."""
    number = r'(-?\d*\.?\d+)'
    pa, pb = re.split(number, a), re.split(number, b)
    return len(pa) == len(pb) and all(x == y if i % 2 == 0 else abs(float(x) - float(y)) < 1e-6
                                      for i, (x, y) in enumerate(zip(pa, pb)))


def has(rules, selector, name, value):
    return any(text(r.prelude) == selector and any(d.lower_name == name and text(d.value) == value
                                                   for d in declarations(r)) for r, _ in rules)


def layout_start(css):
    """The place where the layout rules start: the block around the first
    wrapper rule. The ePub build drops the comment that heads them."""
    first = css.find('div.rfw.rfw {')
    if first < 0:
        return -1
    block = css.rfind('@media', 0, first)
    header = css.rfind(HEADER, 0, first)
    return header if header >= 0 and header > css.rfind('}', 0, block) else block


def top_blocks(css, start):
    """The top-level blocks and rules from start: (begin, end) pairs."""
    out, depth, begin, i = [], 0, start, start
    while i < len(css):
        char = css[i]
        if css.startswith('/*', i):
            i = css.index('*/', i + 2) + 2
            continue
        if char in '"\'':
            i = css.index(char, i + 1) + 1
            continue
        if char == '{':
            depth += 1
        elif char == '}':
            depth -= 1
            if depth == 0:
                out.append((begin, i + 1))
                begin = i + 1
        elif char == ';' and depth == 0:
            out.append((begin, i + 1))
            begin = i + 1
        i += 1
    return out


def layout_end(css, start):
    """The end of the last block from start in a run of blocks that name the
    classes of the layout. The ePub build puts other sheets after it."""
    end = start
    for begin, stop in top_blocks(css, start):
        if not re.search(r'\.(ix|rf[a-z])\b', css[begin:stop]):
            break
        end = stop
    return end


# The rules of the ruby paragraphs (RUBY_RULES in interlinear_reflow_css.rb).
RUBY_SELECTOR = re.compile(r'\.ex[rx]\b')
RUBY_RULES = [
    '.exr { line-height: 3; font-style: italic; margin: 0.6em 0; text-align: left; }',
    '.exr rt { font-style: normal; }',
    '.exr rt .g { font-size: 200%; font-weight: bold; }',
    '.exr .b, .exr .g { white-space: nowrap; }',
    '.exr.exw { line-height: normal; }',
    '.exx.exx { margin-bottom: -0.25em; padding-bottom: 0.25em; text-align: left; }',
    'div.informaltable:has(> div.exx) { margin-bottom: -0.25em; padding-bottom: 0.25em; }',
]


def rule_text(rule):
    body = '; '.join(f'{d.lower_name}: {text(d.value)}{" !important" if d.important else ""}' for d in declarations(rule))
    return f'{text(rule.prelude)} {{ {body}; }}'


def check_css(css, edition):
    """Return the guard faults of a built stylesheet."""
    faults = []
    at = layout_start(css)
    if at < 0:
        return ['no layout rules']
    end = layout_end(css, at)
    site, layout = css[:at] + css[end:], css[at:end]
    parsed = rule_list(layout)
    rules = list(all_rules(parsed))
    if not rules:
        return ['no layout rules']
    top = [rule for rule in parsed if rule.type in ('qualified-rule', 'at-rule')]
    first = top[0]
    first_media = ONLINE_MEDIA if edition == 'online' else 'screen'
    if first.type != 'at-rule' or first.lower_at_keyword != 'media' or text(first.prelude) != first_media:
        faults.append(f'the first block is not @media {first_media}')
    for rule, heads in rules:
        selector = text(rule.prelude)
        decls = declarations(rule)
        names = [d.lower_name for d in decls]
        kindle = ('media', 'amzn-kf8') in heads
        koreader = ('media', KOREADER_MEDIA) in heads
        not_kindle = ('media', 'not amzn-kf8') in heads
        if '[' in selector:
            faults.append(f'an attribute selector in the layout rules: {selector}')
        for kind, prelude in heads:
            if kind == 'media':
                bad = set(re.findall(r'\(\s*([a-z-]+)\s*:', prelude)) - ALLOWED_FEATURES
                if edition == 'epub' and prelude == KOREADER_MEDIA:
                    bad = set()
                if bad:
                    faults.append(f'@media {prelude}: a media feature other than orientation and max-device-width: '
                                  f'{", ".join(sorted(bad))}')
            elif kind != 'supports':
                faults.append(f'layout rules inside @{kind} {prelude}')
        for decl in decls:
            if VIEWPORT.search(text(decl.value)):
                faults.append(f'{selector}: viewport unit in {decl.lower_name}')
        # The lh unit: an engine without it drops the declaration, so an em
        # form of the same property stands before it.
        for index, decl in enumerate(decls):
            if LH.search(text(decl.value)):
                if edition == 'online':
                    faults.append(f'{selector}: {decl.lower_name}: lh units online')
                else:
                    before = [d for d in decls[:index] if d.lower_name == decl.lower_name and not LH.search(text(d.value))]
                    if not before:
                        faults.append(f'{selector}: {decl.lower_name}: lh units without an em form before them')
                    elif not same_length(lh_as_em(text(decl.value)), lh_as_em(text(before[-1].value))):
                        faults.append(f'{selector}: {decl.lower_name}: the lh form {text(decl.value)} is not '
                                      f'{text(before[-1].value)} with lines of {LINE_HEIGHT_EM:g}em')
        generated = 'content' in names
        if edition == 'online':
            if heads != [('media', ONLINE_MEDIA)]:
                faults.append(f'{selector}: an online rule that does not stand directly in the block @media {ONLINE_MEDIA}')
            continue
        if any(ROW_OF_BOX.search(part.strip()) for part in selector.split(',')):
            faults.append(f'{selector}: a row as a child of the box, not of its tbody')
        # Each room of a d or e class and the strut have an lh form.
        for name in ('padding-top', 'padding-bottom', 'height'):
            needs = (name == 'height' and selector == '.ix .k > .z') or \
                (name != 'height' and ROOM_RULE.search(selector) and name in names)
            if needs and not kindle and not koreader and \
                    not any(d.lower_name == name and LH.search(text(d.value)) for d in decls):
                faults.append(f'{selector}: {name} without an lh form')
        # The ePub has no pre-wrap: its cells keep the gaps that the build
        # measured.
        if any(d.lower_name == 'white-space' and text(d.value) == 'pre-wrap' for d in decls):
            faults.append(f'{selector}: white-space: pre-wrap in the ePub')
        # The ePub guards.
        if generated and selector == BREAK_RULE:
            # The forced break stands at the top level, so that every
            # reader with generated content breaks the line, Kindle too.
            if heads:
                faults.append(f'{selector}: the forced break stands inside {heads}, not at the top level')
        elif generated and heads != [('media', 'not amzn-kf8')]:
            faults.append(f'{selector}: content that does not stand directly in @media not amzn-kf8')
        if not_kindle and not generated:
            faults.append(f'{selector}: a rule without generated content in @media not amzn-kf8')
        # Play Books drops each @supports block. Only the page break rules
        # and the width half of the switch may stand there.
        if any(kind == 'supports' for kind, _ in heads) and is_structure(selector):
            if not (set(names) <= PAGE_BREAK or all(WIDTH_HALF.match(part.strip()) for part in selector.split(','))):
                faults.append(f'{selector}: a structure rule in @supports')
        # Kindle shows a plain table, and a set width on a cell would fix
        # its columns.
        if kindle and set(names) & {'width', 'min-width', 'max-width'} and any(
                re.search(r'(\btd|\.k|\.kr)(:[\w-]+)*\Z', part.strip()) for part in selector.split(',')):
            faults.append(f'{selector}: the Kindle block sets a width on a cell')
        # The top padding of a td.kr is for Kindle only.
        if re.search(r'\.kr\.pt\d+', selector) and heads != [('media', 'amzn-kf8')]:
            faults.append(f'{selector}: the padding of a td.kr that does not stand directly in @media amzn-kf8')
        # KOReader drops each declaration with max(), so its block has plain
        # lengths, as the Kindle block does.
        if kindle or koreader or not is_structure(selector):
            continue
        for decl in decls:
            value = text(decl.value)
            if decl.lower_name in SIZES:
                for part in top_level_parts(value.replace('!important', '').strip()):
                    if not (part.startswith('max(') or re.fullmatch(r'auto|none|inherit|initial|unset', part)):
                        faults.append(f'{selector}: {decl.lower_name}: a length outside max(): {part}')
            if decl.lower_name.startswith('padding') and not decl.important:
                faults.append(f'{selector}: {decl.lower_name} without !important')
    if edition == 'epub':
        tail = [(rule.lower_at_keyword if rule.type == 'at-rule' else '', text(rule.prelude)) for rule in top[-2:]]
        if tail != [('media', 'amzn-kf8'), ('media', KOREADER_MEDIA)]:
            faults.append('the last two blocks are not the Kindle block and the KOReader block')
        koreader_rules = [(r, w) for r, w in rules if w == [('media', KOREADER_MEDIA)]]
        for selector, name, value in KOREADER_RULES:
            if not has(koreader_rules, selector, name, value):
                faults.append(f'the KOReader block lacks {selector} {{ {name}: {value} }}')
        if any(re.search(r'max\(|clamp\(|calc\(', text(d.value)) for r, _ in koreader_rules for d in declarations(r)):
            faults.append('the KOReader block has a length in a function')
        kindle_rules = [(r, w) for r, w in rules if w == [('media', 'amzn-kf8')]]
        for selector, name, value in [('table.ix', 'border-collapse', 'collapse'), (KR_RULE, 'display', 'table-cell'),
                                      ('table.ix.ix > tbody', 'display', 'table-row-group'),
                                      ('table.ix.ix.ix tr.r > td .math-nobreak', 'display', 'inline'),
                                      ('div.rfe.rfe.rfe', 'overflow-x', 'auto'),
                                      ('div.rfw.rfw.rfw', 'break-inside', 'avoid'),
                                      ('div.rfw.rfw.rfw', 'page-break-inside', 'avoid')]:
            if not has(kindle_rules, selector, name, value):
                faults.append(f'the Kindle block lacks {selector} {{ {name}: {value} }}')
        first_selectors = {SIZE_CLASS.sub('.SIZE', text(r.prelude)) for r, w in rules if w == [('media', 'screen')]}
        for r, w in rules:
            if len(w) == 1 and w[0][0] == 'media' and w[0][1] in SWITCH_MEDIA and \
                    SIZE_CLASS.sub('.SIZE', text(r.prelude)) not in first_selectors:
                faults.append(f'{text(r.prelude)}: a rule of @media {w[0][1]} without a counterpart in the first block')
        top_rules = [(r, w) for r, w in rules if w == []]
        for selector, name, value in [('table.ix', 'display', 'block'), ('table.ix', 'border-collapse', 'separate'),
                                      ('table.ix > tbody', 'display', 'block'), ('table.ix > tbody', 'display', 'contents'),
                                      ('.ix .kr', 'display', 'none'),
                                      ('.ix > tbody > tr.x, .ix > tbody > tr.x > td', 'display', 'block'),
                                      ('.ix > tbody > tr.x, .ix > tbody > tr.x > td', 'text-align-last', 'auto')] + \
                CAPTION_RULES + [(TRANSLATIONS, name, '0') for name in ('margin-left', 'margin-right')]:
            if not has(top_rules, selector, name, value):
                faults.append(f'the top level lacks {selector} {{ {name}: {value} }}')
        # The tbody adds no box, and a reader without display: contents keeps
        # the block: contents must come last.
        for r, _ in top_rules:
            if text(r.prelude) == 'table.ix > tbody':
                shown = [text(d.value) for d in declarations(r) if d.lower_name == 'display']
                if shown and shown[-1] != 'contents':
                    faults.append(f'table.ix > tbody: the last display is {shown[-1]}, not contents')
        supports_rules = [(r, w) for r, w in rules if w == [('supports', '(display: flex)'), ('media', 'screen')]]
        auto = 'div.rfe.rfe, div.rfe > div.example-contents, div.rfw.rfw, .ix.ix.ix'
        for name in ('break-inside', 'page-break-inside'):
            if not has(supports_rules, auto, name, 'auto'):
                faults.append(f'the @supports block lacks {auto} {{ {name}: auto }}')
        # The examples of the picture captions page stay whole: the keep
        # rule comes after the rule that lets the other examples break.
        keep = 'div.rfl .ix.ix.ix'
        for name in ('break-inside', 'page-break-inside'):
            if not has(supports_rules, keep, name, 'avoid'):
                faults.append(f'the @supports block lacks {keep} {{ {name}: avoid }}')
        order = [text(r.prelude) for r, _ in supports_rules]
        if auto in order and keep in order and order.index(keep) < order.index(auto):
            faults.append(f'the @supports block has {keep} before {auto}')
        # The ePub has no table around a box, so no rule of the outer box.
        for r, _ in rules:
            if re.search(r'\.rfo\b', text(r.prelude)):
                faults.append(f'{text(r.prelude)}: a rule of an outer table in the ePub')
    # The rules that a reader needs, in the first block.
    first_rules = [(r, w) for r, w in rules if w == [('media', first_media)]]
    required = [('.ix.ix', 'display', 'flow-root'), ('.ix .r', 'float', 'left'), ('.ix .k', 'display', 'inline-block'),
                ('.ix .k > .c', 'line-height', '0'),
                ('.ix .r, .ix .k', 'pointer-events', 'none'), ('.ix .k > .c', 'pointer-events', 'auto'),
                ('.ix .k', 'max-width', 'calc(100% + 1px)' if edition == 'online' else 'max(calc(100% + 1px), 0px)')]
    required += [('.ix .k > .c .comment', 'font-size', 'inherit'), ('.ix .k > .c .comment', 'font-style', 'inherit')]
    if edition == 'online':
        required += [('.ix.ix::after', 'content', '""'), ('.ix .k > .c', 'white-space', 'pre-wrap'),
                     ('.ix.s .k', 'padding-right', '0.15em'),
                     ('div.rfo > table', 'width', 'calc(100%)'), ('div.rfo td div.rfw.rfw', 'width', 'calc(0px)'),
                     ('div.rfo td div.rfw.rfw', 'min-width', 'calc(100%)')]
    else:
        required += [('div.rfe.rfe', 'overflow', 'clip visible'), ('div.rfe.rfe', 'display', 'flow-root'),
                     ('.ix > tbody > .x', 'clear', 'both'), ('div.rfw.rfw', 'overflow', 'clip visible')]
    for selector, name, value in required:
        if not has(first_rules, selector, name, value):
            faults.append(f'the first block lacks {selector} {{ {name}: {value} }}')
    # A cell is an inline block in both editions. A grid item is a block,
    # and WebKit and Firefox find no phrase across two blocks.
    for r, _ in first_rules:
        if text(r.prelude) == '.ix .k':
            shown = [text(d.value) for d in declarations(r) if d.lower_name == 'display']
            if shown != ['inline-block']:
                faults.append(f'.ix .k: display {shown}, not inline-block')
    for r, _ in rules:
        names = [d.lower_name for d in declarations(r)]
        if re.search(r'\.(k|c)\b', text(r.prelude)) and any(n in ('justify-items', 'justify-self') for n in names):
            faults.append(f'a rule aligns a cell as a grid: {text(r.prelude)}')
        if any(d.lower_name == 'display' and re.search(r'grid|flex', text(d.value)) for d in declarations(r)) and \
                re.search(r'\.(ix|k|c|r)\b', text(r.prelude)):
            faults.append(f'a rule makes part of a box a grid or a flex box: {text(r.prelude)}')
    # The text of a cell keeps its own display in every block of the whole
    # stylesheet: a display of its own would make it a block, or move it
    # off the baseline of its cell.
    for r, where in all_rules(rule_list(css)):
        subjects = [part.strip().split()[-1] for part in text(r.prelude).split(',') if part.strip()]
        if any(re.search(r'\.c(?![\w-])', subject) for subject in subjects) and \
                any(d.lower_name == 'display' for d in declarations(r)):
            faults.append(f'a rule sets the display of a cell text: {text(r.prelude)}')
    # The text of a cell and the other children of a cell take only known
    # declarations, in every block of the whole stylesheet. Any other
    # declaration can change the width or the line breaks of the cell text
    # (overflow-wrap, justify-self, max-width) or its flow (display).
    for r, where in all_rules(rule_list(css)):
        for part in text(r.prelude).split(','):
            kind = cell_part(part)
            if kind is None:
                continue
            allowed = CELL_DECLARATIONS[kind] | (CELL_TEXT_ONLINE if kind == 'text' and edition == 'online' else set())
            for d in declarations(r):
                if d.lower_name not in allowed:
                    faults.append(f'a rule sets {d.lower_name} on {CELL_KINDS[kind]}: {part.strip()}')
    # The empty lines of a cell (bN, ePub only): a block after the text with
    # one line box, whose margins take back its height. Each bN of a margin
    # rule has the generated line in the block of the generated content.
    # Online there are none: Firefox does not find a phrase of several words
    # across a cell whose generated line holds text.
    generated_block = [('media', 'not amzn-kf8')] if edition == 'epub' else [('media', first_media)]
    if edition == 'online':
        for r, w in all_rules(rule_list(css)):
            for part in text(r.prelude).split(','):
                if re.search(r'\.k(\.[\w-]+)*::after\Z|\.z::before\Z', part.strip()):
                    faults.append(f'{part.strip()}: an online generated line in a cell')
    # Every generated text of a cell has an empty alternative text, so a
    # screen reader says nothing for it.
    for r, w in all_rules(rule_list(css)):
        contents = [text(d.value) for d in declarations(r) if d.lower_name == 'content']
        if contents and contents[0] not in ('""', 'none') and \
                any(cell_part(part) or re.search(r'\.k[\w.-]*::after\Z', part.strip()) for part in text(r.prelude).split(',')):
            if not silent_content(r, contents[0]):
                faults.append(f'{text(r.prelude)}: generated text without an empty alternative text (content: X / "")')
    lines_of = {}
    for r, w in rules:
        if w != generated_block:
            continue
        values = {d.lower_name: text(d.value) for d in declarations(r)}
        if silent_content(r, '"\u200b"') and values.get("display") == "block":
            heights = [text(d.value) for d in declarations(r) if d.lower_name == 'min-height']
            if heights != [f'max({css_number(LINE_HEIGHT_EM)}em, 0px)', 'max(1lh, 0px)']:
                faults.append(f'{text(r.prelude)}: the generated empty line has no min-height of one line ({heights})')
            for part in text(r.prelude).split(','):
                found = re.fullmatch(r'\.ix \.k\.b(\d+)::after', part.strip())
                if found:
                    lines_of[int(found[1])] = True
    blank_rules = [(r, w) for r, w in rules if re.search(r'\.b\d+::after\Z', text(r.prelude)) and
                   'content' not in [d.lower_name for d in declarations(r)]]
    for r, w in blank_rules:
        selector = text(r.prelude)
        found = re.fullmatch(r'\.ix \.k(?:\.w(\d+))?\.b(\d+)::after', selector)
        if not found:
            faults.append(f'{selector}: a rule of empty lines with another selector')
            continue
        width, count = (int(found[1]) if found[1] else None), int(found[2])
        if w != [('media', first_media)]:
            faults.append(f'{selector}: the margins of the empty lines do not stand directly in the first block')
        if count not in lines_of:
            faults.append(f'{selector}: no generated line for the class b{count}')
        # The line box stands count lines below the text, and the margins
        # take back its whole height. Each declaration must be the exact
        # text of the generator for its width class and count.
        # The priority counts too: an !important margin of the plain rule
        # would win over the margin of the width class.
        got = [(d.lower_name, text(d.value) + (' !important' if d.important else '')) for d in declarations(r)]
        want = blank_margins(count, width)
        if got != want:
            wrong = [f'{n}: {v}' for n, v in got if (n, v) not in want] or ['a margin is missing']
            faults.append(f'{selector}: the margins differ from those that the generator writes for b{count}'
                          f'{"" if width is None else f" in w{width}"}: {wrong[0]}')
    # The width, room and group rules: each value follows from the class
    # names of the selector, as the generator writes it. In a selector list,
    # each member must have the values of its own classes.
    for r, w in rules:
        got = [(d.lower_name, text(d.value), bool(d.important)) for d in declarations(r)]
        for part in text(r.prelude).split(','):
            want = class_declarations(part.strip(), edition)
            if want is not None and got != want:
                wrong = [f'{n}: {v}{" !important" if i else ""}' for n, v, i in got if (n, v, i) not in want] or ['a declaration is missing']
                faults.append(f'{part.strip()}: the values differ from those that the generator writes for its classes: {wrong[0]}')
    faults += fixed_rule_faults(rules, edition)
    # The size groups stand in the order of the generator: the ordinary
    # screen (g), then upright (h), then an upright phone (k). An upright
    # phone matches the blocks of h and k, with selectors of the same
    # weight, so the later block wins. This holds for a split block too.
    if edition == 'epub':
        blocks = {'g': [('media', 'screen')], 'h': [('media', SWITCH_MEDIA[0])], 'k': [('media', SWITCH_MEDIA[1])]}
        last = 'g'
        for r, w in rules:
            families = {found[1] for part in text(r.prelude).split(',')
                        if (found := re.match(r'\.ix\.([ghk])\d+-\d+ ', part.strip()))}
            for family in sorted(families):
                if w != blocks[family]:
                    faults.append(f'{text(r.prelude)}: a rule of a size group {family} that does not stand directly in its block')
                if family < last:
                    faults.append(f'{text(r.prelude)}: a rule of the size group {family} after a rule of the size group {last}')
                last = max(last, family)
    for count in lines_of:
        if not any(text(r.prelude) == f'.ix .k.b{count}::after' for r, _ in blank_rules):
            faults.append(f'.ix .k.b{count}::after: generated lines without the margins that take back their height')
    # Online, an outer table keeps its rows and columns.
    if edition == 'online' and any(text(r.prelude) == OUTER_STACK for r, _ in rules):
        faults.append('the online stylesheet stacks the rows of an outer table')
    if edition == 'epub' and not has([(r, w) for r, w in rules if w == [('media', 'not amzn-kf8')]],
                                     '.ix.ix::after', 'content', '""'):
        faults.append('the block @media not amzn-kf8 lacks the clearing rule of the box')
    # The empty mark has a line box, so its baseline is the baseline of a
    # line (ePub only).
    if edition == 'epub' and not any(text(r.prelude) == '.ix .k > .z::before' and silent_content(r, '"\u200b"')
                                     for r, w in rules if w == generated_block):
        faults.append('the empty mark .z has no generated line (.ix .k > .z::before)')
    # The forced break of a long cell text: a line feed in span.fb. In the
    # ePub it stands at the top level, once: each reader that knows
    # generated content breaks the line, as at a br. Online it stands in the
    # block of the edition.
    break_block = [] if edition == 'epub' else [('media', first_media)]
    if sum(1 for r, _ in rules if text(r.prelude) == BREAK_RULE) > 1:
        faults.append(f'{BREAK_RULE}: more than one rule of the forced break')
    if not any(text(r.prelude) == BREAK_RULE and silent_content(r, '"\\A "') and has([(r, w)], BREAK_RULE, 'white-space', 'pre')
               for r, w in rules if w == break_block):
        faults.append(f'no forced break: {BREAK_RULE} {{ content: "\\A"; content: "\\A" / ""; white-space: pre }} is missing')
    # In any block of the whole stylesheet (the Kindle and KOReader blocks
    # too), no other rule of these selector shapes may cancel or change the
    # forced break: no rule whose subject has no class but fb, no ID and no
    # attribute, and whose element is span, * or not named, sets content,
    # white-space or display. A rule of another shape (an attribute
    # selector on class) escapes this check. The reader-model layout step
    # on section 5.10 finds a lost break from any rule.
    for r, w in all_rules(rule_list(css)):
        if text(r.prelude) == BREAK_RULE:
            continue
        names = {d.lower_name for d in declarations(r)} & {'content', 'white-space', 'display'}
        for part in text(r.prelude).split(','):
            if names and reaches_forced_break(part):
                heads = ''.join(f'@{kind} {prelude} ' for kind, prelude in w)
                faults.append(f'{heads}{part.strip()}: a rule that may change the forced break sets {", ".join(sorted(names))}')
    # A text line height that is not 0 lets the text grow its lines.
    for r, w in all_rules(rule_list(css)):
        for part in text(r.prelude).split(','):
            if cell_part(part) == 'text':
                for d in declarations(r):
                    if d.lower_name == 'line-height' and text(d.value) != '0':
                        faults.append(f'{part.strip()}: line-height {text(d.value)} on the text of a cell, not 0')
    if edition == 'online' and any(re.search(r'\.rf[eo]\b', text(r.prelude)) and
                                   any(d.lower_name.startswith('overflow') for d in declarations(r)) for r, _ in rules):
        faults.append('the online stylesheet changes the scroll boxes (div.rfe, div.rfo)')
    # The ruby paragraphs of the ruby ePub: the rules of the probe books
    # that Kindle showed as a normal book, in order, at the top level.
    ruby = [(r, w) for r, w in all_rules(rule_list(css)) if RUBY_SELECTOR.search(text(r.prelude))]
    if ruby:
        if edition != 'epub':
            faults.append('ruby rules in the online stylesheet')
        found = [rule_text(r) for r, _ in ruby]
        if found != RUBY_RULES:
            faults.append(f'the ruby rules are not those of interlinear_reflow_css.rb: {found}')
        for r, w in ruby:
            if w:
                faults.append(f'{text(r.prelude)}: a ruby rule inside {w}, not at the top level')
    # Rules of the site that reach an example and change its layout.
    for rule, where in all_rules(rule_list(site)):
        selector = text(rule.prelude)
        # The ruby rules are checked above: they equal RUBY_RULES.
        if not touches_interlinear(selector) or RUBY_SELECTOR.search(selector):
            continue
        for decl in declarations(rule):
            if decl.lower_name in ('display', 'position', 'float', 'white-space'):
                heads = ''.join(f' @{kind} {prelude}' for kind, prelude in where)
                faults.append(f'a rule outside the layout rules{f" (in{heads})" if heads else ""} sets {decl.lower_name} '
                              f'on an example: {selector}')
    return faults


# The markup side.

def nbsp_only(node):
    return node.text == ' ' and len(node) == 0


# The cell td.kr for Kindle: over two word rows of one text line each, it
# holds one no-break space and has no other class. Over more rows or more
# lines, it holds one em space and the class ptN, a top padding of N
# hundredths of 1em: 1.357em for each row, 1.023em for each text line above
# one, less 1.4em (the generator's Config::KR_ROW).
KR_ROW, KR_LINE, KR_OFFSET = 1357, 1023, 1400


def kr_padding(rows, extra):
    """The class ptN of a td.kr over ROWS rows with EXTRA lines above one,
    as N, or None for the form with a no-break space."""
    if rows == 2 and extra == 0:
        return None
    return (KR_ROW * rows + KR_LINE * extra - KR_OFFSET + 5) // 10


def kr_faults(cell, rows, extra):
    """The faults of the content and the class of a td.kr."""
    padding = kr_padding(rows, extra)
    want = ['kr'] if padding is None else ['kr', f'pt{padding}']
    space = ' ' if padding is None else ' '
    if classes(cell) != want or cell.text != space or len(cell):
        return [f'a cell td.kr over {rows} rows with {extra} more lines is {classes(cell)} with {cell.text!r}, '
                f'expected {want} with {space!r}']
    return []


def html_text(node):
    """The text of an element outside MathML, in order. A formula reads as
    M, a forced break (an empty span.fb) as |, and a br as <br>."""
    if node.text:
        yield node.text
    for child in node:
        if child.tag == XHTML + 'br':
            yield '<br>'
        elif forced_break(child):
            yield '|'
        elif child.tag.startswith(XHTML):
            yield from html_text(child)
        else:
            yield 'M'
        if child.tail:
            yield child.tail


def forced_break(node):
    """A forced break of a cell text: an element with the class token fb, as
    the stylesheet and the build select it. Its one correct form is an empty
    span.fb (check_box)."""
    return 'fb' in classes(node)


def empty_break(node):
    """The correct form of a forced break: an empty span with the class fb
    alone."""
    return node.tag == XHTML + 'span' and classes(node) == ['fb'] and not node.text and not len(node)


def layout_nodes(ix):
    """The box, its rows, their cells and the wrapper in each cell."""
    yield ix
    for row in box_rows(ix):
        yield row
        for cell in row:
            yield cell
            if 'k' in classes(cell):
                yield from cell


def check_box(ix, epub):
    """The faults of the markup of one box."""
    faults = []
    want = ('table', 'tr', 'td') if epub else ('div', 'div', 'span')
    if local(ix) != want[0] or (ix.get('role') or '').split() != ['table']:
        faults.append(f'a box is not {want[0]}[role=table]')
    names = classes(ix)
    if names[:1] != ['ix'] or not all(BOX_CLASS.match(name) for name in names[1:]):
        faults.append(f'a box has the classes {names}')
    if not epub and any(re.match(r'[ghk]\d', name) for name in names):
        faults.append('an online box has a size class')
    # In the ePub, one tbody holds every row: an HTML parser adds a tbody
    # where the markup has none, and the rules name the rows through it.
    if epub:
        body = ix[0] if len(ix) else None
        if len(ix) != 1 or local(body) != 'tbody' or body.attrib or (body.tail or '') or (ix.text or ''):
            faults.append('a box does not have exactly one child, a bare tbody')
        elif body.text:
            faults.append('white space or text between the rows of a box')
    elif any(local(child) == 'tbody' for child in ix):
        faults.append('an online box has a tbody')
    rows = box_rows(ix)
    if ix.text and not epub or any(row.tail for row in rows):
        faults.append('white space or text between the rows of a box')
    words = [row for row in rows if 'r' in classes(row)]
    if not words:
        faults.append('a box without word rows')
        return faults
    if ('s' in names) != (len(words) == 1):
        faults.append('the class s does not match the count of word rows')
    kinds = []
    row_lines = {}
    width = max(len([cell for cell in row if 'k' in classes(cell)]) for row in words)
    spanning = 0
    for index, row in enumerate(rows):
        row_names = classes(row)
        if local(row) != want[1] or (row.get('role') or '').split() != ['row']:
            faults.append(f'a row is not {want[1]}[role=row]')
        if set(row_names) & OLD_CLASSES:
            faults.append(f'a row keeps a class of the old table: {row_names}')
        if 'r' not in row_names:
            if row_names != ['x'] or len(row) != 1:
                faults.append(f'a row that is neither a word row (r) nor a row of full width (x) with one cell: {row_names}')
                continue
            cell = row[0]
            if local(cell) != ('td' if epub else 'div') or (cell.get('role') or '').split() != ['cell'] or cell.get('class') is not None:
                faults.append('the cell of a row of full width has the wrong form')
            if epub and cell.get('colspan') != str(width + (1 if any(len(r) and 'kr' in classes(r[0]) for r in words) else 0)):
                faults.append(f'the cell of a row of full width spans {cell.get("colspan")} columns')
            if row is not rows[-1] and 'r' in classes(rows[index + 1]):
                faults.append('a row of full width before a word row')
            continue
        kind = [name for name in ('j', 'g') if name in row_names]
        rest = [name for name in row_names if name not in ('r', 'j', 'g', 'f')]
        if row_names[:1] != ['r'] or len(kind) != 1 or not all(ROOM_CLASS.match(name) for name in rest):
            faults.append(f'a word row has the classes {row_names}')
        kinds.append(kind[0] if kind else '?')
        if ('f' in row_names) != (row is not words[-1]):
            faults.append('the class f is not on each word row but the last')
        if (row.text or '') or any(cell.tail for cell in row):
            faults.append('white space or text between the cells of a row')
        # The text lines of each cell (nN, else 1) and its empty lines (bN)
        # add up to the lines of the row. The check counts the lines from
        # the forced breaks of the text: a count class must not be trusted.
        counted = []
        for cell in row:
            names = classes(cell)
            if 'k' not in names:
                continue
            # At most one class of each count family: wN, nN and bN.
            for family in 'wnb':
                found = [name for name in names if re.fullmatch(family + r'\d+', name)]
                if len(found) > 1:
                    faults.append(f'a cell has more than one class {family}N: {names}')
            lines = [int(name[1:]) for name in names if re.fullmatch(r'n\d+', name)] or [1]
            blank = [int(name[1:]) for name in names if re.fullmatch(r'b\d+', name)] or [0]
            if any(re.fullmatch(r'n[01]|b0', name) for name in names):
                faults.append(f'a cell has a count class of no lines: {names}')
            # A text has one line more than its forced breaks, anywhere
            # inside it (also inside another span).
            breaks = sum(1 for node in cell.iter() if forced_break(node))
            if lines[0] != breaks + 1:
                faults.append(f'a cell of {lines[0]} lines (its class) has {breaks} forced breaks')
            if blank[0] and not epub:
                faults.append(f'an online cell with the empty lines b{blank[0]}')
            counted.append((lines[0], blank[0]))
        row_lines[row] = max((lines for lines, _ in counted), default=1)
        if counted:
            most = max(lines for lines, _ in counted)
            for lines, blank in counted:
                if epub and lines + blank != most:
                    faults.append(f'a cell of {lines} lines has {blank} empty lines in a row of {most} lines')
        for position, cell in enumerate(row):
            cell_names = classes(cell)
            if cell_names[:1] == ['kr']:
                spanning += 1
                if not epub or position != 0 or cell.get('aria-hidden') != 'true' or cell.get('role') is not None \
                        or local(cell) != 'td':
                    faults.append('a cell td.kr has the wrong form')
                continue
            if local(cell) != want[2] or (cell.get('role') or '').split() != ['cell']:
                faults.append(f'a cell is not {want[2]}[role=cell]')
            if cell_names[:1] != ['k'] or not all(CELL_CLASS.match(name) for name in cell_names[1:]):
                faults.append(f'a cell has the classes {cell_names}')
            # A cell holds one element: its text, or the empty mark.
            if (cell.text or '') or len(cell) != 1 or cell[0].tail:
                faults.append('a cell holds more than its text')
                continue
            content = cell[0]
            if local(content) != 'span' or classes(content) not in (['c'], ['z']):
                faults.append('a cell does not hold span.c or span.z')
            elif classes(content) == ['z']:
                if content.text or len(content):
                    faults.append('an empty cell span.z is not empty')
            else:
                whole = ''.join(html_text(content))
                last = content[-1].tail if len(content) else content.text
                if not whole.strip():
                    faults.append('a cell text span.c without text')
                elif not (last or '').endswith(' ') or (last or '').endswith('  ') or whole[:1] in ' \t\n\r':
                    faults.append(f'a cell text does not end with one space: {whole!r}')
                # The online cell text has white-space: pre-wrap, so each
                # space and line break character shows.
                if re.search(r'[ \t\n\r]{2}|[\t\n\r]', whole):
                    faults.append(f'a cell text has a run of white space: {whole!r}')
                if '\u00a0' in whole:
                    faults.append(f'a cell text has a no-break space: {whole!r}')
                if re.search(r'\| |\A\|', whole):
                    faults.append(f'a cell text has a space after a forced break: {whole!r}')
                # A br ends the text run: a search, a copy and a screen
                # reader lose each phrase across it. The break is span.fb.
                if '<br>' in whole:
                    faults.append(f'a cell text has a br, not a forced break span.fb: {whole!r}')
                for node in content.iter():
                    if forced_break(node) and not empty_break(node):
                        faults.append(f'a forced break is not an empty span.fb: {whole!r}')
    # The cell td.kr: over each Lojban row and the gloss rows after it, or
    # over all word rows of a box with more than one Lojban row.
    if epub:
        lojban = [row for row in words if 'j' in classes(row)]
        expect = []
        if len(lojban) > 1:
            expect = [(words[0], len(words))]
        else:
            for index, row in enumerate(words):
                if 'j' not in classes(row):
                    continue
                count = 1
                while index + count < len(words) and 'j' not in classes(words[index + count]):
                    count += 1
                if count > 1:
                    expect.append((row, count))
        got = [(row, int(row[0].get('rowspan', '0'))) for row in words if len(row) and classes(row[0])[:1] == ['kr']]
        if got != expect or spanning != len(expect):
            faults.append(f'the cells td.kr span {[count for _, count in got]}, expected {[count for _, count in expect]}')
        else:
            # The lines of the rows come from the forced breaks of their
            # cells, as for the room classes.
            for row, count in got:
                spanned = words[words.index(row):words.index(row) + count]
                faults += kr_faults(row[0], count, sum(row_lines.get(other, 1) - 1 for other in spanned))
    if any(a == 'g' and b == 'j' for a, b in zip(kinds, kinds[1:])):
        faults.append('a box holds more than one printed line')
    faults += derived_classes(ix, words, row_lines, epub)
    for node in ix.iter():
        if set(classes(node)) & {'interlinear-gloss', 'interlinear-gloss-itemized'}:
            faults.append('an element of a box keeps the class of an interlinear table')
    return faults


def derived_classes(ix, words, row_lines, epub):
    """The faults of the classes that the build derives from the cells: the
    room of each word row (dI-A: I rows and A lines above it; eJ-B: J rows
    below it, and B lines below its first line), the width of each column
    (wN, the same in each row), and the width group of the box (mN, the
    widest column in ch, rounded up). The lines of a row come from the
    forced breaks of its cells (check_box)."""
    faults = []
    lines = [row_lines.get(row, 1) for row in words]
    for index, row in enumerate(words):
        want = set()
        if index:
            want.add(f'd{index}-{sum(lines[:index])}')
        below = (len(words) - 1 - index, sum(lines[index + 1:]) + lines[index] - 1)
        if below != (0, 0):
            want.add(f'e{below[0]}-{below[1]}')
        have = {name for name in classes(row) if ROOM_CLASS.match(name)}
        if have != want:
            faults.append(f'word row {index + 1} has the room classes {sorted(have)}, its lines give {sorted(want)}')
    single = 's' in classes(ix)
    columns = {}
    for row in words:
        for column, cell in enumerate(cell for cell in row if 'k' in classes(cell)):
            found = [int(name[1:]) for name in classes(cell) if re.fullmatch(r'w\d+', name)]
            if single and found:
                faults.append('a cell of a box of one row has a width class')
            elif not single and len(found) != 1:
                faults.append(f'a cell of a box of several rows has the width classes {found}')
            columns.setdefault(column, set()).update(found)
    for column, found in sorted(columns.items()):
        if len(found) > 1:
            faults.append(f'column {column + 1} has the width classes {sorted(found)}, not one')
    groups = [int(name[1:]) for name in classes(ix) if re.fullmatch(r'm\d+', name)]
    widest = max((width for found in columns.values() for width in found), default=None)
    want = [] if single or widest is None else [-(-widest // WIDTH_STEPS_PER_CH)]
    if groups != want:
        faults.append(f'the box has the width group {groups}, its widest column gives {want}')
    # An ePub box of several rows has one size class of each family of the
    # switch (g, h, k). Their numbers come from the generator's model of the
    # other rows, which this check does not repeat.
    families = sorted(name[0] for name in classes(ix) if re.fullmatch(r'[ghk]\d+-\d+', name))
    if epub and families != ([] if single else ['g', 'h', 'k']):
        faults.append(f'the box has the size class families {families}')
    return faults


# The rule families that the generator writes for the classes that the
# examples use: the width of a column, the margins of the empty lines (plain,
# and for each pair of width and count), the room of a row, and the rules of
# a switch group.
GROUP = r'\.(?:m\d+|[ghk]\d+-\d+)'
# The rule of the top padding of a td.kr of class ptN, in the Kindle block.
KR_PADDING_RULE = 'table.ix tr.r > td.kr'
RULE_FAMILIES = re.compile(r'\A(?:\.ix \.k\.w\d+|\.ix \.k(?:\.w\d+)?\.b\d+::after|table\.ix tr\.r > td\.kr\.pt\d+'
                           r'|\.ix(?:\.ix)?(?:' + GROUP + r')? \.r\.[de]\d+-\d+ > \.k(?:\.n\d+)?'
                           r'|\.ix(?:\.ix)?' + GROUP + r' (?:\.r\.f|\.k)|\.ix\.m\d+)\Z')


def box_needs(ix, epub):
    """The rules that a box needs, from its classes: a list of (block, selector)
    pairs, where block is the list of at-rules around the rule."""
    first = (('media', 'screen'),) if epub else (('media', ONLINE_MEDIA),)
    switch = {'g': first, 'h': (('media', SWITCH_MEDIA[0]),), 'k': (('media', SWITCH_MEDIA[1]),)}
    needs, rooms = [], []
    for row in box_rows(ix):
        if 'r' not in classes(row):
            continue
        # The top padding of a td.kr, in the Kindle block.
        if epub and len(row) and classes(row[0])[:1] == ['kr']:
            needs += [((('media', 'amzn-kf8'),), f'{KR_PADDING_RULE}.{name}') for name in classes(row[0])[1:]]
        below = None
        for name in classes(row):
            if ROOM_CLASS.match(name):
                rooms.append(f'.r.{name} > .k')
                below = name if name.startswith('e') else below
        for cell in row:
            names = classes(cell)
            if 'k' not in names:
                continue
            width = next((name for name in names if re.fullmatch(r'w\d+', name)), None)
            for name in names:
                if re.fullmatch(r'w\d+', name):
                    needs.append((first, f'.ix .k.{name}'))
                elif re.fullmatch(r'n\d+', name) and below:
                    rooms.append(f'.r.{below} > .k.{name}')
                elif re.fullmatch(r'b\d+', name):
                    # The margins: the plain form, and the form of the
                    # width, which moves the generated line back over the
                    # last text line when the rows stand below each other.
                    needs.append((first, f'.ix .k.{name}::after'))
                    if width:
                        needs.append((first, f'.ix .k.{width}.{name}::after'))
                    if epub:
                        needs.append(((('media', 'not amzn-kf8'),), f'.ix .k.{name}::after'))
    needs += [(first, f'.ix {room}') for room in rooms]
    for name in classes(ix):
        if re.fullmatch(r'm\d+', name):
            needs.append((first, f'.ix.{name}'))
            box, block = (f'.ix.ix.{name}', (('supports', '(display: flex)'), ('media', 'screen'))) if epub else (f'.ix.{name}', first)
        elif re.fullmatch(r'[ghk]\d+-\d+', name):
            box, block = f'.ix.{name}', switch[name[0]]
        else:
            continue
        needs += [(block, f'{box} {part}') for part in ['.r.f', '.k'] + rooms]
    return needs


def rule_index(css):
    """The count of rules for each (block, selector part) of a stylesheet."""
    index = Counter()
    for rule, where in all_rules(rule_list(css)):
        for part in text(rule.prelude).split(','):
            index[(tuple(where), part.strip())] += 1
    return index


def family_faults(needs, index):
    """The faults of the rule families against the rules that the examples
    need: each needed rule exists once, and no rule of a family is left
    that no example needs. needs maps each needed rule to the first example
    that needs it."""
    faults = []
    for (block, part), where in needs.items():
        count = index[(block, part)]
        heads = ''.join(f'@{kind} {prelude} ' for kind, prelude in block)
        if count != 1:
            faults.append(f'{heads}{part}: {count} rules, not one; {where} needs it')
    for (block, part), count in index.items():
        if RULE_FAMILIES.match(part) and (block, part) not in needs:
            heads = ''.join(f'@{kind} {prelude} ' for kind, prelude in block)
            faults.append(f'{heads}{part}: a rule that no example needs')
    return faults


def in_table_cell(ix, parents):
    node = parents.get(ix)
    while node is not None:
        if local(node) in ('td', 'th'):
            return True
        node = parents.get(node)
    return False


def check_caption_blocks(root, page, build, rules, edition='epub'):
    """The blocks of a caption list in the ePub: div.rfl > div.rfr > (div.rfh,
    div.rfd), in the order of the rows of the table on the online page of the
    same name, with the same text."""
    faults = []
    lists = [node for node in root.iter() if local(node) == 'div' and 'rfl' in classes(node)]
    if page == CAPTIONS_PAGE and len(lists) != 1:
        faults.append(f'{len(lists)} caption lists, expected 1')
    for found in lists:
        for cls in ('rfl', 'rfr', 'rfh', 'rfd'):
            if cls not in rules:
                faults.append(f'the class {cls} has no rule')
        items = list(found)
        shape = [[(local(part), classes(part)) for part in item] for item in items]
        if any(local(item) != 'div' or classes(item) != ['rfr'] for item in items) or \
                any(parts != [('div', ['rfh']), ('div', ['rfd'])] for parts in shape):
            faults.append('a caption list is not div.rfl > div.rfr > (div.rfh, div.rfd)')
            continue
        # The ruby ePub turns most boxes into ruby paragraphs.
        with_box = sum(1 for item in items if examples_of(item[1]))
        count = sum(len(examples_of(item[1])) for item in items)
        if page == CAPTIONS_PAGE and (len(items), with_box, count) != (CAPTION_ROWS, CAPTION_BOX_ROWS, CAPTION_BOXES):
            faults.append(f'{len(items)} captions, {with_box} with a box, {count} boxes, '
                          f'expected {CAPTION_ROWS}, {CAPTION_BOX_ROWS} and {CAPTION_BOXES}')
        online = build / 'xhtml_section_chunks' / page if build else None
        if online and online.is_file():
            other = ElementTree.parse(online).getroot()
            outer = [node for node in other.iter() if local(node) == 'div' and 'rfo' in classes(node)]
            rows = [row for node in outer for row in node.iter() if local(row) == 'tr' and not classes(row)]
            words = lambda node: ' '.join(''.join(node.itertext()).split())
            if [words(item[0]) for item in items] != [words(row[0]) for row in rows]:
                faults.append('the labels of the caption list differ from the online table')
    return faults


EDITIONS = ('xhtml_no_chunks', 'xhtml_section_chunks', 'epub', 'epub-tables', 'epub-ruby')
# The ePub editions have the same markup for a box. The main ePub (epub)
# joins the split examples, as the online HTML does. The table ePub
# (epub-tables) keeps each printed line a box of its own. The ruby ePub
# (epub-ruby) joins each example that ruby can hold and turns it into ruby
# paragraphs, and keeps each other example as the table ePub does.
EPUB_EDITIONS = ('epub', 'epub-tables', 'epub-ruby')
RUBY_EDITION = 'epub-ruby'


def base_of(base, name):
    """The folder of the base build to compare an edition with: the same
    edition, or the main ePub for the table or ruby ePub of a base build
    that has none yet."""
    if name in ('epub-tables', RUBY_EDITION) and not (base / name).is_dir():
        return base / 'epub'
    return base / name


def check_markup(build, base=None):
    faults = []
    present = [name for name in EDITIONS if (build / name).is_dir()]
    # A run that checks nothing must not pass.
    if not present:
        faults.append(f'{build}: no edition to check ({", ".join(EDITIONS)})')
    # Each edition of the build needs its base, so that a requested
    # comparison is never skipped.
    if base is not None:
        for name in present:
            if not base_of(base, name).is_dir():
                faults.append(f'{name}: the base {base} has no {name} to compare with')
    for name in present:
        folder = build / name
        epub = name in EPUB_EDITIONS
        css = (folder / 'final.css').read_text(encoding='utf-8')
        rules = selector_classes(css)
        needs = {}
        count = plain = spanned = ruby_count = 0
        for path, root in pages(folder):
            where = f'{name}/{path.relative_to(folder)}'
            parents = {child: parent for parent in root.iter() for child in parent}
            for table in interlinear_tables(root):
                if word_rows(table):
                    plain += 1
                    faults.append(f'{where}: a table with word rows has no layout')
            for ix in boxes(root):
                count += 1
                label = example_label(ix, parents)
                for node in ix.iter():
                    # MathML keeps its own style attributes (mtd in an
                    # equation row), which the base has too.
                    if node.get('style') is not None and node.tag.startswith(XHTML):
                        faults.append(f'{where}: {label}: a style attribute in an example')
                for node in layout_nodes(ix):
                    for cls in classes(node):
                        if cls not in rules:
                            faults.append(f'{where}: {label}: class {cls} has no rule')
                faults += [f'{where}: {label}: {fault}' for fault in check_box(ix, epub)]
                for need in box_needs(ix, epub):
                    needs.setdefault(need, f'{where}: {label}')
                spanned += sum(1 for row in box_rows(ix) if len(row) and classes(row[0])[:1] == ['kr'])
                # The wrapper and the boxes around it: rfw on the wrapper,
                # rfe on a div.example (the ePub only), rfo on a
                # div.informaltable or div.table.
                wrapper = parents.get(ix)
                if wrapper is None or local(wrapper) != 'div' or not {'informaltable', 'rfw'} <= set(classes(wrapper)):
                    faults.append(f'{where}: {label}: a box is not in a wrapper div.informaltable.rfw')
                    continue
                for cls in classes(wrapper):
                    if cls not in rules and cls not in ('informaltable',):
                        faults.append(f'{where}: {label}: class {cls} has no rule')
                node = parents.get(wrapper)
                while node is not None:
                    names = set(classes(node))
                    if local(node) == 'div' and 'example' in names and ('rfe' in names) != epub:
                        faults.append(f'{where}: {label}: an example around a box has the wrong class rfe')
                    if local(node) == 'div' and names & {'informaltable', 'table'}:
                        if epub:
                            faults.append(f'{where}: {label}: a box inside an outer table in the ePub')
                        elif 'rfo' not in names:
                            faults.append(f'{where}: {label}: an outer table box around a box has no class rfo')
                    if 'rfo' in names and 'rfo' not in rules:
                        faults.append(f'{where}: {label}: the class rfo has no rule')
                    node = parents.get(node)
                # Kindle damages a box inside a table cell.
                if epub and in_table_cell(ix, parents):
                    faults.append(f'{where}: {label}: a box inside a table cell in the ePub')
            if epub:
                faults += [f'{where}: {fault}' for fault in check_caption_blocks(root, path.name, build, rules, name)]
            if name == RUBY_EDITION:
                faults += [f'{where}: {fault}' for fault in ruby_faults(root, rules, parents)]
                ruby_count += sum(1 for node in root.iter() if 'exr' in classes(node))
        # The rules of the classes that the examples use, against the rule
        # families of the stylesheet.
        faults += [f'{name}/final.css: {fault}' for fault in family_faults(needs, rule_index(css))]
        print(f'{name}: {count} boxes with the layout, {plain} left plain, {spanned} cells td.kr, '
              f'{len(needs)} rules of the classes that they use')
        if name == RUBY_EDITION:
            print(f'{name}: {ruby_count} ruby paragraphs, {count} boxes')
            if not ruby_count:
                faults.append(f'{name}: no ruby paragraph')
        elif not count:
            faults.append(f'{name}: no example has the layout')
    # Each edition keeps the pairs of words and glosses: the online pages and
    # the pages of both ePub files of the same name have the same word
    # columns. The main ePub joins as the online HTML does, so its pages have
    # the same boxes as the online pages of the same name.
    for name in EPUB_EDITIONS:
        if name != RUBY_EDITION and (build / 'xhtml_section_chunks').is_dir() and (build / name).is_dir():
            faults += compare_columns(build / 'xhtml_section_chunks', build / name,
                                      f'xhtml_section_chunks against {name}', same_pages=False)
    if (build / 'xhtml_section_chunks').is_dir() and (build / 'epub').is_dir():
        faults += compare_boxes(build / 'xhtml_section_chunks', build / 'epub', 'xhtml_section_chunks against epub')
    # The ruby ePub joins an example that becomes ruby, as the online HTML
    # does, and keeps an example that stays a table as the table ePub does.
    if (build / RUBY_EDITION).is_dir():
        if (build / 'xhtml_section_chunks').is_dir() and (build / 'epub-tables').is_dir():
            faults += compare_ruby(build / 'xhtml_section_chunks', build / RUBY_EDITION, build / 'epub-tables',
                                   f'{RUBY_EDITION} against xhtml_section_chunks and epub-tables')
        else:
            faults.append(f'{RUBY_EDITION}: the comparison needs xhtml_section_chunks and epub-tables')
    if base is not None:
        # The table ePub has the plain tables of the base split into one box
        # for each printed line. The main ePub joins, so it compares by its
        # word columns.
        if (build / 'epub-tables').is_dir() and base_of(base, 'epub-tables').is_dir():
            faults += compare_epub(build / 'epub-tables', base_of(base, 'epub-tables'))
        elif (build / 'epub').is_dir() and (base / 'epub').is_dir() and not (base / 'epub-tables').is_dir():
            faults.append('epub: the main ePub joins, and the base has no table ePub: build epub_tables to compare its tables')
        # The ruby ePub keeps the IDs and links of the base. Its words and
        # glosses are compared with the online pages of the build above.
        for name in present:
            if base_of(base, name).is_dir():
                faults += compare_targets(build / name, base_of(base, name), name)
                if name != RUBY_EDITION:
                    faults += compare_columns(build / name, base_of(base, name), name)
    return faults


def examples_of(node):
    """The boxes and the ruby paragraphs inside a node."""
    return [child for child in node.iter() if 'ix' in classes(child) or
            (local(child) == 'p' and 'exr' in classes(child))]


def ruby_reason(ix):
    """Why a box stays a table in the ruby ePub, or None. The same reasons
    as ruby_reason in interlinear_reflow.rb."""
    rows = unit_rows(ix)
    kinds = [kind for kind, _, _ in rows]
    if any(local(node) == 'math' for kind, _, row in rows if kind != 'other' for node in row.iter()):
        return 'MathML in a word cell'
    if kinds.count('jbo') > 1:
        return 'more than one Lojban row'
    if 'jbo' not in kinds:
        return 'no Lojban row'
    if kinds[0] != 'jbo':
        return 'a row before the Lojban row'
    last = max(index for index, kind in enumerate(kinds) if kind != 'other')
    if 'other' in kinds[:last]:
        return 'a row of full width before a word row'
    if max(ruby_pair_lengths(rows), default=0) > RUBY_PAIR_LIMIT:
        return f'a word or gloss longer than {RUBY_PAIR_LIMIT} characters'
    return None


# A ruby pair cannot break across lines, and Kindle cuts a pair that runs
# past the page. The same limit as RUBY_PAIR_LIMIT in interlinear_reflow.rb.
RUBY_PAIR_LIMIT = 26


def ruby_pair_lengths(rows):
    """The length of each ruby pair of a box: the longer of its word and
    its glosses with " / " between. A column with no gloss has no ruby."""
    def text(cells, column):
        return cell_text(cells[column]) if column < len(cells) else ''
    words = [cells for kind, cells, _ in rows if kind != 'other']
    out = []
    for column in range(max((len(cells) for cells in words), default=0)):
        gloss = ' / '.join(t for t in (text(cells, column) for cells in words[1:]) if t)
        if gloss:
            out.append(max(len(text(words[0], column)), len(gloss)))
    return out


# The space at each end of a ruby text (RUBY_SPACE in interlinear_reflow.rb).
RUBY_SPACE = '\u00a0'


def ruby_faults(root, rules, parents):
    """The ruby markup of a page of the ruby ePub. Kindle delivers the whole
    book as fixed pages if it meets rb with rtc, nested ruby or MathML in
    ruby text, and it drops a line break in ruby text."""
    faults = []
    for node in root.iter():
        name = local(node)
        if name in ('rb', 'rtc'):
            faults.append(f'an element {name}')
        elif name == 'rt' and any(local(inner) == 'br' for inner in node.iter()):
            faults.append('a line break in ruby text')
        elif name == 'ruby':
            inner = [child for child in node.iter() if child is not node]
            if any(local(child) == 'ruby' for child in inner):
                faults.append('ruby inside ruby')
            if any(local(child) == 'math' for child in inner):
                faults.append('MathML in ruby')
            parent = parents.get(node)
            if parent is None or local(parent) != 'p' or 'exr' not in classes(parent):
                faults.append('a ruby element outside a ruby paragraph')
            children = list(node)
            if not children or local(children[-1]) != 'rt' or sum(local(child) == 'rt' for child in children) != 1:
                faults.append('a ruby element without exactly one rt at its end')
                continue
            annotation = children[-1]
            # The word stands in one span.b, which does not break across
            # lines (Chromium breaks a pair at a space or hyphen inside it).
            if len(children) != 2 or local(children[0]) != 'span' or classes(children[0]) != ['b'] or \
                    (node.text or '').strip() or (children[0].tail or '').strip():
                faults.append('a ruby element without its word in exactly one span.b')
            if annotation.get('lang') != 'en' or annotation.get(XML_LANG) != 'en':
                faults.append('an rt without lang and xml:lang en')
            if len(annotation) != 1 or local(annotation[0]) != 'span' or classes(annotation[0]) != ['g'] or \
                    (annotation.text or '').strip() or (annotation[0].tail or '').strip():
                faults.append('an rt without exactly one span.g')
            if not ''.join(annotation.itertext()).strip():
                faults.append('an empty ruby text')
            # A no-break space at each end keeps two glosses apart in Apple
            # Books, where a gloss can reach over the space between pairs.
            gloss = ''.join(annotation.itertext())
            if not (gloss.startswith(RUBY_SPACE) and gloss.endswith(RUBY_SPACE)) or \
                    gloss[1:-1].startswith(RUBY_SPACE) or gloss[1:-1].endswith(RUBY_SPACE):
                faults.append('a ruby text without exactly one no-break space at each end')
    for node in root.iter():
        names = classes(node)
        if 'exr' in names:
            rubies = [child for child in node if local(child) == 'ruby']
            if local(node) != 'p' or names not in (['exr'], ['exr', 'exw']):
                faults.append(f'a ruby paragraph {local(node)} of class {" ".join(names)}')
            elif ('exw' in names) != (not rubies):
                faults.append('a ruby paragraph with the class exw and ruby, or with neither')
            if node.get('lang') != 'jbo' or node.get(XML_LANG) != 'jbo':
                faults.append('a ruby paragraph without lang and xml:lang jbo')
            for cls in names + (['b', 'g'] if rubies else []):
                if cls not in rules:
                    faults.append(f'the class {cls} has no rule')
        if 'exx' in names:
            parent = parents.get(node)
            siblings = list(parent) if parent is not None else []
            before = siblings[siblings.index(node) - 1] if siblings.index(node) > 0 else None
            if local(node) != 'div' or names != ['exx'] or before is None or \
                    not ((local(before) == 'p' and 'exr' in classes(before)) or
                         (local(before) == 'div' and classes(before) == ['exx'])):
                faults.append('a block div.exx that does not follow a ruby paragraph')
            if 'exx' not in rules:
                faults.append('the class exx has no rule')
        # The classes of the layout of a box stay only where a box stands.
        if local(node) == 'div' and {'rfw', 'rfe'} & set(names) and not any('ix' in classes(child) for child in node.iter()):
            faults.append(f'a div of class {" ".join(names)} without a box')
        # An example is ruby or tables, never both.
        if 'example' in names and any('exr' in classes(child) for child in node.iter()) and \
                any('ix' in classes(child) for child in node.iter()):
            faults.append(f'{node.get("id") or "an example"}: an example with ruby paragraphs and boxes')
        if 'rfk' in names:
            faults.append('the class rfk of the step is left in the page')
    return faults


def nospace(value):
    return ''.join(value.split())


def base_text(node):
    """The text of a node without its ruby text."""
    out = [node.text or '']
    for child in node:
        if local(child) != 'rt':
            out.append(base_text(child))
        out.append(child.tail or '')
    return ''.join(out)


def ruby_expected(ix):
    """What the ruby paragraph of a box holds: its words without white
    space, each word that has a gloss with its glosses (joined by a
    slash), and the texts of its rows of full width."""
    rows = unit_rows(ix)
    jbo = next(cells for kind, cells, _ in rows if kind == 'jbo')
    glosses = [cells for kind, cells, _ in rows if kind == 'gloss']
    words, pairs = [], []
    for column in range(max([len(jbo)] + [len(cells) for cells in glosses])):
        word = nospace(cell_text(jbo[column])) if column < len(jbo) else ''
        gloss = [nospace(cell_text(cells[column])) for cells in glosses if column < len(cells)]
        gloss = [value for value in gloss if value]
        if not word and not gloss:
            continue
        words.append(word)
        if gloss:
            pairs.append((word, '/'.join(gloss)))
    others = [nospace(''.join(row.itertext())) for kind, _, row in rows if kind == 'other']
    return ''.join(words), pairs, others


def ruby_found(paragraph, parents):
    """What a ruby paragraph holds, in the form of ruby_expected."""
    pairs = []
    for ruby in (child for child in paragraph if local(child) == 'ruby'):
        annotation = next((child for child in ruby if local(child) == 'rt'), None)
        pairs.append((nospace(base_text(ruby)), nospace(''.join(annotation.itertext())) if annotation is not None else ''))
    siblings = list(parents[paragraph])
    others = []
    for node in siblings[siblings.index(paragraph) + 1:]:
        if local(node) != 'div' or classes(node) != ['exx']:
            break
        others.append(nospace(''.join(node.itertext())))
    return nospace(base_text(paragraph)), pairs, others


def ruby_groups(root, parents):
    """The boxes of a page in groups that decide together in the ruby ePub:
    the boxes of one example (a div of class example), or a box outside an
    example with the parts split off it (class rfs) after it. A joined
    continuation outside an example is in the box that it joined."""
    groups = []
    for ix in boxes(root):
        node, example = parents.get(ix), None
        while node is not None and example is None:
            if local(node) == 'div' and 'example' in classes(node):
                example = node
            node = parents.get(node)
        last = groups[-1] if groups else None
        if last is not None and ((example is not None and last[0] is example) or
                                 (example is None and last[0] is None and 'rfs' in classes(ix))):
            last[1].append(ix)
        else:
            groups.append([example, [ix]])
    return groups


def cell_bag(ix):
    """The non-empty cell texts of a box, sorted: the same for a joined box
    and the printed lines that it joins."""
    return sorted(text for _, cells in box_texts(ix) for text in cells if text)


def compare_ruby(online, ruby, tables, name):
    """Each example of the ruby ePub against the online page and the table
    ePub. An example in which an online box has a reason to stay a table is
    the boxes of the table ePub for that example, one for each printed
    line, with the same markup. Any other example is one ruby paragraph for
    each online box, with the same words and glosses."""
    faults = []
    online_pages = {path.relative_to(online): root for path, root in pages(online)}
    table_pages = {path.relative_to(tables): root for path, root in pages(tables)}
    compared = converted = kept_boxes = 0
    reasons = Counter()
    for path, root in pages(ruby):
        relative = path.relative_to(ruby)
        other, table_root = online_pages.get(relative), table_pages.get(relative)
        if other is None or table_root is None:
            continue
        online_parents = {child: parent for parent in other.iter() for child in parent}
        parents = {child: parent for parent in root.iter() for child in parent}
        found = examples_of(root)
        table_boxes = boxes(table_root)
        at = taken = 0
        for example, members in ruby_groups(other, online_parents):
            label = example.get('id') if example is not None and example.get('id') else f'the example at box {taken + 1}'
            compared += 1
            # The boxes of the table ePub for each online box: the printed
            # lines that it joins.
            lines = []
            for ix in members:
                want, bag, part = cell_bag(ix), [], []
                while taken < len(table_boxes) and len(bag) < len(want):
                    part.append(table_boxes[taken])
                    bag = sorted(bag + cell_bag(table_boxes[taken]))
                    taken += 1
                if bag != want:
                    faults.append(f'{name}: {relative}: {label}: the table ePub has other cells than the online box')
                    return faults
                lines += part
            reason = next((value for value in map(ruby_reason, members) if value), None)
            if reason:
                reasons[reason] += 1
                kept_boxes += len(lines)
                expected = [ElementTree.tostring(ix) for ix in lines]
                got = [ElementTree.tostring(node) if 'ix' in classes(node) else b'' for node in found[at:at + len(lines)]]
                if got != expected:
                    faults.append(f'{name}: {relative}: {label} stays a table ({reason}), '
                                  'and its boxes are not those of the table ePub')
                at += len(lines)
                continue
            for ix in members:
                node = found[at] if at < len(found) else None
                at += 1
                if node is None or local(node) != 'p' or 'exr' not in classes(node):
                    faults.append(f'{name}: {relative}: {label} has no reason to stay a table, and it is not ruby')
                    break
                converted += 1
                if ruby_found(node, parents) != ruby_expected(ix):
                    faults.append(f'{name}: {relative}: {label}: a ruby paragraph differs from the online box')
                    break
        if at != len(found) or taken != len(table_boxes):
            faults.append(f'{name}: {relative}: {len(found) - at} examples of the ruby page and '
                          f'{len(table_boxes) - taken} boxes of the table ePub are left over')
    kept = ', '.join(f'{number} for {reason}' for reason, number in sorted(reasons.items())) or 'none'
    print(f'{name}: {compared} examples compared, {converted} ruby paragraphs; '
          f'examples kept as tables: {kept}, in {kept_boxes} boxes equal to the table ePub')
    return faults


def box_texts(ix):
    """The rows of a box as their kinds and the texts of their cells. The
    ePub packaging changes the links of glossary words, and it rewrites
    MathML with no white space between its elements, so the comparison of
    two editions reads the text only, without white space."""
    return [(kind, [''.join(cell_text(cell).split()) for cell in cells])
            for kind, cells, _ in unit_rows(ix)]


def compare_boxes(online, epub, name):
    """The main ePub joins as the online HTML does: each page of both has
    the same boxes, in order, with the same rows and cell texts."""
    faults = []
    online_pages = {path.relative_to(online): root for path, root in pages(online)}
    compared = 0
    for path, root in pages(epub):
        relative = path.relative_to(epub)
        other = online_pages.get(relative)
        if other is None:
            continue
        new = [box_texts(ix) for ix in boxes(root)]
        old = [box_texts(ix) for ix in boxes(other)]
        compared += len(old)
        if len(new) != len(old):
            faults.append(f'{name}: {relative}: {len(new)} boxes, the online page has {len(old)}')
            continue
        for index, (a, b) in enumerate(zip(new, old)):
            if a != b:
                faults.append(f'{name}: {relative}: box {index + 1} differs from the online box')
                break
    print(f'{name}: {compared} boxes compared')
    return faults


def example_label(node, parents):
    while node is not None:
        if node.get('id') and 'example' in classes(node):
            return node.get('id')
        node = parents.get(node)
    return 'an example'


def canon_rows(unit):
    """A canonical form of the rows of a box or a plain table, without the
    layout markup: for each row its kind, language and the canonical form
    of each cell."""
    out = []
    for kind, cells, row in unit_rows(unit):
        if kind == 'other':
            content = cells[0] if len(cells) == 1 else row
            out.append(('other', canon_content(content)))
        else:
            out.append((kind, row.get('lang'), row.get(XML_LANG), [canon_content(cell) for cell in cells]))
    return out


def canon_content(cell):
    """The content of a cell: the text and the inline elements, without the
    wrapper span.c or span.z, the forced breaks, and white space. A
    paragraph and a span are the same here (an itemized cell), and an empty
    element shows nothing."""
    def canon(node):
        tag = local(node)
        tag = 'span' if tag == 'p' else tag
        names = [name for name in classes(node)]
        attrs = sorted((k, v) for k, v in node.attrib.items() if k != 'class')
        return [tag, names, attrs, children(node)]

    def children(node):
        kids = []
        if node.text:
            kids.append(node.text)
        for child in node:
            if empty_break(child):
                pass
            elif local(child) in ('span', 'div') and classes(child) in (['c'], ['z']):
                kids.extend(children(child))
            else:
                part = canon(child)
                # An empty span or paragraph (an empty itemized cell) shows
                # nothing.
                if part[3] or part[0] != 'span' or part[2]:
                    kids.append(part)
            if child.tail:
                kids.append(child.tail)
        merged = []
        for kid in kids:
            if isinstance(kid, str) and merged and isinstance(merged[-1], str):
                merged[-1] += kid
            else:
                merged.append(kid)
        merged = [' '.join(k.split()) if isinstance(k, str) else k for k in merged]
        return [k for k in merged if k != '']
    return children(cell)


def cell_text(cell):
    return ' '.join(''.join(cell.itertext()).split())


def page_columns(root):
    """The word columns of a page, in order: for each printed line of each
    example, for each cell position, the texts of its word rows. A row
    shorter than its line gives an empty text. A printed line is a run of
    Lojban rows and the gloss rows after it."""
    out = []
    for unit in examples(root):
        lines = []
        for kind, cells, _ in unit_rows(unit):
            if kind == 'other':
                continue
            if not lines or (kind == 'jbo' and lines[-1][-1][0] == 'gloss'):
                lines.append([])
            lines[-1].append((kind, [cell_text(c) for c in cells]))
        for line in lines:
            width = max(len(cells) for _, cells in line)
            for i in range(width):
                out.append(tuple(cells[i] if i < len(cells) else '' for _, cells in line))
    return out


def compare_columns(head, base, name, same_pages=True):
    """Each output keeps the pairs of words and glosses of the base: the
    join, the split and the padding may change the tables, not the columns."""
    faults = []
    base_pages = {path.relative_to(base): root for path, root in pages(base)}
    head_pages = {path.relative_to(head): root for path, root in pages(head)}
    # Against a base, a page on one side only is a fault, so that no page
    # drops out of the comparison. Two editions have other pages.
    if same_pages and set(head_pages) != set(base_pages):
        faults.append(f'{name}: the pages differ from the base: {sorted(map(str, set(head_pages) ^ set(base_pages)))[:5]}')
    compared = 0
    for relative, root in sorted(head_pages.items()):
        path = head / relative
        other = base_pages.get(relative)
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
    """Each base table equals the boxes that replace it: one box, or the
    boxes of its printed lines after a split, in order."""
    faults = []
    head_pages = {path.relative_to(head): root for path, root in pages(head)}
    base_pages = {path.relative_to(base): root for path, root in pages(base)}
    if set(head_pages) != set(base_pages):
        faults.append(f'epub: the pages differ: {sorted(set(head_pages) ^ set(base_pages))[:5]}')
    compared = 0
    for name in sorted(set(head_pages) & set(base_pages)):
        new = [canon_rows(unit) for unit in examples(head_pages[name])]
        old = [canon_rows(unit) for unit in examples(base_pages[name])]
        at = 0
        for index, rows in enumerate(old):
            compared += 1
            got = []
            while at < len(new) and len(got) < len(rows):
                got += new[at]
                at += 1
            if got != rows:
                faults.append(f'epub/{name}: table {index + 1} differs from the base')
                break
        else:
            if at != len(new):
                faults.append(f'epub/{name}: {len(new) - at} examples more than the base')
    print(f'epub: {compared} interlinear tables compared with the base')
    return faults


def compare_targets(head, base, name):
    """The same IDs and links as the base, with their counts: each ID, and
    each internal link as its page, destination and text. The comparison
    counts and does not order them, so a join of lines, which moves cells,
    passes, but a duplicated or lost ID and a link to another destination
    fail."""
    def collect(folder):
        ids, links = Counter(), Counter()
        for path, root in pages(folder):
            page = path.relative_to(folder).as_posix()
            for node in root.iter():
                if node.get('id'):
                    ids[(page, node.get('id'))] += 1
                href = node.get('href')
                if href and '#' in href and not href.startswith(('http:', 'https:')):
                    links[(page, href, ' '.join(''.join(node.itertext()).split()))] += 1
        return ids, links

    def differ(new, old):
        lost, extra = old - new, new - old
        return lost, extra, sorted(set(lost) | set(extra))[:3]
    new_ids, new_links = collect(head)
    old_ids, old_links = collect(base)
    faults = []
    duplicated = sorted(key for key, n in new_ids.items() if n > 1 and old_ids[key] < n)
    if duplicated:
        faults.append(f'{name}: IDs that occur more often than in the base: {duplicated[:3]}')
    lost, extra, sample = differ(new_ids, old_ids)
    if lost or extra:
        faults.append(f'{name}: IDs differ: {sum(lost.values())} lost, {sum(extra.values())} new, for example {sample}')
    lost, extra, sample = differ(new_links, old_links)
    if lost or extra:
        faults.append(f'{name}: links differ in destination, text or count: {sum(lost.values())} lost, '
                      f'{sum(extra.values())} new, for example {sample}')
    print(f'{name}: {sum(new_ids.values())} IDs and {sum(new_links.values())} links compared with the base')
    return faults


# Self-test of the css check.

def first_padding_without_important(css):
    return re.sub(r'(\.ix \.k \{[^}]*?padding: [^;]*?) !important;', r'\1;', css, count=1)


# The pointer rule of the cell text, an anchor for the mutations of the text.
TEXT_RULE = '.ix .k > .c { pointer-events: auto; }'
TEXT_RULE_EPUB = TEXT_RULE
CAPTIONS_KEEP = '    div.rfl .ix.ix.ix { break-inside: avoid; page-break-inside: avoid; }\n'


def swap_portrait_blocks(css):
    """The block of the size family h and the block of k, in the other order."""
    h = re.search(r'^@media screen and \(orientation: portrait\) \{\n.*?^\}\n', css, flags=re.M | re.S)
    k = re.search(r'^@media screen and \(orientation: portrait\) and \(max-device-width: 500px\) \{\n.*?^\}\n', css, flags=re.M | re.S)
    if not h or not k or h.end() > k.start():
        return css
    return css[:h.start()] + k.group() + css[h.end():k.start()] + h.group() + css[k.end():]


def group_widths(css, epub):
    """.ix .k.w25 and .ix .k.w52 in one rule, with the value of w52."""
    value = 'max(calc(5.2ch + 0.8em + 2px), 0px)' if epub else 'calc(5.2ch + 0.8em + 2px)'
    css = re.sub(r'^ *\.ix \.k\.w25 \{[^}]*\}\n', '', css, count=1, flags=re.M)
    return re.sub(r'^( *)\.ix \.k\.w52 \{[^}]*\}', rf'\1.ix .k.w25, .ix .k.w52 {{ width: {value}; }}', css, count=1, flags=re.M)


# The rule of the forced break, as the generator writes it.
BREAK_TEXT = BREAK_RULE + ' { content: "\\A"; content: "\\A" / ""; white-space: pre; }'

MUTATIONS = [
    # The top padding of td.kr: in the Kindle block, with the value of its
    # class.
    ('the padding of td.kr with another value', lambda c: c.replace(
        'td.kr.pt438 { padding-top: 4.38em !important;', 'td.kr.pt438 { padding-top: 4em !important;', 1)),
    # Its em space is wider than a no-break space, so it has no side padding
    # (a wider cell shows less of the last word of a table in Kindle).
    ('a padded td.kr with side padding', lambda c: c.replace(
        'td.kr.pt438 { padding-top: 4.38em !important; padding-left: 0 !important; padding-right: 0 !important; }',
        'td.kr.pt438 { padding-top: 4.38em !important; }', 1)),
    ('the padding of td.kr outside the Kindle block', lambda c: c.replace(
        '  table.ix tr.r > td.kr.pt438 { padding-top: 4.38em !important; padding-left: 0 !important; padding-right: 0 !important; }\n', '', 1).replace(
        '.ix .kr { display: none; }\n', '.ix .kr { display: none; }\ntable.ix tr.r > td.kr.pt438 { padding-top: 4.38em !important; padding-left: 0 !important; padding-right: 0 !important; }\n', 1)),
    # The three ePub guards.
    ('a length outside max()', lambda c: re.sub(r'width: max\((calc\([^;]*?\)), 0px\);', r'width: \1;', c, count=1)),
    ('a padding without !important', first_padding_without_important),
    ('content outside @media not amzn-kf8', lambda c: c.replace(
        '@media not amzn-kf8 {\n  .ix.ix::after { content: ""; display: block; clear: both; }\n}\n', '', 1).replace(
        '  .ix .r, .ix .k {', '  .ix.ix::after { content: ""; display: block; clear: both; }\n  .ix .r, .ix .k {', 1)),
    # The blocks.
    ('first block not @media screen', lambda c: c.replace('@media screen {\n  div.rfw.rfw', '@media all {\n  div.rfw.rfw', 1)),
    ('a rule in @media not amzn-kf8', lambda c: c.replace('@media not amzn-kf8 {\n', '@media not amzn-kf8 {\n  .ix .r { float: left; }\n', 1)),
    ('the Kindle block not last', lambda c: c + '.ix .kr { display: none; }\n'),
    # The KOReader block.
    ('no KOReader block', lambda c: c[:c.index('@media (-cr-max-cre-dom-version')]),
    ('the KOReader block before the Kindle block', lambda c: (lambda i, j: c[:j] + c[i:] + c[j:i])(
        c.index('@media (-cr-max-cre-dom-version'), c.index('@media amzn-kf8 {'))),
    ('no KOReader cell rule', lambda c: c.replace(
        '  table.ix.ix > tbody > tr.r > td.k { display: table-cell;', '  table.ix.ix > tbody > tr.r > td.k {', 1)),
    ('a KOReader length in max()', lambda c: c.replace(
        'tr.x > td { display: table-cell; padding: 0.2em 0.4em;', 'tr.x > td { display: table-cell; padding: max(0.2em, 0px) 0.4em;', 1)),
    ('the KOReader feature in another block', lambda c: c.replace(
        '@media screen and (orientation: portrait) {', '@media screen and (-cr-max-cre-dom-version: 99999999) {', 1)),
    # The copy rule and the comment rule.
    ('pre-wrap in the ePub', lambda c: c.replace(
        '  .ix .r, .ix .k {', '  .ix .k > .c { white-space: pre-wrap; }\n  .ix .r, .ix .k {', 1)),
    ('no comment rule', lambda c: c.replace('  .ix .k > .c .comment { font-size: inherit; font-style: inherit; }\n', '', 1)),
    ('no Kindle rule for td.kr', lambda c: c.replace(f'  {KR_RULE} {{ display: table-cell; }}\n', '', 1)),
    ('no hidden td.kr', lambda c: c.replace('.ix .kr { display: none; }\n', '', 1)),
    ('no top-level table rule', lambda c: c.replace(
        'table.ix { display: block; border-collapse: separate; border-spacing: 0; width: auto; }\n', '', 1)),
    ('no clearing rule', lambda c: c.replace('  .ix.ix::after { content: ""; display: block; clear: both; }\n', '', 1)),
    ('no pointer rule', lambda c: c.replace('  .ix .r, .ix .k { pointer-events: none; }\n', '', 1)),
    ('no page break rule', lambda c: c.replace(
        '    div.rfe.rfe, div.rfe > div.example-contents, div.rfw.rfw, .ix.ix.ix { break-inside: auto; page-break-inside: auto; }\n', '', 1)),
    ('no keep rule for the captions page', lambda c: c.replace(CAPTIONS_KEEP, '', 1)),
    ('the captions keep rule before the page break rule', lambda c: c.replace(CAPTIONS_KEEP, '', 1).replace(
        '    div.rfe.rfe, div.rfe > div.example-contents,', CAPTIONS_KEEP + '    div.rfe.rfe, div.rfe > div.example-contents,', 1)),
    ('a captions keep rule that lets the examples break', lambda c: c.replace(
        CAPTIONS_KEEP, CAPTIONS_KEEP.replace('break-inside: avoid; page-break-inside: avoid;', 'break-inside: avoid; page-break-inside: auto;'), 1)),
    ('attribute selector', lambda c: c.replace('  .ix .r, .ix .k {', '  .ix[class] { color: red; }\n  .ix .r, .ix .k {', 1)),
    ('viewport unit', lambda c: re.sub(r'(clamp\()-100%', r'\1-100vh', c, count=1)),
    ('height feature', lambda c: c.replace('@media screen and (orientation: portrait) {', '@media screen and (min-height: 600px) {', 1)),
    # The boxes around an example.
    ('no example scroll box rule', lambda c: c.replace('  div.rfe.rfe { overflow: clip visible; display: flow-root; }\n', '', 1)),
    # The ePub has no outer table around a box: its rules stay online.
    ('an outer table rule in the ePub', lambda c: c.replace(
        '  div.rfe.rfe { overflow: clip visible;', '  div.rfo.rfo { overflow: visible visible; display: flow-root; }\n  div.rfe.rfe { overflow: clip visible;', 1)),
    ('a Kindle rule of an outer table', lambda c: c.replace(
        '  div.rfe.rfe.rfe {', '  div.rfo.rfo.rfo > table { width: auto; }\n  div.rfe.rfe.rfe {', 1)),
    # The cell is an inline block, and its text stays on the baseline.
    ('a grid cell', lambda c: c.replace('.ix .k { display: inline-block;', '.ix .k { display: inline-block; display: inline-grid; justify-items: stretch;', 1)),
    ('a grid cell without its fallback', lambda c: c.replace('.ix .k { display: inline-block;', '.ix .k { display: inline-grid;', 1)),
    ('a grid alignment of a cell', lambda c: c.replace('.ix .k { display: inline-block;', '.ix .k { display: inline-block; justify-items: stretch;', 1)),
    ('a cell text at the top of its line', lambda c: c.replace(TEXT_RULE_EPUB, TEXT_RULE_EPUB + '\n  .ix .k > .c { vertical-align: top; }', 1)),
    ('a cell text with a smallest width', lambda c: c.replace(TEXT_RULE_EPUB, TEXT_RULE_EPUB + '\n  .ix .k > .c { min-width: max(0px, 0px); }', 1)),
    ('a cell text with a display', lambda c: c.replace(TEXT_RULE_EPUB, '.ix .k > .c { pointer-events: auto; display: block; }', 1)),
    ('a cell text with a display in the Kindle block', lambda c: c.replace('@media amzn-kf8 {\n', '@media amzn-kf8 {\n  .ix .k > .c { display: inline; }\n', 1)),
    ('a cell text that breaks anywhere', lambda c: c.replace(TEXT_RULE_EPUB, '.ix .k > .c { pointer-events: auto; overflow-wrap: anywhere; }', 1)),
    ('a cell text as wide as its content', lambda c: c.replace(TEXT_RULE_EPUB, '.ix .k > .c { pointer-events: auto; justify-self: start; }', 1)),
    ('a cell text with a largest width', lambda c: c.replace(TEXT_RULE_EPUB, '.ix .k > .c { pointer-events: auto; max-width: max(100%, 0px); }', 1)),
    ('a cell child span as a block', lambda c: c.replace(TEXT_RULE_EPUB, TEXT_RULE_EPUB + '\n  .ix .k > span { display: block; }', 1)),
    ('a word break in a part of a cell text', lambda c: c.replace('.ix .k > .c sub {', '.ix .k > .c sub { word-break: break-all;', 1)),
    ('a cell text that breaks anywhere in the KOReader block', lambda c: c.replace('@media (-cr-max-cre-dom-version: 99999999) {\n', '@media (-cr-max-cre-dom-version: 99999999) {\n  span.c { overflow-wrap: anywhere; }\n', 1)),
    # The translation tables at the left.
    ('centered translations', lambda c: c.replace(TRANSLATIONS + ' { margin-left: 0; margin-right: 0; }\n', '', 1)),
    ('centered translations in a section', lambda c: c.replace(
        ', section > div.informaltable > table.interlinear-gloss {', ' {', 1)),
    # The blocks of the picture captions page.
    ('no caption row rule', lambda c: c.replace('div.rfl > div.rfr { margin: 0; padding: 0.4em 0; }\n', '', 1)),
    ('no line between captions', lambda c: c.replace('div.rfl > div.rfr + div.rfr { border-top: 1px dotted grey; }\n', '', 1)),
    ('a spread label', lambda c: c.replace('text-align: left; text-align-last: left; break-after', 'text-align: left; break-after', 1)),
    ('a label apart from its caption', lambda c: c.replace(' break-after: avoid; page-break-after: avoid; }\ndiv.rfl', ' }\ndiv.rfl', 1)),
    ('a spread caption', lambda c: c.replace(
        'div.rfl > div.rfr > div.rfd { margin: 0; text-indent: 0; text-align: left; text-align-last: auto; }',
        'div.rfl > div.rfr > div.rfd { margin: 0; text-indent: 0; text-align: left; }', 1)),
    ('caption rules in a block', lambda c: c.replace(
        'div.rfl > div.rfr + div.rfr { border-top: 1px dotted grey; }\n',
        '@media screen {\n  div.rfl > div.rfr + div.rfr { border-top: 1px dotted grey; }\n}\n', 1)),
    # The tbody of a box (an HTML parser adds one where the markup has none).
    ('no top-level tbody rule', lambda c: c.replace('table.ix > tbody { display: block; display: contents; }\n', '', 1)),
    # A block between the box and its floated rows: WebKit cuts cells at the
    # edge of a page column.
    ('a tbody that makes a box', lambda c: c.replace(
        'table.ix > tbody { display: block; display: contents; }', 'table.ix > tbody { display: block; }', 1)),
    ('a row as a child of the box', lambda c: c.replace(
        'table.ix > tbody { display: block; display: contents; }\n',
        'table.ix > tbody { display: block; display: contents; }\ntable.ix > tr.r { display: block; }\n', 1)),
    ('a row of full width as a child of the box', lambda c: c.replace(
        '.ix > tbody > tr.x, .ix > tbody > tr.x > td {', '.ix > tr.x, .ix > tr.x > td {', 1)),
    ('a KOReader row as a child of the box', lambda c: c.replace(
        '  table.ix.ix > tbody > tr.r { display: table-row;', '  table.ix.ix > tbody > tr.r { display: table-row; }\n  table.ix.ix > tr.r { display: table-row;', 1)),
    ('no KOReader tbody rule', lambda c: c.replace(
        '  table.ix.ix > tbody > tr.r {', '  table.ix.ix > tbody > tr.r { display: table-row; }\n  table.ix.ix > tbody > tr.r {', 1).replace(
        '  table.ix.ix > tbody { display: table-row-group; }\n  table.ix.ix > tbody > tr.r', '  table.ix.ix > tbody > tr.r', 1)),
    ('the tbody values in the wrong order', lambda c: c.replace(
        'table.ix > tbody { display: block; display: contents; }', 'table.ix > tbody { display: contents; display: block; }', 1)),
    ('a spread row of full width', lambda c: c.replace(
        'tr.x > td { display: block; padding: max(0px, 0px) !important; text-align-last: auto; }',
        'tr.x > td { display: block; padding: max(0px, 0px) !important; }', 1)),
    # The lh units of the rooms and the strut.
    ('a room in lh without its em form', lambda c: c.replace(
        'padding-bottom: max(calc(0.2em + calc(5.4em)), 0px) !important; ', '', 1)),
    ('an lh form with another line count', lambda c: c.replace(' * 1lh + ', ' * 1.2lh + ', 1)),
    ('an lh form with two lines', lambda c: c.replace('calc(4 * 1lh + 0.4em)', 'calc(2 * 1lh + 0.4em)', 1)),
    ('a strut of two lines', lambda c: c.replace('height: max(1lh, 0px);', 'height: max(2lh, 0px);', 1)),
    ('a room without its lh form', lambda c: c.replace(
        ' padding-bottom: max(calc(0.2em + calc(calc(4 * 1lh + 0.4em))), 0px) !important;', '', 1)),
    ('a switch room without its lh form', lambda c: re.sub(
        r'( padding-top: max\(calc\(0\.2em \+ clamp\([^;]*1\.65em\)\), 0px\) !important;) padding-top: [^;]*1lh[^;]*;', r'\1', c, count=1)),
    ('a strut in lh without its em form', lambda c: c.replace('height: max(1.25em, 0px); height: max(1lh, 0px);', 'height: max(1lh, 0px);', 1)),
    ('a strut without its lh form', lambda c: c.replace('height: max(1.25em, 0px); height: max(1lh, 0px);', 'height: max(1.25em, 0px);', 1)),
    ('no Kindle wrapper break reset', lambda c: c.replace(' break-inside: avoid; page-break-inside: avoid; }\n  div.rfe.rfe.rfe', ' }\n  div.rfe.rfe.rfe', 1)),
    # Spec test 10: the structure in @supports, a Kindle cell width, and a
    # switch rule without a counterpart.
    ('a width class in @supports', lambda c: c.replace(
        '@supports (display: flex) {\n  @media screen {\n',
        '@supports (display: flex) {\n  @media screen {\n    .ix .k.w25 { width: max(calc(2.5ch + 0.8em + 2px), 0px); }\n', 1)),
    ('a float rule in @supports', lambda c: c.replace(
        '@supports (display: flex) {\n  @media screen {\n',
        '@supports (display: flex) {\n  @media screen {\n    .ix .r { float: left; }\n', 1)),
    ('a cell width in the Kindle block', lambda c: c.replace(
        '@media amzn-kf8 {\n', '@media amzn-kf8 {\n  table.ix tr.r > td { width: 5em; }\n', 1)),
    ('an upright rule without a counterpart', lambda c: c.replace(
        '@media screen and (orientation: portrait) {\n',
        '@media screen and (orientation: portrait) {\n  .ix.h26-1510 .r.j { margin-left: max(1em, 0px); }\n', 1)),
    ('a phone rule without a counterpart', lambda c: c.replace(
        '@media screen and (orientation: portrait) and (max-device-width: 500px) {\n',
        '@media screen and (orientation: portrait) and (max-device-width: 500px) {\n  .ix.k26-1510 .r.g { margin-left: max(1em, 0px); }\n', 1)),
    # The example scroll box, the cell width, and the stacked cells.
    ('a one-value overflow on the wrapper', lambda c: c.replace('overflow: clip visible; min-width: calc(', 'overflow: visible; min-width: calc(', 1)),
    ('the old cell width', lambda c: c.replace('max-width: max(calc(100% + 1px), 0px);', 'max-width: max(100%, 0px);', 1)),
    # A rule of the site that reaches the structure.
    ('white-space outside', lambda c: c.replace('table td {', 'td { white-space: nowrap; }\ntable td {', 1)),
    ('float outside', lambda c: c.replace('table td {', 'div.example-contents .k { float: right; }\ntable td {', 1)),
    # The line height of the text, and the line of the empty mark.
    ('no line height on the text', lambda c: c.replace('  .ix .k > .c { line-height: 0; }\n', '', 1)),
    ('the line height of the row on the text', lambda c: c.replace('.ix .k > .c { line-height: 0; }', '.ix .k > .c { line-height: 1.25em; }', 1)),
    ('a text line height in a later rule', lambda c: c.replace('  .ix .k > .c { pointer-events: auto; }\n', '  .ix .k > .c { pointer-events: auto; }\n  .ix .r.j .k > .c { line-height: normal; }\n', 1)),
    ('no line in the empty mark', lambda c: c.replace('  .ix .k > .z::before { content: "\\200B"; content: "\\200B" / ""; }\n', '', 1)),
    ('a line of the empty mark without alternative text', lambda c: c.replace('.ix .k > .z::before { content: "\\200B"; content: "\\200B" / ""; }', '.ix .k > .z::before { content: "\\200B"; }', 1)),
    ('a line of the empty mark in KOReader', lambda c: c.replace('td.k::after, table.ix.ix > tbody > tr.r > td.k > .z::before { display: none; }', 'td.k::after { display: none; }', 1)),
    # The empty lines of a cell (bN).
    ('no generated empty line', lambda c: re.sub(r'  \.ix \.k\.b3::after \{ content: [^}]*\}\n', '', c, count=1)),
    ('empty lines that keep their height', lambda c: re.sub(r'(\.ix \.k\.b3::after \{ margin-top: [^;]*; margin-top: [^;]*;) margin-bottom: [^;]*; margin-bottom: [^;]*;',
                                                             r'\1', c, count=1)),
    ('empty lines that take back too little', lambda c: c.replace('margin-bottom: max(calc(3 * -1.25em), calc(3 * -1.25em));',
                                                                   'margin-bottom: max(calc(2 * -1.25em), calc(2 * -1.25em));', 1)),
    ('empty lines in KOReader', lambda c: c.replace('table.ix.ix > tbody > tr.r > td.k::after, table.ix.ix > tbody > tr.r > td.k > .z::before {', 'table.ix.ix > tbody > tr.r > td.k > .z::before {', 1)),
    ('empty lines without alternative text', lambda c: c.replace('.ix .k.b3::after { content: "\\200B"; content: "\\200B" / "";', '.ix .k.b3::after { content: "\\200B";', 1)),
    ('empty lines with only the alternative form', lambda c: c.replace('.ix .k.b3::after { content: "\\200B"; content: "\\200B" / "";', '.ix .k.b3::after { content: "\\200B" / "";', 1)),
    ('empty lines without min-height', lambda c: c.replace(' min-height: max(1.25em, 0px); min-height: max(1lh, 0px); }', ' }', 1)),
    # The five margin errors of the review: each must fail.
    ('a switched room of 2 lines for b3', lambda c: re.sub(r'(\.ix \.k\.w25\.b3::after \{ margin-top: max\(calc\(clamp\([^;]*?), 3 \* 1\.25em\)',
                                                           r'\1, 2 * 1.25em)', c, count=1)),
    ('the generated empty line is not a block', lambda c: c.replace('display: block; min-height: max(1.25em, 0px);', 'display: inline; min-height: max(1.25em, 0px);', 1)),
    ('every switched margin-top is the room, without one line less', lambda c: c.replace(') - 1.25em), -1.25em)', ')), -1.25em)').replace(') - 1lh), -1lh)', ')), -1lh)')),
    ('a switch that tests 100% - 0ch', lambda c: re.sub(r'(\.ix \.k\.w25\.b3::after \{[^}]*\})', lambda m: m.group(1).replace('2.5ch', '0ch'), c, count=1)),
    ('every plain margin-bottom takes back one line more', lambda c: re.sub(
        r'(\.ix \.k\.b(\d+)::after \{ margin-top: [^;]*; margin-top: [^;]*; )margin-bottom: max\(calc\(\d+ \* -1\.25em\), calc\(\d+ \* -1\.25em\)\);',
        lambda m: m.group(1) + f'margin-bottom: max(calc({int(m.group(2)) + 1} * -1.25em), calc({int(m.group(2)) + 1} * -1.25em));', c)),
    # The forced break of a long cell text.
    ('no forced break', lambda c: c.replace('\n.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', '\n', 1)),
    ('a forced break without pre', lambda c: c.replace('.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }', '.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }'.replace(' white-space: pre;', ''), 1)),
    ('a forced break without alternative text', lambda c: c.replace('.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }', '.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }'.replace(' content: "\\A" / "";', ''), 1)),
    ('a forced break as a block', lambda c: c.replace('.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }', '.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }'.replace(' }', ' display: block; }'), 1)),
    ('a forced break inside @media not amzn-kf8', lambda c: c.replace('\n.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', '\n', 1)
                                                         .replace('@media not amzn-kf8 {\n', '@media not amzn-kf8 {\n  .ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', 1)),
    ('a forced break inside @media amzn-kf8', lambda c: c.replace('\n.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', '\n', 1)
                                                     .replace('@media amzn-kf8 {\n', '@media amzn-kf8 {\n  .ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', 1)),
    ('a forced break in the first block', lambda c: c.replace('\n.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', '\n', 1)
                                                 .replace('.ix .k > .c { line-height: 0; }', '.ix .k > .c { line-height: 0; }\n  .ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }', 1)),
    ('a second forced break', lambda c: c.replace('\n.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', '\n.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', 1)),
    # A later rule that cancels or changes the forced break, in each block.
    ('a later top-level rule that cancels the white space of the forced break',
     lambda c: c.replace('\n%s\n' % BREAK_TEXT, '\n%s\n.ix .r.g .k > .c .fb::before { white-space: normal; }\n' % BREAK_TEXT, 1)),
    ('a later first-block rule that cancels the white space of the forced break',
     lambda c: c.replace(TEXT_RULE, TEXT_RULE + '\n  .ix .k .fb::before { white-space: normal; }', 1)),
    ('display none on the forced break in the Kindle block',
     lambda c: c.replace('@media amzn-kf8 {\n', '@media amzn-kf8 {\n  table.ix .fb { display: none; }\n', 1)),
    ('content none on the forced break in the KOReader block',
     lambda c: c.replace('@media (-cr-max-cre-dom-version: 99999999) {\n', '@media (-cr-max-cre-dom-version: 99999999) {\n  table.ix.ix span::before { content: none; }\n', 1)),
    ('a later rule in @media not amzn-kf8 that cancels the forced break',
     lambda c: c.replace('@media not amzn-kf8 {\n', '@media not amzn-kf8 {\n  .ix .k > .c *::before { content: ""; }\n', 1)),
    # The values that follow from the class names, and the priority of the
    # margins.
    ('a column width that is not its class', lambda c: c.replace('.ix .k.w25 { width: max(calc(2.5ch', '.ix .k.w25 { width: max(calc(2.4ch', 1)),
    ('a room of 0 lines for d1-1', lambda c: c.replace(
        '  .ix .r.d1-1 > .k { padding-top: max(calc(0.2em + calc(1.65em)), 0px) !important; padding-top: max(calc(0.2em + calc(calc(1 * 1lh + 0.4em))), 0px) !important; }',
        '  .ix .r.d1-1 > .k { padding-top: max(calc(0.2em + calc(0.4em)), 0px) !important; padding-top: max(calc(0.2em + calc(calc(0 * 1lh + 0.4em))), 0px) !important; }', 1)),
    ('the smallest width of m18 at 17ch', lambda c: c.replace('.ix.m18 { min-width: max(calc(18ch', '.ix.m18 { min-width: max(calc(17ch', 1)),
    ('every threshold of the group m18 at 17ch', lambda c: re.sub(r'^( *\.ix\.ix\.m18 .*)$', lambda m: m[1].replace('18ch', '17ch'), c, flags=re.M)),
    ('every rule of the size group g32-1005 at 31ch', lambda c: re.sub(r'^( *\.ix\.g32-1005 .*)$', lambda m: m[1].replace('32ch', '31ch'), c, flags=re.M)),
    ('every rule of the size group h32-1005 at 31ch', lambda c: re.sub(r'^( *\.ix\.h32-1005 .*)$', lambda m: m[1].replace('32ch', '31ch'), c, flags=re.M)),
    ('the height of the size group k26-1760 at 17.5em in one rule', lambda c: c.replace('.ix.k26-1760 .r.f { margin-right: max(clamp(-100%, clamp(-1px, max(26ch - 100%, 17.6em',
                                                                                        '.ix.k26-1760 .r.f { margin-right: max(clamp(-100%, clamp(-1px, max(26ch - 100%, 17.5em', 1)),
    ('!important on the plain margins of b3', lambda c: re.sub(r'^(  \.ix \.k\.b3::after \{ )(margin-top[^}]*)\}',
                                                               lambda m: m[1] + re.sub(r'(margin-(?:top|bottom): [^;]*?);', r'\1 !important;', m[2]) + '}', c, count=1, flags=re.M)),
    # The fixed rules: each value of each block, a rule that the guard can
    # not classify, and the order of the size groups.
    ('the sub rule with line-height normal', lambda c: c.replace('.ix .k > .c sub { line-height: 0; }', '.ix .k > .c sub { line-height: normal; }', 1)),
    ('no sub rule', lambda c: c.replace('  .ix .k > .c sub { line-height: 0; }\n', '', 1)),
    ('a first-block rule with another value', lambda c: c.replace('.ix.s .k { padding-right: max(0.4em, 0px) !important; }', '.ix.s .k { padding-right: max(0.4em, 0px) !important; margin-top: max(0.3em, 0px); }', 1)),
    ('a top-level rule with another value', lambda c: c.replace('table.ix { display: block; border-collapse: separate; border-spacing: 0;', 'table.ix { display: block; border-collapse: separate; border-spacing: 1px;', 1)),
    ('an @supports rule with another value', lambda c: c.replace('div.rfl .ix.ix.ix { break-inside: avoid;', 'div.rfl .ix.ix.ix { break-inside: auto;', 1)),
    ('a rule of @media not amzn-kf8 with another value', lambda c: c.replace('.ix.ix::after { content: ""; display: block; clear: both; }', '.ix.ix::after { content: ""; display: block; clear: left; }', 1)),
    ('a Kindle rule with another value', lambda c: c.replace('border-right: 1px dotted; vertical-align: top; text-align: left; }', 'border-right: 1px dotted; vertical-align: middle; text-align: left; }', 1)),
    ('a KOReader rule with another value', lambda c: c.replace('padding: 0.2em 0.4em; margin: 0; vertical-align: top;', 'padding: 0.2em 0.4em; margin: 0; vertical-align: baseline;', 1)),
    ('a layout rule that the guard cannot classify', lambda c: c.replace(TEXT_RULE, TEXT_RULE + '\n  .ix .k.w25 > .c { width: 1px; }', 1)),
    ('a selector list of a numbered and another selector', lambda c: c.replace(TEXT_RULE, TEXT_RULE + '\n  .ix .k.w25, .ix .k > .c b { line-height: normal; }', 1)),
    ('the blocks of the size groups h and k swapped', swap_portrait_blocks),
    ('.ix .k.w25 and .ix .k.w52 in one rule with the value of w52', lambda c: group_widths(c, True)),
    ('switched empty lines in a later block', lambda c: re.sub(r'(  \.ix \.k\.w25\.b3::after \{[^}]*\}\n)(.*?)(\n@media screen and \(orientation: portrait\) \{\n)',
                                                               r'\2\3\1', c, count=1, flags=re.S)),
]


ONLINE_MUTATIONS = [
    ('online block not for print', lambda c: c.replace('@media screen, print {\n', '@media screen {\n', 1)),
    ('no online pre-wrap', lambda c: c.replace('  .ix .k > .c { white-space: pre-wrap; }\n', '', 1)),
    ('lh units online', lambda c: c.replace('height: 1.25em; }', 'height: 1.25em; height: 1lh; }', 1)),
    ('an online grid cell', lambda c: c.replace('.ix .k { display: inline-block;', '.ix .k { display: inline-block; display: inline-grid; justify-items: stretch;', 1)),
    ('no online line height on the text', lambda c: c.replace('  .ix .k > .c { line-height: 0; }\n', '', 1)),
    ('online empty lines', lambda c: c.replace(TEXT_RULE, TEXT_RULE + '\n  .ix .k.b3::after { content: "\\200B"; display: block; }', 1)),
    ('an online line in the empty mark', lambda c: c.replace(TEXT_RULE, TEXT_RULE + '\n  .ix .k > .z::before { content: "\\200B"; }', 1)),
    ('no online forced break', lambda c: c.replace('  .ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }\n', '', 1)),
    ('an online forced break without alternative text', lambda c: c.replace('.fb::before { content: "\\A"; content: "\\A" / "";', '.fb::before { content: "\\A";', 1)),
    ('a later online rule that cancels the white space of the forced break',
     lambda c: c.replace('  %s\n' % BREAK_TEXT, '  %s\n  .ix .r.g .k > .c .fb::before { white-space: normal; }\n' % BREAK_TEXT, 1)),
    ('an online print rule that hides the forced break', lambda c: c + '\n@media print {\n  .ix .fb { display: none; }\n}\n'),
    ('an online column width that is not its class', lambda c: c.replace('.ix .k.w25 { width: calc(2.5ch', '.ix .k.w25 { width: calc(2.4ch', 1)),
    ('an online room of 0 lines for d1-1', lambda c: c.replace('.ix .r.d1-1 > .k { padding-top: calc(0.2em + calc(1.65em)); }', '.ix .r.d1-1 > .k { padding-top: calc(0.2em + calc(0.4em)); }', 1)),
    ('the online smallest width of m18 at 17ch', lambda c: c.replace('.ix.m18 { min-width: calc(18ch', '.ix.m18 { min-width: calc(17ch', 1)),
    ('every online threshold of the group m18 at 17ch', lambda c: re.sub(r'^( *\.ix\.m18 \..*)$', lambda m: m[1].replace('18ch', '17ch'), c, flags=re.M)),
    ('the online sub rule with line-height normal', lambda c: c.replace('.ix .k > .c sub { line-height: 0; }', '.ix .k > .c sub { line-height: normal; }', 1)),
    ('no online sub rule', lambda c: c.replace('  .ix .k > .c sub { line-height: 0; }\n', '', 1)),
    ('an online math rule with another value', lambda c: c.replace('.ix .k > .c .math-nobreak { margin-top: -0.25em;', '.ix .k > .c .math-nobreak { margin-top: -0.75em;', 1)),
    ('an online rule that the guard cannot classify', lambda c: c.replace(TEXT_RULE, TEXT_RULE + '\n  .ix .k > .c b { line-height: normal; }', 1)),
    ('online .ix .k.w25 and .ix .k.w52 in one rule with the value of w52', lambda c: group_widths(c, False)),
    ('an online flex cell', lambda c: c.replace('.ix .k { display: inline-block;', '.ix .k { display: inline-flex;', 1)),
    ('an online grid alignment', lambda c: c.replace(TEXT_RULE, '.ix .k > .c { pointer-events: auto; justify-self: start; }', 1)),
    ('an online cell text that breaks anywhere', lambda c: c.replace(TEXT_RULE, '.ix .k > .c { pointer-events: auto; overflow-wrap: anywhere; }', 1)),
    ('an online cell child span as a block', lambda c: c.replace(TEXT_RULE, TEXT_RULE + '\n  .ix .k > span { display: block; }', 1)),
    ('an online cell text at the top of its line', lambda c: c.replace(TEXT_RULE, TEXT_RULE + '\n  .ix .k > .c { vertical-align: top; }', 1)),
    ('old one-row padding', lambda c: c.replace('.ix.s .k { padding-right: 0.15em; }', '.ix.s .k { padding-right: 0.4em; }', 1)),
    ('no online comment rule', lambda c: c.replace('  .ix .k > .c .comment { font-size: inherit; font-style: inherit; }\n', '', 1)),
    ('online rule outside the block', lambda c: c + '.ix .k { color: red; }\n'),
    ('the old online cell width', lambda c: c.replace('max-width: calc(100% + 1px);', 'max-width: 100%;', 1)),
    ('no outer table width', lambda c: c.replace('  div.rfo > table { width: calc(100%); }\n', '', 1)),
    ('no wrapper width in a cell', lambda c: c.replace('  div.rfo td div.rfw.rfw { width: calc(0px); min-width: calc(100%); }\n', '', 1)),
    ('an online outer table with stacked rows', lambda c: c.replace('  div.rfo > table { width: calc(100%); }\n', '  div.rfo > table { width: calc(100%); }\n  ' + OUTER_STACK + ' { display: block; }\n', 1)),
]


def first_cell(ix):
    return next(cell for row in box_rows(ix) for cell in row if 'k' in classes(cell))


def cell_with_two_children(ix):
    first_cell(ix).append(ElementTree.Element(XHTML + 'span', {'class': 'z'}))


def cell_with_loose_text(ix):
    first_cell(ix)[0].tail = 'x'


def first_break(ix):
    return next(node for node in ix.iter() if forced_break(node))


def br_break(ix):
    node = first_break(ix)
    node.tag = XHTML + 'br'
    node.attrib.pop('class')


def full_break(ix):
    first_break(ix).text = '-'


def breaks_of(ix):
    return [node for node in ix.iter() if forced_break(node)]


def parent_of(ix, node):
    return next(parent for parent in ix.iter() if node in list(parent))


def lost_breaks(ix):
    """Each forced break deleted, its text kept."""
    for node in breaks_of(ix):
        parent = parent_of(ix, node)
        at = list(parent).index(node)
        if at:
            parent[at - 1].tail = (parent[at - 1].tail or '') + (node.tail or '')
        else:
            parent.text = (parent.text or '') + (node.tail or '')
        parent.remove(node)


def doubled_breaks(ix):
    for node in breaks_of(ix):
        parent = parent_of(ix, node)
        parent.insert(list(parent).index(node), ElementTree.Element(XHTML + 'span', {'class': 'fb'}))


def word_breaks(ix):
    """Each forced break with another class first and a word inside."""
    for node in breaks_of(ix):
        node.set('class', 'extra fb')
        node.text = 'word'


def two_line_classes(ix):
    for node in ix.iter():
        if 'n4' in classes(node):
            node.set('class', node.get('class') + ' n5')
            return


def wrong_room(ix):
    for node in ix.iter():
        if 'e1-4' in classes(node):
            node.set('class', node.get('class').replace('e1-4', 'e1-3'))
            return


def wrong_column_width(ix):
    for node in ix.iter():
        if 'w25' in classes(node):
            node.set('class', node.get('class').replace('w25', 'w26'))
            return


def wrong_width_group(ix):
    ix.set('class', ix.get('class').replace('m18', 'm17'))


def spanning_cell(ix):
    return next(node for node in ix.iter() if classes(node)[:1] == ['kr'])


def kr_with_nbsp(ix):
    spanning_cell(ix).text = '\u00a0'


def kr_wrong_padding(ix):
    spanning_cell(ix).set('class', 'kr pt400')


def kr_without_padding(ix):
    cell = spanning_cell(ix)
    cell.set('class', 'kr')
    cell.text = '\u00a0'


def wrong_empty_lines(ix):
    for node in ix.iter():
        if 'b3' in classes(node):
            node.set('class', node.get('class').replace('b3', 'b2'))
            return


def no_empty_lines(ix):
    for node in ix.iter():
        if 'b3' in classes(node):
            node.set('class', ' '.join(name for name in classes(node) if name != 'b3'))
            return


def move_rows_up(ix):
    body = ix[0]
    ix.remove(body)
    ix.extend(list(body))


def add_second_tbody(ix):
    ix.append(ElementTree.Element(XHTML + 'tbody'))


def classed_tbody(ix):
    ix[0].set('class', 'r')


def row_after_tbody(ix):
    row = ix[0][-1]
    ix[0].remove(row)
    ix.append(row)


# The markup mutations of an ePub box: each must fail check_box.
MARKUP_MUTATIONS = [
    ('rows without a tbody', move_rows_up),
    ('a second tbody', add_second_tbody),
    ('a tbody with a class', classed_tbody),
    ('a row after the tbody', row_after_tbody),
    ('a cell with two children', cell_with_two_children),
    ('a cell with loose text', cell_with_loose_text),
    ('a cell with the wrong count of empty lines', wrong_empty_lines),
    ('a br in place of a forced break', br_break),
    ('a forced break with text', full_break),
    ('a cell without its empty lines', no_empty_lines),
    # The count classes against the forced breaks and the rows.
    ('the forced breaks deleted', lost_breaks),
    ('the forced breaks doubled', doubled_breaks),
    ('each forced break as span.extra.fb with a word', word_breaks),
    ('a cell with two line classes', two_line_classes),
    ('a row with the wrong room class', wrong_room),
    ('a column with two width classes', wrong_column_width),
    ('a box with the wrong width group', wrong_width_group),
    # The cell td.kr over a gloss row of four lines: an em space and pt438.
    ('a td.kr with a no-break space in place of its em space', kr_with_nbsp),
    ('a td.kr with the wrong top padding', kr_wrong_padding),
    ('a td.kr in the form of two rows of one line', kr_without_padding),
]
ONLINE_MARKUP_MUTATIONS = [
    ('the forced breaks deleted', lost_breaks),
    ('the forced breaks doubled', doubled_breaks),
    ('each forced break as span.extra.fb with a word', word_breaks),
    ('a row with the wrong room class', wrong_room),
    ('a box with the wrong width group', wrong_width_group),
]


def markup_self_test():
    failures = []
    for edition in ('epub', 'online'):
        root = ElementTree.fromstring(sample_stylesheet(edition, 'page'))
        (ix,) = boxes(root)
        if check_box(ix, edition == 'epub'):
            failures.append(f'{edition}: the correct box fails: {check_box(ix, edition == "epub")[:3]}')
    # An online cell with empty lines.
    root = ElementTree.fromstring(sample_stylesheet('online', 'page'))
    (ix,) = boxes(root)
    cell = next(node for node in ix.iter() if 'k' in classes(node))
    cell.set('class', cell.get('class') + ' b1')
    if not check_box(ix, False):
        failures.append('markup: an online cell with empty lines: the check accepts it')
    else:
        print(f'rejects (markup): an online cell with empty lines: {check_box(ix, False)[0]}')
    # The box of the main ePub against the online box: the same rows and
    # texts, also when the packaging drops the white space between the
    # elements of a cell, as it does in MathML. A changed word differs.
    (online,) = boxes(ElementTree.fromstring(sample_stylesheet('online', 'page')))
    (epub,) = boxes(ElementTree.fromstring(sample_stylesheet('epub', 'page')))
    for ix, tail in ((online, ' '), (epub, None)):
        (cell,) = next(cells for kind, cells, _ in unit_rows(ix) if kind == 'other')
        for text in ('x', '='):
            ElementTree.SubElement(cell, XHTML + 'span').text = text
            cell[-1].tail = tail
    if box_texts(epub) != box_texts(online):
        failures.append('markup: the ePub box of the sample differs from the online box')
    cell = next(node for node in epub.iter() if 'c' in classes(node) and (node.text or '').strip())
    cell.text = cell.text + 'x'
    if box_texts(epub) == box_texts(online):
        failures.append('markup: an ePub box with a changed word: the comparison accepts it')
    else:
        print('rejects (markup): an ePub box with a changed word')
    # A box inside a table cell, and caption lists of a wrong form.
    root = ElementTree.fromstring(sample_stylesheet('epub', 'page'))
    (ix,) = boxes(root)
    parents = {child: parent for parent in root.iter() for child in parent}
    if in_table_cell(ix, parents):
        failures.append('markup: the box of the sample counts as inside a table cell')
    holder = parents[ix]
    cell = ElementTree.SubElement(ElementTree.SubElement(ElementTree.SubElement(holder, XHTML + 'table'), XHTML + 'tr'), XHTML + 'td')
    holder.remove(ix)
    cell.append(ix)
    parents = {child: parent for parent in root.iter() for child in parent}
    if not in_table_cell(ix, parents):
        failures.append('markup: a box inside a table cell: the check accepts it')
    else:
        print('rejects (markup): a box inside a table cell')
    rules = {'rfl', 'rfr', 'rfh', 'rfd'}
    def caption_page(rows):
        body = ''.join(f'<div class="rfr">{row}</div>' for row in rows)
        return ElementTree.fromstring(f'<html xmlns="{XHTML[1:-1]}"><body><div class="rfl">{body}</div></body></html>')
    good = '<div class="rfh">Chapter 1</div><div class="rfd">x</div>'
    if check_caption_blocks(caption_page([good] * CAPTION_ROWS), 'other.html', None, rules):
        failures.append('markup: a correct caption list fails')
    for name, rows, page in [('a caption without its label', ['<div class="rfd">x</div>'], 'other.html'),
                             ('a label after its caption', ['<div class="rfd">x</div><div class="rfh">y</div>'], 'other.html'),
                             ('a caption list of the wrong length', [good] * (CAPTION_ROWS - 1), CAPTIONS_PAGE),
                             ('captions without boxes', [good] * CAPTION_ROWS, CAPTIONS_PAGE)]:
        found = check_caption_blocks(caption_page(rows), page, None, rules)
        if not found:
            failures.append(f'markup: {name}: the check accepts it')
        else:
            print(f'rejects (markup): {name}: {found[0]}')
    for name, mutate in MARKUP_MUTATIONS:
        root = ElementTree.fromstring(sample_stylesheet('epub', 'page'))
        (ix,) = boxes(root)
        mutate(ix)
        found = check_box(ix, True)
        if not found:
            failures.append(f'markup: {name}: the check accepts the broken box')
        else:
            print(f'rejects (markup): {name}: {found[0]}')
    for name, mutate in ONLINE_MARKUP_MUTATIONS:
        root = ElementTree.fromstring(sample_stylesheet('online', 'page'))
        (ix,) = boxes(root)
        mutate(ix)
        found = check_box(ix, False)
        if not found:
            failures.append(f'markup (online): {name}: the check accepts the broken box')
        else:
            print(f'rejects (markup, online): {name}: {found[0]}')
    return failures


# The rule family mutations: each removes, doubles or adds a rule of the
# classes of the sample box, and must fail family_faults.
def drop_rules(pattern):
    return lambda c: re.sub(r'^ *' + pattern + r' \{[^}]*\}\n', '', c, flags=re.M)


FAMILY_MUTATIONS = {
    'epub': [
        ('no margin rule for the pair w25 b3', drop_rules(r'\.ix \.k\.w25\.b3::after')),
        ('no margin rule for any pair of width and count', drop_rules(r'\.ix \.k\.w\d+\.b\d+::after')),
        ('no plain margin rule b3', drop_rules(r'\.ix \.k\.b3::after(?= \{ margin)')),
        ('no width rule w25', drop_rules(r'\.ix \.k\.w25')),
        ('no room rule d1-1 in the size group h', drop_rules(r'\.ix\.h32-1005 \.r\.d1-1 > \.k')),
        ('no room rule of a line count in the group m18', drop_rules(r'\.ix\.ix\.m18 \.r\.e0-3 > \.k\.n4')),
        ('no group rule .r.f in the size group k', drop_rules(r'\.ix\.k26-1760 \.r\.f')),
        ('a margin rule of a pair that no cell uses',
         lambda c: c.replace('  .ix .k.w25 {', '  .ix .k.w99.b1::after { margin-top: 0; }\n  .ix .k.w25 {', 1)),
        ('a second margin rule for the pair w25 b3',
         lambda c: re.sub(r'^( *\.ix \.k\.w25\.b3::after \{[^}]*\}\n)', r'\1\1', c, count=1, flags=re.M)),
        ('no padding rule of td.kr.pt438', drop_rules(r'table\.ix tr\.r > td\.kr\.pt438')),
        ('a padding rule of a td.kr that no cell uses', lambda c: c.replace(
            '  table.ix.ix tr.r > td.kr { display: table-cell; }\n',
            '  table.ix.ix tr.r > td.kr { display: table-cell; }\n  table.ix tr.r > td.kr.pt999 { padding-top: 9.99em !important; padding-left: 0 !important; padding-right: 0 !important; }\n', 1)),
    ],
    'online': [
        ('no online width rule w175', drop_rules(r'\.ix \.k\.w175')),
        ('no online room rule e1-4 in the group m18', drop_rules(r'\.ix\.m18 \.r\.e1-4 > \.k')),
        ('no online minimum width of the group m18', drop_rules(r'\.ix\.m18')),
        ('an online room rule that no row uses', lambda c: c.replace('  .ix .k.w25 {', '  .ix .r.d2-2 > .k { padding-top: 0; }\n  .ix .k.w25 {', 1)),
    ],
}


def family_self_test(sheets):
    failures = []
    for edition, mutations in FAMILY_MUTATIONS.items():
        epub = edition == 'epub'
        (ix,) = boxes(ElementTree.fromstring(sample_stylesheet(edition, 'page')))
        needs = {need: 'the sample' for need in box_needs(ix, epub)}
        css = sheets[edition]
        if family_faults(needs, rule_index(css)):
            failures.append(f'{edition}: the rules of the sample fail: {family_faults(needs, rule_index(css))[:3]}')
        for name, mutate in mutations:
            broken = mutate(css)
            found = family_faults(needs, rule_index(broken))
            if broken == css:
                failures.append(f'{edition}: {name}: the mutation did not apply')
            elif not found:
                failures.append(f'{edition}: {name}: the check accepts the broken rules')
            else:
                print(f'rejects (rules, {edition}): {name}: {found[0]}')
    return failures


def self_test(sheets):
    failures = markup_self_test() + family_self_test(sheets) + ruby_self_test()
    for edition, mutations in (('epub', MUTATIONS), ('online', ONLINE_MUTATIONS)):
        css = sheets[edition]
        if check_css(css, edition):
            failures.append(f'{edition}: the correct stylesheet fails: {check_css(css, edition)[:3]}')
        for name, mutate in mutations:
            broken = mutate(css)
            if broken == css:
                failures.append(f'{edition}: {name}: the mutation did not apply')
            elif not check_css(broken, edition):
                failures.append(f'{edition}: {name}: the check accepts the broken stylesheet')
            else:
                print(f'rejects ({edition}): {name}: {check_css(broken, edition)[0]}')
    return failures


def ruby_self_test():
    """The checks of the ruby ePub: the sample page and its stylesheet in
    the edition epub_ruby pass, and each broken form fails."""
    failures = []
    # A second example with two Lojban rows stays a table.
    kept = ('<div class="example" id="k"><div class="example-contents"><div class="informaltable">'
            '<table class="interlinear-gloss"><tr class="jbo"><td>mi</td></tr><tr class="jbo"><td>do</td></tr>'
            '<tr class="gloss"><td>I</td></tr></table></div></div></div>')
    # The gloss of the sample page is too long for a ruby pair, so a short one.
    short = 'specific-things-described'
    css = sample_stylesheet('epub_ruby', extra=kept, gloss=short)
    if check_css(css, 'epub'):
        failures.append(f'ruby: the correct stylesheet fails: {check_css(css, "epub")[:3]}')
    rule = '.exr { line-height: 3;'
    for name, broken in (('a ruby rule with another line height', css.replace(rule, '.exr { line-height: 2.4;')),
                         ('a ruby rule in a block', css.replace(rule, '@media amzn-kf8 { .exr { line-height: 3; } }\n' + rule)),
                         ('a ruby rule missing', css.replace('.exr rt { font-style: normal; }\n', ''))):
        if broken == css:
            failures.append(f'ruby: {name}: the mutation did not apply')
        elif not check_css(broken, 'epub'):
            failures.append(f'ruby: {name}: the check accepts the broken stylesheet')
        else:
            print(f'rejects (ruby css): {name}: {check_css(broken, "epub")[0]}')
    rules = selector_classes(css)
    page = sample_stylesheet('epub_ruby', 'page', kept, short)
    (online,) = boxes(ElementTree.fromstring(sample_stylesheet('online', 'page', gloss=short)))

    def element(name, value=None, cls=None):
        node = ElementTree.Element(XHTML + name)
        node.text = value
        if cls:
            node.set('class', cls)
        return node

    def first(root, name):
        return next(node for node in root.iter() if local(node) == name)

    def nest(root):
        first(root, 'ruby').insert(0, element('ruby', 'x'))

    def other_paragraph(root):
        paragraph = first(root, 'p')
        paragraph.set('class', 'exr exw')

    def swap_glosses(root):
        spans = [node for node in root.iter() if classes(node) == ['g']]
        spans[0].text, spans[1].text = spans[1].text, spans[0].text

    def kept_box(root):
        (box,) = boxes(ElementTree.fromstring(sample_stylesheet('epub', 'page', gloss=short)))
        first(root, 'p').append(box)

    def unspaced(root):
        span = next(node for node in root.iter() if classes(node) == ['g'])
        span.text = span.text.strip('\u00a0')
        if len(span):
            span[-1].tail = (span[-1].tail or '').rstrip('\u00a0')
        else:
            span.text = span.text.rstrip('\u00a0')

    def doubled(root):
        span = next(node for node in root.iter() if classes(node) == ['g'])
        if len(span):
            span[-1].tail = (span[-1].tail or '') + '\u00a0'
        else:
            span.text += '\u00a0'

    def unwrapped(root):
        ruby = first(root, 'ruby')
        word = ruby[0]
        ruby.text = word.text
        for at, child in enumerate(list(word)):
            ruby.insert(at + 1, child)
        ruby.remove(word)

    def stray_wrapper(root):
        first(root, 'p').append(element('div', None, 'informaltable rfw'))

    mutations = [
        ('an element rb', lambda root: first(root, 'ruby').insert(0, element('rb', 'x'))),
        ('an element rtc', lambda root: first(root, 'ruby').append(element('rtc', 'x'))),
        ('ruby inside ruby', nest),
        ('MathML in ruby text', lambda root: first(root, 'rt')[0].append(
            ElementTree.Element('{http://www.w3.org/1998/Math/MathML}math'))),
        ('a line break in ruby text', lambda root: first(root, 'rt')[0].append(element('br'))),
        ('an rt without its language', lambda root: first(root, 'rt').attrib.pop('lang')),
        ('a ruby paragraph of class exw with ruby', other_paragraph),
        ('an example with ruby and a box', kept_box),
        ('a ruby text without its spaces', unspaced),
        ('a ruby text with two spaces at its end', doubled),
        ('a ruby word outside its span.b', unwrapped),
        ('a wrapper rfw without a box', stray_wrapper),
    ]
    root = ElementTree.fromstring(page)
    parents = {child: parent for parent in root.iter() for child in parent}
    found = ruby_faults(root, rules, parents)
    if found:
        failures.append(f'ruby: the correct page fails: {found[:3]}')
    (paragraph,) = [node for node in root.iter() if 'exr' in classes(node)]
    if ruby_found(paragraph, parents) != ruby_expected(online):
        failures.append(f'ruby: the ruby paragraph differs from the online box: {ruby_found(paragraph, parents)}')
    for name, mutate in mutations:
        root = ElementTree.fromstring(page)
        mutate(root)
        parents = {child: parent for parent in root.iter() for child in parent}
        found = ruby_faults(root, rules, parents)
        if not found:
            failures.append(f'ruby: {name}: the check accepts it')
        else:
            print(f'rejects (ruby): {name}: {found[0]}')
    root = ElementTree.fromstring(page)
    swap_glosses(root)
    parents = {child: parent for parent in root.iter() for child in parent}
    (paragraph,) = [node for node in root.iter() if 'exr' in classes(node)]
    if ruby_found(paragraph, parents) == ruby_expected(online):
        failures.append('ruby: two glosses on each other\'s word: the comparison accepts it')
    else:
        print('rejects (ruby): two glosses on each other\'s word')
    # With the long gloss, the example stays a box, and the page passes.
    root = ElementTree.fromstring(sample_stylesheet('epub_ruby', 'page'))
    parents = {child: parent for parent in root.iter() for child in parent}
    reasons = [ruby_reason(box) for box in boxes(root)]
    if reasons != [f'a word or gloss longer than {RUBY_PAIR_LIMIT} characters'] or ruby_faults(root, rules, parents):
        failures.append(f'ruby: a gloss over the limit: {reasons}, {ruby_faults(root, rules, parents)[:3]}')
    return failures


# The second gloss of the sample page. It is long, so it wraps over lines.
SAMPLE_GLOSS = 'one-or-more-specific-things-each-of-which-I-describe-as'


def sample_stylesheet(edition='epub', part='css', extra='', gloss=SAMPLE_GLOSS):
    """The rules of an edition for a small page, from the real generator.
    With part 'page', the page itself after the step. EXTRA is more markup
    for the body of the page. GLOSS is the second gloss of the example."""
    import subprocess
    root = Path(__file__).resolve().parent
    script = r'''
      require_relative 'interlinear_reflow_css'
      doc = Nokogiri::XML(%Q{<html xmlns="http://www.w3.org/1999/xhtml"><body><div class="example" id="e"><div class="example-contents">
        <div class="informaltable"><table class="interlinear-gloss"><tr class="jbo"><td>mi</td><td>le</td><td>gerku</td></tr>
        <tr class="gloss"><td>I</td><td>#{ARGV[3]}</td><td>dog.</td></tr>
        <tr class="informalequation"><td colspan="3">x</td></tr></table></div></div></div>#{ARGV[2]}</body></html>})
      edition = ARGV[0].to_sym
      InterlinearReflow.transform!(doc, edition)
      InterlinearReflow.restructure!(doc, edition)
      usage = InterlinearReflow::Usage.new
      usage.add_document(doc, 'sample')
      if ARGV[1] == 'page'
        print doc.to_xml
      else
        print "table td { border-left: 1px dotted grey; }\n" + InterlinearReflow.stylesheet(usage, edition)
      end
    '''
    return subprocess.run(['ruby', '-I', str(root), '-e', script, edition, part, extra, gloss], cwd=root, check=True,
                          capture_output=True, text=True).stdout


def main(argv):
    if len(argv) >= 2 and argv[0] == 'markup':
        faults = check_markup(Path(argv[1]), Path(argv[2]) if len(argv) > 2 else None)
    elif len(argv) == 3 and argv[0] == 'css':
        faults = check_css(Path(argv[1]).read_text(encoding='utf-8'), argv[2])
    elif len(argv) == 2 and argv[0] == 'golden':
        return write_golden(Path(argv[1]))
    elif argv == ['self-test']:
        faults = self_test({edition: sample_stylesheet(edition) for edition in ('epub', 'online')})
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
