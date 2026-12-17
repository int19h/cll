# frozen_string_literal: true

# Mark each numbered example that has a matching recording, for the listen
# button of assets/scripts/sance-next.js (issues #483 and #522).
#
# Recordings are keyed by the example's stable DocBook xml:id via
# scripts/example-recordings.tsv rather than by its printed number, so added
# or removed examples cannot shift recordings onto the wrong example. An
# example gets data-audio only when its current Lojban (or IPA) text still
# matches the recording's source text under strict normalization.
#
# Only the online HTML forms that load sance.js get the mark. The ePub,
# the PDFs and the one-page form have no audio.
module HtmlExampleAudio
  FOLDER = 'assets/media/examples'
  TABLE = File.expand_path('example-recordings.tsv', __dir__)
  XHTML = 'http://www.w3.org/1999/xhtml'
  # The label of a numbered example, "Example 12.56.", with any spaces. The
  # book's examples have no title text; a DocBook title would follow the label.
  LABEL = /\AExample[[:space:]]+([0-9A-Z]+\.[0-9]+)\.(?:[[:space:]]|\z)/

  Entry = Struct.new(:file, :id, :source_number, :kind, :source_text, keyword_init: true)

  module_function

  def load_table(path = TABLE)
    by_id = {}
    seen_files = {}
    File.foreach(path, encoding: 'UTF-8').with_index(1) do |line, lineno|
      stripped = line.chomp
      next if stripped.empty? || stripped.start_with?('#')
      next if stripped == "file\tid\tsource_number\tkind\tsource_text"

      fields = stripped.split("\t", -1)
      raise ArgumentError, "#{path}:#{lineno}: expected 5 columns, got #{fields.size}" unless fields.size == 5

      file, id, source_number, kind, source_text = fields
      raise ArgumentError, "#{path}:#{lineno}: duplicate id #{id}" if by_id.key?(id)
      raise ArgumentError, "#{path}:#{lineno}: duplicate file #{file}" if seen_files.key?(file)

      seen_files[file] = id
      by_id[id] = Entry.new(file: file, id: id, source_number: source_number, kind: kind, source_text: source_text)
    end
    by_id
  end

  def strip_noise(node)
    copy = node.dup
    copy.xpath(
      './/*[contains(concat(" ", normalize-space(@class), " "), " comment ")]' \
      ' | .//*[contains(concat(" ", normalize-space(@class), " "), " indexterm ")]'
    ).each(&:remove)
    copy.xpath('.//h:td | .//h:th | .//h:p', 'h' => XHTML).each do |el|
      el.add_previous_sibling(Nokogiri::XML::Text.new(' ', copy.document))
      el.add_next_sibling(Nokogiri::XML::Text.new(' ', copy.document))
    end
    copy.text.gsub(/[[:space:]]+/, ' ').strip
  end

  def extract_spoken(example)
    contents = example.at_xpath(
      './h:div[contains(concat(" ", normalize-space(@class), " "), " example-contents ")]',
      'h' => XHTML
    )
    return ['jbo', ''] unless contents

    nodes = contents.xpath(
      './/h:tr[contains(concat(" ", normalize-space(@class), " "), " jbo ")]' \
      ' | .//h:table[contains(concat(" ", normalize-space(@class), " "), " lujvo-making ")]' \
        '//h:p[contains(concat(" ", normalize-space(@class), " "), " jbo ")]' \
      ' | .//h:p[contains(concat(" ", normalize-space(@class), " "), " jbophrase ")]' \
      ' | .//h:p[contains(concat(" ", normalize-space(@class), " "), " pronunciation-jbo ")]' \
      ' | .//h:p[contains(concat(" ", normalize-space(@class), " "), " compound-cmavo-jbo ")]',
      'h' => XHTML
    )
    kind = 'jbo'
    if nodes.empty?
      nodes = contents.xpath(
        './/h:p[contains(concat(" ", normalize-space(@class), " "), " pronunciation-ipa ")]',
        'h' => XHTML
      )
      kind = 'ipa'
    end
    [kind, nodes.map { |node| strip_noise(node) }.reject(&:empty?).join(' ')]
  end

  # Strict normalization for comparing an example's current spoken text against
  # its recording's source text:
  # - IPA examples: collapse whitespace only.
  # - Lojban examples: keep letter case (stress marks in pronunciation
  #   examples) and apostrophes (') intact; drop silent syllable commas (,);
  #   replace elidable brackets ([ ]), continuation ellipses (… / ...),
  #   grouping-aid dashes (-- / standalone - / en- and em-dashes), and pause
  #   dots (.) with spaces; collapse whitespace. Any added, removed, or
  #   changed word fails the match.
  def normalize(text, kind = 'jbo')
    return text.gsub(/[[:space:]]+/, ' ').strip if kind == 'ipa'

    s = text.delete(',')
    s = s.tr('[]', '  ')
    s = s.gsub('…', ' ').gsub('...', ' ')
    s = s.gsub(/[–—]/, ' ')
    s = s.gsub(/--+/, ' ')
    s = s.gsub(/(?:\A|[[:space:]])-(?=[[:space:]]|\z)/, ' ')
    s = s.tr('.', ' ')
    s.gsub(/[[:space:]]+/, ' ').strip
  end

  # Returns the count of examples that got a mark.
  def mark!(document, folder: FOLDER, table: nil)
    entries = table.is_a?(Hash) ? table : load_table(table || TABLE)
    marked = 0
    document.xpath('//h:div[contains(concat(" ", normalize-space(@class), " "), " example ")]' \
                   '/h:div[contains(concat(" ", normalize-space(@class), " "), " example-title ")]',
                   'h' => XHTML).each do |title|
      label = title.text.gsub(/[[:space:]]+/, ' ').strip
      next unless LABEL.match?(label)

      example = title.parent
      id = example['id'].to_s
      entry = entries[id]
      next unless entry
      next unless File.file?(File.join(folder, entry.file))

      kind, spoken = extract_spoken(example)
      next unless kind == entry.kind && !spoken.empty?
      next unless normalize(spoken, kind) == normalize(entry.source_text, entry.kind)

      example['data-audio'] = entry.file
      marked += 1
    end
    marked
  end
end
