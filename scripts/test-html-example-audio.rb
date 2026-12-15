#!/usr/bin/env ruby

require 'minitest/autorun'
require 'nokogiri'
require 'tmpdir'
require_relative 'html_example_audio'

class HtmlExampleAudioTest < Minitest::Test
  def page(body)
    Nokogiri::XML(<<~HTML) { |config| config.strict.nonet }
      <html xmlns="http://www.w3.org/1999/xhtml">
        <head><title>T</title></head>
        <body>#{body}</body>
      </html>
    HTML
  end

  def example(label, classes: 'example', id: nil)
    %(<div class="#{classes}"#{id ? %( id="#{id}") : ''}><div class="example-title">#{label}<span id="a"></span></div>) +
      '<div class="example-contents"><p>mi klama</p></div></div>'
  end

  def marks(body, recordings)
    Dir.mktmpdir do |folder|
      recordings.each { |name| File.write(File.join(folder, name), '') }
      document = page(body)
      count = HtmlExampleAudio.mark!(document, folder: folder)
      [count, document.css('div').select { |div| div['data-audio'] }.map { |div| [div['id'], div['data-audio']] }]
    end
  end

  def test_marks_only_examples_with_a_recording
    body = example("Example 4.1. ", id: 'one') +
           example("Example 4.2. ", classes: 'example interlinear-gloss-example', id: 'two') +
           example('Example 2.1.', id: 'none') +
           example('Example A.1.', id: 'appendix') +
           example('Example 4.3. Word cells', id: 'titled')
    count, marked = marks(body, %w[4.1.ogg 4.2.ogg 4.3.ogg A.1.ogg 9.9.ogg])
    assert_equal 4, count
    assert_equal [%w[one 4.1.ogg], %w[two 4.2.ogg], %w[appendix A.1.ogg], %w[titled 4.3.ogg]], marked
  end

  def test_ignores_other_titles_and_blocks
    body = example('Table 4.1.', id: 'table') +
           example('Example 4.1 and more', id: 'prose') +
           example('Example 4.1.2.', id: 'deeper') +
           %(<div class="informalexample" id="informal"><div class="example-title">Example 4.1.</div></div>) +
           %(<div class="examples" id="plural"><div class="example-title">Example 4.1.</div></div>)
    count, marked = marks(body, %w[4.1.ogg])
    assert_equal 0, count
    assert_empty marked
  end

  def test_leaves_the_text_alone
    document = page(example('Example 4.1.', id: 'one'))
    before = document.at_css('body').text
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, '4.1.ogg'), '')
      HtmlExampleAudio.mark!(document, folder: folder)
    end
    assert_equal before, document.at_css('body').text
    assert_equal ['class', 'id', 'data-audio'], document.at_css('#one').keys
  end
end
