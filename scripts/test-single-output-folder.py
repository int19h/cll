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
import zipfile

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
            'check-build-subdir.sh',
            'prepare-docbook-xsl.sh',
            'sync-build-xml.sh',
            'safe-rm-tree.sh',
            'safe_rmtree.py',
            'test-safe-rmtree.py',
            'cll-owned-dir.sh',
            'check-no-git-tree.sh',
            'docbook-index-language.rb',
            'record-build-toolchain.sh',
            'update_jbovlaste_xml.sh',
            'build_pdf_typst.sh',
            'build_context.sh',
            'check-whole-book-validation.sh',
            'diff_official',
            'stage-comparison-tree.py',
            'build-version.sh',
            'branding-value.rb',
            'merge.sh',
            'header.xml',
            'partial-references.rb',
            'util.rb',
            'sw.template.js',
        )
        for name in real_scripts:
            if (ROOT / 'scripts' / name).exists():
                shutil.copy2(ROOT / 'scripts' / name, repo / 'scripts' / name)

        def write_exec(path: Path, body: str) -> None:
            path.write_text(body, encoding='utf-8')
            path.chmod(0o755)

        write_exec(repo / 'scripts' / 'install-epubcheck.sh', '#!/bin/bash\nexit 0\n')
        write_exec(repo / 'scripts' / 'docbook_to_typst.rb',
                   '#!/usr/bin/env ruby\nFile.write(ARGV.last, "= Fixture\\n")\n')
        (repo / 'scripts' / 'status_labels.rb').write_text('# stub\n', encoding='utf-8')
        write_exec(repo / 'scripts' / 'docbook_to_context.rb',
                   '#!/usr/bin/env ruby\n'
                   'File.write(ARGV[1], "\\\\starttext ok\\\\stoptext\\n")\n'
                   'File.write(ARGV[2], "{\\"images\\":[]}\\n")\n')
        write_exec(repo / 'scripts' / 'context_assets.py', '#!/usr/bin/env python3\nexit(0)\n')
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
        shutil.copy2(ROOT / 'scripts/weasyprint/render.py', repo / 'scripts/weasyprint/render.py')
        (repo / 'scripts' / 'weasyprint' / 'requirements.txt').write_text('# stub\n', encoding='utf-8')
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
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<dictionary><direction from="lojban" to="English">'
            '<valsi word="coi"><definition>hello, greeting long enough to exceed 100 bytes.</definition></valsi>'
            '</direction></dictionary>\n',
            encoding='utf-8',
        )
        (repo / 'typst').mkdir()
        (repo / 'typst' / 'book.typ').write_text('// fixture\n', encoding='utf-8')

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
            'assets/css/weasyprint.css',
            'assets/context/cll-layout.tex',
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
            'if xsl.parent.name == "xhtml5":\n'
            '    autoidx = xsl.parent.parent / "xhtml" / "autoidx.xsl"\n'
            'elif xsl.parent.name == "xml":\n'
            '    imported = xsl.parent / "docbook-xsl-1.78.1" / "xhtml5" / "docbook.xsl"\n'
            '    if not imported.is_file():\n'
            '        sys.exit(f"missing imported docbook driver: {imported}")\n'
            '    autoidx = xsl.parent / "docbook-xsl-1.78.1" / "xhtml" / "autoidx.xsl"\n'
            'else:\n'
            '    autoidx = None\n'
            'if autoidx is not None:\n'
            '    if not autoidx.is_file():\n'
            '        sys.exit(f"missing autoidx.xsl: {autoidx}")\n'
            '    if \'mode="cll.index.language"\' not in autoidx.read_text(encoding="utf-8"):\n'
            '        sys.exit(f"unpatched autoidx.xsl: {autoidx}")\n'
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
            'if "--version" in args:\n'
            '    print("Prince stub"); sys.exit(0)\n'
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
                    '# Prepare the output folder for the toolchain record.',
                    '# Prepare the output folder for the toolchain record.\nprintf "stray\\n" > log.txt',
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

    def test_a1_coverage_subpath_links_refused_before_writes_or_deletes(self):
        # PR #546 A1: build/coverage linked outside build/ (with or without -A)
        # or linked back to parent build/ must be refused before any unpack,
        # write, or cleanup, both through cll_build and at direct Make entry,
        # while a top-level build/ link to a scratch folder keeps working.
        for case in ('outside', 'archive', 'parent', 'direct_make'):
            with self.subTest(case=case):
                with tempfile.TemporaryDirectory(prefix=f'cll-a1-{case}-') as tmp:
                    work = Path(tmp)
                    repo, run_env = self._stage_minimal_build_repo(work)
                    run_env['PWD'] = str(repo)
                    bdir = repo / 'build'
                    bdir.mkdir()

                    target = bdir if case == 'parent' else (work / 'outside')
                    nested_xsl = target / 'xml/docbook-xsl-1.78.1'
                    nested_xsl.mkdir(parents=True, exist_ok=True)
                    note_top = target / 'notes'
                    note_xsl = nested_xsl / 'notes'
                    note_top.write_bytes(b'SENTINEL-TOP-NOTES\n')
                    note_xsl.write_bytes(b'SENTINEL-XSL-NOTES\n')
                    (bdir / 'coverage').symlink_to(target, target_is_directory=True)

                    if case == 'outside':
                        cmds = [['bash', './cll_build', '-c', 'small_1']]
                    elif case == 'archive':
                        cmds = [['bash', './cll_build', '-c', '-A', str(work / 'archive'), 'small_1']]
                    elif case == 'parent':
                        cmds = [
                            ['bash', './cll_build', '-c', 'small_1'],
                            ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                             f'PWD={repo}', 'builddir=build/coverage', 'clean'],
                        ]
                    else:
                        cmds = [
                            ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                             f'PWD={repo}', 'builddir=build/coverage', 'clean'],
                            ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                             f'PWD={repo}', 'ALLOW_OUTSIDE_BUILDDIR=yes',
                             'builddir=build/coverage', 'clean'],
                            ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                             f'PWD={repo}', 'ALLOW_OUTSIDE_COPYDIR=yes',
                             f'covcopydir={work / "archive"}',
                             'builddir=build/coverage', 'coverage'],
                        ]

                    for cmd in cmds:
                        res = subprocess.run(
                            cmd, cwd=repo, env=run_env, capture_output=True, text=True,
                        )
                        self.assertNotEqual(
                            res.returncode, 0,
                            f'{case} ({cmd}) unexpectedly succeeded:\n{res.stdout}\n{res.stderr}',
                        )
                        self.assertTrue(note_top.is_file(), f'{note_top} was deleted')
                        self.assertTrue(note_xsl.is_file(), f'{note_xsl} was deleted')
                        self.assertEqual(note_top.read_bytes(), b'SENTINEL-TOP-NOTES\n')
                        self.assertEqual(note_xsl.read_bytes(), b'SENTINEL-XSL-NOTES\n')
                        self.assertFalse((target / 'xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl').exists())
                    self.assertFalse((work / 'archive').exists())

        with tempfile.TemporaryDirectory(prefix='cll-a1-linked-root-') as tmp:
            work = Path(tmp)
            repo, run_env = self._stage_minimal_build_repo(work)
            run_env['PWD'] = str(repo)
            scratch_out = work / 'scratch-build'
            scratch_out.mkdir()
            (repo / 'build').symlink_to(scratch_out, target_is_directory=True)
            cov_archive = work / 'cov-archive'

            res_main = subprocess.run(
                ['bash', './cll_build', '-t', '-n', '-T', 'xhtml_nochunks', 'chapters/01.xml'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_main.returncode, 0, res_main.stdout + '\n' + res_main.stderr)
            res_cov = subprocess.run(
                ['bash', './cll_build', '-c', '-A', str(cov_archive), 'small_1'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res_cov.returncode, 0, res_cov.stdout + '\n' + res_cov.stderr)
            self.assertTrue((scratch_out / 'xhtml_no_chunks/index.html').is_file())
            self.assertTrue((scratch_out / 'coverage/xhtml_no_chunks/index.html').is_file())
            self.assertTrue((cov_archive / 'cll.pdf').is_file())
            self.assertTrue((cov_archive / 'cll-xhtml_no_chunks/index.html').is_file())

    def test_a2_xml_and_xsl_links_refused_without_modifying_outside_targets(self):
        # PR #546 A2 (and Class 1 siblings): links at build/xml/*.xsl,
        # build/xml/*.ent, cached xhtml/autoidx.xsl, build/xml -> repo/xml with
        # an unpatched legacy extraction, or sibling slots under build/ must
        # fail without modifying any outside file bytes.
        ordinary = ['bash', './cll_build', '-t', '-n', '-T', 'xhtml_nochunks', 'chapters/01.xml']

        # 1. Symlinks at build/xml/identity.xsl, iso-pub.ent, and a comparison stylesheet.
        with self.subTest(case='xml_files'), tempfile.TemporaryDirectory(prefix='cll-a2-xmlfiles-') as tmp:
            work = Path(tmp)
            repo, run_env = self._stage_minimal_build_repo(work)
            run_env['PWD'] = str(repo)
            (repo / 'xml/docbook2html_diff.xsl').write_text('<xsl:stylesheet/>\n', encoding='utf-8')
            (repo / 'build/xml').mkdir(parents=True)
            sentinels = {}
            for fname in ('identity.xsl', 'iso-pub.ent', 'docbook2html_diff.xsl'):
                ext = work / f'outside-{fname}'
                payload = f'SENTINEL-{fname}\n'.encode('utf-8')
                ext.write_bytes(payload)
                sentinels[fname] = (ext, payload)
                (repo / 'build/xml' / fname).symlink_to(ext)

            res = subprocess.run(ordinary, cwd=repo, env=run_env, capture_output=True, text=True)
            self.assertNotEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
            for fname, (ext, payload) in sentinels.items():
                self.assertEqual(ext.read_bytes(), payload, f'{fname} outside bytes modified')

            res_sync = subprocess.run(
                ['bash', 'scripts/sync-build-xml.sh', 'xml', 'build/xml'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_sync.returncode, 0, res_sync.stdout + '\n' + res_sync.stderr)
            for fname, (ext, payload) in sentinels.items():
                self.assertEqual(ext.read_bytes(), payload, f'{fname} modified by sync-build-xml.sh')

        # 2. Cached 1,945-entry DocBook tree with a symlinked xhtml/autoidx.xsl.
        with self.subTest(case='cached_autoidx'), tempfile.TemporaryDirectory(prefix='cll-a2-autoidx-') as tmp:
            work = Path(tmp)
            repo, run_env = self._stage_minimal_build_repo(work)
            run_env['PWD'] = str(repo)
            with zipfile.ZipFile(repo / 'xml/docbook-xsl-1.78.1.zip') as zf:
                zf.extractall(repo / 'build/xml')
            autoidx = repo / 'build/xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl'
            outside_autoidx = work / 'outside-autoidx.xsl'
            autoidx.rename(outside_autoidx)
            raw_autoidx_bytes = outside_autoidx.read_bytes()
            autoidx.symlink_to(outside_autoidx)

            res = subprocess.run(ordinary, cwd=repo, env=run_env, capture_output=True, text=True)
            self.assertNotEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
            self.assertEqual(outside_autoidx.read_bytes(), raw_autoidx_bytes)

            res_rb = subprocess.run(
                ['ruby', 'scripts/docbook-index-language.rb', str(autoidx)],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertNotEqual(res_rb.returncode, 0)
            self.assertEqual(outside_autoidx.read_bytes(), raw_autoidx_bytes)

        # 3. build/xml linked to checkout xml/ containing an unpatched 1,945-entry legacy extraction.
        with self.subTest(case='legacy_xml_dir'), tempfile.TemporaryDirectory(prefix='cll-a2-legacy-xmldir-') as tmp:
            work = Path(tmp)
            repo, run_env = self._stage_minimal_build_repo(work)
            run_env['PWD'] = str(repo)
            with zipfile.ZipFile(repo / 'xml/docbook-xsl-1.78.1.zip') as zf:
                zf.extractall(repo / 'xml')
            legacy_autoidx = repo / 'xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl'
            legacy_bytes = legacy_autoidx.read_bytes()
            (repo / 'build').mkdir()
            (repo / 'build/xml').symlink_to(repo / 'xml', target_is_directory=True)

            res = subprocess.run(ordinary, cwd=repo, env=run_env, capture_output=True, text=True)
            self.assertNotEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
            self.assertEqual(
                legacy_autoidx.read_bytes(), legacy_bytes,
                'legacy xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl was modified on a failed build',
            )

        # 4. Sibling Class 1 slots under build/ (sance.js, toolchain).
        for slot_name, is_dir in (('sance.js', False), ('toolchain', True)):
            with self.subTest(slot=slot_name):
                with tempfile.TemporaryDirectory(prefix=f'cll-a2-{slot_name}-') as tmp:
                    work = Path(tmp)
                    repo, run_env = self._stage_minimal_build_repo(work)
                    run_env['PWD'] = str(repo)
                    (repo / 'build').mkdir()
                    if is_dir:
                        ext_dir = work / 'outside-dir'
                        ext_dir.mkdir()
                        sentinel = ext_dir / 'tools.txt'
                        sentinel.write_bytes(b'OUTSIDE-TOOLCHAIN\n')
                        (repo / 'build' / slot_name).symlink_to(ext_dir, target_is_directory=True)
                        expected_bytes = b'OUTSIDE-TOOLCHAIN\n'
                    else:
                        sentinel = work / 'outside-file'
                        sentinel.write_bytes(b'OUTSIDE-SANCE\n')
                        (repo / 'build' / slot_name).symlink_to(sentinel)
                        expected_bytes = b'OUTSIDE-SANCE\n'
                    res = subprocess.run(ordinary, cwd=repo, env=run_env, capture_output=True, text=True)
                    self.assertNotEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
                    self.assertEqual(sentinel.read_bytes(), expected_bytes)

    def test_a3_make_prepares_patched_docbook_xsl_for_fresh_builddir_and_after_realclean(self):
        # PR #546 A3 (Class 2): direct Make into a fresh external or nested
        # builddir (including a comparison driver importing docbook.xsl) and
        # cll_build -T 'realclean xhtml_nochunks' must both prepare the patched
        # DocBook XSL tree automatically before xmlto runs.
        with tempfile.TemporaryDirectory(prefix='cll-a3-') as tmp:
            work = Path(tmp)
            repo, run_env = self._stage_minimal_build_repo(work)
            run_env['PWD'] = str(repo)
            (repo / 'xml/docbook2html_diff.xsl').write_text(
                '<xsl:stylesheet xmlns:xsl="http://www.w3.org/1999/XSL/Transform" version="1.0">'
                '<xsl:import href="docbook-xsl-1.78.1/xhtml5/docbook.xsl"/>'
                '</xsl:stylesheet>\n',
                encoding='utf-8',
            )

            fresh_ext = work / 'fresh-external'
            with self.subTest(case='fresh_external'):
                res_ext = subprocess.run(
                    ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                     f'PWD={repo}', 'ALLOW_OUTSIDE_BUILDDIR=yes',
                     f'builddir={fresh_ext}', 'test=-t', 'chapters=chapters/01.xml',
                     'offline=no', 'xhtml_nochunks'],
                    cwd=repo, env=run_env, capture_output=True, text=True,
                )
                self.assertEqual(res_ext.returncode, 0, res_ext.stdout + '\n' + res_ext.stderr)
                self.assertTrue((fresh_ext / 'xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl').is_file())
                self.assertIn(
                    'mode="cll.index.language"',
                    (fresh_ext / 'xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl').read_text(encoding='utf-8'),
                )
                self.assertTrue((fresh_ext / 'xhtml_no_chunks/index.html').is_file())

            fresh_nested = repo / 'build/fresh-nested'
            with self.subTest(case='fresh_nested'):
                res_nested = subprocess.run(
                    ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                     f'PWD={repo}', 'builddir=build/fresh-nested', 'test=-t',
                     'chapters=chapters/01.xml', 'offline=no', 'xhtml_nochunks'],
                    cwd=repo, env=run_env, capture_output=True, text=True,
                )
                self.assertEqual(res_nested.returncode, 0, res_nested.stdout + '\n' + res_nested.stderr)
                self.assertTrue((fresh_nested / 'xhtml_no_chunks/index.html').is_file())

            fresh_cmp = work / 'fresh-comparison'
            with self.subTest(case='fresh_comparison'):
                res_cmp = subprocess.run(
                    ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                     f'PWD={repo}', 'ALLOW_OUTSIDE_BUILDDIR=yes',
                     f'builddir={fresh_cmp}', 'test=-t', 'chapters=chapters/01.xml',
                     'offline=no', 'xsl_file=xml/docbook2html_diff.xsl', 'xhtml_nochunks'],
                    cwd=repo, env=run_env, capture_output=True, text=True,
                )
                self.assertEqual(res_cmp.returncode, 0, res_cmp.stdout + '\n' + res_cmp.stderr)
                self.assertTrue((fresh_cmp / 'xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl').is_file())
                self.assertTrue((fresh_cmp / 'xhtml_no_chunks/index.html').is_file())

            with self.subTest(case='realclean_xhtml_nochunks'):
                res_rc = subprocess.run(
                    ['bash', './cll_build', '-t', '-n', '-T', 'realclean xhtml_nochunks', 'chapters/01.xml'],
                    cwd=repo, env=run_env, capture_output=True, text=True,
                )
                self.assertEqual(res_rc.returncode, 0, res_rc.stdout + '\n' + res_rc.stderr)
                self.assertTrue((repo / 'build/xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl').is_file())
                self.assertIn(
                    'mode="cll.index.language"',
                    (repo / 'build/xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl').read_text(encoding='utf-8'),
                )
                self.assertTrue((repo / 'build/xhtml_no_chunks/index.html').is_file())

    def _write_weasyprint_py_stubs(self, stub_py: Path) -> None:
        (stub_py / 'lxml').mkdir(parents=True, exist_ok=True)
        (stub_py / 'lxml' / '__init__.py').write_text(
            'import xml.etree.ElementTree as _ET\n'
            'class _TreeWrap:\n'
            '    def __init__(self, root): self._root = root\n'
            '    def getroot(self): return self._root\n'
            'class etree:\n'
            '    Element = staticmethod(_ET.Element)\n'
            '    SubElement = staticmethod(_ET.SubElement)\n'
            '    @staticmethod\n'
            '    def tostring(node, encoding="unicode", with_tail=False):\n'
            '        return _ET.tostring(node, encoding=encoding)\n'
            'class html:\n'
            '    class HTMLParser:\n'
            '        def __init__(self, **kw): pass\n'
            '    @staticmethod\n'
            '    def parse(path, parser=None):\n'
            '        txt = open(path, "r", encoding="utf-8").read()\n'
            '        if txt.lower().startswith("<!doctype"):\n'
            '            txt = txt.split(">", 1)[1]\n'
            '        root = _ET.fromstring(txt)\n'
            '        return _TreeWrap(root)\n'
            '    @staticmethod\n'
            '    def tostring(root, encoding="utf-8", doctype=""):\n'
            '        body = _ET.tostring(root, encoding="unicode")\n'
            '        return ((doctype + "\\n" if doctype else "") + body).encode(encoding)\n',
            encoding='utf-8',
        )
        (stub_py / 'weasyprint').mkdir(parents=True, exist_ok=True)
        (stub_py / 'weasyprint' / '__init__.py').write_text(
            '__version__ = "70.0-stub"\n'
            'class _Page:\n'
            '    anchors = {}\n'
            'class _Doc:\n'
            '    pages = [_Page()]\n'
            '    def write_pdf(self, path):\n'
            '        with open(path, "wb") as fh: fh.write(b"%PDF-1.4\\n%weasyprint-stub\\n")\n'
            'class HTML:\n'
            '    def __init__(self, **kw): pass\n'
            '    def render(self, **kw): return _Doc()\n',
            encoding='utf-8',
        )
        (stub_py / 'weasyprint' / 'text').mkdir(exist_ok=True)
        (stub_py / 'weasyprint' / 'text' / '__init__.py').write_text('', encoding='utf-8')
        (stub_py / 'weasyprint' / 'text' / 'fonts.py').write_text(
            'class FontConfiguration: pass\n', encoding='utf-8',
        )
        (stub_py / 'weasyprint' / 'urls.py').write_text(
            'class URLFetcher:\n    def __init__(self, **kw): pass\n', encoding='utf-8',
        )

    def test_b1_every_guard_accepts_linked_top_level_build_root_and_nested_and_refuses_links_below(self):
        # PR #546 B1: every guard in Python, Ruby, shell, and Make must resolve
        # the top-level build root once (so a linked top-level build -> ../ext-out
        # works for both build/ and nested build/preview/, even when the checkout
        # is reached via an ancestor link), while refusing any link below the root.
        with tempfile.TemporaryDirectory(prefix='cll-b1-linked-') as tmp:
            work = Path(tmp)
            real_parent = work / 'real-parent'
            real_parent.mkdir()
            repo, run_env = self._stage_minimal_build_repo(real_parent)
            ext_out = real_parent / 'ext-out'
            ext_out.mkdir()
            (repo / 'build').symlink_to('../ext-out', target_is_directory=True)

            via_link = work / 'via-link'
            via_link.symlink_to(real_parent, target_is_directory=True)
            linked_repo = via_link / 'checkout'

            stub_py = work / 'stub-py'
            self._write_weasyprint_py_stubs(stub_py)

            stub_tools = work / 'stub-tools'
            stub_tools.mkdir()
            for name, body in (
                ('typst',
                 '#!/usr/bin/env python3\n'
                 'from pathlib import Path\n'
                 'import sys\n'
                 'if "--version" in sys.argv:\n'
                 '    print("typst 0.15.1 (stub)"); sys.exit(0)\n'
                 'Path(sys.argv[-1]).write_bytes(b"%PDF-1.4\\n%typst\\n")\n'),
                ('mtxrun', '#!/bin/bash\nexit 0\n'),
                ('context',
                 '#!/bin/bash\n'
                 'if [ "${1:-}" = "--version" ]; then echo "ConTeXt stub"; exit 0; fi\n'
                 'printf "%%PDF-1.4\\n%%context\\n" > cll-context.pdf\n'),
            ):
                p = stub_tools / name
                p.write_text(body, encoding='utf-8')
                p.chmod(0o755)

            env = dict(run_env)
            env['PWD'] = str(repo)
            env['PATH'] = f"{stub_tools}{os.pathsep}{env['PATH']}"
            env['PYTHONPATH'] = str(stub_py)
            env.pop('CLL_WEASYPRINT_PYTHON', None)
            env.pop('CLL_MATHJAX_DIR', None)

            # 1. WeasyPrint render.py CLI & Make pdf_weasyprint on linked root and nested build/preview.
            with self.subTest(guard='weasyprint_render_and_make'):
                wp_env = dict(env, CLL_WEASYPRINT_PYTHON=sys.executable)
                for bdir_rel, out_dir in (('build', ext_out), ('build/preview', ext_out / 'preview')):
                    res_mk = subprocess.run(
                        ['make', '--no-print-directory', '-f', 'scripts/Makefile',
                         f'PWD={repo}', f'builddir={bdir_rel}', 'test=-t',
                         'chapters=chapters/01.xml', 'offline=no', 'pdf_weasyprint'],
                        cwd=repo, env=wp_env, capture_output=True, text=True,
                    )
                    self.assertEqual(
                        res_mk.returncode, 0,
                        f'make pdf_weasyprint ({bdir_rel}):\n{res_mk.stdout}\n{res_mk.stderr}',
                    )
                    self.assertTrue((out_dir / 'cll-weasyprint.pdf').is_file())

                    # Also invoke render.py directly with checkout-spelled paths and --build-dir.
                    (out_dir / 'cll-weasyprint.pdf').unlink()
                    res_direct = subprocess.run(
                        [sys.executable, 'scripts/weasyprint/render.py',
                         f'{bdir_rel}/weasyprint/cll_processed_xhtml_pdf.html',
                         f'{bdir_rel}/cll-weasyprint.pdf',
                         '--build-dir', str(repo / bdir_rel)],
                        cwd=repo, env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(
                        res_direct.returncode, 0,
                        f'render.py ({bdir_rel}):\n{res_direct.stdout}\n{res_direct.stderr}',
                    )
                    self.assertTrue((out_dir / 'cll-weasyprint.pdf').is_file())

                # Link below linked build root must be refused with outside bytes intact.
                outside_pdf = work / 'outside-wp.pdf'
                outside_pdf.write_bytes(b'SENTINEL-WP\n')
                (ext_out / 'cll-weasyprint.pdf').unlink()
                (ext_out / 'cll-weasyprint.pdf').symlink_to(outside_pdf)
                res_bad_wp = subprocess.run(
                    [sys.executable, 'scripts/weasyprint/render.py',
                     'build/weasyprint/cll_processed_xhtml_pdf.html',
                     'build/cll-weasyprint.pdf',
                     '--build-dir', str(repo / 'build')],
                    cwd=repo, env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(res_bad_wp.returncode, 0)
                self.assertEqual(outside_pdf.read_bytes(), b'SENTINEL-WP\n')
                (ext_out / 'cll-weasyprint.pdf').unlink()

            # 2. check-build-subdir.sh (including ancestor-symlinked checkout path).
            with self.subTest(guard='check-build-subdir.sh'):
                for ok_arg in ('build', 'build/preview', str(ext_out), str(ext_out / 'preview'),
                               str(linked_repo / 'build'), str(linked_repo / 'build/preview')):
                    r_ok = subprocess.run(
                        ['bash', 'scripts/check-build-subdir.sh', 'check-builddir', str(linked_repo), ok_arg],
                        cwd=linked_repo, env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(r_ok.returncode, 0, f'{ok_arg}: {r_ok.stderr}')

                outside_sub = work / 'outside-sub'
                outside_sub.mkdir()
                (ext_out / 'linked-sub').symlink_to(outside_sub, target_is_directory=True)
                for bad_arg in ('build/linked-sub', str(linked_repo / 'build/linked-sub'),
                                str(ext_out / 'linked-sub')):
                    r_bad = subprocess.run(
                        ['bash', 'scripts/check-build-subdir.sh', 'check-builddir',
                         str(linked_repo), bad_arg, '--allow-outside'],
                        cwd=linked_repo, env=env, capture_output=True, text=True,
                    )
                    self.assertNotEqual(r_bad.returncode, 0, f'expected refusal for {bad_arg}')
                (ext_out / 'linked-sub').unlink()

            # 3. docbook-index-language.rb (direct child under linked build/, nested, and refused inner link).
            with self.subTest(guard='docbook-index-language.rb'):
                with zipfile.ZipFile(repo / 'xml/docbook-xsl-1.78.1.zip') as zf:
                    raw_autoidx = zf.read('docbook-xsl-1.78.1/xhtml/autoidx.xsl')
                (ext_out / 'autoidx.xsl').write_bytes(raw_autoidx)
                r_root_rb = subprocess.run(
                    ['ruby', 'scripts/docbook-index-language.rb', 'build/autoidx.xsl'],
                    cwd=repo, env=env, capture_output=True, text=True,
                )
                self.assertEqual(r_root_rb.returncode, 0, r_root_rb.stderr)
                self.assertIn('mode="cll.index.language"', (ext_out / 'autoidx.xsl').read_text(encoding='utf-8'))
                (ext_out / 'autoidx.xsl').unlink()

                r_nested_rb = subprocess.run(
                    ['ruby', 'scripts/docbook-index-language.rb', '--root', 'build/preview',
                     'build/preview/xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl'],
                    cwd=repo, env=env, capture_output=True, text=True,
                )
                self.assertEqual(r_nested_rb.returncode, 0, r_nested_rb.stderr)

                outside_idx = work / 'outside-idx.xsl'
                outside_idx.write_bytes(raw_autoidx)
                (ext_out / 'autoidx.xsl').symlink_to(outside_idx)
                r_bad_rb = subprocess.run(
                    ['ruby', 'scripts/docbook-index-language.rb', 'build/autoidx.xsl'],
                    cwd=repo, env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(r_bad_rb.returncode, 0)
                self.assertEqual(outside_idx.read_bytes(), raw_autoidx)
                (ext_out / 'autoidx.xsl').unlink()

            # 4. record-build-toolchain.sh (direct linked root, nested toolchain, and refused inner link).
            with self.subTest(guard='record-build-toolchain.sh'):
                for tc_arg in ('build', 'build/toolchain', 'build/preview/toolchain'):
                    r_tc = subprocess.run(
                        ['bash', 'scripts/record-build-toolchain.sh', tc_arg],
                        cwd=repo, env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(r_tc.returncode, 0, f'{tc_arg}: {r_tc.stderr}')

                outside_tc = work / 'outside-tc'
                outside_tc.mkdir()
                (outside_tc / 'tools.txt').write_bytes(b'KEEP-TC\n')
                (ext_out / 'bad-tc').symlink_to(outside_tc, target_is_directory=True)
                r_bad_tc = subprocess.run(
                    ['bash', 'scripts/record-build-toolchain.sh', 'build/bad-tc'],
                    cwd=repo, env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(r_bad_tc.returncode, 0)
                self.assertEqual((outside_tc / 'tools.txt').read_bytes(), b'KEEP-TC\n')
                (ext_out / 'bad-tc').unlink()

            # 5. sync-build-xml.sh & prepare-docbook-xsl.sh & update_jbovlaste_xml.sh.
            with self.subTest(guard='sync_prepare_jbovlaste'):
                for sub_prefix in ('build', 'build/preview'):
                    r_sync = subprocess.run(
                        ['bash', 'scripts/sync-build-xml.sh', 'xml', f'{sub_prefix}/xml/'],
                        cwd=repo, env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(r_sync.returncode, 0, r_sync.stderr)
                    r_prep = subprocess.run(
                        ['bash', 'scripts/prepare-docbook-xsl.sh', sub_prefix],
                        cwd=repo, env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(r_prep.returncode, 0, r_prep.stderr)
                    r_jbo = subprocess.run(
                        ['bash', 'scripts/update_jbovlaste_xml.sh', f'{sub_prefix}/'],
                        cwd=repo, env=env, capture_output=True, text=True,
                    )
                    self.assertEqual(r_jbo.returncode, 0, r_jbo.stderr)

                outside_xml = work / 'outside-xml'
                outside_xml.mkdir()
                (outside_xml / 'identity.xsl').write_bytes(b'KEEP-ID\n')
                (ext_out / 'linked-xml').symlink_to(outside_xml, target_is_directory=True)
                r_bad_sync = subprocess.run(
                    ['bash', 'scripts/sync-build-xml.sh', 'xml', 'build/linked-xml/'],
                    cwd=repo, env=env, capture_output=True, text=True,
                )
                self.assertNotEqual(r_bad_sync.returncode, 0, 'trailing slash on symlinked xml dir must fail')
                self.assertEqual((outside_xml / 'identity.xsl').read_bytes(), b'KEEP-ID\n')
                (ext_out / 'linked-xml').unlink()

            # 6. Typst, ConTeXt, and whole-book validation under linked build/ and nested build/preview.
            with self.subTest(guard='typst_context_validation'):
                for bdir_rel, out_dir in (('build', ext_out), ('build/preview', ext_out / 'preview')):
                    for script_rel, pdf_name in (
                        ('scripts/build_pdf_typst.sh', 'cll-typst.pdf'),
                        ('scripts/build_context.sh', 'cll-context.pdf'),
                    ):
                        res_pdf = subprocess.run(
                            ['bash', script_rel, bdir_rel],
                            cwd=repo, env=env, capture_output=True, text=True,
                        )
                        self.assertEqual(res_pdf.returncode, 0, f'{script_rel} ({bdir_rel}): {res_pdf.stderr}')
                        self.assertTrue((out_dir / pdf_name).is_file())

                res_wbv = subprocess.run(
                    ['bash', 'scripts/check-whole-book-validation.sh'],
                    cwd=repo, env=env, capture_output=True, text=True,
                )
                self.assertEqual(res_wbv.returncode, 0, res_wbv.stdout + '\n' + res_wbv.stderr)
                self.assertTrue((ext_out / 'whole-book-validation/cll_processed_xhtml.xml').is_file())

    def test_b2_docbook_xsl_zip_fallback_under_build_succeeds_in_make(self):
        # PR #546 B2: when tracked xml/docbook-xsl-1.78.1.zip is absent and a
        # verified copy lives at <builddir>/docbook-xsl-1.78.1.zip, both
        # cll_build and Make must succeed without requiring the tracked path.
        with tempfile.TemporaryDirectory(prefix='cll-b2-fallback-') as tmp:
            work = Path(tmp)
            repo, run_env = self._stage_minimal_build_repo(work)
            run_env['PWD'] = str(repo)
            (repo / 'build').mkdir()
            (repo / 'xml/docbook-xsl-1.78.1.zip').rename(repo / 'build/docbook-xsl-1.78.1.zip')

            res = subprocess.run(
                ['bash', './cll_build', '-t', '-n', '-T', 'xhtml_nochunks', 'chapters/01.xml'],
                cwd=repo, env=run_env, capture_output=True, text=True,
            )
            self.assertEqual(res.returncode, 0, res.stdout + '\n' + res.stderr)
            self.assertTrue((repo / 'build/xhtml_no_chunks/index.html').is_file())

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
