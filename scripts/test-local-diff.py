#!/usr/bin/env python3
"""Test local DocBook comparison pages built by scripts/diff_official (issues #405, #458).

When run directly as `python3 scripts/test-local-diff.py`, this script:
  1. Unit-tests previous-release selection (skipping prereleases, distinguishing
     +dev builds from release tags, and returning empty for the oldest release)
     and failure reporting on missing inputs.
  2. Builds a small fixture book's xhtml_no_chunks and a local DocBook comparison
     of a small edit using scripts/diff_official, and checks that both output
     pages (difference.html and difference_prefixed.html) have the site's
     comparison structure and resolve every asset from ../xhtml_no_chunks/.

When given `--fixture-builddir DIR --outname NAME` (used by CI's
word-cards-browser job, where DIR/xhtml_no_chunks is already built with -s),
it runs the unit checks, builds the comparison of the four CI fixture chapters
into DIR/NAME/, and verifies the output pages in place so browser checks can
open DIR/NAME/difference{,_prefixed}.html directly from disk.
"""
import argparse
from html.parser import HTMLParser
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
DIFF_OFFICIAL = ROOT / 'scripts' / 'diff_official'
CI_FIXTURES = (
    'tests/fixtures/word-card-chapter.xml',
    'tests/fixtures/screen-font-size-chapter.xml',
    'tests/fixtures/page-width-chapter.xml',
    'tests/fixtures/language-boundaries-chapter.xml',
)


class _AssetAndStructureParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.asset_urls = []
        self.meta_tags = []
        self.ids = set()
        self.classes = set()
        self.has_manifest = False

    def handle_starttag(self, tag, attrs):
        attr_map = dict(attrs)
        if tag == 'html' and 'manifest' in attr_map:
            self.has_manifest = True
        if 'id' in attr_map:
            self.ids.add(attr_map['id'])
        if 'class' in attr_map:
            self.classes.update(attr_map['class'].split())
        if tag == 'meta':
            self.meta_tags.append(attr_map)
        for attr in ('href', 'src'):
            val = attr_map.get(attr)
            if val and not val.startswith(('#', 'http:', 'https:', 'data:', 'mailto:')):
                self.asset_urls.append((tag, attr, val))


def stage_checkout_skeleton(dest: Path) -> None:
    """Create a lightweight staged source tree without top-level directory symlinks."""
    dest.mkdir(parents=True, exist_ok=True)
    shutil.copy2(ROOT / '.env', dest / '.env')
    shutil.copy2(ROOT / 'cll_build', dest / 'cll_build')
    shutil.copytree(ROOT / 'dtd', dest / 'dtd')

    dict_dest = dest / 'dictionary'
    dict_dest.mkdir()
    for item in (ROOT / 'dictionary').iterdir():
        os.symlink(item, dict_dest / item.name)

    assets_dest = dest / 'assets'
    assets_dest.mkdir()
    for subdir in ('css', 'scripts'):
        shutil.copytree(ROOT / 'assets' / subdir, assets_dest / subdir)
    fonts_dest = assets_dest / 'fonts'
    for dirpath, dirnames, filenames in os.walk(ROOT / 'assets' / 'fonts'):
        rel_dir = Path(dirpath).relative_to(ROOT / 'assets' / 'fonts')
        target_dir = fonts_dest / rel_dir
        target_dir.mkdir(parents=True, exist_ok=True)
        if 'vrude' in rel_dir.parts:
            continue
        for fname in filenames:
            os.symlink(Path(dirpath) / fname, target_dir / fname)
    (fonts_dest / 'vrude').mkdir(parents=True, exist_ok=True)
    media_dest = assets_dest / 'media'
    media_dest.mkdir()
    for item in (ROOT / 'assets' / 'media').iterdir():
        if item.is_file():
            os.symlink(item, media_dest / item.name)

    scripts_dest = dest / 'scripts'
    scripts_dest.mkdir()
    for item in (ROOT / 'scripts').iterdir():
        os.symlink(item, scripts_dest / item.name)
    # Makefile is edited in the annotated copy by diff_official; copy it as a real file.
    (scripts_dest / 'Makefile').unlink()
    shutil.copy2(ROOT / 'scripts' / 'Makefile', scripts_dest / 'Makefile')

    xml_dest = dest / 'xml'
    xml_dest.mkdir()
    for item in (ROOT / 'xml').iterdir():
        if item.name == 'docbook-xsl-1.78.1':
            continue
        shutil.copy2(item, xml_dest / item.name)
    if (ROOT / 'xml' / 'docbook-xsl-1.78.1').is_dir():
        shutil.copytree(ROOT / 'xml' / 'docbook-xsl-1.78.1', xml_dest / 'docbook-xsl-1.78.1')


