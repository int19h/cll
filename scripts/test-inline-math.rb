require 'minitest/autorun'
require 'open3'
require 'tempfile'
require_relative 'inline_math'

class InlineMathTest < Minitest::Test
  MATH = '<inlineequation><math><mi>x</mi></math></inlineequation>'
  GROUP = '//phrase[@role="math-nobreak"]'

  def wrap(doc)
    doc.xpath('//inlineequation').each { |equation| InlineMath.keep_together(equation) }
  end

  def test_named_entity_comment_and_style_boundaries
    doc = Nokogiri::XML(<<~XML) { |config| config.strict }
      <!DOCTYPE para [<!ENTITY rsquo "&#x2019;">]>
      <para>before <emphasis xml:id="a">word [#{MATH}</emphasis><!-- gap -->&rsquo;,#{MATH}<phrase>]-less. after</phrase></para>
    XML
    original = doc.root.text
    wrap(doc)
    assert_equal original, doc.root.text
    assert_equal ["[x’,x]-less."], doc.xpath(GROUP).map(&:text)
    assert_equal '[x', doc.at_xpath("#{GROUP}/emphasis").text
    assert_equal ']-less.', doc.at_xpath("#{GROUP}/phrase").text
    assert_equal 1, doc.xpath('//*[@xml:id="a"]').size
    assert_equal 1, doc.xpath('//*[@xml:id="a" and text()="word "]').size
    assert_equal 1, doc.xpath("#{GROUP}/comment()").size
    assert_equal 1, doc.xpath('//para/phrase[text()=" after"]').size
    once = doc.to_xml
    wrap(doc)
    assert_equal once, doc.to_xml
  end

  def test_whitespace_between_style_elements_is_a_break
    doc = Nokogiri::XML("<para><emphasis>left </emphasis>#{MATH}<emphasis> right</emphasis></para>")
    wrap(doc)
    assert_equal ['x'], doc.xpath(GROUP).map(&:text)
    assert_equal 'left x right', doc.root.text
  end

  def test_preprocessor_groups_both_spellings
    input = <<~XML
      <book xmlns:xlink="http://www.w3.org/1999/xlink">
        <chapter><title>Math</title>
          <para><emphasis>(#{MATH}</emphasis>), <mmlinlinemath><mi>y</mi></mmlinlinemath>.</para>
          <para><dbinlinemath>2 + 2 = 4</dbinlinemath>.</para>
        </chapter>
      </book>
    XML
    Tempfile.create(['inline-math', '.xml']) do |file|
      file.write(input)
      file.flush
      xml, diagnostics, status = Open3.capture3('ruby', File.join(__dir__, 'xml_preprocess.rb'), file.path)
      assert status.success?, diagnostics
      doc = Nokogiri::XML(xml) { |config| config.strict }
      assert_equal ['(x),', 'y.'], doc.xpath(GROUP).map(&:text)
      assert_equal 1, doc.xpath('//para/inlineequation[@role="dbinlinemath"]').size
    end
  end
end
