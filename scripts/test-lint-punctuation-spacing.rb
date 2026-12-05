require 'minitest/autorun'
require 'open3'
require 'tempfile'

class PunctuationSpacingLintTest < Minitest::Test
  LINTER = File.join(__dir__, 'lint-punctuation-spacing.rb')

  def lint(source, *extra_args)
    Tempfile.create(['punct', '.xml']) do |file|
      file.write("<chapter>#{source}</chapter>")
      file.flush
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, LINTER, *extra_args, file.path)
      after = File.read(file.path, encoding: 'UTF-8')
      [stdout, stderr, status, after]
    end
  end

  def test_flags_newline_and_same_line_space_before_punctuation
    _, errors, status, = lint(<<~XML)
      <para>In sentences like
      <xref linkend="ex1" />
      , it is easy.</para>
      <para>The cmavo <valsi>fa</valsi> , <valsi>fe</valsi> ; and <quote>hi</quote> : yes.</para>
      <para>Done (<valsi>ku</valsi> ). Loud <valsi>oi</valsi> ! Really <valsi>xu</valsi> ? End <valsi>vau</valsi>
      .</para>
      <para>See <link xlink:href="https://example.com/a/b">here</link> , and <xref linkend="ex1" />
      :</para>
    XML
    refute status.success?
    assert_includes errors, 'newline before "," after <xref>'
    assert_includes errors, 'space before "," after <valsi>'
    assert_includes errors, 'space before ";" after <valsi>'
    assert_includes errors, 'space before ":" after <quote>'
    assert_includes errors, 'space before ")" after <valsi>'
    assert_includes errors, 'space before "!" after <valsi>'
    assert_includes errors, 'space before "?" after <valsi>'
    assert_includes errors, 'newline before "." after <valsi>'
    assert_includes errors, 'space before "," after <link>'
    assert_includes errors, 'newline before ":" after <xref>'
    assert_includes errors, 'Found 10 punctuation spacing issues (3 newline, 7 same-line)'
  end

  def test_allows_clean_punctuation_and_normal_word_spaces
    stdout, errors, status, = lint(<<~XML)
      <para>In sentences like <xref linkend="ex1" />, it is easy.</para>
      <para>The cmavo <valsi>fa</valsi>, <valsi>fe</valsi>, and <valsi>fi</valsi> are tags.</para>
      <para><valsi>klama</valsi>
      means go.</para>
    XML
    assert status.success?, errors
    assert_includes stdout, 'Punctuation spacing passes'
  end

  def test_exempts_lojban_interlinear_verbatim_and_math_elements
    _, errors, status, = lint(<<~XML)
      <interlinear-gloss>
        <jbo><phrase>foo</phrase> .gy. , bar</jbo>
        <gloss><quote>foo</quote> , bar</gloss>
      </interlinear-gloss>
      <para><jbophrase>zoi gy. <phrase>John</phrase> .gy. cu jufra</jbophrase>.</para>
      <para><foreignphrase xml:lang="jbo"><phrase>John</phrase> .gy.</foreignphrase>.</para>
      <literallayout><valsi>foo</valsi>
      , bar</literallayout>
      <programlisting><literal>x</literal> , y</programlisting>
      <para><grammar-template><valsi>ke</valsi> , <valsi>ke'e</valsi></grammar-template></para>
      <dbmath><emphasis>a</emphasis> , b</dbmath>
      <para><dbinlinemath><emphasis>a</emphasis> , b</dbinlinemath></para>
      <informalequation><math xmlns="http://www.w3.org/1998/Math/MathML"><mi>x</mi> , <mi>y</mi></math></informalequation>
    XML
    assert status.success?, errors
  end

  def test_checks_prose_inside_natlang_and_equation_titles_and_after_inline_math
    _, errors, status, = lint(<<~XML)
      <interlinear-gloss>
        <jbo>coi</jbo>
        <natlang><quote>Hello</quote>
        , she said.</natlang>
      </interlinear-gloss>
      <equation><title>Using <valsi>li</valsi> , here</title><mathphrase><emphasis>a</emphasis> , b</mathphrase></equation>
      <para>Value <dbinlinemath>1 - B</dbinlinemath>
      , where B is a number.</para>
    XML
    refute status.success?
    assert_includes errors, 'newline before "," after <quote> (inside <natlang>)'
    assert_includes errors, 'space before "," after <valsi> (inside <title>)'
    assert_includes errors, 'newline before "," after <dbinlinemath> (inside <para>)'
    assert_includes errors, 'Found 3 punctuation spacing issues (2 newline, 1 same-line)'
  end

  def test_exempts_ellipsis_and_lojban_pause_dot_words
    _, errors, status, = lint(<<~XML)
      <para>Between <valsi>tu'e</valsi> ... <valsi>tu'u</valsi> lies text.</para>
      <para><place>x1</place> ... <place>x5</place></para>
      <para>Join <valsi>mi</valsi> .e <valsi>do</valsi>.</para>
    XML
    assert status.success?, errors
  end

  def test_fix_mode_removes_only_whitespace_before_punctuation
    input = <<~XML
      <para>See
        <xref linkend="ex1" />
        , and <valsi>fa</valsi>   ; keep &hellip; and <valsi>tu'e</valsi> ... <valsi>tu'u</valsi>.
      </para>
      <para><jbophrase>zoi gy. <phrase>Hi</phrase> .gy.</jbophrase>
      .</para>
    XML
    expected = "<chapter>" + <<~XML + "</chapter>"
      <para>See
        <xref linkend="ex1" />, and <valsi>fa</valsi>; keep &hellip; and <valsi>tu'e</valsi> ... <valsi>tu'u</valsi>.
      </para>
      <para><jbophrase>zoi gy. <phrase>Hi</phrase> .gy.</jbophrase>.</para>
    XML
    stdout, errors, status, after = lint(input, '--fix')
    assert status.success?, errors
    assert_includes stdout, 'Fixed 3 punctuation spacing issues (2 newline, 1 same-line)'
    assert_equal expected, after
  end
end
