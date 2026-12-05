require 'nokogiri'

module InlineMath
  ROLE = 'math-nobreak'
  KEEP_ROLE = 'math-keep'
  COMPACT_ROLE = 'math-compact'
  # These elements carry their children's text through the DocBook renderers.
  # Only plain styles can be split. Links, references, and identified or
  # otherwise annotated elements leave the surrounding text flow intact.
  TEXT_STYLES = %w[emphasis foreignphrase phrase literal replaceable subscript superscript].freeze
  HTML_TEXT_STYLES = %w[span em i b strong small cite sub sup abbr].freeze
  HTML_STYLE_ATTRIBUTES = %w[class lang dir].freeze
  OPEN_PUNCTUATION = /[(\[\{“‘«‹"'\/-]\z/
  CLOSE_PUNCTUATION = /\A[)\]\}”’»›"'.,;:!?\/-]/
  COMPACT_TOKENS = {'mi' => /\A[a-zA-Z]*\z/, 'mn' => /\A[0-9]+\z/, 'mo' => /\A[=+−±∓]?\z/}.freeze
  TEXT_RUNS = /[[:space:]]+|[^[:space:]]+/
  SPACE = /\A[[:space:]]/

  def self.grouped?(node)
    node.name == 'phrase' && node['role'].to_s.split.include?(KEEP_ROLE)
  end

  def self.text_style?(node)
    node.element? && TEXT_STYLES.include?(node.name) && node.attribute_nodes.empty?
  end

  def self.inline_equation?(node)
    node.name == 'inlineequation' && node.element_children.any? { |child| child.name == 'math' }
  end

  def self.atom?(node)
    node.name == 'place' || inline_equation?(node)
  end

  def self.single_row(math)
    return if math.element_children.size <= 1

    row = Nokogiri::XML::Node.new('mrow', math.document)
    row.namespace = math.namespace
    row.add_child(math.children)
    math.add_child(row)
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

  def self.wrap_equation(equation)
    math = equation.element_children.reject { |child| child.name == 'alt' }
    unless math.one? && math.first.name == 'math'
      raise "Expected one MathML expression in inlineequation at line #{equation.line}"
    end

    box = Nokogiri::XML::Node.new('phrase', equation.document)
    box['role'] = compact_math?(math.first) ? "#{ROLE} #{COMPACT_ROLE}" : ROLE
    equation.add_previous_sibling(box)
    box.add_child(equation)
  end

  # Use the nearest text container so an inline style boundary does not
  # separate an equation from adjacent punctuation.
  def self.keep_together(equation)
    return if equation.ancestors.any? { |node| grouped?(node) }

    container = equation.parent
    container = container.parent while text_style?(container)
    Flow.new.wrap(container)
  end

  # DocBook can emit text outside a source group, for example the marks of
  # a quotation. Join those edges after rendering, while its interior still
  # flows normally. Existing math groups stay intact.
  def self.keep_rendered_edges(document)
    document.css('.math-nobreak').filter_map do |box|
      group = box.ancestors.find { |node| node['class'].to_s.split.include?(KEEP_ROLE) } || box
      container = group.parent
      container = container.parent while html_text_style?(container)
      container
    end.uniq.each { |container| Flow.new(rendered: true).wrap(container) }
  end

  def self.html_text_style?(node)
    node.element? && HTML_TEXT_STYLES.include?(node.name) &&
      (node.attribute_nodes.map(&:name) - HTML_STYLE_ATTRIBUTES).empty?
  end

  class Flow
    def initialize(rendered: false)
      @rendered = rendered
      @punctuated_runs = {}
      @previous = nil
      @run = 0
      @math_runs = {}
      @parts = {}
    end

    def wrap(container)
      container.children.each { |node| collect(node) }
      @math_runs.select! { |run, _| @punctuated_runs[run] } if @rendered
      return if @math_runs.empty?

      parts = container.children.flat_map { |node| split(node) }
      container.children.unlink
      parts.chunk_while { |left, right| left[0] == right[0] }.each do |group|
        if group.first[0]
          phrase = Nokogiri::XML::Node.new(@rendered ? 'span' : 'phrase', container.document)
          phrase.namespace = container.namespace if @rendered
          phrase[@rendered ? 'class' : 'role'] = KEEP_ROLE
          group.each { |_, node| phrase.add_child(node) }
          # Semantic boundaries such as links are handled by their own pass.
          # Only follow the plain styles that collect could have traversed.
          phrase.children.each { |child| wrap_atoms(child) } unless @rendered
          container.add_child(phrase)
        else
          group.each { |_, node| container.add_child(node) }
        end
      end
    end

    private

    def wrap_atoms(node)
      if InlineMath.inline_equation?(node)
        InlineMath.wrap_equation(node)
      elsif InlineMath.text_style?(node)
        node.children.each { |child| wrap_atoms(child) }
      end
    end

    def style?(node)
      return InlineMath.text_style?(node) unless @rendered

      InlineMath.html_text_style?(node) && (node['class'].to_s.split & [KEEP_ROLE, ROLE]).empty?
    end

    def atom?(node)
      return InlineMath.atom?(node) unless @rendered

      node.element? && (node['class'].to_s.split & [KEEP_ROLE, ROLE]).any?
    end

    def collect(node)
      if style?(node)
        node.children.each { |child| collect(child) }
      elsif atom?(node)
        @math_runs[@run] = true
        @parts[node] = [[@run, node]]
        @punctuated_runs[@run] = true if @previous.is_a?(String) && @previous.match?(OPEN_PUNCTUATION)
        @previous = :math
      elsif node.text? || node.cdata? || node.type == Nokogiri::XML::Node::ENTITY_REF_NODE
        runs = node.content.scan(TEXT_RUNS)
        @parts[node] = runs.map do |text|
          part = runs.length == 1 ? node : text
          if text.match?(SPACE)
            @run += 1
            @previous = nil
            [nil, part]
          else
            @punctuated_runs[@run] = true if @previous == :math && text.match?(CLOSE_PUNCTUATION)
            @previous = text
            [@run, part]
          end
        end
      elsif node.comment? || node.processing_instruction?
        @parts[node] = [[@run, node]]
      else
        @run += 1
        @previous = nil
        @parts[node] = [[nil, node]]
      end
    end

    def split(node)
      unless style?(node)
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
