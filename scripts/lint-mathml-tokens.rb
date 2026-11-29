require 'json'
require 'nokogiri'

module MathMLTokens
  # MathJax 3's mo and mn font maps and its operator prime map replace
  # these glyphs. Also catch the TeX shorthand '*' for multiplication.
  OPERATOR_ALIASES = {
    '-' => '−', '*' => '∗', "'" => '′', '"' => '″', '`' => '‵',
    '‘' => '‵', '’' => '′', '‚' => '′', '‛' => '‵',
    '“' => '‶', '”' => '″', '„' => '″', '‟' => '‶'
  }.freeze
  PRIME_ALIASES = OPERATOR_ALIASES.keys - %w[- *]
  PRIME_MARKS = (PRIME_ALIASES + %w[′ ″ ‴ ‵ ‶ ‷ ⁗]).freeze
  OPERATORS = JSON.parse(File.read(File.join(__dir__, 'mathml-operators.json'))).freeze
  ROOT = File.expand_path('..', __dir__)
  HEADER = <<~XML
    <!DOCTYPE book [<!ENTITY % pub SYSTEM "xml/iso-pub.ent">%pub;
    <!ENTITY % math SYSTEM "dtd/htmlmathml-f.ent">%math;]>
    <book xmlns:xlink="http://www.w3.org/1999/xlink">
  XML

  def self.errors(source, path)
    doc = Nokogiri::XML("#{HEADER}#{source}\n</book>", File.join(ROOT, 'lint-mathml.xml')) do |config|
      config.strict.dtdload.noent.nonet
    end
    doc.xpath('//*[local-name()="mo" or local-name()="mi" or local-name()="mn"]').flat_map do |token|
      next [] if token.namespace && token.namespace.href != 'http://www.w3.org/1998/Math/MathML'

      value = token.text.strip
      chars = value.chars
      aliases = case token.name
                when 'mo'
                  signs = chars & %w[- *]
                  chars.all? { |char| PRIME_MARKS.include?(char) } ? signs + (chars & PRIME_ALIASES) : signs
                when 'mn' then chars & ['-']
                when 'mi' then value.size == 1 ? [value] : []
                end
      location = "#{path}:#{token.line - HEADER.lines.size}"
      diagnostics = aliases.uniq.filter_map do |char|
        glyph = OPERATOR_ALIASES[char]
        next unless glyph

        "#{location}: <#{token.name}> uses #{char.inspect}, use #{glyph.inspect} instead"
      end
      if token.name == 'mo' && OPERATORS.fetch('signs').include?(value) && prefix_sign?(token) &&
         [token['form'], token['lspace'], token['rspace']] != %w[prefix 0 0]
        diagnostics << "#{location}: mark the unary #{value} with form=\"prefix\" lspace=\"0\" rspace=\"0\""
      end
      diagnostics
    end
  rescue Nokogiri::XML::SyntaxError => error
    ["#{path}: #{error.message}"]
  end

  def self.prefix_sign?(token)
    return true if token['form'] == 'prefix'

    item = token
    while item.parent && operator_token(item.parent) == token
      item = item.parent
    end
    return false unless OPERATORS.fetch('rows').include?(item.parent.name)

    row = visible_children(item.parent)
    index = row.index(item)
    index < row.length - 1 && starts_operand?(row, index)
  end

  def self.visible_children(node)
    node.element_children.reject { |child| OPERATORS.fetch('spaceLike').include?(child.name) }
  end

  def self.operator_token(node)
    return node if node.nil? || node.name == 'mo'
    return operator_token(node.element_children.first) if OPERATORS.fetch('scripts').include?(node.name)

    if OPERATORS.fetch('singleItemRows').include?(node.name)
      children = visible_children(node)
      return operator_token(children.first) if children.length == 1
    end
    nil
  end

  def self.starts_operand?(row, index)
    return true if index.zero?

    previous = operator_token(row[index - 1])
    return false unless previous
    return true if previous['form'] == 'prefix'

    symbol = previous.text.strip
    return false if previous['form'] == 'postfix' || OPERATORS.fetch('postfix').include?(symbol) ||
                    symbol.match?(/\A[\p{Pe}\p{Pf}]+\z/)

    !OPERATORS.fetch('symmetricFences').include?(symbol) || previous['form'] == 'infix' ||
      starts_operand?(row, index - 1)
  end
  private_class_method :prefix_sign?, :visible_children, :operator_token, :starts_operand?
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: ruby #{$PROGRAM_NAME} chapters/*.xml" if ARGV.empty?
  errors = ARGV.flat_map { |path| MathMLTokens.errors(File.read(path), path) }
  warn errors.join("\n") unless errors.empty?
  exit(errors.empty? ? 0 : 1)
end
