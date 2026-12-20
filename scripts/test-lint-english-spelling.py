#!/usr/bin/env python3
"""Self-tests for scripts/lint-english-spelling.py (issue #518)."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True

SCRIPT = Path(__file__).resolve().parent / 'lint-english-spelling.py'
SPEC = importlib.util.spec_from_file_location('lint_english_spelling', SCRIPT)
LINT = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(LINT)


class LintEnglishSpellingTests(unittest.TestCase):
    def check_xml(self, xml_body, allowlist_text='# sorted\nLojban\ncmavo\nselma\'o\n'):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            allow_path = tmp_path / 'allow.txt'
            allow_path.write_text(allowlist_text, encoding='utf-8')
            xml_path = tmp_path / 'chapter.xml'
            xml_path.write_text(xml_body, encoding='utf-8')
            errors, used = LINT.check_files([xml_path], allowlist_path=allow_path)
            return errors, used

    def test_clean_prose_and_excluded_lojban_examples_and_code(self):
        xml = """\
<chapter xml:id="chapter-test">
  <title>A brief introduction to Lojban</title>
  <para>
    Every cmavo belongs to a selma'o, such as <valsi>klama</valsi> or
    <jbophrase>mi klama lo zarci</jbophrase>, and code like
    <code>zoi_word_2</code> or <literal>xyzwvq</literal> is skipped.
  </para>
  <example xml:id="ex-1" role="interlinear-gloss-example">
    <title>
      <indexterm type="general"><primary>clean index entry</primary></indexterm>
    </title>
    <interlinear-gloss>
      <jbo>mi klama lo zarci</jbo>
      <gloss>xyzzy-ignored-inside-example</gloss>
      <natlang>unspellchecked-example-body</natlang>
    </interlinear-gloss>
  </example>
  <informaltable role="parallel-text">
    <tr>
      <td xml:lang="jbo">.i la mulis. klama le bartu</td>
      <td>So Mooli went outside to play.</td>
    </tr>
  </informaltable>
</chapter>
"""
        errors, _ = self.check_xml(
            xml,
            allowlist_text='# sorted\nLojban\nMooli\ncmavo\nselma\'o\n',
        )
        self.assertEqual(errors, [])

    def test_flags_prose_and_parallel_english_typos(self):
        xml = """\
<chapter xml:id="chapter-test">
  <title>Test</title>
  <para>It is a symmmetrical construction using Linnaean binomals.</para>
  <informaltable role="parallel-text">
    <tr>
      <td xml:lang="jbo">.i mi klama le bartu</td>
      <td>I went oustide to play.</td>
    </tr>
  </informaltable>
</chapter>
"""
        errors, _ = self.check_xml(xml)
        joined = '\n'.join(errors)
        self.assertIn("unknown word 'symmmetrical'", joined)
        self.assertIn("unknown word 'binomals'", joined)
        self.assertIn("unknown word 'oustide'", joined)
        self.assertNotIn('klama', joined)
        self.assertNotIn('bartu', joined)

    def test_flags_indexterm_typos_including_inside_examples(self):
        xml = """\
<chapter xml:id="chapter-test">
  <title>Test</title>
  <para>
    <indexterm type="lojban-word">
      <primary>jai</primary>
      <secondary>meaning withut modal</secondary>
    </indexterm>
    <indexterm type="lojban-word">
      <primary>me'o</primary>
      <secondary>compared with &quot;l&quot;a relation</secondary>
    </indexterm>
  </para>
  <example xml:id="ex-idx">
    <title>
      <indexterm type="general"><primary>Arthur Rubenstein</primary></indexterm>
    </title>
    <para>ignored example body zzzxxx</para>
  </example>
</chapter>
"""
        errors, _ = self.check_xml(xml)
        joined = '\n'.join(errors)
        self.assertIn("unknown word 'withut'", joined)
        self.assertIn('mid-word quote in \'"l"a\'', joined)
        self.assertIn("unknown word 'Rubenstein'", joined)
        self.assertNotIn('jai', joined)
        self.assertNotIn("me'o", joined)
        self.assertNotIn('zzzxxx', joined)

    def test_flags_midword_quote_and_detached_suffix(self):
        xml = """\
