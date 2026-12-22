#!/usr/bin/env python3
"""Removed legacy math markup still renders on comparison pages (issue #604).

Older editions wrote formulas as plain text in <dbmath> and
<dbinlinemath>. The chapters use MathML, so xml_preprocess.rb accepts
the legacy elements only inside removed text (revisionflag="deleted").
This fast test runs a small old/new chapter pair through the real
docbook-diff.py (from the pages branch) and the real
xml_preprocess.rb, and checks that the old formula survives, marked as
removed, while the same markup outside removed text stays an error.

It also checks that every element name the three older editions use
is still accepted somewhere: in the current chapters, in the DTD, or
as legacy markup in removed text. Removing one of those names breaks
this test before it breaks a comparison build.
"""
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PREPROCESS = ROOT / 'scripts' / 'xml_preprocess.rb'
IN_CI = (os.environ.get('CI', '').lower() == 'true'
         or os.environ.get('GITHUB_ACTIONS', '').lower() == 'true')

# Element names in chapters/*.xml of v1.1-2016-08-26-html,
# baseline/uncll-1.2.16 and v1.3.7, recorded for issue #604.
OLDER_ELEMENTS = {
    'anchor', 'article', 'attitudinal-scale', 'blockquote', 'bridgehead',
    'caption', 'chapter', 'citetitle', 'cmavo', 'cmavo-entry', 'cmavo-list',
    'cmavo-list-head', 'cmevla', 'colgroup', 'comment', 'compound-cmavo',
    'content', 'dbinlinemath', 'dbmath', 'definition', 'description',
    'diphthong', 'elidable', 'emphasis', 'example', 'filename',
    'foreignphrase', 'gismu', 'gloss', 'grammar-template', 'imagedata',
    'imageobject', 'indexterm', 'informaltable', 'interlinear-gloss',
    'interlinear-gloss-itemized', 'ipa', 'itemizedlist', 'jbo', 'jbophrase',
    'letteral', 'link', 'listitem', 'literallayout', 'lojbanization',
    'lujvo-making', 'mediaobject', 'member', 'mfrac', 'mi',
    'mmlinlinemath', 'mmlmath', 'mn', 'mo', 'modal-place', 'morphology',
    'mrow', 'msqrt', 'msup', 'natlang', 'orderedlist', 'para', 'phrase',
    'primary', 'programlisting', 'pronunciation', 'pseudo-cmavo', 'quote',
    'rafsi', 'rafsi-group', 'score', 'secondary', 'section', 'selbri',
    'selmaho', 'series', 'simplelist', 'subscript', 'sumti', 'superscript',
    'table', 'tbody', 'td', 'term', 'tertiary', 'textobject', 'th',
    'thead', 'title', 'tr', 'valsi', 'variablelist', 'varlistentry',
    'varname', 'veljvo', 'xref',
}
LEGACY_ELEMENTS = {'dbmath', 'dbinlinemath'}

OLD_CHAPTER = """<chapter xml:id="chapter-mekso"><title><anchor xml:id="c18"/>Mekso</title>
<section xml:id="section-one"><title><anchor xml:id="c18s1"/>One</title>
<example role="interlinear-gloss-example" xml:id="example-old"><title><anchor xml:id="c18e1"/></title>
<interlinear-gloss><jbo>li vo</jbo><gloss>the-number four</gloss><dbmath>4<subscript>0</subscript></dbmath></interlinear-gloss>
</example>
<para>Both <dbinlinemath>x<subscript>0</subscript> + 2 = 4</dbinlinemath> here.</para>
</section></chapter>
"""

NEW_CHAPTER = """<chapter xml:id="chapter-mekso"><title><anchor xml:id="c18"/>Mekso</title>
<section xml:id="section-one"><title><anchor xml:id="c18s1"/>One</title>
<example role="interlinear-gloss-example" xml:id="example-old"><title><anchor xml:id="c18e1"/></title>
<interlinear-gloss><jbo>li vo</jbo><gloss>the-number four</gloss><natlang><mmlinlinemath><mn>4</mn></mmlinlinemath></natlang></interlinear-gloss>
</example>
<para>Both <mmlinlinemath><mrow><mn>2</mn><mo>+</mo><mn>2</mn><mo>=</mo><mn>4</mn></mrow></mmlinlinemath> here.</para>
</section></chapter>
"""


def run_preprocess(xml_text):
    with tempfile.NamedTemporaryFile('w', suffix='.xml', delete=False) as handle:
        handle.write(xml_text)
        path = handle.name
    try:
        return subprocess.run(['ruby', str(PREPROCESS), path],
                              capture_output=True, text=True)
    finally:
        Path(path).unlink()


