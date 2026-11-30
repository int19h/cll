require 'nokogiri'

module InlineMath
  ROLE = 'math-nobreak'
  COMPACT_ROLE = 'math-compact'
  # These elements carry their children's text through the DocBook renderers.
  # Only plain styles can be split. Links, references, and identified or
  # otherwise annotated elements leave the surrounding text flow intact.
  TEXT_STYLES = %w[emphasis foreignphrase phrase literal replaceable subscript superscript].freeze
  COMPACT_TOKENS = {'mi' => /\A[a-zA-Z]*\z/, 'mn' => /\A[0-9]+\z/, 'mo' => /\A[=+−±∓]?\z/}.freeze
  TEXT_RUNS = /[[:space:]]+|[^[:space:]]+/
  SPACE = /\A[[:space:]]/

  def self.grouped?(node)
    node.name == 'phrase' && node['role'].to_s.split.include?(ROLE)
  end

  def self.text_style?(node)
    node.element? && TEXT_STYLES.include?(node.name) && node.attribute_nodes.empty?
  end

  def self.inline_equation?(node)
    node.name == 'inlineequation' && node.element_children.any? { |child| child.name == 'math' }
  end

  # Numbered slot subscripts fit the compact Prince line. Letter subscripts
  # can descend further. Superscripts and tall layouts reserve their height
  # so that an upper script cannot collide with the preceding line.
  def self.compact_math?(node, subscript: true)
    attributes = node.attribute_nodes.map(&:name)
    children = node.element_children
    if COMPACT_TOKENS.key?(node.name)
      return children.empty? && (attributes - %w[form lspace rspace]).empty? &&
             COMPACT_TOKENS.fetch(node.name).match?(node.text)
    end

    return false unless attributes.empty?
    case node.name
    when 'math', 'mrow'
      children.all? { |child| compact_math?(child, subscript: subscript) }
    when 'msub'
      base, index = children
      subscript && children.length == 2 && compact_math?(base, subscript: false) && numbered_index?(index)
    else
      false
    end
  end

  def self.numbered_index?(node)
    # MathJax wraps a braced number in one or more plain rows.
    while node.name == 'mrow' && node.attribute_nodes.empty? && node.element_children.one?
      node = node.element_children.first
    end
    node.name == 'mn' && compact_math?(node, subscript: false)
  end

  def self.compact_part?(node)
    !node.element? || (inline_equation?(node) && node.element_children.all? { |child| compact_math?(child) })
  end

  # Use the nearest text container so an inline style boundary does not
  # separate an equation from adjacent punctuation.
  def self.keep_together(equation)
    return if equation.ancestors.any? { |node| grouped?(node) }

    container = equation.parent
    container = container.parent while text_style?(container)
    Flow.new.wrap(container)
  end

  class Flow
    def initialize
      @run = 0
      @math_runs = {}
      @parts = {}
    end

    def wrap(container)
      container.children.each { |node| collect(node) }
      parts = container.children.flat_map { |node| split(node) }
      container.children.unlink
      parts.chunk_while { |left, right| left[0] == right[0] }.each do |group|
        if group.first[0]
          phrase = Nokogiri::XML::Node.new('phrase', container.document)
          phrase['role'] = group.all? { |_, node| InlineMath.compact_part?(node) } ? "#{ROLE} #{COMPACT_ROLE}" : ROLE
          group.each { |_, node| phrase.add_child(node) }
          container.add_child(phrase)
        else
          group.each { |_, node| container.add_child(node) }
        end
      end
    end

    private

    def collect(node)
      if InlineMath.text_style?(node)
        node.children.each { |child| collect(child) }
      elsif InlineMath.inline_equation?(node)
        @math_runs[@run] = true
        @parts[node] = [[@run, node]]
      elsif node.text? || node.cdata? || node.type == Nokogiri::XML::Node::ENTITY_REF_NODE
        runs = node.content.scan(TEXT_RUNS)
        @parts[node] = runs.map do |text|
          part = runs.length == 1 ? node : text
          if text.match?(SPACE)
            @run += 1
            [nil, part]
          else
            [@run, part]
          end
        end
      elsif node.comment? || node.processing_instruction?
        @parts[node] = [[@run, node]]
      else
        @run += 1
        @parts[node] = [[nil, node]]
      end
    end

    def split(node)
      unless InlineMath.text_style?(node)
        return @parts.fetch(node).map do |run, part|
          part = Nokogiri::XML::Text.new(part, node.document) if part.is_a?(String)
          [@math_runs[run] ? run : nil, part]
        end
      end

      chunks = node.children.flat_map { |child| split(child) }
                   .chunk_while { |left, right| left[0] == right[0] }.to_a
      return [[nil, node]] if chunks.empty?

      # Clone a style only when its text falls on both sides of a wrapper.
      chunks.map do |chunk|
        style = chunks.length == 1 ? node : node.dup(2)
        style.children.unlink
        chunk.each { |_, child| style.add_child(child) }
        [chunk.first[0], style]
      end
    end
  end
  private_constant :Flow
end
