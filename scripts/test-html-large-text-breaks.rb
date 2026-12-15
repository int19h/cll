#!/usr/bin/env ruby
# Break points for a large text size (issue #479).
# Run from anywhere: ruby scripts/test-html-large-text-breaks.rb

require 'minitest/autorun'
require 'nokogiri'

ROOT = File.expand_path('..', __dir__)
require File.join(ROOT, 'scripts/html_large_text_breaks')

class HtmlLargeTextBreaksTest < Minitest::Test
  PARSE = Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NONET
  BREAK = %(<span class="large-text-break">\u200B</span>)
  RUN = '<span class="large-text-run">'

  def run_breaks(body)
    document = Nokogiri::XML(%(<html xmlns="http://www.w3.org/1999/xhtml"><head><title>t/u</title></head><body>#{body}</body></html>)) do |config|
      config.options = PARSE
    end
    count = HtmlLargeTextBreaks.add!(document)
    [count, document.at_xpath('//*[local-name()="body"]').children.to_xml(encoding: 'UTF-8').gsub(' xmlns="http://www.w3.org/1999/xhtml"', '')]
  end

  def test_heading_label
    count, out = run_breaks(%(<h1>Chapter\u00A010.\u00A0<span id="c10"></span>Imaginary journeys</h1>))
    assert_equal 1, count
    assert_equal %(<h1>#{RUN}Chapter\u00A010.\u00A0#{BREAK}</span><span id="c10"/>Imaginary journeys</h1>), out
  end

  def test_no_break_inside_a_label
    _, out = run_breaks(%(<p>Chapter\u00A010 and Appendix\u00A0A.\u00A0Chrestomathy</p>))
    assert_equal %(<p>Chapter\u00A010 and #{RUN}Appendix\u00A0A.\u00A0#{BREAK}Chrestomathy</span></p>), out
  end

  def test_slashes
    _, out = run_breaks(%(<p>Predication/sentence, mammal/'animal'/beast, [rise]/[peak], x<sub>4</sub>/terminating</p>))
    assert_equal %(<p>#{RUN}Predication/#{BREAK}sentence,</span> #{RUN}mammal/#{BREAK}'animal'/#{BREAK}beast,</span> ) +
                 %(#{RUN}[rise]/#{BREAK}[peak],</span> x<sub>4</sub>#{RUN}/#{BREAK}terminating</span></p>), out
  end

  def test_run_ends_at_spaces
    count, out = run_breaks(%(<p>The terms a/b and c/d/e here.</p>))
    assert_equal 3, count
    assert_equal %(<p>The terms #{RUN}a/#{BREAK}b</span> and #{RUN}c/#{BREAK}d/#{BREAK}e</span> here.</p>), out
  end

  def test_run_ends_after_a_hyphen
    _, out = run_breaks(%(<p>point of view/in-frame-of-reference here</p>))
    assert_equal %(<p>point of #{RUN}view/#{BREAK}in-</span>frame-of-reference here</p>), out
  end

  def test_slashes_left_alone
    count, out = run_breaks(%(<p>1/2, and / or, a//b, see https://example.org/a/b, end/</p>))
    assert_equal 0, count
    assert_equal %(<p>1/2, and / or, a//b, see https://example.org/a/b, end/</p>), out
  end

  def test_skipped_boxes
    body = %(<table><tr><td>a/b</td></tr></table><div class="example"><p>Example\u00A01.\u00A0c/d</p></div>) +
           %(<pre>e/f</pre><code>g/h</code><span lang="jbo">i/j</span><span class="filename">k/l</span>) +
           %(<div class="word-card"><p>m/n</p></div><div class="reading-title">Chapter\u00A01.\u00A0q/r</div><math xmlns="http://www.w3.org/1998/Math/MathML"><mi>o/p</mi></math>)
    count, = run_breaks(body)
    assert_equal 0, count
  end

  def test_head_is_left_alone
    document = Nokogiri::XML(%(<html xmlns="http://www.w3.org/1999/xhtml"><head><title>a/b</title></head><body><p>c/d</p></body></html>))
    assert_equal 1, HtmlLargeTextBreaks.add!(document)
    assert_equal 'a/b', document.at_xpath('//*[local-name()="title"]').text
  end

  def test_idempotent_on_a_second_run
    document = Nokogiri::XML(%(<html xmlns="http://www.w3.org/1999/xhtml"><body><p>a/b</p></body></html>))
    assert_equal 1, HtmlLargeTextBreaks.add!(document)
    assert_equal 0, HtmlLargeTextBreaks.add!(document)
  end
end
