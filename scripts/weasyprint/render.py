#!/usr/bin/env python3
"""Prepare CLL print XHTML, typeset mathematics, and paginate linked indexes."""
import argparse
import gc
import hashlib
import json
import logging
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import unquote

from lxml import etree, html
from weasyprint import HTML, __version__ as weasyprint_version
from weasyprint.text.fonts import FontConfiguration
from weasyprint.urls import URLFetcher


def _refuse_symlink(path: Path, label: str) -> None:
    if path.is_symlink():
        raise RuntimeError(f'Refusing symbolic link at {label}: {path}')


def _resolve_checked_path(target: Path, label: str, *, build_root: Path | None) -> Path:
    """Resolve the build root once and check only components strictly below it.

    A top-level build/ symbolic link to an external folder is supported; links
    below the resolved build root are refused.
    """
    if build_root is None:
        _refuse_symlink(target, label)
        return target.parent.resolve() / target.name

    base_real = build_root.resolve()
    if not base_real.is_dir():
        raise RuntimeError(f'Build directory does not exist: {build_root}')

    target_lex = Path(os.path.abspath(target))
    matched_prefix = None
    cur_pref = Path(target_lex.anchor)
    for part in target_lex.parts[1:]:
        cur_pref = cur_pref / part
        if os.path.exists(cur_pref) and cur_pref.resolve() == base_real:
            matched_prefix = cur_pref
            break

    if matched_prefix is None:
        raise RuntimeError(f'{label} lies outside build directory {base_real}: {target}')

    rel = target_lex.relative_to(matched_prefix)
    if not rel.parts:
        raise RuntimeError(f'{label} must lie strictly inside build directory {base_real}: {target}')

    cur = base_real
    for part in rel.parts:
        cur = cur / part
        _refuse_symlink(cur, label)
    return cur


def _atomic_write_bytes(target: Path, payload: bytes, label: str) -> None:
    _refuse_symlink(target, label)
    fd, tmp_name = tempfile.mkstemp(prefix=f'.{target.name}.', dir=str(target.parent))
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, 'wb') as handle:
            handle.write(payload)
        os.chmod(tmp_path, 0o644)
        _refuse_symlink(target, label)
        os.replace(tmp_path, target)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise


def has_class(node, name):
    return name in node.get('class', '').split()


def typeset_math(tree, directory, build_dir=None):
    nodes = list(tree.iter('math'))
    if not nodes and not os.environ.get('CLL_MATHJAX_DIR'):
        return {'expressions': 0, 'version': None}
    resolver = Path(__file__).resolve().parents[1] / 'mathjax_packages.rb'
    command = ['ruby', str(resolver)]
    if build_dir is not None:
        command.append(str(build_dir))
    packages = subprocess.run(command, text=True, capture_output=True)
    if packages.returncode:
        raise RuntimeError(packages.stderr.strip())
    if packages.stderr:
        sys.stderr.write(packages.stderr)
    if not nodes:
        return {'expressions': 0, 'version': None}
    inputs = [etree.tostring(node, encoding='unicode', with_tail=False) for node in nodes]
    env = os.environ.copy()
    env['CLL_MATHJAX_DIR'] = packages.stdout.rstrip('\n')
    try:
        result = subprocess.run(
            ['node', str(Path(__file__).with_name('mathjax.cjs'))],
            input=json.dumps(inputs), capture_output=True, text=True, check=True, env=env,
        )
    except subprocess.CalledProcessError as error:
        raise RuntimeError(f'MathJax conversion failed:\n{error.stderr}') from error
    rendered = json.loads(result.stdout)
    if len(rendered['expressions']) != len(nodes):
        raise ValueError('MathJax returned the wrong number of expressions')
    for node, expression in zip(nodes, rendered['expressions']):
        replacement = html.fragment_fromstring(expression)
        replacement.tail = node.tail
        # Preserve source anchors on the mathematical expression itself.
        if node.get('id'):
            replacement.set('id', node.get('id'))
        node.getparent().replace(node, replacement)
    fonts_dst = directory / 'mathjax-fonts'
    _refuse_symlink(fonts_dst, 'WeasyPrint MathJax fonts folder')
    if fonts_dst.is_dir():
        for inner in fonts_dst.rglob('*'):
            _refuse_symlink(inner, 'WeasyPrint MathJax font entry')
    shutil.copytree(rendered['fonts'], fonts_dst, dirs_exist_ok=True)
    _atomic_write_bytes(directory / 'mathjax.css', rendered['css'].encode('utf-8'), 'WeasyPrint MathJax CSS')
    head = tree.find('head')
    head.append(etree.Element('link', rel='stylesheet', href='mathjax.css'))
    return {'expressions': len(nodes), 'version': rendered['version']}


