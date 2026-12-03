require_relative 'chapter-lint'

abort "Usage: ruby #{$PROGRAM_NAME} chapters/*.xml" if ARGV.empty?

math_elements = %w[dbmath dbinlinemath mmlmath mmlinlinemath math
                   equation informalequation inlineequation mathphrase]
prose_in_equations = %w[title caption]

errors = ARGV.flat_map do |path|
  doc = ChapterLint.read(path)
  old = doc.xpath('//subscript').filter_map do |node|
    previous = node.previous_sibling
    previous = previous.previous_sibling while previous&.comment? || previous&.processing_instruction?
    number = node.text.strip
    next unless (previous&.text? || previous&.cdata?) && previous.text.end_with?('x') && number.match?(/\A[0-9]+\z/)
    containers = node.ancestors.take_while { |ancestor| !prose_in_equations.include?(ancestor.name) }
    next if containers.any? { |ancestor| math_elements.include?(ancestor.name) }

    "#{path}:#{ChapterLint.source_line(node)}: write <place>x#{number}</place> for a place name"
  end
  invalid = doc.xpath('//place').filter_map do |node|
    next if node.element_children.empty? && node.text.match?(/\Ax[1-9][0-9]*\z/)

    "#{path}:#{ChapterLint.source_line(node)}: <place> needs a full place name such as x1"
  end
  old + invalid
end

abort errors.join("\n") unless errors.empty?
puts "Place names pass in #{ARGV.size} chapter files."
