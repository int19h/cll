#!/usr/bin/env python3
"""Guard that default builds and checks write only under build/ (issue #541).

Modes:
  1. `python3 scripts/test-single-output-folder.py`
     Runs unit tests for `.gitignore` scoping, default and coverage `cll_build`
     runs, sibling Python module imports without `__pycache__`, upgrade safety
     with legacy `xml/docbook-xsl-1.78.1/` and `coverage/build/` folders, and
     detection of reintroduced writes outside `build/` (including a mutated
     `cll_build` that writes outside `build/`).
  2. `python3 scripts/test-single-output-folder.py --check-worktree [REPO]`
     Verifies that `git ls-files -ci --exclude-standard` is empty and that
     `git status --ignored --porcelain` in `REPO` (default `.`) shows no
     untracked, modified, or ignored path other than `build/`.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parent.parent


def clean_git_env() -> dict:
    env = {
        k: v for k, v in os.environ.items()
        if k not in {
            'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_CONFIG',
            'GIT_CONFIG_PARAMETERS', 'GIT_CONFIG_COUNT',
            'GIT_OBJECT_DIRECTORY', 'GIT_DIR', 'GIT_WORK_TREE',
            'GIT_IMPLICIT_WORK_TREE', 'GIT_GRAFT_FILE', 'GIT_INDEX_FILE',
            'GIT_NO_REPLACE_OBJECTS', 'GIT_REPLACE_REF_BASE', 'GIT_PREFIX',
            'GIT_SHALLOW_FILE', 'GIT_COMMON_DIR',
        }
    }
    return env


def check_worktree(repo: Path) -> tuple[bool, str]:
    """Return (ok, message) checking .gitignore and worktree cleanliness."""
    env = clean_git_env()
    ignored_tracked = subprocess.run(
        ['git', '-C', str(repo), 'ls-files', '-ci', '--exclude-standard'],
        env=env, capture_output=True, text=True, check=True,
    ).stdout.splitlines()
    if ignored_tracked:
        return (
            False,
            f"tracked files match .gitignore in {repo}: {', '.join(ignored_tracked)}",
        )

    status_out = subprocess.run(
        ['git', '-C', str(repo), 'status', '--ignored', '--porcelain'],
        env=env, capture_output=True, text=True, check=True,
    ).stdout
    bad_lines = []
    for line in status_out.splitlines():
        if not line:
            continue
        if line == '!! build/':
            continue
        if line == '!! build' and (repo / 'build').is_symlink():
            continue
        bad_lines.append(line)
    if bad_lines:
        return (
            False,
            f"unexpected paths outside build/ in {repo}:\n" + '\n'.join(bad_lines),
        )
    return True, status_out


class SingleOutputFolderTests(unittest.TestCase):
    def test_gitignore_matches_no_tracked_files_and_scopes_root_entries(self):
        env = clean_git_env()
        tracked = subprocess.run(
            ['git', '-C', str(ROOT), 'ls-files', '-ci', '--exclude-standard'],
            env=env, capture_output=True, text=True, check=True,
        ).stdout
        self.assertEqual(tracked, '', f'tracked files match .gitignore:\n{tracked}')

        with tempfile.TemporaryDirectory(prefix='cll-gitignore-') as tmp:
            work = Path(tmp)
            repo = work / 'repo'
            repo.mkdir()
            subprocess.run(['git', 'init', '-q', str(repo)], env=env, check=True)
            shutil.copy2(ROOT / '.gitignore', repo / '.gitignore')
            subprocess.run(['git', '-C', str(repo), 'add', '.gitignore'], env=env, check=True)
            subprocess.run(
                ['git', '-C', str(repo),
                 '-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
                 'commit', '-qm', 'init'],
                env=env, check=True,
            )

            must_ignore = (
                'build/cll.pdf',
                'build/coverage/cll.pdf',
                'build/xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl',
                'node_modules/pkg/index.js',
                '.DS_Store',
                'chapters/.DS_Store',
                '.01.xml.swp',
                'chapters/.01.xml.swo',
                'chapters/01.xml~',
                'chapters/.#01.xml',
                '.idea/workspace.xml',
                'sub/.idea/tasks.xml',
                '.vscode/settings.json',
                '.vs/slnx.sqlite',
            )
            for rel in must_ignore:
                res = subprocess.run(
                    ['git', '-C', str(repo), 'check-ignore', '-q', rel],
                    env=env,
                )
                self.assertEqual(res.returncode, 0, f'expected .gitignore to ignore {rel}')

            must_not_ignore = (
                '.env',
                'coverage/coverage_small_1.xml',
                'coverage/new_coverage.xml',
                'coverage/build/cll.pdf',
                'xml/docbook-xsl-1.78.1.zip',
                'xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl',
                'chapters/build/note.xml',
                'scripts/node_modules/pkg.js',
                '_artifacts/html/index.html',
                'book-assembled.xml',
                'example-report.txt',
                'scripts/__pycache__/safe_rmtree.cpython-312.pyc',
            )
            for rel in must_not_ignore:
                res = subprocess.run(
                    ['git', '-C', str(repo), 'check-ignore', '-q', rel],
                    env=env,
                )
                self.assertEqual(res.returncode, 1, f'expected .gitignore NOT to ignore {rel}')

            # Both a real build/ directory and a root build symlink must stay ignored.
            (repo / 'build').mkdir()
            (repo / 'build' / 'out.txt').write_text('ok\n', encoding='utf-8')
            ok, st = check_worktree(repo)
            self.assertTrue(ok, st)
            self.assertEqual(st, '!! build/\n')

            shutil.rmtree(repo / 'build')
            ext_build = work / 'ext-build'
            ext_build.mkdir()
            (repo / 'build').symlink_to(ext_build, target_is_directory=True)
            ok_sym, st_sym = check_worktree(repo)
            self.assertTrue(ok_sym, st_sym)
            self.assertEqual(st_sym, '!! build\n')

    def _stage_minimal_build_repo(self, work: Path) -> tuple[Path, dict]:
        repo = work / 'checkout'
        repo.mkdir()
        env = clean_git_env()
        env.update({
            'GIT_AUTHOR_NAME': 'Test',
            'GIT_AUTHOR_EMAIL': 'test@example.invalid',
            'GIT_COMMITTER_NAME': 'Test',
            'GIT_COMMITTER_EMAIL': 'test@example.invalid',
        })
        subprocess.run(['git', 'init', '-q', '-b', 'main', str(repo)], env=env, check=True)

        for top_file in ('.gitignore', '.env', 'cll_build'):
            shutil.copy2(ROOT / top_file, repo / top_file)

        (repo / 'scripts').mkdir()
        real_scripts = (
            'Makefile',
            'sync-build-xml.sh',
            'safe-rm-tree.sh',
            'safe_rmtree.py',
            'test-safe-rmtree.py',
            'cll-owned-dir.sh',
            'check-no-git-tree.sh',
            'docbook-index-language.rb',
            'build-version.sh',
            'branding-value.rb',
            'merge.sh',
            'header.xml',
            'partial-references.rb',
            'util.rb',
            'sw.template.js',
        )
        for name in real_scripts:
            shutil.copy2(ROOT / 'scripts' / name, repo / 'scripts' / name)

        def write_exec(path: Path, body: str) -> None:
            path.write_text(body, encoding='utf-8')
            path.chmod(0o755)

        write_exec(repo / 'scripts' / 'record-build-toolchain.sh',
                   '#!/bin/bash\nmkdir -p "$1"\nprintf "ok\\n" > "$1/tools.txt"\n')
        write_exec(repo / 'scripts' / 'install-epubcheck.sh', '#!/bin/bash\nexit 0\n')
        write_exec(repo / 'scripts' / 'update_jbovlaste_xml.sh',
                   '#!/bin/bash\ncp dictionary/all_words.xml "$1/jbovlaste.xml"\n')
        write_exec(repo / 'scripts' / 'generate_glossary.rb',
                   '#!/usr/bin/env ruby\nputs "<glossary xml:id=\\"glossary\\"><title>G</title></glossary>"\n')
        write_exec(repo / 'scripts' / 'xml_preprocess.rb',
                   '#!/usr/bin/env ruby\nprint File.read(ARGV[0])\n')
        write_exec(repo / 'scripts' / 'word_cards.rb',
                   '#!/usr/bin/env ruby\nputs "window.CLL_WORDS = {};"\n')
        (repo / 'scripts' / 'glossary_definition.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'gloss-cells.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'inline_math.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'glossary_mathml.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'mathjax_packages.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'mathjax_require.cjs').write_text('// stub\n', encoding='utf-8')
        (repo / 'scripts' / 'glossary-mathml.cjs').write_text('// stub\n', encoding='utf-8')
        (repo / 'scripts' / 'mathml-signs.cjs').write_text('// stub\n', encoding='utf-8')
        (repo / 'scripts' / 'weasyprint').mkdir()
        (repo / 'scripts' / 'weasyprint' / 'mathjax.cjs').write_text('// stub\n', encoding='utf-8')
        (repo / 'scripts' / 'weasyprint' / 'package.json').write_text('{}\n', encoding='utf-8')
        (repo / 'scripts' / 'weasyprint' / 'package-lock.json').write_text('{}\n', encoding='utf-8')
        (repo / 'scripts' / 'interlinear_reflow.rb').write_text('# stub\n', encoding='utf-8')
        write_exec(repo / 'scripts' / 'interlinear_reflow_css.rb', '#!/usr/bin/env ruby\nexit 0\n')
        write_exec(repo / 'scripts' / 'xhtml_postprocess_cleanup.sh', '#!/bin/bash\nexit 0\n')
        (repo / 'scripts' / 'xhtml_postprocess_cleanup_file.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'html_large_text_breaks.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'html_table_spans.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'html_format.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'html_whitespace_guard.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'html_stylesheet_scan.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'html_link_previews.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'html_example_audio.rb').write_text('# stub\n', encoding='utf-8')
        (repo / 'scripts' / 'example-recordings.tsv').write_text('', encoding='utf-8')
        write_exec(repo / 'scripts' / 'xhtml_postprocess_offline.rb',
                   '#!/usr/bin/env ruby\n'
                   'dir = ARGV.find { |a| File.directory?(a) }\n'
                   'File.write(File.join(dir, "sw.js"), "// sw\\n") if dir\n')
        write_exec(repo / 'scripts' / 'xml_prince_postprocess.rb',
                   '#!/usr/bin/env ruby\nprint File.read(ARGV[0])\n')
        for js in ('prince_check_margins.js', 'prince_shave_index.js', 'prince_check_index.js'):
            (repo / 'scripts' / js).write_text('// stub\n', encoding='utf-8')
        write_exec(repo / 'scripts' / 'check-mathml-output.py', '#!/usr/bin/env python3\nexit(0)\n')

        (repo / 'chapters').mkdir()
        (repo / 'chapters' / '01.xml').write_text(
            '<chapter xml:id="chapter-one"><title>One</title><para>Hello.</para></chapter>\n',
            encoding='utf-8',
        )
        (repo / 'coverage').mkdir()
        shutil.copy2(ROOT / 'coverage' / 'coverage_small_1.xml',
                     repo / 'coverage' / 'coverage_small_1.xml')
        (repo / 'dictionary').mkdir()
        (repo / 'dictionary' / 'all_words.xml').write_text(
            '<dictionary><direction from="lojban" to="English"/></dictionary>\n',
            encoding='utf-8',
        )

        shutil.copytree(ROOT / 'dtd', repo / 'dtd')
        (repo / 'xml').mkdir()
        for item in (ROOT / 'xml').iterdir():
            if item.name == 'docbook-xsl-1.78.1':
                continue
            if item.is_file():
                shutil.copy2(item, repo / 'xml' / item.name)

        for rel in (
            'assets/css/master.css',
            'assets/css/reading.css',
            'assets/css/html-math-font.css',
            'assets/css/html-layout.css',
            'assets/css/print-epub-math-font.css',
            'assets/css/prince.css',
            'assets/css/word-cards.css',
            'assets/css/theme.css',
            'assets/css/forced-colors.css',
            'assets/css/reading-bar.css',
            'assets/scripts/sance-next.js',
            'assets/scripts/offline.js',
            'assets/fonts/linux-libertine/LinLibertine_R.otf',
            'assets/fonts/linux-libertine/LinLibertine_RI.otf',
            'assets/fonts/linux-libertine/LinLibertine_RB.otf',
            'assets/fonts/linux-libertine/LinLibertine_RBI.otf',
            'assets/fonts/libertinus-math/LibertinusMath-Regular.otf',
            'assets/fonts/vrude/vrude-regular.otf',
            'assets/media/logo.png',
        ):
            p = repo / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text('fixture\n', encoding='utf-8')

        stub_bin = work / 'stub-bin'
        stub_bin.mkdir()
        write_exec(stub_bin / 'regenerator', '#!/bin/bash\nprintf "// sance\\n"\n')
        write_exec(
            stub_bin / 'xmlto',
            '#!/usr/bin/env python3\n'
            'from pathlib import Path\n'
            'import sys\n'
            'args = sys.argv[1:]\n'
            'xsl = Path(args[args.index("-x") + 1])\n'
            'if not xsl.is_file():\n'
            '    sys.exit(f"missing xsl driver: {xsl}")\n'
            'out = Path(args[args.index("-o") + 1])\n'
            'out.mkdir(parents=True, exist_ok=True)\n'
            'src = Path(args[-1])\n'
            'page = "<!DOCTYPE html><html><head><title>T</title></head><body><p>ok</p></body></html>\\n"\n'
            'if "xhtml-nochunks" in args:\n'
            '    (out / (src.stem + ".html")).write_text(page, encoding="utf-8")\n'
            'else:\n'
            '    (out / "index.html").write_text(page, encoding="utf-8")\n'
            'print("xmlto fixture")\n',
        )
        write_exec(
            stub_bin / 'prince',
            '#!/usr/bin/env python3\n'
            'from pathlib import Path\n'
            'import sys\n'
            'args = sys.argv[1:]\n'
            'out = Path(args[args.index("-o") + 1])\n'
            'out.write_bytes(b"%PDF-1.4\\n%fixture\\n")\n',
        )

        subprocess.run(['git', '-C', str(repo), 'add', '.'], env=env, check=True)
        subprocess.run(['git', '-C', str(repo), 'commit', '-qm', 'seed'], env=env, check=True)

        run_env = dict(env)
        run_env.pop('PYTHONDONTWRITEBYTECODE', None)
        run_env['PATH'] = f"{stub_bin}{os.pathsep}{run_env.get('PATH', '')}"
        run_env['EPUBCHECK_JAR'] = str(work / 'epubcheck-stub.jar')
        (work / 'epubcheck-stub.jar').write_text('stub\n', encoding='utf-8')
        return repo, run_env

    def test_default_and_coverage_builds_write_only_under_build_and_guard_catches_reintroduced_writes(self):
        with tempfile.TemporaryDirectory(prefix='cll-single-out-') as tmp:
            work = Path(tmp)
            repo, run_env = self._stage_minimal_build_repo(work)

            ok0, st0 = check_worktree(repo)
            self.assertTrue(ok0, st0)
            self.assertEqual(st0, '')

            # 1. Default build (-t -n -T "xhtml_nochunks pdf") writes only under build/.
            res_def = subprocess.run(
                ['bash', './cll_build', '-t', '-n', '-T', 'xhtml_nochunks pdf', 'chapters/01.xml'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_def.returncode, 0, res_def.stdout + '\n' + res_def.stderr)
            self.assertTrue((repo / 'build/xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl').is_file())
            self.assertTrue((repo / 'build/xhtml_no_chunks/index.html').is_file())
            self.assertTrue((repo / 'build/cll.pdf').is_file())
            self.assertFalse((repo / 'xml/docbook-xsl-1.78.1').exists())
            ok1, st1 = check_worktree(repo)
            self.assertTrue(ok1, st1)
            self.assertEqual(st1, '!! build/\n')

            # 2. Coverage build (./cll_build -c small_1) writes under build/coverage/,
            #    keeps the normal build/xhtml_no_chunks intact, and writes nothing outside build/.
            res_cov = subprocess.run(
                ['bash', './cll_build', '-c', 'small_1'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_cov.returncode, 0, res_cov.stdout + '\n' + res_cov.stderr)
            self.assertTrue((repo / 'build/coverage/xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl').is_file())
            self.assertTrue((repo / 'build/coverage/xhtml_no_chunks/index.html').is_file())
            self.assertTrue((repo / 'build/coverage/cll.pdf').is_file())
            self.assertTrue((repo / 'build/xhtml_no_chunks/index.html').is_file(),
                            'coverage build must not wipe parent build/xhtml_no_chunks')
            self.assertFalse((repo / 'coverage/build').exists())
            ok2, st2 = check_worktree(repo)
            self.assertTrue(ok2, st2)
            self.assertEqual(st2, '!! build/\n')

            # 3. Direct Python test invocation without PYTHONDONTWRITEBYTECODE leaves no __pycache__.
            res_py = subprocess.run(
                [sys.executable, 'scripts/test-safe-rmtree.py'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_py.returncode, 0, res_py.stdout + '\n' + res_py.stderr)
            self.assertFalse((repo / 'scripts/__pycache__').exists())
            ok3, st3 = check_worktree(repo)
            self.assertTrue(ok3, st3)
            self.assertEqual(st3, '!! build/\n')

            # 4. Reintroduced writes outside build/ (both simulated paths and a mutated
            #    cll_build that writes outside build/) fail the guard.
            for stray_rel, is_dir in (
                ('xml/docbook-xsl-1.78.1', True),
                ('coverage/build', True),
                ('scripts/__pycache__', True),
                ('book-assembled.xml', False),
                ('node_modules/pkg', True),
                ('.DS_Store', False),
            ):
                target = repo / stray_rel
                if is_dir:
                    target.mkdir(parents=True, exist_ok=True)
                    (target / 'probe').write_text('x\n', encoding='utf-8')
                else:
                    target.write_text('x\n', encoding='utf-8')
                try:
                    ok_bad, msg_bad = check_worktree(repo)
                    self.assertFalse(ok_bad, f'guard failed to reject reintroduced write: {stray_rel}')
                    top_name = stray_rel.split('/', 1)[0]
                    self.assertIn(top_name, msg_bad)
                finally:
                    if is_dir:
                        shutil.rmtree(target)
                    else:
                        target.unlink()

            # Mutate cll_build to reintroduce a default write outside build/ and confirm
            # `--check-worktree` exits nonzero.
            orig_cll_build = (repo / 'cll_build').read_text(encoding='utf-8')
            try:
                mutated = orig_cll_build.replace(
                    'mkdir -p $builddir',
                    'mkdir -p $builddir\nprintf "stray\\n" > log.txt',
                    1,
                )
                self.assertNotEqual(mutated, orig_cll_build)
                (repo / 'cll_build').write_text(mutated, encoding='utf-8')
                subprocess.run(
                    ['git', '-C', str(repo), 'commit', '-am', 'reintroduce write'],
                    env=run_env, check=True, capture_output=True,
                )
                res_mut_build = subprocess.run(
                    ['bash', './cll_build', '-t', '-n', '-T', 'xhtml_nochunks', 'chapters/01.xml'],
                    cwd=repo, env=run_env, capture_output=True, text=True,
                )
                self.assertEqual(res_mut_build.returncode, 0, res_mut_build.stderr)
                res_guard = subprocess.run(
                    [sys.executable, str(ROOT / 'scripts/test-single-output-folder.py'),
                     '--check-worktree', str(repo)],
                    env=run_env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_guard.returncode, 0)
                self.assertIn('log.txt', res_guard.stderr)
            finally:
                (repo / 'log.txt').unlink(missing_ok=True)
                (repo / 'cll_build').write_text(orig_cll_build, encoding='utf-8')
                subprocess.run(
                    ['git', '-C', str(repo), 'commit', '-am', 'restore cll_build'],
                    env=run_env, check=True, capture_output=True,
                )

            ok_restored, st_restored = check_worktree(repo)
            self.assertTrue(ok_restored, st_restored)
            self.assertEqual(st_restored, '!! build/\n')

    def test_upgrade_preserves_legacy_folders_without_silent_deletion(self):
        with tempfile.TemporaryDirectory(prefix='cll-upgrade-out-') as tmp:
            work = Path(tmp)
            repo, run_env = self._stage_minimal_build_repo(work)

            legacy_xsl = repo / 'xml/docbook-xsl-1.78.1/xhtml5/stale.xsl'
            legacy_xsl.parent.mkdir(parents=True)
            legacy_xsl.write_text('stale-xsl-bytes\n', encoding='utf-8')
            legacy_cov = repo / 'coverage/build/stale.pdf'
            legacy_cov.parent.mkdir(parents=True)
            legacy_cov.write_text('stale-coverage-bytes\n', encoding='utf-8')

            res_def = subprocess.run(
                ['bash', './cll_build', '-t', '-n', '-T', 'xhtml_nochunks', 'chapters/01.xml'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_def.returncode, 0, res_def.stdout + '\n' + res_def.stderr)
            self.assertIn('legacy xml/docbook-xsl-1.78.1/', res_def.stderr)
            self.assertIn('legacy coverage/build/', res_def.stderr)
            self.assertFalse((repo / 'build/xml/docbook-xsl-1.78.1/xhtml5/stale.xsl').exists())

            res_cov = subprocess.run(
                ['bash', './cll_build', '-c', 'small_1'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_cov.returncode, 0, res_cov.stdout + '\n' + res_cov.stderr)

            for target in ('clean', 'realclean'):
                res_cln = subprocess.run(
                    ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                     f'PWD={repo}', 'builddir=build', 'chapters=chapters/01.xml', target],
                    cwd=repo, env=run_env, capture_output=True, text=True,
                )
                self.assertEqual(res_cln.returncode, 0, res_cln.stdout + '\n' + res_cln.stderr)

            # Neither cll_build nor clean/realclean may delete legacy user folders silently.
            self.assertEqual(legacy_xsl.read_text(encoding='utf-8'), 'stale-xsl-bytes\n')
            self.assertEqual(legacy_cov.read_text(encoding='utf-8'), 'stale-coverage-bytes\n')

    def test_sibling_importing_python_scripts_disable_bytecode(self):
        import re
        sibling_re = re.compile(
            r'(?:^\s*(?:from|import)\s+(?:safe_rmtree|epub_css|epub_fonts|context_assets)\b'
            r'|spec_from_file_location\s*\(|import_module\s*\()',
            re.M,
        )
        offenders = []
        for folder in ('scripts', 'tests'):
            for py in sorted((ROOT / folder).glob('*.py')):
                text = py.read_text(encoding='utf-8')
                if sibling_re.search(text) and 'sys.dont_write_bytecode = True' not in text:
                    offenders.append(str(py.relative_to(ROOT)))
        self.assertEqual(
            offenders, [],
            f'Python scripts importing sibling modules must set sys.dont_write_bytecode = True: {offenders}',
        )


def main() -> int:
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument('--check-worktree', nargs='?', const='.')
    args, remaining = parser.parse_known_args()
    if args.check_worktree is not None:
        repo = Path(args.check_worktree).resolve()
        ok, msg = check_worktree(repo)
        if not ok:
            print(f'test-single-output-folder.py: FAIL: {msg}', file=sys.stderr)
            return 1
        print(f'test-single-output-folder.py: OK ({repo}: only build/ written)')
        return 0
    unittest.main(argv=[sys.argv[0], *remaining])
    return 0


if __name__ == '__main__':
    sys.exit(main())