def prepare_fixture_trees(work: Path, chapters):
    """Build old and new trees where chapter 1 has added, changed, and deleted DocBook material."""
    old_tree = work / 'old-tree'
    new_tree = work / 'new-tree'
    (old_tree / 'chapters').mkdir(parents=True)
    stage_checkout_skeleton(new_tree)
    (new_tree / 'chapters').mkdir()

    for idx, rel in enumerate(chapters, 1):
        name = f'{idx:02d}-{Path(rel).name}'
        text = (ROOT / rel).read_text(encoding='utf-8')
        if idx == 1:
            old_text = text.replace(
                'compare (<place>x1</place>), and',
                'compare the earlier wording for (<place>x1</place>), and',
                1,
            ).replace(
                '  </section>\n</chapter>',
                '    <para>A paragraph removed from the previous edition.</para>\n'
                '  </section>\n'
                '  <section xml:id="section-removed-note">\n'
                '    <title>Removed note</title>\n'
                '    <para>An obsolete section kept struck through in comparisons.</para>\n'
                '  </section>\n'
                '</chapter>',
                1,
            )
            new_text = text.replace(
                '  </section>\n</chapter>',
                '    <para>A freshly added note about <valsi>klama</valsi> in this edition.</para>\n'
                '  </section>\n'
                '</chapter>',
                1,
            )
            assert old_text != text and new_text != text, f'fixture edit did not match {rel}'
        else:
            old_text = text
            new_text = text
        (old_tree / 'chapters' / name).write_text(old_text, encoding='utf-8')
        (new_tree / 'chapters' / name).write_text(new_text, encoding='utf-8')

    return old_tree, new_tree


def verify_comparison_outputs(tc: unittest.TestCase, builddir: Path, outname: str,
                              old_label: str, new_label: str) -> None:
    outdir = builddir / outname
    tc.assertTrue(outdir.is_dir(), f'missing comparison directory {outdir}')
    entries = sorted(p.name for p in outdir.iterdir())
    tc.assertEqual(entries, ['difference.html', 'difference_prefixed.html'],
                   f'unexpected files in {outdir}: {entries}')

    for variant in ('difference.html', 'difference_prefixed.html'):
        page_path = outdir / variant
        html = page_path.read_text(encoding='utf-8')
        parser = _AssetAndStructureParser()
        parser.feed(html)
        parser.close()

        tc.assertFalse(parser.has_manifest, f'{variant} kept an appcache manifest attribute')
        tc.assertIn('diff-banner', parser.classes, f'{variant} lacks .diff-banner')
        tc.assertIn('diff-reading-bar', parser.ids, f'{variant} lacks #diff-reading-bar')
        tc.assertIn('diff-reading-contents', parser.ids, f'{variant} lacks #diff-reading-contents')
        tc.assertIn(f'Changes from {old_label} to {new_label}.', html)

        # Inline, block, and ToC change markers from the site's DocBook builder.
        tc.assertIn('added', parser.classes, f'{variant} lacks .added markup')
        tc.assertIn('deleted', parser.classes, f'{variant} lacks .deleted markup')
        tc.assertTrue(
            any(c.startswith('diff-toc-') for c in parser.classes),
            f'{variant} lacks table-of-contents change markers',
        )
        tc.assertIn('earlier wording', html, f'{variant} omitted deleted inline text')
        tc.assertIn('removed from the previous edition', html, f'{variant} omitted deleted paragraph')
        tc.assertIn('Removed note', html, f'{variant} omitted deleted section')
        tc.assertIn('freshly added note', html, f'{variant} omitted added paragraph')
        tc.assertRegex(html, r'<a class="glossterm" href="#valsi-klama">')

        if variant == 'difference_prefixed.html':
            tc.assertIn('diffmark', parser.classes)
            tc.assertIn('[+]', html)
            tc.assertIn('[\u2212]', html)
            tc.assertIn('In this version, a text marker comes before each change', html)
        else:
            tc.assertNotIn('<span class="diffmark">', html)

        # Book-only preview metadata and book theme assets stay out of comparison pages.
        for meta in parser.meta_tags:
            key = (meta.get('name') or meta.get('property') or '').lower()
            tc.assertFalse(
                key in ('description', 'twitter:card', 'theme-color') or key.startswith('og:'),
                f'{variant} kept book preview metadata: {meta}',
            )

        # Every relative asset URL must point into ../xhtml_no_chunks/ and exist on disk.
        url_values = [u for _, _, u in parser.asset_urls]
        tc.assertIn('../xhtml_no_chunks/final.css', url_values, f'{variant} missing final.css link')
        tc.assertIn('../xhtml_no_chunks/assets/css/word-cards.css', url_values,
                    f'{variant} missing word-cards.css link')
        tc.assertIn('../xhtml_no_chunks/assets/scripts/word-cards.js', url_values,
                    f'{variant} missing word-cards.js script')
        tc.assertIn('../xhtml_no_chunks/assets/scripts/offline.js', url_values,
                    f'{variant} missing offline.js script')
        for forbidden in ('theme.css', 'forced-colors.css', 'reading-bar.css', 'theme.js'):
            tc.assertFalse(
                any(u.endswith('/' + forbidden) or u == forbidden for u in url_values),
                f'{variant} unexpectedly linked book-only asset {forbidden}: {url_values}',
            )

        for tag, attr, rel_url in parser.asset_urls:
            clean_rel = rel_url.split('?', 1)[0].split('#', 1)[0]
            tc.assertTrue(
                clean_rel.startswith('../xhtml_no_chunks/'),
                f'{variant} {tag}[{attr}]={rel_url!r} does not load from ../xhtml_no_chunks/',
            )
            resolved = (outdir / clean_rel).resolve()
            tc.assertTrue(
                resolved.is_file() and resolved.stat().st_size > 0,
                f'{variant} {tag}[{attr}]={rel_url!r} resolves to missing/empty {resolved}',
            )

        # Also check that word-cards.js data-words-src resolves next to word-cards.js.
        m = re.search(
            r'<script\b[^>]*\bsrc="([^"]*word-cards\.js)"[^>]*\bdata-words-src="([^"]+)"'
            r'|<script\b[^>]*\bdata-words-src="([^"]+)"[^>]*\bsrc="([^"]*word-cards\.js)"',
            html,
        )
        tc.assertIsNotNone(m, f'{variant} missing data-words-src on word-cards.js')
        script_src = m.group(1) or m.group(4)
        data_src = m.group(2) or m.group(3)
        words_file = ((outdir / script_src).parent / data_src).resolve()
        tc.assertTrue(words_file.is_file() and words_file.stat().st_size > 0,
                      f'{variant} words-data file missing at {words_file}')