def load_diff_tool():
    for ref in ('origin/pages', 'pages', 'upstream/pages'):
        probe = subprocess.run(
            ['git', '-C', str(ROOT), 'cat-file', '-e', f'{ref}:scripts/docbook-diff.py'],
            capture_output=True, text=True)
        if probe.returncode == 0:
            return subprocess.run(
                ['git', '-C', str(ROOT), 'show', f'{ref}:scripts/docbook-diff.py'],
                check=True, capture_output=True, text=True).stdout
    return None


class LegacyMathTests(unittest.TestCase):
    def test_deleted_legacy_math_renders(self):
        book = ('<book xmlns:xlink="http://www.w3.org/1999/xlink">'
                + OLD_CHAPTER.replace('<dbmath>', '<dbmath revisionflag="deleted">')
                             .replace('<dbinlinemath>', '<dbinlinemath revisionflag="deleted">')
                + '</book>')
        result = run_preprocess(book)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('<mathphrase revisionflag="deleted" role="dbmath">4<subscript>0</subscript></mathphrase>',
                      result.stdout)
        self.assertIn('<mathphrase revisionflag="deleted" role="dbinlinemath">x<subscript>0</subscript> + 2 = 4</mathphrase>',
                      result.stdout)

    def test_legacy_math_outside_removed_text_is_an_error(self):
        for fragment in ('<para><dbinlinemath>2 + 2</dbinlinemath></para>',
                         '<para><dbinlinemath revisionflag="added">2 + 2</dbinlinemath></para>'):
            book = ('<book xmlns:xlink="http://www.w3.org/1999/xlink"><chapter><title>T</title>'
                    f'<section><title>S</title>{fragment}</section></chapter></book>')
            result = run_preprocess(book)
            self.assertNotEqual(result.returncode, 0, fragment)
            self.assertIn('outside removed text', result.stderr)

    def test_diff_then_preprocess(self):
        tool = load_diff_tool()
        if tool is None:
            if IN_CI:
                self.fail('docbook-diff.py from a pages ref is required in CI')
            self.skipTest('docbook-diff.py is not available from a pages ref')
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            for name, chapter in (('old', OLD_CHAPTER), ('new', NEW_CHAPTER)):
                (base / name / 'chapters').mkdir(parents=True)
                (base / name / 'chapters' / '18.xml').write_text(chapter, encoding='utf-8')
            out = base / 'out'
            shutil_copy = subprocess.run(['cp', '-r', str(base / 'new'), str(out)])
            self.assertEqual(shutil_copy.returncode, 0)
            tool_path = base / 'docbook-diff.py'
            tool_path.write_text(tool, encoding='utf-8')
            diff = subprocess.run(
                [sys.executable, str(tool_path), '--repo', str(ROOT),
                 str(base / 'old'), str(base / 'new'), str(out)],
                capture_output=True, text=True)
            self.assertEqual(diff.returncode, 0, diff.stderr[-2000:])
            annotated = (out / 'chapters' / '18.xml').read_text(encoding='utf-8')
            # The removed <dbmath> is flagged on the element itself and sits
            # beside an added <natlang> in the same <interlinear-gloss>:
            # the shape of the failed comparison build this guards.
            self.assertIn('<dbmath revisionflag="deleted">4<subscript>0</subscript></dbmath>', annotated)
            self.assertIn(
                '<natlang revisionflag="added">'
                '<mmlinlinemath><mn>4</mn></mmlinlinemath></natlang>',
                annotated)
            # The removed <dbinlinemath> carries the mark only on its
            # ancestor <para>.
            self.assertIn(
                '<para revisionflag="deleted">'
                'Both <dbinlinemath>x<subscript>0</subscript> + 2 = 4</dbinlinemath> here.</para>',
                annotated)
            book = ('<book xmlns:xlink="http://www.w3.org/1999/xlink">'
                    + annotated + '</book>')
            result = run_preprocess(book)
            self.assertEqual(result.returncode, 0, result.stderr[-2000:])
            self.assertIn(
                '<mathphrase revisionflag="deleted" role="dbmath">4<subscript>0</subscript></mathphrase>',
                result.stdout)
            self.assertIn(
                '<para revisionflag="deleted">Both '
                '<inlineequation role="dbinlinemath">'
                '<mathphrase role="dbinlinemath">x<subscript>0</subscript> + 2 = 4</mathphrase>',
                result.stdout)

    def test_older_element_names_stay_accepted(self):
        current = set()
        for path in (ROOT / 'chapters').glob('*.xml'):
            current.update(re.findall(r'<([A-Za-z_][\w.\-]*)(?:\s|>|/)',
                                      path.read_text(encoding='utf-8', errors='ignore')))
        dtd = (ROOT / 'dtd' / 'docbook-5.0.dtd').read_text(encoding='utf-8', errors='ignore')
        in_dtd = set(re.findall(r'<!ELEMENT ([\w.\-]+)', dtd))
        missing = OLDER_ELEMENTS - current - in_dtd - LEGACY_ELEMENTS
        self.assertEqual(missing, set(),
                         f'element names of older editions no longer accepted: {missing}')


if __name__ == '__main__':
    unittest.main()