def preserve_hidden_index_anchors(tree):
    """Keep metadata-only index targets at the hidden list's document location."""
    count = 0
    for hidden in list(tree.iter()):
        if not has_class(hidden, 'display-none'):
            continue
        if any(has_class(parent, 'display-none') for parent in hidden.iterancestors()):
            continue
        anchors = [node for node in hidden.iter('a') if node.get('id') and has_class(node, 'indexterm')]
        if not anchors:
            continue
        marker = etree.Element('div', {'class': 'index-markers'})
        hidden.addprevious(marker)
        for anchor in anchors:
            if ''.join(anchor.itertext()).strip():
                raise ValueError('An index metadata anchor contains hidden text')
            parent, previous = anchor.getparent(), anchor.getprevious()
            if previous is None:
                parent.text = (parent.text or '') + (anchor.tail or '')
            else:
                previous.tail = (previous.tail or '') + (anchor.tail or '')
            anchor.tail = None
            marker.append(anchor)
            count += 1
    return count


def collect_indexes(tree):
    """Keep index terms and see-also markup, replacing only page references."""
    groups = []
    for entry in tree.iter('dt'):
        if not any(has_class(parent, 'whole-index') for parent in entry.iterancestors()):
            continue
        links = [child for child in entry if child.tag == 'a' and has_class(child, 'indexterm')]
        if not links:
            continue
        positions = [entry.index(link) for link in links]
        if positions != list(range(positions[0], positions[-1] + 1)):
            raise ValueError('Unexpected markup between index page references')
        if any((link.tail or '').strip(' ,\n\t\r') for link in links[:-1]):
            raise ValueError('Unexpected text between index page references')
        targets = []
        for link in links:
            href = link.get('href', '')
            if not href.startswith('#'):
                raise ValueError(f'Nonlocal index reference: {href}')
            targets.append(unquote(href[1:]))
        span = etree.Element('span', {'class': 'index-pages'})
        span.text = '0'
        span.tail = links[-1].tail
        entry.insert(positions[0], span)
        for link in links:
            entry.remove(link)
        groups.append((span, targets))
    return groups


def page_ranges(targets, pages):
    """Sort and deduplicate pages, then retain links at both range endpoints."""
    by_page = {}
    for target in targets:
        if target not in pages:
            raise ValueError(f'Index target is missing from rendered pages: {target}')
        by_page.setdefault(pages[target], target)
    ranges = []
    for page in sorted(by_page):
        endpoint = (page, by_page[page])
        if ranges and page == ranges[-1][-1][0] + 1:
            ranges[-1] = (ranges[-1][0], endpoint)
        else:
            ranges.append((endpoint, endpoint))
    return ranges


def collect_page_refs(tree):
    """Collect local ToC and inline xref links for converged page numbering.

    WeasyPrint 70.0's compute_content_list() passes the unresolved attr(href)
    token to anchor_name_from_token(), which returns None, so
    missing_target_counters is keyed by None instead of the target anchor name.
    When filling in forward references causes a later page shift, WeasyPrint
    never invalidates earlier referencing pages, leaving stale page numbers on
    ToC entries and earlier inline xrefs (issue #337). Writing converged page
    numbers into data-page inside the existing multi-pass loop avoids the bug.
    """
    refs = []
    for link in tree.iter('a'):
        href = link.get('href', '')
        if not href.startswith('#'):
            continue
        in_toc = any(
            parent.tag == 'div' and has_class(parent, 'toc')
            for parent in link.iterancestors()
        )
        if not (in_toc or has_class(link, 'xref')):
            continue
        target = unquote(href[1:])
        if not target:
            continue
        link.set('data-page', '0')
        refs.append((link, target))
    return refs


def resolve_page_refs(refs, pages):
    """Return rendered 1-based page numbers for every collected ToC/xref link."""
    resolved = []
    for _, target in refs:
        if target not in pages:
            raise ValueError(f'Page reference target is missing from rendered pages: {target}')
        resolved.append(pages[target])
    return resolved


def write_index(span, ranges):
    tail = span.tail
    span.clear()
    span.set('class', 'index-pages')
    span.tail = tail
    for index, (start, end) in enumerate(ranges):
        if index:
            span[-1].tail = ', '
        link = etree.SubElement(span, 'a', href='#' + start[1])
        link.text = str(start[0])
        if start[0] != end[0]:
            link.tail = '–'
            link = etree.SubElement(span, 'a', href='#' + end[1])
            link.text = str(end[0])


class RenderErrors(logging.Handler):
    def __init__(self):
        super().__init__(logging.ERROR)
        self.messages = []

    def emit(self, record):
        self.messages.append(record.getMessage())


def prepared_path(directory):
    """Working copy beside the input folder, never inside it.

    The Makefile recipe runs an XML cleanup over the input folder. This
    file is HTML serialization, not XML, so a copy inside that folder
    makes the next build fail in the cleanup. A sibling folder keeps
    the cleanup's input exactly what xmlto wrote.
    """
    return directory.with_name(directory.name + '-work') / 'cll-weasyprint.html'


