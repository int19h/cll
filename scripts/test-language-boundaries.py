#!/usr/bin/env python3
"""Check the effective language of displayed text in built XHTML and EPUB."""

import argparse
from collections import Counter
from copy import deepcopy
from functools import cache
from importlib import import_module
from pathlib import Path
import posixpath
import re
import sys
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET

sys.dont_write_bytecode = True

documents = import_module('check-mathml-output').documents
XML_LANG = '{http://www.w3.org/XML/1998/namespace}lang'

FIXTURE = {
    'language-citation-anchor': [('In the', 'en'), ('mi', 'jbo'), ('-series, consider', 'en'),
                                 ('klama', 'jbo'), ('.', 'en')],
    'language-quote': [('English “', 'en'), ('français', 'fr'), ('” English.', 'en')],
    'language-word-cells': [('coi', 'jbo'), ('salut à toi', 'fr'), ('do', 'jbo'), ('hello hello you', 'en')],
    'language-itemized-cells': [('mi [cu] klama', 'jbo'), ('I [separator] go', 'en')],
    'language-phrase-row': [('zoi gy.', 'jbo'), ('Hello', 'en'), ('.gy. cu glico', 'jbo'), ('It is English.', 'en')],
    'language-gloss-citation': [("lo'u mi du do le'u cu cusku zo klama", 'jbo'),
                                ('Before [quote]', 'en'), ('mi du do', 'jbo'),
                                ('[unquote] after Before “', 'en'), ('mi du do', 'jbo'),
                                ('” after “hello”.', 'en')],
    'language-single-word-citation': [('zo si cu rafsi zo .bab.', 'jbo'), ('The word “', 'en'),
                                      ('si', 'jbo'), ('” and the name “ Bob ”', 'en')],
    'language-bracket-citation': [('For', 'en'), ('lo ve klama be fo da', 'jbo'),
                                  ('(the route taken by someone [', 'en'), ('da', 'jbo'), (']).', 'en')],
    'language-prose-citation': [('It forms', 'en'), ('zo si', 'jbo'), ('( “ the word', 'en'),
                                 ('si', 'jbo'), ('” ).', 'en')],
    'language-connective-pattern': [('Rule 52 uses “ gihek [stag]', 'en'), ('bo', 'jbo'), ('” .', 'en')],
    'language-grammar-template': [('X', 'en'), ('.i', 'jbo'), ('BAI', 'en'), ('bo', 'jbo'), ('Y', 'en')],
    'language-grammar-frame': [('ke', 'jbo'), ('...', 'en'), ("ke'e", 'jbo')],
    'language-pseudo-cmavo': [('[N]', 'en'), ('roi', 'jbo')],
    'language-placeholder-pattern': [('PA', 'en'), ("me", 'jbo'), ('sumti', 'en'), ("me'u", 'jbo')],
    'language-annotation-cell': [('coi [', 'jbo'), ('cmavo:', 'en'), ('mi]', 'jbo')],
    'language-annotated-speaker': [('A:', 'en'), ('mi klama', 'jbo'), ('A: I go.', 'en')],
    'language-lojbanization': [('brie', 'fr'), ('(from French)', 'en'), ('bri', 'jbo'), ('(Lojbanize)', 'en')],
    'language-lujvo': [("bralo'i", 'jbo'), ('ship', 'en')],
    'language-pronunciation': [('coi do', 'jbo'), ('Say hello.', 'en')],
    'language-compound-cmavo': [('naku na ku', 'jbo')],
    'language-cmavo-list': [('klama', 'jbo'), ('go', 'en'), ('kla', 'jbo'),
                            ('from', 'en'), ('klama', 'jbo'), ('; see Usage', 'en')],
    'language-alphabet-cells': [('α', 'el'), ('.alfas. bu', 'jbo'), ('б', 'ru'), ('.buk. bu', 'jbo'),
                                ('ב', 'he'), ('.bet. bu', 'jbo'), ('Point', 'en'), ('hiriq', 'he-Latn'),
                                ('(name)', 'en'), ('.xirik. bu', 'jbo')],
}
INDEX_LABELS = {
    'dropping "KEhE"': [('dropping "KEhE"', 'en')],
    'jeks': [('jeks', 'en')],
    'compared with geks': [('compared with geks', 'en')],
    'modal sumti': [('modal sumti', 'en')],
    'sumti': [('sumti', 'jbo')],
    'seltcita sumti': [('seltcita sumti', 'jbo')],
    'Spanish ch': [('Spanish', 'en'), ('ch', 'es')],
    "repairing a slinku'i form": [('repairing a', 'en'), ("slinku'i", 'jbo'), ('form', 'en')],
    'German ß in words': [('German', 'en'), ('ß', 'de'), ('in words', 'en')],
    "slinku'i test": [("slinku'i", 'jbo'), ('test', 'en')],
}


