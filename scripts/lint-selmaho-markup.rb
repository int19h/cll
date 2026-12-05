require_relative 'chapter-lint'

abort "Usage: ruby #{$PROGRAM_NAME} chapters/*.xml" if ARGV.empty?

# A selma'o name is uppercase letters with lowercase 'h' for the Lojban
# apostrophe, optionally followed by a single sub-selma'o digit and/or '*'
# for experimental selma'o (as in chapter 22). Compound and alternative
# entries join selma'o names with '+' or '/' (e.g. NAhE+BO, PA+PA, PA/BY,
# LAhE/NAhE+BO).
SINGLE_SELMAHO = /[A-Z]+(?:h[A-Z]+)*[0-9]?\*?/
SELMAHO_EXPR = /\A#{SINGLE_SELMAHO}(?:[+\/]#{SINGLE_SELMAHO})*\z/

# Legitimate non-selma'o placeholders in chapter 19's elidable-terminator
# table (section-elidable-terminators): te'u ("various") and vau ("(none)").
ALLOWED_SELMAHO = %w[various (none)].freeze

def visible_text(node)
  node.xpath('.//text()[not(ancestor::indexterm)]').map(&:text).join.strip
end

errors = ARGV.flat_map do |path|
  doc = ChapterLint.read(path)

  bad_selmaho = doc.xpath('//selmaho').filter_map do |node|
    text = node.text.strip
    next if node.element_children.empty? &&
            (text.match?(SELMAHO_EXPR) || ALLOWED_SELMAHO.include?(text))

    "#{path}:#{ChapterLint.source_line(node)}: <selmaho> holds #{text.inspect}, not a selma'o name (use <cmavo> for Lojban words)"
  end

  # Reverse check: a <cmavo> outside an English <gloss> must not hold a
  # selma'o name (inside <gloss>, single uppercase words like "I" are English).
  bad_cmavo = doc.xpath('//cmavo').filter_map do |node|
    next if node.ancestors.any? { |ancestor| ancestor.name == 'gloss' }

    text = visible_text(node)
    bare = text.sub(/\A\[(.*)\]\z/, '\1').strip
    next unless bare.match?(SELMAHO_EXPR)

    "#{path}:#{ChapterLint.source_line(node)}: <cmavo> holds selma'o name #{text.inspect} (use <selmaho> for selma'o names)"
  end

  bad_selmaho + bad_cmavo
end

abort errors.join("\n") unless errors.empty?
puts "selmaho/cmavo markup passes in #{ARGV.size} chapter files."
