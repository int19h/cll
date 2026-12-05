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

  # Index fields that sit before DocBook's generated ": " separator or inside
  # "(see ...)" / "(see also ...)".
  INDEX_FIELD_ELEMENTS = %w[primary secondary tertiary see seealso].freeze
  # Invisible metadata elements that can appear at the edges of a <title>.
  TITLE_INVISIBLE_ELEMENTS = %w[anchor indexterm].freeze

  CLOSE_PUNCTUATION_RE = /\A([ \t]*(?:\r?\n[ \t]*)+|[ \t]+)([,.;:)\]\u201d\u2019!?])(.*)\z/m
  INLINE_NL_CLOSE_RE = /(?<=\S)([ \t]*(?:\r?\n[ \t]*)+)([,.;:)\]\u201d\u2019!?])/
  OPEN_PUNCTUATION_RE = /\A(.*)([\(\[\u201c\u2018])([ \t]*(?:\r?\n[ \t]*)+|[ \t]+)\z/m
  CLOSE_PUNCT_CHAR_RE = /\A[,.;:)\]\u201d\u2019!?]/
  OPEN_PUNCT_CHAR_RE = /[\(\[\u201c\u2018]\z/
  LEADING_WS_RE = /\A([ \t]*(?:\r?\n[ \t]*)+|[ \t]+)(.*)\z/m
  TRAILING_WS_RE = /\A(.*?)([ \t]*(?:\r?\n[ \t]*)+|[ \t]+)\z/m

  Token = Struct.new(
    :type, :raw, :fixed, :line, :name, :lang, :type_attr, :pubwork_attr,
    :elidable_attr, :stack, :match_idx,
    keyword_init: true
  )

  Violation = Struct.new(:path, :line, :side, :elem, :parent, :punct, :newline, keyword_init: true) do
    def format
      kind = newline ? 'newline' : 'space'
      case side
      when :before
        "#{path}:#{line}: #{kind} before #{punct.inspect} after <#{elem}> (inside <#{parent}>)"
      when :inline_before
        "#{path}:#{line}: newline before #{punct.inspect} (inside <#{parent}>)"
      when :after
        "#{path}:#{line}: #{kind} after #{punct.inspect} before <#{elem}> (inside <#{parent}>)"
      when :inner_start
        "#{path}:#{line}: leading #{kind} inside <#{elem}> (inside <#{parent}>)"
      when :inner_end
        "#{path}:#{line}: trailing #{kind} inside <#{elem}> (inside <#{parent}>)"
      end
    end
  end

  def self.excluded?(stack, allow_gloss: false)
    in_math = false
    stack.each do |frame|
      name = frame[:name]
      if LOJBAN_ELEMENTS.include?(name)
        return true unless allow_gloss && name == 'gloss'
      end
      return true if VERBATIM_ELEMENTS.include?(name)
      return true if %w[foreignphrase quote].include?(name) && frame[:lang] == 'jbo'

      if MATH_ELEMENTS.include?(name)
        in_math = true
      elsif PROSE_IN_EQUATIONS.include?(name)
        in_math = false
      end
    end
    in_math
  end

  def self.extract_attr(attrs, *names)
    return nil unless attrs && !attrs.empty?

    pattern = names.map { |n| Regexp.escape(n) }.join('|')
    match = attrs.match(/(?:^|\s)(?:#{pattern})\s*=\s*(?:"([^"]*)"|'([^']*)')/)
    match ? (match[1] || match[2]) : nil
  end

  def self.bracketed_elidable?(token, tokens, open_idx)
    return false unless token.name == 'elidable'
    return false if token.elidable_attr == 'false'

    # xml_preprocess.rb:226-238 wraps <elidable> in "[...]" only inside
    # interlinear-gloss-itemized > (jbo|gloss) > elidable when non-empty.
    parent = token.stack[-1]
    grandparent = token.stack[-2]
    return false unless parent && %w[jbo gloss].include?(parent[:name])
    return false unless grandparent && grandparent[:name] == 'interlinear-gloss-itemized'

    inner = tokens[(open_idx + 1)...token.match_idx].select { |t| t.type == :text }.map(&:raw).join
    !inner.strip.empty?
  end

  def self.title_has_visible_text?(tokens, open_idx, close_idx)
    i = open_idx + 1
    while i < close_idx
      t = tokens[i]
      if t.type == :open && TITLE_INVISIBLE_ELEMENTS.include?(t.name) && t.match_idx
        i = t.match_idx + 1
        next
      elsif t.type == :self_close && TITLE_INVISIBLE_ELEMENTS.include?(t.name)
        i += 1
        next
      elsif t.type == :text && !t.raw.strip.empty?
        return true
      elsif %i[open self_close cdata].include?(t.type)
        return true
      end
      i += 1
    end
    false
  end

  def self.wrapper_kind(token, tokens, open_idx)
    case token.name
    when 'quote'
      token.lang != 'jbo' && !excluded?(token.stack, allow_gloss: true) ? :both : nil
    when 'citetitle'
      # DocBook XSL inline.xsl:733 quotes <citetitle> only for pubwork="article".
      token.pubwork_attr == 'article' && token.lang != 'jbo' && !excluded?(token.stack, allow_gloss: true) ? :both : nil
    when 'member'
      parent = token.stack.last
      if parent && parent[:name] == 'simplelist' && parent[:type_attr] == 'inline' && !excluded?(token.stack)
        :inline_member
      end
    when 'elidable'
      bracketed_elidable?(token, tokens, open_idx) ? :both : nil
    when *INDEX_FIELD_ELEMENTS
      parent = token.stack.last
      parent && parent[:name] == 'indexterm' ? :both : nil
    when 'title'
      if !excluded?(token.stack) && title_has_visible_text?(tokens, open_idx, token.match_idx)
        :title
      end
    end
  end

  def self.descend_blocked?(token, tokens, idx)
    return true if wrapper_kind(token, tokens, idx)
    return true if LOJBAN_ELEMENTS.include?(token.name)
    return true if VERBATIM_ELEMENTS.include?(token.name)
    return true if MATH_ELEMENTS.include?(token.name)
    return true if token.lang == 'jbo'

    false
  end

  def self.tokenize(raw, path:)
    scanner = StringScanner.new(raw)
    tokens = []
    stack = []
    open_indices = []
    line = 1

    until scanner.eos?
      if (text = scanner.scan(/<\?.*?\?>/m))
        tokens << Token.new(type: :pi, raw: text, fixed: text.dup, line: line)
        line += text.count("\n")
      elsif (text = scanner.scan(/<!--.*?-->/m))
        tokens << Token.new(type: :comment, raw: text, fixed: text.dup, line: line)
        line += text.count("\n")
      elsif (text = scanner.scan(/<!\[CDATA\[.*?\]\]>/m))
        tokens << Token.new(type: :cdata, raw: text, fixed: text.dup, line: line)
        line += text.count("\n")
      elsif (text = scanner.scan(/<!DOCTYPE\s+[^>\[]+(?:\[.*?\])?\s*>/m))
        tokens << Token.new(type: :doctype, raw: text, fixed: text.dup, line: line)
        line += text.count("\n")
      elsif (text = scanner.scan(/<\/([A-Za-z_][\w:.-]*)\s*>/))
        local = scanner[1].sub(/\A.*:/, '')
        open_idx = nil
        if stack.last && stack.last[:name] == local
          stack.pop
          open_idx = open_indices.pop
        end
        idx = tokens.size
        tok = Token.new(type: :close, raw: text, fixed: text.dup, line: line, name: local, match_idx: open_idx)
        tokens << tok
        tokens[open_idx].match_idx = idx if open_idx
        line += text.count("\n")
      elsif (text = scanner.scan(/<([A-Za-z_][\w:.-]*)((?:"[^"]*"|'[^']*'|[^>"'\/])*)(\/?)>/m))
        local = scanner[1].sub(/\A.*:/, '')
        attrs = scanner[2]
        self_closing = (scanner[3] == '/')
        lang = extract_attr(attrs, 'xml:lang', 'lang')
        type_attr = (local == 'simplelist') ? extract_attr(attrs, 'type') : nil
        pubwork_attr = (local == 'citetitle') ? extract_attr(attrs, 'pubwork') : nil
        elidable_attr = (local == 'elidable') ? extract_attr(attrs, 'elidable') : nil
        if self_closing
          tokens << Token.new(type: :self_close, raw: text, fixed: text.dup, line: line, name: local, lang: lang)
        else
          idx = tokens.size
          tok = Token.new(
            type: :open, raw: text, fixed: text.dup, line: line,
            name: local, lang: lang, type_attr: type_attr,
            pubwork_attr: pubwork_attr, elidable_attr: elidable_attr,
            stack: stack.dup
          )
          tokens << tok
          stack.push(name: local, lang: lang, type_attr: type_attr, open_idx: idx)
          open_indices.push(idx)
        end
        line += text.count("\n")
      elsif (text = scanner.scan(/[^<]+/))
        tokens << Token.new(type: :text, raw: text, fixed: text.dup, line: line, stack: stack.dup)
        line += text.count("\n")
      else
        abort "#{path}:#{line}: unexpected XML character near #{scanner.peek(20).inspect}"
      end
    end

    tokens
  end

  def self.prev_significant(tokens, idx)
    i = idx - 1
    i -= 1 while i >= 0 && %i[comment pi].include?(tokens[i].type)
    i >= 0 ? tokens[i] : nil
  end

  def self.next_significant(tokens, idx)
    i = idx + 1
    i += 1 while i < tokens.size && %i[comment pi].include?(tokens[i].type)
    i < tokens.size ? tokens[i] : nil
  end

  # For an inline <simplelist>/<member>, decide whether its leading and trailing
  # inner edges sit next to a generated comma separator or safe outer boundary
  # (never joining two words when no space separates the list from prose).
  def self.inline_member_edges(tokens, open_idx, close_idx, list_open_idx)
    list_close_idx = tokens[list_open_idx].match_idx

    has_prev_member = false
    i = open_idx - 1
    while i > list_open_idx
      if tokens[i].type == :close && tokens[i].name == 'member'
        has_prev_member = true
        break
      end
      i -= 1
    end

    has_next_member = false
    i = close_idx + 1
    while i < list_close_idx
      if tokens[i].type == :open && tokens[i].name == 'member'
        has_next_member = true
        break
      end
      i += 1
    end

    check_start =
      if has_prev_member
        true
      else
        before_list = prev_significant(tokens, list_open_idx)
        before_list.nil? ||
          before_list.type == :open ||
          (before_list.type == :text && (before_list.fixed =~ /\s\z/ || before_list.fixed =~ OPEN_PUNCT_CHAR_RE))
      end

    check_end =
      if has_next_member
        true
      else
        after_list = next_significant(tokens, list_close_idx)
        after_list.nil? ||
          after_list.type == :close ||
          (after_list.type == :text && (after_list.fixed =~ /\A\s/ || after_list.fixed =~ CLOSE_PUNCT_CHAR_RE))
      end

    [check_start, check_end]
  end

  def self.scan(raw, path: '<input>', fix: false)
    ChapterLint.parse_string(raw)

    tokens = tokenize(raw, path: path)
    violations = []

    # Pass 1: Whitespace between inline element boundaries and adjacent punctuation.
    tokens.each_with_index do |tok, idx|
      next unless tok.type == :text
      next if excluded?(tok.stack)

      parent_name = tok.stack.last ? tok.stack.last[:name] : '(root)'
      prev_tok = prev_significant(tokens, idx)
      if prev_tok && %i[close self_close].include?(prev_tok.type) && (match = CLOSE_PUNCTUATION_RE.match(tok.fixed))
        ws = match[1]
        punct = match[2]
        rest = match[3]
        ellipsis = (punct == '.' && rest.start_with?('.'))
        lojban_dot = (punct == '.' && rest.match?(/\A[A-Za-z]/))
        unless ellipsis || lojban_dot
          violations << Violation.new(
            path: path,
            line: tok.line + ws.count("\n"),
            side: :before,
            elem: prev_tok.name,
            parent: parent_name,
            punct: punct,
            newline: ws.include?("\n")
          )
          tok.fixed = punct + rest if fix
        end
      end

      # Line break + indentation before closing punctuation anywhere inside a
      # prose text node (for example "<xref/>)\n      :").
      fixed_parts = []
      pos = 0
      text_buf = tok.fixed
      while (m = INLINE_NL_CLOSE_RE.match(text_buf, pos))
        ws = m[1]
        punct = m[2]
        after = text_buf[m.end(0)..]
        ellipsis = (punct == '.' && after.start_with?('.'))
        lojban_dot = (punct == '.' && after.match?(/\A[A-Za-z]/))
        if ellipsis || lojban_dot
          fixed_parts << text_buf[pos...m.end(0)] if fix
        else
          punct_line = tok.line + text_buf[0...m.begin(1)].count("\n") + ws.count("\n")
          violations << Violation.new(
            path: path,
            line: punct_line,
            side: :inline_before,
            elem: nil,
            parent: parent_name,
            punct: punct,
            newline: true
          )
          if fix
            fixed_parts << text_buf[pos...m.begin(1)]
            fixed_parts << punct
          end
        end
        pos = m.end(0)
      end
      if fix && !fixed_parts.empty?
        fixed_parts << text_buf[pos..]
        tok.fixed = fixed_parts.join
      end

      next_tok = next_significant(tokens, idx)
      if next_tok && %i[open self_close].include?(next_tok.type) && (open_match = OPEN_PUNCTUATION_RE.match(tok.fixed))
        prefix = open_match[1]
        punct = open_match[2]
        ws = open_match[3]
        open_line = tok.line + tok.raw.byteslice(0, tok.raw.bytesize - ws.bytesize).count("\n")
        violations << Violation.new(
          path: path,
          line: open_line,
          side: :after,
          elem: next_tok.name,
          parent: parent_name,
          punct: punct,
          newline: ws.include?("\n")
        )
        tok.fixed = prefix + punct if fix
      end
    end

    # Pass 2: Leading/trailing whitespace inside elements where the renderer
    # supplies surrounding or separating punctuation (<quote>, <citetitle
    # pubwork="article">, inline <simplelist>/<member>, bracketed <elidable>,
    # <indexterm> fields, and non-empty <title>).
    tokens.each_with_index do |open_tok, open_idx|
      next unless open_tok.type == :open && open_tok.match_idx

      kind = wrapper_kind(open_tok, tokens, open_idx)
      next unless kind

      close_idx = open_tok.match_idx
      parent_name = open_tok.stack.last ? open_tok.stack.last[:name] : '(root)'
      check_start, check_end =
        if kind == :inline_member
          inline_member_edges(tokens, open_idx, close_idx, open_tok.stack.last[:open_idx])
        else
          [true, true]
        end

      # Leading inner edge
      if check_start
        i = open_idx + 1
        while i < close_idx
          t = tokens[i]
          case t.type
          when :comment, :pi
            i += 1
          when :self_close
            if kind == :title && TITLE_INVISIBLE_ELEMENTS.include?(t.name)
              i += 1
            else
              break
            end
          when :open
            if kind == :title && TITLE_INVISIBLE_ELEMENTS.include?(t.name) && t.match_idx
              i = t.match_idx + 1
            elsif descend_blocked?(t, tokens, i)
              break
            else
              i += 1
            end
          when :text
            if (m = LEADING_WS_RE.match(t.fixed))
              ws = m[1]
              rest = m[2]
              violations << Violation.new(
                path: path,
                line: t.line,
                side: :inner_start,
                elem: open_tok.name,
                parent: parent_name,
                punct: nil,
                newline: ws.include?("\n")
              )
              t.fixed = rest if fix
              if kind == :title && rest.empty?
                i += 1
                next
              end
            end
            break
          else
            break
          end
        end
      end

      # Trailing inner edge
      if check_end
        i = close_idx - 1
        while i > open_idx
          t = tokens[i]
          case t.type
          when :comment, :pi
            i -= 1
          when :self_close
            if kind == :title && TITLE_INVISIBLE_ELEMENTS.include?(t.name)
              i -= 1
            else
              break
            end
          when :close
            child_open = t.match_idx ? tokens[t.match_idx] : nil
            break unless child_open
            if kind == :title && TITLE_INVISIBLE_ELEMENTS.include?(child_open.name)
              i = t.match_idx - 1
            elsif descend_blocked?(child_open, tokens, t.match_idx)
              break
            else
              i -= 1
            end
          when :text
            if (m = TRAILING_WS_RE.match(t.fixed))
              prefix = m[1]
              ws = m[2]
              trail_line = t.line + t.raw.byteslice(0, t.raw.bytesize - ws.bytesize).count("\n")
              violations << Violation.new(
                path: path,
                line: trail_line,
                side: :inner_end,
                elem: open_tok.name,
                parent: parent_name,
                punct: nil,
                newline: ws.include?("\n")
              )
              t.fixed = prefix if fix
              if kind == :title && prefix.empty?
                i -= 1
                next
              end
            end
            break
          else
            break
          end
        end
      end
    end

    violations.sort_by! { |v| [v.line, v.side.to_s] }
    output = fix ? tokens.map(&:fixed).join : nil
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