def text_runs(node, inherited, attribute, *, omit=()):
    language = node.get(attribute, inherited)
    # Text inside a child inherits that child's language. Its tail is back
    # in the parent's scope, including closing quotation marks.
    if node.text:
        yield node.text, language
    for child in node:
        if not omit or not omit.intersection(classes(child)):
            yield from text_runs(child, language, attribute, omit=omit)
        if child.tail:
            yield child.tail, language


LOJBAN_QUOTE = re.compile(r"(?<!\S)(lu|lo'u) (.+?) (li'u|le'u)(?![\w'])")
LOJBAN_WORD = r"\.?[a-z]+(?:'[a-z]+)*\.?"
LOJBAN_SINGLE_QUOTE = re.compile(rf"(?<![\w'])\b(?:zo|ra'oi|ma'oi) ({LOJBAN_WORD})(?![\w'])")
PROSE_WORD = re.compile(rf"\bthe word ({LOJBAN_WORD})(?![\w'])", re.I)
BRACKET_ECHO = re.compile(rf"\s+\([^()]*?\[({LOJBAN_WORD})\][^()]*?\)")
ENDING_PHRASE = re.compile(rf"({LOJBAN_WORD}) ({LOJBAN_WORD})$")
GLOSS_QUOTE = re.compile(r"\[quote\] (.+?) \[(?:unquote|end-quote)\]")
TRANSLATED_QUOTE = re.compile(r'“([^”]+)”|"([^"]+)"')
LOJBAN_DIALECT = re.compile(r"(?<!\S)jo'au (\S+)")
GLOSS_DIALECT = re.compile(r"\[dialect:\] (\S+)")
TRANSLATED_DIALECT = re.compile(r"in the (\S+) dialect\b")


def classes(node):
    return node.get('class', '').split()


ABSENT_LETTERS = re.compile(r'[hqw]', re.I)
LETTER_TOKEN = re.compile(r"[A-Za-z]+(?:['’][A-Za-z]+)*")
UPPERCASE_TOKEN = re.compile(r"(?<![\w,.'])[A-Z][A-Zh]*(?![\w,.'])")
ANNOTATION_LABEL = re.compile(r"(?<![\w'’])[a-z]+(?:['’][a-z]+)*:")
LETTERAL_EXCEPTIONS = {
    'section-orthography': 'O',
    'section-oddball-orthographies': 'h',
    'section-cmevla': 'h',
}


def check_lojban_spelling(root, name, attribute, failures):
    """Catch visible metalanguage in Lojban text, including generated index labels."""
    def check_text(value, lang, location, pronunciation, letteral_exception):
        if not value or lang != 'jbo' or value.strip() == letteral_exception:
            return
        for token in LETTER_TOKEN.finditer(value):
            word = token[0]
            if ABSENT_LETTERS.search(word):
                failures.add((name, location, attribute, word, 'has a letter outside the Lojban alphabet'))
        if not pronunciation:
            for token in UPPERCASE_TOKEN.findall(value):
                failures.add((name, location, attribute, token, 'is an uppercase token in Lojban text'))
        for token in ANNOTATION_LABEL.findall(value):
            failures.add((name, location, attribute, token, 'is an annotation label in Lojban text'))

    def visit(node, lang=None, pronunciation=False, section=None):
        if not node.tag.startswith('{http://www.w3.org/1999/xhtml}'):
            return
        kind = node.tag.rsplit('}', 1)[-1]
        if kind in {'head', 'script', 'style'}:
            return
        lang = node.get(attribute, lang)
        roles = classes(node)
        pronunciation = pronunciation or 'pronunciation-jbo' in roles
        section = node.get('id', section) if kind == 'section' else section
        letteral_exception = LETTERAL_EXCEPTIONS.get(section) if 'foreignphrase' in roles else None
        location = f'element {numbers[node]}'
        check_text(node.text, lang, location, pronunciation, letteral_exception)
        for child in node:
            visit(child, lang, pronunciation, section=section)
            check_text(child.tail, lang, location, pronunciation, letteral_exception=None)

    numbers = {node: number for number, node in enumerate(root.iter(), 1)}
    visit(root)


