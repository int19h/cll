# frozen_string_literal: true

# Add native word notes to the optional rich ePub's staged XHTML files.
require 'json'
require 'nokogiri'
require 'pathname'
require 'set'
require_relative 'util'
require_relative 'epub_diagrams'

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

  def self.separate(parent, text = ' ')
    parent.add_child(Nokogiri::XML::Text.new(text, parent.document))
  end

  def self.field(note, name, label)
    paragraph = part(note, 'p', class: "epub-word-note-#{name}")
    part(paragraph, 'strong', label, class: 'epub-word-note-label')
    separate(paragraph)
    part(paragraph, 'span')
  end

  # Apple Books can copy the note's markup without the stylesheet.
  # Keep only the styles needed by the copied content.
  def self.style_note(note)
    note.css('a[lang="jbo"]').each do |link|
      link['class'] = (link['class'].to_s.split | ['lang-jbo']).join(' ')
    end
    styles = {
      'p' => 'margin: 0; line-height: 1.35; text-align: start; text-indent: 0; overflow-wrap: anywhere',
      '.epub-word-note-label' =>
        'font-variant: small-caps; font-weight: normal; letter-spacing: 0.03em; overflow-wrap: normal; white-space: nowrap',
      '.epub-word-note-definition' => 'margin-top: 0.4em',
      '.epub-word-note-glosses' => 'margin-top: 0.3em',
      '.epub-word-note-glosses, .epub-word-note-notes' =>
        'display: grid; grid-template-columns: 3.6em minmax(0, 1fr); column-gap: 0.6em; align-items: baseline',
      '.epub-word-note-glosses > .epub-word-note-label, .epub-word-note-notes > *, .epub-word-note-footer' =>
        'font-size: 0.94em',
      '.epub-word-note-notes, .epub-word-note-footer' => 'margin-top: 0.55em; padding-top: 0.35em; border-top: 1px dotted',
      'a' => 'color: inherit',
      'a.lang-jbo' => 'font-style: italic',
      '.math-nobreak' => 'display: inline-block; text-indent: 0; white-space: nowrap',
      '.math-keep' => 'white-space: nowrap',
      'img.epub-ink-diagram' =>
        'display: block; margin-inline: auto; max-width: 60%; max-height: 350px; ' \
        'box-sizing: border-box; padding: 0.2em; background-color: #fff; ' \
        'background-image: linear-gradient(#fff, #fff); mix-blend-mode: normal'
    }
    styles.each do |selector, declarations|
      note.css(selector).each do |node|
        node['style'] = [node['style'], declarations].compact.join('; ')
      end
    end
  end

  def self.metadata(header, entry)
    meta = part(header, 'span', class: 'epub-word-note-meta')
    type = entry['type']
    if type && !type.empty?
      part(meta, 'span', type, class: 'epub-word-note-label epub-word-note-type')
    end
    rafsi = entry.fetch('rafsi').join(' ')
    [[entry['selmaho'], "selma'o", 'span'], [rafsi, 'rafsi', 'em']].each do |value, label, tag|
      next if value.to_s.empty?
      separate(meta, ' · ') if meta.children.any?
      language(part(meta, 'span', label, class: 'epub-word-note-label'), 'jbo')
      separate(meta)
      language(part(meta, tag, value, class: 'epub-word-note-value'), 'jbo')
    end
    meta.remove if meta.children.empty?
  end

  def self.write_note(body, id, entry, glossary_href, glossary_links)
    note = part(body, 'aside', id: id, 'epub:type': 'footnote', role: 'doc-footnote', class: 'epub-word-note')
    header = part(note, 'p', class: 'epub-word-note-header')
    language(part(header, 'strong', entry.fetch('word'), class: 'epub-word-note-headword'), 'jbo')
    separate(header)
    metadata(header, entry)

    part(note, 'p', class: 'epub-word-note-definition').add_child(entry.fetch('definition'))
    if entry['glosses']
      glosses = field(note, 'glosses', 'Glosses')
      glosses.content = entry.fetch('glosses')
    end
    if entry['notes']
      notes = field(note, 'notes', 'Notes')
      notes.add_child(entry.fetch('notes'))
      notes.xpath('.//h:a[starts-with(@href, "#valsi-")]', NS).each do |link|
        target = link['href'].delete_prefix('#')
        link['href'] = glossary_links.fetch(target) do
          abort "word note #{id}: no glossary destination for #{target}"
        end
      end
    end
    footer = part(note, 'p', class: 'epub-word-note-footer')
    part(footer, 'a', 'Open in the glossary', href: glossary_href)
    if (count = entry['examples'])
      noun = count == 1 ? 'example' : 'examples'
      separate(footer, " · #{count} #{noun} there")
    end
    EpubDiagrams.mark(note)
    style_note(note)
  end

  def self.relative_href(path, directory, id)
    "#{Pathname.new(path).relative_path_from(directory)}##{id}"
  end

  def self.write_notes_page(path, used, cards, glossary_ids)
    document = Nokogiri::XML(<<~XHTML)
      <html xmlns="#{XHTML}" xmlns:epub="http://www.idpf.org/2007/ops" lang="en" xml:lang="en">
        <head>
          <title>Word notes</title>
          <link rel="stylesheet" type="text/css" href="final.css"/>
        </head>
        <body class="epub">
          <section epub:type="endnotes" role="doc-endnotes">
            <h1>Word notes</h1>
          </section>
        </body>
      </html>
    XHTML
    section = document.at_xpath('/h:html/h:body/h:section', NS)
    directory = Pathname.new(File.dirname(path))
    glossary_links = glossary_ids.to_h { |id, target| [id, relative_href(target, directory, id)] }
    # WordCards emits the table in glossary order. Filter it to the
    # entries that have at least one visible reference in the book.
    cards.each do |fragment, entry|
      next unless used.include?(fragment)
      write_note(section, "word-card-#{fragment}", entry, glossary_links.fetch(fragment), glossary_links)
    end
    File.write(path, serialize_page(document, mode: :epub))
  end

  def self.apply(path, pages, cards)
    abort "#{path}: reserved filename for word notes" if File.exist?(path)
    glossary_ids = {}
    glossary_pages = pages.select do |page|
      glossary = read_page(page).css('section.glossary')
      glossary.css('[id^="valsi-"]').each { |entry| glossary_ids[entry['id']] = page }
      !glossary.empty?
    end

    used = Set.new
    (pages - glossary_pages).each do |page|
      document = read_page(page)
      anchors = document.css('a.glossterm[href]')
      next if anchors.empty?
      hidden = hidden_containers(document)
      directory = Pathname.new(File.dirname(page))
      changed = false
      anchors.each do |link|
        next if hidden.include?(link) || link.ancestors.any? { |ancestor| hidden.include?(ancestor) }
        file, fragment = link['href'].split('#', 2)
        next unless fragment && glossary_ids.key?(fragment)
        target = File.expand_path(file.empty? ? File.basename(page) : file, directory)
        next unless target == glossary_ids.fetch(fragment)
        abort "#{page}: no word card for glossary entry #{fragment}" unless cards.key?(fragment)

        used.add(fragment)
        link['href'] = relative_href(path, directory, "word-card-#{fragment}")
        link['epub:type'] = 'noteref'
        link['role'] = 'doc-noteref'
        changed = true
      end
      File.write(page, serialize_page(document, mode: :epub)) if changed
    end
    write_notes_page(path, used, cards, glossary_ids) unless used.empty?
  end
end

if $PROGRAM_NAME == __FILE__
  data, notes, *pages = ARGV
  abort 'usage: ruby scripts/epub_word_cards.rb WORDS-DATA.js NOTES.xhtml PAGE.html ...' if pages.empty?
  EpubWordCards.apply(File.expand_path(notes), pages.map { |page| File.expand_path(page) }, EpubWordCards.load_cards(data))
end
