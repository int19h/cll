# frozen_string_literal: true

# Add native word notes to the optional rich ePub's staged XHTML files.
require 'json'
require 'nokogiri'
require 'pathname'
require 'set'
require_relative 'util'

module EpubWordCards
  XHTML = 'http://www.w3.org/1999/xhtml'
  NS = { 'h' => XHTML }.freeze
  # The reading stylesheet also hides empty index cells and some br and hr
  # elements. Those cannot contain a link.
  HIDDEN_CONTAINERS = '.display-none, .guibutton, .whole-index h3, [hidden], [aria-hidden="true"], [inert], template, dialog:not([open])'
  HIDDEN_STYLE = /(?:\A|;)\s*(?:display\s*:\s*none|visibility\s*:\s*(?:hidden|collapse)|
                              content-visibility\s*:\s*hidden)\s*(?:!\s*important\s*)?(?=;|\z)/ix

  def self.hidden_containers(document)
    hidden = document.css(HIDDEN_CONTAINERS).to_set
    document.css('[style]').each do |node|
      style = node['style'].gsub(%r{/\*.*?\*/}m, ' ')
      hidden.add(node) if HIDDEN_STYLE.match?(style)
    end
    hidden
  end

  def self.load_cards(path)
    # The HTML generator writes one JSON object in a classic script wrapper.
    # Read the data at build time. The script is never added to the ePub.
    match = File.read(path, encoding: 'UTF-8').match(/\Awindow\.CLL_WORDS = (.+);\n\z/)
    abort "#{path}: expected the generated word-card data" unless match
    cards = JSON.parse(match[1])
    abort "#{path}: expected a word-card table" unless cards.is_a?(Hash)
    cards
  end

  def self.read_page(path)
    Nokogiri::XML(File.read(path, encoding: 'UTF-8')) { |config| config.strict.nonet }
  end

  def self.part(parent, tag, text = nil, **attrs)
    node = Nokogiri::XML::Node.new(tag, parent.document)
    parent.add_child(node)
    attrs.each { |name, value| node[name.to_s] = value }
    node.content = text if text
    node
  end

  def self.language(node, lang)
    node['lang'] = lang
    node['xml:lang'] = lang
  end

  def self.paragraph(note, label)
    p = part(note, 'p')
    part(p, 'strong', label)
    p.add_child(Nokogiri::XML::Text.new(' ', p.document))
    p
  end

  def self.write_note(body, id, entry, glossary_href, glossary_links)
    note = part(body, 'aside', id: id, 'epub:type': 'footnote', role: 'doc-footnote')
    header = part(note, 'p')
    language(part(header, 'strong', entry.fetch('word')), 'jbo')
    metadata = part(header, 'small')
    fields = [entry['type'], entry['selmaho'], entry.fetch('rafsi').join(' ')]
    fields.zip([nil, "selma'o", 'rafsi']).each do |value, label|
      next if value.to_s.empty?
      metadata.add_child(Nokogiri::XML::Text.new(' · ', note.document))
      if label
        language(part(metadata, 'span', "#{label} #{value}"), 'jbo')
      else
        part(metadata, 'span', value)
      end
    end
    metadata.remove if metadata.children.empty?

    part(note, 'p').add_child(entry.fetch('definition'))
    if entry['glosses']
      paragraph(note, 'Glosses').add_child(Nokogiri::XML::Text.new(entry.fetch('glosses'), note.document))
    end
    if entry['notes']
      notes = paragraph(note, 'Notes')
      notes.add_child(entry.fetch('notes'))
      notes.xpath('.//h:a[starts-with(@href, "#valsi-")]', NS).each do |link|
        target = link['href'].delete_prefix('#')
        link['href'] = glossary_links.fetch(target) do
          abort "word note #{id}: no glossary destination for #{target}"
        end
      end
    end
    footer = part(note, 'p')
    part(footer, 'a', 'Open in the glossary', href: glossary_href)
    if (count = entry['examples'])
      noun = count == 1 ? 'example' : 'examples'
      footer.add_child(Nokogiri::XML::Text.new(" · #{count} #{noun} there", note.document))
    end
  end

  def self.apply(pages, cards)
    glossary_ids = {}
    glossary_pages = pages.select do |path|
      glossary = read_page(path).css('section.glossary')
      glossary.css('[id^="valsi-"]').each { |entry| glossary_ids[entry['id']] = path }
      !glossary.empty?
    end

    (pages - glossary_pages).each do |path|
      document = read_page(path)
      anchors = document.css('a.glossterm[href]')
      next if anchors.empty?
      hidden = hidden_containers(document)
      directory = Pathname.new(File.dirname(path))
      glossary_links = glossary_ids.to_h do |id, target|
        [id, "#{Pathname.new(target).relative_path_from(directory)}##{id}"]
      end
      body = document.at_xpath('/h:html/h:body', NS)
      notes = {}
      anchors.each do |link|
        next if hidden.include?(link) || link.ancestors.any? { |ancestor| hidden.include?(ancestor) }
        file, fragment = link['href'].split('#', 2)
        next unless fragment && glossary_ids.key?(fragment)
        target = File.expand_path(file.empty? ? File.basename(path) : file, directory)
        next unless target == glossary_ids.fetch(fragment)
        id = "word-card-#{fragment}"
        unless notes.key?(id)
          abort "#{path}: duplicate word note ID #{id}" if document.at_css("[id='#{id}']")
          entry = cards.fetch(fragment) { abort "#{path}: no word card for glossary entry #{fragment}" }
          write_note(body, id, entry, link['href'], glossary_links)
          notes[id] = true
        end
        link['href'] = "##{id}"
        link['epub:type'] = 'noteref'
        link['role'] = 'doc-noteref'
      end
      File.write(path, serialize_page(document, mode: :epub)) unless notes.empty?
    end
  end
end

if $PROGRAM_NAME == __FILE__
  data, *pages = ARGV
  abort 'usage: ruby scripts/epub_word_cards.rb WORDS-DATA.js PAGE.html ...' if pages.empty?
  EpubWordCards.apply(pages.map { |path| File.expand_path(path) }, EpubWordCards.load_cards(data))
end
