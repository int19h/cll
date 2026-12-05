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

  def test_flags_newline_and_same_line_space_before_closing_punctuation
    _, errors, status, = lint(<<~XML)
      <para>In sentences like
      <xref linkend="ex1" />
      , it is easy.</para>
      <para>The cmavo <valsi>fa</valsi> , <valsi>fe</valsi> ; and <quote>hi</quote> : yes.</para>
      <para>Done (<valsi>ku</valsi> ). Bracket [<valsi>galtu</valsi>
      ]. Quotes “<valsi>ni</valsi>
      ” and ‘<valsi>ka</valsi> ’. Loud <valsi>oi</valsi> ! Really <valsi>xu</valsi> ? End <valsi>vau</valsi>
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
    assert_includes errors, 'newline before "]" after <valsi>'
    assert_includes errors, 'newline before "”" after <valsi>'
    assert_includes errors, 'space before "’" after <valsi>'
    assert_includes errors, 'space before "!" after <valsi>'
    assert_includes errors, 'space before "?" after <valsi>'
    assert_includes errors, 'newline before "." after <valsi>'
    assert_includes errors, 'space before "," after <link>'
    assert_includes errors, 'newline before ":" after <xref>'
    assert_includes errors, 'Found 13 punctuation spacing issues (5 newline, 8 same-line)'
  end

  def test_flags_newline_and_same_line_space_after_opening_punctuation
    _, errors, status, = lint(<<~XML)
      <bridgehead>selma'o NIhE (
        <xref linkend="sec1" />)
      </bridgehead>
      <para>Descriptor (      <valsi>le</valsi>, or [
        <valsi>pritu</valsi>]) and a “
        <valsi>ni</valsi>” or ‘ <valsi>ka</valsi>’.</para>
    XML
    refute status.success?
    assert_includes errors, 'newline after "(" before <xref> (inside <bridgehead>)'
    assert_includes errors, 'space after "(" before <valsi> (inside <para>)'
    assert_includes errors, 'newline after "[" before <valsi> (inside <para>)'
    assert_includes errors, 'newline after "“" before <valsi> (inside <para>)'
    assert_includes errors, 'space after "‘" before <valsi> (inside <para>)'
    assert_includes errors, 'Found 5 punctuation spacing issues (3 newline, 2 same-line)'
  end

  def test_flags_whitespace_at_inner_edges_of_quote_and_inline_simplelist_member
    _, errors, status, = lint(<<~XML)
      <para>Stress on <quote>
        <emphasis>George</emphasis>
      </quote> and <quote><phrase xml:lang="cmn-Latn">
        han <superscript>4</superscript>
      </phrase></quote> and <citetitle pubwork="article"> Title </citetitle>.</para>
      <para>One of <simplelist type="inline">
        <member>
          <letteral>b</letteral>
        </member>
        <member>
          or <letteral>z</letteral>
        </member>
      </simplelist>.</para>
      <interlinear-gloss>
        <jbo>do me la--.djan.</jbo>
        <gloss>You are <quote>
          that-named <quote>John</quote>.
        </quote></gloss>
      </interlinear-gloss>
    XML
    refute status.success?
    assert_includes errors, 'leading newline inside <quote> (inside <para>)'
    assert_includes errors, 'trailing newline inside <quote> (inside <para>)'
    assert_includes errors, 'leading space inside <citetitle> (inside <para>)'
    assert_includes errors, 'trailing space inside <citetitle> (inside <para>)'
    assert_includes errors, 'leading newline inside <member> (inside <simplelist>)'
    assert_includes errors, 'trailing newline inside <member> (inside <simplelist>)'
    assert_includes errors, 'leading newline inside <quote> (inside <gloss>)'
    assert_includes errors, 'trailing newline inside <quote> (inside <gloss>)'
    assert_includes errors, 'Found 12 punctuation spacing issues (10 newline, 2 same-line)'
  end

  def test_allows_clean_punctuation_non_inline_simplelists_and_quoted_lojban
    stdout, errors, status, = lint(<<~XML)
      <para>In sentences like (<xref linkend="ex1" />), it is easy.</para>
      <para>The cmavo [<valsi>fa</valsi>], “<valsi>fe</valsi>”, and ‘<valsi>fi</valsi>’ are tags.</para>
      <para>One of <simplelist type="inline"><member><letteral>b</letteral></member><member>or <letteral>z</letteral></member></simplelist>.</para>
      <para><simplelist type="horiz" columns="2">
        <member>
          <rafsi>-ger-</rafsi>,
        </member>
        <member>
          <rafsi>-gerku</rafsi>
        </member>
      </simplelist></para>
      <para><quote xml:lang="jbo"><foreignphrase role="zbalermorna" xml:lang="jbo">  abc  </foreignphrase></quote>.</para>
      <para><quote xml:lang="jbo">zoi <emphasis>gy</emphasis> . .gy.</quote></para>
    XML
    assert status.success?, errors
    assert_includes stdout, 'Punctuation spacing passes'
  end

  def test_exempts_lojban_interlinear_verbatim_and_math_elements
    _, errors, status, = lint(<<~XML)
      <interlinear-gloss>
        <jbo><phrase>foo</phrase> .gy. , bar</jbo>
        <gloss>The-number (
          <dbinlinemath>n</dbinlinemath> ) , <quote>foo</quote> , bar</gloss>
      </interlinear-gloss>
      <para><jbophrase>zoi gy. <phrase>John</phrase> .gy. cu jufra</jbophrase>.</para>
      <para><foreignphrase xml:lang="jbo"><phrase>John</phrase> .gy.</foreignphrase>.</para>
      <literallayout>( <valsi>foo</valsi>
      , bar ) <quote> x </quote></literallayout>
      <programlisting>( <literal>x</literal> , y )</programlisting>
      <para><grammar-template>( <valsi>ke</valsi> , <valsi>ke'e</valsi> )</grammar-template></para>
      <dbmath>( <emphasis>a</emphasis> , b )</dbmath>
      <para><dbinlinemath>( <emphasis>a</emphasis> , b )</dbinlinemath></para>
      <informalequation><math xmlns="http://www.w3.org/1998/Math/MathML">( <mi>x</mi> , <mi>y</mi> )</math></informalequation>
    XML
    assert status.success?, errors
  end

  def test_checks_prose_inside_natlang_and_equation_titles_and_after_inline_math
    _, errors, status, = lint(<<~XML)
      <interlinear-gloss>
        <jbo>coi</jbo>
        <natlang>The selbri (
          <valsi>sisti</valsi>) <quote>
            <emphasis>Hello</emphasis>
          </quote>
        , she said.</natlang>
      </interlinear-gloss>
      <equation><title>Using ( <valsi>li</valsi> , here)</title><mathphrase>( <emphasis>a</emphasis> , b )</mathphrase></equation>
      <para>Value (<dbinlinemath>1 - B</dbinlinemath>
      , where B is a number).</para>
    XML
    refute status.success?
    assert_includes errors, 'newline after "(" before <valsi> (inside <natlang>)'
    assert_includes errors, 'leading newline inside <quote> (inside <natlang>)'
    assert_includes errors, 'trailing newline inside <quote> (inside <natlang>)'
    assert_includes errors, 'newline before "," after <quote> (inside <natlang>)'
    assert_includes errors, 'space after "(" before <valsi> (inside <title>)'
    assert_includes errors, 'space before "," after <valsi> (inside <title>)'
    assert_includes errors, 'newline before "," after <dbinlinemath> (inside <para>)'
    assert_includes errors, 'Found 7 punctuation spacing issues (5 newline, 2 same-line)'
  end

  def test_exempts_ellipsis_and_lojban_pause_dot_words
    _, errors, status, = lint(<<~XML)
      <para>Between <valsi>tu'e</valsi> ... <valsi>tu'u</valsi> lies text.</para>
      <para><place>x1</place> ... <place>x5</place></para>
      <para>Join <valsi>mi</valsi> .e <valsi>do</valsi>.</para>
    XML
    assert status.success?, errors
  end

  def test_fix_mode_handles_adjacent_and_wrapper_inner_edges
    input = <<~XML
      <para>See (
        <xref linkend="ex1" />
        , (
        <valsi>fa</valsi>   )); [
        <valsi>pritu</valsi>
        <valsi>galtu</valsi>
        ]; “
        <valsi>ni</valsi>
        ”; <quote>
        <emphasis>George</emphasis>
      </quote>; <quote><phrase xml:lang="cmn-Latn">
        han
        <superscript>4</superscript>
      </phrase></quote>; <simplelist type="inline">
        <member>
          <letteral>b</letteral>
        </member>
        <member>
          or
          <letteral>z</letteral>
        </member>
      </simplelist>.
      </para>
    XML
    expected = "<chapter>" + <<~XML + "</chapter>"
      <para>See (<xref linkend="ex1" />, (<valsi>fa</valsi>)); [<valsi>pritu</valsi>
        <valsi>galtu</valsi>]; “<valsi>ni</valsi>”; <quote><emphasis>George</emphasis></quote>; <quote><phrase xml:lang="cmn-Latn">han
        <superscript>4</superscript></phrase></quote>; <simplelist type="inline">
        <member><letteral>b</letteral></member>
        <member>or
          <letteral>z</letteral></member>
      </simplelist>.
      </para>
    XML
    stdout, errors, status, after = lint(input, '--fix')
    assert status.success?, errors
    assert_includes stdout, 'Fixed 16 punctuation spacing issues (15 newline, 1 same-line)'
    assert_equal expected, after
  end
end
