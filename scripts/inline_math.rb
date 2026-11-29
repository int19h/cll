require 'nokogiri'

module InlineMath
  ROLE = 'math-nobreak'
  # These elements carry their children's text through the DocBook renderers.
  # Generated labels and quotes have their own visible content.
  TEXT_STYLES = %w[emphasis foreignphrase phrase link ulink subscript superscript].freeze
  INVISIBLE = %w[anchor indexterm].freeze
  TEXT_RUNS = /[[:space:]]+|[^[:space:]]+/
  SPACE = /\A[[:space:]]/

  def self.grouped?(node)
    node.name == 'phrase' && node['role'].to_s.split.include?(ROLE)
  end

  def self.text_style?(node)
    node.element? && TEXT_STYLES.include?(node.name) && !grouped?(node)
  end

  def self.inline_equation?(node)
    node.name == 'inlineequation' && node.element_children.any? { |child| child.name == 'math' }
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
          phrase['role'] = ROLE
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
      elsif node.comment? || node.processing_instruction? || INVISIBLE.include?(node.name)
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
      chunks.map.with_index do |chunk, index|
        style = chunks.length == 1 ? node : node.dup(2)
        style.children.unlink
        if index.positive?
          style.remove_attribute('id')
          style.attribute_with_ns('id', 'http://www.w3.org/XML/1998/namespace')&.remove
        end
        chunk.each { |_, child| style.add_child(child) }
        [chunk.first[0], style]
      end
    end
  end
  private_constant :Flow
end