def text_with_languages(runs):
    pieces = []
    languages = []
    for value, language in runs:
        pieces.append(value)
        languages.extend([language] * len(value))
    text = []
    tags = []
    for match in re.finditer(r'\S+', ''.join(pieces)):
        if text:
            tags.append(None)
        text.append(match[0])
        tags.extend(languages[match.start():match.end()])
    return ' '.join(text), tags


def is_row(node):
    """A table row, or a row of an interlinear box (class r or x)."""
    names = classes(node)
    return node.tag.endswith('}tr') or ('r' in names or 'x' in names) and node.get('role') == 'row'


def row_roles(row):
    """The classes of a row. A word row of an interlinear box (classes r and
    j or g) counts as a row of the class jbo or gloss."""
    names = classes(row)
    if 'r' in names and row.get('role') == 'row':
        return names + ['jbo' if 'j' in names else 'gloss']
    return names


def row_cells(row):
    """The word cells of a row: td elements, or the cells of a box. The
    hidden spacer cell (class kr) is no word cell."""
    for cell in row:
        names = classes(cell)
        if 'kr' not in names and (cell.tag.endswith('}td') or 'k' in names):
            yield cell


def row_text(row, attribute):
    """Represent word-cell boundaries as spaces and retain inline language."""
    lang = row.get(attribute, 'en')

    def cells():
        for cell in row_cells(row):
            yield from text_runs(cell, lang, attribute)
            yield ' ', lang

    return text_with_languages(cells())


def table_rows(node):
    """Read the rows of one table, without descending into nested tables."""
    if 'informaltable' in classes(node):
        node = next((child for child in node if child.tag.endswith('}table') or 'ix' in classes(child)), None)
    if node is not None and 'ix' in classes(node):
        # In the ePub, a tbody holds the rows of a box.
        body = next((child for child in node if child.tag.endswith('}tbody')), node)
        yield from (row for row in body if is_row(row))
    elif node is not None and node.tag.endswith('}table'):
        for child in node:
            if child.tag.endswith('}tr'):
                yield child
            elif child.tag.endswith('}tbody'):
                yield from (row for row in child if row.tag.endswith('}tr'))


def ruby_rows(paragraph):
    """The rows of a ruby paragraph of the ruby ePub for Kindle (p.exr), in
    the form of a table: the words, with each ruby text (rt) removed, as the
    Lojban row, and the ruby texts as the cells of the gloss row."""
    tag = paragraph.tag[:-1]
    source = ET.Element(tag + 'tr', {'class': 'jbo', 'lang': 'jbo'})
    words = ET.SubElement(source, tag + 'td')
    words.append(deepcopy(paragraph))
    for ruby in [node for node in words.iter() if node.tag.endswith('}ruby')]:
        for gloss in [node for node in ruby if node.tag.endswith('}rt')]:
            ruby.remove(gloss)
    row = ET.Element(tag + 'tr', {'class': 'gloss', 'lang': 'en'})
    for gloss in (node for node in paragraph.iter() if node.tag.endswith('}rt')):
        ET.SubElement(row, tag + 'td').append(deepcopy(gloss))
    return source, row


