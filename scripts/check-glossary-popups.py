#!/usr/bin/env python3
"""Compare the built HTML card table to the linear EPUB glossary and its links."""

import argparse
import json
import posixpath
from pathlib import Path
from urllib.parse import urlsplit
import xml.etree.ElementTree as ET
from zipfile import ZipFile

TYPE = '{http://www.idpf.org/2007/ops}type'


def classes(node):
    return node.get('class', '').split()


def prose(node):
    if node.tag == '{http://www.w3.org/1998/Math/MathML}math':
        # Ignore XML indentation between MathML tokens. Keep prose spaces
        # around the formula, including the tail of the math element.
        yield ''.join(part.strip(' \t\n\r') for part in node.itertext())
        return
    yield node.text or ''
    for child in node:
        yield from prose(child)
        yield child.tail or ''


def paragraphs(node):
    return [' '.join(''.join(prose(p)).split()) for p in node.findall('./{*}p')]


def check(epub, cards_path):
    data = cards_path.read_text(encoding='utf-8').strip()
    prefix = 'window.CLL_WORDS = '
    assert data.startswith(prefix) and data.endswith(';'), 'Invalid card script'
    cards = json.loads(data[len(prefix):-1])
    with ZipFile(epub) as publication:
        members = publication.namelist()
        assert not any(name.endswith(('word-notes.xhtml', 'words-data.js')) for name in members)
        pages = {name: ET.fromstring(publication.read(name))
                 for name in members if name.endswith(('.html', '.xhtml'))}
        package_name = next(name for name in members if name.endswith('.opf'))
        package = ET.fromstring(publication.read(package_name))
    manifest = {item.get('id'): posixpath.join(posixpath.dirname(package_name), item.get('href'))
                for item in package.findall('./{*}manifest/{*}item')}
    linear_pages = {manifest[item.get('idref')] for item in package.findall('./{*}spine/{*}itemref')
                    if item.get('linear', 'yes') == 'yes'}
    glossary = {}
    targets = set()
    for name, page in pages.items():
        for section in page.findall('.//{*}section'):
            if 'glossary' not in classes(section):
                continue
            assert name in linear_pages, f'{name}: glossary is outside the normal reading flow'
            for group in section.findall('.//{*}ul'):
                if 'epub-glossary-entries' not in classes(group):
                    continue
                for entry in group:
                    assert entry.tag.endswith('}li') and 'glossary-entry' in classes(entry)
                    term, definition = entry
                    entry_id = term.get('id', '')
                    assert 'dt' in classes(term) and entry_id.startswith('valsi-'), entry_id
                    assert 'glossdef' in classes(definition), entry_id
                    assert 'dd' not in classes(definition) and not definition.get('style'), entry_id
                    target = definition.find(f'./{{*}}div[@id="def-{entry_id}"]')
                    if target is not None:
                        assert target.get(TYPE) == 'footnote' and target[0].tag.endswith('}p'), entry_id
                        assert not target.get('class') and not target.get('style'), entry_id
                        targets.add((name, target.get('id')))
                        definition = target
                    assert entry_id not in glossary, f'Duplicate glossary entry {entry_id}'
                    glossary[entry_id] = paragraphs(definition)
    assert glossary and glossary.keys() == cards.keys(), 'Card and glossary IDs differ'
    for entry_id, definition in glossary.items():
        card = cards[entry_id]
        assert set(card) - {'audio'} == {'word', 'definition'}, entry_id
        # The HTML word card plays this recording. The ePub has no audio.
        assert 'audio' not in card or (isinstance(card['audio'], str) and card['audio'].endswith('.mp3')), entry_id
        content = ET.fromstring(f'<definition>{card["definition"]}</definition>')
        assert definition and paragraphs(content) == definition, f'{entry_id}: paragraphs differ'

    links = []
    for name, page in pages.items():
        for link in page.findall('.//{*}a'):
            href = urlsplit(link.get('href', ''))
            if 'glossterm' not in classes(link) or href.scheme or href.netloc:
                continue
            if not href.fragment.startswith(('valsi-', 'def-valsi-')):
                continue
            dest = posixpath.normpath(posixpath.join(posixpath.dirname(name), href.path)) if href.path else name
            assert link.get(TYPE) == 'noteref' and (dest, href.fragment) in targets, f'{name}: {link.get("href")}'
            links.append((dest, href.fragment))
    assert links and set(links) == targets, 'Glossary targets must have visible word links'
    print(f'{len(glossary)} identical card and glossary definitions, {len(links)} word links to {len(targets)} targets')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('epub', type=Path)
    parser.add_argument('cards', type=Path)
    args = parser.parse_args()
    check(args.epub, args.cards)
