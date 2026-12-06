#!/usr/bin/env python3
"""Check the effective language of displayed text in built XHTML and EPUB."""

import argparse
from copy import deepcopy
from importlib import import_module
from pathlib import Path
import re
import xml.etree.ElementTree as ET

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
    'modal sumti': [('modal sumti', 'en')],
    'sumti': [('sumti', 'jbo')],
    'seltcita sumti': [('seltcita sumti', 'jbo')],
    'Spanish ch': [('Spanish', 'en'), ('ch', 'es')],
    "repairing a slinku'i form": [('repairing a', 'en'), ("slinku'i", 'jbo'), ('form', 'en')],
    'German ß in words': [('German', 'en'), ('ß', 'de'), ('in words', 'en')],
    "slinku'i test": [("slinku'i", 'jbo'), ('test', 'en')],
}


def text_runs(node, inherited, attribute):
    language = node.get(attribute, inherited)
    # Text inside a child inherits that child's language. Its tail is back
    # in the parent's scope, including closing quotation marks.
    if node.text:
        yield node.text, language
    for child in node:
        yield from text_runs(child, language, attribute)
        if child.tail:
            yield child.tail, language


LOJBAN_QUOTE = re.compile(r"(?<!\S)(lu|lo'u) (.+?) (li'u|le'u)(?![\w'])")
GLOSS_QUOTE = re.compile(r"\[quote\] (.+?) \[(?:unquote|end-quote)\]")
TRANSLATED_QUOTE = re.compile(r'“([^”]+)”|"([^"]+)"')
LOJBAN_DIALECT = re.compile(r"(?<!\S)jo'au (\S+)")
GLOSS_DIALECT = re.compile(r"\[dialect:\] (\S+)")
TRANSLATED_DIALECT = re.compile(r"in the (\S+) dialect\b")


def row_text(row, language, attribute):
    """Represent word-cell boundaries as spaces and retain inline language."""
    pieces = []
    languages = []
    for cell in row:
        if cell.tag.endswith('}td'):
            for value, lang in text_runs(cell, language, attribute):
                pieces.append(value)
                languages.extend([lang] * len(value))
            pieces.append(' ')
            languages.append(language)
    text = ''
    tags = []
    for match in re.finditer(r'\S+', ''.join(pieces)):
        if text:
            text += ' '
            tags.append(None)
        text += match[0]
        tags.extend(languages[match.start():match.end()])
    return text, tags


def english_row_citations(root, name, failures):
    rows = [node for node in root.iter() if node.tag.endswith('}tr')]
    # Look for exact citations of quoted material in the parallel Lojban text.
    # Translations of that material, and other English quotes, can stay English.
    quotes = set()
    dialects = set()
    for row in rows:
        if 'jbo' not in row.get('class', '').split():
            continue
        text, _ = row_text(row, 'jbo', 'lang')
        quotes.update(m[2] for m in LOJBAN_QUOTE.finditer(text)
                      if (m[1], m[3]) in {('lu', "li'u"), ("lo'u", "le'u")})
        dialects.update(LOJBAN_DIALECT.findall(text))

    count = 0
    for number, row in enumerate(rows, 1):
        classes = row.get('class', '').split()
        if 'gloss' in classes:
            searches = ((GLOSS_QUOTE, quotes), (GLOSS_DIALECT, dialects))
        elif 'para' in classes and any('natlang' in child.get('class', '').split() for child in row.iter()):
            searches = ((TRANSLATED_QUOTE, quotes), (TRANSLATED_DIALECT, dialects))
        else:
            continue
        for attribute in ('lang', XML_LANG):
            text, languages = row_text(row, 'en', attribute)
            for pattern, cited in searches:
                for match in pattern.finditer(text):
                    first, last = match.span(match.lastindex)
                    if match[match.lastindex] not in cited:
                        continue
                    count += attribute == 'lang'
                    actual = {languages[i] for i in range(first, last) if not text[i].isspace()}
                    if actual != {'jbo'}:
                        failures.add((name, number, attribute, match[match.lastindex]))
    return count


def normalized_runs(node, inherited, attribute):
    # Exclude the example heading from assertions about the example rows.
    for child in tuple(node):
        if child.get('class') == 'title':
            node.remove(child)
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
    failures = set()
    for kind, name, data in documents(path):
        if kind != 'pages':
            continue
        root = ET.fromstring(data)
        citations += english_row_citations(root, name, failures)
        parents = {child: parent for parent in root.iter() for child in parent}
        for node in root.iter():
            if node.tag.endswith('}tr') and 'jbo' in node.get('class', '').split():
                rows += 1
                for attr in ('lang', XML_LANG):
                    assert node.get(attr) == 'jbo', f'{path}/{name}: Lojban row lost {attr}'
            if fixture:
                classes = node.get('class', '').split()
                if node.tag.endswith('}dt') or (node.tag.endswith('}li') and 'dt' in classes):
                    runs = index_label_runs(node, 'lang')
                    index_label = ' '.join(text for text, _ in runs)
                    if index_label in INDEX_LABELS:
                        index_labels.add(index_label)
                        for attr in ('lang', XML_LANG):
                            actual = index_label_runs(node, attr)
                            assert actual == INDEX_LABELS[index_label], (path, name, index_label, attr, actual)
                expected = None
                label = ' '.join(''.join(node.itertext()).split()) if node.tag.endswith(('}a', '}span')) else ''
                if label == 'Language of klama in use' and 'indexterm' in classes:
                    expected = [('Language of', 'en'), ('klama', 'jbo'), ('in use', 'en')]
                    generated.add('index link')
                elif 'glossterm' in classes and node.tag.endswith('}span') and (node.text or '').strip() == 'klama':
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
    assert seen == fixture.keys(), f'{path}: missing cases {fixture.keys() - seen}'
    if fixture:
        assert generated == {'index link', 'glossary headword', 'index headword'}, (path, generated)
        assert index_labels == INDEX_LABELS.keys(), (path, INDEX_LABELS.keys() - index_labels)
    assert rows, f'{path}: no Lojban example rows checked'
    assert citations, f'{path}: no citations in English rows checked'
    print(f'{path}: {rows} Lojban rows, {len(seen)} fixture cases, '
          f'{citations} citations in English rows, {len(failures)} language failures')
    for name, row, attribute, citation in sorted(failures):
        print(f'  {name}, row {row}: {citation!r} did not inherit jbo ({attribute})')
    return not failures


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, nargs='+')
    parser.add_argument('--full-book', action='store_true', help='validate the book without the fixture chapter')
    args = parser.parse_args()
    results = [check(output, {} if args.full_book else FIXTURE) for output in args.output]
    raise SystemExit(not all(results))