def parallel_rows(root):
    """Pair a gloss with its table's source and a translation with its source group."""
    for parent in root.iter():
        # Read these wrappers at their parent's level. The converter can split
        # off a translation into an immediately following sibling wrapper.
        if 'informaltable' in classes(parent):
            continue
        previous_source = None
        for child in parent:
            source = None
            translation_source = None
            if 'informaltable' in classes(child):
                translation_source = previous_source
            # A ruby paragraph of the ruby ePub stands in the wrapper of its
            # example, as the table does in the other outputs.
            if 'informaltable' in classes(child):
                for paragraph in (node for node in child.iter() if node.tag.endswith('}p') and 'exr' in classes(node)):
                    if any(node.tag.endswith('}rt') for node in paragraph.iter()):
                        source, row = ruby_rows(paragraph)
                        yield source, row, 'gloss'
            for row in table_rows(child):
                roles = row_roles(row)
                if 'jbo' in roles or ('para' in roles and any('jbophrase' in classes(p) for p in row.iter())):
                    source = row
                elif 'gloss' in roles and source is not None:
                    yield source, row, 'gloss'
                elif 'para' in roles and any('natlang' in classes(p) for p in row.iter()):
                    if source is not None or translation_source is not None:
                        yield source if source is not None else translation_source, row, 'translation'
            previous_source = source if 'informaltable' in classes(child) else None


GRAMMAR_PATTERNS = {'grammar-template', 'pseudo-cmavo'}
PATTERN_WORD = re.compile(r"(?<![\w'’])\.?[A-Za-z]+(?:['’][A-Za-z]+)*(?![\w'’])")


@cache
def cmavo_spellings():
    dictionary = Path(__file__).resolve().parent.parent / 'dictionary' / 'all_words.xml'
    return {word.get('word').lstrip('.') for word in ET.parse(dictionary).iter('valsi')
            if word.get('type') in {'cmavo', 'cmavo-compound'}}


def check_grammar_pattern(node, name, number, ancestors, failures):
    """Check literal cmavo in formal patterns using the published dictionary."""
    terminals = 0
    for attribute in ('lang', XML_LANG):
        inherited = next((parent.get(attribute) for parent in ancestors if attribute in parent.attrib), None)
        text, languages = text_with_languages(text_runs(node, inherited, attribute))
        for match in PATTERN_WORD.finditer(text):
            spelling = match[0].lstrip('.').replace('’', "'")
            if spelling in cmavo_spellings():
                terminals += attribute == 'lang'
                if not span_has_language(text, languages, *match.span(), 'jbo'):
                    # The offset distinguishes repeated terminals in one pattern.
                    location = f'grammar pattern at element {number}, character {match.start() + 1}'
                    failures.add((name, location, attribute, match[0], 'literal cmavo did not inherit jbo'))
    return terminals


def span_has_language(text, languages, start, end, expected):
    return all(languages[i] == expected for i in range(start, end) if not text[i].isspace())


def quoted_words(text, languages):
    return {m[1] for m in LOJBAN_SINGLE_QUOTE.finditer(text)
            if span_has_language(text, languages, *m.span(), 'jbo')}


def english_row_citations(root, name, failures):
    numbers = {row: number for number, row in enumerate(
        (node for node in root.iter() if is_row(node)), 1)}
    count = 0
    for source, row, kind in parallel_rows(root):
        for attribute in ('lang', XML_LANG):
            original, original_languages = row_text(source, attribute)
            quotes = {m[2] for m in LOJBAN_QUOTE.finditer(original)
                      if (m[1], m[3]) in {('lu', "li'u"), ("lo'u", "le'u")}
                      and span_has_language(original, original_languages, *m.span(2), 'jbo')}
            quotes.update(quoted_words(original, original_languages))
            dialects = set(LOJBAN_DIALECT.findall(original))
            patterns = ((GLOSS_QUOTE, quotes), (GLOSS_DIALECT, dialects)) if kind == 'gloss' else (
                (TRANSLATED_DIALECT, dialects),)
            text, languages = row_text(row, attribute)
            for pattern, cited in (*patterns, (TRANSLATED_QUOTE, quotes)):
                for match in pattern.finditer(text):
                    value = match[match.lastindex]
                    if value not in cited:
                        continue
                    count += attribute == 'lang'
                    location = (name, f'row {numbers.get(row, "of a ruby paragraph")}', attribute, value)
                    if not span_has_language(text, languages, *match.span(match.lastindex), 'jbo'):
                        failures.add((*location, 'citation did not inherit jbo'))
                    if pattern is TRANSLATED_QUOTE and (languages[match.start()] != 'en'
                                                        or languages[match.end() - 1] != 'en'):
                        failures.add((*location, 'quotation marks did not inherit English'))
    return count