class LocalDiffUnitTests(unittest.TestCase):
    def _site_versions_sh(self) -> str:
        for ref in ('origin/pages', 'pages', 'upstream/pages'):
            res = subprocess.run(
                ['git', '-C', str(ROOT), 'show', f'{ref}:scripts/site-versions.sh'],
                capture_output=True, text=True,
            )
            if res.returncode == 0:
                return res.stdout
        subprocess.run(['git', '-C', str(ROOT), 'fetch', '-q', '--depth=1', 'origin', 'pages'],
                       check=True)
        return subprocess.run(
            ['git', '-C', str(ROOT), 'show', 'FETCH_HEAD:scripts/site-versions.sh'],
            check=True, capture_output=True, text=True,
        ).stdout

    def test_previous_release_selection_skips_prereleases_and_handles_dev(self):
        site_sh_text = self._site_versions_sh()
        tsv_text = '\n'.join([
            '1.3.8-rc1\tedition/1.3.8-rc1\thtml,epub,pdf,pdf-weasyprint',
            '1.3.7\tedition/1.3.7\thtml,epub,pdf,pdf-weasyprint',
            '1.3.6\tedition/1.3.6\thtml,epub,pdf,pdf-weasyprint',
            '1.3.6-rc1\tedition/1.3.6-rc1\thtml,epub,pdf',
            '1.3.2\tedition/1.3.2',
        ]) + '\n'
        cases = [
            ('colojban-1.3.7+dev', '1.3.7\tedition/1.3.7'),
            ('colojban-1.3.8-rc1+dev', '1.3.7\tedition/1.3.7'),
            ('colojban-1.3.8-rc2', '1.3.7\tedition/1.3.7'),
            ('colojban-1.3.7', '1.3.6\tedition/1.3.6'),
            ('colojban-1.3.6', '1.3.2\tedition/1.3.2'),
            ('colojban-1.3.6-rc1', '1.3.2\tedition/1.3.2'),
            ('colojban-1.3.2', ''),
        ]
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            site_sh = work / 'site-versions.sh'
            tsv = work / 'versions.tsv'
            site_sh.write_text(site_sh_text, encoding='utf-8')
            tsv.write_text(tsv_text, encoding='utf-8')
            tree = work / 'tree'
            tree.mkdir()
            for env_version, expected in cases:
                (tree / '.env').write_text(f'VERSION="{env_version}"\n', encoding='utf-8')
                res = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL), '--new-tree', str(tree),
                     '--resolve-previous', str(tsv), str(site_sh)],
                    capture_output=True, text=True,
                )
                self.assertEqual(res.returncode, 0, f'{env_version}: {res.stderr}')
                self.assertEqual(res.stdout.strip(), expected, env_version)

    def test_missing_built_html_and_bad_pages_ref_fail_cleanly(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            (work / '.env').write_text('VERSION="colojban-1.3.7+dev"\n', encoding='utf-8')
            (work / 'cll_build').write_text('#!/bin/bash\n', encoding='utf-8')
            missing_html = subprocess.run(
                ['bash', str(DIFF_OFFICIAL), '--repo', str(ROOT),
                 '--new-tree', str(work), '--builddir', str(work / 'build')],
                capture_output=True, text=True,
            )
            self.assertNotEqual(missing_html.returncode, 0)
            self.assertIn('xhtml_no_chunks/index.html', missing_html.stderr)

            (work / 'build' / 'xhtml_no_chunks').mkdir(parents=True)
            (work / 'build' / 'xhtml_no_chunks' / 'index.html').write_text('<html/>', encoding='utf-8')
            env = os.environ.copy()
            env['CLL_PAGES_REF'] = 'refs/heads/no-such-pages-branch-405'
            env.pop('CLL_DIFF_TOOLS_DIR', None)
            bad_ref = subprocess.run(
                ['bash', str(DIFF_OFFICIAL), '--repo', str(ROOT),
                 '--new-tree', str(work), '--builddir', str(work / 'build')],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(bad_ref.returncode, 0)
            self.assertIn('no-such-pages-branch-405', bad_ref.stderr)


class LocalDiffRenderTests(unittest.TestCase):
    def test_small_change_comparison_has_site_structure_and_resolves_assets(self):
        for tool in ('xmlto', 'xsltproc', 'xmllint', 'regenerator'):
            if shutil.which(tool) is None:
                self.skipTest(f'{tool} is required to render the comparison fixture')

        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            old_tree, new_tree = prepare_fixture_trees(
                work, ('tests/fixtures/word-card-chapter.xml',),
            )
            builddir = new_tree / 'build'
            env = os.environ.copy()
            env['CLL_BUILD_VERSION'] = 'colojban-1.3.7+fixture'
            env['offline'] = 'no'
            build_book = subprocess.run(
                ['bash', './cll_build', '-n', '-t', '-T', 'xhtml_nochunks'],
                cwd=new_tree, env=env, capture_output=True, text=True,
            )
            self.assertEqual(build_book.returncode, 0,
                             build_book.stdout + '\n' + build_book.stderr)

            run_diff = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ROOT),
                 '--new-tree', str(new_tree),
                 '--builddir', str(builddir),
                 '--build-opt', '-t',
                 '--only', str(old_tree), 'diff_from_previous', 'v1.3.7'],
                cwd=ROOT, env=env, capture_output=True, text=True,
            )
            self.assertEqual(run_diff.returncode, 0,
                             run_diff.stdout + '\n' + run_diff.stderr)
            self.assertFalse((builddir / 'site_diff').exists(),
                             'temporary site_diff scratch tree was not cleaned up')

            verify_comparison_outputs(
                self, builddir, 'diff_from_previous', 'v1.3.7', '1.3.7+fixture',
            )


