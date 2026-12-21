#!/usr/bin/env python3
"""Exercise archive recipes and dependency scheduling without book renderers."""
from pathlib import Path
import json
import os
import re
import shlex
import shutil
import subprocess
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parent.parent


class MakefileTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='cll-make-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.build = self.root / 'build'
        self.build.mkdir()

    def make(self, *args, makefile=None, old=None, env=None, chapters='chapters/01.xml', expected=0):
        if old is None:
            xsl = self.build / 'xml/docbook-xsl-1.78.1'
            old = [
                self.build / 'cll_processed_xhtml.xml',
                self.build / 'build-metadata',
                xsl / '.cll-prepared',
                xsl / 'xhtml5/docbook.xsl',
                xsl / 'xhtml5/chunk.xsl',
                xsl / 'xhtml/autoidx.xsl',
            ]
        command = ['make', '--no-print-directory', '-f',
                   str(makefile or SOURCE / 'scripts/Makefile'),
                   f'builddir={self.build}', 'ALLOW_OUTSIDE_BUILDDIR=yes']
        if chapters is not None:
            command.append(f'chapters={chapters}')
        for path in old:
            command.extend(['-o', str(path)])
        command.extend(map(str, args))
        if env is None:
            env = dict(os.environ, PWD=str(SOURCE))
        result = subprocess.run(
            command, cwd=SOURCE, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            env=env)
        self.assertEqual(result.returncode, expected, result.stdout)
        return result.stdout

    def fixture_page(self, kind):
        return (
            '<!DOCTYPE html>'
            '<html xmlns="http://www.w3.org/1999/xhtml" lang="en" xml:lang="en">'
            '<head><meta http-equiv="Content-Type" content="text/html; charset=utf-8" />'
            f'<title>{kind}</title></head><body><p>{kind} fixture</p></body></html>'
        )

    def touch_output(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.touch()

    def test_default_archive_fresh_and_unchanged(self):
        # Replace only the expensive producers. Execute the production archive
        # recipes both after producing artifacts and with current artifacts.
        fixture = self.root / 'fixture.mk'
        fixture.write_text(f'''include {SOURCE}/scripts/Makefile
{self.build}/pdf.done:
	printf 'PDF fixture' > {self.build}/cll.pdf
	touch $@
{self.build}/cll.epub:
	printf 'EPUB fixture' > $@
{self.build}/epub-cover.png:
	printf 'Cover fixture' > $@
'''+''.join(f'''{self.build}/xhtml_{kind}_chunks.done:
	mkdir -p {self.build}/xhtml_{kind}_chunks
	printf '%s' '{self.fixture_page(kind)}' > {self.build}/xhtml_{kind}_chunks/index.html
	touch {self.build}/xhtml_{kind}_chunks/sw.js $@
''' for kind in ('chapter', 'section', 'no'))+'''
html_check:
	@true
''')
        previous = None
        for name in ('fresh', 'unchanged'):
            archive = self.root / name
            output = self.make('-o', self.build / 'epub-xhtml/index.html',
                               f'copydir={archive}', makefile=fixture)
            self.assertNotIn('cll.mobi', output)
            self.assertEqual((archive / 'cll.pdf').read_text(), 'PDF fixture')
            self.assertEqual((archive / 'cll.epub').read_text(), 'EPUB fixture')
            for kind in ('chapter', 'section', 'no'):
                directory = archive / f'cll-xhtml_{kind}_chunks'
                self.assertEqual((directory / 'index.html').read_text(), self.fixture_page(kind))
                self.assertFalse((directory / 'sw.js').exists())
            artifacts = [self.build / 'pdf.done', self.build / 'cll.epub'] + list(self.build.glob('*.done'))
            times = {str(p): p.stat().st_mtime_ns for p in artifacts}
            if previous is not None:
                self.assertEqual(times, previous, 'Archiving must not rerender current output')
            previous = times

    def test_book_source_url_contexts(self):
        # The reading-bar source (issue #576): local default (no Actions
        # variables, so the XSL default applies), the Actions repository,
        # and a separate display override.
        def effective(env):
            clean = {k: v for k, v in os.environ.items()
                     if k not in ('GITHUB_REPOSITORY', 'GITHUB_SERVER_URL',
                                  'CLL_BOOK_SOURCE_URL', 'book_source_url')}
            clean.update(env)
            clean['PWD'] = str(SOURCE)
            result = subprocess.run(
                ['make', '-f', 'scripts/Makefile', '--no-print-directory', '-s',
                 '--eval', 'print-source: ; @echo $(effective_book_source_url)',
                 'print-source'],
                cwd=SOURCE, text=True, stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT, env=clean)
            self.assertEqual(result.returncode, 0, result.stdout)
            return result.stdout.strip()

        self.assertEqual(effective({}), '')
        self.assertEqual(
            effective({'GITHUB_REPOSITORY': 'acme/reader',
                       'GITHUB_SERVER_URL': 'https://github.com'}),
            'https://github.com/acme/reader')
        self.assertEqual(
            effective({'GITHUB_REPOSITORY': 'acme/reader',
                       'CLL_BOOK_SOURCE_URL': 'https://git.example.org/Other/Edition'}),
            'https://git.example.org/Other/Edition')

    def test_html_check_names_stylesheets_from_a_fresh_folder(self):
        # A fresh output folder has no chunk files. The check target must
        # still expand the xhtml5 stylesheets. An empty -x is the failure.
        output = self.make('-n', 'html_check')
        self.assertIn('xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl', output)
        self.assertIn('xml/docbook-xsl-1.78.1/xhtml5/chunk.xsl', output)
        self.assertNotRegex(output, r'-x\s+-o')
        self.assertIn('scripts/run-html-check.sh', output)

    def test_site_comparison_uses_its_driver_and_omits_book_previews(self):
        # pages commit 86ff2e46, scripts/build-site.sh line 225.
        makefile = self.root / 'Makefile'
        text, replacements = re.subn(
            r'^(xhtml_nochunks: xsl_file = ).*$', r'\1xml/docbook2html_diff.xsl',
            (SOURCE / 'scripts/Makefile').read_text(), flags=re.M)
        self.assertEqual(replacements, 1)
        makefile.write_text(text)
        self.assertIn('xhtml_nochunks: xsl_file = xml/docbook2html_diff.xsl\n', text)
        self.assertIsNotNone(re.search(
            r'^\$\(builddir\)/xhtml_no_chunks\.done: nochunks = -nochunks$',
            text, re.M))
        self.assertIsNone(re.search(
            r'^\$\(builddir\)/xhtml_no_chunks\.done: xsl_file =',
            text, re.M))
        book = self.make('-n', 'offline=no', 'xhtml_nochunks')
        comparison = self.make('-n', 'offline=no', 'xhtml_nochunks', makefile=makefile)
        self.assertIn(f'-x {self.build}/xml/docbook2html_diff.xsl', comparison)
        self.assertNotIn('xhtml5/docbook.xsl', comparison)
        self.assertIn(f'-x {self.build}/xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl', book)
        self.assertIn('CLL_LINK_PREVIEWS=yes scripts/xhtml_postprocess_cleanup.sh', book)
        self.assertIn('CLL_LINK_PREVIEWS=no scripts/xhtml_postprocess_cleanup.sh', comparison)
        # The one-page form and the comparison pages load no audio script.
        for output in (book, comparison):
            self.assertIn('CLL_EXAMPLE_AUDIO=no \\\n', output)
        sections = self.make('-n', 'offline=no', 'xhtml_sections')
        self.assertIn('CLL_EXAMPLE_AUDIO=yes \\\n', sections)
        self.assertIn('CLL_LINK_PREVIEWS=yes scripts/xhtml_postprocess_cleanup.sh', sections)
        for output in (book, comparison):
            self.assertNotIn('xhtml_postprocess_offline.rb', output)

        if not shutil.which('ruby') or subprocess.run(
                ['ruby', '-rnokogiri', '-e', ''], capture_output=True).returncode != 0:
            return

        # Run the cleanup selected by each Makefile on the same rendered input.
        folder = self.build / 'xhtml_no_chunks'
        folder.mkdir()
        page = folder / 'index.html'
        for output, expected in ((book, 7), (comparison, 0)):
            page.write_text(self.fixture_page('book'))
            cleanup = next(line for line in output.splitlines()
                           if 'scripts/xhtml_postprocess_cleanup.sh' in line)
            result = subprocess.run(['env', *shlex.split(cleanup)], cwd=SOURCE,
                                    text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            tags = re.findall(r'(?:name|property)="(?:description|og:[^"]+|twitter:card|theme-color)"',
                              page.read_text())
            self.assertEqual(len(tags), expected)

    def test_coverage_archive_unchanged(self):
        (self.build / 'cll.pdf').write_text('coverage PDF')
        html = self.build / 'xhtml_no_chunks'
        html.mkdir()
        (html / 'index.html').write_text('coverage HTML')
        (html / 'sw.js').touch()
        for name in ('cll.xml', 'words-data.js', 'pdf.done', 'xhtml_no_chunks.done'):
            (self.build / name).touch()
        for name in ('first', 'second'):
            archive = self.root / name
            self.make('-o', 'clean', '-o', self.build / 'xhtml_no_chunks.driver',
                      'coverage', f'covcopydir={archive}')
            self.assertEqual((archive / 'cll.pdf').read_text(), 'coverage PDF')
            self.assertEqual((archive / 'cll-xhtml_no_chunks/index.html').read_text(), 'coverage HTML')
            self.assertFalse((archive / 'cll-xhtml_no_chunks/sw.js').exists())

    def test_bad_builddir_stops_before_any_recipe(self):
        # Parse-time guards (issue #271): no recipe line may print or run.
        for bad in ('', '/', str(self.root / 'elsewhere')):
            with self.subTest(builddir=bad):
                result = subprocess.run(
                    ['make', '--no-print-directory', '-f',
                     str(SOURCE / 'scripts/Makefile'),
                     f'builddir={bad}', 'chapters=chapters/01.xml',
                     'xhtml_nochunks'],
                    cwd=SOURCE, text=True, stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertIn('builddir', result.stdout)
                self.assertNotIn('scripts/merge.sh', result.stdout)
                self.assertNotIn('mkdir -p', result.stdout)
        for variable in ('copydir=/', 'covcopydir=/', 'epubnavdir=/tmp'):
            with self.subTest(variable=variable):
                result = subprocess.run(
                    ['make', '--no-print-directory', '-f',
                     str(SOURCE / 'scripts/Makefile'),
                     'builddir=build', variable,
                     'chapters=chapters/01.xml', 'xhtml_nochunks'],
                    cwd=SOURCE, text=True, stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertNotIn('scripts/merge.sh', result.stdout)

    def make_in_scratch_checkout(self, checkout, *args, env=None, builddir='build'):
        if env is None:
            env = dict(os.environ, PWD=str(checkout))
        return subprocess.run(
            ['make', '--no-print-directory', '-f',
             str(SOURCE / 'scripts/Makefile'), f'PWD={checkout}',
             f'builddir={builddir}', 'chapters=chapters/01.xml', *args],
            cwd=checkout, text=True, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, env=env)

    def test_linked_build_folder_cannot_reach_the_checkout(self):
        # Round 2 (Astra R1): the guard resolves links before clean walks
        # the build folder, so build -> ., build -> .. and a link to the
        # home folder all stop at parse time and the source file survives.
        for name in ('dot', 'dotdot', 'home'):
            with self.subTest(link=name):
                scratch = self.root / f'link-{name}'
                checkout = scratch / 'co'
                (checkout / 'chapters').mkdir(parents=True)
                source = checkout / 'chapters/source.xml'
                source.write_text('source')
                env = None
                if name == 'dot':
                    target = '.'
                elif name == 'dotdot':
                    target = '..'
                else:
                    fake_home = scratch / 'home'
                    fake_home.mkdir()
                    target = str(fake_home)
                    env = dict(os.environ, HOME=str(fake_home))
                (checkout / 'build').symlink_to(target, target_is_directory=True)
                result = self.make_in_scratch_checkout(checkout, 'clean', env=env)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertEqual(source.read_text(), 'source')

    def test_linked_build_folder_to_a_separate_folder_still_works(self):
        # The supported setup: build/ links to a separate folder, as on
        # /build. clean empties that folder and leaves the checkout alone.
        checkout = self.root / 'linked-co'
        (checkout / 'chapters').mkdir(parents=True)
        source = checkout / 'chapters/source.xml'
        source.write_text('source')
        real_build = self.root / 'linked-real-build'
        real_build.mkdir()
        junk = real_build / 'junk.pdf'
        junk.write_text('junk')
        dictionary = real_build / 'jbovlaste_fixture.xml'
        dictionary.write_text('keep')
        (checkout / 'build').symlink_to(real_build, target_is_directory=True)
        result = self.make_in_scratch_checkout(checkout, 'clean')
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertFalse(junk.exists())
        self.assertEqual(dictionary.read_text(), 'keep')
        self.assertEqual(source.read_text(), 'source')

    def scratch_checkout(self, name):
        checkout = self.root / name
        (checkout / 'chapters').mkdir(parents=True)
        source = checkout / 'chapters/source.xml'
        source.write_text('source')
        return checkout, source

    def test_build_link_into_the_source_tree_is_refused(self):
        # Round 3 (both reviewers, REAL): build -> chapters, and builddir
        # pointing into coverage/build (now outside build/), stop before
        # clean deletes a source.
        checkout, source = self.scratch_checkout('link-inside-co')
        (checkout / 'build').symlink_to('chapters', target_is_directory=True)
        result = self.make_in_scratch_checkout(checkout, 'clean')
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn('points into the source tree', result.stdout)
        self.assertEqual(source.read_text(), 'source')

        checkout, source = self.scratch_checkout('covdir-inside-co')
        (checkout / 'build').mkdir()
        (checkout / 'coverage/build').mkdir(parents=True)
        result = self.make_in_scratch_checkout(
            checkout, 'clean', builddir='coverage/build')
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn('points into the source tree', result.stdout)
        self.assertEqual(source.read_text(), 'source')

    def test_pwd_that_disagrees_with_the_working_folder_stops(self):
        checkout, source = self.scratch_checkout('pwd-co')
        (checkout / 'build').mkdir()
        decoy = self.root / 'pwd-decoy'
        (decoy / 'build').mkdir(parents=True)
        marker = decoy / 'build/marker.epub'
        marker.write_text('keep')
        env = dict(os.environ, PWD=str(decoy))
        result = subprocess.run(
            ['make', '--no-print-directory', '-f',
             str(SOURCE / 'scripts/Makefile'), 'builddir=build',
             'chapters=chapters/01.xml', 'clean'],
            cwd=checkout, text=True, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, env=env)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn('does not match the working folder', result.stdout)
        self.assertEqual(marker.read_text(), 'keep')
        self.assertEqual(source.read_text(), 'source')

    def test_resolved_build_folder_with_space_or_glob_is_refused(self):
        # Round 3 (Astra L2): a link target with a space or a wildcard
        # must not split or expand in the cleanup recipes.
        alt_build = self.root / 'alt-clean-build'
        alt_build.mkdir()
        checkout, source = self.scratch_checkout('space-co')
        external = self.root / 'external chapters'
        external.mkdir()
        junk = external / 'junk.pdf'
        junk.write_text('junk')
        (checkout / 'build').symlink_to(external, target_is_directory=True)
        result = self.make_in_scratch_checkout(
            checkout, 'ALLOW_OUTSIDE_BUILDDIR=yes', 'clean', builddir=str(alt_build))
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(source.read_text(), 'source')
        self.assertEqual(junk.read_text(), 'junk')

        checkout, source = self.scratch_checkout('glob-co')
        starred = self.root / 'build*'
        starred.mkdir()
        secret = self.root / 'build-secret'
        secret.mkdir()
        marker = secret / 'marker.pdf'
        marker.write_text('keep')
        (checkout / 'build').symlink_to(starred, target_is_directory=True)
        result = self.make_in_scratch_checkout(
            checkout, 'ALLOW_OUTSIDE_BUILDDIR=yes', 'clean', builddir=str(alt_build))
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(source.read_text(), 'source')
        self.assertEqual(marker.read_text(), 'keep')

    def test_guard_cannot_be_split_or_overridden(self):
        # Round 2 (Opus L1/L2, Astra L3): two-word folders and command-line
        # assignments to the guard's own variables must not get through.
        cases = [
            ['make', '--no-print-directory', '-f', str(SOURCE / 'scripts/Makefile'),
             'builddir=build /etc', 'chapters=chapters/01.xml', 'clean'],
            ['make', '--no-print-directory', '-f', str(SOURCE / 'scripts/Makefile'),
             'builddir=build', 'copydir=/a /b', 'chapters=chapters/01.xml', 'clean'],
            ['make', '--no-print-directory', '-f', str(SOURCE / 'scripts/Makefile'),
             'builddir=/etc', '_builddir_r=build', 'chapters=chapters/01.xml', 'clean'],
            ['make', '--no-print-directory', '-f', str(SOURCE / 'scripts/Makefile'),
             'builddir=/etc', '_defbuild_r=/etc', '_reject_outside=yes',
             'chapters=chapters/01.xml', 'clean'],
            ['make', '--no-print-directory', '-f', str(SOURCE / 'scripts/Makefile'),
             f'builddir={SOURCE}', 'ALLOW_OUTSIDE_BUILDDIR=yes',
             '_checkout_r=/nonexistent', '_home_r=/nonexistent',
             '_reject_forbidden=yes', 'chapters=chapters/01.xml', 'clean'],
            ['make', '--no-print-directory', '-f', str(SOURCE / 'scripts/Makefile'),
             'builddir=/etc', '_clean_dirs=build', 'chapters=chapters/01.xml', 'clean'],
        ]
        for command in cases:
            with self.subTest(command=command[4:-2]):
                result = subprocess.run(
                    command, cwd=SOURCE, text=True, stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    env=dict(os.environ, PWD=str(SOURCE)))
                self.assertNotEqual(result.returncode, 0, result.stdout)

    def test_mobi_target_is_removed(self):
        result = subprocess.run(
            ['make', '--no-print-directory', '-f', str(SOURCE / 'scripts/Makefile'),
             f'builddir={self.build}', 'ALLOW_OUTSIDE_BUILDDIR=yes',
             'chapters=chapters/01.xml', 'mobi'],
            cwd=SOURCE, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("No rule to make target 'mobi'", result.stdout)

    def test_changed_inputs_rebuild_and_other_files_do_not(self):
        cll_xml = self.build / 'cll.xml'
        processed = self.build / 'cll_processed_xhtml.xml'
        pdf_done = self.build / 'pdf.done'
        xhtml_done = self.build / 'xhtml_chapter_chunks.done'
        epub_source = self.build / 'epub-source/index.html'
        epub_html = self.build / 'epub-xhtml/index.html'
        for path in (cll_xml, processed, pdf_done, xhtml_done, epub_source, epub_html):
            self.touch_output(path)
        mp3 = next((SOURCE / 'assets/media/vreji').glob('*.mp3'))
        mp3_rel = mp3.relative_to(SOURCE).as_posix()
        upstream = [self.build / 'cll.xml', self.build / 'build-metadata']
        cases = [
            ('dictionary/all_words.xml', cll_xml, 'scripts/merge.sh', None),
            ('scripts/util.rb', cll_xml, 'scripts/merge.sh', None),
            ('assets/scripts/sance-next.js', cll_xml, 'regenerator', None),
            ('scripts/header.xml', cll_xml, 'scripts/merge.sh', None),
            ('dtd/docbook-5.0.dtd', processed, 'scripts/xml_preprocess.rb', upstream),
            ('scripts/util.rb', processed, 'scripts/xml_preprocess.rb', upstream),
            ('assets/fonts/crisa-regular.otf', pdf_done, 'prince', None),
            ('assets/media/logo.png', pdf_done, 'prince', None),
            ('scripts/prince_shave_index.js', pdf_done, 'prince', None),
            ('scripts/xml_prince_postprocess.rb', pdf_done, 'xml_prince_postprocess.rb', None),
            ('xml/docbook2html_config_common.xsl', pdf_done, 'docbook2html_config_prince.xsl', None),
            ('xml/docbook2html_config_headings.xsl', pdf_done, 'docbook2html_config_prince.xsl', None),
            ('scripts/header.xml', pdf_done, 'xml_prince_postprocess.rb', None),
            ('assets/fonts/crisa-regular.otf', xhtml_done, 'xhtml_chapter_chunks', None),
            ('assets/media/logo.png', xhtml_done, 'xhtml_chapter_chunks', None),
            (mp3_rel, xhtml_done, 'xhtml_chapter_chunks', None),
            ('xml/docbook2html_config_common.xsl', xhtml_done, 'docbook2html_config_chapter_chunks.xsl', None),
            ('xml/docbook2html_config_headings.xsl', xhtml_done, 'docbook2html_config_chapter_chunks.xsl', None),
            ('scripts/xhtml_postprocess_offline.rb', xhtml_done, 'xhtml_postprocess_offline.rb', None),
            ('scripts/example-recordings.tsv', xhtml_done, 'xhtml_chapter_chunks', None),
            ('scripts/sw.template.js', xhtml_done, 'sw.template.js', None),
            ('assets/scripts/offline.js', xhtml_done, 'xhtml_chapter_chunks', None),
            ('assets/fonts/crisa-regular.otf', epub_html, 'epub-xhtml', None),
            ('assets/media/logo.png', epub_html, 'epub-xhtml', None),
        ]
        for changed, target, needle, old in cases:
            with self.subTest(changed=changed, target=target.name):
                output = self.make('-n', f'-W{changed}', target, old=old)
                self.assertIn(needle, output)
                self.assertNotIn('Nothing to be done', output)
                self.assertNotIn('is up to date', output)
        for changed, target in (
                ('README.md', pdf_done),
                (mp3_rel, pdf_done),
                ('assets/media/examples', pdf_done),
                ('scripts/example-recordings.tsv', pdf_done),
                ('README.md', cll_xml)):
            with self.subTest(unchanged=changed, target=target.name):
                output = self.make('-n', f'-W{changed}', target)
                self.assertTrue(
                    'Nothing to be done' in output or 'is up to date' in output,
                    output)

    def test_full_book_outputs_run_the_mathml_checker(self):
        targets = ('xhtml_chapters', 'xhtml_sections', 'xhtml_nochunks', 'epub',
                   'pdf', 'pdf_weasyprint')
        book_chapters = ' '.join(sorted(str(path.relative_to(SOURCE))
                                        for path in (SOURCE / 'chapters').glob('*.xml')))
        full = self.make('-n', f'chapters={book_chapters}', 'offline=no', *targets)
        checker = 'python3 scripts/check-mathml-output.py'
        commands = [line for line in full.splitlines() if line.startswith(checker)]
        self.assertEqual(len(commands), len(targets))
        for expected in (
            f'--expect-cards "{self.build}/xhtml_chapter_chunks"',
            f'--expect-cards "{self.build}/xhtml_section_chunks"',
            f'--expect-cards "{self.build}/xhtml_no_chunks"',
            f'--epub-source "{self.build}/epub-xhtml" --expect-glossary "{self.build}/cll.tmp.epub"',
            f'"{self.build}/pdf/cll_processed_xhtml_pdf.html"',
            f'"{self.build}/weasyprint/cll_processed_xhtml_pdf.html.tmp"',
        ):
            self.assertTrue(any(line.startswith(f'{checker} {expected}') for line in commands), full)

        partial = self.make('-n', *targets)
        self.assertNotIn(checker, partial)
        for flags in ('-t', '-s -t', '-st'):
            with self.subTest(fast=flags):
                fast = self.make('-n', f'chapters={book_chapters}', f'test={flags}', *targets)
                self.assertNotIn(checker, fast)
                self.assertIn('window.CLL_WORDS = {};', fast)
        for flags in ('-s', '-t -s', '-ts'):
            with self.subTest(full=flags):
                solo = self.make('-n', f'chapters={book_chapters}', f'test={flags}', *targets)
                self.assertEqual(sum(line.startswith(checker) for line in solo.splitlines()),
                                 len(targets), solo)
        for pattern in ('chapters/*.xml', 'chapters/[0-9]*.xml chapters/a*.xml'):
            with self.subTest(pattern=pattern):
                glob = self.make('-n', 'offline=no', *targets, chapters=pattern)
                glob_commands = [line for line in glob.splitlines() if line.startswith(checker)]
                self.assertEqual(glob_commands, commands, glob)
                self.touch_output(self.build / 'cll.xml')
                merge = self.make('-n', '-Wchapters/18.xml', self.build / 'cll.xml', chapters=pattern)
                merge_command = next(line for line in merge.splitlines()
                                     if line.startswith('scripts/merge.sh '))
                self.assertEqual(shlex.split(merge_command)[3:], book_chapters.split())

    def test_mathml_gate_rejects_unchecked_html_on_retry(self):
        # The renderer reproduces the Chapter 18 error: a comma immediately
        # after a link containing an inline formula. Run the real HTML recipe
        # and checker with a small rendered page and card table.
        formula = ('<span class="math-nobreak"><math xmlns="http://www.w3.org/1998/Math/MathML">'
                   '<mi>x</mi></math></span>')
        markup = f'<p><a href="#target">{formula}</a>, then text.</p>'
        page = self.fixture_page('MathML').replace('</body>', f'{markup}</body>')
        fixture_page = self.root / 'rendered.html'
        fixture_page.write_text(page)
        xmlto = self.root / 'xmlto'
        xmlto.write_text(f'''#!/usr/bin/env python3
from pathlib import Path
import sys
args = sys.argv[1:]
out = Path(args[args.index('-o') + 1])
(out / 'index.html').write_bytes(Path({str(fixture_page)!r}).read_bytes())
print('xmlto fixture')
''')
        xmlto.chmod(0o755)
        fixture = self.root / 'fixture.mk'
        fixture.write_text(f'''include {SOURCE}/scripts/Makefile
{self.build}/cll.xml:
	touch "$@" "$(builddir)/sance.js"
{self.build}/cll_processed_xhtml.xml:
	touch "$@"
{self.build}/words-data.js:
	printf '%s\\n' 'window.CLL_WORDS = {{"w": {{"definition": {json.dumps(formula)}}}}};' > "$@"
''')
        env = dict(os.environ, PWD=str(SOURCE), CLL_BUILD_VERSION='fixture',
                   PATH=f'{self.root}:{os.environ["PATH"]}')
        done = self.build / 'xhtml_no_chunks.done'
        args = ('offline=no', 'xhtml_nochunks')
        kwargs = dict(makefile=fixture, old=(), env=env)
        cases = (
            ('wildcard', ('chapters=chapters/*.xml',), 2),
            ('fast', ('test=-t',), 0),
            ('after fast', (), 2),
            ('comparison', ('xsl_file=xml/docbook2html_diff.xsl',), 0),
            ('after comparison', (), 2),
        )
        for label, overrides, status in cases:
            with self.subTest(label=label):
                output = self.make(*overrides, *args, **kwargs, chapters=None, expected=status)
                self.assertEqual(done.exists(), status == 0, output)
                if status == 2:
                    self.assertIn('attached text beside inline MathML without a shared math-keep group', output)
                else:
                    self.assertNotIn('python3 scripts/check-mathml-output.py', output)

    def test_mathml_check_identifies_html_drivers_by_path(self):
        book_chapters = ' '.join(str(path) for path in sorted((SOURCE / 'chapters').glob('*.xml')))
        checker = 'python3 scripts/check-mathml-output.py --expect-cards'
        book_driver = f'{self.build}/xml/docbook-xsl-1.78.1/xhtml5/docbook.xsl'
        rel_book_driver = os.path.relpath(book_driver, SOURCE)
        diff_driver = 'xml/docbook2html_diff.xsl'
        build_diff_driver = f'{self.build}/xml/docbook2html_diff.xsl'
        for driver, should_check, previews in (
            (book_driver, True, 'yes'),
            (rel_book_driver, True, 'yes'),
            (diff_driver, False, 'no'),
            (f'./{diff_driver}', False, 'no'),
            (str(SOURCE / diff_driver), False, 'no'),
            (build_diff_driver, False, 'no'),
            ('xml/custom-book.xsl', True, 'no'),
        ):
            with self.subTest(driver=driver):
                output = self.make('-n', f'chapters={book_chapters}', 'offline=no',
                                   f'xsl_file={driver}', 'xhtml_nochunks')
                self.assertEqual(checker in output, should_check, output)
                self.assertIn(f'CLL_LINK_PREVIEWS={previews} scripts/xhtml_postprocess_cleanup.sh',
                              output)

    def test_epub_depends_on_the_epubcheck_scripts(self):
        self.touch_output(self.build / 'epub-source/index.html')
        for name, folder in (('cll.epub', 'epub-xhtml'), ('cll-tables.epub', 'epub-tables-xhtml'),
                             ('cll-ruby.epub', 'epub-ruby-xhtml')):
            epub = self.build / name
            self.touch_output(self.build / folder / 'index.html')
            self.touch_output(self.build / 'epub-cover.png')
            self.touch_output(epub)
            current = self.make('-n', epub)
            self.assertTrue(
                'Nothing to be done' in current or 'is up to date' in current, current)
            for script in ('scripts/run-epubcheck.sh', 'scripts/install-epubcheck.sh'):
                with self.subTest(epub=name, script=script):
                    output = self.make('-n', f'-W{script}', epub)
                    self.assertIn('scripts/run-epubcheck.sh', output)
                    self.assertNotIn('is up to date', output)

    # Issue #443: three ePub files from one xmlto run. cll.epub joins the
    # split examples, cll-tables.epub (the table ePub) does not, and
    # cll-ruby.epub (the ruby ePub) shows the examples that it can as ruby.
    def test_three_epub_files_share_one_xmlto_run(self):
        both = self.make('-n', 'epub', 'epub_tables', 'epub_ruby')
        self.assertEqual(both.count('xmlto -m xml/docbook2html_config_epub.xsl'), 1, both)
        self.assertIn('CLL_INTERLINEAR=epub scripts/xhtml_postprocess_cleanup.sh', both)
        for edition, option in (('tables', '--tables'), ('ruby', '--ruby')):
            with self.subTest(edition=edition):
                self.assertIn(f'CLL_INTERLINEAR=epub-{edition} scripts/xhtml_postprocess_cleanup.sh', both)
                self.assertIn('scripts/build_epub.sh "' + str(SOURCE) + '" ' + option, both)
                self.assertIn(f'scripts/run-epubcheck.sh {self.build}/cll-{edition}.tmp.epub', both)
                # The MathML check runs where its checker is in use, on each file.
                self.assertEqual(f'--epub-source "{self.build}/epub-xhtml"' in both,
                                 f'--epub-source "{self.build}/epub-{edition}-xhtml"' in both)
                alone = self.make('-n', f'epub_{edition}')
                self.assertNotIn('CLL_INTERLINEAR=epub scripts/', alone)
                self.assertNotIn(f'{self.build}/cll.tmp.epub', alone)

    def test_only_one_epub_target_remains(self):
        output = self.make('-n', 'epub')
        removed = self.make('-n', 'epub_rich', expected=2)
        self.assertIn("No rule to make target 'epub_rich'", removed)
        self.assertNotIn('cll-rich.epub', output)
        commands = [line for line in output.splitlines() if line.endswith(' --cover')]
        self.assertEqual(len(commands), 1, output)
        self.assertIn(f'CLL_EPUB_BUILD_DIR="{self.build}"', commands[0])

    def test_epub_cover_depends_on_each_libertine_face(self):
        cover = self.build / 'epub-cover.png'
        self.touch_output(cover)
        fonts = [*(f'assets/fonts/linux-libertine/LinLibertine_{face}.otf' for face in ('R', 'RB', 'RI', 'RBI')),
                 'assets/fonts/drakono/unicode-drakono.otf']
        for font in fonts:
            with self.subTest(font=font):
                output = self.make('-n', f'-W{font}', cover)
                self.assertIn(' --cover', output)

    def test_clean_keeps_the_epubcheck_install(self):
        # The checkout is make's working folder (CURDIR). Run in the
        # scratch root; the decoy tree outside it and any legacy
        # coverage/build folder outside build/ are never walked.
        coverage = self.build / 'coverage'
        coverage.mkdir(parents=True)
        gone = coverage / 'gone.pdf'
        gone.write_text('gone')
        legacy_coverage = self.root / 'coverage/build'
        legacy_coverage.mkdir(parents=True)
        legacy_keep = legacy_coverage / 'legacy.pdf'
        legacy_keep.write_text('do-not-delete-silently')
        unpacked_xsl = self.build / 'xml/docbook-xsl-1.78.1/xhtml5'
        unpacked_xsl.mkdir(parents=True)
        xsl_file = unpacked_xsl / 'docbook.xsl'
        xsl_file.write_text('<xsl/>')
        tool = self.build / 'tools/epubcheck'
        tool.mkdir(parents=True)
        jar = tool / 'epubcheck.jar'
        jar.write_text('jar')
        stamp = tool / '.sha256'
        stamp.write_text('abc\n')
        other = self.build / 'cll.epub'
        other.write_text('epub')
        work = self.build / 'weasyprint-work/cll-weasyprint.html'
        work.parent.mkdir(parents=True)
        work.write_text('working copy')
        outside_temporary = tempfile.TemporaryDirectory(prefix='cll-make-outside-')
        self.addCleanup(outside_temporary.cleanup)
        outside = Path(outside_temporary.name)
        (outside / 'build').mkdir()
        survivor = outside / 'build/survivor.epub'
        survivor.write_text('keep')
        result = self.make_in_scratch_checkout(self.root, 'clean')
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(jar.read_text(), 'jar')
        self.assertEqual(stamp.read_text(), 'abc\n')
        self.assertEqual(xsl_file.read_text(), '<xsl/>')
        self.assertEqual(legacy_keep.read_text(), 'do-not-delete-silently')
        self.assertFalse(other.exists())
        self.assertFalse(work.exists())
        self.assertFalse(gone.exists())
        self.assertEqual(survivor.read_text(), 'keep')
        realclean_res = self.make_in_scratch_checkout(self.root, 'realclean')
        self.assertEqual(realclean_res.returncode, 0, realclean_res.stdout)
        self.assertFalse(xsl_file.exists())
        self.assertEqual(legacy_keep.read_text(), 'do-not-delete-silently')

    def test_formatter_rebuilds_html_and_pdf_stays_unformatted(self):
        processed = self.build / 'cll_processed_xhtml.xml'
        targets = [
            (self.build / 'xhtml_no_chunks.done', False),
            (self.build / 'pdf.done', True),
            (self.build / 'weasyprint/cll_processed_xhtml_pdf.html', True),
            (self.build / 'epub-xhtml/index.html', False),
            (self.build / 'epub-tables-xhtml/index.html', False),
            (self.build / 'epub-ruby-xhtml/index.html', False),
        ]
        self.touch_output(self.build / 'cll.xml')
        self.touch_output(self.build / 'words-data.js')
        self.touch_output(processed)
        self.touch_output(self.build / 'epub-source/index.html')
        for path, _none in targets:
            self.touch_output(path)
        for helper in ('scripts/html_format.rb', 'scripts/html_whitespace_guard.rb', 'scripts/html_stylesheet_scan.rb', 'scripts/html_table_spans.rb'):
            for target, unformatted in targets:
                with self.subTest(helper=helper, target=target.name):
                    current = self.make('-n', '-o', self.build / 'xhtml_no_chunks.driver', target)
                    self.assertTrue(
                        'Nothing to be done' in current or 'is up to date' in current, current)
                    stale = self.make('-n', f'-W{helper}', target)
                    self.assertIn('xhtml_postprocess_cleanup.sh', stale)
                    self.assertNotIn('Nothing to be done', stale)
                    self.assertNotIn('is up to date', stale)
                    if unformatted:
                        self.assertIn('CLL_HTML_FORMAT=none', stale)
                    else:
                        self.assertNotIn('CLL_HTML_FORMAT=none', stale)

    @unittest.skipUnless(
        shutil.which('ruby') and subprocess.run(
            ['ruby', '-rnokogiri', '-e', ''], stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL).returncode == 0,
        'the real cleanup recipe needs ruby with nokogiri')
    def test_weasyprint_recipe_runs_twice_in_one_folder(self):
        # Run the processed-XHTML recipe twice in one build folder. Only
        # xmlto is stubbed; the cleanup and postprocess are the real ones.
        # Between the runs, leave the file the renderer used to write into
        # build/weasyprint/: HTML serialization, not XML. The cleanup parses
        # every XHTML-namespace file in that folder as XML, so on the old
        # layout the second run died on the leftover.
        stub = self.root / 'bin'
        stub.mkdir()
        xmlto = stub / 'xmlto'
        page = self.fixture_page('weasyprint')
        xmlto.write_text(f'''#!/usr/bin/env python3
import sys
from pathlib import Path
args = sys.argv[1:]
out = Path(args[args.index('-o') + 1])
out.mkdir(parents=True, exist_ok=True)
source = Path(args[-1])
(out / (source.stem + '.html')).write_text({page!r})
print('xmlto fixture')
''')
        xmlto.chmod(0o755)
        env = os.environ.copy()
        env['PATH'] = f'{stub}:{env["PATH"]}'
        env['PWD'] = str(SOURCE)
        self.touch_output(self.build / 'cll_processed_xhtml.xml')
        target = self.build / 'weasyprint/cll_processed_xhtml_pdf.html'
        self.make(target, env=env)
        self.assertIn('weasyprint fixture', target.read_text())
        leftover = self.build / 'weasyprint/cll-weasyprint.html'
        leftover.write_text(
            '<!doctype html>\n'
            '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
            '<meta charset="utf-8"></head><body><p>one<br>two</p>'
            '</body></html>')
        self.make('-Wassets/css/master.css', target, env=env)
        self.assertIn('weasyprint fixture', target.read_text())
        self.assertFalse(leftover.exists())

    def test_docbook_xsl_is_a_make_prerequisite_of_every_xmlto_consumer(self):
        # PR #546 A3: every xmlto consumer (including comparison drivers that
        # import docbook.xsl) must prepare the patched DocBook XSL tree first.
        old_upstream = [self.build / 'cll_processed_xhtml.xml', self.build / 'build-metadata',
                        self.build / 'cll.xml', self.build / 'words-data.js']
        prep_cmd = f'scripts/prepare-docbook-xsl.sh --quiet-if-ready "{self.build}"'
        for goal in (
            ('xhtml_chapters',),
            ('xhtml_sections',),
            ('xhtml_nochunks',),
            ('xsl_file=xml/docbook2html_diff.xsl', 'xhtml_nochunks'),
            ('pdf',),
            (self.build / 'weasyprint/cll_processed_xhtml_pdf.html',),
            (self.build / 'epub-xhtml/index.html',),
        ):
            with self.subTest(goal=goal):
                output = self.make('-n', 'offline=no', *goal, old=old_upstream)
                self.assertIn(prep_cmd, output)
                self.assertLess(output.index(prep_cmd), output.index('xmlto '))

    def test_offline_no_skips_the_generator(self):
        done = self.build / 'xhtml_no_chunks.done'
        self.touch_output(done)
        default = self.make('-n', '-Wscripts/xhtml_postprocess_offline.rb', done)
        self.assertIn('xhtml_postprocess_offline.rb', default)
        skipped = self.make('-n', '-Wscripts/xhtml_postprocess_offline.rb', 'offline=no', done)
        self.assertNotIn('xhtml_postprocess_offline.rb', skipped)
        self.assertIn('xhtml_postprocess_cleanup.sh', skipped)
        env = os.environ.copy()
        env['offline'] = 'no'
        from_env = self.make('-n', '-Wscripts/xhtml_postprocess_offline.rb', done, env=env)
        self.assertNotIn('xhtml_postprocess_offline.rb', from_env)
        self.assertIn('touch', from_env)


if __name__ == '__main__':
    unittest.main()