def prose_citations(node, name, number, failures):
    """Check a cited word against an explicit source in the same paragraph."""
    count = bracket_count = 0
    for attribute in ('lang', XML_LANG):
        text, languages = text_with_languages(text_runs(node, 'en', attribute))
        quoted = quoted_words(text, languages) if 'zo ' in text else set()
        for match in PROSE_WORD.finditer(text):
            # Sentence punctuation is not part of the spelling of an undotted word.
            word = match[1] if match[1] in quoted else match[1].rstrip('.')
            if word in quoted:
                count += attribute == 'lang'
                start = match.start(1)
                if not span_has_language(text, languages, start, start + len(word), 'jbo'):
                    failures.add((name, f'paragraph {number}', attribute, word, 'citation did not inherit jbo'))
        for match in BRACKET_ECHO.finditer(text):
            # An English explanation immediately after a Lojban phrase can
            # repeat that phrase's final word in brackets, as in “someone [da]”.
            preceding = ENDING_PHRASE.search(text[:match.start()])
            if (preceding and preceding[2] == match[1]
                    and span_has_language(text, languages, *preceding.span(), 'jbo')):
                bracket_count += attribute == 'lang'
                if not span_has_language(text, languages, *match.span(1), 'jbo'):
                    failures.add((name, f'paragraph {number}', attribute, match[1], 'bracket citation did not inherit jbo'))
    return count, bracket_count


TITLE_NUMBER = re.compile(r"^(?:(?:Chapter|Appendix|Part) )?(?:[0-9]+|[A-Z])(?:\.[0-9]+)*\. ")
# The zero-width break after a heading label (issue #479) is presentation.
TITLE_CONTROLS = {'reading-quiet', 'reading-direction', 'large-text-break'}
TITLE_ALIASES = {'Title page', 'Title page and full contents', 'Start of chapter'}


def ancestors(node, parents):
    while node in parents:
        node = parents[node]
        yield node


def title_signature(node, parents, attribute):
    language = next((parent.get(attribute) for parent in ancestors(node, parents) if attribute in parent.attrib), None)
    text, languages = text_with_languages(text_runs(node, language, attribute, omit=TITLE_CONTROLS))
    prefix = TITLE_NUMBER.match(text)
    start = prefix.end() if prefix else 0
    return text[start:], tuple(lang for char, lang in zip(text[start:], languages[start:]) if not char.isspace())