def render(input_path, output_path, max_passes=8, *, build_dir=None):
    base_real = Path(build_dir).resolve() if build_dir is not None else None
    input_path = _resolve_checked_path(
        Path(input_path), 'WeasyPrint input XHTML', build_root=base_real,
    )
    output_path = _resolve_checked_path(
        Path(output_path), 'WeasyPrint output PDF', build_root=base_real,
    )
    tree = html.parse(str(input_path), parser=html.HTMLParser(encoding='utf-8')).getroot()
    directory = input_path.parent
    # The input is already processed XHTML. Do not fetch its old external DTD.
    for script in list(tree.iter('script')):
        script.getparent().remove(script)
    hidden_anchors = preserve_hidden_index_anchors(tree)
    math = typeset_math(tree, directory, base_real)
    tree.find('head').append(etree.Element('link', rel='stylesheet', href='weasyprint.css'))
    indexes = collect_indexes(tree)
    page_refs = collect_page_refs(tree)
    prepared_raw = prepared_path(directory)
    if base_real is not None:
        prepared = _resolve_checked_path(
            prepared_raw, 'WeasyPrint working HTML', build_root=base_real,
        )
    else:
        _refuse_symlink(prepared_raw.parent, 'WeasyPrint working directory')
        prepared = prepared_raw
    prepared.parent.mkdir(parents=True, exist_ok=True)
    _refuse_symlink(prepared, 'WeasyPrint working HTML')
    font_config = FontConfiguration()
    errors = RenderErrors()
    logger = logging.getLogger('weasyprint')
    logger.addHandler(errors)
    previous = None
    seen = set()
    try:
        for pass_number in range(1, max_passes + 1):
            _atomic_write_bytes(
                prepared,
                html.tostring(tree, encoding='utf-8', doctype='<!doctype html>'),
                'WeasyPrint working HTML',
            )
            print(f'WeasyPrint pagination pass {pass_number}', flush=True)
            fetcher = URLFetcher(allowed_protocols=('file', 'data'), fail_on_errors=True)
            # Relative references name files beside the input, not beside
            # the working copy, so keep the input folder as the base.
            document = HTML(filename=str(prepared), base_url=directory.as_uri() + '/',
                            encoding='utf-8', url_fetcher=fetcher).render(font_config=font_config)
            if errors.messages:
                raise RuntimeError('WeasyPrint reported errors:\n' + '\n'.join(errors.messages))
            pages = {anchor: number for number, page in reversed(list(enumerate(document.pages, 1)))
                     for anchor in page.anchors}
            ranges = [page_ranges(targets, pages) for _, targets in indexes]
            ref_pages = resolve_page_refs(page_refs, pages)
            signature = json.dumps({'indexes': ranges, 'refs': ref_pages})
            if (not indexes and not page_refs) or signature == previous:
                temporary = output_path.with_suffix('.pdf.tmp')
                _refuse_symlink(temporary, 'WeasyPrint temporary PDF')
                _refuse_symlink(output_path, 'WeasyPrint output PDF')
                try:
                    document.write_pdf(str(temporary))
                    if errors.messages:
                        raise RuntimeError('PDF writing failed:\n' + '\n'.join(errors.messages))
                    _refuse_symlink(output_path, 'WeasyPrint output PDF')
                    os.replace(temporary, output_path)
                finally:
                    temporary.unlink(missing_ok=True)
                report = {
                    'pages': len(document.pages), 'passes': pass_number,
                    'weasyprint': weasyprint_version,
                    'input_sha256': hashlib.sha256(input_path.read_bytes()).hexdigest(),
                    'prepared_sha256': hashlib.sha256(prepared.read_bytes()).hexdigest(),
                    'mathjax': math,
                    'relocated_hidden_index_anchors': hidden_anchors,
                    'index_entries': len(indexes),
                    'page_refs': len(page_refs),
                    'index_targets': {target: pages[target] for _, targets in indexes for target in targets},
                }
                _atomic_write_bytes(
                    directory / 'render-report.json',
                    (json.dumps(report, indent=2) + '\n').encode('utf-8'),
                    'WeasyPrint render report',
                )
                print(f'Wrote {output_path}: {len(document.pages)} pages', flush=True)
                return report
            if signature in seen:
                raise RuntimeError('Pagination oscillates instead of converging')
            seen.add(signature)
            previous = signature
            for (span, _), entries in zip(indexes, ranges):
                write_index(span, entries)
            for (link, _), page_number in zip(page_refs, ref_pages):
                link.set('data-page', str(page_number))
            del document
            gc.collect()
        raise RuntimeError(f'Pagination did not converge after {max_passes} passes')
    finally:
        logger.removeHandler(errors)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--build-dir', type=Path, help='Build directory for the shared MathJax packages')
    args = parser.parse_args()
    logging.basicConfig(level=logging.WARNING)
    render(args.input, args.output, build_dir=args.build_dir)
