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
import hashlib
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
        if 'drakono' in rel_dir.parts:
            continue
        for fname in filenames:
            os.symlink(Path(dirpath) / fname, target_dir / fname)
    (fonts_dest / 'drakono').mkdir(parents=True, exist_ok=True)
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
    rec_file = builddir / '.cll-owned' / outname
    tc.assertTrue(rec_file.is_file() and not rec_file.is_symlink(),
                  f'missing external ownership record {rec_file}')
    rec_lines = rec_file.read_text(encoding='utf-8').splitlines()
    tc.assertIn('generated-by=scripts/diff_official', rec_lines)
    tc.assertIn(f'realpath={outdir.resolve()}', rec_lines)
    st = outdir.stat()
    tc.assertIn(f'dev_ino={st.st_dev}:{st.st_ino}', rec_lines)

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


_STATIC_LOCAL_GIT_VARS = (
    'GIT_ALTERNATE_OBJECT_DIRECTORIES',
    'GIT_CONFIG',
    'GIT_CONFIG_PARAMETERS',
    'GIT_CONFIG_COUNT',
    'GIT_OBJECT_DIRECTORY',
    'GIT_DIR',
    'GIT_WORK_TREE',
    'GIT_IMPLICIT_WORK_TREE',
    'GIT_GRAFT_FILE',
    'GIT_INDEX_FILE',
    'GIT_NO_REPLACE_OBJECTS',
    'GIT_REPLACE_REF_BASE',
    'GIT_PREFIX',
    'GIT_SHALLOW_FILE',
    'GIT_COMMON_DIR',
)


def _clean_git_env(base_env=None) -> dict:
    env = dict(os.environ if base_env is None else base_env)
    for var in _STATIC_LOCAL_GIT_VARS:
        env.pop(var, None)
    probe = subprocess.run(
        ['git', 'rev-parse', '--local-env-vars'],
        env=env, capture_output=True, text=True,
    )
    if probe.returncode == 0:
        for line in probe.stdout.splitlines():
            name = line.strip()
            if name:
                env.pop(name, None)
    return env


