require 'htmlentities'
require 'json'
require 'nokogiri'
require 'set'
require_relative 'glossary_mathml'
require_relative 'util'

module WordCards
  TYPES = {
    'cmavo-compound' => 'cmavo compound', 'bu-letteral' => 'letteral',
    "fu'ivla" => "zi'evla", 'experimental cmavo' => 'cmavo', 'experimental gismu' => 'gismu'
  }.freeze
  REFERENCES = /\{([^{}]+)\}/
  XML = Nokogiri::XML::Node::SaveOptions::AS_XML

  def self.script(glossary, entries_by_word, build_dir:, packages_dir:)
    doc = Nokogiri::XML(glossary) { |config| config.strict.nonet }
    entries = glossary_entries(doc)
    dictionary_words = entries_by_word.keys.map { |word| bare_spelling(word) }.to_set
    coder = HTMLEntities.new
    notes = entries.values.map do |word|
      text = entries_by_word.fetch(word).flat_map { |entry| entry.xpath('notes').map(&:text) }
      [word, text.join(' ').strip.gsub(/\s+/, ' ')]
    end
    rendered_notes = GlossaryMathML.render(notes, build_dir: build_dir, packages_dir: packages_dir) do |text|
      note_text(text, entries, coder)
    end
    cards = doc.xpath('//glossentry').each_with_index.to_h do |entry, index|
      id = entry['xml:id']
      word = entries.fetch(id)
      sources = entries_by_word.fetch(word)
      type = sources.filter_map { |source| source['type'] }.first
      type = TYPES.fetch(type, type)
      paragraphs = entry.xpath('glossdef/para')
      card = {word: word, definition: html(paragraphs.first.inner_html)}
      card[:type] = type if type
      card[:selmaho] = sources.flat_map { |source| source.xpath('selmaho').map(&:text) }.uniq.join(' ') if type&.start_with?('cmavo')
      card[:rafsi] = values(sources, 'rafsi') { |rafsi| rafsi.text }
      glosses = values(sources, 'glossword') { |gloss| gloss['word'] }
      unless glosses.empty?
        card[:glosses] = glosses.map do |text|
          tokens = text.split
          escaped = coder.encode(text, :basic)
          if !tokens.empty? && tokens.all? { |word| dictionary_words.include?(bare_spelling(word.tr('’', "'"))) }
            %(<span lang="jbo">#{escaped}</span>)
          else
            escaped
          end
        end.join('; ')
      end
      unless notes[index].last.empty?
        card[:notes] = html(rendered_notes.fetch(index))
        card[:longNotes] = true if notes[index].last.length > 200
      end
      card[:examples] = paragraphs.length - 1 if paragraphs.length > 1
      [id, card]
    end
    "window.CLL_WORDS = #{JSON.generate(cards)};\n"
  end

  def self.values(sources, path)
    sources.flat_map { |source| source.xpath(path).map { |node| yield node } }.compact.uniq
  end

  def self.note_text(text, entries, coder)
    text.split(REFERENCES).map.with_index do |part, index|
      next coder.encode(part, :basic) if index.even?

      # Braces identify Lojban text. A link is available only when this
      # build includes the reference in its glossary.
      spelling = part.strip.sub(/![a-z]{2,3}\z/, '')
      label = coder.encode(spelling, :basic)
      id = glossary_id(spelling.tr('’', "'"), entries)
      if id
        %(<a href="##{id}" lang="jbo">#{label}</a>)
      else
        %(<em lang="jbo">#{label}</em>)
      end
    end.join
  end

  def self.glossary_id(spelling, entries)
    id = "valsi-#{slugify(spelling)}"
    id if entries.key?(id) && bare_spelling(entries.fetch(id)) == bare_spelling(spelling)
  end

  def self.html(markup)
    fragment = Nokogiri::XML::DocumentFragment.parse(markup) { |config| config.strict.nonet }
    fragment.xpath('.//inlineequation').each { |equation| equation.replace(equation.children) }
    fragment.xpath('.//phrase').each do |phrase|
      phrase.name = 'span'
      # Only the reading stylesheet's no-break role applies to the card.
      phrase['class'] = InlineMath::ROLE
      phrase.remove_attribute('role')
    end
    # Remove indentation from the MathML serializer, preserving token text.
    fragment.xpath('.//*[local-name()="math"]//*[./*]/text()[normalize-space(.) = ""]').unlink
    fragment.xpath('.//*[local-name()="math"]/text()[normalize-space(.) = ""]').unlink
    fragment.to_xml(save_with: XML)
  end
  private_class_method :values, :note_text, :glossary_id, :html
end
