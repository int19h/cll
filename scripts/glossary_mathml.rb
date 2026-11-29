require 'htmlentities'
require 'json'
require 'nokogiri'
require 'open3'
require_relative 'inline_math'
require_relative 'mathjax_packages'

module GlossaryMathML
  CONVERTER = File.join(__dir__, 'glossary-mathml.cjs')
  SOURCE_ROOT = File.expand_path('..', __dir__)
  MATHML_DTD = 'dtd/mathml3.dtd'
  DTD_FILES = [MATHML_DTD, 'dtd/mathml3-qname.mod', 'dtd/htmlmathml-f.ent'].freeze
  INPUT_FILES = [__FILE__, File.join(__dir__, 'inline_math.rb'), *MathJaxPackages::INPUT_FILES,
                 *DTD_FILES.map { |file| File.join(SOURCE_ROOT, file) }].freeze
  # An escaped character consumes its backslash, so \$ stays in the
  # current run and \\ before a delimiter does not escape that delimiter.
  TOKENS = /(\\.|[$](?:\\.|[^$\\])*[$]|[$])/m
  TEX_CONTROL = /\\(?:[A-Za-z]+|.)/m
  TEX_TOKENS = /#{TEX_CONTROL}|./m
  # Match the whitespace skipped by MathJax's TexParser#getNext (\s in JS).
  TEX_SPACE = /[\p{Z}\t-\r\uFEFF]/
  SCRIPT_BASE = /[[:alpha:]](?:#{TEX_SPACE}*[[:alpha:]])*(?=#{TEX_SPACE}*[_^])/
  INVISIBLE_COMMANDS = %w[\label \tag \notag \nonumber \DeclareMathOperator].freeze

  # The dictionary uses these abbreviations as single labels. In TeX an
  # unbraced subscript base is only the preceding character. Group the
  # known labels here, without resolving them to this entry's places.
  GROUPED_BASES = {
    "ce'oi" => %w[bridi],
    'cinctu' => %w[ci ct],
    'fagyfesti' => %w[fa fe],
    'nalbrablo' => %w[ba bl],
    'nilkla' => %w[ni],
    "nunji'a" => %w[nu],
    'nunkalte' => %w[nu],
    'nunpinxe' => %w[nu],
    "nunte'a" => %w[nu],
    "nunterji'a" => %w[nu],
    "pi'egre" => %w[pa pl],
    "ro'inre'o" => %w[re ro],
    "rokre'o" => %w[re ro],
    'xagmau' => %w[xa],
    'xaskemcakcurnu' => %w[cu]
  }.freeze

  # Dictionary corrections for #358. The last two fragments are suffixes
  # attached to the word "klama" in the surrounding notes prose.
  TEX_CORRECTIONS = {
    'cmatce' => {'x1=c1=m1' => 'x_1=c_1=m_1', 'x2=c2' => 'x_2=c_2', 'x3=c3' => 'x_3=c_3'},
    "pi'egre" => {'pl_1=pa1' => 'pl_1=pa_1'},
    'zernerkla' => {'_3' => '{}_3', '_5' => '{}_5'}
  }.freeze

  def self.correct_spelling(word, tex)
    repairs = TEX_CORRECTIONS[word]
    repairs ? repairs.fetch(tex.gsub(TEX_SPACE, ''), tex) : tex
  end

  def self.group_bases(tex, bases)
    tex.gsub(/#{TEX_CONTROL}|#{SCRIPT_BASE}/) do |base|
      bases.include?(base.gsub(TEX_SPACE, '')) ? "{#{base}}" : base
    end
  end

  def self.correct_tex(word, tex)
    tex = correct_spelling(word, tex)
    bases = GROUPED_BASES[word]
    bases ? group_bases(tex, bases) : tex
  end

  def self.checked_tex(word, tex)
    diagnostic = "#{word}: $#{tex}$"
    raise "#{diagnostic}: empty inline TeX block" if tex.strip.empty?

    tokens = tex.scan(TEX_TOKENS)
    raise "#{diagnostic}: unescaped % starts a TeX comment" if tokens.include?('%')
    command = tokens.find { |token| INVISIBLE_COMMANDS.include?(token) }
    raise "#{diagnostic}: #{command} has no visible output in inline TeX" if command

    corrected = correct_tex(word, tex)
    # Control sequences, including explicit spacing, separate bare labels.
    bare = corrected.gsub(TEX_CONTROL, '|').gsub(TEX_SPACE, '')
    malformed = bare.scan(/[[:alpha:]][0-9]+|[[:alpha:]]{2,}(?=[_^])/).uniq
    warn "#{diagnostic}: possible malformed glossary slot (#{malformed.join(', ')})" unless malformed.empty?
    corrected
  end

  def self.validate_mathml(math, word, source)
    xml = "<!DOCTYPE math SYSTEM '#{MATHML_DTD}'>\n#{math}"
    doc = Nokogiri::XML(xml, File.join(SOURCE_ROOT, 'glossary-math.xml')) do |config|
      config.strict.dtdvalid.nonet
    end
    raise doc.errors.first unless doc.errors.empty?
  rescue Nokogiri::XML::SyntaxError => error
    raise "#{word}: $#{source}$: invalid MathML for the book's DTD: #{error.message}"
  end

  def self.render(definitions, build_dir:, packages_dir: nil)
    coder = HTMLEntities.new
    inputs = []
    pieces = definitions.map do |word, text|
      text.split(TOKENS).map do |part|
        next coder.encode(part, :basic) unless part.start_with?('$')

        raise "#{word}: unmatched dollar in glossary text: #{text}" if part == '$'

        source = part[1...-1]
        inputs.push(word: word, tex: checked_tex(word, source), source: source).size - 1
      end
    end
    math = []
    unless inputs.empty?
      env = {'CLL_MATHJAX_DIR' => packages_dir || MathJaxPackages.directory(build_dir)}
      stdout, stderr, status = Open3.capture3(env, 'node', CONVERTER, stdin_data: JSON.generate(inputs))
      raise "Glossary TeX conversion failed:\n#{stderr}" unless status.success?

      math = JSON.parse(stdout)
      # Glossary slots repeat. Validate each distinct result once per batch.
      validated = {}
      inputs.zip(math).each do |input, expression|
        next if validated.key?(expression)

        validate_mathml(expression, input.fetch(:word), input.fetch(:source))
        validated[expression] = true
      end
    end
    pieces.map do |parts|
      definition = parts.map do |part|
        next part if part.is_a?(String)

        "<inlineequation role='mmlinlinemath'>#{math.fetch(part)}</inlineequation>"
      end.join
      next definition if parts.all?(String)

      fragment = Nokogiri::XML::DocumentFragment.parse(definition) { |config| config.strict.nonet }
      fragment.xpath('./inlineequation').each { |equation| InlineMath.keep_together(equation) }
      fragment.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::AS_XML)
    end
  end
end