class LocalDiffUnitTests(unittest.TestCase):
    _PAGES_TOOL_FILES = (
        'docbook-diff.py',
        'docbook-diff-gloss.rb',
        'docbook-diff.xsl',
        'docbook-diff-html5.xsl',
        'docbook-diff-style.xsl',
        'site-versions.sh',
    )

    def _load_pages_tools(self) -> dict:
        git_env = _clean_git_env()
        for ref in ('origin/pages', 'pages', 'upstream/pages'):
            probe = subprocess.run(
                ['git', '-C', str(ROOT), 'cat-file', '-e', f'{ref}:scripts/docbook-diff.py'],
                env=git_env, capture_output=True, text=True,
            )
            if probe.returncode == 0:
                return {
                    name: subprocess.run(
                        ['git', '-C', str(ROOT), 'show', f'{ref}:scripts/{name}'],
                        env=git_env, check=True, capture_output=True, text=True,
                    ).stdout
                    for name in self._PAGES_TOOL_FILES
                }
        # Never run `git fetch --depth=1` in ROOT: fetch into a disposable bare store.
        with tempfile.TemporaryDirectory() as fetch_tmp:
            subprocess.run(['git', 'init', '--bare', '-q', fetch_tmp], env=git_env, check=True)
            url = subprocess.run(
                ['git', '-C', str(ROOT), 'remote', 'get-url', 'origin'],
                env=git_env, check=True, capture_output=True, text=True,
            ).stdout.strip()
            subprocess.run(['git', '-C', fetch_tmp, 'remote', 'add', 'origin', url],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', fetch_tmp, 'fetch', '-q', '--depth=1', 'origin', 'pages'],
                           env=git_env, check=True)
            return {
                name: subprocess.run(
                    ['git', '-C', fetch_tmp, 'show', f'FETCH_HEAD:scripts/{name}'],
                    env=git_env, check=True, capture_output=True, text=True,
                ).stdout
                for name in self._PAGES_TOOL_FILES
            }

    def _site_versions_sh(self) -> str:
        return self._load_pages_tools()['site-versions.sh']

    @staticmethod
    def _chapter_xml(token: str) -> str:
        return (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<chapter xmlns="http://docbook.org/ns/docbook" xml:id="chapter-synthetic">\n'
            '  <title>Synthetic test chapter</title>\n'
            '  <section xml:id="section-synthetic">\n'
            '    <title>Synthetic section</title>\n'
            f'    <para>Shared anchor sentence across editions with {token} at the end.</para>\n'
            '  </section>\n'
            '</chapter>\n'
        )

    def _make_synthetic_repo_and_tree(self, work: Path):
        tools = self._load_pages_tools()
        repo = work / 'origin-repo'
        repo.mkdir()
        git_env = _clean_git_env()
        git_env.update({
            'GIT_AUTHOR_NAME': 'Test Bot',
            'GIT_AUTHOR_EMAIL': 'test@example.invalid',
            'GIT_COMMITTER_NAME': 'Test Bot',
            'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            'GIT_AUTHOR_DATE': '2026-12-01T12:00:00Z',
            'GIT_COMMITTER_DATE': '2026-12-01T12:00:00Z',
        })

        def git(*args, cwd=repo):
            return subprocess.run(
                ['git', *args], cwd=cwd, env=git_env,
                check=True, capture_output=True, text=True,
            ).stdout.strip()

        git('init', '-q', '-b', 'main')

        def make_orphan_commit(branch: str, token: str, tag: str = '') -> str:
            git('checkout', '-q', '--orphan', branch)
            git('rm', '-r', '-f', '--ignore-unmatch', '.')
            (repo / 'chapters').mkdir(exist_ok=True)
            (repo / 'chapters' / '01.xml').write_text(self._chapter_xml(token), encoding='utf-8')
            git('add', 'chapters/01.xml')
            git('commit', '-q', '-m', f'Commit {branch} ({token})')
            if tag:
                git('tag', tag)
            return git('rev-parse', 'HEAD')

        official_sha = make_orphan_commit('official-line', 'official_unique_token',
                                          tag='v1.1-2016-08-26-html')
        uncll_sha = make_orphan_commit('baseline/uncll-1.2.16', 'uncll_unique_token')
        v132_sha = make_orphan_commit('edition/1.3.2', 'v132_unique_token', tag='v1.3.2')
        v137_sha = make_orphan_commit('edition/1.3.7', 'v137_unique_token', tag='v1.3.7')
        # Advance edition/1.3.7 past tag v1.3.7 so tests verify tag-over-branch preference.
        (repo / 'chapters' / '01.xml').write_text(
            self._chapter_xml('edition_137_untagged_branch_token'), encoding='utf-8',
        )
        git('add', 'chapters/01.xml')
        git('commit', '-q', '-m', 'Post-tag commit on edition/1.3.7')
        git('update-ref', 'refs/remotes/origin/edition/1.3.7', git('rev-parse', 'HEAD'))

        # Build a two-commit pages branch so clone tests can verify full history preservation.
        git('checkout', '-q', '--orphan', 'pages')
        git('rm', '-r', '-f', '--ignore-unmatch', '.')
        if (repo / 'chapters').exists():
            shutil.rmtree(repo / 'chapters')
        (repo / 'scripts').mkdir(exist_ok=True)
        (repo / 'pages').mkdir(exist_ok=True)
        for name, content in tools.items():
            (repo / 'scripts' / name).write_text(content, encoding='utf-8')
        (repo / 'pages' / 'versions.tsv').write_text('1.3.2\tedition/1.3.2\n', encoding='utf-8')
        git('add', 'scripts', 'pages/versions.tsv')
        git('commit', '-q', '-m', 'Initial pages commit')
        (repo / 'pages' / 'versions.tsv').write_text(
            '1.3.7\tedition/1.3.7\thtml,epub,pdf,pdf-weasyprint\n'
            '1.3.2\tedition/1.3.2\n',
            encoding='utf-8',
        )
        git('add', 'pages/versions.tsv')
        git('commit', '-q', '-m', 'Add 1.3.7 to versions.tsv')
        pages_sha = git('rev-parse', 'HEAD')
        git('update-ref', 'refs/remotes/origin/pages', pages_sha)

        # Put main on its own orphan history so baseline tags/branches are not ancestors of main.
        make_orphan_commit('main', 'main_current_token')

        new_tree = work / 'new-tree'
        (new_tree / 'chapters').mkdir(parents=True)
        (new_tree / 'scripts').mkdir()
        (new_tree / 'xml').mkdir()
        (new_tree / '.env').write_text('VERSION="colojban-1.3.7+dev"\n', encoding='utf-8')
        (new_tree / 'chapters' / '01.xml').write_text(
            self._chapter_xml('working_tree_new_token'), encoding='utf-8',
        )
        (new_tree / 'scripts' / 'Makefile').write_text(
            'xhtml_nochunks: xsl_file = xml/docbook2html_xhtml_no_chunks.xsl\n',
            encoding='utf-8',
        )
        build_ver = new_tree / 'scripts' / 'build-version.sh'
        build_ver.write_text(
            '#!/bin/bash\nsed -n \'s/^VERSION=//p\' "$(dirname "$0")/../.env" | tr -d \'"\'\n',
            encoding='utf-8',
        )
        build_ver.chmod(0o755)

        stub_cll_build = new_tree / 'cll_build'
        stub_cll_build.write_text(
            '#!/usr/bin/env python3\n'
            'import os, pathlib, sys, xml.etree.ElementTree as ET\n'
            'log_path = os.environ.get("STUB_CLL_BUILD_LOG")\n'
            'if log_path:\n'
            '    offline_val = os.environ.get("offline", "<unset>")\n'
            '    with open(log_path, "a", encoding="utf-8") as fh:\n'
            '        fh.write(f"offline={offline_val} " + " ".join(sys.argv[1:]) + "\\n")\n'
            'stage_audit = os.environ.get("STUB_STAGE_AUDIT_LOG")\n'
            'if stage_audit:\n'
            '    cwd = pathlib.Path.cwd()\n'
            '    top = sorted(p.name for p in cwd.iterdir())\n'
            '    links = sorted(\n'
            '        str(p.relative_to(cwd)) for p in cwd.rglob("*")\n'
            '        if p.is_symlink() and "build" not in p.relative_to(cwd).parts\n'
            '    )\n'
            '    with open(stage_audit, "a", encoding="utf-8") as fh:\n'
            '        fh.write(f"top={top} links={links}\\n")\n'
            'chap = pathlib.Path("chapters/01.xml")\n'
            'root = ET.fromstring(chap.read_text(encoding="utf-8"))\n'
            'def render(el):\n'
            '    tag = el.tag.split("}")[-1]\n'
            '    flag = el.get("revisionflag")\n'
            '    parts = []\n'
            '    if el.text:\n'
            '        parts.append(el.text)\n'
            '    for child in el:\n'
            '        parts.append(render(child))\n'
            '        if child.tail:\n'
            '            parts.append(child.tail)\n'
            '    inner = "".join(parts)\n'
            '    if tag == "phrase" and flag in ("added", "deleted", "changed"):\n'
            '        return f\'<span class="{flag}">{inner}</span>\'\n'
            '    if tag == "para":\n'
            '        cls = f\' class="{flag}"\' if flag in ("added", "deleted", "changed") else ""\n'
            '        return f"<p{cls}>{inner}</p>"\n'
            '    return inner\n'
            'body_html = render(root)\n'
            'out = pathlib.Path("build/xhtml_no_chunks")\n'
            'out.mkdir(parents=True, exist_ok=True)\n'
            '(out / "index.html").write_text(\n'
            '    "<!DOCTYPE html><html><head><meta charset=\\"utf-8\\"/>"\n'
            '    "<link rel=\\"stylesheet\\" href=\\"final.css\\"/>"\n'
            '    "<script src=\\"assets/scripts/word-cards.js\\"></script></head><body>"\n'
            '    "<div class=\\"toc\\"><div class=\\"toc-title\\">Table of Contents</div>"\n'
            '    "<dl><dt><span class=\\"chapter\\"><a href=\\"#chapter-synthetic\\">1. Synthetic test chapter</a></span></dt></dl></div>"\n'
            '    f"<section id=\\"chapter-synthetic\\">{body_html}</section></body></html>",\n'
            '    encoding="utf-8",\n'
            ')\n',
            encoding='utf-8',
        )
        stub_cll_build.chmod(0o755)

        builddir = work / 'builddir'
        (builddir / 'xhtml_no_chunks' / 'assets' / 'scripts').mkdir(parents=True)
        (builddir / 'xhtml_no_chunks' / 'index.html').write_text('<html><body/></html>', encoding='utf-8')
        (builddir / 'xhtml_no_chunks' / 'final.css').write_text('body {}', encoding='utf-8')
        (builddir / 'xhtml_no_chunks' / 'assets' / 'scripts' / 'word-cards.js').write_text(
            '// stub', encoding='utf-8',
        )
        return {
            'repo': repo,
            'new_tree': new_tree,
            'builddir': builddir,
            'git_env': git_env,
            'official_sha': official_sha,
            'uncll_sha': uncll_sha,
            'v132_sha': v132_sha,
            'v137_sha': v137_sha,
            'pages_sha': pages_sha,
        }

    def test_previous_release_selection_skips_prereleases_and_handles_dev(self):
        site_sh_text = self._site_versions_sh()
        tsv_text = '\n'.join([
            '1.5.0\tedition/1.5.0\thtml,epub,pdf,pdf-weasyprint',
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
            ('cabjbo-1.5.0', '1.3.7\tedition/1.3.7'),
            ('cabjbo-1.5.0+dev', '1.5.0\tedition/1.5.0'),
            ('cabjbo-1.5.0-rc1', '1.3.7\tedition/1.3.7'),
        ]
        wrong_cases = [
            ('colojban-1.5.0', 'expected cabjbo-1.5.0'),
            ('colojban-1.5.0+dev', 'expected cabjbo-1.5.0+dev'),
            ('colojban-1.5.0-rc1', 'expected cabjbo-1.5.0-rc1'),
            ('cabjbo-1.3.7', 'expected colojban-1.3.7'),
            ('cabjbo-1.3.7+dev', 'expected colojban-1.3.7+dev'),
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
            for env_version, expected_msg in wrong_cases:
                (tree / '.env').write_text(f'VERSION="{env_version}"\n', encoding='utf-8')
                res = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL), '--new-tree', str(tree),
                     '--resolve-previous', str(tsv), str(site_sh)],
                    capture_output=True, text=True,
                )
                self.assertNotEqual(res.returncode, 0, env_version)
                self.assertIn(expected_msg, res.stderr, env_version)

    def test_env_prefix_pairing_checked_in_only_and_override_modes(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)
            run_idx = 0
            for mode in ('only', 'override', 'pages-ref'):
                for env_version, should_pass in (
                    ('colojban-1.5.0', False),
                    ('cabjbo-1.5.0', True),
                ):
                    run_idx += 1
                    (ctx['new_tree'] / '.env').write_text(
                        f'VERSION="{env_version}"\n', encoding='utf-8')
                    bdir = work / f'pairing-{run_idx}'
                    shutil.copytree(ctx['builddir'], bdir)
                    run_env = dict(env)
                    args = ['bash', str(DIFF_OFFICIAL),
                            '--repo', str(ctx['repo']),
                            '--new-tree', str(ctx['new_tree']),
                            '--builddir', str(bdir)]
                    if mode in ('only', 'pages-ref'):
                        args += ['--only', 'v1.3.7', 'draft', 'v1.3.7']
                    if mode == 'override':
                        run_env.update(CLL_PREVIOUS_SOURCE='v1.3.7',
                                       CLL_PREVIOUS_LABEL='v1.3.7')
                    if mode == 'pages-ref':
                        # The synthetic pages branch carries an older
                        # site-versions.sh; the check must not depend on it.
                        run_env.update(CLL_PAGES_REF='pages')
                    res = subprocess.run(args, env=run_env,
                                         capture_output=True, text=True)
                    if should_pass:
                        self.assertEqual(
                            res.returncode, 0,
                            f'{mode} {env_version}: {res.stdout}\n{res.stderr}')
                    else:
                        self.assertNotEqual(res.returncode, 0,
                                            f'{mode} {env_version} passed')
                        self.assertIn('expected cabjbo-1.5.0', res.stderr,
                                      f'{mode} {env_version}')

            # In a clone with no pages ref at all, --resolve-previous (a
            # separate entry point) still checks the pairing on its own.
            tiny = work / 'tiny-clone'
            (tiny / 'tree').mkdir(parents=True)
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test', 'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test', 'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })
            subprocess.run(['git', 'init', '-q', str(tiny / 'repo')],
                           env=git_env, check=True)
            site_sh = work / 'tiny-site-versions.sh'
            site_sh.write_text(self._site_versions_sh(), encoding='utf-8')
            tsv = work / 'tiny-versions.tsv'
            tsv.write_text('1.3.7\tedition/1.3.7\n', encoding='utf-8')
            for env_version, should_pass in (
                ('colojban-1.5.0', False),
                ('cabjbo-1.5.0', True),
            ):
                (tiny / 'tree' / '.env').write_text(
                    f'VERSION="{env_version}"\n', encoding='utf-8')
                res = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(tiny / 'repo'),
                     '--new-tree', str(tiny / 'tree'),
                     '--resolve-previous', str(tsv), str(site_sh)],
                    env=env, capture_output=True, text=True)
                if should_pass:
                    self.assertEqual(res.returncode, 0,
                                     f'tiny {env_version}: {res.stderr}')
                else:
                    self.assertNotEqual(res.returncode, 0, f'tiny {env_version}')
                    self.assertIn('expected cabjbo-1.5.0', res.stderr)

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

    def test_default_three_comparison_flow_and_oldest_release_mirror(self):
        with tempfile.TemporaryDirectory() as tmp:
            ctx = self._make_synthetic_repo_and_tree(Path(tmp))
            build_log = Path(tmp) / 'stub-cll-build.log'
            env = os.environ.copy()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)
            env['STUB_CLL_BUILD_LOG'] = str(build_log)

            res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir']),
                 '--build-opt', '-t'],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
            self.assertRegex(
                res.stdout,
                r'comparison builder: origin/pages \([0-9a-f]{7,12}, 2026-12-01\)',
            )
            self.assertIn('previous final release: v1.3.7 (', res.stdout)
            self.assertFalse((ctx['builddir'] / 'site_diff').exists())
            self.assertEqual(list(ctx['builddir'].glob('.site_diff.*')), [])

            invocations = build_log.read_text(encoding='utf-8').splitlines()
            self.assertEqual(
                invocations,
                ['offline=no -n -t -T xhtml_nochunks'] * 3,
                f'unexpected inner cll_build invocations: {invocations}',
            )

            expected_sets = (
                ('diff_from_official', 'CLL 1.1 (the official book)', 'official_unique_token'),
                ('diff_from_uncll', 'UnCLL 1.2.16', 'uncll_unique_token'),
                ('diff_from_previous', 'v1.3.7', 'v137_unique_token'),
            )
            all_tokens = {
                'official_unique_token',
                'uncll_unique_token',
                'v137_unique_token',
                'edition_137_untagged_branch_token',
            }
            for folder, old_label, deleted_token in expected_sets:
                outdir = ctx['builddir'] / folder
                self.assertEqual(
                    sorted(p.name for p in outdir.iterdir()),
                    ['difference.html', 'difference_prefixed.html'],
                )
                self.assertTrue((ctx['builddir'] / '.cll-owned' / folder).is_file())
                for variant in ('difference.html', 'difference_prefixed.html'):
                    html = (outdir / variant).read_text(encoding='utf-8')
                    self.assertIn(f'Changes from {old_label} to 1.3.7+dev.', html)
                    self.assertIn('href="../xhtml_no_chunks/final.css"', html)
                    self.assertIn('src="../xhtml_no_chunks/assets/scripts/word-cards.js"', html)
                    if variant == 'difference_prefixed.html':
                        self.assertIn(
                            f'<span class="deleted"><span class="diffmark">[\u2212]</span>{deleted_token}</span>',
                            html,
                        )
                    else:
                        self.assertIn(f'<span class="deleted">{deleted_token}</span>', html)
                    self.assertIn('working_tree_new_token', html)
                    for other_token in all_tokens - {deleted_token}:
                        self.assertNotIn(other_token, html,
                                         f'{folder}/{variant} contained wrong baseline {other_token}')

            # Second run against the same build directory must clear previous outputs
            # cleanly (including stale files) and produce fresh comparison pages.
            for folder, _old_label, _deleted_token in expected_sets:
                (ctx['builddir'] / folder / 'stale-from-run1.html').write_text(
                    'stale\n', encoding='utf-8',
                )
                (ctx['builddir'] / folder / 'stale-note.txt').write_text(
                    'owned-folder-stale-file\n', encoding='utf-8',
                )
            second_res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir']),
                 '--build-opt', '-t'],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(
                second_res.returncode, 0,
                second_res.stdout + '\n' + second_res.stderr,
            )
            for folder, _old_label, _deleted_token in expected_sets:
                self.assertEqual(
                    sorted(p.name for p in (ctx['builddir'] / folder).iterdir()),
                    ['difference.html', 'difference_prefixed.html'],
                )
                self.assertTrue((ctx['builddir'] / '.cll-owned' / folder).is_file())

            # Oldest final release (1.3.2): no earlier final release exists, so
            # diff_from_previous must mirror diff_from_uncll.
            (ctx['new_tree'] / '.env').write_text('VERSION="colojban-1.3.2"\n', encoding='utf-8')
            oldest_res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir'])],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(oldest_res.returncode, 0,
                             oldest_res.stdout + '\n' + oldest_res.stderr)
            self.assertIn('mirroring diff_from_uncll as diff_from_previous', oldest_res.stdout)
            self.assertEqual(
                sorted(p.name for p in (ctx['builddir'] / 'diff_from_previous').iterdir()),
                ['difference.html', 'difference_prefixed.html'],
            )
            self.assertTrue((ctx['builddir'] / '.cll-owned' / 'diff_from_previous').is_file())
            for variant in ('difference.html', 'difference_prefixed.html'):
                prev_html = (ctx['builddir'] / 'diff_from_previous' / variant).read_text(
                    encoding='utf-8',
                )
                uncll_html = (ctx['builddir'] / 'diff_from_uncll' / variant).read_text(
                    encoding='utf-8',
                )
                self.assertEqual(prev_html, uncll_html)

    def test_malformed_versions_tsv_fails_instead_of_mirroring_uncll(self):
        with tempfile.TemporaryDirectory() as tmp:
            ctx = self._make_synthetic_repo_and_tree(Path(tmp))
            repo = ctx['repo']
            subprocess.run(['git', 'checkout', '-q', '-b', 'bad-pages', 'pages'],
                           cwd=repo, env=ctx['git_env'], check=True)
            (repo / 'pages' / 'versions.tsv').write_text(
                '1.3.7\tedition/1.3.7\tunknown-format-405\n', encoding='utf-8',
            )
            subprocess.run(['git', 'add', 'pages/versions.tsv'],
                           cwd=repo, env=ctx['git_env'], check=True)
            subprocess.run(['git', 'commit', '-q', '-m', 'Corrupt versions.tsv'],
                           cwd=repo, env=ctx['git_env'], check=True)

            env = os.environ.copy()
            for var in ('CLL_BUILD_VERSION', 'CLL_DIFF_TOOLS_DIR',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL'):
                env.pop(var, None)
            env['CLL_PAGES_REF'] = 'bad-pages'

            res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(repo),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir'])],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(res.returncode, 0)
            self.assertIn('unknown format', res.stderr)
            self.assertFalse((ctx['builddir'] / 'diff_from_previous').exists())

    def test_stale_pages_warnings_without_network(self):
        with tempfile.TemporaryDirectory() as tmp:
            ctx = self._make_synthetic_repo_and_tree(Path(tmp))
            repo = ctx['repo']
            env = os.environ.copy()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL'):
                env.pop(var, None)

            # 1. .env is 1.3.8+dev while origin/pages versions.tsv only knows up to 1.3.7.
            (ctx['new_tree'] / '.env').write_text('VERSION="colojban-1.3.8+dev"\n', encoding='utf-8')
            stale_dev = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(repo),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir'])],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(stale_dev.returncode, 0, stale_dev.stderr)
            self.assertIn("has no '1.3.8' row in pages/versions.tsv", stale_dev.stderr)

            # 2. Local 'pages' branch has a newer commit than 'origin/pages'.
            (ctx['new_tree'] / '.env').write_text('VERSION="colojban-1.3.7+dev"\n', encoding='utf-8')
            subprocess.run(['git', 'checkout', '-q', 'pages'],
                           cwd=repo, env=ctx['git_env'], check=True)
            (repo / 'pages' / 'note.txt').write_text('ahead\n', encoding='utf-8')
            subprocess.run(['git', 'add', 'pages/note.txt'],
                           cwd=repo, env=ctx['git_env'], check=True)
            subprocess.run(['git', 'commit', '-q', '-m', 'Local pages ahead of origin/pages'],
                           cwd=repo, env=ctx['git_env'], check=True)
            ahead_res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(repo),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir'])],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(ahead_res.returncode, 0, ahead_res.stderr)
            self.assertIn("local branch 'pages'", ahead_res.stderr)
            self.assertIn("is ahead of 'origin/pages'", ahead_res.stderr)

    def test_main_only_full_clone_fetches_without_becoming_shallow(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            git_env = _clean_git_env()
            clone = work / 'main-only-clone'
            subprocess.run(
                ['git', 'clone', '-q', '--single-branch', '--branch', 'main',
                 '--no-local', '--no-tags', str(ctx['repo']), str(clone)],
                env=git_env, check=True,
            )
            self.assertEqual(
                subprocess.run(
                    ['git', '-C', str(clone), 'rev-parse', '--is-shallow-repository'],
                    env=git_env, check=True, capture_output=True, text=True,
                ).stdout.strip(),
                'false',
            )
            # Confirm none of pages, v1.1-2016-08-26-html, baseline/uncll-1.2.16, or v1.3.7 exist locally.
            for missing_ref in ('origin/pages', 'pages', 'v1.1-2016-08-26-html',
                                'origin/baseline/uncll-1.2.16', 'v1.3.7'):
                probe = subprocess.run(
                    ['git', '-C', str(clone), 'rev-parse', '-q', '--verify', missing_ref],
                    env=git_env, capture_output=True, text=True,
                )
                self.assertNotEqual(probe.returncode, 0, f'{missing_ref} unexpectedly present')

            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(clone),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir'])],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
            self.assertIn('comparison builder: origin/pages (fetched)', res.stdout)
            self.assertIn('official_unique_token',
                          (ctx['builddir'] / 'diff_from_official' / 'difference.html').read_text())
            self.assertIn('uncll_unique_token',
                          (ctx['builddir'] / 'diff_from_uncll' / 'difference.html').read_text())
            self.assertIn('v137_unique_token',
                          (ctx['builddir'] / 'diff_from_previous' / 'difference.html').read_text())

            # The full clone must still be non-shallow, have no .git/shallow file,
            # and fetch full multi-commit history on subsequent normal fetches.
            self.assertEqual(
                subprocess.run(
                    ['git', '-C', str(clone), 'rev-parse', '--is-shallow-repository'],
                    env=git_env, check=True, capture_output=True, text=True,
                ).stdout.strip(),
                'false',
            )
            self.assertFalse((clone / '.git' / 'shallow').exists())
            subprocess.run(
                ['git', '-C', str(clone), 'fetch', '-q', 'origin',
                 'pages:refs/remotes/origin/pages'],
                env=git_env, check=True,
            )
            pages_count = int(subprocess.run(
                ['git', '-C', str(clone), 'rev-list', '--count', 'refs/remotes/origin/pages'],
                env=git_env, check=True, capture_output=True, text=True,
            ).stdout.strip())
            self.assertEqual(pages_count, 2)

    def test_shallow_merge_checkout_fetches_pages_and_baselines(self):
        # Reproduce GitHub Actions pull_request checkout: git init + --depth=1 fetch
        # of a two-parent merge commit with builddir inside the checkout.
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            repo = ctx['repo']
            git_env = ctx['git_env']
            subprocess.run(['git', 'checkout', '-q', '-b', 'pr-branch', 'main'],
                           cwd=repo, env=git_env, check=True)
            (repo / 'chapters' / '01.xml').write_text(
                self._chapter_xml('pr_branch_token'), encoding='utf-8',
            )
            subprocess.run(['git', 'add', 'chapters/01.xml'], cwd=repo, env=git_env, check=True)
            subprocess.run(['git', 'commit', '-q', '-m', 'PR head'],
                           cwd=repo, env=git_env, check=True)
            subprocess.run(['git', 'checkout', '-q', 'main'], cwd=repo, env=git_env, check=True)
            (repo / 'note.txt').write_text('base advance\n', encoding='utf-8')
            subprocess.run(['git', 'add', 'note.txt'], cwd=repo, env=git_env, check=True)
            subprocess.run(['git', 'commit', '-q', '-m', 'Main advance'],
                           cwd=repo, env=git_env, check=True)
            subprocess.run(['git', 'merge', '-q', '--no-ff', 'pr-branch', '-m', 'PR merge'],
                           cwd=repo, env=git_env, check=True)
            merge_sha = subprocess.run(
                ['git', 'rev-parse', 'HEAD'],
                cwd=repo, env=git_env, check=True, capture_output=True, text=True,
            ).stdout.strip()

            ci_checkout = work / 'ci-shallow-checkout'
            ci_checkout.mkdir()
            subprocess.run(['git', 'init', '-q', str(ci_checkout)], env=git_env, check=True)
            subprocess.run(
                ['git', '-C', str(ci_checkout), 'remote', 'add', 'origin',
                 f'file://{repo}'],
                env=git_env, check=True,
            )
            subprocess.run(
                ['git', '-C', str(ci_checkout), 'fetch', '-q', '--no-tags', '--prune',
                 '--depth=1', 'origin', f'+{merge_sha}:refs/remotes/pull/1/merge'],
                env=git_env, check=True,
            )
            subprocess.run(
                ['git', '-C', str(ci_checkout), 'checkout', '-q', '-B', 'pull/1/merge',
                 'refs/remotes/pull/1/merge'],
                env=git_env, check=True,
            )
            ci_build = ci_checkout / 'build'
            shutil.copytree(ctx['builddir'], ci_build)
            shallow_before = (ci_checkout / '.git' / 'shallow').read_text(encoding='utf-8')

            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ci_checkout),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ci_build)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
            self.assertEqual(
                (ci_checkout / '.git' / 'shallow').read_text(encoding='utf-8'),
                shallow_before,
            )
            self.assertIn('v137_unique_token',
                          (ci_build / 'diff_from_previous' / 'difference.html').read_text())

    @staticmethod
    def _snapshot_git_repo(repo_dir: Path) -> dict:
        git_env = _clean_git_env()
        snap = {}
        for rel in ('config', 'HEAD', 'shallow', 'packed-refs', 'FETCH_HEAD', 'index'):
            p = repo_dir / '.git' / rel
            snap[rel] = hashlib.sha256(p.read_bytes()).hexdigest() if p.exists() else None
        refs_res = subprocess.run(
            ['git', '-C', str(repo_dir), 'show-ref'],
            env=git_env, capture_output=True, text=True,
        )
        snap['refs'] = refs_res.stdout if refs_res.returncode == 0 else ''
        snap['is_shallow'] = subprocess.run(
            ['git', '-C', str(repo_dir), 'rev-parse', '--is-shallow-repository'],
            env=git_env, check=True, capture_output=True, text=True,
        ).stdout.strip()
        status_res = subprocess.run(
            ['git', '-C', str(repo_dir), 'status', '--short'],
            env=git_env, capture_output=True, text=True,
        )
        snap['status_rc'] = status_res.returncode
        return snap

    def test_inherited_git_env_preserves_caller_repo_on_success_and_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            git_env = _clean_git_env()

            caller_repo = work / 'caller-hook-repo'
            subprocess.run(
                ['git', 'clone', '-q', '--single-branch', '--branch', 'main',
                 '--no-local', '--no-tags', str(ctx['repo']), str(caller_repo)],
                env=git_env, check=True,
            )
            caller_before = self._snapshot_git_repo(caller_repo)

            base_env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                base_env.pop(var, None)

            for idx, make_overrides in enumerate((
                lambda c: {'GIT_DIR': str(c / '.git')},
                lambda c: {'GIT_COMMON_DIR': str(c / '.git')},
                lambda _c: {
                    'GIT_DIR': str(caller_repo / '.git'),
                    'GIT_COMMON_DIR': str(caller_repo / '.git'),
                    'GIT_WORK_TREE': str(caller_repo),
                    'GIT_INDEX_FILE': str(caller_repo / '.git' / 'index'),
                },
            )):
                clone = work / f'clone-ok-{idx}'
                subprocess.run(
                    ['git', 'clone', '-q', '--single-branch', '--branch', 'main',
                     '--no-local', '--no-tags', str(ctx['repo']), str(clone)],
                    env=git_env, check=True,
                )
                before = self._snapshot_git_repo(clone)
                run_env = dict(base_env, **make_overrides(clone))
                res = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(clone),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(ctx['builddir'])],
                    env=run_env, capture_output=True, text=True,
                )
                after = self._snapshot_git_repo(clone)
                self.assertEqual(res.returncode, 0, f'case {idx}: {res.stdout}\n{res.stderr}')
                self.assertEqual(after, before, f'case {idx} mutated target clone')
                self.assertEqual(self._snapshot_git_repo(caller_repo), caller_before,
                                 f'case {idx} mutated caller repo')

            # Failing runs (after init_fetch_repo creates the bare store and attempts fetch)
            # must also preserve config, HEAD, refs, and shallow state.
            for idx, var_name in enumerate(('GIT_DIR', 'GIT_COMMON_DIR')):
                clone = work / f'clone-fail-{idx}'
                subprocess.run(
                    ['git', 'clone', '-q', '--single-branch', '--branch', 'main',
                     '--no-local', '--no-tags', str(ctx['repo']), str(clone)],
                    env=git_env, check=True,
                )
                subprocess.run(
                    ['git', '-C', str(clone), 'remote', 'set-url', 'origin',
                     str(work / 'no-such-origin-repo')],
                    env=git_env, check=True,
                )
                before = self._snapshot_git_repo(clone)
                fail_env = dict(base_env)
                fail_env[var_name] = str(clone / '.git')
                fail_res = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(clone),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(ctx['builddir'])],
                    env=fail_env, capture_output=True, text=True,
                )
                after = self._snapshot_git_repo(clone)
                self.assertNotEqual(fail_res.returncode, 0, f'{var_name} failure case exited 0')
                self.assertEqual(after, before, f'{var_name} failure case mutated clone')

    def test_chapter_selectors_map_to_annotated_tree_and_reject_unmappable(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            build_log = work / 'stub-cll-build-chapters.log'
            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)
            env['STUB_CLL_BUILD_LOG'] = str(build_log)

            abs_chap = str((ctx['new_tree'] / 'chapters' / '01.xml').resolve())
            res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir']),
                 '--build-opt', '-s',
                 '--chapters', abs_chap],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
            self.assertEqual(
                build_log.read_text(encoding='utf-8').splitlines(),
                ['offline=no -n -s -T xhtml_nochunks chapters/01.xml'] * 3,
            )

            other_xml = work / 'outside.xml'
            other_xml.write_text(self._chapter_xml('outside_token'), encoding='utf-8')
            (ctx['new_tree'] / 'tests').mkdir()
            (ctx['new_tree'] / 'tests' / '01.xml').write_text(
                self._chapter_xml('test_token'), encoding='utf-8',
            )
            for bad_sel in (
                str(other_xml.resolve()),
                'tests/01.xml',
                'chapters/99-missing.xml',
                '   ',
            ):
                bad_res = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(ctx['builddir']),
                     '--build-opt', '-t',
                     '--chapters', bad_sel],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(bad_res.returncode, 0, f'accepted bad selector {bad_sel!r}')
                self.assertTrue(
                    'chapter selector' in bad_res.stderr or '--chapters requires' in bad_res.stderr,
                    f'unexpected error for {bad_sel!r}: {bad_res.stderr}',
                )

    def test_failed_sort_and_empty_or_invalid_version_fail_instead_of_mirroring(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            real_sort = shutil.which('sort')
            self.assertIsNotNone(real_sort)

            base_env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                base_env.pop(var, None)

            # 1. Broken `sort -V` (fails unconditionally) must stop without a false
            #    stale-pages warning and without mirroring diff_from_uncll.
            shim_all = work / 'shim-sort-all'
            shim_all.mkdir()
            bad_sort = shim_all / 'sort'
            bad_sort.write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "-V" ]; then\n'
                '  echo "sort: unsupported -V" >&2\n'
                '  exit 2\n'
                'fi\n'
                f'exec "{real_sort}" "$@"\n',
                encoding='utf-8',
            )
            bad_sort.chmod(0o755)
            build_sort1 = work / 'build-sort1'
            shutil.copytree(ctx['builddir'], build_sort1)
            sort_env1 = dict(base_env, PATH=f"{shim_all}{os.pathsep}{base_env['PATH']}")
            sort_res1 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(build_sort1)],
                env=sort_env1, capture_output=True, text=True,
            )
            self.assertNotEqual(sort_res1.returncode, 0)
            self.assertNotIn('may be stale', sort_res1.stderr)
            self.assertFalse((build_sort1 / 'diff_from_previous').exists())

            # 2. Pairwise `sort -V` failure inside select_previous_release loop
            #    (lets the 1.0.0/1.0.0-rc1 self-probe and versions.tsv enumeration pass,
            #    then fails on pairwise comparisons containing 1.3.7 alongside 1.3.2/1.3.7).
            shim_pair = work / 'shim-sort-pair'
            shim_pair.mkdir()
            pair_sort = shim_pair / 'sort'
            pair_sort.write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "-V" ]; then\n'
                '  input="$(cat)"\n'
                '  if [ "$input" = $\'1.3.7\\n1.3.7\' ]; then\n'
                '    echo "sort: pairwise comparison failure" >&2\n'
                '    exit 2\n'
                '  fi\n'
                f'  printf "%s\\n" "$input" | "{real_sort}" -V\n'
                '  exit $?\n'
                'fi\n'
                f'exec "{real_sort}" "$@"\n',
                encoding='utf-8',
            )
            pair_sort.chmod(0o755)
            build_sort2 = work / 'build-sort2'
            shutil.copytree(ctx['builddir'], build_sort2)
            sort_env2 = dict(base_env, PATH=f"{shim_pair}{os.pathsep}{base_env['PATH']}")
            sort_res2 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(build_sort2)],
                env=sort_env2, capture_output=True, text=True,
            )
            self.assertNotEqual(sort_res2.returncode, 0)
            self.assertFalse((build_sort2 / 'diff_from_previous').exists())

            # 3. Empty, missing, or unorderable VERSION in .env must stop even when
            #    CLL_BUILD_VERSION is preset in the environment.
            ver_env = dict(base_env, CLL_BUILD_VERSION='colojban-local')
            for idx, env_contents in enumerate((
                'VERSION=""\n',
                'TITLE="The Complete Lojban Language"\n',
                'VERSION="colojban-1.3.7+devv"\n',
                'VERSION="colojban-local"\n',
                'VERSION="colojban-1.3.2"\nVERSION="colojban-1.3.7+dev"\n',
                'VERSION="colojban-1.3.7+dev\n',
            )):
                (ctx['new_tree'] / '.env').write_text(env_contents, encoding='utf-8')
                bdir = work / f'build-badver-{idx}'
                shutil.copytree(ctx['builddir'], bdir)
                bad_ver_res = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir)],
                    env=ver_env, capture_output=True, text=True,
                )
                self.assertNotEqual(bad_ver_res.returncode, 0,
                                    f'accepted invalid .env {env_contents!r}')
                self.assertFalse((bdir / 'diff_from_previous').exists())

            if hasattr(os, 'geteuid') and os.geteuid() != 0:
                env_file = ctx['new_tree'] / '.env'
                env_file.write_text('VERSION="colojban-1.3.7+dev"\n', encoding='utf-8')
                env_file.chmod(0o000)
                try:
                    bdir = work / 'build-unreadable-env'
                    shutil.copytree(ctx['builddir'], bdir)
                    unread_res = subprocess.run(
                        ['bash', str(DIFF_OFFICIAL),
                         '--repo', str(ctx['repo']),
                         '--new-tree', str(ctx['new_tree']),
                         '--builddir', str(bdir)],
                        env=ver_env, capture_output=True, text=True,
                    )
                    self.assertNotEqual(unread_res.returncode, 0)
                    self.assertFalse((bdir / 'diff_from_previous').exists())
                finally:
                    env_file.chmod(0o644)

            # With an explicit previous-side override, a custom non-release VERSION works.
            (ctx['new_tree'] / '.env').write_text('VERSION="colojban-local"\n', encoding='utf-8')
            explicit_env = dict(
                ver_env,
                CLL_PREVIOUS_SOURCE='v1.3.7',
                CLL_PREVIOUS_LABEL='v1.3.7',
            )
            bdir_ok = work / 'build-explicit-prev'
            shutil.copytree(ctx['builddir'], bdir_ok)
            ok_res = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_ok)],
                env=explicit_env, capture_output=True, text=True,
            )
            self.assertEqual(ok_res.returncode, 0, ok_res.stdout + '\n' + ok_res.stderr)
            self.assertIn(
                'v137_unique_token',
                (bdir_ok / 'diff_from_previous' / 'difference.html').read_text(encoding='utf-8'),
            )

    def test_staged_copy_dereferences_links_and_preserves_targets_on_pass_and_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            new_tree = ctx['new_tree']

            # Add a regular second chapter so 01.xml can be an unselected linked chapter.
            chap01 = new_tree / 'chapters' / '01.xml'
            (new_tree / 'chapters' / '02.xml').write_text(
                chap01.read_text(encoding='utf-8')
                .replace('chapter-synthetic', 'chapter-second')
                .replace('section-synthetic', 'section-second'),
                encoding='utf-8',
            )

            author_dir = work / 'author-checkout'
            author_dir.mkdir()
            targets = {}
            for rel_path, initial in (
                ('chapters/01.xml', None),
                ('scripts/Makefile', None),
                ('xml/docbook2html_diff.xsl', '<xsl:stylesheet/>\n'),
                ('xml/docbook-diff-style.xsl', '<xsl:stylesheet/>\n'),
            ):
                tree_path = new_tree / rel_path
                ext_path = author_dir / Path(rel_path).name
                if initial is not None:
                    ext_path.write_text(initial, encoding='utf-8')
                else:
                    tree_path.rename(ext_path)
                if tree_path.exists() or tree_path.is_symlink():
                    tree_path.unlink()
                tree_path.symlink_to(ext_path)
                targets[rel_path] = (ext_path, ext_path.read_bytes())

            def assert_targets_unchanged(label: str) -> None:
                for rel_path, (ext_path, before_bytes) in targets.items():
                    self.assertEqual(
                        ext_path.read_bytes(),
                        before_bytes,
                        f'{label}: link target for {rel_path} ({ext_path}) was modified',
                    )

            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            # 1. Passing run with unselected linked chapter 01.xml and linked Makefile/XSLs.
            bdir_unselected = work / 'build-linked-unselected'
            shutil.copytree(ctx['builddir'], bdir_unselected)
            pass_unselected = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(new_tree),
                 '--builddir', str(bdir_unselected),
                 '--build-opt', '-t',
                 '--chapters', 'chapters/02.xml'],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(
                pass_unselected.returncode, 0,
                pass_unselected.stdout + '\n' + pass_unselected.stderr,
            )
            assert_targets_unchanged('passing run (unselected linked chapter + linked Makefile)')

            # 2. Passing whole-book run with no --chapters filter.
            bdir_all = work / 'build-linked-all'
            shutil.copytree(ctx['builddir'], bdir_all)
            pass_all = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(new_tree),
                 '--builddir', str(bdir_all)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(pass_all.returncode, 0, pass_all.stdout + '\n' + pass_all.stderr)
            assert_targets_unchanged('passing run (all chapters + linked Makefile)')

            # 3. Failing run where inner cll_build fails AFTER docbook-diff.py, XSL copy,
            #    and Makefile rewrite have written into the staged tree.
            orig_stub = (new_tree / 'cll_build').read_text(encoding='utf-8')
            try:
                (new_tree / 'cll_build').write_text(
                    '#!/bin/bash\necho "simulated render failure" >&2\nexit 7\n',
                    encoding='utf-8',
                )
                (new_tree / 'cll_build').chmod(0o755)
                bdir_fail = work / 'build-linked-fail'
                shutil.copytree(ctx['builddir'], bdir_fail)
                fail_render = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(new_tree),
                     '--builddir', str(bdir_fail),
                     '--build-opt', '-t',
                     '--chapters', 'chapters/02.xml'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(fail_render.returncode, 0)
                assert_targets_unchanged('failing run (post-annotation render failure)')
            finally:
                (new_tree / 'cll_build').write_text(orig_stub, encoding='utf-8')
                (new_tree / 'cll_build').chmod(0o755)

            # 4. Failing run with a broken symlink in chapters/.
            dangling_target = author_dir / 'missing-chapter.xml'
            dangling_link = new_tree / 'chapters' / '99-broken.xml'
            dangling_link.symlink_to(dangling_target)
            try:
                bdir_dangling = work / 'build-linked-dangling'
                shutil.copytree(ctx['builddir'], bdir_dangling)
                fail_dangling = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(new_tree),
                     '--builddir', str(bdir_dangling),
                     '--build-opt', '-t',
                     '--chapters', 'chapters/02.xml'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(fail_dangling.returncode, 0)
                self.assertIn(
                    "scripts/diff_official: cannot stage broken symbolic link 'chapters/99-broken.xml'",
                    fail_dangling.stderr,
                )
                self.assertIn(str(dangling_target), fail_dangling.stderr)
                self.assertFalse(dangling_target.exists())
                assert_targets_unchanged('failing run (broken chapter symlink)')
            finally:
                dangling_link.unlink()

    def test_unrelated_dangling_ancestor_and_large_links_skipped_with_notice(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            new_tree = ctx['new_tree']
            audit_log = work / 'stage-audit.log'

            # External "large" folder outside the comparison input set.
            large_dir = work / 'external-large-research'
            large_dir.mkdir()
            (large_dir / 'big-payload.bin').write_bytes(b'X' * (512 * 1024))

            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)
            env['STUB_STAGE_AUDIT_LOG'] = str(audit_log)

            cases = (
                ('research', work / 'unmounted-private-research'),
                ('ancestor-loop', work),
                ('large-external', large_dir),
            )
            for idx, (link_name, target_path) in enumerate(cases):
                link_path = new_tree / link_name
                link_path.symlink_to(target_path)
                try:
                    if audit_log.exists():
                        audit_log.unlink()
                    bdir = work / f'build-skip-link-{idx}'
                    shutil.copytree(ctx['builddir'], bdir)
                    res = subprocess.run(
                        ['bash', str(DIFF_OFFICIAL),
                         '--repo', str(ctx['repo']),
                         '--new-tree', str(new_tree),
                         '--builddir', str(bdir)],
                        env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(
                        res.returncode, 0,
                        f'{link_name}: {res.stdout}\n{res.stderr}',
                    )
                    notice_lines = [
                        ln for ln in res.stdout.splitlines()
                        if 'skipping symbolic link' in ln
                    ]
                    self.assertEqual(
                        len(notice_lines), 1,
                        f'{link_name}: expected one-line skip notice, got {notice_lines!r}',
                    )
                    self.assertIn(link_name, notice_lines[0])
                    if link_name == 'research':
                        self.assertFalse(target_path.exists())

                    audit_lines = audit_log.read_text(encoding='utf-8').splitlines()
                    self.assertEqual(len(audit_lines), 3)
                    for ln in audit_lines:
                        self.assertNotIn(link_name, ln, f'{link_name} was copied into staged tree: {ln}')
                        self.assertIn('links=[]', ln, f'staged tree kept unexpected link: {ln}')
                finally:
                    link_path.unlink()

            # Also verify a nested ancestor link inside an input folder (e.g. chapters/up -> ..)
            # skips cleanly without infinite recursion.
            nested_anc = new_tree / 'chapters' / 'ancestor-dir'
            nested_anc.symlink_to(new_tree)
            try:
                if audit_log.exists():
                    audit_log.unlink()
                bdir = work / 'build-skip-nested-anc'
                shutil.copytree(ctx['builddir'], bdir)
                res_nested = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(new_tree),
                     '--builddir', str(bdir)],
                    env=env, capture_output=True, text=True,
                )
                self.assertEqual(res_nested.returncode, 0,
                                 res_nested.stdout + '\n' + res_nested.stderr)
                self.assertIn('chapters/ancestor-dir', res_nested.stdout)
                for ln in audit_log.read_text(encoding='utf-8').splitlines():
                    self.assertIn('links=[]', ln)
            finally:
                nested_anc.unlink()

    def test_diff_upstream_empty_git_dir_stops_without_touching_caller_repo(self):
        diff_upstream = ROOT / 'scripts' / 'diff_upstream'
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })

            upstream_src = work / 'upstream-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UPSTREAM').write_text('upstream\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UPSTREAM'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'up'],
                           env=git_env, check=True)

            caller = work / 'caller-checkout'
            (caller / 'scripts').mkdir(parents=True)
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(caller)],
                           env=git_env, check=True)
            subprocess.run(
                ['git', '-C', str(caller), 'remote', 'add', 'origin',
                 'https://example.invalid/caller.git'],
                env=git_env, check=True,
            )
            shutil.copy2(diff_upstream, caller / 'scripts' / 'diff_upstream')
            for helper_name in (
                'safe-rm-tree.sh',
                'check-no-git-tree.sh',
                'cll-owned-dir.sh',
                'stage-comparison-tree.py',
                'build-version.sh',
            ):
                shutil.copy2(ROOT / 'scripts' / helper_name, caller / 'scripts' / helper_name)
            shutil.copy2(ROOT / '.env', caller / '.env')
            subprocess.run(['git', '-C', str(caller), 'add', '.env', 'scripts'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(caller), 'commit', '-q', '-m', 'c1'],
                           env=git_env, check=True)
            (caller / 'tracked.txt').write_text('c2\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(caller), 'add', 'tracked.txt'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(caller), 'commit', '-q', '-m', 'c2'],
                           env=git_env, check=True)
            (caller / 'staged.txt').write_text('keep me\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(caller), 'add', 'staged.txt'],
                           env=git_env, check=True)

            # Corrupt/empty build/upstream-tree/.git directory inside the caller worktree.
            (caller / 'build' / 'upstream-tree' / '.git').mkdir(parents=True)

            stub_engine = work / 'stub-podman'
            stub_engine.write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "--version" ]; then echo "podman version 99-stub"; fi\n'
                'exit 0\n',
                encoding='utf-8',
            )
            stub_engine.chmod(0o755)

            before = self._snapshot_git_repo(caller)
            origin_before = subprocess.run(
                ['git', '-C', str(caller), 'remote', 'get-url', 'origin'],
                env=git_env, check=True, capture_output=True, text=True,
            ).stdout.strip()

            run_env = _clean_git_env()
            run_env['CONTAINER_BIN'] = str(stub_engine)
            res = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=run_env, capture_output=True, text=True,
            )
            after = self._snapshot_git_repo(caller)
            origin_after = subprocess.run(
                ['git', '-C', str(caller), 'remote', 'get-url', 'origin'],
                env=git_env, check=True, capture_output=True, text=True,
            ).stdout.strip()

            self.assertNotEqual(res.returncode, 0)
            self.assertIn('build/upstream-tree/.git is not a valid Git checkout', res.stderr)
            self.assertEqual(after, before, 'diff_upstream mutated caller repository')
            self.assertEqual(origin_after, origin_before)
            self.assertTrue((caller / 'staged.txt').is_file())

    def test_diff_upstream_symlink_to_caller_root_stops_without_touching_caller_repo(self):
        diff_upstream = ROOT / 'scripts' / 'diff_upstream'
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })

            upstream_src = work / 'upstream-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UPSTREAM').write_text('upstream\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UPSTREAM'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'up'],
                           env=git_env, check=True)

            caller = work / 'caller-checkout'
            (caller / 'scripts').mkdir(parents=True)
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(caller)],
                           env=git_env, check=True)
            subprocess.run(
                ['git', '-C', str(caller), 'remote', 'add', 'origin',
                 'https://example.invalid/caller.git'],
                env=git_env, check=True,
            )
            shutil.copy2(diff_upstream, caller / 'scripts' / 'diff_upstream')
            for helper_name in (
                'safe-rm-tree.sh',
                'check-no-git-tree.sh',
                'cll-owned-dir.sh',
                'stage-comparison-tree.py',
                'build-version.sh',
            ):
                shutil.copy2(ROOT / 'scripts' / helper_name, caller / 'scripts' / helper_name)
            shutil.copy2(ROOT / '.env', caller / '.env')
            subprocess.run(['git', '-C', str(caller), 'add', '.env', 'scripts'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(caller), 'commit', '-q', '-m', 'c1'],
                           env=git_env, check=True)
            (caller / 'tracked.txt').write_text('c2\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(caller), 'add', 'tracked.txt'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(caller), 'commit', '-q', '-m', 'c2'],
                           env=git_env, check=True)
            (caller / 'staged.txt').write_text('keep me\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(caller), 'add', 'staged.txt'],
                           env=git_env, check=True)

            stub_engine = work / 'stub-podman'
            stub_engine.write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "--version" ]; then echo "podman version 99-stub"; fi\n'
                'exit 0\n',
                encoding='utf-8',
            )
            stub_engine.chmod(0o755)

            before = self._snapshot_git_repo(caller)
            origin_before = subprocess.run(
                ['git', '-C', str(caller), 'remote', 'get-url', 'origin'],
                env=git_env, check=True, capture_output=True, text=True,
            ).stdout.strip()
            run_env = _clean_git_env()
            run_env['CONTAINER_BIN'] = str(stub_engine)

            # 1. build/upstream-tree itself is a symbolic link to the caller root.
            (caller / 'build').mkdir(parents=True)
            uptree_link = caller / 'build' / 'upstream-tree'
            uptree_link.symlink_to(caller)
            res_link = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=run_env, capture_output=True, text=True,
            )
            after_link = self._snapshot_git_repo(caller)
            origin_after_link = subprocess.run(
                ['git', '-C', str(caller), 'remote', 'get-url', 'origin'],
                env=git_env, check=True, capture_output=True, text=True,
            ).stdout.strip()
            self.assertNotEqual(res_link.returncode, 0)
            self.assertIn('build/upstream-tree must not be a symbolic link', res_link.stderr)
            self.assertEqual(after_link, before, 'diff_upstream mutated caller repository via symlinked upstream-tree')
            self.assertEqual(origin_after_link, origin_before)
            self.assertTrue((caller / 'staged.txt').is_file())
            self.assertEqual((caller / 'staged.txt').read_text(encoding='utf-8'), 'keep me\n')
            uptree_link.unlink()

            # 2. build/upstream-tree is a real folder whose .git links to caller/.git.
            uptree_link.mkdir()
            (uptree_link / '.git').symlink_to(caller / '.git')
            res_gitlink = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=run_env, capture_output=True, text=True,
            )
            after_gitlink = self._snapshot_git_repo(caller)
            origin_after_gitlink = subprocess.run(
                ['git', '-C', str(caller), 'remote', 'get-url', 'origin'],
                env=git_env, check=True, capture_output=True, text=True,
            ).stdout.strip()
            self.assertNotEqual(res_gitlink.returncode, 0)
            self.assertIn('build/upstream-tree/.git is not a valid Git checkout', res_gitlink.stderr)
            self.assertEqual(after_gitlink, before, 'diff_upstream mutated caller repository via symlinked .git')
            self.assertEqual(origin_after_gitlink, origin_before)
            self.assertTrue((caller / 'staged.txt').is_file())

    def test_diff_official_refuses_symlinks_at_managed_git_and_staging_folders(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            git_env = _clean_git_env()

            # Make a main-only clone whose origin is ctx['repo'] so fallback fetch runs.
            main_only = work / 'main-only-clone'
            subprocess.run(
                ['git', 'clone', '-q', '--no-local', '--single-branch', '-b', 'main',
                 str(ctx['repo']), str(main_only)],
                env=git_env, check=True,
            )

            target_bare = work / 'external-bare.git'
            subprocess.run(['git', 'init', '--bare', '-q', str(target_bare)],
                           env=git_env, check=True)
            bare_before = self._snapshot_git_repo(target_bare)

            ext_dir = work / 'external-folder'
            ext_dir.mkdir()
            (ext_dir / 'sentinel.txt').write_text('do-not-touch\n', encoding='utf-8')

            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            # 1. Symlinks at output paths are refused without touching link targets.
            bdir_out1 = work / 'build-link-out-official'
            shutil.copytree(ctx['builddir'], bdir_out1)
            (bdir_out1 / 'diff_from_official').symlink_to(ext_dir)
            res_out1 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(main_only),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_out1)],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_out1.returncode, 0)
            self.assertIn('diff_from_official', res_out1.stderr)
            self.assertIn('symbolic link', res_out1.stderr)
            self.assertTrue((bdir_out1 / 'diff_from_official').is_symlink())
            self.assertEqual([p.name for p in ext_dir.iterdir()], ['sentinel.txt'])

            bdir_out2 = work / 'build-link-out-prev'
            shutil.copytree(ctx['builddir'], bdir_out2)
            (bdir_out2 / 'diff_from_previous').symlink_to(target_bare)
            res_out2 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(main_only),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_out2)],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_out2.returncode, 0)
            self.assertIn('diff_from_previous', res_out2.stderr)
            self.assertTrue((bdir_out2 / 'diff_from_previous').is_symlink())
            self.assertEqual(self._snapshot_git_repo(target_bare), bare_before)

            # 2. If mktemp returns a symlinked staging root, diff_official refuses it.
            shim_mktemp_dir = work / 'shim-mktemp'
            shim_mktemp_dir.mkdir()
            bdir_mktemp = work / 'build-link-mktemp'
            shutil.copytree(ctx['builddir'], bdir_mktemp)
            fake_stage = bdir_mktemp.resolve() / '.site_diff.fake000000'
            fake_stage.symlink_to(ext_dir)
            mktemp_shim = shim_mktemp_dir / 'mktemp'
            mktemp_shim.write_text(
                f'#!/bin/bash\nprintf "%s\\n" "{fake_stage}"\n',
                encoding='utf-8',
            )
            mktemp_shim.chmod(0o755)
            shim_env = dict(env, PATH=f"{shim_mktemp_dir}{os.pathsep}{env['PATH']}")
            res_mktemp = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_mktemp)],
                env=shim_env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_mktemp.returncode, 0)
            self.assertIn('staging root must be a real directory', res_mktemp.stderr)
            self.assertEqual([p.name for p in ext_dir.iterdir()], ['sentinel.txt'])

            # 3. Pre-existing symlinks under build/site_diff are ignored and preserved
            #    because staging uses a private mktemp directory.
            bdir_pre = work / 'build-preexisting-sitediff-links'
            shutil.copytree(ctx['builddir'], bdir_pre)
            (bdir_pre / 'site_diff').mkdir(parents=True)
            (bdir_pre / 'site_diff' / 'git-fetch').symlink_to(target_bare)
            (bdir_pre / 'site_diff' / 'diff_from_official').symlink_to(ext_dir)
            res_pre = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(main_only),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_pre)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res_pre.returncode, 0, res_pre.stdout + '\n' + res_pre.stderr)
            self.assertTrue((bdir_pre / 'site_diff' / 'git-fetch').is_symlink())
            self.assertTrue((bdir_pre / 'site_diff' / 'diff_from_official').is_symlink())
            self.assertEqual(self._snapshot_git_repo(target_bare), bare_before)
            self.assertEqual([p.name for p in ext_dir.iterdir()], ['sentinel.txt'])
            self.assertEqual(list(bdir_pre.glob('.site_diff.*')), [])

            # 4. Build directory itself linked to a Git repository root is refused.
            main_only_before = self._snapshot_git_repo(main_only)
            bdir_repo_link = work / 'build-link-to-repo'
            bdir_repo_link.symlink_to(main_only)
            res4 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_repo_link)],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(res4.returncode, 0)
            self.assertIn('resolves to a Git repository', res4.stderr)
            self.assertEqual(self._snapshot_git_repo(main_only), main_only_before)

            # 5. Legitimate symlinked build directory (e.g. build -> external scratch dir) still works.
            real_bdir = work / 'external-real-builddir'
            shutil.copytree(ctx['builddir'], real_bdir)
            linked_bdir = work / 'linked-builddir'
            linked_bdir.symlink_to(real_bdir)
            res5 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(main_only),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(linked_bdir)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res5.returncode, 0, res5.stdout + '\n' + res5.stderr)
            self.assertTrue((real_bdir / 'diff_from_official' / 'difference.html').is_file())
            self.assertEqual(list(real_bdir.glob('.site_diff.*')), [])

    def _make_worktree_with_edit_and_staged_file(
        self, repo: Path, wt_path: Path, branch_name: str, token: str
    ) -> dict:
        git_env = _clean_git_env()
        git_env.update({
            'GIT_AUTHOR_NAME': 'Test Bot',
            'GIT_AUTHOR_EMAIL': 'test@example.invalid',
            'GIT_COMMITTER_NAME': 'Test Bot',
            'GIT_COMMITTER_EMAIL': 'test@example.invalid',
        })
        wt_path.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ['git', '-C', str(repo), 'worktree', 'add', '-q',
             '-b', branch_name, str(wt_path), 'main'],
            env=git_env, check=True,
        )
        # Ensure chapters/01.xml exists and carries an uncommitted edit.
        chap = wt_path / 'chapters' / '01.xml'
        orig = chap.read_text(encoding='utf-8')
        edited = orig.replace('</chapter>', f'  <para>{token}</para>\n</chapter>', 1)
        chap.write_text(edited, encoding='utf-8')
        # Also stage a brand-new file that is not in any commit.
        staged = wt_path / 'staged-work.txt'
        staged_text = f'staged-{token}\n'
        staged.write_text(staged_text, encoding='utf-8')
        subprocess.run(
            ['git', '-C', str(wt_path), 'add', 'staged-work.txt'],
            env=git_env, check=True,
        )
        return {
            'path': wt_path,
            'chap_bytes': chap.read_bytes(),
            'staged_bytes': staged.read_bytes(),
            'git_file_bytes': (wt_path / '.git').read_bytes(),
            'wt_real': os.path.realpath(str(wt_path)),
        }

    def _assert_worktree_intact(self, repo: Path, info: dict, msg: str = '') -> None:
        wt_path = info['path']
        self.assertTrue(wt_path.is_dir(), f'{msg}: worktree directory missing: {wt_path}')
        self.assertTrue((wt_path / '.git').is_file(), f'{msg}: worktree .git file missing: {wt_path}')
        self.assertEqual((wt_path / '.git').read_bytes(), info['git_file_bytes'], msg)
        self.assertEqual((wt_path / 'chapters' / '01.xml').read_bytes(), info['chap_bytes'], msg)
        self.assertEqual((wt_path / 'staged-work.txt').read_bytes(), info['staged_bytes'], msg)
        porcelain = subprocess.run(
            ['git', '-C', str(repo), 'worktree', 'list', '--porcelain'],
            env=_clean_git_env(), check=True, capture_output=True, text=True,
        ).stdout
        self.assertIn(f"worktree {info['wt_real']}\n", porcelain, msg)
        self.assertNotIn('prunable', porcelain, f'{msg}: worktree became prunable:\n{porcelain}')

    def _make_standalone_repo_with_staged_file(self, repo_dir: Path, token: str) -> dict:
        git_env = _clean_git_env()
        git_env.update({
            'GIT_AUTHOR_NAME': 'Test Bot',
            'GIT_AUTHOR_EMAIL': 'test@example.invalid',
            'GIT_COMMITTER_NAME': 'Test Bot',
            'GIT_COMMITTER_EMAIL': 'test@example.invalid',
        })
        repo_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git', 'init', '-q', '-b', 'main', str(repo_dir)],
                       env=git_env, check=True)
        (repo_dir / 'committed.txt').write_text(f'committed-{token}\n', encoding='utf-8')
        subprocess.run(['git', '-C', str(repo_dir), 'add', 'committed.txt'],
                       env=git_env, check=True)
        subprocess.run(['git', '-C', str(repo_dir), 'commit', '-q', '-m', 'init'],
                       env=git_env, check=True)
        staged = repo_dir / 'staged-only.txt'
        staged.write_text(f'staged-{token}\n', encoding='utf-8')
        subprocess.run(['git', '-C', str(repo_dir), 'add', 'staged-only.txt'],
                       env=git_env, check=True)
        return {
            'path': repo_dir,
            'staged_bytes': staged.read_bytes(),
            'snapshot': self._snapshot_git_repo(repo_dir),
        }

    def _assert_standalone_repo_intact(self, info: dict, msg: str = '') -> None:
        repo_dir = info['path']
        self.assertTrue((repo_dir / '.git').is_dir(), f'{msg}: .git missing at {repo_dir}')
        self.assertTrue((repo_dir / 'staged-only.txt').is_file(), f'{msg}: staged file lost at {repo_dir}')
        self.assertEqual((repo_dir / 'staged-only.txt').read_bytes(), info['staged_bytes'], msg)
        self.assertEqual(self._snapshot_git_repo(repo_dir), info['snapshot'], msg)

    def _make_bare_repo_with_sentinel(self, bare_dir: Path, token: str) -> dict:
        bare_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(['git', 'init', '--bare', '-q', str(bare_dir)],
                       env=_clean_git_env(), check=True)
        sentinel = bare_dir / 'sentinel.txt'
        sentinel.write_text(f'bare-{token}\n', encoding='utf-8')
        return {
            'path': bare_dir,
            'sentinel_bytes': sentinel.read_bytes(),
            'snapshot': self._snapshot_git_repo(bare_dir),
        }

    def _assert_bare_repo_intact(self, info: dict, msg: str = '') -> None:
        bare_dir = info['path']
        self.assertTrue(bare_dir.is_dir(), f'{msg}: bare repository missing at {bare_dir}')
        self.assertTrue((bare_dir / 'HEAD').is_file(), f'{msg}: HEAD missing at {bare_dir}')
        self.assertTrue((bare_dir / 'sentinel.txt').is_file(), f'{msg}: sentinel lost at {bare_dir}')
        self.assertEqual((bare_dir / 'sentinel.txt').read_bytes(), info['sentinel_bytes'], msg)
        self.assertEqual(self._snapshot_git_repo(bare_dir), info['snapshot'], msg)

    def test_output_collisions_refuse_and_preserve_edited_worktrees_and_staged_repos(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated inner render failure" >&2\nexit 7\n'

            for mode_idx, (mode_label, stub_body) in enumerate((
                ('passing-render', orig_stub),
                ('failing-render', failing_stub),
            )):
                (ctx['new_tree'] / 'cll_build').write_text(stub_body, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)

                # External scratch build directory accessed through a symlinked build/ path.
                ext_scratch = work / f'ext-build-{mode_idx}'
                shutil.copytree(ctx['builddir'], ext_scratch)
                bdir = work / f'build-link-{mode_idx}'
                bdir.symlink_to(ext_scratch)

                # 1. Old side at build/draft, output draft (edited linked worktree).
                wt_draft = self._make_worktree_with_edit_and_staged_file(
                    ctx['repo'], bdir / 'draft', f'wt-draft-{mode_idx}', f'draft_edit_{mode_idx}',
                )
                shutil.copy2(ctx['new_tree'] / 'cll_build', (bdir / 'draft' / 'cll_build'))
                (bdir / 'draft' / '.env').write_text('VERSION="colojban-1.3.7+dev"\n', encoding='utf-8')
                shutil.copytree(ctx['new_tree'] / 'scripts', bdir / 'draft' / 'scripts', dirs_exist_ok=True)
                shutil.copytree(ctx['new_tree'] / 'xml', bdir / 'draft' / 'xml', dirs_exist_ok=True)
                wt_draft['chap_bytes'] = (bdir / 'draft' / 'chapters' / '01.xml').read_bytes()

                res_old_eq = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir),
                     '--only', str(bdir / 'draft'), 'draft', 'draft'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_old_eq.returncode, 0, mode_label)
                self.assertIn('draft', res_old_eq.stderr, mode_label)
                self._assert_worktree_intact(ctx['repo'], wt_draft, f'{mode_label} old==out')

                # 2. New side at build/draft, output draft.
                res_new_eq = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(bdir / 'draft'),
                     '--builddir', str(bdir),
                     '--only', 'v1.3.7', 'draft', 'v1.3.7'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_new_eq.returncode, 0, mode_label)
                self.assertIn('draft', res_new_eq.stderr, mode_label)
                self._assert_worktree_intact(ctx['repo'], wt_draft, f'{mode_label} new==out')

                # 3. Old side at build/parent_slot/worktree, output parent_slot.
                wt_nested = self._make_worktree_with_edit_and_staged_file(
                    ctx['repo'], bdir / 'parent_slot' / 'worktree',
                    f'wt-nested-{mode_idx}', f'nested_edit_{mode_idx}',
                )
                res_contains = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir),
                     '--only', str(bdir / 'parent_slot' / 'worktree'), 'parent_slot', 'draft'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_contains.returncode, 0, mode_label)
                self.assertIn('parent_slot', res_contains.stderr, mode_label)
                self._assert_worktree_intact(ctx['repo'], wt_nested, f'{mode_label} out contains old')

                # 3b. Standalone repositories with staged files at build/draft_repo and
                #     build/parent_repo/subrepo, plus output colliding with site_diff/* repos.
                repo_draft = self._make_standalone_repo_with_staged_file(
                    bdir / 'draft_repo', f'draft_repo_{mode_idx}',
                )
                shutil.copytree(ctx['new_tree'] / 'chapters', bdir / 'draft_repo' / 'chapters', dirs_exist_ok=True)
                shutil.copytree(ctx['new_tree'] / 'xml', bdir / 'draft_repo' / 'xml', dirs_exist_ok=True)
                repo_draft['snapshot'] = self._snapshot_git_repo(bdir / 'draft_repo')
                res_repo_draft = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir),
                     '--only', str(bdir / 'draft_repo'), 'draft_repo', 'draft'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_repo_draft.returncode, 0, mode_label)
                self.assertIn('draft_repo', res_repo_draft.stderr, mode_label)
                self._assert_standalone_repo_intact(repo_draft, f'{mode_label} repo old==out')

                repo_nested = self._make_standalone_repo_with_staged_file(
                    bdir / 'parent_repo' / 'subrepo', f'nested_repo_{mode_idx}',
                )
                res_repo_nested = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir),
                     '--only', 'v1.3.7', 'parent_repo', 'v1.3.7'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_repo_nested.returncode, 0, mode_label)
                self.assertIn('parent_repo', res_repo_nested.stderr, mode_label)
                self._assert_standalone_repo_intact(repo_nested, f'{mode_label} repo nested under output')

                for sub_idx, rel_sub in enumerate(('site_diff', 'site_diff/tools', 'site_diff/diff_from_previous')):
                    bdir_sd = work / f'bdir-sd-out-{mode_idx}-{sub_idx}'
                    shutil.copytree(ctx['builddir'], bdir_sd)
                    sd_repo = self._make_standalone_repo_with_staged_file(
                        bdir_sd / rel_sub, f'sd_out_{mode_idx}_{sub_idx}',
                    )
                    res_sd_out = subprocess.run(
                        ['bash', str(DIFF_OFFICIAL),
                         '--repo', str(ctx['repo']),
                         '--new-tree', str(ctx['new_tree']),
                         '--builddir', str(bdir_sd),
                         '--only', 'v1.3.7', 'site_diff', 'v1.3.7'],
                        env=env, capture_output=True, text=True,
                    )
                    self.assertNotEqual(res_sd_out.returncode, 0, mode_label)
                    self.assertIn('site_diff', res_sd_out.stderr, mode_label)
                    self._assert_standalone_repo_intact(sd_repo, f'{mode_label} --only site_diff ({rel_sub})')

                # 4. Output lies inside a plain non-Git old comparison directory.
                plain_old = work / f'plain-old-{mode_idx}'
                shutil.copytree(ctx['new_tree'], plain_old)
                shutil.copytree(ctx['builddir'], plain_old / 'subbuild')
                res_inside = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(plain_old / 'subbuild'),
                     '--only', str(plain_old), 'inside_out', 'plain'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_inside.returncode, 0, mode_label)
                self.assertIn('inside_out', res_inside.stderr, mode_label)

                # 5. Final diff_from_previous holding a standalone repo with a staged file,
                #    and separately an edited linked worktree.
                bdir_prev_repo = work / f'bdir-prev-repo-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_prev_repo)
                repo_prev = self._make_standalone_repo_with_staged_file(
                    bdir_prev_repo / 'diff_from_previous', f'prev_repo_{mode_idx}',
                )
                res_prev_repo = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_prev_repo)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_prev_repo.returncode, 0, mode_label)
                self.assertIn('diff_from_previous', res_prev_repo.stderr, mode_label)
                self._assert_standalone_repo_intact(repo_prev, f'{mode_label} repo at diff_from_previous')
                self.assertEqual(list(bdir_prev_repo.glob('.site_diff.*')), [])

                bdir_prev_wt = work / f'bdir-prev-wt-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_prev_wt)
                wt_prev = self._make_worktree_with_edit_and_staged_file(
                    ctx['repo'], bdir_prev_wt / 'diff_from_previous',
                    f'wt-prev-{mode_idx}', f'prev_wt_{mode_idx}',
                )
                res_prev_wt = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_prev_wt)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_prev_wt.returncode, 0, mode_label)
                self.assertIn('diff_from_previous', res_prev_wt.stderr, mode_label)
                self._assert_worktree_intact(ctx['repo'], wt_prev, f'{mode_label} worktree at diff_from_previous')
                self.assertEqual(list(bdir_prev_wt.glob('.site_diff.*')), [])

                # 6. Oldest-release mirror path (1.3.2 -> cp -pr to diff_from_previous) also refuses.
                orig_env_text = (ctx['new_tree'] / '.env').read_text(encoding='utf-8')
                try:
                    (ctx['new_tree'] / '.env').write_text('VERSION="colojban-1.3.2"\n', encoding='utf-8')
                    bdir_mirror_repo = work / f'bdir-mirror-repo-{mode_idx}'
                    shutil.copytree(ctx['builddir'], bdir_mirror_repo)
                    repo_mirror = self._make_standalone_repo_with_staged_file(
                        bdir_mirror_repo / 'diff_from_previous', f'mirror_repo_{mode_idx}',
                    )
                    res_mirror = subprocess.run(
                        ['bash', str(DIFF_OFFICIAL),
                         '--repo', str(ctx['repo']),
                         '--new-tree', str(ctx['new_tree']),
                         '--builddir', str(bdir_mirror_repo)],
                        env=env, capture_output=True, text=True,
                    )
                    self.assertNotEqual(res_mirror.returncode, 0, mode_label)
                    self.assertIn('diff_from_previous', res_mirror.stderr, mode_label)
                    self._assert_standalone_repo_intact(repo_mirror, f'{mode_label} oldest-release mirror')
                finally:
                    (ctx['new_tree'] / '.env').write_text(orig_env_text, encoding='utf-8')

                # 7. Nested bare Git repositories inside output folders (e.g.
                #    diff_from_uncll/nested-store and diff_from_previous/deep/nested.git).
                bdir_nested_bare1 = work / f'bdir-nested-bare1-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_nested_bare1)
                bare_uncll = self._make_bare_repo_with_sentinel(
                    bdir_nested_bare1 / 'diff_from_uncll' / 'nested-store',
                    f'uncll_nested_bare_{mode_idx}',
                )
                res_bare1 = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_nested_bare1)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_bare1.returncode, 0, mode_label)
                self.assertIn('diff_from_uncll', res_bare1.stderr, mode_label)
                self.assertIn('nested-store', res_bare1.stderr, mode_label)
                self._assert_bare_repo_intact(bare_uncll, f'{mode_label} nested bare in diff_from_uncll')
                self.assertEqual(list(bdir_nested_bare1.glob('.site_diff.*')), [])

                bdir_nested_bare2 = work / f'bdir-nested-bare2-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_nested_bare2)
                bare_prev = self._make_bare_repo_with_sentinel(
                    bdir_nested_bare2 / 'diff_from_previous' / 'deep' / 'nested.git',
                    f'prev_nested_bare_{mode_idx}',
                )
                res_bare2 = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_nested_bare2)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_bare2.returncode, 0, mode_label)
                self.assertIn('diff_from_previous', res_bare2.stderr, mode_label)
                self.assertIn('nested.git', res_bare2.stderr, mode_label)
                self._assert_bare_repo_intact(bare_prev, f'{mode_label} nested bare in diff_from_previous')
                self.assertEqual(list(bdir_nested_bare2.glob('.site_diff.*')), [])

            (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
            (ctx['new_tree'] / 'cll_build').chmod(0o755)

    def test_private_staging_preserves_site_diff_worktrees_and_repos_on_pass_and_fail(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated inner render failure" >&2\nexit 7\n'

            # 1. Edited linked worktree at build/site_diff on passing, failing, and colliding runs.
            ext_bdir = work / 'ext-sitediff-wt'
            shutil.copytree(ctx['builddir'], ext_bdir)
            bdir_wt = work / 'link-sitediff-wt'
            bdir_wt.symlink_to(ext_bdir)
            wt_sitediff = self._make_worktree_with_edit_and_staged_file(
                ctx['repo'], bdir_wt / 'site_diff', 'wt-sitediff', 'sitediff_unique_edit_token',
            )

            # Passing --only build/site_diff diff_draft draft
            res_wt_pass = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_wt),
                 '--only', str(bdir_wt / 'site_diff'), 'diff_draft', 'draft'],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res_wt_pass.returncode, 0, res_wt_pass.stdout + '\n' + res_wt_pass.stderr)
            self.assertIn(
                'sitediff_unique_edit_token',
                (bdir_wt / 'diff_draft' / 'difference.html').read_text(encoding='utf-8'),
            )
            self._assert_worktree_intact(ctx['repo'], wt_sitediff, 'passing --only build/site_diff')
            self.assertEqual(list(ext_bdir.glob('.site_diff.*')), [])

            # Colliding --only build/site_diff site_diff draft must refuse and preserve worktree.
            res_wt_collide = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_wt),
                 '--only', str(bdir_wt / 'site_diff'), 'site_diff', 'draft'],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_wt_collide.returncode, 0)
            self.assertIn('site_diff', res_wt_collide.stderr)
            self._assert_worktree_intact(ctx['repo'], wt_sitediff, 'colliding --only site_diff')
            self.assertEqual(list(ext_bdir.glob('.site_diff.*')), [])

            # Failing inner render must also preserve build/site_diff worktree.
            try:
                (ctx['new_tree'] / 'cll_build').write_text(failing_stub, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)
                res_wt_fail = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_wt),
                     '--only', str(bdir_wt / 'site_diff'), 'diff_draft_fail', 'draft'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_wt_fail.returncode, 0)
                self._assert_worktree_intact(ctx['repo'], wt_sitediff, 'failing --only build/site_diff')
                self.assertEqual(list(ext_bdir.glob('.site_diff.*')), [])
            finally:
                (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)

            # 2. Standalone repositories with staged files AND edited linked worktrees at
            #    site_diff, site_diff/tools, and site_diff/diff_from_previous on pass and fail.
            for slot_idx, rel_slot in enumerate((
                'site_diff',
                'site_diff/tools',
                'site_diff/diff_from_previous',
            )):
                for kind in ('repo', 'worktree'):
                    for mode_label, stub_body, expect_zero in (
                        ('pass', orig_stub, True),
                        ('fail', failing_stub, False),
                    ):
                        (ctx['new_tree'] / 'cll_build').write_text(stub_body, encoding='utf-8')
                        (ctx['new_tree'] / 'cll_build').chmod(0o755)
                        bdir_case = work / f'bdir-slot-{slot_idx}-{kind}-{mode_label}'
                        shutil.copytree(ctx['builddir'], bdir_case)
                        slot_path = bdir_case / rel_slot
                        if kind == 'repo':
                            info = self._make_standalone_repo_with_staged_file(
                                slot_path, f'{slot_idx}_{mode_label}',
                            )
                        else:
                            info = self._make_worktree_with_edit_and_staged_file(
                                ctx['repo'], slot_path,
                                f'wt-slot-{slot_idx}-{mode_label}',
                                f'wt_tok_{slot_idx}_{mode_label}',
                            )
                        res_slot = subprocess.run(
                            ['bash', str(DIFF_OFFICIAL),
                             '--repo', str(ctx['repo']),
                             '--new-tree', str(ctx['new_tree']),
                             '--builddir', str(bdir_case)],
                            env=env, capture_output=True, text=True,
                        )
                        tag = f'{rel_slot} ({kind}, {mode_label})'
                        if expect_zero:
                            self.assertEqual(
                                res_slot.returncode, 0,
                                f'{tag}: {res_slot.stdout}\n{res_slot.stderr}',
                            )
                        else:
                            self.assertNotEqual(res_slot.returncode, 0, tag)
                        if kind == 'repo':
                            self._assert_standalone_repo_intact(info, tag)
                        else:
                            self._assert_worktree_intact(ctx['repo'], info, tag)
                        self.assertEqual(list(bdir_case.glob('.site_diff.*')), [], tag)

            (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
            (ctx['new_tree'] / 'cll_build').chmod(0o755)

    def test_diff_upstream_refuses_git_repo_or_worktree_at_cleared_build_slots(self):
        diff_upstream = ROOT / 'scripts' / 'diff_upstream'
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })

            upstream_src = work / 'upstream-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UPSTREAM').write_text('upstream\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UPSTREAM'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'up'],
                           env=git_env, check=True)

            caller = work / 'caller-checkout'
            (caller / 'scripts').mkdir(parents=True)
            (caller / 'chapters').mkdir(parents=True)
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(caller)],
                           env=git_env, check=True)
            shutil.copy2(diff_upstream, caller / 'scripts' / 'diff_upstream')
            for helper_name in (
                'safe-rm-tree.sh',
                'check-no-git-tree.sh',
                'cll-owned-dir.sh',
                'stage-comparison-tree.py',
                'build-version.sh',
            ):
                shutil.copy2(ROOT / 'scripts' / helper_name, caller / 'scripts' / helper_name)
            shutil.copy2(ROOT / '.env', caller / '.env')
            (caller / 'chapters' / '01.xml').write_text('<chapter><para>seed</para></chapter>\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(caller), 'add', '.env', 'scripts', 'chapters'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(caller), 'commit', '-q', '-m', 'c1'],
                           env=git_env, check=True)

            ext_build_1 = work / 'external-upstream-build-1'
            ext_build_1.mkdir()
            (caller / 'build').symlink_to(ext_build_1)

            stub_engine = work / 'stub-podman'
            stub_engine.write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "--version" ]; then echo "podman version 99-stub"; fi\n'
                'exit 0\n',
                encoding='utf-8',
            )
            stub_engine.chmod(0o755)
            run_env = _clean_git_env()
            run_env['CONTAINER_BIN'] = str(stub_engine)

            # 1. Standalone repo with staged file at build/xhtml_no_chunks.
            repo_slot = self._make_standalone_repo_with_staged_file(
                ext_build_1 / 'xhtml_no_chunks', 'upstream_xhtml_slot',
            )
            res1 = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=run_env, capture_output=True, text=True,
            )
            self.assertNotEqual(res1.returncode, 0)
            self.assertIn('xhtml_no_chunks', res1.stderr)
            self._assert_standalone_repo_intact(repo_slot, 'repo at build/xhtml_no_chunks')

            # 2. Edited linked worktree at build/diff_from_upstream.
            ext_build_2 = work / 'external-upstream-build-2'
            ext_build_2.mkdir()
            (caller / 'build').unlink()
            (caller / 'build').symlink_to(ext_build_2)
            wt_slot = self._make_worktree_with_edit_and_staged_file(
                caller, ext_build_2 / 'diff_from_upstream', 'wt-up-slot', 'up_wt_edit',
            )
            res2 = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=run_env, capture_output=True, text=True,
            )
            self.assertNotEqual(res2.returncode, 0)
            self.assertIn('diff_from_upstream', res2.stderr)
            self._assert_worktree_intact(caller, wt_slot, 'worktree at build/diff_from_upstream')

            # 3. Nested bare Git repositories at build/xhtml_no_chunks/nested-store
            #    and build/diff_from_upstream/deep/nested-store.
            for idx, (slot_name, nested_rel) in enumerate((
                ('xhtml_no_chunks', 'nested-store'),
                ('diff_from_upstream', 'deep/nested-store'),
            ), start=3):
                ext_b = work / f'external-upstream-build-{idx}'
                ext_b.mkdir()
                (caller / 'build').unlink()
                (caller / 'build').symlink_to(ext_b)
                bare_info = self._make_bare_repo_with_sentinel(
                    ext_b / slot_name / nested_rel, f'up_nested_bare_{idx}',
                )
                res_bare = subprocess.run(
                    ['bash', str(caller / 'scripts' / 'diff_upstream'),
                     '-u', str(upstream_src), '-r', 'main'],
                    cwd=caller, env=run_env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_bare.returncode, 0)
                self.assertIn(slot_name, res_bare.stderr)
                self.assertIn('nested-store', res_bare.stderr)
                self._assert_bare_repo_intact(
                    bare_info, f'nested bare at build/{slot_name}/{nested_rel}',
                )

    def _make_explicit_bare_gitconfig(self, work: Path) -> Path:
        cfg = work / 'gitconfig-explicit-bare'
        cfg.write_text('[safe]\n\tbareRepository = explicit\n', encoding='utf-8')
        return cfg

    def _make_caller_for_diff_upstream(self, work: Path, name: str) -> Path:
        git_env = _clean_git_env()
        git_env.update({
            'GIT_AUTHOR_NAME': 'Test Bot',
            'GIT_AUTHOR_EMAIL': 'test@example.invalid',
            'GIT_COMMITTER_NAME': 'Test Bot',
            'GIT_COMMITTER_EMAIL': 'test@example.invalid',
        })
        caller = work / name
        (caller / 'scripts').mkdir(parents=True)
        (caller / 'chapters').mkdir(parents=True)
        subprocess.run(['git', 'init', '-q', '-b', 'main', str(caller)],
                       env=git_env, check=True)
        for helper_name in (
            'diff_upstream',
            'safe-rm-tree.sh',
            'check-no-git-tree.sh',
            'check-build-subdir.sh',
            'cll-owned-dir.sh',
            'stage-comparison-tree.py',
            'build-version.sh',
        ):
            shutil.copy2(ROOT / 'scripts' / helper_name, caller / 'scripts' / helper_name)
        shutil.copy2(ROOT / '.env', caller / '.env')
        (caller / 'cll_build').write_text('#!/bin/bash\nexit 0\n', encoding='utf-8')
        (caller / 'cll_build').chmod(0o755)
        (caller / 'chapters' / '01.xml').write_text(
            '<chapter><para>seed</para></chapter>\n', encoding='utf-8',
        )
        subprocess.run(
            ['git', '-C', str(caller), 'add', '.env', 'cll_build', 'scripts', 'chapters'],
            env=git_env, check=True,
        )
        subprocess.run(['git', '-C', str(caller), 'commit', '-q', '-m', 'c1'],
                       env=git_env, check=True)
        return caller

    def _create_owned_slot(self, root: Path, slot_name: str, owner: str) -> Path:
        slot = root / slot_name
        subprocess.run(
            ['bash', str(ROOT / 'scripts' / 'cll-owned-dir.sh'),
             'create', '--root', str(root), '--write-owner', owner, str(slot)],
            check=True,
        )
        return slot

    def test_e1_git_stores_explicit_bare_and_separate_git_dir_preserved(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            explicit_cfg = self._make_explicit_bare_gitconfig(work)
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })

            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)
            env['GIT_CONFIG_GLOBAL'] = str(explicit_cfg)

            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated failure" >&2\nexit 7\n'

            for mode_idx, (mode_label, stub_body) in enumerate((
                ('pass-path', orig_stub),
                ('fail-path', failing_stub),
            )):
                (ctx['new_tree'] / 'cll_build').write_text(stub_body, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)

                for marked in (False, True):
                    # 1a. diff_official: bare clone under safe.bareRepository=explicit.
                    bdir_bare = work / f'e1-off-bare-{mode_idx}-{int(marked)}'
                    shutil.copytree(ctx['builddir'], bdir_bare)
                    if marked:
                        slot_dir = self._create_owned_slot(
                            bdir_bare, 'diff_from_official', 'scripts/diff_official',
                        )
                    else:
                        slot_dir = bdir_bare / 'diff_from_official'
                        slot_dir.mkdir(parents=True)
                    store_bare = slot_dir / 'archive' / 'store'
                    store_bare.parent.mkdir(parents=True)
                    subprocess.run(
                        ['git', 'clone', '-q', '--bare', str(ctx['repo']), str(store_bare)],
                        env=git_env, check=True,
                    )
                    bare_snap = self._snapshot_git_repo(store_bare)
                    res_b = subprocess.run(
                        ['bash', str(DIFF_OFFICIAL),
                         '--repo', str(ctx['repo']),
                         '--new-tree', str(ctx['new_tree']),
                         '--builddir', str(bdir_bare)],
                        env=env, capture_output=True, text=True,
                    )
                    self.assertNotEqual(res_b.returncode, 0, f'{mode_label} marked={marked}')
                    self.assertIn('diff_from_official', res_b.stderr)
                    self.assertIn('move or delete', res_b.stderr)
                    self.assertEqual(self._snapshot_git_repo(store_bare), bare_snap)

                    # 1b. diff_official: --separate-git-dir store with outside checkout + staged file.
                    bdir_sep = work / f'e1-off-sep-{mode_idx}-{int(marked)}'
                    shutil.copytree(ctx['builddir'], bdir_sep)
                    if marked:
                        slot_sep = self._create_owned_slot(
                            bdir_sep, 'diff_from_official', 'scripts/diff_official',
                        )
                    else:
                        slot_sep = bdir_sep / 'diff_from_official'
                        slot_sep.mkdir(parents=True)
                    store_sep = slot_sep / 'archive' / 'store'
                    store_sep.parent.mkdir(parents=True)
                    outside_wt = work / f'e1-outside-wt-{mode_idx}-{int(marked)}'
                    subprocess.run(
                        ['git', 'clone', '-q', f'--separate-git-dir={store_sep}',
                         str(ctx['repo']), str(outside_wt)],
                        env=git_env, check=True,
                    )
                    (outside_wt / 'staged-e1.txt').write_text('keep\n', encoding='utf-8')
                    subprocess.run(['git', '-C', str(outside_wt), 'add', 'staged-e1.txt'],
                                   env=git_env, check=True)
                    sep_snap = self._snapshot_git_repo(store_sep)
                    res_s = subprocess.run(
                        ['bash', str(DIFF_OFFICIAL),
                         '--repo', str(ctx['repo']),
                         '--new-tree', str(ctx['new_tree']),
                         '--builddir', str(bdir_sep)],
                        env=env, capture_output=True, text=True,
                    )
                    self.assertNotEqual(res_s.returncode, 0)
                    self.assertIn('diff_from_official', res_s.stderr)
                    self.assertIn('move or delete', res_s.stderr)
                    self.assertEqual(self._snapshot_git_repo(store_sep), sep_snap)
                    st_check = subprocess.run(
                        ['git', '-C', str(outside_wt), 'status', '--porcelain'],
                        env=git_env, check=True, capture_output=True, text=True,
                    )
                    self.assertIn('A  staged-e1.txt', st_check.stdout)

            (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
            (ctx['new_tree'] / 'cll_build').chmod(0o755)

            # 2. diff_upstream: explicit-bare and --separate-git-dir under xhtml_no_chunks/archive/store
            #    (marked and unmarked) and cll.xml/store, on passing and failing container runs.
            upstream_src = work / 'e1-upstream-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UP').write_text('u\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UP'], env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'u'],
                           env=git_env, check=True)
            caller = self._make_caller_for_diff_upstream(work, 'e1-up-caller')

            for eng_idx, eng_rc in enumerate((0, 9)):
                stub_eng = work / f'e1-podman-{eng_idx}'
                stub_eng.write_text(
                    '#!/bin/bash\n'
                    'if [ "${1:-}" = "--version" ]; then echo "podman version 99"; exit 0; fi\n'
                    'if [ "${1:-}" = "info" ] || [ "${1:-}" = "image" ] || [ "${1:-}" = "inspect" ]; then exit 0; fi\n'
                    f'exit {eng_rc}\n',
                    encoding='utf-8',
                )
                stub_eng.chmod(0o755)
                up_env = dict(env, CONTAINER_BIN=str(stub_eng))

                for slot_idx, (slot_rel, mark_slot, store_kind) in enumerate((
                    ('xhtml_no_chunks', True, 'bare'),
                    ('xhtml_no_chunks', False, 'sep'),
                    ('cll.xml', False, 'bare'),
                    ('cll.xml', False, 'sep'),
                )):
                    ext_b = work / f'e1-up-build-{eng_idx}-{slot_idx}'
                    ext_b.mkdir()
                    if (caller / 'build').is_symlink() or (caller / 'build').exists():
                        (caller / 'build').unlink()
                    (caller / 'build').symlink_to(ext_b)
                    if mark_slot:
                        slot_p = self._create_owned_slot(ext_b, slot_rel, 'scripts/Makefile')
                    else:
                        slot_p = ext_b / slot_rel
                        slot_p.mkdir(parents=True)
                    store_p = slot_p / 'archive' / 'store'
                    store_p.parent.mkdir(parents=True)
                    out_wt = None
                    if store_kind == 'bare':
                        subprocess.run(
                            ['git', 'clone', '-q', '--bare', str(upstream_src), str(store_p)],
                            env=git_env, check=True,
                        )
                    else:
                        out_wt = work / f'e1-up-outwt-{eng_idx}-{slot_idx}'
                        subprocess.run(
                            ['git', 'clone', '-q', f'--separate-git-dir={store_p}',
                             str(upstream_src), str(out_wt)],
                            env=git_env, check=True,
                        )
                        (out_wt / 's.txt').write_text('s\n', encoding='utf-8')
                        subprocess.run(['git', '-C', str(out_wt), 'add', 's.txt'],
                                       env=git_env, check=True)
                    snap_before = self._snapshot_git_repo(store_p)
                    res_up = subprocess.run(
                        ['bash', str(caller / 'scripts' / 'diff_upstream'),
                         '-u', str(upstream_src), '-r', 'main'],
                        cwd=caller, env=up_env, capture_output=True, text=True,
                    )
                    self.assertNotEqual(res_up.returncode, 0)
                    self.assertIn(slot_rel, res_up.stderr)
                    self.assertIn('move or delete', res_up.stderr)
                    self.assertEqual(self._snapshot_git_repo(store_p), snap_before)
                    if out_wt is not None:
                        st = subprocess.run(
                            ['git', '-C', str(out_wt), 'status', '--porcelain'],
                            env=git_env, check=True, capture_output=True, text=True,
                        )
                        self.assertIn('A  s.txt', st.stdout)

    def test_e2_linked_chapter_file_folder_and_host_tools_overlap_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            orig_chap_bytes = (ctx['new_tree'] / 'chapters' / '01.xml').read_bytes()
            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated failure" >&2\nexit 7\n'

            for mode_idx, (mode_label, stub_body) in enumerate((
                ('pass-path', orig_stub),
                ('fail-path', failing_stub),
            )):
                # 1. chapters/01.xml linked into owned build/draft/my-edit.xml and build/diff_from_uncll/my-edit.xml.
                nt1 = work / f'e2-nt-file-{mode_idx}'
                shutil.copytree(ctx['new_tree'], nt1)
                (nt1 / 'cll_build').write_text(stub_body, encoding='utf-8')
                (nt1 / 'cll_build').chmod(0o755)
                bdir1 = work / f'e2-bdir-file-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir1)
                for slot_name in ('draft', 'diff_from_uncll'):
                    self._create_owned_slot(bdir1, slot_name, 'scripts/diff_official')
                target_file = bdir1 / 'draft' / 'my-edit.xml'
                target_file.write_bytes(orig_chap_bytes)
                (nt1 / 'chapters' / '01.xml').unlink()
                (nt1 / 'chapters' / '01.xml').symlink_to(target_file)

                res_only = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(nt1),
                     '--builddir', str(bdir1),
                     '--only', 'v1.3.7', 'draft', 'draft'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_only.returncode, 0, mode_label)
                self.assertIn('draft', res_only.stderr)
                self.assertEqual(target_file.read_bytes(), orig_chap_bytes)

                # Sibling output name succeeds on the passing render path and preserves target_file.
                if mode_label == 'pass-path':
                    res_sib = subprocess.run(
                        ['bash', str(DIFF_OFFICIAL),
                         '--repo', str(ctx['repo']),
                         '--new-tree', str(nt1),
                         '--builddir', str(bdir1),
                         '--only', 'v1.3.7', 'sibling', 'draft'],
                        env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(res_sib.returncode, 0, res_sib.stdout + '\n' + res_sib.stderr)
                    self.assertEqual(target_file.read_bytes(), orig_chap_bytes)

                target_uncll = bdir1 / 'diff_from_uncll' / 'my-edit.xml'
                target_uncll.write_bytes(orig_chap_bytes)
                (nt1 / 'chapters' / '01.xml').unlink()
                (nt1 / 'chapters' / '01.xml').symlink_to(target_uncll)
                res_def = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(nt1),
                     '--builddir', str(bdir1)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_def.returncode, 0, mode_label)
                self.assertIn('diff_from_uncll', res_def.stderr)
                self.assertEqual(target_uncll.read_bytes(), orig_chap_bytes)

                # 2. Entire chapters/ folder of new tree or old tree linked into output folder.
                nt2 = work / f'e2-nt-dir-{mode_idx}'
                shutil.copytree(ctx['new_tree'], nt2)
                (nt2 / 'cll_build').write_text(stub_body, encoding='utf-8')
                (nt2 / 'cll_build').chmod(0o755)
                bdir2 = work / f'e2-bdir-dir-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir2)
                self._create_owned_slot(bdir2, 'draft', 'scripts/diff_official')
                linked_chaps = bdir2 / 'draft' / 'chapters-store'
                shutil.move(str(nt2 / 'chapters'), str(linked_chaps))
                (nt2 / 'chapters').symlink_to(linked_chaps)
                res_new_chaps = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(nt2),
                     '--builddir', str(bdir2),
                     '--only', 'v1.3.7', 'draft', 'draft'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_new_chaps.returncode, 0, mode_label)
                self.assertIn('draft', res_new_chaps.stderr)
                self.assertEqual((linked_chaps / '01.xml').read_bytes(), orig_chap_bytes)

                old_dir = work / f'e2-old-dir-{mode_idx}'
                shutil.copytree(ctx['new_tree'], old_dir)
                old_chaps = bdir2 / 'draft' / 'old-chapters-store'
                shutil.move(str(old_dir / 'chapters'), str(old_chaps))
                (old_dir / 'chapters').symlink_to(old_chaps)
                nt_clean = work / f'e2-nt-clean-{mode_idx}'
                shutil.copytree(ctx['new_tree'], nt_clean)
                (nt_clean / 'cll_build').write_text(stub_body, encoding='utf-8')
                (nt_clean / 'cll_build').chmod(0o755)
                res_old_chaps = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(nt_clean),
                     '--builddir', str(bdir2),
                     '--only', str(old_dir), 'draft', 'draft'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_old_chaps.returncode, 0, mode_label)
                self.assertIn('draft', res_old_chaps.stderr)
                self.assertEqual((old_chaps / '01.xml').read_bytes(), orig_chap_bytes)

            # 3. diff_upstream: host CLL_DIFF_TOOLS_DIR under owned build/xhtml_no_chunks.
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })
            upstream_src = work / 'e2-up-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UP').write_text('u\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UP'], env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'u'],
                           env=git_env, check=True)
            caller = self._make_caller_for_diff_upstream(work, 'e2-up-caller')
            for eng_idx, eng_rc in enumerate((0, 9)):
                stub_eng = work / f'e2-podman-{eng_idx}'
                stub_eng.write_text(
                    '#!/bin/bash\n'
                    'if [ "${1:-}" = "--version" ]; then echo "podman version 99"; exit 0; fi\n'
                    'if [ "${1:-}" = "info" ] || [ "${1:-}" = "image" ] || [ "${1:-}" = "inspect" ]; then exit 0; fi\n'
                    f'exit {eng_rc}\n',
                    encoding='utf-8',
                )
                stub_eng.chmod(0o755)
                ext_b = work / f'e2-up-build-{eng_idx}'
                ext_b.mkdir(parents=True)
                self._create_owned_slot(ext_b, 'xhtml_no_chunks', 'scripts/Makefile')
                tools_in_slot = ext_b / 'xhtml_no_chunks' / 'my-tools'
                tools_in_slot.mkdir()
                for fname in ('docbook-diff.py', 'docbook-diff-gloss.rb',
                              'docbook-diff.xsl', 'docbook-diff-html5.xsl',
                              'docbook-diff-style.xsl'):
                    (tools_in_slot / fname).write_text(f'# {fname}\n', encoding='utf-8')
                if (caller / 'build').is_symlink() or (caller / 'build').exists():
                    (caller / 'build').unlink()
                (caller / 'build').symlink_to(ext_b)
                up_env = dict(
                    env,
                    CONTAINER_BIN=str(stub_eng),
                    CLL_DIFF_TOOLS_DIR=str(caller / 'build' / 'xhtml_no_chunks' / 'my-tools'),
                )
                res_tools = subprocess.run(
                    ['bash', str(caller / 'scripts' / 'diff_upstream'),
                     '-u', str(upstream_src), '-r', 'main'],
                    cwd=caller, env=up_env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_tools.returncode, 0)
                self.assertIn('xhtml_no_chunks', res_tools.stderr)
                self.assertIn('CLL_DIFF_TOOLS_DIR', res_tools.stderr)
                self.assertTrue((tools_in_slot / 'docbook-diff.py').is_file())

    def test_e3_diff_upstream_ownership_and_clean_cache_reuse(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            explicit_cfg = self._make_explicit_bare_gitconfig(work)
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })

            upstream_src = work / 'e3-upstream-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / '.gitignore').write_text('/build/\n', encoding='utf-8')
            (upstream_src / 'UP').write_text('upstream-v1\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', '.gitignore', 'UP'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'u1'],
                           env=git_env, check=True)

            other_remote = work / 'e3-other-remote'
            other_remote.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(other_remote)],
                           env=git_env, check=True)
            (other_remote / 'OTHER').write_text('other\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(other_remote), 'add', 'OTHER'],
                           env=git_env, check=True)
            subprocess.run(['git', '-C', str(other_remote), 'commit', '-q', '-m', 'o1'],
                           env=git_env, check=True)

            caller = self._make_caller_for_diff_upstream(work, 'e3-caller')

            def make_engine(idx: int, pass_run: bool) -> Path:
                eng = work / f'e3-engine-{idx}'
                if pass_run:
                    eng.write_text(
                        '#!/bin/bash\n'
                        'if [ "${1:-}" = "--version" ]; then echo "podman version 99"; exit 0; fi\n'
                        'if [ "${1:-}" = "info" ] || [ "${1:-}" = "image" ] || [ "${1:-}" = "inspect" ]; then exit 0; fi\n'
                        'cmd="${*: -1}"\n'
                        'case "$cmd" in\n'
                        '  *"cll_build -n -T xhtml_nochunks"*)\n'
                        '    scripts/cll-owned-dir.sh prepare --root build --write-owner scripts/Makefile --owner scripts/Makefile --owner scripts/diff_upstream build/xhtml_no_chunks\n'
                        '    printf "<html><body/></html>\\n" > build/xhtml_no_chunks/index.html\n'
                        '    touch build/xhtml_no_chunks.done\n'
                        '    exit 0 ;;\n'
                        '  *"diff_official --only"*)\n'
                        '    scripts/cll-owned-dir.sh prepare --root build --write-owner scripts/diff_official --owner scripts/diff_official --owner scripts/diff_upstream build/diff_from_upstream\n'
                        '    printf "<html><body>d</body></html>\\n" > build/diff_from_upstream/difference.html\n'
                        '    printf "<html><body>p</body></html>\\n" > build/diff_from_upstream/difference_prefixed.html\n'
                        '    exit 0 ;;\n'
                        'esac\n'
                        'exit 0\n',
                        encoding='utf-8',
                    )
                else:
                    eng.write_text(
                        '#!/bin/bash\n'
                        'if [ "${1:-}" = "--version" ]; then echo "podman version 99"; exit 0; fi\n'
                        'if [ "${1:-}" = "info" ] || [ "${1:-}" = "image" ] || [ "${1:-}" = "inspect" ]; then exit 0; fi\n'
                        'exit 9\n',
                        encoding='utf-8',
                    )
                eng.chmod(0o755)
                return eng

            # 1. Pre-existing independent clone at build/upstream-tree (staged + untracked + unrelated origin).
            for mode_idx, pass_run in enumerate((True, False)):
                ext_b = work / f'e3-indep-build-{mode_idx}'
                ext_b.mkdir()
                if (caller / 'build').is_symlink() or (caller / 'build').exists():
                    (caller / 'build').unlink()
                (caller / 'build').symlink_to(ext_b)
                indep = ext_b / 'upstream-tree'
                subprocess.run(['git', 'clone', '-q', str(other_remote), str(indep)],
                               env=git_env, check=True)
                (indep / 'staged.txt').write_text('staged\n', encoding='utf-8')
                subprocess.run(['git', '-C', str(indep), 'add', 'staged.txt'],
                               env=git_env, check=True)
                (indep / 'untracked.txt').write_text('untracked\n', encoding='utf-8')
                snap_before = self._snapshot_git_repo(indep)
                origin_before = subprocess.run(
                    ['git', '-C', str(indep), 'remote', 'get-url', 'origin'],
                    env=git_env, check=True, capture_output=True, text=True,
                ).stdout.strip()
                eng = make_engine(mode_idx, pass_run)
                run_env = _clean_git_env()
                run_env['CONTAINER_BIN'] = str(eng)
                run_env['GIT_CONFIG_GLOBAL'] = str(explicit_cfg)
                res_indep = subprocess.run(
                    ['bash', str(caller / 'scripts' / 'diff_upstream'),
                     '-u', str(upstream_src), '-r', 'main'],
                    cwd=caller, env=run_env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_indep.returncode, 0)
                self.assertIn('upstream-tree', res_indep.stderr)
                self.assertIn('move or delete', res_indep.stderr)
                self.assertEqual(self._snapshot_git_repo(indep), snap_before)
                self.assertEqual(
                    subprocess.run(
                        ['git', '-C', str(indep), 'remote', 'get-url', 'origin'],
                        env=git_env, check=True, capture_output=True, text=True,
                    ).stdout.strip(),
                    origin_before,
                )
                self.assertTrue((indep / 'staged.txt').is_file())
                self.assertTrue((indep / 'untracked.txt').is_file())

            # 2. Script creates its own cache, reuses it cleanly when untouched, and refuses
            #    dirty state, unexpected remote, or nested ordinary/bare clones (on pass + fail paths).
            ext_cache = work / 'e3-owned-cache-build'
            ext_cache.mkdir()
            (caller / 'build').unlink()
            (caller / 'build').symlink_to(ext_cache)
            pass_eng = make_engine(10, True)
            fail_eng = make_engine(11, False)
            base_up_env = _clean_git_env()
            base_up_env['GIT_CONFIG_GLOBAL'] = str(explicit_cfg)

            res_init = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=dict(base_up_env, CONTAINER_BIN=str(pass_eng)),
                capture_output=True, text=True,
            )
            self.assertEqual(res_init.returncode, 0, res_init.stdout + '\n' + res_init.stderr)
            cache_dir = ext_cache / 'upstream-tree'
            self.assertFalse((cache_dir / '.cll-generated').exists())
            self.assertTrue((ext_cache / '.cll-owned' / 'upstream-tree').is_file())
            excl = cache_dir / '.git' / 'info' / 'exclude'
            if excl.exists():
                self.assertNotIn('.cll-generated', excl.read_text(encoding='utf-8'))
            clean_st = subprocess.run(
                ['git', '-C', str(cache_dir), 'status', '--porcelain', '--ignored'],
                env=git_env, check=True, capture_output=True, text=True,
            )
            self.assertEqual(clean_st.stdout, '')

            # Clean reuse succeeds.
            res_reuse = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=dict(base_up_env, CONTAINER_BIN=str(pass_eng)),
                capture_output=True, text=True,
            )
            self.assertEqual(res_reuse.returncode, 0, res_reuse.stdout + '\n' + res_reuse.stderr)

            # Different -u remote is refused without repointing origin.
            res_bad_remote = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(other_remote), '-r', 'main'],
                cwd=caller, env=dict(base_up_env, CONTAINER_BIN=str(pass_eng)),
                capture_output=True, text=True,
            )
            self.assertNotEqual(res_bad_remote.returncode, 0)
            self.assertIn('remote origin', res_bad_remote.stderr)

            # Nested ordinary clone and nested explicit-bare clone (even inside ignored build/)
            # inside the script's own cache are refused and preserved on both pass and fail paths.
            nested_ord = cache_dir / 'nested-ordinary'
            subprocess.run(['git', 'clone', '-q', str(other_remote), str(nested_ord)],
                           env=git_env, check=True)
            nested_bare = cache_dir / 'build' / 'nested-bare.git'
            nested_bare.parent.mkdir(parents=True, exist_ok=True)
            subprocess.run(['git', 'clone', '-q', '--bare', str(other_remote), str(nested_bare)],
                           env=git_env, check=True)
            ord_snap = self._snapshot_git_repo(nested_ord)
            bare_snap = self._snapshot_git_repo(nested_bare)
            for eng in (pass_eng, fail_eng):
                res_nested = subprocess.run(
                    ['bash', str(caller / 'scripts' / 'diff_upstream'),
                     '-u', str(upstream_src), '-r', 'main'],
                    cwd=caller, env=dict(base_up_env, CONTAINER_BIN=str(eng)),
                    capture_output=True, text=True,
                )
                self.assertNotEqual(res_nested.returncode, 0)
                self.assertIn('upstream', res_nested.stderr)
                self.assertIn('move or delete', res_nested.stderr)
                self.assertEqual(self._snapshot_git_repo(nested_ord), ord_snap)
                self.assertEqual(self._snapshot_git_repo(nested_bare), bare_snap)

    def test_e4_and_e5_explicit_bare_fetch_and_tools_output_name(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            explicit_cfg = self._make_explicit_bare_gitconfig(work)
            git_env = _clean_git_env()

            main_only = work / 'e4-main-only'
            subprocess.run(
                ['git', 'clone', '-q', '--no-local', '--single-branch', '-b', 'main',
                 str(ctx['repo']), str(main_only)],
                env=git_env, check=True,
            )
            before_clone = self._snapshot_git_repo(main_only)

            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)
            env['GIT_CONFIG_GLOBAL'] = str(explicit_cfg)

            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated render failure" >&2\nexit 7\n'

            # E4 passing path: main-only fallback fetch under safe.bareRepository=explicit.
            bdir_e4_pass = work / 'e4-bdir-pass'
            shutil.copytree(ctx['builddir'], bdir_e4_pass)
            res_e4_pass = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(main_only),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_e4_pass)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res_e4_pass.returncode, 0,
                             res_e4_pass.stdout + '\n' + res_e4_pass.stderr)
            self.assertEqual(self._snapshot_git_repo(main_only), before_clone)

            # E5 passing path: --only v1.3.7 tools old and --only v1.3.7 git-fetch old.
            for out_slot in ('tools', 'git-fetch'):
                res_e5_pass = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_e4_pass),
                     '--only', 'v1.3.7', out_slot, 'old'],
                    env=env, capture_output=True, text=True,
                )
                self.assertEqual(res_e5_pass.returncode, 0,
                                 res_e5_pass.stdout + '\n' + res_e5_pass.stderr)
                self.assertTrue((bdir_e4_pass / out_slot / 'difference.html').is_file())
                self.assertFalse((bdir_e4_pass / out_slot / '.cll-generated').exists())
                self.assertTrue((bdir_e4_pass / '.cll-owned' / out_slot).is_file())

            # E4 & E5 failing render path.
            try:
                (ctx['new_tree'] / 'cll_build').write_text(failing_stub, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)
                bdir_e4_fail = work / 'e4-bdir-fail'
                shutil.copytree(ctx['builddir'], bdir_e4_fail)
                res_e4_fail = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(main_only),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_e4_fail)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_e4_fail.returncode, 0)
                self.assertIn('simulated render failure', res_e4_fail.stderr)
                self.assertEqual(self._snapshot_git_repo(main_only), before_clone)

                res_e5_fail = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_e4_fail),
                     '--only', 'v1.3.7', 'tools', 'old'],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_e5_fail.returncode, 0)
                self.assertNotIn('No such file or directory', res_e5_fail.stderr)
                self.assertIn('simulated render failure', res_e5_fail.stderr)
            finally:
                (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)

    def test_ownership_markers_refuse_unmarked_and_upgrade_legacy_outputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated failure" >&2\nexit 7\n'

            # 1. Non-empty unmarked output folders with unexpected files or subdirectories
            #    are refused on both passing and failing render paths.
            for mode_idx, stub_body in enumerate((orig_stub, failing_stub)):
                (ctx['new_tree'] / 'cll_build').write_text(stub_body, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)

                bdir_unexp = work / f'own-unexp-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_unexp)
                unmarked = bdir_unexp / 'diff_from_official'
                unmarked.mkdir()
                (unmarked / 'difference.html').write_text('<html/>', encoding='utf-8')
                (unmarked / 'my-notes.txt').write_text('keep me\n', encoding='utf-8')
                res_unexp = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_unexp)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_unexp.returncode, 0)
                self.assertIn('diff_from_official', res_unexp.stderr)
                self.assertIn('my-notes.txt', res_unexp.stderr)
                self.assertIn('move or delete', res_unexp.stderr)
                self.assertEqual((unmarked / 'my-notes.txt').read_text(encoding='utf-8'), 'keep me\n')

            (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
            (ctx['new_tree'] / 'cll_build').chmod(0o755)

            # 2. Unmarked legacy old-writer output folder (.html and .pdf regular files plus
            #    diff_old_xhtml_no_chunks/ and diff_new_xhtml_no_chunks/ subfolders, and a
            #    harmless round-9 .cll-generated file in diff_from_previous) clears cleanly on
            #    upgrade, writes external build/.cll-owned/<slot>, and clears again on run 2.
            bdir_leg = work / 'own-legacy-upgrade'
            shutil.copytree(ctx['builddir'], bdir_leg)
            for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                sdir = bdir_leg / slot
                sdir.mkdir()
                (sdir / 'difference.html').write_text('<html>old</html>\n', encoding='utf-8')
                (sdir / 'difference_prefixed.html').write_text('<html>oldp</html>\n', encoding='utf-8')
                (sdir / 'cll_difference.pdf').write_text('%PDF-old\n', encoding='utf-8')
                (sdir / 'cll_difference_prefixed.pdf').write_text('%PDF-oldp\n', encoding='utf-8')
            for sub in ('diff_old_xhtml_no_chunks', 'diff_new_xhtml_no_chunks'):
                (bdir_leg / 'diff_from_official' / sub / 'media').mkdir(parents=True)
                (bdir_leg / 'diff_from_official' / sub / 'index.html').write_text('<html/>', encoding='utf-8')
                (bdir_leg / 'diff_from_official' / sub / 'media' / 'sample.mp3').write_bytes(b'ID3')
            (bdir_leg / 'diff_from_previous' / '.cll-generated').write_text(
                'generated-by=scripts/diff_official\n', encoding='utf-8',
            )

            res_upg = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_leg)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res_upg.returncode, 0, res_upg.stdout + '\n' + res_upg.stderr)
            for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                sdir = bdir_leg / slot
                self.assertEqual(
                    sorted(p.name for p in sdir.iterdir()),
                    ['difference.html', 'difference_prefixed.html'],
                )
                self.assertIn(
                    'generated-by=scripts/diff_official',
                    (bdir_leg / '.cll-owned' / slot).read_text(encoding='utf-8'),
                )
                (sdir / 'extra-stale.txt').write_text('stale\n', encoding='utf-8')

            res_run2 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_leg)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res_run2.returncode, 0, res_run2.stdout + '\n' + res_run2.stderr)
            for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                self.assertEqual(
                    sorted(p.name for p in (bdir_leg / slot).iterdir()),
                    ['difference.html', 'difference_prefixed.html'],
                )
                self.assertTrue((bdir_leg / '.cll-owned' / slot).is_file())

    def test_duplicate_or_malformed_version_assignments_fail_cleanly(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            base_env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                base_env.pop(var, None)

            for idx, (env_text, preset_build_ver) in enumerate((
                ('VERSION="colojban-1.3.2"\nVERSION="colojban-1.3.7+dev"\n', 'colojban-local'),
                ('VERSION="colojban-1.3.7"\nVERSION="colojban-1.3.7+dev"\n', None),
                ('VERSION="colojban-1.3.7+dev"\nVERSION="colojban-1.3.7+dev"\n', 'colojban-local'),
                ('VERSION="colojban-1.3.7+dev\n', 'colojban-local'),
                ('VERSION=colojban-1.3.7+dev"\n', 'colojban-local'),
                ('export VERSION="colojban-1.3.7+dev"\n', 'colojban-local'),
            )):
                (ctx['new_tree'] / '.env').write_text(env_text, encoding='utf-8')
                bdir = work / f'build-dupver-{idx}'
                shutil.copytree(ctx['builddir'], bdir)
                run_env = dict(base_env)
                if preset_build_ver is not None:
                    run_env['CLL_BUILD_VERSION'] = preset_build_ver
                res = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir)],
                    env=run_env, capture_output=True, text=True,
                )
                self.assertNotEqual(res.returncode, 0, f'case {idx} unexpectedly succeeded: {env_text!r}')
                self.assertFalse((bdir / 'diff_from_previous').exists())

    def test_grep_errors_in_driver_probe_and_freshness_check_fail_cleanly(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            real_grep = shutil.which('grep')
            self.assertIsNotNone(real_grep)

            base_env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                base_env.pop(var, None)

            # 1. grep error (exit 2) in registry membership check must abort without
            #    printing a false stale-pages warning.
            shim_fresh = work / 'shim-grep-fresh'
            shim_fresh.mkdir()
            (shim_fresh / 'grep').write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "-qxF" ]; then\n'
                '  echo "grep: simulated read failure" >&2\n'
                '  exit 2\n'
                'fi\n'
                f'exec "{real_grep}" "$@"\n',
                encoding='utf-8',
            )
            (shim_fresh / 'grep').chmod(0o755)
            bdir1 = work / 'build-grep-fresh'
            shutil.copytree(ctx['builddir'], bdir1)
            res1 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir1)],
                env=dict(base_env, PATH=f"{shim_fresh}{os.pathsep}{base_env['PATH']}"),
                capture_output=True, text=True,
            )
            self.assertNotEqual(res1.returncode, 0)
            self.assertNotIn('may be stale', res1.stderr)
            self.assertFalse((bdir1 / 'diff_from_previous').exists())

            # 2. grep error (exit 2) in Makefile xhtml5 driver probe must abort instead
            #    of silently falling back to docbook-diff.xsl.
            shim_driver = work / 'shim-grep-driver'
            shim_driver.mkdir()
            (shim_driver / 'grep').write_text(
                '#!/bin/bash\n'
                'for arg in "$@"; do\n'
                '  if [ "$arg" = "xhtml5/docbook.xsl" ]; then\n'
                '    echo "grep: simulated Makefile read failure" >&2\n'
                '    exit 2\n'
                '  fi\n'
                'done\n'
                f'exec "{real_grep}" "$@"\n',
                encoding='utf-8',
            )
            (shim_driver / 'grep').chmod(0o755)
            bdir2 = work / 'build-grep-driver'
            shutil.copytree(ctx['builddir'], bdir2)
            res2 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir2)],
                env=dict(base_env, PATH=f"{shim_driver}{os.pathsep}{base_env['PATH']}"),
                capture_output=True, text=True,
            )
            self.assertNotEqual(res2.returncode, 0)
            self.assertFalse((bdir2 / 'diff_from_uncll').exists())

    def _setup_makefile_html_checkout(self, work: Path) -> tuple[Path, dict, tuple, Path]:
        git_env = _clean_git_env()
        git_env.update({
            'GIT_AUTHOR_NAME': 'Test Bot',
            'GIT_AUTHOR_EMAIL': 'test@example.invalid',
            'GIT_COMMITTER_NAME': 'Test Bot',
            'GIT_COMMITTER_EMAIL': 'test@example.invalid',
        })

        checkout = work / 'html-checkout'
        (checkout / 'scripts').mkdir(parents=True)
        (checkout / 'chapters').mkdir(parents=True)
        subprocess.run(['git', 'init', '-q', '-b', 'main', str(checkout)],
                       env=git_env, check=True)

        shutil.copy2(ROOT / '.env', checkout / '.env')
        (checkout / 'xml').symlink_to(ROOT / 'xml')
        (checkout / 'dtd').symlink_to(ROOT / 'dtd')

        # Mirror every file path under assets/ as a tiny regular file so every
        # current or future Makefile prerequisite under assets/ exists without
        # copying tens of megabytes of fonts/audio or linking back into ROOT.
        for root_dir, dirnames, filenames in os.walk(ROOT / 'assets'):
            rel_dir = Path(root_dir).relative_to(ROOT)
            dest_dir = checkout / rel_dir
            dest_dir.mkdir(parents=True, exist_ok=True)
            for dname in dirnames:
                (dest_dir / dname).mkdir(exist_ok=True)
            for fname in filenames:
                (dest_dir / fname).write_text('/* fixture */\n', encoding='utf-8')

        # Mirror every script in scripts/ (copying the tested helpers and
        # linking the rest) so new Makefile prerequisites on main never break.
        copied_scripts = {
            'Makefile',
            'safe-rm-tree.sh',
            'check-no-git-tree.sh',
            'check-build-subdir.sh',
            'cll-owned-dir.sh',
            'prepare-docbook-xsl.sh',
            'sync-build-xml.sh',
            'build-version.sh',
            'build-selected-formats.sh',
        }
        stubbed_scripts = {
            'xhtml_postprocess_cleanup.sh',
            'check-mathml-output.py',
        }
        for item in (ROOT / 'scripts').iterdir():
            if item.name == '__pycache__' or item.name in stubbed_scripts:
                continue
            dest = checkout / 'scripts' / item.name
            if item.name in copied_scripts:
                shutil.copy2(item, dest)
            else:
                dest.symlink_to(item)

        (checkout / 'chapters' / '01.xml').write_text(
            '<chapter><para>seed</para></chapter>\n', encoding='utf-8',
        )
        cleanup_stub = checkout / 'scripts' / 'xhtml_postprocess_cleanup.sh'
        cleanup_stub.write_text('#!/bin/bash\nexit 0\n', encoding='utf-8')
        cleanup_stub.chmod(0o755)
        mathml_stub = checkout / 'scripts' / 'check-mathml-output.py'
        mathml_stub.write_text('#!/usr/bin/env python3\nimport sys\nsys.exit(0)\n', encoding='utf-8')
        mathml_stub.chmod(0o755)

        xmlto_log = work / 'xmlto-invocations.log'
        stub_bin = work / 'stub-bin'
        stub_bin.mkdir()
        ruby_stub = stub_bin / 'ruby'
        ruby_stub.write_text('#!/bin/bash\nexit 0\n', encoding='utf-8')
        ruby_stub.chmod(0o755)
        xmlto_stub = stub_bin / 'xmlto'
        xmlto_stub.write_text(
            '#!/usr/bin/env python3\n'
            'import sys\n'
            'from pathlib import Path\n'
            'args = sys.argv[1:]\n'
            'out = Path(args[args.index("-o") + 1])\n'
            'out.mkdir(parents=True, exist_ok=True)\n'
            f'with Path({str(xmlto_log)!r}).open("a", encoding="utf-8") as fh:\n'
            '    fh.write(str(out) + "\\n")\n'
            'page = "<!DOCTYPE html><html><head><title>t</title></head><body><p>ok</p></body></html>\\n"\n'
            'if "xhtml-nochunks" in args:\n'
            '    (out / "cll_processed_xhtml.html").write_text(page, encoding="utf-8")\n'
            'else:\n'
            '    (out / "index.html").write_text(page, encoding="utf-8")\n'
            '    (out / "section-1.html").write_text(page, encoding="utf-8")\n'
            'print("xmlto fixture")\n',
            encoding='utf-8',
        )
        xmlto_stub.chmod(0o755)

        old_flags = (
            '-o', 'build/cll.xml',
            '-o', 'build/cll_processed_xhtml.xml',
            '-o', 'build/words-data.js',
            '-o', 'build/build-metadata',
            '-o', 'build/pdf.done',
        )
        seed_build = (
            'mkdir -p build\n'
            '[ -f build/cll.xml ] || printf "<book/>\\n" > build/cll.xml\n'
            '[ -f build/sance.js ] || printf "/* sance */\\n" > build/sance.js\n'
            '[ -f build/cll_processed_xhtml.xml ] || printf "<book/>\\n" > build/cll_processed_xhtml.xml\n'
            '[ -f build/words-data.js ] || printf "window.CLL_WORDS = {};\\n" > build/words-data.js\n'
            '[ -f build/cll.pdf ] || printf "%%PDF\\n" > build/cll.pdf\n'
            '[ -f build/pdf.done ] || touch build/pdf.done\n'
        )

        cll_build_stub = checkout / 'cll_build'
        cll_build_stub.write_text(
            '#!/bin/bash\n'
            'set -euo pipefail\n'
            + seed_build +
            'target=""\n'
            'while [ $# -gt 0 ]; do\n'
            '  case "$1" in\n'
            '    -T) target="$2"; shift 2 ;;\n'
            '    *) shift ;;\n'
            '  esac\n'
            'done\n'
            'exec make --no-print-directory -f scripts/Makefile '
            'PWD="$PWD" builddir=build chapters=chapters/01.xml offline=no '
            '-o build/cll.xml -o build/cll_processed_xhtml.xml '
            '-o build/words-data.js -o build/build-metadata -o build/pdf.done $target\n',
            encoding='utf-8',
        )
        cll_build_stub.chmod(0o755)

        subprocess.run(
            ['git', '-C', str(checkout), 'add', '.env', 'cll_build', 'chapters'],
            env=git_env, check=True,
        )
        subprocess.run(['git', '-C', str(checkout), 'commit', '-q', '-m', 'seed'],
                       env=git_env, check=True)

        run_env = _clean_git_env()
        run_env['PATH'] = f"{stub_bin}{os.pathsep}{run_env['PATH']}"
        run_env['PWD'] = str(checkout)
        return checkout, run_env, old_flags, xmlto_log

    def test_makefile_html_folders_and_selected_formats_copy_without_markers(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            checkout, run_env, old_flags, _xmlto_log = self._setup_makefile_html_checkout(work)

            # Run the exact scripts/build-selected-formats.sh html pipeline (which invokes
            # ./cll_build -> Makefile's real xhtml_%_chunks.done recipe, then cp -pr + find).
            preview_out = work / 'selected-formats-out'
            res_fmt = subprocess.run(
                ['bash', 'scripts/build-selected-formats.sh', 'html', str(preview_out)],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_fmt.returncode, 0, res_fmt.stdout + '\n' + res_fmt.stderr)

            def find_marker_entries(base: Path) -> list:
                found = []
                for root_dir, dirnames, filenames in os.walk(base):
                    for name in (*dirnames, *filenames):
                        if name in ('.cll-generated', '.cll-owned'):
                            found.append(str((Path(root_dir) / name).relative_to(base)))
                return sorted(found)

            html_dest = preview_out / 'html'
            self.assertTrue((html_dest / 'xhtml_section_chunks' / 'index.html').is_file())
            self.assertTrue((html_dest / 'xhtml_no_chunks' / 'index.html').is_file())
            self.assertEqual(
                find_marker_entries(html_dest), [],
                'ownership marker leaked into build-selected-formats.sh HTML output',
            )
            for dir_name in ('xhtml_section_chunks', 'xhtml_no_chunks'):
                built_dir = checkout / 'build' / dir_name
                self.assertEqual(
                    find_marker_entries(built_dir), [],
                    f'ownership marker should not sit inside {built_dir}',
                )
                ext_rec = checkout / 'build' / '.cll-owned' / dir_name
                self.assertTrue(ext_rec.is_file(), f'missing external record {ext_rec}')
                rec_text = ext_rec.read_text(encoding='utf-8').splitlines()
                self.assertIn('generated-by=scripts/Makefile', rec_text)
                self.assertIn(f'realpath={built_dir.resolve()}', rec_text)
                st = built_dir.stat()
                self.assertIn(f'dev_ino={st.st_dev}:{st.st_ino}', rec_text)

            # Also verify Makefile's copydir and covcopydir archives contain no marker files,
            # and that `make clean` preserves .cll-owned while `make realclean` removes it.
            archive_out = work / 'archive-copy'
            res_arch = subprocess.run(
                ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                 f'PWD={checkout}', 'builddir=build', 'ALLOW_OUTSIDE_BUILDDIR=yes',
                 'chapters=chapters/01.xml', 'offline=no', *old_flags,
                 f'copydir={archive_out}', 'xhtml_sections', 'xhtml_nochunks'],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_arch.returncode, 0, res_arch.stdout + '\n' + res_arch.stderr)
            self.assertEqual(find_marker_entries(archive_out), [])

            cov_out = work / 'cov-copy'
            res_cov = subprocess.run(
                ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                 f'PWD={checkout}', 'builddir=build', 'ALLOW_OUTSIDE_BUILDDIR=yes',
                 'chapters=chapters/01.xml', 'offline=no', *old_flags,
                 f'covcopydir={cov_out}', '-o', 'clean', 'coverage'],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_cov.returncode, 0, res_cov.stdout + '\n' + res_cov.stderr)
            self.assertEqual(find_marker_entries(cov_out), [])

            res_clean = subprocess.run(
                ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                 f'PWD={checkout}', 'builddir=build', 'chapters=chapters/01.xml', 'clean'],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_clean.returncode, 0, res_clean.stdout + '\n' + res_clean.stderr)
            self.assertFalse((checkout / 'build' / '.cll-owned').exists())
            self.assertFalse((checkout / 'build' / 'xhtml_no_chunks').exists())
            self.assertFalse((checkout / 'build' / 'xhtml_section_chunks').exists())

            res_realclean = subprocess.run(
                ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                 f'PWD={checkout}', 'builddir=build', 'chapters=chapters/01.xml', 'realclean'],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_realclean.returncode, 0,
                             res_realclean.stdout + '\n' + res_realclean.stderr)
            self.assertFalse((checkout / 'build' / '.cll-owned').exists())

    def test_stale_external_record_does_not_cover_replaced_renamed_or_linked_folder(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated failure" >&2\nexit 7\n'

            # Seed an authentic owned build directory via a normal run of scripts/diff_official.
            bdir_seed = work / 'stale-seed-build'
            shutil.copytree(ctx['builddir'], bdir_seed)
            res_seed = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_seed)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res_seed.returncode, 0, res_seed.stdout + '\n' + res_seed.stderr)
            for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                self.assertFalse((bdir_seed / slot / '.cll-generated').exists())
                self.assertTrue((bdir_seed / '.cll-owned' / slot).is_file())

            for mode_idx, (mode_label, stub_body) in enumerate((
                ('pass-path', orig_stub),
                ('fail-path', failing_stub),
            )):
                (ctx['new_tree'] / 'cll_build').write_text(stub_body, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)

                # 1. Replaced directory (new inode at same path, holding only .html so
                #    accidental fallthrough to legacy upgrade would have wiped it).
                bdir_rep = work / f'stale-replaced-{mode_idx}'
                shutil.copytree(bdir_seed, bdir_rep)
                # Refresh records to match bdir_rep's inodes first, then replace one folder.
                for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                    st = (bdir_rep / slot).stat()
                    (bdir_rep / '.cll-owned' / slot).write_text(
                        f'generated-by=scripts/diff_official\n'
                        f'realpath={(bdir_rep / slot).resolve()}\n'
                        f'dev_ino={st.st_dev}:{st.st_ino}\n',
                        encoding='utf-8',
                    )
                moved_orig = work / f'moved-orig-official-{mode_idx}'
                os.rename(bdir_rep / 'diff_from_official', moved_orig)
                (bdir_rep / 'diff_from_official').mkdir()
                user_html = bdir_rep / 'diff_from_official' / 'user-notes.html'
                user_html.write_text('<html>keep user html</html>\n', encoding='utf-8')
                res_rep = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_rep)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_rep.returncode, 0, mode_label)
                self.assertIn('diff_from_official', res_rep.stderr)
                self.assertIn('move or delete', res_rep.stderr)
                self.assertEqual(
                    user_html.read_text(encoding='utf-8'),
                    '<html>keep user html</html>\n',
                )

                # 2. User-renamed sibling folder onto managed name while external record exists.
                bdir_ren = work / f'stale-renamed-{mode_idx}'
                shutil.copytree(bdir_seed, bdir_ren)
                for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                    st = (bdir_ren / slot).stat()
                    (bdir_ren / '.cll-owned' / slot).write_text(
                        f'generated-by=scripts/diff_official\n'
                        f'realpath={(bdir_ren / slot).resolve()}\n'
                        f'dev_ino={st.st_dev}:{st.st_ino}\n',
                        encoding='utf-8',
                    )
                user_saved = bdir_ren / 'my_saved_work'
                user_saved.mkdir()
                (user_saved / 'important.html').write_text('saved!\n', encoding='utf-8')
                os.rename(bdir_ren / 'diff_from_uncll', work / f'moved-uncll-{mode_idx}')
                os.rename(user_saved, bdir_ren / 'diff_from_uncll')
                res_ren = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_ren)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_ren.returncode, 0, mode_label)
                self.assertIn('diff_from_uncll', res_ren.stderr)
                self.assertIn('move or delete', res_ren.stderr)
                self.assertEqual(
                    (bdir_ren / 'diff_from_uncll' / 'important.html').read_text(encoding='utf-8'),
                    'saved!\n',
                )

                # 3. Symlink at managed path pointing to the moved original owned directory
                #    (same target dev:ino, verifying links are refused even when target inode matches).
                bdir_lnk = work / f'stale-linked-{mode_idx}'
                shutil.copytree(bdir_seed, bdir_lnk)
                for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                    st = (bdir_lnk / slot).stat()
                    (bdir_lnk / '.cll-owned' / slot).write_text(
                        f'generated-by=scripts/diff_official\n'
                        f'realpath={(bdir_lnk / slot).resolve()}\n'
                        f'dev_ino={st.st_dev}:{st.st_ino}\n',
                        encoding='utf-8',
                    )
                moved_prev = work / f'moved-prev-{mode_idx}'
                os.rename(bdir_lnk / 'diff_from_previous', moved_prev)
                (moved_prev / 'keep-moved.txt').write_text('intact\n', encoding='utf-8')
                (bdir_lnk / 'diff_from_previous').symlink_to(moved_prev)
                res_lnk = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_lnk)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_lnk.returncode, 0, mode_label)
                self.assertIn('diff_from_previous', res_lnk.stderr)
                self.assertIn('move or delete', res_lnk.stderr)
                self.assertEqual(
                    (moved_prev / 'keep-moved.txt').read_text(encoding='utf-8'),
                    'intact\n',
                )

            (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
            (ctx['new_tree'] / 'cll_build').chmod(0o755)

            # 4. scripts/diff_upstream: stale build/.cll-owned/upstream-tree record does not
            #    cover a replaced build/upstream-tree clone (even with matching origin and clean status).
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })
            upstream_src = work / 'stale-up-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UP').write_text('v1\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UP'], env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'u1'],
                           env=git_env, check=True)
            caller = self._make_caller_for_diff_upstream(work, 'stale-up-caller')
            ext_up = work / 'stale-up-build'
            ext_up.mkdir()
            (caller / 'build').symlink_to(ext_up)
            stub_eng = work / 'stale-up-podman'
            stub_eng.write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "--version" ]; then echo "podman version 99"; exit 0; fi\n'
                'if [ "${1:-}" = "info" ] || [ "${1:-}" = "image" ] || [ "${1:-}" = "inspect" ]; then exit 0; fi\n'
                'cmd="${*: -1}"\n'
                'case "$cmd" in\n'
                '  *"cll_build -n -T xhtml_nochunks"*)\n'
                '    scripts/cll-owned-dir.sh prepare --root build --write-owner scripts/Makefile --owner scripts/Makefile --owner scripts/diff_upstream build/xhtml_no_chunks\n'
                '    printf "<html><body/></html>\\n" > build/xhtml_no_chunks/index.html\n'
                '    touch build/xhtml_no_chunks.done ;;\n'
                '  *"diff_official --only"*)\n'
                '    scripts/cll-owned-dir.sh prepare --root build --write-owner scripts/diff_official --owner scripts/diff_official --owner scripts/diff_upstream build/diff_from_upstream\n'
                '    printf "<html><body>d</body></html>\\n" > build/diff_from_upstream/difference.html\n'
                '    printf "<html><body>p</body></html>\\n" > build/diff_from_upstream/difference_prefixed.html ;;\n'
                'esac\n'
                'exit 0\n',
                encoding='utf-8',
            )
            stub_eng.chmod(0o755)
            up_env = dict(_clean_git_env(), CONTAINER_BIN=str(stub_eng))
            res_up_init = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=up_env, capture_output=True, text=True,
            )
            self.assertEqual(res_up_init.returncode, 0,
                             res_up_init.stdout + '\n' + res_up_init.stderr)
            self.assertTrue((ext_up / '.cll-owned' / 'upstream-tree').is_file())
            os.rename(ext_up / 'upstream-tree', work / 'moved-upstream-tree')
            subprocess.run(
                ['git', 'clone', '-q', str(upstream_src.resolve()), str(ext_up / 'upstream-tree')],
                env=git_env, check=True,
            )
            subprocess.run(
                ['git', '-C', str(ext_up / 'upstream-tree'), 'checkout', '-q', '-b', 'my-local-branch'],
                env=git_env, check=True,
            )
            snap_replaced = self._snapshot_git_repo(ext_up / 'upstream-tree')
            res_up_stale = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=up_env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_up_stale.returncode, 0)
            self.assertIn('upstream-tree', res_up_stale.stderr)
            self.assertIn('move or delete', res_up_stale.stderr)
            self.assertEqual(self._snapshot_git_repo(ext_up / 'upstream-tree'), snap_replaced)

    def test_diff_upstream_and_diff_official_succeed_after_make_clean(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })

            upstream_src = work / 'clean-up-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UP').write_text('upstream-v1\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UP'], env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'u1'],
                           env=git_env, check=True)

            caller = self._make_caller_for_diff_upstream(work, 'clean-up-caller')
            shutil.copy2(ROOT / 'scripts' / 'Makefile', caller / 'scripts' / 'Makefile')
            (caller / 'dtd').symlink_to(ROOT / 'dtd')
            (caller / 'assets').mkdir()
            (caller / 'assets' / 'css').mkdir()
            (caller / 'assets' / 'fonts').mkdir()
            (caller / 'assets' / 'media').mkdir()

            ext_build = work / 'clean-up-ext-build'
            ext_build.mkdir()
            (caller / 'build').symlink_to(ext_build)

            stub_eng = work / 'clean-up-podman'
            stub_eng.write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "--version" ]; then echo "podman version 99"; exit 0; fi\n'
                'if [ "${1:-}" = "info" ] || [ "${1:-}" = "image" ] || [ "${1:-}" = "inspect" ]; then exit 0; fi\n'
                'cmd="${*: -1}"\n'
                'case "$cmd" in\n'
                '  *"cll_build -n -T xhtml_nochunks"*)\n'
                '    scripts/cll-owned-dir.sh prepare --root build --write-owner scripts/Makefile --owner scripts/Makefile --owner scripts/diff_upstream build/xhtml_no_chunks\n'
                '    printf "<html><body/></html>\\n" > build/xhtml_no_chunks/index.html\n'
                '    touch build/xhtml_no_chunks.done ;;\n'
                '  *"diff_official --only"*)\n'
                '    scripts/cll-owned-dir.sh prepare --root build --write-owner scripts/diff_official --owner scripts/diff_official --owner scripts/diff_upstream build/diff_from_upstream\n'
                '    printf "<html><body>d</body></html>\\n" > build/diff_from_upstream/difference.html\n'
                '    printf "<html><body>p</body></html>\\n" > build/diff_from_upstream/difference_prefixed.html ;;\n'
                'esac\n'
                'exit 0\n',
                encoding='utf-8',
            )
            stub_eng.chmod(0o755)
            up_env = dict(_clean_git_env(), CONTAINER_BIN=str(stub_eng), PWD=str(caller))

            # 1. Initial diff_upstream succeeds and populates build/.cll-owned/*.
            res_first = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=up_env, capture_output=True, text=True,
            )
            self.assertEqual(res_first.returncode, 0,
                             res_first.stdout + '\n' + res_first.stderr)
            self.assertTrue((ext_build / 'upstream-tree' / '.git' / 'HEAD').is_file())
            self.assertTrue((ext_build / '.cll-owned' / 'upstream-tree').is_file())
            self.assertTrue((ext_build / 'diff_from_upstream' / 'difference.html').is_file())
            self.assertTrue((ext_build / '.cll-owned' / 'diff_from_upstream').is_file())

            # 2. make clean, realclean, and coverage (through clean) retire recorded
            #    folders and .cll-owned so a subsequent diff_upstream succeeds cleanly.
            (ext_build / 'xml' / 'docbook-xsl-1.78.1' / 'xhtml5').mkdir(parents=True, exist_ok=True)
            for target_name, extra_args in (
                ('clean', ()),
                ('realclean', ()),
                ('coverage', ('-o', 'xhtml_nochunks', '-o', 'pdf')),
            ):
                res_cln = subprocess.run(
                    ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                     f'PWD={caller}', 'builddir=build', 'chapters=chapters/01.xml',
                     *extra_args, target_name],
                    cwd=caller, env=up_env, capture_output=True, text=True,
                )
                self.assertEqual(res_cln.returncode, 0,
                                 f'{target_name}: {res_cln.stdout}\n{res_cln.stderr}')
                no_owned_after_clean = not (ext_build / '.cll-owned').exists()
                no_uptree_after_clean = not (ext_build / 'upstream-tree').exists()
                no_diff_after_clean = not (ext_build / 'diff_from_upstream').exists()

                res_after = subprocess.run(
                    ['bash', str(caller / 'scripts' / 'diff_upstream'),
                     '-u', str(upstream_src), '-r', 'main'],
                    cwd=caller, env=up_env, capture_output=True, text=True,
                )
                self.assertEqual(
                    res_after.returncode, 0,
                    f'after {target_name}: {res_after.stdout}\n{res_after.stderr}',
                )
                self.assertTrue(no_owned_after_clean, f'.cll-owned remained after {target_name}')
                self.assertTrue(no_uptree_after_clean, f'upstream-tree remained after {target_name}')
                self.assertTrue(no_diff_after_clean, f'diff_from_upstream remained after {target_name}')
                self.assertTrue((ext_build / 'upstream-tree' / '.git' / 'HEAD').is_file())
                self.assertTrue((ext_build / '.cll-owned' / 'upstream-tree').is_file())
                self.assertTrue((ext_build / 'diff_from_upstream' / 'difference.html').is_file())

            # 3. Also verify diff_official -> make clean -> rebuild -> diff_official succeeds.
            off_work = work / 'off-clean-ctx'
            off_work.mkdir()
            ctx = self._make_synthetic_repo_and_tree(off_work)
            for hname in ('Makefile', 'cll-owned-dir.sh', 'safe-rm-tree.sh', 'check-no-git-tree.sh', 'check-build-subdir.sh', 'prepare-docbook-xsl.sh', 'sync-build-xml.sh'):
                shutil.copy2(ROOT / 'scripts' / hname, ctx['new_tree'] / 'scripts' / hname)
            (ctx['new_tree'] / 'dtd').symlink_to(ROOT / 'dtd')
            for sub in ('css', 'fonts', 'media'):
                (ctx['new_tree'] / 'assets' / sub).mkdir(parents=True, exist_ok=True)
            off_env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                off_env.pop(var, None)
            off_env['PWD'] = str(ctx['new_tree'])
            res_off1 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir'])],
                env=off_env, capture_output=True, text=True,
            )
            self.assertEqual(res_off1.returncode, 0, res_off1.stdout + '\n' + res_off1.stderr)
            res_off_clean = subprocess.run(
                ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                 f"PWD={ctx['new_tree']}", f"builddir={ctx['builddir']}",
                 'ALLOW_OUTSIDE_BUILDDIR=yes', 'chapters=chapters/01.xml', 'clean'],
                cwd=ctx['new_tree'], env=off_env, capture_output=True, text=True,
            )
            self.assertEqual(res_off_clean.returncode, 0,
                             res_off_clean.stdout + '\n' + res_off_clean.stderr)
            self.assertFalse((ctx['builddir'] / '.cll-owned').exists())
            self.assertFalse((ctx['builddir'] / 'diff_from_official').exists())
            # Restore rendered book HTML after clean, then rerun diff_official.
            (ctx['builddir'] / 'xhtml_no_chunks').mkdir(parents=True, exist_ok=True)
            (ctx['builddir'] / 'xhtml_no_chunks' / 'index.html').write_text(
                '<html><body/></html>\n', encoding='utf-8',
            )
            res_off2 = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['builddir'])],
                env=off_env, capture_output=True, text=True,
            )
            self.assertEqual(res_off2.returncode, 0, res_off2.stdout + '\n' + res_off2.stderr)

            # 4. G1: Explicitly nested build folder (--builddir build/preview under a
            #    symlinked build -> external scratch) and coverage subfolder
            #    (--builddir build/coverage) must have their records and recorded
            #    folders retired before the parent recursive file sweep runs.
            ext_nested_scratch = work / 'nested-ext-scratch'
            ext_nested_scratch.mkdir()
            if (ctx['new_tree'] / 'build').exists() or (ctx['new_tree'] / 'build').is_symlink():
                shutil.rmtree(ctx['new_tree'] / 'build')
            (ctx['new_tree'] / 'build').symlink_to(ext_nested_scratch)

            for rel_bdir, clean_bdir in (
                ('build/preview', 'build/preview'),
                ('build/coverage', 'build/coverage'),
                ('build/preview', 'build'),
                ('build/coverage', 'build'),
            ):
                bdir_abs = ctx['new_tree'] / rel_bdir
                (bdir_abs / 'xhtml_no_chunks').mkdir(parents=True, exist_ok=True)
                (bdir_abs / 'xhtml_no_chunks' / 'index.html').write_text(
                    '<html><body/></html>\n', encoding='utf-8',
                )
                res_n1 = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_abs)],
                    cwd=ctx['new_tree'], env=off_env, capture_output=True, text=True,
                )
                self.assertEqual(
                    res_n1.returncode, 0,
                    f'{rel_bdir} first: {res_n1.stdout}\n{res_n1.stderr}',
                )
                for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                    self.assertTrue((bdir_abs / '.cll-owned' / slot).is_file(), rel_bdir)
                    self.assertTrue((bdir_abs / slot / 'difference.html').is_file(), rel_bdir)

                res_n_clean = subprocess.run(
                    ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                     f"PWD={ctx['new_tree']}", f'builddir={clean_bdir}',
                     'chapters=chapters/01.xml', 'clean'],
                    cwd=ctx['new_tree'], env=off_env, capture_output=True, text=True,
                )
                self.assertEqual(
                    res_n_clean.returncode, 0,
                    f'{rel_bdir} clean: {res_n_clean.stdout}\n{res_n_clean.stderr}',
                )
                no_nested_reg = not (bdir_abs / '.cll-owned').exists()
                no_nested_slots = all(
                    not (bdir_abs / s).exists()
                    for s in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous')
                )

                (bdir_abs / 'xhtml_no_chunks').mkdir(parents=True, exist_ok=True)
                (bdir_abs / 'xhtml_no_chunks' / 'index.html').write_text(
                    '<html><body/></html>\n', encoding='utf-8',
                )
                res_n2 = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_abs)],
                    cwd=ctx['new_tree'], env=off_env, capture_output=True, text=True,
                )
                self.assertEqual(
                    res_n2.returncode, 0,
                    f'{rel_bdir} after clean: {res_n2.stdout}\n{res_n2.stderr}',
                )
                self.assertTrue(no_nested_reg, f'{rel_bdir}: .cll-owned survived clean')
                self.assertTrue(
                    no_nested_slots,
                    f'{rel_bdir}: recorded diff_from_* folders were left behind as empty skeletons',
                )
                for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                    self.assertTrue((bdir_abs / '.cll-owned' / slot).is_file(), rel_bdir)
                    self.assertTrue((bdir_abs / slot / 'difference.html').is_file(), rel_bdir)

    def test_remove_subcommand_renamed_to_remove_unchecked_and_unused_in_comparisons(self):
        helper = ROOT / 'scripts' / 'cll-owned-dir.sh'
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            bdir = work / 'bdir'
            bdir.mkdir()
            slot = bdir / 'unowned_slot'
            slot.mkdir()
            (slot / 'notes.txt').write_text('keep\n', encoding='utf-8')

            # Old ambiguous `remove` subcommand must be rejected without touching the folder.
            res_old = subprocess.run(
                ['bash', str(helper), 'remove', '--root', str(bdir), str(slot)],
                capture_output=True, text=True,
            )
            self.assertNotEqual(res_old.returncode, 0, 'cll-owned-dir.sh remove unexpectedly succeeded')
            self.assertEqual((slot / 'notes.txt').read_text(encoding='utf-8'), 'keep\n')

            helper_text = helper.read_text(encoding='utf-8')
            self.assertIn('remove-unchecked', helper_text)
            self.assertIn('#532', helper_text)

            for comp_script in (DIFF_OFFICIAL, ROOT / 'scripts' / 'diff_upstream'):
                comp_text = comp_script.read_text(encoding='utf-8')
                self.assertNotIn('remove-unchecked', comp_text, str(comp_script))
                self.assertNotRegex(
                    comp_text,
                    r'(?:owned_dir_helper|cll-owned-dir\.sh)["\']?\s+remove(?:\s|$)',
                    str(comp_script),
                )

            # Also verify diff_upstream failed initial clone cleans up via checked clear-if-exists
            # and leaves no orphaned build/.cll-owned/upstream-tree record.
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })
            upstream_src = work / 'fail-clone-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UP').write_text('u\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UP'], env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'u1'],
                           env=git_env, check=True)
            caller = self._make_caller_for_diff_upstream(work, 'fail-clone-caller')
            ext_b = work / 'fail-clone-build'
            ext_b.mkdir()
            (caller / 'build').symlink_to(ext_b)
            stub_eng = work / 'fail-clone-podman'
            stub_eng.write_text('#!/bin/bash\nexit 0\n', encoding='utf-8')
            stub_eng.chmod(0o755)
            res_fail_clone = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'nonexistent-branch-511'],
                cwd=caller, env=dict(_clean_git_env(), CONTAINER_BIN=str(stub_eng)),
                capture_output=True, text=True,
            )
            self.assertNotEqual(res_fail_clone.returncode, 0)
            self.assertFalse((ext_b / 'upstream-tree').exists())
            self.assertFalse((ext_b / '.cll-owned' / 'upstream-tree').exists())

    def test_round9_incremental_html_upgrade_removes_old_in_folder_markers(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            checkout, run_env, old_flags, xmlto_log = self._setup_makefile_html_checkout(work)
            run_env = dict(run_env, CLL_BUILD_VERSION='colojban-1.3.7+pin')

            # Simulate Round 9 (07630b3c) Makefile output with current render stamps:
            # 2-line xhtml_*_chunks.driver (without owned-dir-v2), in-folder .cll-generated
            # inside build/xhtml_*_chunks, and no external build/.cll-owned/* records.
            current_mk = (checkout / 'scripts' / 'Makefile').read_text(encoding='utf-8')
            r9_mk = current_mk.replace(' "owned-dir-v2"', '')
            r9_mk = re.sub(
                r'(?:\t# Unchecked clear[^\n]*\n)?'
                r'\tscripts/cll-owned-dir\.sh remove(?:-unchecked)? --root "\$\(builddir\)" "\$\(builddir\)/xhtml_\$\*_chunks"\n'
                r'\tscripts/cll-owned-dir\.sh create --root "\$\(builddir\)" --label "HTML build folder" --write-owner scripts/Makefile "\$\(builddir\)/xhtml_\$\*_chunks"',
                '\t$(SAFE_RM_TREE) --root "$(builddir)" "$(builddir)/xhtml_$*_chunks"\n'
                '\tmkdir -p $(builddir)/xhtml_$*_chunks\n'
                '\tprintf \'generated-by=scripts/Makefile\\\\n\' > $(builddir)/xhtml_$*_chunks/.cll-generated',
                r9_mk,
                count=1,
            )
            self.assertNotEqual(r9_mk, current_mk, 'failed to construct Round 9 Makefile fixture')
            (checkout / 'scripts' / 'Makefile').write_text(r9_mk, encoding='utf-8')

            r9_out = work / 'round9-selected'
            res_r9 = subprocess.run(
                ['bash', 'scripts/build-selected-formats.sh', 'html', str(r9_out)],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_r9.returncode, 0, res_r9.stdout + '\n' + res_r9.stderr)
            self.assertTrue((checkout / 'build' / 'xhtml_section_chunks' / '.cll-generated').is_file())
            self.assertTrue((checkout / 'build' / 'xhtml_no_chunks' / '.cll-generated').is_file())

            # Upgrade scripts/Makefile in place without touching any source input or clearing build/.
            (checkout / 'scripts' / 'Makefile').write_text(current_mk, encoding='utf-8')
            xmlto_log.write_text('', encoding='utf-8')

            def find_marker_entries(base: Path) -> list:
                found = []
                for root_dir, dirnames, filenames in os.walk(base):
                    for name in (*dirnames, *filenames):
                        if name in ('.cll-generated', '.cll-owned'):
                            found.append(str((Path(root_dir) / name).relative_to(base)))
                return sorted(found)

            inc_out = work / 'incremental-selected'
            res_inc = subprocess.run(
                ['bash', 'scripts/build-selected-formats.sh', 'html', str(inc_out)],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_inc.returncode, 0, res_inc.stdout + '\n' + res_inc.stderr)
            self.assertEqual(
                find_marker_entries(inc_out / 'html'), [],
                'Round 9 .cll-generated marker leaked on incremental build-selected-formats.sh copy',
            )
            for dir_name in ('xhtml_section_chunks', 'xhtml_no_chunks'):
                self.assertEqual(find_marker_entries(checkout / 'build' / dir_name), [])
                self.assertTrue((checkout / 'build' / '.cll-owned' / dir_name).is_file())

            arch_out = work / 'incremental-archive'
            res_arch = subprocess.run(
                ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                 f'PWD={checkout}', 'builddir=build', 'ALLOW_OUTSIDE_BUILDDIR=yes',
                 'chapters=chapters/01.xml', 'offline=no', *old_flags,
                 f'copydir={arch_out}', 'xhtml_sections', 'xhtml_nochunks'],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_arch.returncode, 0, res_arch.stdout + '\n' + res_arch.stderr)
            self.assertEqual(find_marker_entries(arch_out), [])

            # A second incremental run right after migration must not re-render via xmlto.
            xmlto_log.write_text('', encoding='utf-8')
            inc_out_2 = work / 'incremental-selected-second'
            res_inc_2 = subprocess.run(
                ['bash', 'scripts/build-selected-formats.sh', 'html', str(inc_out_2)],
                cwd=checkout, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_inc_2.returncode, 0, res_inc_2.stdout + '\n' + res_inc_2.stderr)
            self.assertEqual(xmlto_log.read_text(encoding='utf-8'), '')
            self.assertEqual(find_marker_entries(inc_out_2 / 'html'), [])

    def test_empty_unrecorded_folder_adopted_link_and_mount_refused_and_legacy_clean_order(self):
        helper = ROOT / 'scripts' / 'cll-owned-dir.sh'
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            for hname in ('Makefile', 'cll-owned-dir.sh', 'safe-rm-tree.sh', 'check-no-git-tree.sh', 'check-build-subdir.sh', 'prepare-docbook-xsl.sh', 'sync-build-xml.sh'):
                shutil.copy2(ROOT / 'scripts' / hname, ctx['new_tree'] / 'scripts' / hname)
            (ctx['new_tree'] / 'dtd').symlink_to(ROOT / 'dtd')
            for sub in ('css', 'fonts', 'media'):
                (ctx['new_tree'] / 'assets' / sub).mkdir(parents=True, exist_ok=True)

            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)
            env['PWD'] = str(ctx['new_tree'])

            # 1. Empty unrecorded real directory is adopted by check (writing its external
            #    record) and cleared/replaced cleanly by diff_official.
            bdir_adopt = work / 'adopt-empty-bdir'
            shutil.copytree(ctx['builddir'], bdir_adopt)
            empty_slot = bdir_adopt / 'diff_from_official'
            empty_slot.mkdir()
            res_chk = subprocess.run(
                ['bash', str(helper), 'check', '--root', str(bdir_adopt),
                 '--allow-legacy-diff-output', '--owner', 'scripts/diff_official',
                 str(empty_slot)],
                capture_output=True, text=True,
            )
            self.assertEqual(res_chk.returncode, 0, res_chk.stdout + '\n' + res_chk.stderr)
            rec_adopt = bdir_adopt / '.cll-owned' / 'diff_from_official'
            self.assertTrue(rec_adopt.is_file(), 'check did not write ownership record on adoption')
            rec_lines = rec_adopt.read_text(encoding='utf-8').splitlines()
            self.assertIn('generated-by=scripts/diff_official', rec_lines)
            self.assertIn(f'realpath={empty_slot.resolve()}', rec_lines)
            st_empty = empty_slot.stat()
            self.assertIn(f'dev_ino={st_empty.st_dev}:{st_empty.st_ino}', rec_lines)

            bdir_adopt_all = work / 'adopt-empty-all'
            shutil.copytree(ctx['builddir'], bdir_adopt_all)
            for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                (bdir_adopt_all / slot).mkdir()
            res_adopt_run = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_adopt_all)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(
                res_adopt_run.returncode, 0,
                res_adopt_run.stdout + '\n' + res_adopt_run.stderr,
            )
            for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                self.assertTrue((bdir_adopt_all / '.cll-owned' / slot).is_file())
                self.assertTrue((bdir_adopt_all / slot / 'difference.html').is_file())

            # 2. Empty folder that is a symbolic link is refused (no record written, target intact).
            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated failure" >&2\nexit 7\n'
            for mode_idx, stub_body in enumerate((orig_stub, failing_stub)):
                (ctx['new_tree'] / 'cll_build').write_text(stub_body, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)
                bdir_link = work / f'empty-link-bdir-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_link)
                outside_empty = work / f'outside-empty-target-{mode_idx}'
                outside_empty.mkdir()
                (bdir_link / 'diff_from_official').symlink_to(outside_empty)

                res_lnk_chk = subprocess.run(
                    ['bash', str(helper), 'check', '--root', str(bdir_link),
                     '--allow-legacy-diff-output', '--owner', 'scripts/diff_official',
                     str(bdir_link / 'diff_from_official')],
                    capture_output=True, text=True,
                )
                self.assertNotEqual(res_lnk_chk.returncode, 0)
                self.assertIn('symbolic link', res_lnk_chk.stderr)
                self.assertFalse((bdir_link / '.cll-owned' / 'diff_from_official').exists())

                res_lnk_run = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_link)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_lnk_run.returncode, 0)
                self.assertIn('symbolic link', res_lnk_run.stderr)
                self.assertIn('move or delete', res_lnk_run.stderr)
                self.assertTrue(outside_empty.is_dir())
                self.assertTrue((bdir_link / 'diff_from_official').is_symlink())
                self.assertFalse((bdir_link / '.cll-owned' / 'diff_from_official').exists())

            (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
            (ctx['new_tree'] / 'cll_build').chmod(0o755)

            # 3. Empty mount point is refused, stale record over empty folder is refused,
            #    and non-empty unrecorded folder (even a single dotfile) is refused.
            bdir_mnt = work / 'empty-mount-bdir'
            shutil.copytree(ctx['builddir'], bdir_mnt)
            mnt_slot = bdir_mnt / 'diff_from_official'
            mnt_slot.mkdir()
            mnt_shim = work / 'shim-mountpoint'
            mnt_shim.mkdir()
            (mnt_shim / 'mountpoint').write_text(
                '#!/bin/bash\n'
                f'if [ "${{*: -1}}" = "{mnt_slot}" ] || [ "${{*: -1}}" = "{mnt_slot.resolve()}" ]; then\n'
                '  exit 0\n'
                'fi\n'
                'exit 1\n',
                encoding='utf-8',
            )
            (mnt_shim / 'mountpoint').chmod(0o755)
            mnt_env = dict(env, PATH=f"{mnt_shim}{os.pathsep}{env['PATH']}")
            res_mnt = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_mnt)],
                env=mnt_env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_mnt.returncode, 0)
            self.assertIn('mount point', res_mnt.stderr)
            self.assertFalse((bdir_mnt / '.cll-owned' / 'diff_from_official').exists())

            # Stale record + empty replacement directory must still be refused.
            bdir_stale_empty = work / 'stale-empty-bdir'
            shutil.copytree(ctx['builddir'], bdir_stale_empty)
            orig_owned = self._create_owned_slot(
                bdir_stale_empty, 'diff_from_official', 'scripts/diff_official',
            )
            os.rename(orig_owned, work / 'moved-stale-empty')
            (bdir_stale_empty / 'diff_from_official').mkdir()
            res_stale_empty = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_stale_empty)],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_stale_empty.returncode, 0)
            self.assertIn('stale ownership record', res_stale_empty.stderr)

            # Non-empty unrecorded folder with a hidden dotfile must still be refused.
            bdir_hidden = work / 'hidden-unrecorded-bdir'
            shutil.copytree(ctx['builddir'], bdir_hidden)
            (bdir_hidden / 'diff_from_official').mkdir()
            (bdir_hidden / 'diff_from_official' / '.keep').write_text('keep\n', encoding='utf-8')
            res_hidden = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_hidden)],
                env=env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_hidden.returncode, 0)
            self.assertEqual(
                (bdir_hidden / 'diff_from_official' / '.keep').read_text(encoding='utf-8'),
                'keep\n',
            )

            # 4. G2: legacy-then-clean order (old-writer folders cleaned by `make clean`
            #    before first upgrade, leaving empty unrecorded folders, then diff_official).
            bdir_g2 = work / 'g2-legacy-clean-bdir'
            shutil.copytree(ctx['builddir'], bdir_g2)
            if (ctx['new_tree'] / 'build').exists() or (ctx['new_tree'] / 'build').is_symlink():
                if (ctx['new_tree'] / 'build').is_symlink():
                    (ctx['new_tree'] / 'build').unlink()
                else:
                    shutil.rmtree(ctx['new_tree'] / 'build')
            (ctx['new_tree'] / 'build').symlink_to(bdir_g2)
            for slot in ('diff_from_official', 'diff_from_previous'):
                sdir = bdir_g2 / slot
                sdir.mkdir()
                (sdir / 'difference.html').write_text('<html>old</html>\n', encoding='utf-8')
                (sdir / 'difference_prefixed.html').write_text('<html>oldp</html>\n', encoding='utf-8')
                (sdir / 'cll_difference.pdf').write_text('%PDF-old\n', encoding='utf-8')
                (sdir / 'cll_difference_prefixed.pdf').write_text('%PDF-oldp\n', encoding='utf-8')

            res_g2_clean = subprocess.run(
                ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                 f"PWD={ctx['new_tree']}", 'builddir=build',
                 'chapters=chapters/01.xml', 'clean'],
                cwd=ctx['new_tree'], env=env, capture_output=True, text=True,
            )
            self.assertEqual(
                res_g2_clean.returncode, 0,
                res_g2_clean.stdout + '\n' + res_g2_clean.stderr,
            )
            # Clean emptied the unrecorded legacy folders, leaving empty directories.
            self.assertTrue((bdir_g2 / 'diff_from_official').is_dir())
            self.assertEqual(list((bdir_g2 / 'diff_from_official').iterdir()), [])
            self.assertFalse((bdir_g2 / '.cll-owned').exists())

            (bdir_g2 / 'xhtml_no_chunks').mkdir(parents=True, exist_ok=True)
            (bdir_g2 / 'xhtml_no_chunks' / 'index.html').write_text(
                '<html><body/></html>\n', encoding='utf-8',
            )
            res_g2_diff = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(ctx['new_tree'] / 'build')],
                cwd=ctx['new_tree'], env=env, capture_output=True, text=True,
            )
            self.assertEqual(
                res_g2_diff.returncode, 0,
                res_g2_diff.stdout + '\n' + res_g2_diff.stderr,
            )
            for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                self.assertTrue((bdir_g2 / '.cll-owned' / slot).is_file())
                self.assertEqual(
                    sorted(p.name for p in (bdir_g2 / slot).iterdir()),
                    ['difference.html', 'difference_prefixed.html'],
                )

    def _populate_real_legacy_diff_folder(self, sdir: Path, subfolders=('diff_old_xhtml_no_chunks', 'diff_new_xhtml_no_chunks')) -> None:
        sdir.mkdir(parents=True, exist_ok=True)
        (sdir / 'difference.html').write_text('<html><body>old diff</body></html>\n', encoding='utf-8')
        (sdir / 'difference_prefixed.html').write_text('<html><body>old prefixed</body></html>\n', encoding='utf-8')
        (sdir / 'cll_difference.pdf').write_text('%PDF-1.4 old\n', encoding='utf-8')
        (sdir / 'cll_difference_prefixed.pdf').write_text('%PDF-1.4 old prefixed\n', encoding='utf-8')
        for sub in subfolders:
            book = sdir / sub
            (book / 'dtd').mkdir(parents=True, exist_ok=True)
            (book / 'media').mkdir(parents=True, exist_ok=True)
            (book / 'assets' / 'css').mkdir(parents=True, exist_ok=True)
            (book / 'assets' / 'scripts').mkdir(parents=True, exist_ok=True)
            (book / 'index.html').write_text('<html><body>copied book</body></html>\n', encoding='utf-8')
            (book / 'final.css').write_text('body { margin: 0; }\n', encoding='utf-8')
            (book / 'dtd' / 'docbook-5.0.dtd').write_text('<!-- dtd -->\n', encoding='utf-8')
            (book / 'media' / 'clip.mp3').write_bytes(b'ID3\x03\x00')
            (book / 'media' / 'clip.ogg').write_bytes(b'OggS\x00')
            (book / 'assets' / 'css' / 'word-cards.css').write_text('.card {}\n', encoding='utf-8')
            (book / 'assets' / 'scripts' / 'words-data.js').write_text('window.CLL_WORDS={};\n', encoding='utf-8')

    def test_full_legacy_old_writer_layout_accepted_and_invalid_variants_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            ctx = self._make_synthetic_repo_and_tree(work)
            env = _clean_git_env()
            for var in ('CLL_BUILD_VERSION', 'CLL_PAGES_REF', 'CLL_DIFF_TOOLS_DIR',
                        'CLL11_SOURCE', 'CLL11_LABEL', 'UNCLL_SOURCE', 'UNCLL_LABEL',
                        'CLL_PREVIOUS_SOURCE', 'CLL_PREVIOUS_LABEL', 'CLL_NEW_LABEL'):
                env.pop(var, None)

            # 1. Acceptance: full old-writer layout (both diff_old_xhtml_no_chunks/ and
            #    diff_new_xhtml_no_chunks/ subfolders with nested HTML/CSS/DTD/MP3/OGG/assets,
            #    plus one-subfolder variant) upgrades cleanly and writes all 3 comparisons.
            bdir_full = work / 'legacy-full-accept'
            shutil.copytree(ctx['builddir'], bdir_full)
            self._populate_real_legacy_diff_folder(bdir_full / 'diff_from_official')
            self._populate_real_legacy_diff_folder(bdir_full / 'diff_from_previous')
            self._populate_real_legacy_diff_folder(
                bdir_full / 'diff_from_uncll', subfolders=('diff_old_xhtml_no_chunks',),
            )

            res_acc = subprocess.run(
                ['bash', str(DIFF_OFFICIAL),
                 '--repo', str(ctx['repo']),
                 '--new-tree', str(ctx['new_tree']),
                 '--builddir', str(bdir_full)],
                env=env, capture_output=True, text=True,
            )
            self.assertEqual(res_acc.returncode, 0, res_acc.stdout + '\n' + res_acc.stderr)
            for slot in ('diff_from_official', 'diff_from_uncll', 'diff_from_previous'):
                self.assertEqual(
                    sorted(p.name for p in (bdir_full / slot).iterdir()),
                    ['difference.html', 'difference_prefixed.html'],
                )
                self.assertTrue((bdir_full / '.cll-owned' / slot).is_file())

            # 2. Refusal cases on the full old layout (both passing and failing render paths):
            #    a) a third subfolder, b) diff_old_xhtml_no_chunks or diff_new_xhtml_no_chunks
            #       as a symbolic link, c) one of those names as a regular file, and
            #       d) an unexpected top-level file.
            orig_stub = (ctx['new_tree'] / 'cll_build').read_text(encoding='utf-8')
            failing_stub = '#!/bin/bash\necho "simulated failure" >&2\nexit 7\n'
            for mode_idx, stub_body in enumerate((orig_stub, failing_stub)):
                (ctx['new_tree'] / 'cll_build').write_text(stub_body, encoding='utf-8')
                (ctx['new_tree'] / 'cll_build').chmod(0o755)

                # 2a. Third subfolder at top level.
                bdir_third = work / f'legacy-third-sub-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_third)
                self._populate_real_legacy_diff_folder(bdir_third / 'diff_from_official')
                third_sub = bdir_third / 'diff_from_official' / 'extra_subfolder'
                third_sub.mkdir()
                (third_sub / 'keep.txt').write_text('keep\n', encoding='utf-8')
                res_third = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_third)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_third.returncode, 0)
                self.assertIn('extra_subfolder', res_third.stderr)
                self.assertIn('move or delete', res_third.stderr)
                self.assertEqual((third_sub / 'keep.txt').read_text(encoding='utf-8'), 'keep\n')

                # 2b. One of the two allowed subfolder names as a symbolic link.
                for link_idx, link_name in enumerate(('diff_old_xhtml_no_chunks', 'diff_new_xhtml_no_chunks')):
                    bdir_sublink = work / f'legacy-sublink-{mode_idx}-{link_idx}'
                    shutil.copytree(ctx['builddir'], bdir_sublink)
                    other_sub = (
                        'diff_new_xhtml_no_chunks'
                        if link_name == 'diff_old_xhtml_no_chunks'
                        else 'diff_old_xhtml_no_chunks'
                    )
                    self._populate_real_legacy_diff_folder(
                        bdir_sublink / 'diff_from_official', subfolders=(other_sub,),
                    )
                    outside_book = work / f'outside-book-{mode_idx}-{link_idx}'
                    outside_book.mkdir()
                    (outside_book / 'keep-book.html').write_text('keep\n', encoding='utf-8')
                    (bdir_sublink / 'diff_from_official' / link_name).symlink_to(outside_book)
                    res_sublink = subprocess.run(
                        ['bash', str(DIFF_OFFICIAL),
                         '--repo', str(ctx['repo']),
                         '--new-tree', str(ctx['new_tree']),
                         '--builddir', str(bdir_sublink)],
                        env=env, capture_output=True, text=True,
                    )
                    self.assertNotEqual(res_sublink.returncode, 0)
                    self.assertIn(link_name, res_sublink.stderr)
                    self.assertIn('symbolic link', res_sublink.stderr)
                    self.assertIn('move or delete', res_sublink.stderr)
                    self.assertEqual(
                        (outside_book / 'keep-book.html').read_text(encoding='utf-8'), 'keep\n',
                    )

                # 2c. Allowed subfolder name as a regular file instead of a directory.
                bdir_file_as_sub = work / f'legacy-filesub-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_file_as_sub)
                self._populate_real_legacy_diff_folder(
                    bdir_file_as_sub / 'diff_from_official', subfolders=('diff_new_xhtml_no_chunks',),
                )
                (bdir_file_as_sub / 'diff_from_official' / 'diff_old_xhtml_no_chunks').write_text(
                    'not a directory\n', encoding='utf-8',
                )
                res_filesub = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_file_as_sub)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_filesub.returncode, 0)
                self.assertIn('diff_old_xhtml_no_chunks', res_filesub.stderr)
                self.assertIn('move or delete', res_filesub.stderr)

                # 2d. Unexpected top-level file alongside the two subfolders.
                bdir_topfile = work / f'legacy-topfile-{mode_idx}'
                shutil.copytree(ctx['builddir'], bdir_topfile)
                self._populate_real_legacy_diff_folder(bdir_topfile / 'diff_from_official')
                (bdir_topfile / 'diff_from_official' / 'notes.txt').write_text(
                    'keep note\n', encoding='utf-8',
                )
                res_topfile = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ctx['repo']),
                     '--new-tree', str(ctx['new_tree']),
                     '--builddir', str(bdir_topfile)],
                    env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_topfile.returncode, 0)
                self.assertIn('notes.txt', res_topfile.stderr)
                self.assertIn('move or delete', res_topfile.stderr)
                self.assertEqual(
                    (bdir_topfile / 'diff_from_official' / 'notes.txt').read_text(encoding='utf-8'),
                    'keep note\n',
                )

            (ctx['new_tree'] / 'cll_build').write_text(orig_stub, encoding='utf-8')
            (ctx['new_tree'] / 'cll_build').chmod(0o755)

            # 3. scripts/diff_upstream: old build/diff_from_upstream with the full two-subfolder
            #    layout upgrades automatically, whereas an old unrecorded build/xhtml_no_chunks
            #    met before any new build stays a refusal.
            git_env = _clean_git_env()
            git_env.update({
                'GIT_AUTHOR_NAME': 'Test Bot',
                'GIT_AUTHOR_EMAIL': 'test@example.invalid',
                'GIT_COMMITTER_NAME': 'Test Bot',
                'GIT_COMMITTER_EMAIL': 'test@example.invalid',
            })
            upstream_src = work / 'leg-up-remote'
            upstream_src.mkdir()
            subprocess.run(['git', 'init', '-q', '-b', 'main', str(upstream_src)],
                           env=git_env, check=True)
            (upstream_src / 'UP').write_text('v1\n', encoding='utf-8')
            subprocess.run(['git', '-C', str(upstream_src), 'add', 'UP'], env=git_env, check=True)
            subprocess.run(['git', '-C', str(upstream_src), 'commit', '-q', '-m', 'u1'],
                           env=git_env, check=True)
            caller = self._make_caller_for_diff_upstream(work, 'leg-up-caller')
            stub_eng = work / 'leg-up-podman'
            stub_eng.write_text(
                '#!/bin/bash\n'
                'if [ "${1:-}" = "--version" ]; then echo "podman version 99"; exit 0; fi\n'
                'if [ "${1:-}" = "info" ] || [ "${1:-}" = "image" ] || [ "${1:-}" = "inspect" ]; then exit 0; fi\n'
                'cmd="${*: -1}"\n'
                'case "$cmd" in\n'
                '  *"cll_build -n -T xhtml_nochunks"*)\n'
                '    scripts/cll-owned-dir.sh prepare --root build --write-owner scripts/Makefile --owner scripts/Makefile --owner scripts/diff_upstream build/xhtml_no_chunks\n'
                '    printf "<html><body/></html>\\n" > build/xhtml_no_chunks/index.html\n'
                '    touch build/xhtml_no_chunks.done ;;\n'
                '  *"diff_official --only"*)\n'
                '    scripts/cll-owned-dir.sh prepare --root build --allow-legacy-diff-output --write-owner scripts/diff_official --owner scripts/diff_official --owner scripts/diff_upstream build/diff_from_upstream\n'
                '    printf "<html><body>d</body></html>\\n" > build/diff_from_upstream/difference.html\n'
                '    printf "<html><body>p</body></html>\\n" > build/diff_from_upstream/difference_prefixed.html ;;\n'
                'esac\n'
                'exit 0\n',
                encoding='utf-8',
            )
            stub_eng.chmod(0o755)
            up_env = dict(_clean_git_env(), CONTAINER_BIN=str(stub_eng))

            # 3a. Member 4 stays a refusal: old unrecorded non-empty build/xhtml_no_chunks.
            ext_up_refuse = work / 'leg-up-refuse-xhtml'
            (ext_up_refuse / 'xhtml_no_chunks').mkdir(parents=True)
            (ext_up_refuse / 'xhtml_no_chunks' / 'index.html').write_text('<html/>', encoding='utf-8')
            self._populate_real_legacy_diff_folder(ext_up_refuse / 'diff_from_upstream')
            (caller / 'build').symlink_to(ext_up_refuse)
            res_up_refuse = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=up_env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_up_refuse.returncode, 0)
            self.assertIn('xhtml_no_chunks', res_up_refuse.stderr)
            self.assertIn('move or delete', res_up_refuse.stderr)

            # 3b. Old build/diff_from_upstream with the two subfolders upgrades cleanly
            #     once build/xhtml_no_chunks is either absent or built by the new Makefile.
            ext_up_accept = work / 'leg-up-accept'
            ext_up_accept.mkdir()
            self._populate_real_legacy_diff_folder(ext_up_accept / 'diff_from_upstream')
            (caller / 'build').unlink()
            (caller / 'build').symlink_to(ext_up_accept)
            res_up_accept = subprocess.run(
                ['bash', str(caller / 'scripts' / 'diff_upstream'),
                 '-u', str(upstream_src), '-r', 'main'],
                cwd=caller, env=up_env, capture_output=True, text=True,
            )
            self.assertEqual(
                res_up_accept.returncode, 0,
                res_up_accept.stdout + '\n' + res_up_accept.stderr,
            )
            self.assertEqual(
                sorted(p.name for p in (ext_up_accept / 'diff_from_upstream').iterdir()),
                ['difference.html', 'difference_prefixed.html'],
            )
            self.assertTrue((ext_up_accept / '.cll-owned' / 'diff_from_upstream').is_file())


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
            rel_chapter = 'chapters/01-word-card-chapter.xml'
            abs_chapter = str((new_tree / rel_chapter).resolve())
            build_book = subprocess.run(
                ['bash', './cll_build', '-n', '-t', '-T', 'xhtml_nochunks', rel_chapter],
                cwd=new_tree, env=env, capture_output=True, text=True,
            )
            self.assertEqual(build_book.returncode, 0,
                             build_book.stdout + '\n' + build_book.stderr)
            self.assertFalse((builddir / 'xhtml_no_chunks' / '.cll-generated').exists())
            self.assertTrue((builddir / '.cll-owned' / 'xhtml_no_chunks').is_file())

            for outname, chap_args in (
                ('diff_from_previous', ()),
                ('diff_rel_chapter', ('--chapters', rel_chapter)),
                ('diff_abs_chapter', ('--chapters', abs_chapter)),
            ):
                run_diff = subprocess.run(
                    ['bash', str(DIFF_OFFICIAL),
                     '--repo', str(ROOT),
                     '--new-tree', str(new_tree),
                     '--builddir', str(builddir),
                     '--build-opt', '-t',
                     *chap_args,
                     '--only', str(old_tree), outname, 'v1.3.7'],
                    cwd=ROOT, env=env, capture_output=True, text=True,
                )
                self.assertEqual(run_diff.returncode, 0,
                                 f'{outname}: {run_diff.stdout}\n{run_diff.stderr}')
                self.assertFalse((builddir / 'site_diff').exists(),
                                 'temporary site_diff scratch tree was not cleaned up')
                self.assertEqual(list(builddir.glob('.site_diff.*')), [],
                                 'temporary .site_diff.* scratch tree was not cleaned up')
                verify_comparison_outputs(
                    self, builddir, outname, 'v1.3.7', '1.3.7+fixture',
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
