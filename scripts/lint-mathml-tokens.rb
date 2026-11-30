require 'json'
require 'nokogiri'
require 'open3'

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
  CLASSIFIER = File.join(__dir__, 'mathml-signs.cjs')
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
    forms = sign_forms(doc)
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
      if forms[token] == 'prefix' && [token['form'], token['lspace'], token['rspace']] != %w[prefix 0 0]
        diagnostics << "#{location}: mark the unary #{value} with form=\"prefix\" lspace=\"0\" rspace=\"0\""
      elsif token['form'] == 'prefix' && %w[+ − ± ∓].include?(value) && !forms.key?(token)
        diagnostics << "#{location}: remove prefix spacing from #{value}, which has no unary operand in this position"
      elsif forms[token] == 'postfix' && token['form'] == 'prefix'
        diagnostics << "#{location}: use postfix form for the doubled #{value}"
      end
      diagnostics
    end
  rescue Nokogiri::XML::SyntaxError => error
    ["#{path}: #{error.message}"]
  end

  def self.sign_forms(doc)
    roots = doc.xpath('//*[local-name()="math" or local-name()="mmlmath" or local-name()="mmlinlinemath"]')
               .select { |node| node.namespace.nil? || node.namespace.href == 'http://www.w3.org/1998/Math/MathML' }
    return {} if roots.empty?

    tokens = []
    input = roots.map { |node| describe_node(node, tokens) }
    json, diagnostics, status = Open3.capture3('node', CLASSIFIER, stdin_data: JSON.generate(input))
    raise "MathML sign classifier failed: #{diagnostics}" unless status.success?

    JSON.parse(json).to_h { |id, form| [tokens.fetch(id), form] }
  end

  def self.describe_node(node, tokens)
    children = node.element_children
    id = tokens.length
    tokens << node
    {id: id, kind: node.name, text: children.empty? ? node.text.strip : '',
     form: node['form'], separator: node['separator'] == 'true',
     children: children.map { |child| describe_node(child, tokens) }}
  end
  private_class_method :sign_forms, :describe_node
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: ruby #{$PROGRAM_NAME} chapters/*.xml" if ARGV.empty?
  errors = ARGV.flat_map { |path| MathMLTokens.errors(File.read(path), path) }
  warn errors.join("\n") unless errors.empty?
  exit(errors.empty? ? 0 : 1)
end