def navigation_titles(root, name, parents, headings, copies):
    def signature(node):
        return tuple(title_signature(node, parents, attr) for attr in ('lang', XML_LANG))

    def add(node, href, surface):
        url = urlsplit(href)
        if url.scheme or url.netloc:
            return
        page = posixpath.normpath(posixpath.join(posixpath.dirname(name), unquote(url.path))) if url.path else name
        copies.append((name, surface, (page, unquote(url.fragment)), signature(node)))

    running_head = next((node for node in root.iter() if 'reading-running-head' in classes(node)), None)
    chapter = next((link.get('href') for link in running_head if link.get('href')), '') if running_head is not None else ''
    for node in root.iter():
        roles = classes(node)
        kind = node.tag.rsplit('}', 1)[-1]
        if kind in {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'} and 'title' in roles:
            title = signature(node)
            headings.setdefault((name, ''), title)
            ident = next((parent.get('id') for parent in ancestors(node, parents) if parent.get('id')), None)
            if ident:
                headings.setdefault((name, ident), title)
        elif 'reading-title' in roles:
            add(node, '', 'current page')
        elif 'reading-chapter-toggle' in roles:
            # The single-page pop-up starts each chapter's list with its
            # heading link. A section chunk uses the running chapter link.
            start = next((link.get('href') for link in parents[node].iter()
                          if 'reading-entry' in classes(link) and ''.join(link.itertext()).strip() == 'Start of chapter'), None)
            add(node, start or chapter, 'chapter toggle')
        elif kind == 'a' and (href := node.get('href')):
            if 'reading-entry' in roles:
                if ''.join(node.itertext()).strip() not in TITLE_ALIASES:
                    add(node, href, 'reading contents')
            elif 'reading-end-link' in roles:
                add(node, href, 'end navigation')
            elif running_head is parents.get(node) and running_head is not None:
                add(node, href, 'running chapter title')
            elif any('toc' in classes(parent) or parent.get('{http://www.idpf.org/2007/ops}type') == 'toc'
                     for parent in ancestors(node, parents)):
                add(node, href, 'book contents')


def check_navigation_titles(headings, copies, failures):
    counts = Counter()
    for name, surface, target, title in copies:
        counts[surface] += 1
        heading = headings.get(target)
        for index, attribute in enumerate(('lang', XML_LANG)):
            text = title[index][0]
            if heading is None:
                failures.add((name, surface, attribute, text, f'has no body heading at {target}'))
            elif title[index] != heading[index]:
                failures.add((name, surface, attribute, text, f'differs from the body heading at {target}'))
    return counts


def normalized_runs(node, inherited, attribute):
    # Exclude the example heading from assertions about the example rows.
    for child in tuple(node):
        if {'title', 'example-title'}.intersection(classes(child)):
            node.remove(child)
    # In the ruby ePub for Kindle, each gloss is the ruby text (rt) of its
    # word. The test moves the ruby texts of a paragraph to its end: the
    # words, then the glosses, as in a table (the Lojban row, then the
    # gloss row), before the rows of full width after the paragraph.
    if any(child.tag.endswith('}rt') for child in node.iter()):
        node = deepcopy(node)
        for paragraph in [child for child in node.iter() if 'exr' in classes(child)]:
            for ruby in [child for child in paragraph.iter() if child.tag.endswith('}ruby')]:
                for gloss in [child for child in ruby if child.tag.endswith('}rt')]:
                    ruby.remove(gloss)
                    gloss.tail = None
                    paragraph.append(gloss)
    runs = []
    for text, lang in text_runs(node, inherited, attribute):
        value = ' '.join(text.split())
        if not value:
            continue
        if runs and runs[-1][1] == lang:
            runs[-1] = (runs[-1][0] + ' ' + value, lang)
        else:
            runs.append((value, lang))
    return runs


def index_label_runs(node, attribute):
    label = deepcopy(node)
    references = False
    for child in tuple(label):
        if 'indexterm' in child.get('class', '').split():
            label.remove(child)
            references = True
    runs = normalized_runs(label, 'en', attribute)
    # Exclude DocBook's separator before the first generated reference.
    if references and runs:
        value, lang = runs[-1]
        runs[-1] = (value.rstrip(' ,:'), lang)
    return [(value, lang) for value, lang in runs if value]


def check(path, fixture):
    seen = set()
    rows = 0
    generated = set()
    index_labels = set()
    citations = 0
    prose = bracket_citations = 0
    patterns = terminals = 0
    headings, copies = {}, []
    failures = set()
    for kind, name, data in documents(path):
        if kind != 'pages':
            continue
        root = ET.fromstring(data)
        citations += english_row_citations(root, name, failures)
        for attribute in ('lang', XML_LANG):
            check_lojban_spelling(root, name, attribute, failures)
        parents = {child: parent for parent in root.iter() for child in parent}
        navigation_titles(root, name, parents, headings, copies)
        for number, node in enumerate(root.iter(), 1):
            if GRAMMAR_PATTERNS.intersection(classes(node)):
                ancestors = []
                parent = parents.get(node)
                while parent is not None:
                    ancestors.append(parent)
                    parent = parents.get(parent)
                if not any(GRAMMAR_PATTERNS.intersection(classes(parent)) for parent in ancestors):
                    patterns += 1
                    terminals += check_grammar_pattern(node, name, number, ancestors, failures)
            if node.tag.endswith('}p') and 'jbophrase' not in classes(node):
                quoted, bracketed = prose_citations(node, name, number, failures)
                prose += quoted
                bracket_citations += bracketed
            if is_row(node) and 'jbo' in row_roles(node):
                rows += 1
                for attr in ('lang', XML_LANG):
                    assert node.get(attr) == 'jbo', f'{path}/{name}: Lojban row lost {attr}'
            if fixture:
                roles = classes(node)
                if node.tag.endswith('}dt') or (node.tag.endswith('}li') and 'dt' in roles):
                    runs = index_label_runs(node, 'lang')
                    index_label = ' '.join(text for text, _ in runs)
                    if index_label in INDEX_LABELS:
                        index_labels.add(index_label)
                        for attr in ('lang', XML_LANG):
                            actual = index_label_runs(node, attr)
                            assert actual == INDEX_LABELS[index_label], (path, name, index_label, attr, actual)
                expected = None
                label = ' '.join(''.join(node.itertext()).split()) if node.tag.endswith(('}a', '}span')) else ''
                if label == 'Language of klama in use' and 'indexterm' in roles:
                    expected = [('Language of', 'en'), ('klama', 'jbo'), ('in use', 'en')]
                    generated.add('index link')
                elif 'glossterm' in roles and node.tag.endswith('}span') and (node.text or '').strip() == 'klama':
                    for attr in ('lang', XML_LANG):
                        assert node.get(attr) == 'jbo', (path, name, 'glossary headword', attr)
                    generated.add('glossary headword')
                elif node.tag.endswith('}span') and label == 'klama':
                    parent = parents.get(node)
                    if parent is not None and parent.tag.endswith(('}dt', '}li')) and any(
                            'indexterm' in child.get('class', '').split() for child in parent):
                        expected = [('klama', 'jbo')]
                        generated.add('index headword')
                if expected is not None:
                    for attr in ('lang', XML_LANG):
                        assert normalized_runs(node, 'en', attr) == expected, (path, name, expected, attr)
            ident = node.get('id')
            if ident not in fixture:
                continue
            seen.add(ident)
            if ident == 'language-citation-anchor':
                targets = [child.get('id') for child in node.iter()
                           if 'indexterm' in child.get('class', '').split()]
                # The new inline citation leaves the indexed word at its
                # original first-element position in the paragraph.
                assert len(targets) == 1 and targets[0].endswith('.1.1'), (path, name, targets)
            for attr in ('lang', XML_LANG):
                enclosing = node
                while enclosing in parents and parents[enclosing].get(attr) is None:
                    enclosing = parents[enclosing]
                inherited = parents.get(enclosing)
                language = inherited.get(attr) if inherited is not None else None
                actual = normalized_runs(node, language, attr)
                expected = fixture[ident]
                assert actual[-len(expected):] == expected, (
                    f'{path}/{name} #{ident} {attr}\nexpected {expected!r}\nactual   {actual!r}'
                )
    navigation_counts = check_navigation_titles(headings, copies, failures)
    assert seen == fixture.keys(), f'{path}: missing cases {fixture.keys() - seen}'
    if fixture:
        assert generated == {'index link', 'glossary headword', 'index headword'}, (path, generated)
        assert index_labels == INDEX_LABELS.keys(), (path, INDEX_LABELS.keys() - index_labels)
    assert rows, f'{path}: no Lojban example rows checked'
    assert citations, f'{path}: no citations in English rows checked'
    print(f'{path}: {rows} Lojban rows, {len(seen)} fixture cases, '
          f'{citations} citations in English rows, {prose} in prose, {len(failures)} language failures')
    print(f'{path}: {patterns} grammar patterns, {terminals} literal cmavo checked, {bracket_citations} bracket citations')
    print(f'{path}: {sum(navigation_counts.values())} navigation title copies {dict(navigation_counts)}')
    for name, location, attribute, citation, message in sorted(failures):
        print(f'  {name}, {location}: {citation!r} {message} ({attribute})')
    return not failures


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, nargs='+')
    parser.add_argument('--full-book', action='store_true', help='validate the book without the fixture chapter')
    args = parser.parse_args()
    results = [check(output, {} if args.full_book else FIXTURE) for output in args.output]
    raise SystemExit(not all(results))
