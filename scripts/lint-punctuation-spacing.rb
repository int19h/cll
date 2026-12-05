require 'strscan'
require_relative 'chapter-lint'

module PunctuationSpacingLint
  # Lojban text and interlinear content: leading '.' can be a Lojban pause dot
  # (such as .i or .gy.), ',' can be a syllable separator, and whitespace in
  # <jbo>/<gloss> delimits interlinear table columns.
  LOJBAN_ELEMENTS = %w[
    jbo gloss jbophrase
    valsi cmevla rafsi cmavo gismu veljvo selmaho
    letteral diphthong morphology pseudo-cmavo ipa
    pronunciation compound-cmavo
    elidable sumti selbri
  ].freeze

  # Verbatim, literal, code, and grammar-template elements: whitespace is
  # preserved or separates syntactic tokens.
  VERBATIM_ELEMENTS = %w[
    literallayout programlisting screen synopsis address
    literal code computeroutput userinput command markup
    grammar-template
  ].freeze

  # Mathematical elements: whitespace separates tokens or MathML nodes.
  # Prose titles/captions inside equations are checked normally.
  MATH_ELEMENTS = %w[
    dbmath dbinlinemath mmlmath mmlinlinemath math
    equation informalequation inlineequation mathphrase
  ].freeze
  PROSE_IN_EQUATIONS = %w[title caption].freeze

  CLOSE_PUNCTUATION_RE = /\A([ \t]*(?:\r?\n[ \t]*)+|[ \t]+)([,.;:)\]\u201d\u2019!?])(.*)\z/m
  OPEN_PUNCTUATION_RE = /\A(.*)([\(\[\u201c\u2018])([ \t]*(?:\r?\n[ \t]*)+|[ \t]+)\z/m
  NEXT_ELEMENT_RE = /(?:<!--.*?-->|<\?.*?\?>)*<([A-Za-z_][\w:.-]*)/m

  Violation = Struct.new(:path, :line, :side, :elem, :parent, :punct, :newline, keyword_init: true) do
    def format
      kind = newline ? 'newline' : 'space'
      if side == :before
        "#{path}:#{line}: #{kind} before #{punct.inspect} after <#{elem}> (inside <#{parent}>)"
      else
        "#{path}:#{line}: #{kind} after #{punct.inspect} before <#{elem}> (inside <#{parent}>)"
      end
    end
  end

  def self.excluded?(stack)
    in_math = false
    stack.each do |frame|
      name = frame[:name]
      return true if LOJBAN_ELEMENTS.include?(name)
      return true if VERBATIM_ELEMENTS.include?(name)
      return true if name == 'foreignphrase' && frame[:lang] == 'jbo'

      if MATH_ELEMENTS.include?(name)
        in_math = true
      elsif PROSE_IN_EQUATIONS.include?(name)
        in_math = false
      end
    end
    in_math
  end

  def self.extract_lang(attrs)
    return nil unless attrs && attrs.include?('lang')

    match = attrs.match(/(?:\bxml:lang|\blang)\s*=\s*(?:"([^"]*)"|'([^']*)')/)
    match ? (match[1] || match[2]) : nil
  end

  def self.scan(raw, path: '<input>', fix: false)
    ChapterLint.parse_string(raw)

    scanner = StringScanner.new(raw)
    stack = []
    after_element_end = false
    prev_elem = nil
    line = 1
    violations = []
    output = fix ? +'' : nil

    until scanner.eos?
      if (token = scanner.scan(/<\?.*?\?>/m))
        output << token if fix
        line += token.count("\n")
      elsif (token = scanner.scan(/<!--.*?-->/m))
        output << token if fix
        line += token.count("\n")
      elsif (token = scanner.scan(/<!\[CDATA\[.*?\]\]>/m))
        output << token if fix
        line += token.count("\n")
        after_element_end = false
      elsif (token = scanner.scan(/<!DOCTYPE\s+[^>\[]+(?:\[.*?\])?\s*>/m))
        output << token if fix
        line += token.count("\n")
        after_element_end = false
      elsif (token = scanner.scan(/<\/([A-Za-z_][\w:.-]*)\s*>/))
        local = scanner[1].sub(/\A.*:/, '')
        stack.pop if stack.last && stack.last[:name] == local
        output << token if fix
        line += token.count("\n")
        after_element_end = true
        prev_elem = local
      elsif (token = scanner.scan(/<([A-Za-z_][\w:.-]*)((?:"[^"]*"|'[^']*'|[^>"'\/])*)(\/?)>/m))
        local = scanner[1].sub(/\A.*:/, '')
        attrs = scanner[2]
        self_closing = (scanner[3] == '/')
        if self_closing
          after_element_end = true
          prev_elem = local
        else
          stack.push(name: local, lang: extract_lang(attrs))
          after_element_end = false
          prev_elem = nil
        end
        output << token if fix
        line += token.count("\n")
      elsif (token = scanner.scan(/[^<]+/))
        fixed_token = token
        parent_name = stack.last ? stack.last[:name] : '(root)'
        if !excluded?(stack)
          if after_element_end && (match = CLOSE_PUNCTUATION_RE.match(fixed_token))
            ws = match[1]
            punct = match[2]
            rest = match[3]
            ellipsis = (punct == '.' && rest.start_with?('.'))
            lojban_dot = (punct == '.' && rest.match?(/\A[A-Za-z]/))
            unless ellipsis || lojban_dot
              violations << Violation.new(
                path: path,
                line: line + ws.count("\n"),
                side: :before,
                elem: prev_elem,
                parent: parent_name,
                punct: punct,
                newline: ws.include?("\n")
              )
              fixed_token = punct + rest if fix
            end
          end

          if scanner.check(NEXT_ELEMENT_RE) && (open_match = OPEN_PUNCTUATION_RE.match(fixed_token))
            next_elem = scanner[1].sub(/\A.*:/, '')
            prefix = open_match[1]
            punct = open_match[2]
            ws = open_match[3]
            open_line = line + token.byteslice(0, token.bytesize - ws.bytesize).count("\n")
            violations << Violation.new(
              path: path,
              line: open_line,
              side: :after,
              elem: next_elem,
              parent: parent_name,
              punct: punct,
              newline: ws.include?("\n")
            )
            fixed_token = prefix + punct if fix
          end
        end
        output << fixed_token if fix
        line += token.count("\n")
        after_element_end = false
      else
        abort "#{path}:#{line}: unexpected XML character near #{scanner.peek(20).inspect}"
      end
    end

    [violations, output]
  end

  def self.run(argv)
    fix = false
    paths = []
    argv.each do |arg|
      if arg == '--fix'
        fix = true
      else
        paths << arg
      end
    end
    abort "Usage: ruby #{$PROGRAM_NAME} [--fix] chapters/*.xml" if paths.empty?

    all_violations = []
    changed_files = 0
    paths.each do |path|
      raw = File.read(path, encoding: 'UTF-8')
      violations, fixed = scan(raw, path: path, fix: fix)
      all_violations.concat(violations)
      if fix && !violations.empty?
        File.write(path, fixed, encoding: 'UTF-8')
        changed_files += 1
      end
    end

    if fix
      nl = all_violations.count(&:newline)
      sl = all_violations.size - nl
      puts "Fixed #{all_violations.size} punctuation spacing issues (#{nl} newline, #{sl} same-line) across #{changed_files} of #{paths.size} files."
      return 0
    end

    unless all_violations.empty?
      nl = all_violations.count(&:newline)
      sl = all_violations.size - nl
      warn all_violations.map(&:format).join("\n")
      warn "Found #{all_violations.size} punctuation spacing issues (#{nl} newline, #{sl} same-line) in #{paths.size} files."
      return 1
    end

    puts "Punctuation spacing passes in #{paths.size} chapter files."
    0
  end
end

exit PunctuationSpacingLint.run(ARGV) if $PROGRAM_NAME == __FILE__
