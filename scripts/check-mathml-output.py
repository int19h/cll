#!/usr/bin/env python3
"""Check the MathML shape in built HTML directories and EPUB archives."""

import argparse
from collections import Counter
import json
from pathlib import Path
import xml.etree.ElementTree as ET
from zipfile import ZipFile

MATH = '{http://www.w3.org/1998/Math/MathML}math'
PAGE_EXTENSIONS = {'.html', '.xhtml'}


def documents(path):
    if path.is_dir():
        for page in sorted(path.rglob('*')):
            if page.is_file() and page.suffix in PAGE_EXTENSIONS:
                yield str(page.relative_to(path)), page.read_bytes()
            elif page.name == 'words-data.js':
                data = page.read_text(encoding='utf-8').strip()
                prefix = 'window.CLL_WORDS = '
                if not data.startswith(prefix) or not data.endswith(';'):
                    raise ValueError(f'{page}: expected the generated word card table')
                for key, card in json.loads(data[len(prefix):-1]).items():
                    for field in ('definition', 'notes'):
                        if field in card:
                            yield f'{page.relative_to(path)}:{key}:{field}', f'<card>{card[field]}</card>'
    else:
        with ZipFile(path) as archive:
            for member in sorted(archive.namelist()):
                if Path(member).suffix in PAGE_EXTENSIONS:
                    yield member, archive.read(member)


def check(path):
    counts = Counter()
    first = {}
    for name, markup in documents(path):
        try:
            root = ET.fromstring(markup, parser=ET.XMLParser(
                target=ET.TreeBuilder(insert_comments=True, insert_pis=True)))
        except ET.ParseError as error:
            raise SystemExit(f'{path}:{name}: {error}') from error
        for node in root.iter():
            if node.tag == MATH:
                counts['MathML'] += 1
                if sum(isinstance(child.tag, str) for child in node) > 1:
                    problem = 'MathML with multiple top-level children'
                    counts[problem] += 1
                    first.setdefault(problem, name)
            if 'math-nobreak' in node.get('class', '').split():
                counts['math-nobreak'] += 1
                if (len(node) != 1 or node[0].tag != MATH or (node.text or '').strip()
                        or (node[0].tail or '').strip()):
                    problem = 'math-nobreak with content other than one math element'
                    counts[problem] += 1
                    first.setdefault(problem, name)
    print(f"{path}: {counts['MathML']} MathML expressions and {counts['math-nobreak']} inline boxes")
    for problem, name in first.items():
        print(f'  {counts[problem]} × {problem} (first in {name})')
    if not counts['MathML']:
        print('  no MathML expressions found')
    return not first and counts['MathML'] > 0


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('output', type=Path, nargs='+')
    args = cli.parse_args()
    raise SystemExit(0 if all([check(path) for path in args.output]) else 1)
