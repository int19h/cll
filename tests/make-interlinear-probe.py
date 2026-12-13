#!/usr/bin/env python3
"""Build a probe ePub for interlinear examples from a built ePub.

Usage: make-interlinear-probe.py [--title=TEXT] BUILT.epub PROBE.epub [PAGE ...]

The probe ePub is a copy of the built ePub with the measuring script
tests/interlinear-probe.js on some pages. A reader that runs scripts shows
the result in a pre element at the top of each of these pages. The default
pages are the picture captions page and three pages with many paired
examples. The probe book has its own title and identifier, so a reader
keeps it apart from the real book and from probe books of other builds.
The default title ends with the first eight hex digits of the SHA-256 of
the built ePub. --title sets another title. The identifier follows both the
built ePub and the script. The probe ePub is a test tool: it never
ships, and the release build does not run this script.
"""
import hashlib
import os
import re
import sys
import uuid
from xml.sax.saxutils import escape
import zipfile

PAGES = ['section-captions.html', 'section-sample-dialogue.html',
         'section-pretty-school-groupings.html', 'section-logical-connection.html']
SCRIPT = 'interlinear-probe.js'
TITLE = 'CLL interlinear probe'


def main(argv):
    args = argv[1:]
    title = None
    if args and args[0].startswith('--title='):
        title = args.pop(0)[len('--title='):]
    if len(args) < 2 or not (title is None or title.strip()):
        sys.exit(__doc__)
    source, target, pages = args[0], args[1], args[2:] or PAGES
    if os.path.exists(target):
        sys.exit(f'{target} exists')
    script = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), SCRIPT), 'rb').read()
    digest = hashlib.sha256(open(source, 'rb').read()).hexdigest()
    title = title or f'{TITLE} {digest[:8]}'
    with zipfile.ZipFile(source) as book:
        names = book.namelist()
        container = book.read('META-INF/container.xml').decode('utf-8')
        opf_name = re.search(r'full-path="([^"]+)"', container).group(1)
        base = os.path.dirname(opf_name)
        files = {name: book.read(name) for name in names}
    opf = files[opf_name].decode('utf-8')
    # Each sample page: the script in its head, and the property scripted.
    for page in pages:
        name = os.path.join(base, page) if base else page
        if name not in files:
            sys.exit(f'no page {page} in {source}')
        html = files[name].decode('utf-8')
        html, count = re.subn(r'</head>', f'<script src="{SCRIPT}"></script></head>', html, count=1)
        if count != 1:
            sys.exit(f'no head in {page}')
        files[name] = html.encode('utf-8')
        item = re.search(r'<item\b[^>]*\bhref="' + re.escape(page) + r'"[^>]*/>', opf)
        if not item:
            sys.exit(f'no manifest item for {page}')
        tag = item.group(0)
        if 'properties="' in tag:
            new = re.sub(r'properties="([^"]*)"', lambda m: f'properties="{m.group(1)} scripted"', tag)
        else:
            new = tag.replace('<item ', '<item properties="scripted" ', 1)
        opf = opf.replace(tag, new, 1)
    opf, count = re.subn(r'(<manifest\b[^>]*>)',
                         rf'\1\n<item id="interlinearprobejs" href="{SCRIPT}" media-type="application/javascript"/>', opf, count=1)
    if count != 1:
        sys.exit('no manifest')
    # Its own title and identifier, derived from the built ePub.
    opf, count = re.subn(r'(<dc:title\b[^>]*>)[^<]*(</dc:title>)', lambda m: m.group(1) + escape(title) + m.group(2), opf, count=1)
    if count != 1:
        sys.exit('no title')
    # The identifier follows the built ePub and the script, so a new probe
    # script gives a new book.
    identifier = uuid.uuid5(uuid.NAMESPACE_URL, 'interlinear-probe:' + digest + ':' + hashlib.sha256(script).hexdigest())
    opf, count = re.subn(r'(<dc:identifier\b[^>]*>)[^<]*(</dc:identifier>)', rf'\g<1>urn:uuid:{identifier}\g<2>', opf, count=1)
    if count != 1:
        sys.exit('no identifier')
    files[opf_name] = opf.encode('utf-8')
    files[os.path.join(base, SCRIPT) if base else SCRIPT] = script
    # mimetype first and stored, as the ePub format asks.
    with zipfile.ZipFile(target, 'w') as out:
        out.writestr(zipfile.ZipInfo('mimetype'), files.pop('mimetype'), compress_type=zipfile.ZIP_STORED)
        for name, data in files.items():
            out.writestr(name, data, compress_type=zipfile.ZIP_DEFLATED)
    print(f'{target}: {len(pages)} pages with the probe, title {title}, identifier urn:uuid:{identifier}')


if __name__ == '__main__':
    main(sys.argv)