<chapter xml:id="chapter-test">
  <title>Test</title>
  <para>This sound doesn<quote>t quite exist. It</quote>s similar, and she<quote>s here. We can</quote>t do that.</para>
  <para>Multiple
    <valsi>ki'o</valsi>
    s appear here, whereas four <quote>e</quote>s and <valsi>zei</valsi>s are fine.
  </para>
</chapter>
"""
        errors, _ = self.check_xml(xml)
        joined = '\n'.join(errors)
        self.assertIn('mid-word <quote>', joined)
        self.assertIn('mid-word </quote>', joined)
        self.assertIn("unknown word 'doesn'", joined)
        self.assertIn("detached suffix 's' after inline element", joined)

    def test_skips_chapter_21_grammar_variablelists_only(self):
        xml = """\
<chapter xml:id="chapter-grammars">
  <title>Formal grammars</title>
  <section xml:id="section-EBNF">
    <title>EBNF</title>
    <para>Normal prose is checked for symmmetrical typos.</para>
    <variablelist>
      <varlistentry>
        <term>bridi_tail_2 =</term>
        <listitem><para>selbri_3 gihek_stag_bo</para></listitem>
      </varlistentry>
    </variablelist>
  </section>
  <section xml:id="section-other">
    <title>Other</title>
    <variablelist>
      <varlistentry>
        <term>Prose list</term>
        <listitem><para>Checked prose catches oustide here.</para></listitem>
      </varlistentry>
    </variablelist>
  </section>
</chapter>
"""
        errors, _ = self.check_xml(xml, allowlist_text='# sorted\nEBNF\n')
        joined = '\n'.join(errors)
        self.assertIn("unknown word 'symmmetrical'", joined)
        self.assertIn("unknown word 'oustide'", joined)
        self.assertEqual(len(errors), 2, joined)

    def test_allowlist_case_and_sort_validation(self):
        xml = '<chapter><title>Test</title><para>lojban and Bridi and CURTSEY.</para></chapter>\n'
        errors, _ = self.check_xml(
            xml,
            allowlist_text='# sorted\nLojban\nbridi\ncurtsey\n',
        )
        # Capitalized allowlist entry 'Lojban' must not permit lowercase 'lojban',
        # while lowercase 'bridi' and 'curtsey' permit 'Bridi' and 'CURTSEY'.
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("unknown word 'lojban'", errors[0])

        # Unsorted or duplicate allowlist entries must fail validation.
        unsorted_errors, _ = self.check_xml(
            '<chapter><title>Test</title><para>Clean text.</para></chapter>\n',
            allowlist_text='# unsorted\ntanru\nbridi\nbridi\n',
        )
        joined = '\n'.join(unsorted_errors)
        self.assertIn('allowlist out of sorted order', joined)
        self.assertIn("duplicate allowlist entry 'bridi'", joined)

    def test_textobject_checks_prose_and_skips_quoted_captions_and_text_diagram(self):
        xml = """\
<chapter xml:id="chapter-test">
  <title>Test</title>
  <mediaobject>
    <textobject><phrase>Two men stand oustide above the caption "coi lojban.".</phrase></textobject>
    <textobject role="text-diagram"><phrase>┌── xyzzy ──┐</phrase></textobject>
    <imageobject><imagedata fileref="assets/media/chapter-about.png" /></imageobject>
  </mediaobject>
</chapter>
"""
        errors, _ = self.check_xml(xml)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("unknown word 'oustide'", errors[0])

    def test_cli_exit_code_on_bad_and_good_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            good = Path(tmp) / 'good.xml'
            bad = Path(tmp) / 'bad.xml'
            good.write_text('<chapter><title>Hello</title><para>Clean English prose.</para></chapter>\n', encoding='utf-8')
            bad.write_text('<chapter><title>Hello</title><para>A symmmetrical typo.</para></chapter>\n', encoding='utf-8')

            ok_run = subprocess.run(
                [sys.executable, str(SCRIPT), str(good)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(ok_run.returncode, 0, ok_run.stderr)

            bad_run = subprocess.run(
                [sys.executable, str(SCRIPT), str(bad)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(bad_run.returncode, 1)
            self.assertIn("unknown word 'symmmetrical'", bad_run.stderr)


if __name__ == '__main__':
    unittest.main()
