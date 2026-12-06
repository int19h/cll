#!/usr/bin/env python3
"""Check the effective language of displayed text in built XHTML and EPUB."""

import argparse
from importlib import import_module
from pathlib import Path
import xml.etree.ElementTree as ET

documents = import_module('check-mathml-output').documents
XML_LANG = '{http://www.w3.org/XML/1998/namespace}lang'

FIXTURE = {
    'language-quote': [('English “', 'en'), ('français', 'fr'), ('” English.', 'en')],
    'language-word-cells': [('coi', 'jbo'), ('salut à toi', 'fr'), ('do', 'jbo'), ('hello hello you', 'en')],
    'language-itemized-cells': [('mi [cu] klama', 'jbo'), ('I [separator] go', 'en')],
    'language-phrase-row': [('zoi gy.', 'jbo'), ('Hello', 'en'), ('.gy. cu glico', 'jbo'), ('It is English.', 'en')],
    'language-lojbanization': [('brie', 'fr'), ('(from French)', 'en'), ('bri', 'jbo'), ('(Lojbanize)', 'en')],
    'language-lujvo': [("bralo'i", 'jbo'), ('ship', 'en')],
    'language-pronunciation': [('coi do', 'jbo'), ('Say hello.', 'en')],
    'language-compound-cmavo': [('naku na ku', 'jbo')],
    'language-cmavo-list': [('klama', 'jbo'), ('go', 'en')],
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


def check(path, fixture):
    seen = set()
    rows = 0
    for kind, name, data in documents(path):
        if kind != 'pages':
            continue
        root = ET.fromstring(data)
        parents = {child: parent for parent in root.iter() for child in parent}
        for node in root.iter():
            if node.tag.endswith('}tr') and 'jbo' in node.get('class', '').split():
                rows += 1
                for attr in ('lang', XML_LANG):
                    assert node.get(attr) == 'jbo', f'{path}/{name}: Lojban row lost {attr}'
            ident = node.get('id')
            if ident not in fixture:
                continue
            seen.add(ident)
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
    assert rows, f'{path}: no Lojban example rows checked'
    print(f'{path}: {rows} Lojban rows and {len(seen)} language-boundary cases')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, nargs='+')
    args = parser.parse_args()
    for output in args.output:
        check(output, FIXTURE)
