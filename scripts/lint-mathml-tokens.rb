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
  SIGNS = %w[+ − ± ∓].freeze
  ROWS = %w[math mmlmath mmlinlinemath mrow mstyle msqrt mtd mphantom mpadded].freeze
  SPACE_LIKE = %w[mspace mtext maligngroup malignmark].freeze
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
      if token.name == 'mo' && SIGNS.include?(value) && prefix_sign?(token) &&
         [token['form'], token['lspace'], token['rspace']] != %w[prefix 0 0]
        diagnostics << "#{location}: mark the leading #{value} with form=\"prefix\" lspace=\"0\" rspace=\"0\""
      end
      diagnostics
    end
  rescue Nokogiri::XML::SyntaxError => error
    ["#{path}: #{error.message}"]
  end

  def self.prefix_sign?(token)
    return token['form'] == 'prefix' if token['form']
    return false unless ROWS.include?(token.parent.name)

    visible = token.parent.element_children.reject { |child| SPACE_LIKE.include?(child.name) }
    visible.length > 1 && visible.first == token && visible[1].name != 'mo'
  end
  private_class_method :prefix_sign?
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: ruby #{$PROGRAM_NAME} chapters/*.xml" if ARGV.empty?
  errors = ARGV.flat_map { |path| MathMLTokens.errors(File.read(path), path) }
  warn errors.join("\n") unless errors.empty?
  exit(errors.empty? ? 0 : 1)
end
