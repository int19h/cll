require 'nokogiri'

module InlineMath
  ROLE = 'math-nobreak'
  LEADING_RUN = /\A[^[:space:]]+/
  TRAILING_RUN = /[^[:space:]]+\z/

  # Bind an equation to any text attached to it, including suffixes such
  # as "-less." Leave whitespace outside the span as a line break opportunity.
  def self.keep_together(equation)
    parent = equation.parent
    return if parent.name == 'phrase' && parent['role'] == ROLE

    left = take_run(equation.previous_sibling, TRAILING_RUN)
    right = take_run(equation.next_sibling, LEADING_RUN)
    phrase = equation.previous_sibling
    unless phrase&.name == 'phrase' && phrase['role'] == ROLE
      phrase = Nokogiri::XML::Node.new('phrase', equation.document)
      phrase['role'] = ROLE
      equation.add_previous_sibling(phrase)
    end
    phrase.add_child(Nokogiri::XML::Text.new(left, equation.document)) if left
    phrase.add_child(equation)
    phrase.add_child(Nokogiri::XML::Text.new(right, equation.document)) if right
  end

  def self.take_run(node, pattern)
    return unless node&.text? && (run = node.content[pattern])

    remainder = node.content.sub(pattern, '')
    remainder.empty? ? node.remove : node.content = remainder
    run
  end
  private_class_method :take_run
end
