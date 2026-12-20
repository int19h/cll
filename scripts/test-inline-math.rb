require 'minitest/autorun'
require 'open3'
require 'tempfile'
require_relative 'inline_math'

class InlineMathTest < Minitest::Test
  MATH = '<inlineequation><math><mi>x</mi></math></inlineequation>'
  GROUP = '//phrase[@role="math-keep"]'
  BOX = '//phrase[contains(concat(" ", @role, " "), " math-nobreak ")]'

  def wrap(doc)
    doc.xpath('//inlineequation').each { |equation| InlineMath.keep_together(equation) }
  end

  def test_named_entity_comment_and_style_boundaries
    doc = Nokogiri::XML(<<~XML) { |config| config.strict }
      <!DOCTYPE para [<!ENTITY rsquo "&#x2019;">]>
      <para>before <emphasis>word [#{MATH}</emphasis><!-- gap -->&rsquo;,#{MATH}<phrase>]-less. after</phrase></para>
    XML
    original = doc.root.text
    wrap(doc)
    assert_equal original, doc.root.text
    assert_equal ["[x’,x]-less."], doc.xpath(GROUP).map(&:text)
    assert_equal '[x', doc.at_xpath("#{GROUP}/emphasis").text
    assert_equal ']-less.', doc.at_xpath("#{GROUP}/phrase[not(@role)]").text
    assert_equal 1, doc.xpath('//para/emphasis[text()="word "]').size
    assert_equal 1, doc.xpath("#{GROUP}/comment()").size
    assert_equal 1, doc.xpath('//para/phrase[text()=" after"]').size
    once = doc.to_xml
    wrap(doc)
    assert_equal once, doc.to_xml
  end

  def test_semantic_elements_keep_their_own_text_and_identity
    doc = Nokogiri::XML(<<~XML) { |config| config.strict }
      <para xmlns:xlink="http://www.w3.org/1999/xlink">
        <link xlink:href="https://example.com">linked #{MATH}, tail</link>#{MATH}<anchor xml:id="start"/>;
        #{MATH}<indexterm><primary>word</primary></indexterm>.
        #{MATH}<footnoteref linkend="note"/>;
        <emphasis xml:id="a">word #{MATH}.</emphasis>#{MATH}<literal>y</literal><replaceable>z</replaceable>,
      </para>
    XML
    original = doc.root.text
    wrap(doc)
    assert_equal original, doc.root.text
    assert_equal ['x,', 'x', 'x', 'x', 'x.', 'xyz,'], doc.xpath(GROUP).map(&:text)
    assert_equal 1, doc.xpath('//link').size
    assert_equal 'linked x, tail', doc.at_xpath('//link').text
    assert_equal 'x,', doc.at_xpath("//link#{GROUP}").text
    assert_equal 1, doc.xpath('//para/anchor').size
    assert_equal 1, doc.xpath('//para/indexterm').size
    assert_equal 1, doc.xpath('//para/footnoteref').size
    assert_equal 1, doc.xpath('//para/emphasis[@xml:id="a"]').size
    assert_equal 'word x.', doc.at_xpath('//para/emphasis').text
    assert_equal 'z', doc.at_xpath("#{GROUP}/replaceable").text
  end

  def test_only_short_default_size_equation_groups_get_compact_line_height
    short = '<msub><mrow><mi/><mi>x</mi></mrow><mn>1</mn></msub>'
    braced = '<msub><mi>x</mi><mrow><mrow><mn>1</mn></mrow></mrow></msub>'
    numeric_superscript = '<msup><mi>x</mi><mn>2</mn></msup>'
    wide = '<mfrac><mi>x</mi><mi>y</mi></mfrac>'
    tall = [
      numeric_superscript, '<msup><mi>x</mi><mi>b</mi></msup>',
      '<msub><mi>x</mi><mrow><mi>g</mi></mrow></msub>',
      '<msub><mi>x</mi><mrow mathsize="200%"><mn>1</mn></mrow></msub>',
      wide, "<mfrac>#{wide}<mi>y</mi></mfrac>", '<msqrt><mi>x</mi></msqrt>',
      '<mroot><mi>x</mi><mn>3</mn></mroot>',
      "<msup>#{short}<mn>1</mn></msup>", '<msubsup><mi>x</mi><mn>1</mn><mn>2</mn></msubsup>',
      '<mover><mi>x</mi><mo>^</mo></mover>', '<munder><mi>x</mi><mo>_</mo></munder>',
      '<munderover><mo>∑</mo><mn>1</mn><mi>n</mi></munderover>',
      '<mtable><mtr><mtd><mi>x</mi></mtd></mtr></mtable>',
      '<mstyle mathsize="200%"><mi>x</mi></mstyle>', '<mo>∫</mo>'
    ]
    equation = ->(math) { "<inlineequation><math>#{math}</math></inlineequation>" }
    input = [short, braced, '<mi>x</mi>', *tall].map { |math| "<para>here #{equation.call(math)}.</para>" }
    input << "<para>here #{equation.call(short)}=#{equation.call(numeric_superscript)}.</para>"
    doc = Nokogiri::XML("<root>#{input.join}</root>")
    wrap(doc)
    assert_equal 4, doc.xpath("#{BOX}[contains(@role, 'math-compact')]").size
    assert_equal tall.size + 1, doc.xpath("#{BOX}[not(contains(@role, 'math-compact'))]").size
  end

  def test_whitespace_between_style_elements_is_a_break
    doc = Nokogiri::XML("<para><emphasis>left </emphasis>#{MATH}<emphasis> right</emphasis></para>")
    wrap(doc)
    assert_equal ['x'], doc.xpath(GROUP).map(&:text)
    assert_equal 'left x right', doc.root.text
  end

  def test_rendered_marks_join_through_inline_styles
    math = '<span class="math-keep"><span class="math-nobreak"><math><mi>x</mi></math></span></span>'
    doc = Nokogiri::XML(<<~XML) { |config| config.strict }
      <p>Prose <span class="quote">“<span class="quote">#{math} equals <em>#{math}</em></span>”</span>. End.</p>
    XML
    original = doc.root.text
    InlineMath.keep_rendered_edges(doc)
    assert_equal original, doc.root.text
    assert_equal ['“x', 'x”.'], doc.css('p > .math-keep, p > span.quote > .math-keep').map(&:text)
    assert_equal 2, doc.css('.math-nobreak > math').length
    assert_equal ' equals ', doc.css('span.quote').find { |node| node.text == ' equals ' }.text
    once = doc.to_xml
    InlineMath.keep_rendered_edges(doc)
    assert_equal once, doc.to_xml
  end

  def test_rendered_edges_do_not_cross_word_spacing
    doc = Nokogiri::XML('<p>( <span class="math-keep"><span class="math-nobreak"><math/></span></span> )</p>')
    once = doc.to_xml
    InlineMath.keep_rendered_edges(doc)
    assert_equal once, doc.to_xml
  end

  def test_preprocessor_groups_mathml_spellings
    input = <<~XML
      <book xmlns:xlink="http://www.w3.org/1999/xlink">
        <chapter><title>Math</title>
          <para><emphasis>(#{MATH}</emphasis>), <mmlinlinemath><mi>y</mi><mo>=</mo><mn>2</mn></mmlinlinemath>.</para>
          <para>(<place>x1</place>), <place>x2</place>-less.</para>
          <mmlmath><mi>y</mi><mo>=</mo><mn>2</mn></mmlmath>
          <lujvo-making><jbo>zbasai</jbo><rafsi>zba + sai</rafsi><score><mmlinlinemath><mn>5847</mn></mmlinlinemath></score></lujvo-making>
          <interlinear-gloss><jbo>me'o vo</jbo><natlang><quote><mmlinlinemath><mn>4</mn></mmlinlinemath></quote></natlang></interlinear-gloss>
        </chapter>
      </book>
    XML
    Tempfile.create(['inline-math', '.xml']) do |file|
      file.write(input)
      file.flush
      xml, diagnostics, status = Open3.capture3('ruby', File.join(__dir__, 'xml_preprocess.rb'), file.path)
      assert status.success?, diagnostics
      doc = Nokogiri::XML(xml) { |config| config.strict }
      assert_equal ['(x),', 'y=2.', '(x1),', 'x2-less.', '5847', '4'], doc.xpath(GROUP).map(&:text)
      assert_equal %w[x y=2 5847 4], doc.xpath(BOX).map(&:text)
      assert_equal '4', doc.at_xpath('//quote').text
      assert_equal 2, doc.xpath('//math/mrow[mi = "y" and mo = "=" and mn = "2"]').size
      assert_equal 3, doc.xpath('//inlineequation[@role="mmlinlinemath"]').size
    end
  end
end
