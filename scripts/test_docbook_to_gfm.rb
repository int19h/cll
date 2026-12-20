#!/usr/bin/env ruby
# Fixture tests for the GFM converter (issue #560). Each test converts a
# small book with fixed numbering context and branding and compares the
# emitted Markdown bytes with the expected text.
require 'minitest/autorun'
require 'tmpdir'
require_relative 'docbook_to_gfm'

class DocBookGfmTest < Minitest::Test
  TMP = File.expand_path('../build/gfm-tests', __dir__)
  FileUtils.mkdir_p(TMP)

  INFO = <<~XML
    <info><title>Test Book</title>
    <author><personname><firstname>Ada</firstname><surname>Lovelace</surname></personname></author>
    <othercredit><orgname>revised by the community</orgname></othercredit>
    <releaseinfo><phrase role="release-version">test-1.0+abc1234</phrase><phrase role="release-separator"> │ </phrase><phrase role="release-date">2026-01-02</phrase></releaseinfo>
    <othercredit><orgname role="publication-notice">(not an official publication)</orgname></othercredit></info>
  XML

  def convert(body, processed: nil)
    Dir.mktmpdir('gfm-', TMP) do |dir|
      xml = "<book>#{INFO}#{body}</book>"
      merged = File.join(dir, 'merged.xml')
      File.write(merged, xml)
      proc_path = File.join(dir, 'processed.xml')
      File.write(proc_path, processed || xml)
      return DocBookGfm.new(merged, proc_path).convert(File.join(dir, 'out'))
    end
  end

  def chapter(body)
    <<~XML
      <chapter xml:id="chapter-test"><title><anchor xml:id="c1" />Testing</title>
      <section xml:id="section-one"><title><anchor xml:id="c1s1" />First section</title>
      #{body}
      </section></chapter>
    XML
  end

  def test_heading_reading_key_and_running_head
    out = convert(chapter('<para>Hello.</para>'))
    text = out['01.md']
    assert_includes text, "<a name=\"chapter-test\"></a>\n\n# Chapter 1. Testing\n\n" \
      'Test Book · test-1.0+abc1234 · [Contents](README.md) · [Reading key](README.md#reading-key)'
    assert_includes text, "<a name=\"section-one\"></a>\n\n## 1.1. First section"
    readme = out['README.md']
    assert_includes readme, "# Test Book\n\nAda Lovelace\n\nrevised by the community\n\ntest-1.0+abc1234 │ 2026-01-02\n\n(not an official publication)"
    assert_includes readme, '<a name="reading-key"></a>'
    assert_includes readme, '- [Chapter 1. Testing](01.md#chapter-test)'
    assert_includes readme, '  - [1.1. First section](01.md#section-one)'
  end

  def test_example_ids_resolve_before_case_folding
    body = <<~XML
      <example xml:id="example-random-id-qj4M"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo>lijda</jbo><gloss>religion</gloss></interlinear-gloss></example>
      <example xml:id="example-random-id-qJ4M"><title><anchor xml:id="c1e1d2" /></title>
      <interlinear-gloss><jbo>blanu</jbo><gloss>blue</gloss></interlinear-gloss></example>
      <para>See <xref linkend="example-random-id-qj4M" /> and <xref linkend="example-random-id-qJ4M" />.</para>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, '**Example 1.1** <a name="c1e1d1"></a>'
    assert_includes text, '**Example 1.2** <a name="c1e1d2"></a>'
    assert_includes text, 'See [Example 1.1](#c1e1d1) and [Example 1.2](#c1e1d2).'
    assert_includes text, "| *lijda*  |\n| -------- |\n| religion |"
  end

  def test_padded_gloss_and_plain_gloss_row
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo>mi klama lo zarci</jbo><gloss>I go-to the market</gloss>
      <natlang>I go to the market.</natlang></interlinear-gloss></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, <<~MD.chomp
      | *mi* | *klama* | *lo* | *zarci* |
      | ---- | ------- | ---- | ------- |
      | I    | go-to   | the  | market  |

      > I go to the market.
    MD
  end

  def test_itemized_example_with_empty_and_surplus_comment
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss-itemized>
      <jbo><sumti>mi</sumti><elidable>cu</elidable><selbri>melbi</selbri></jbo>
      <gloss><sumti>I</sumti><elidable></elidable><selbri>is-beautiful</selbri><comment>added weight</comment></gloss>
      </interlinear-gloss-itemized></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, <<~MD.chomp
      |      |        |              |
      | ---- | ------ | ------------ |
      | *mi* | *[cu]* | ***melbi***  |
      | I    | -      | is-beautiful |

      _added weight_
    MD
  end

  def test_stacked_rows_and_joined_continuation
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo>mi klama</jbo><gloss>I go</gloss></interlinear-gloss>
      <interlinear-gloss><jbo>… do stali</jbo><gloss>… you stay</gloss>
      <natlang>I go; you stay.</natlang></interlinear-gloss></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, <<~MD.chomp
      | *mi* | *klama* | *do* | *stali* |
      | ---- | ------- | ---- | ------- |
      | I    | go      | you  | stay    |

      > I go; you stay.
    MD
  end

  def test_inline_and_block_validity
    body = <<~XML
      <para>Because <valsi>gismu</valsi> exists, <valsi valid="false">kismu</valsi> and <jbophrase valid="iffy">ma'oi ba</jbophrase> differ.</para>
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo valid="false">ti .djan.</jbo><gloss>This is-a-John.</gloss></interlinear-gloss></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, '†*kismu*'
    assert_includes text, '‡*ma\'oi ba*'
    assert_includes text, "**[invalid here]**\n\n| *ti* | *.djan.*   |"
  end

  def test_example_families
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <pronunciation><jbo>.i.ai</jbo><ipa>[ʔi ʔaj]</ipa><natlang>Ee! Eye!</natlang></pronunciation></example>
      <example xml:id="e2"><title><anchor xml:id="c1e1d2" /></title>
      <compound-cmavo><jbo>.iseci'i</jbo><jbo>.i se ci'i</jbo></compound-cmavo></example>
      <example xml:id="e3"><title><anchor xml:id="c1e1d3" /></title>
      <lujvo-making><jbo>mamtypatfu</jbo><veljvo>mamta patfu</veljvo>
      <gloss><quote>mother father</quote></gloss></lujvo-making></example>
      <example xml:id="e4"><title><anchor xml:id="c1e1d4" /></title>
      <lujvo-making><jbo>zbasai</jbo><rafsi>zba + sai</rafsi>
      <score><dbinlinemath>(1000 * 6) - 3 = 5997</dbinlinemath></score></lujvo-making></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "*.i.ai*\n\n`[ʔi ʔaj]`\n\n> Ee! Eye!"
    assert_includes text, "*.iseci'i*\n\n*.i se ci'i*"
    assert_includes text, "*mamtypatfu*\n\nfrom *mamta patfu*\n\n**“mother father”**"
    assert_includes text, "*zbasai*\n\n*zba + sai*\n\n`(1000 * 6) - 3 = 5997`"
  end

  def test_lojbanization
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <lojbanization><natlang>spaghetti <comment>(from English or Italian)</comment></natlang>
      <jbo>spageti <comment xml:lang="en">(Lojbanize)</comment></jbo></lojbanization></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "> spaghetti _(from English or Italian)_\n\n*spageti* _(Lojbanize)_"
  end

  def test_status_note_definition_and_template
    body = <<~XML
      <para role="status-note" condition="status:llg-ratified;also:checkpointed,historical;date:2020-04-18">Older texts differ.</para>
      <definition><content><place>x1</place> is identical with <place>x2</place></content></definition>
      <grammar-template>.i [na] [se] JA [nai]</grammar-template>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, '> **[Ratified by the LLG, 2020-04-18](a03.md#status-legend)** (also: BPFK checkpoint, First-edition rule) Older texts differ.'
    assert_includes text, '> **Definition** x₁ is identical with x₂'
    assert_includes text, '> **Pattern** `.i [na] [se] JA [nai]`'
  end

  def test_repeated_cmavo_columns_and_language_span_table
    body = <<~XML
      <cmavo-list><cmavo-entry><cmavo>nu</cmavo><description>event</description>
      <gismu>nun-</gismu><rafsi>nun</rafsi><description>state</description></cmavo-entry></cmavo-list>
      <informaltable><tr><td colspan="0">English:</td></tr>
      <tr><td><valsi>merko</valsi></td><td>American</td></tr></informaltable>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "| cmavo | meaning 1 | gismu | rafsi | meaning 2 |\n| --- | --- | --- | --- | --- |\n| *nu* | event | *nun-* | *nun* | state |"
    assert_includes text, "| English: |  |\n| --- | --- |\n| *merko* | American |"
  end

  def test_nested_caption_gloss_and_parallel_text
    body = <<~XML
      <informaltable role="parallel-text"><thead><tr><th xml:lang="jbo">ba carvi</th><th>Rains</th></tr></thead>
      <tbody><tr><td xml:lang="jbo">.i ba carvi</td><td>It will rain</td></tr></tbody></informaltable>
      </section><section xml:id="section-captions"><title>Captions</title>
      <informaltable><tr><td><link linkend="chapter-test">Chapter 1</link></td>
      <td><interlinear-gloss><jbo>coi rodo</jbo><gloss>Hello all</gloss></interlinear-gloss></td></tr></informaltable>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, '**[Chapter 1](#chapter-test)**'
    assert_includes text, "| *coi* | *rodo* |\n| ----- | ------ |\n| Hello | all    |"
    assert_includes text, "| *ba carvi* | Rains |\n| --- | --- |\n| *.i ba carvi* | It will rain |"
  end

  def test_math_paths_and_literal_dollar
    body = <<~XML
      <para>The sign $ ends a price, and <dbinlinemath>x<subscript>3</subscript> = 1</dbinlinemath> is text.</para>
      <para>Inline <mmlinlinemath><mrow><mn>3</mn><mo>&#x2062;</mo><mi>x</mi></mrow></mmlinlinemath> here.</para>
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <mmlmath><mrow><mn>3</mn><mo>&#x2062;</mo><mi>x</mi><mo>+</mo><mn>2</mn><mo>&#x2062;</mo><mi>y</mi></mrow></mmlmath></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, 'The sign `$` ends a price, and `x₃ = 1` is text.'
    assert_includes text, 'Inline $3x$ here.'
    assert_includes text, "```math\n3x + 2y\n```"
  end

  def test_chapter_two_diagram_is_text
    body = <<~XML
      <mediaobject><textobject><phrase>
            bridi
            ______|______
            John       Sam
      </phrase></textobject><imageobject><imagedata fileref="assets/media/chapter-2-diagram.svg.png" /></imageobject></mediaobject>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "```text\nbridi\n______|______\nJohn       Sam\n```"
    refute_includes text, 'chapter-2-diagram'
  end

  def test_peg_directive_ebnf_and_cross_reference
    body = <<~XML
      </section>
      <section xml:id="section-peg-grammar"><title>PEG</title>
      <section xml:id="peg-a"><title>Words</title><variablelist>
      <varlistentry><term>lojban_word &#8592;</term><listitem><para>CMEVLA / CMAVO</para></listitem></varlistentry>
      <varlistentry><term>zoi_open &#8592;</term><listitem><para>lojban_word <emphasis>#: PUSH</emphasis></para></listitem></varlistentry>
      </variablelist></section></section>
      <section xml:id="section-EBNF"><title>EBNF</title><variablelist>
      <varlistentry><term><anchor xml:id="b0" /><anchor xreflabel="BNF rule #0" xml:id="cll_bnf-0" />text <subscript>0</subscript> =</term><listitem><para>[paragraphs]</para></listitem></varlistentry>
      <varlistentry><term><anchor xml:id="b4" /><anchor xreflabel="BNF rule #4" xml:id="cll_bnf-4" />paragraphs <subscript>4</subscript> =</term><listitem><para>paragraph</para></listitem></varlistentry>
      </variablelist></section>
      <section xml:id="section-cross-reference"><title>Cross-reference</title><variablelist>
      <varlistentry><term>paragraph</term><listitem><para><xref linkend="cll_bnf-4" /><subscript>4</subscript></para></listitem></varlistentry>
      <varlistentry><term>paragraphs</term><listitem><para><xref linkend="cll_bnf-0" /><subscript>0</subscript></para></listitem></varlistentry>
      </variablelist>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "```text\nlojban_word ← CMEVLA / CMAVO\n```\n\n`zoi_open ← lojban_word` _#: PUSH_"
    assert_includes text, '**Rule 0** <a name="cll_bnf-0"></a> `text = [paragraphs]`'
    assert_includes text, "| Name | Rules that refer to it |\n| --- | --- |\n| `paragraph` | [4](#cll_bnf-4) |\n| `paragraphs` | [0](#cll_bnf-0) |"
  end

  def test_glossary_line_and_index_path
    body = <<~XML
      <para><indexterm type="general"><primary>things</primary><secondary>small</secondary></indexterm>Text.</para>
      </section></chapter>
      <glossary><title>Lojban Words Glossary</title><para>Brief.</para>
      <glossdiv><title>K</title><glossentry xml:id="valsi-klama"><glossterm xml:lang="jbo">klama</glossterm>
      <glossdef><para>comes/goes.</para><para><foreignphrase xml:lang="jbo">mi klama</foreignphrase> — I come.</para></glossdef></glossentry></glossdiv></glossary>
      <index type="general"><title>General Index</title></index>
      <chapter xml:id="unused"><title>Unused</title>
    XML
    body = body.sub('<chapter xml:id="unused"><title>Unused</title>', '')
    out = convert("<chapter xml:id=\"chapter-test\"><title><anchor xml:id=\"c1\" />Testing</title>" \
      '<section xml:id="section-one"><title><anchor xml:id="c1s1" />First section</title>' + body)
    glossary = out['glossary.md']
    assert_includes glossary, '## K'
    assert_includes glossary, "**klama** comes/goes.\n\n*mi klama* — I come."
    assert_includes out['index-general.md'], '- things › small — [1.1](01.md#section-one)'
  end

  def test_unknown_element_is_an_error
    assert_raises(GfmError) { convert(chapter('<para><frobnicate>x</frobnicate></para>')) }
  end
end
