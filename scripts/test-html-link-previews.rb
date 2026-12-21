#!/usr/bin/env ruby

require 'minitest/autorun'
require 'nokogiri'
require_relative 'html_format'
require_relative 'html_link_previews'

class HtmlLinkPreviewsTest < Minitest::Test
  BOOK_TITLE = 'A Book of "Lojban" & English'

  def preview(body, title: '1.1. Where x1 Meets &lt;Text&gt;', og_image_url: nil)
    document = Nokogiri::XML(<<~HTML) { |config| config.strict.nonet }
      <html xmlns="http://www.w3.org/1999/xhtml">
        <head><title>#{title}</title></head>
        <body>#{body}</body>
      </html>
    HTML
    before = document.at_css('body').to_xml
    HtmlLinkPreviews.add!(document, BOOK_TITLE, og_image_url: og_image_url)
    result = Nokogiri::XML(HtmlFormat.write(document)) { |config| config.strict.nonet }
    assert_equal before, result.at_css('body').to_xml
    # Count the serialized nodes before reducing them to values, so a
    # duplicated tag cannot hide inside the hash below.
    images = result.css('head > meta[property="og:image"]')
    expected_images = og_image_url.to_s.strip.empty? ? 0 : 1
    assert_equal expected_images, images.length, 'og:image node count in the head'
    assert_equal expected_images, result.css('meta[property="og:image"]').length, 'og:image node count in the document'
    if expected_images == 1
      assert_equal 'og:image', images.first['property']
      assert_equal result.at_css('head'), images.first.parent
      assert_equal og_image_url.to_s.strip, images.first['content']
    end
    cards = result.css('head > meta[name="twitter:card"]')
    assert_equal 1, cards.length, 'twitter:card node count'
    assert_equal 'summary', cards.first['content']
    result.css('head > meta').reject { |meta| meta['http-equiv'] }.to_h do |meta|
      [meta['name'] || meta['property'], meta['content']]
    end
  end

  def test_section_uses_visible_prose_and_escapes_attributes
    metadata = preview(<<~HTML)
      <section class="section">
        <h2>Heading</h2>
        <p class="extra status-note">A rule's status.</p>
        <p class="display-none">Hidden words.</p>
        <p>The following experimental cmavo are discussed in this section. (A note about the list.)</p>
        <div class="informaltable"><table class="cmavo-list"><tr><td><p>A word list.</p></td></tr></table></div>
        <p>Consider the sentence:</p>
        <div class="interlinear-gloss-example example"><p>An example.</p></div>
        <p class="noindent">which continues the sentence from before the example.</p>
        <p>  <em>zo'oi</em> quotes &quot;text&quot; &amp; keeps &lt;marks&gt;.
        The places are x1, x<sub>2</sub>, and <math xmlns="http://www.w3.org/1998/Math/MathML"><msub><mi>x</mi><mn>3</mn></msub></math>.
        <span class="status-label-inline">Established usage</span></p>
        <p>A later paragraph.</p>
      </section>
    HTML
    description = %q{zo'oi quotes "text" & keeps <marks>. The places are x₁, x₂, and x₃.}
    assert_equal({
      'description' => description,
      'og:title' => "1.1. Where x₁ Meets <Text> | #{BOOK_TITLE}",
      'og:description' => description,
      'og:site_name' => BOOK_TITLE,
      'og:type' => 'article',
      'twitter:card' => 'summary',
      'theme-color' => '#1f5f5b'
    }, metadata)
  end

  def test_description_ends_at_a_word_boundary
    prose = 'ninewords ' * 35
    description = preview(%(<section class="section"><p>#{prose}</p></section>))['description']
    assert_equal "#{'ninewords ' * 29}ninewords…", description
    assert_equal 300, description.length
  end

  def test_description_stops_at_the_last_sentence_before_an_example
    metadata = preview(<<~HTML)
      <section class="section">
        <p>Dr. Brown asks “What?” and waits for a reply. One possible reply is “Yes.” For example, the sentence</p>
        <div class="example"><p>Excluded example.</p></div>
        <p>A later paragraph.</p>
      </section>
    HTML
    assert_equal 'Dr. Brown asks “What?” and waits for a reply. One possible reply is “Yes.”', metadata['description']
  end

  def test_description_can_use_a_complete_list_introduction
    metadata = preview(<<~HTML)
      <section class="section">
        <p>These are the rules for inserting pauses:</p>
        <div class="orderedlist"><ol><li>Excluded list item.</li></ol></div>
      </section>
    HTML
    assert_equal 'These are the rules for inserting pauses:', metadata['description']
  end

  def test_description_stops_before_a_wrapped_simplelist
    metadata = preview(<<~HTML)
      <main id="text"><div><section class="section">
        <p>Lojban has six vowels. In alphabetical order they are</p>
        <div class="simplelist-scroll"><table><tr><td>Vowels</td></tr></table></div>
      </section></div></main>
    HTML
    assert_equal 'Lojban has six vowels.', metadata['description']
  end

  def test_description_stops_before_an_intervening_status_note
    metadata = preview(<<~HTML)
      <section class="section">
        <p>This construction marks tense. For an illustration, consider</p>
        <p class="status-note">Excluded status note.</p>
        <div class="example"><p>Excluded example.</p></div>
      </section>
    HTML
    assert_equal 'This construction marks tense.', metadata['description']
  end

  def test_description_at_the_limit_stays_complete
    prose = "#{'ninewords ' * 29}last word."
    assert_equal 300, prose.length
    assert_equal prose, preview(%(<section class="section"><p>#{prose}</p></section>))['description']
  end

  def test_book_uses_a_fixed_description_even_when_it_contains_sections
    book = '<div class="book"><section class="chapter"><p>Chapter prose.</p></section></div>'
    [book, %(<main id="text">#{book}</main>)].each do |body|
      metadata = preview(body)
      assert_equal BOOK_TITLE, metadata['og:title']
      assert_equal HtmlLinkPreviews::BOOK_DESCRIPTION, metadata['description']
      assert_equal 'website', metadata['og:type']
    end
  end

  def test_wrapped_glossary_and_index_use_their_own_descriptions
    glossary = preview('<main id="text"><section class="glossary"><p>A definition.</p></section></main>')
    assert_equal "Look up Lojban words and their definitions in the glossary of #{BOOK_TITLE}.", glossary['description']
    index = preview('<main id="text"><section class="index"><p>An entry.</p></section></main>', title: 'General Index')
    assert_equal "Use the General Index to find words and topics in #{BOOK_TITLE}.", index['description']
  end

  def test_empty_preview_image_url_writes_no_og_image
    body = '<section class="section"><p>Lojban has six vowels.</p></section>'
    [nil, '', '  '].each do |url|
      metadata = preview(body, og_image_url: url)
      assert_nil metadata['og:image'], "expected no og:image for #{url.inspect}"
      assert_equal 'summary', metadata['twitter:card']
    end
  end

  def test_preview_image_url_writes_one_og_image_and_keeps_summary_card
    body = '<section class="section"><p>Lojban has six vowels.</p></section>'
    metadata = preview(body, og_image_url: 'https://example.invalid/cll/social.png')
    assert_equal 'https://example.invalid/cll/social.png', metadata['og:image']
    assert_equal 'summary', metadata['twitter:card']
  end

  def test_section_with_only_table_labels_uses_its_title
    metadata = preview(<<~HTML, title: 'Pronoun summary')
      <section class="section">
        <p>mi-series</p>
        <div class="informaltable"><table><tr><td><p>A word list.</p></td></tr></table></div>
      </section>
    HTML
    assert_equal "Explore “Pronoun summary” in #{BOOK_TITLE}, a reference to current Lojban.", metadata['description']
  end
end
