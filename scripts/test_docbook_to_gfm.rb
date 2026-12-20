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
    assert_includes text, "| `lijda`  |\n| -------- |\n| religion |"
  end

  def test_padded_gloss_and_plain_gloss_row
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo>mi klama lo zarci</jbo><gloss>I go-to the market</gloss>
      <natlang>I go to the market.</natlang></interlinear-gloss></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, <<~MD.chomp
      | `mi` | `klama` | `lo` | `zarci` |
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
      | `mi` | `[cu]` | **`melbi`**  |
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
      | `mi` | `klama` | `do` | `stali` |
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
    assert_includes text, '†`kismu`'
    assert_includes text, '‡`ma\'oi ba`'
    assert_includes text, "**[invalid here]**\n\n| `ti` | `.djan.`   |"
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
      <score><mmlinlinemath><mrow><mrow><mo>(</mo><mn>1000</mn><mo>∗</mo><mn>6</mn><mo>)</mo></mrow><mo>−</mo><mn>3</mn><mo>=</mo><mn>5997</mn></mrow></mmlinlinemath></score></lujvo-making></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "`.i.ai`\n\n`[ʔi ʔaj]`\n\n> Ee! Eye!"
    assert_includes text, "`.iseci'i`\n\n`.i se ci'i`"
    assert_includes text, "`mamtypatfu`\n\nfrom `mamta patfu`\n\n**“mother father”**"
    assert_includes text, "`zbasai`\n\n`zba + sai`\n\n$`(1000 \\ast 6) - 3 = 5997`$"
  end

  def test_lojbanization
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <lojbanization><natlang>spaghetti <comment>(from English or Italian)</comment></natlang>
      <jbo>spageti <comment xml:lang="en">(Lojbanize)</comment></jbo></lojbanization></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "> spaghetti _(from English or Italian)_\n\n`spageti` _(Lojbanize)_"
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
    assert_includes text, "| cmavo | meaning 1 | gismu | rafsi | meaning 2 |\n| --- | --- | --- | --- | --- |\n| `nu` | event | `nun-` | `nun` | state |"
    assert_includes text, "| English: |  |\n| --- | --- |\n| `merko` | American |"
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
    assert_includes text, "| `coi` | `rodo` |\n| ----- | ------ |\n| Hello | all    |"
    assert_includes text, "| `ba carvi` | Rains |\n| --- | --- |\n| `.i ba carvi` | It will rain |"
  end

  def test_math_paths_and_literal_dollar
    body = <<~XML
      <para>The sign $ ends a price, and <mmlinlinemath><mrow><msub><mi>x</mi><mn>3</mn></msub><mo>=</mo><mn>1</mn></mrow></mmlinlinemath> is math.</para>
      <para>Inline <mmlinlinemath><mrow><mn>3</mn><mo>&#x2062;</mo><mi>x</mi></mrow></mmlinlinemath>, <mmlinlinemath><mrow><mo form="prefix" lspace="0" rspace="0">−</mo><mn>1</mn></mrow></mmlinlinemath>, <mmlinlinemath><mrow><mn>35</mn><mo>%</mo></mrow></mmlinlinemath>, <mmlinlinemath><mrow><mn>3</mn><mo lspace="0" rspace="0">:</mo><mn>22</mn><mo lspace="0" rspace="0">:</mo><mn>40</mn></mrow></mmlinlinemath>, <mmlinlinemath><mrow><mn>300,000,000</mn><mo>=</mo><mn>3</mn><mo>×</mo><mn>10</mn><mo form="infix">^</mo><mn>8</mn></mrow></mmlinlinemath>, <mmlinlinemath><mrow><mi>tan</mi><mo>&#x2061;</mo><mrow><mo>(</mo><mi>π</mi><mo>/</mo><mn>2</mn><mo>)</mo></mrow><mo>=</mo><mi>∞</mi></mrow></mmlinlinemath>, <mmlinlinemath><mrow><mn>2</mn><mo form="infix" lspace="0.2222em" rspace="0.2222em">?</mo><mn>2</mn><mo>≠</mo><mn>5</mn></mrow></mmlinlinemath>, and <mmlinlinemath><mrow><mn>2</mn><mtext>&#xA0;rats</mtext><mo>+</mo><mn>2</mn><mtext>&#xA0;rabbits</mtext></mrow></mmlinlinemath> here.</para>
      <informaltable><tr><td><mmlinlinemath><mrow><mo>|</mo><mi>a</mi><mo>|</mo></mrow></mmlinlinemath></td></tr></informaltable>
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <mmlmath><mrow><mn>3</mn><mo>&#x2062;</mo><mi>x</mi><mo>+</mo><mn>2</mn><mo>&#x2062;</mo><mi>y</mi></mrow></mmlmath></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, 'The sign `$` ends a price, and $`x_3 = 1`$ is math.'
    assert_includes text, 'Inline $`3x`$, $`-1`$, $`35\%`$, $`3{:}22{:}40`$, $`300{,}000{,}000 = 3 \times 10 \mathbin{\char94} 8`$, $`\tan(\pi/2) = \infty`$, $`2 \mathbin{?} 2 \neq 5`$, and $`2\text{ rats} + 2\text{ rabbits}`$ here.'
    assert_includes text, '| $`{\vert}a{\vert}`$ |'
    assert_includes text, "```math\n3x + 2y\n```"
  end

  def test_github_inline_math_delimiters_and_supported_tex
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo>me'o re su'i re</jbo><gloss>the-expression two plus two</gloss>
      <natlang><quote><mmlinlinemath><mrow><mn>2</mn><mo>+</mo><mn>2</mn></mrow></mmlinlinemath></quote></natlang></interlinear-gloss></example>
      <example xml:id="e2"><title><anchor xml:id="c1e1d2" /></title>
      <interlinear-gloss><jbo>li ci mu ce'i</jbo><gloss>the-number three five percent</gloss>
      <natlang><mmlinlinemath><mrow><mn>35</mn><mo>%</mo></mrow></mmlinlinemath></natlang></interlinear-gloss></example>
      <example xml:id="e3"><title><anchor xml:id="c1e1d3" /></title>
      <interlinear-gloss><jbo>li ma'o sumji</jbo><gloss>the-number [operator] sum</gloss>
      <natlang><mmlinlinemath><mrow><mi>sum</mi><mo>&#x2061;</mo><mrow><mo>(</mo><mn>1</mn><mo>,</mo><mn>2</mn><mo>,</mo><mn>3</mn><mo>)</mo></mrow><mo>=</mo><mn>6</mn></mrow></mmlinlinemath></natlang></interlinear-gloss></example>
      <para>Power <mmlinlinemath><msup><mn>10</mn><mn>8</mn></msup></mmlinlinemath> versus infix <mmlinlinemath><mrow><mn>10</mn><mo form="infix">^</mo><mn>8</mn></mrow></mmlinlinemath>.</para>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, '> “$`2 + 2`$”'
    assert_includes text, '> $`35\%`$'
    assert_includes text, '> $`\mathrm{sum}(1,2,3) = 6`$'
    assert_includes text, 'Power $`10^8`$ versus infix $`10 \mathbin{\char94} 8`$.'
    refute_includes text, '\operatorname'
    refute_includes text, '\text{^}'
  end

  def test_text_diagram_role_selects_drawing_and_not_filename
    body = <<~XML
      <mediaobject>
        <textobject><phrase>Prose description first.</phrase></textobject>
        <textobject role="text-diagram"><phrase>
            bridi
            ┌─────┴─────┐
            John       Sam
        </phrase></textobject>
        <imageobject><imagedata fileref="assets/media/logo.png" /></imageobject>
      </mediaobject>
      <mediaobject>
        <textobject role="text-diagram"><phrase>
            sumti ── selbri
        </phrase></textobject>
        <textobject><phrase>Prose description second.</phrase></textobject>
        <imageobject><imagedata fileref="assets/media/chapter-tour.png" /></imageobject>
      </mediaobject>
      <mediaobject>
        <textobject role="text-diagram"><phrase>
            lone ── diagram
        </phrase></textobject>
        <imageobject><imagedata fileref="assets/media/chapter-letterals.png" /></imageobject>
      </mediaobject>
      <mediaobject>
        <textobject><phrase>Plain prose for chapter-2-diagram without the role.</phrase></textobject>
        <imageobject><imagedata fileref="assets/media/chapter-2-diagram.svg.png" /></imageobject>
      </mediaobject>
      <mediaobject>
        <textobject><phrase>First prose alt.</phrase></textobject>
        <textobject><phrase>Second prose alt.</phrase></textobject>
        <imageobject><imagedata fileref="assets/media/chapter-about.png" /></imageobject>
      </mediaobject>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "```text\nbridi\n┌─────┴─────┐\nJohn       Sam\n```"
    assert_includes text, "```text\nsumti ── selbri\n```"
    assert_includes text, "```text\nlone ── diagram\n```"
    refute_includes text, 'Prose description first.'
    refute_includes text, 'Prose description second.'
    refute_includes text, 'logo.png'
    refute_includes text, 'chapter-tour.png'
    refute_includes text, 'chapter-letterals.png'
    assert_includes text, '<p align="center"><img src="assets/media/chapter-2-diagram.svg.png" alt="Plain prose for chapter-2-diagram without the role." width="528"></p>'
    assert_includes text, '<p align="center"><img src="assets/media/chapter-about.png" alt="First prose alt." width="404"></p>'
    refute_includes text, 'Second prose alt.'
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
      <para><indexterm type="general"><primary>things</primary><secondary>small</secondary></indexterm><indexterm type="lojban-word"><primary xml:lang="jbo">klama</primary></indexterm>Text.</para>
      </section></chapter>
      <glossary><title>Lojban Words Glossary</title><para>Brief.</para>
      <glossdiv><title>K</title><glossentry xml:id="valsi-klama"><glossterm xml:lang="jbo">klama</glossterm>
      <glossdef><para>comes/goes.</para><para><foreignphrase xml:lang="jbo">mi klama</foreignphrase> — I come.</para></glossdef></glossentry></glossdiv></glossary>
      <index type="general"><title>General Index</title></index>
      <index type="lojban-word"><title>Lojban Words Index</title></index>
      <chapter xml:id="unused"><title>Unused</title>
    XML
    body = body.sub('<chapter xml:id="unused"><title>Unused</title>', '')
    out = convert("<chapter xml:id=\"chapter-test\"><title><anchor xml:id=\"c1\" />Testing</title>" \
      '<section xml:id="section-one"><title><anchor xml:id="c1s1" />First section</title>' + body)
    glossary = out['glossary.md']
    assert_includes glossary, '## K'
    assert_includes glossary, "**`klama`** comes/goes.\n\n`mi klama` — I come."
    assert_includes out['index-general.md'], '- things › small — [1.1](01.md#section-one)'
    assert_includes out['index-words.md'], '- `klama` — [1.1](01.md#section-one)'
  end

  def test_index_parts_follow_language_markup
    body = <<~XML
      <para><indexterm type="lojban-word"><primary xml:lang="en">NAhE+BO construct</primary><secondary>introduction</secondary></indexterm><indexterm type="lojban-word"><primary><phrase xml:lang="jbo">go'i</phrase>-series</primary><secondary>referring to individual sumti of a bridi</secondary></indexterm><indexterm type="lojban-word"><primary xml:lang="jbo">fa</primary><secondary>contrasted with "<phrase xml:lang="jbo">fa'u</phrase>"</secondary></indexterm>Text.</para>
    XML
    out = convert("<chapter xml:id=\"chapter-test\"><title><anchor xml:id=\"c1\" />Testing</title>" \
      '<section xml:id="section-one"><title><anchor xml:id="c1s1" />First section</title>' + body +
      '</section></chapter><index type="lojban-word"><title>Lojban Words Index</title></index>')
    words = out['index-words.md']
    assert_includes words, '- NAhE+BO construct › introduction — [1.1](01.md#section-one)'
    refute_includes words, '`NAhE+BO construct`'
    assert_includes words, "- `go'i`-series › referring to individual sumti of a bridi — [1.1](01.md#section-one)"
    refute_includes words, "`go'i-series`"
    assert_includes words, %q{- `fa` › contrasted with "`fa'u`" — [1.1](01.md#section-one)}
  end

  def test_unknown_element_is_an_error
    assert_raises(GfmError) { convert(chapter('<para><frobnicate>x</frobnicate></para>')) }
  end

  # Round-2 regressions (review F1-F6).

  def test_f1_mixed_cell_keeps_text_between_inline_elements
    body = '<informaltable><tr><td><valsi>vecnu</valsi></td>' \
      '<td><place>x1</place> (seller) sells <place>x2</place> (goods) to <place>x3</place> (buyer) for <place>x4</place> (price)</td></tr></informaltable>'
    expected = <<~'MD'
      <a name="chapter-test"></a>

      # Chapter 1. Testing

      Test Book · test-1.0+abc1234 · [Contents](README.md) · [Reading key](README.md#reading-key)

      <a name="section-one"></a>

      ## 1.1. First section

      |  |  |
      | --- | --- |
      | `vecnu` | x₁ (seller) sells x₂ (goods) to x₃ (buyer) for x₄ (price) |

      [Contents](README.md) · [Next](02.md)
    MD
    assert_equal expected, convert(chapter(body))['01.md']
  end

  def test_f2_gloss_stays_with_its_catalogue_entry
    body = <<~XML
      <bridgehead><anchor xml:id="A" xreflabel="A" />selma'o A</bridgehead>
      <para>About A.</para>
      <interlinear-gloss><jbo>mi a do</jbo><gloss>I or you</gloss></interlinear-gloss>
      <para>More about A.</para>
      <bridgehead><anchor xml:id="BAI" xreflabel="BAI" />selma'o BAI</bridgehead>
      <para>About BAI.</para>
      <interlinear-gloss><jbo>mi bau do</jbo><gloss>I in-language you</gloss></interlinear-gloss>
      <bridgehead><anchor xml:id="BE" xreflabel="BE" />selma'o BE</bridgehead>
      <para>About BE.</para>
    XML
    text = convert(chapter(body))['01.md']
    a_table = text.index('| `mi` | `a`')
    more_a = text.index('More about A.')
    bai_head = text.index("selma'o BAI")
    bai_table = text.index('| `mi` | `bau`')
    be_head = text.index("selma'o BE")
    assert a_table && more_a && bai_head && bai_table && be_head
    assert a_table < more_a && more_a < bai_head && bai_head < bai_table && bai_table < be_head,
           "gloss tables drifted from their entries:\n#{text}"
  end

  def test_f3_description_only_cmavo_list_has_no_empty_table
    body = <<~XML
      <cmavo-list><cmavo-entry><description role="long"><quote>Hello, X</quote>; a greeting.</description></cmavo-entry></cmavo-list>
      <cmavo-list><cmavo-entry><description role="long"><quote>Good-bye, X</quote>; a parting.</description></cmavo-entry></cmavo-list>
    XML
    text = convert(chapter(body))['01.md']
    refute_includes text, '||'
    assert_includes text, "“Hello, X”; a greeting.\n\n“Good-bye, X”; a parting."
  end

  def test_f4_language_runs_and_foreign_phrases
    body = <<~XML
      <cmavo-list>
      <cmavo-entry><cmavo><valsi>roi</valsi><valsi>nai</valsi></cmavo><description>other times</description></cmavo-entry>
      <cmavo-entry><pseudo-cmavo xml:lang="en">[<phrase role="example-label" xml:lang="en">N</phrase>]<phrase role="cited-form" xml:lang="jbo">roi</phrase></pseudo-cmavo><description>[N] times</description></cmavo-entry>
      <cmavo-entry><cmavo>so'i</cmavo><rafsi-group><rafsi>sor</rafsi>, <rafsi>so'i</rafsi></rafsi-group><description>many</description></cmavo-entry>
      </cmavo-list>
      <para>They expand <jbophrase>lo <phrase role="example-label" xml:lang="en">PA</phrase> me <phrase role="example-label" xml:lang="en">sumti</phrase></jbophrase> here.</para>
      <para>In French, 87 is <quote><phrase xml:lang="fr">quatre-vingt-sept</phrase></quote>.</para>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, '| `roinai` | other times |'
    assert_includes text, '| [N]`roi` | [N] times |'
    assert_includes text, "| `so'i` | many | `sor`, `so'i` |"
    assert_includes text, 'They expand `lo` PA `me` sumti here.'
    assert_includes text, '87 is “_quatre-vingt-sept_”.'
    refute_includes text, '**roi**'
  end

  def test_f5_join_marker_decoded_inside_quoted_cells
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo>mi cusku zoi .ku'ot. <phrase xml:lang="en">I'm--John</phrase> .ku'ot.</jbo>
      <gloss>I express [non-Lojban] &lt; I'm--John &gt;</gloss></interlinear-gloss>
      <interlinear-gloss><jbo>lu mi--du--do li'u</jbo>
      <gloss>[quote] <phrase role="cited-form" xml:lang="jbo">mi--du--do</phrase> [unquote]</gloss></interlinear-gloss></example>
      <example xml:id="e2"><title><anchor xml:id="c1e1d2" /></title>
      <interlinear-gloss><jbo>mi klama</jbo><natlang>The city of New--York</natlang></interlinear-gloss></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "| I'm John |"
    assert_includes text, '`mi du do`'
    assert_includes text, '> The city of New--York'
  end

  def test_f6_inline_mathml_scripts_and_compound_mathml_base
    body = <<~XML
      <para>Text <mmlinlinemath><msub><mi>x</mi><mi>n</mi></msub></mmlinlinemath> and <mmlinlinemath><mrow><msub><mn>.1010</mn><mn>2</mn></msub><mo>x</mo><msup><mn>2</mn><msub><mn>110</mn><mn>2</mn></msub></msup></mrow></mmlinlinemath> here.</para>
      <para>The form is name
      <subscript>number</subscript> = bnf-expression.</para>
      </section></chapter>
      <glossary><title>Lojban Words Glossary</title>
      <glossdiv><title>C</title><glossentry xml:id="valsi-cinctu"><glossterm xml:lang="jbo">cinctu</glossterm>
      <glossdef><para><inlineequation><math><msub><mrow><mi>c</mi><mi>i</mi></mrow><mrow><mn>1</mn></mrow></msub></math></inlineequation> teaches.</para></glossdef></glossentry></glossdiv></glossary>
      <chapter xml:id="unused"><title>Unused</title>
    XML
    body = body.sub('<chapter xml:id="unused"><title>Unused</title>', '')
    out = convert("<chapter xml:id=\"chapter-test\"><title><anchor xml:id=\"c1\" />Testing</title>" \
      '<section xml:id="section-one"><title><anchor xml:id="c1s1" />First section</title>' + body)
    text = out['01.md']
    assert_includes text, 'Text $`x_n`$ and $`.1010_2 \mathbin{\mathrm{x}} 2^{110_2}`$ here.'
    assert_includes text, 'name<sub>number</sub> = bnf-expression.'
    assert_includes out['glossary.md'], '**`cinctu`** $`{ci}_1`$ teaches.'
  end

  # Round-3 regressions (review R2.1-R2.4).

  def test_r21_join_only_gloss_cell_stays_empty
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo>mi - klama be ta -- troci</jbo>
      <gloss>I am-a (goer to that) type-of trier.</gloss></interlinear-gloss></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, <<~MD.chomp
      | `mi` |      | `klama` | `be` | `ta`  |         | `troci` |
      | ---- | ---- | ------- | ---- | ----- | ------- | ------- |
      | I    | am-a | (goer   | to   | that) | type-of | trier.  |
    MD
    refute_includes text, '` `'
  end

  def test_r22_zoi_pattern_keeps_delimiter_dots_outside_code
    body = '<para>Its syntax is <jbophrase>zoi .<phrase role="example-label" xml:lang="en">X</phrase>. ' \
      '<phrase xml:lang="en">text</phrase> .<phrase role="example-label" xml:lang="en">X</phrase></jbophrase>, where X is a word.</para>'
    text = convert(chapter(body))['01.md']
    assert_includes text, 'Its syntax is `zoi` .X. text .X, where X is a word.'
  end

  def test_r23_plain_phrase_inherits_lojban
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <interlinear-gloss><jbo>la .tcarlis. cusku lo'u <phrase>lo ninmu cu morsi</phrase> le'u</jbo>
      <gloss>- Charlie says [quote] <phrase xml:lang="jbo">lo ninmu cu morsi</phrase> [unquote]</gloss></interlinear-gloss></example>
    XML
    text = convert(chapter(body))['01.md']
    # The whole table, so the header cell itself is compared: the gloss
    # row already had the phrase in italics on the broken converter.
    assert_includes text, <<~MD.chomp
      | `la` | `.tcarlis.` | `cusku` | `lo'u`  | `lo ninmu cu morsi` | `le'u`    |
      | ---- | ----------- | ------- | ------- | ------------------- | --------- |
      |      | Charlie     | says    | [quote] | `lo ninmu cu morsi` | [unquote] |
    MD
  end

  def test_r24_emphasis_around_foreign_phrase_is_one_italic_span
    body = <<~XML
      <para>The era of <emphasis><phrase xml:lang="la">Homo sapiens</phrase></emphasis> is short, and <emphasis><phrase xml:lang="ja-Latn">kanji</phrase></emphasis> is a script.</para>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, 'The era of _Homo sapiens_ is short, and _kanji_ is a script.'
    refute_includes text, '__'
  end

  def test_english_only_example_is_quoted_but_place_lines_are_not
    body = <<~XML
      <example xml:id="e1"><title><anchor xml:id="c1e1d1" /></title>
      <para>John gives Sam the book.</para></example>
      <example xml:id="e2"><title><anchor xml:id="c1e1d2" /></title>
      <para>The chair is not brown.</para><para>Correct. The chair is wooden.</para></example>
      <example xml:id="e3"><title><anchor xml:id="c1e1d3" /></title>
      <para><place>x1</place> talks to <place>x2</place></para></example>
      <example xml:id="e4"><title><anchor xml:id="c1e1d4" /></title>
      <para>karce: ka1 is a car carrying ka2 propelled by ka3</para></example>
      <example xml:id="e5"><title><anchor xml:id="c1e1d5" /></title>
      <interlinear-gloss><jbo>.pav.</jbo><natlang>the One</natlang></interlinear-gloss>
      <para>from the cmavo <valsi>pa</valsi>, meaning <quote>one</quote></para></example>
      <example xml:id="e6"><title><anchor xml:id="c1e1d6" /></title>
      <para><valsi>flalu</valsi>: f1 is a law specifying f2</para><para>by lawgiver f5</para></example>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "**Example 1.1** <a name=\"c1e1d1\"></a>\n\n> John gives Sam the book."
    assert_includes text, "> The chair is not brown.\n\n> Correct. The chair is wooden."
    assert_includes text, "\nx₁ talks to x₂\n"
    refute_includes text, '> x₁ talks'
    assert_includes text, "\nkarce: ka1 is a car carrying ka2 propelled by ka3\n"
    assert_includes text, "\nfrom the cmavo `pa`, meaning “one”\n"
    refute_includes text, '> from the cmavo'
    assert_includes text, "`flalu`: f1 is a law specifying f2\n\nby lawgiver f5"
    refute_includes text, '> by lawgiver'
  end

  def test_lojban_code_span_rules
    body = <<~XML
      <para>If no number follows <valsi>da'a</valsi>, then <valsi>pa</valsi> is assumed. The term <emphasis><phrase xml:lang="jbo">gadganzu</phrase></emphasis> is new, and French <phrase xml:lang="fr">bonjour</phrase> is not Lojban. A pipe in a cell and a backtick in a word:</para>
      <informaltable><tr><td><valsi>a|b</valsi></td><td><valsi>x`y</valsi></td></tr></informaltable>
      <para>See <link linkend="section-one">the word <valsi>pa</valsi></link>.</para>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, "If no number follows `da'a`, then `pa` is assumed."
    assert_includes text, 'The term **`gadganzu`** is new, and French _bonjour_ is not Lojban.'
    assert_includes text, '| `a\\|b` |'
    assert_includes text, '| ``x`y`` |'
    assert_includes text, 'See [the word `pa`](#section-one).'
  end

  def test_chapter_picture_is_centered_html_with_computed_width
    # One picture per limit of width = round(min(natural, 528,
    # 350 x natural_width / natural_height)): chapter-tour.png
    # (1314x1390) is bound by the height, chapter-letterals.png
    # (1407x596) by the 528 column cap, and logo.png (200x133) by
    # neither, so it keeps its natural width.
    body = <<~XML
      <mediaobject xml:id="chapter-test-picture"><textobject><phrase>The "tour" picture</phrase></textobject><imageobject><imagedata fileref="assets/media/chapter-tour.png" /></imageobject></mediaobject>
      <mediaobject><textobject><phrase>The letterals picture</phrase></textobject><imageobject><imagedata fileref="assets/media/chapter-letterals.png" /></imageobject></mediaobject>
      <mediaobject><textobject><phrase>The logo for $9.99</phrase></textobject><imageobject><imagedata fileref="assets/media/logo.png" /></imageobject></mediaobject>
      <para>See <xref linkend="chapter-test-picture" />.</para>
    XML
    text = convert(chapter(body))['01.md']
    assert_includes text, '<a name="chapter-test-picture"></a><p align="center"><img src="assets/media/chapter-tour.png" alt="The &quot;tour&quot; picture" width="331"></p>'
    assert_includes text, '<p align="center"><img src="assets/media/chapter-letterals.png" alt="The letterals picture" width="528"></p>'
    assert_includes text, '<p align="center"><img src="assets/media/logo.png" alt="The logo for &#36;9.99" width="200"></p>'
    refute_includes text, '![The'
  end

  def test_coverage_rejects_unknown_role_and_table_child
    assert_raises(GfmError) { convert(chapter('<para role="new-role">word</para>')) }
    assert_raises(GfmError) { convert(chapter('<para><phrase role="new-role">word</phrase></para>')) }
    assert_raises(GfmError) do
      convert(chapter('<informaltable><tr><td>x</td></tr><unexpected>lost</unexpected></informaltable>'))
    end
  end
end