def build_ci_fixture(builddir: Path, outname: str) -> None:
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(LocalDiffUnitTests)
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if not result.wasSuccessful():
        sys.exit(1)

    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        old_tree, new_tree = prepare_fixture_trees(work, CI_FIXTURES)
        env = os.environ.copy()
        env['CLL_BUILD_VERSION'] = 'colojban-1.3.7+fixture'
        run_diff = subprocess.run(
            ['bash', str(DIFF_OFFICIAL),
             '--repo', str(ROOT),
             '--new-tree', str(new_tree),
             '--builddir', str(builddir.resolve()),
             '--build-opt', '-t',
             '--only', str(old_tree), outname, 'v1.3.7'],
            cwd=ROOT, env=env,
        )
        if run_diff.returncode != 0:
            sys.exit(run_diff.returncode)

    tc = unittest.TestCase()
    verify_comparison_outputs(tc, builddir.resolve(), outname, 'v1.3.7', '1.3.7+fixture')
    print(f'Verified local DocBook comparison pages in {builddir / outname}')


if __name__ == '__main__':
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument('--fixture-builddir', type=Path)
    ap.add_argument('--outname', default='width-comparison')
    known, remaining = ap.parse_known_args()
    if known.fixture_builddir is not None:
        build_ci_fixture(known.fixture_builddir, known.outname)
    else:
        unittest.main(argv=[sys.argv[0], *remaining])
