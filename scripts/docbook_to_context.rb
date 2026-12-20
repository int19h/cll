#!/usr/bin/env ruby
# Render the normalized DocBook vocabulary produced by xml_preprocess.rb.
require 'nokogiri'
require 'digest'
require 'json'
require_relative 'status_labels'

class ContextBook
  ESCAPES = {
    '\\' => '\\letterbackslash{}', '{' => '\\letterleftbrace{}',
    '}' => '\\letterrightbrace{}', '%' => '\\letterpercent{}',
    '#' => '\\letterhash{}', '$' => '\\letterdollar{}',
    '&' => '\\letterampersand{}', '_' => '\\letterunderscore{}',
    '^' => '\\letterhat{}', '~' => '\\lettertilde{}', '|' => '\\letterbar{}'
  }.freeze
  TRANSPARENT = %w[book info author personname firstname othername surname othercredit orgname
                   releaseinfo subtitle title caption term glossdef primary secondary tertiary
                   mathphrase inlineequation informalequation colgroup tbody thead imageobject].freeze
  attr_reader :report

  def initialize(document)
    @document = document
    @document.remove_namespaces!
    @languages = @document.xpath('//@lang').map(&:value).uniq.sort
    invalid = @languages.find { |lang| !lang.match?(/\A[a-z]+(?:-[a-zA-Z0-9]+)*\z/) }
    raise "Invalid language tag: #{invalid}" if invalid
    @ids = {}
    @labels = {}
    @numbers = {}
    @urls = {}
    @report = { 'elements' => Hash.new(0), 'missing_references' => [], 'images' => [], 'math' => 0 }
    document.xpath('//*').each do |node|
      @report['elements'][node.name] += 1
      id = node['id']
      next unless id
      raise "Duplicate ID: #{id}" if @ids.key?(id)
      @ids[id] = node
    end
    number_components
    @emitted = Hash.new { |store, register| store[register] = {} }
    @pending_sees = []
    @ids.each do |id, node|
      owner = node
      owner = owner.parent while owner.element? && !@labels.key?(owner.path) && owner.parent&.element?
      # A target's own xreflabel wins over its containing section's number.
      @labels[id] = node['xreflabel'] || @labels[owner.path] || plain(node)
    end
  end

  def self.escape(text)
    text.gsub(Regexp.union(ESCAPES.keys)) { |character| ESCAPES.fetch(character) }
  end

  def esc(text)
    self.class.escape(text.to_s)
  end

  def plain(node)
    return '' unless node
    node.xpath('.//text()[not(ancestor::indexterm)]').map(&:text).join.gsub(/\s+/, ' ').strip
  end

  def key(id)
    "cll-#{Digest::SHA256.hexdigest(id)[0, 24]}"
  end

  def term_key(term)
    # ConTeXt strips apostrophes before sorting. An escaped sentinel keeps
    # them distinct and before letters with the register's Unicode sorter.
    # Keep an initial quote raw so a lone apostrophe retains its group heading.
    value = term.text.gsub(/\s+/, ' ').strip.downcase.tr('’', "'").gsub('!', '!!').gsub(/(?<!\A)'/, '!a')
    esc(value).gsub('+', '\\char43{}')
  end

  def normalize_entry(text)
    text.gsub(/\s+/, ' ').strip
  end

  def plain_inline(node)
    return '' unless node
    node.xpath('.//text()').map(&:text).join.gsub(/\s+/, ' ').strip
  end

  # A see or seealso target counts as resolved only when the renderer
  # emits its headword: ConTeXt drops anything else as an invalid
  # crosslink. The check therefore runs against the index entries the
  # converter actually writes, collected here as they are emitted, and
  # validated after the document is rendered (targets may precede the
  # entries they point at).
  def record_emitted_entry(register, terms, keys)
    (1..terms.length).each do |depth|
      @emitted[register][normalize_entry(terms[0, depth].join('+'))] = true
      @emitted[register][normalize_entry(keys[0, depth].join('+'))] = true
    end
  end

  def validate_see_targets
    @pending_sees.each do |see|
      next if @emitted[see[:register]].key?(see[:text])
      raise "Index see target #{see[:text].inspect} matches no #{see[:type]} headword (entry #{see[:entry].inspect})"
    end
  end

  def appendix_letter(number)
    raise ArgumentError, "Appendix number must be positive: #{number.inspect}" unless number.is_a?(Integer) && number >= 1
    letters = +''
    n = number
    while n > 0
      n, rem = (n - 1).divmod(26)
      letters.prepend((65 + rem).chr)
    end
    letters
  end

  def number_components
    chapter_number = 0
    appendix_number = 0
    @document.root.element_children.each do |component|
      next unless %w[chapter article appendix].include?(component.name)
      chapter_number += 1 if component.name == 'chapter'
      appendix_number += 1 if component.name == 'appendix'
      number = case component.name
               when 'chapter' then chapter_number.to_s
               when 'appendix' then appendix_letter(appendix_number)
               end
      @numbers[component.path] = number
      @labels[component.path] = case component.name
                                when 'chapter' then "Chapter #{number}"
                                when 'appendix' then "Appendix #{number}"
                                else plain(component.at_xpath('./title'))
                                end
      sections(component, number)
      %w[example table].each do |kind|
        component.xpath(".//#{kind}").each_with_index do |node, index|
          n = [number, index + 1].compact.join('.')
          @numbers[node.path] = n
          @labels[node.path] = "#{kind.capitalize} #{n}"
        end
      end
    end
  end

  def sections(parent, prefix)
    parent.xpath('./section').each_with_index do |section, index|
      number = [prefix, index + 1].compact.join('.')
      @numbers[section.path] = number
      @labels[section.path] = "Section #{number}"
      sections(section, number)
    end
  end

  def anchor(node)
    id = node['id']
    id ? "\\reference[#{key(id)}]{#{esc(@labels[id])}}" : ''
  end

  def children(node, except: [], trim_leading: false, scope_language: true)
    leading = trim_leading
    text = node.children.reject { |child| child.element? && except.include?(child.name) }.map do |child|
      part = render(child)
      if leading
        part = part.lstrip if child.text?
        invisible = child.element? && %w[indexterm anchor].include?(child.name)
        leading = false unless part.empty? || invisible
      end
      part
    end.join
    scope_language ? in_language(node, text) : text
  end

  def in_language(node, text)
    language = node['lang']
    return text if !language || text.empty?
    "{\\language[#{language}]#{text}}"
  end

  def title(node)
    child = node.at_xpath('./title|./caption')
    child ? children(child) : ''
  end

  def reference(node, explicit = nil)
    id = node['linkend']
    label = explicit || esc(@labels[id] || id)
    unless @ids.key?(id)
      @report['missing_references'] << id unless @report['missing_references'].include?(id)
      return label
    end
    result = "\\goto{#{label}}[#{key(id)}]"
    result += " (p.~\\at[#{key(id)}])" if node.name == 'xref'
    result
  end

  def has_role?(node, *tokens)
    return false unless node&.element?
    roles = node['role'].to_s.split
    tokens.any? { |token| roles.include?(token) }
  end

  def styled(node, text)
    roles = node['role'].to_s.split
    language = node['lang']
    lojban_form = language == 'jbo' &&
      (node.name == 'foreignphrase' || (node.name == 'phrase' && roles.include?('rafsi')))
    if roles.include?('zbalermorna')
      text = "{\\CLLcrisa #{text}}"
    elsif lojban_form || (roles & %w[jbo jbophrase pronunciation-jbo compound-cmavo-jbo]).any?
      text = "{\\it #{text}}"
    end
    text = "{\\bf #{text}}" if (roles & %w[gloss selbri]).any?
    text = "{\\tt #{text}}" if roles.include?('X-SAMPA')
    text = "{\\CLLkorean #{text}}" if language == 'ko'
    text = "{\\CLLchinese #{text}}" if language == 'zh'
    if roles.include?('status-mark')
      mark = StatusLabels.describe(node['condition'], inline: true)
      if mark
        # The space is explicit: TeX would swallow one after \sc as the
        # control word's delimiter.
        short = "{\\high{ {\\sc#{esc(mark.inline_short.strip)}}#{esc(mark.glyph)}}}"
      else
        short = "{\\high{ #{esc(StatusLabels::BARE_MARK_GLYPH)}}}"
      end
      text = "\\underdots{#{text}}#{short}"
    end
    text
  end

  def heading(node)
    kind = node.name == 'section' ? 'section' : 'chapter'
    if kind == 'section'
      depth = node.ancestors.count { |ancestor| ancestor.name == 'section' }
      kind = 'sub' * depth + 'section'
    end
    number = @numbers[node.path]
    component = { 'chapter' => 'Chapter', 'appendix' => 'Appendix' }[node.name]
    text = title(node)
    text = "#{component}~#{number}\\crlf #{text}" if component
    text = "#{number}\\quad #{text}" if node.name == 'section'
    # Title anchors belong on the heading's page, not in a moving title argument.
    clean_title = node.at_xpath('./title')&.dup
    if clean_title
      clean_title.xpath('.//anchor|.//indexterm').remove
      text = children(clean_title)
      text = "#{component}~#{number}\\crlf #{text}" if component
      text = "#{number}\\quad #{text}" if node.name == 'section'
    end
    refs = [node['id'], *node.xpath('./title//anchor').map { |item| item['id'] }].compact.map { |id| key(id) }
    marks = node.xpath('./title//indexterm').map { |item| render(item) }.join
    "\n\\start#{kind}[title={#{text}},reference={#{refs.join(',')}},number=no]\n#{marks}\n" +
      children(node, except: ['title']) + "\n\\stop#{kind}\n"
  end

  def indexterm(node)
    register = { 'general' => 'CLLgeneral', 'lojban-word' => 'CLLlojban' }[node['type']]
    return '' unless register
    levels = node.xpath('./primary|./secondary|./tertiary')
    terms = levels.map do |term|
      # A literal plus must not become a register hierarchy separator.
      children(term).strip.gsub('+', '\\char43{}')
    end
    keys = levels.map { |term| term_key(term) }
    base = "\\#{register}[{#{keys.join('+')}}]{#{terms.join('+')}}"
    record_emitted_entry(register, terms, keys)
    record_emitted_entry(register, levels.map { |term| esc(plain_inline(term)).gsub('+', '\\char43{}') }, keys)
    # DocBook see/seealso cross-references become the register's own see
    # entries (for example \seeCLLgeneral). A see entry points at another
    # headword instead of carrying page references; seealso points as well
    # but keeps its own page entry, and the layout prints it as "see also"
    # (flagged here with the CLLseealso processor, which leaves the target
    # text itself untouched so the register still links the same headword).
    # The target must match an emitted headword of its register exactly:
    # ConTeXt drops a miss silently ("invalid crosslink ... ignored"), so
    # validate_see_targets fails after rendering instead, where the message
    # names the entry. Formatting inside the target cannot survive that
    # lookup, so match and emit its plain text, escaped the same way as
    # the stored headwords.
    sees = node.xpath('./see|./seealso').map do |target|
      text = normalize_entry(esc(plain_inline(target)).gsub('+', '\\char43{}'))
      @pending_sees << { register: register, type: node['type'], text: text, entry: terms.join('+') }
      entry = terms.join('+')
      entry = "CLLseealso->#{entry}" if target.name == 'seealso'
      "\\see#{register}[{#{keys.join('+')}}]{#{entry}}{#{text}}"
    end.join
    return sees if node.at_xpath('./see')
    sees + base
  end

  def math(node)
    return esc(node.text.gsub(/\s+/, ' ')) if node.text?
    return '' unless node.element?
    parts = node.element_children
    case node.name
    when 'math', 'mrow' then node.children.map { |child| math(child) }.join
    when 'mn' then esc(node.text.strip).gsub(',', '{,}')
    when 'mi'
      value = node.text.strip
      value.length > 1 && value.match?(/\A[A-Za-z]+\z/) ? "\\mathupright{#{esc(value)}}" : esc(value)
    when 'mtext'
      "\\mathtext{#{esc(node.text.tr("\u00A0", ' '))}}"
    when 'mo'
      value = node.text.strip
      return '' if value.match?(/\A[\u2061-\u2064]\z/)
      if (connective = value.match(/\A([,;:]?)\s*(iff|then)\z/i))
        punctuation, word = connective.captures
        # These words connect formulas. Keep punctuation on the preceding formula,
        # and use explicit math spacing because ordinary TeX spaces disappear.
        before = punctuation.empty? ? (node.previous_element ? '\\quad ' : '') : "#{esc(punctuation)}\\quad "
        return "#{before}\\mathupright{#{esc(word)}}\\quad "
      end
      return '{:}' if value == ':' && node['lspace'] == '0'
      return '\\mathbin{?}' if value == '?' && node['form'] == 'infix'
      return "\\mathbin{\\mathtext{#{esc(value)}}}" if value == '^'
      return '\\mathbin{\\mathupright{x}}' if value == 'x'
      return "\\mathtext{#{esc(value)}}" if value.match?(/[A-Za-z]/)
      esc(value)
    when 'mfrac'
      raise 'mfrac needs two operands' unless parts.length == 2
      "\\frac{#{math(parts[0])}}{#{math(parts[1])}}"
    when 'msup'
      raise 'msup needs two operands' unless parts.length == 2
      "{#{math(parts[0])}}^{#{math(parts[1])}}"
    when 'msub'
      raise 'msub needs two operands' unless parts.length == 2
      "{#{math(parts[0])}}_{#{math(parts[1])}}"
    when 'msubsup'
      raise 'msubsup needs three operands' unless parts.length == 3
      "{#{math(parts[0])}}_{#{math(parts[1])}}^{#{math(parts[2])}}"
    when 'msqrt' then "\\sqrt{#{parts.map { |part| math(part) }.join}}"
    else raise "Unsupported MathML element: #{node.name}"
    end
  end

  def table(node, layout_node: node)
    nested = layout_node.ancestors.any? { |ancestor| %w[table informaltable].include?(ancestor.name) }
    table_command = nested ? 'TABLEnested' : 'TABLE'
    rows = node.xpath('./tr|./thead/tr|./tbody/tr')
    cols = rows.map { |row| row.element_children.sum { |cell| [cell['colspan'].to_i, 1].max } }.max || 1
    border = !node['class'].to_s.split.include?('noborder')
    margin = !nested && layout_node.ancestors.any? { |ancestor| ancestor.name == 'example' } ? '2em' : '0pt'
    output = "\n\\begingroup\n\\setupTABLE[frame=off,offset=0pt,loffset=0.4em,roffset=0.4em,align={flushleft,verytolerant},split=yes,textwidth=local,maxwidth={\\dimexpr(\\availablehsize-#{margin})/#{cols}\\relax},leftmargindistance=#{margin}]\n"
    output += "\\setupTABLE[c][each][rightframe=dash,dashstep=.5bp,rulethickness=0.35bp,framecolor=CLLrule]\n" if border
    output += "\\setupTABLE[c][#{cols}][rightframe=off]\n"
    if node.name == 'table'
      output += "\\blank[small]\\noindentation{\\bf Table~#{@numbers[node.path]} #{title(node)}}\\par\\nobreak\n"
    end
    output += "\\b#{table_command}[split=#{nested ? 'no' : 'yes'}]\n"
    rows.each do |row|
      output += "\\bTR\n"
      position = 0
      row.element_children.each do |cell|
        span = cell['colspan'] == '0' ? cols - position : [cell['colspan'].to_i, 1].max
        raise 'Invalid table span' if span < 1 || position + span > cols
        options = ["nc=#{span}", "nr=#{[cell['rowspan'].to_i, 1].max}"]
        options << 'rightframe=off' if position + span == cols
        content = in_language(row, children(cell))
        row_classes = row['class'].to_s.split
        content = "{\\it #{content}}" if row_classes.include?('jbo')
        content = "{\\bf #{content}}" if row_classes.include?('gloss') || cell.name == 'th' || row.parent.name == 'thead'
        output += "\\bTD[#{options.join(',')}] #{anchor(cell)}#{content} \\eTD\n"
        position += span
      end
      output += "\\eTR\n"
    end
    output += "\\e#{table_command}\n\\endgroup\n\\blank[small]\n"
    nested ? "{#{output}}" : output
  end

  def simplelist(node)
    members = node.xpath('./member')
    return members.map { |item| children(item) }.join(', ') if node['type'] == 'inline'
    columns = Integer(node['columns'] || '1')
    raise 'A simplelist needs positive columns' unless columns.positive?
    count = (members.length.to_f / columns).ceil
    grid = Nokogiri::XML::Node.new('informaltable', @document)
    grid['class'] = 'noborder'
    count.times do |row_number|
      row = Nokogiri::XML::Node.new('tr', @document)
      columns.times do |column|
        index = node['type'] == 'horiz' ? row_number * columns + column : column * count + row_number
        cell = Nokogiri::XML::Node.new('td', @document)
        if (member = members[index])
          cell['lang'] = member['lang'] if member['lang']
          member.children.each { |child| cell.add_child(child.dup) }
        end
        row.add_child(cell)
      end
      grid.add_child(row)
    end
    table(grid, layout_node: node)
  end

  def render(node)
    return esc(node.text.gsub(/\s+/, ' ')) if node.text?
    return '' unless node.element?
    return '' if node['role'].to_s.split.include?('display-none')
    content = case node.name
    when 'chapter', 'article', 'appendix', 'section' then return heading(node)
    when 'anchor' then ''
    when 'indexterm' then indexterm(node)
    when 'para'
      in_list = node.ancestors.any? { |ancestor| ancestor.name == 'listitem' }
      roles = node['role'].to_s.split
      body = styled(node, children(node, trim_leading: in_list || roles.include?('status-note')))
      if roles.include?('status-note')
        note = StatusLabels.describe(node['condition'])
        if note
          head = "{\\sc #{esc(note.label_text)}}"
          head += "\\crlf {\\tfx #{esc(note.also_line)}}" unless note.also_line.empty?
        else
          head = ''
        end
        glyph = esc(note ? note.glyph : StatusLabels::BARE_GLYPH)
        margin = "{\\hbox to 0pt{\\hss #{glyph}\\hskip1em}}"
        gap = head.empty? ? ' ' : "\\crlf "
        # \dontleavehmode starts the paragraph, so the box rides on the
        # label's line instead of forming a line of its own.
        "\n\\startCLLstatus \\dontleavehmode#{margin}#{head}#{gap}#{body}\\stopCLLstatus\n"
      elsif node.ancestors.any? { |ancestor| %w[td th].include?(ancestor.name) }
        "#{body}\\par\n"
      else
        prefix = roles.include?('noindent') ? '\\noindentation ' : ''
        "\n#{prefix}#{body}\\par\n"
      end
    when 'example'
      # testpage keeps short examples together, while long ones remain breakable.
      "\n\\blank[small]\\testpage[5]\\startnarrower[left]\n" +
        "\\noindentation#{anchor(node)}{\\bf Example~#{@numbers[node.path]} #{title(node)}}\\par\\nobreak\n" +
        children(node, except: ['title']) + "\n\\stopnarrower\\blank[small]\n"
    when 'table', 'informaltable' then table(node)
    when 'quote' then "“#{children(node)}”"
    when 'emphasis' then "{\\#{has_role?(node, 'bold') ? 'bf' : 'it'} #{children(node)}}"
    when 'foreignphrase', 'phrase'
      # Keep font switches next to their text so TeX consumes leading
      # whitespace in the same way with or without a language tag.
      text = in_language(node, styled(node, children(node, scope_language: false)))
      has_role?(node, 'math-keep') ? "\\dontleavehmode\\hbox{#{text}}" : text
    when 'place' then "\\dontleavehmode\\hbox{x\\low{#{node.text[1..]}}}"
    when 'subscript' then "\\low{#{children(node)}}"
    when 'superscript' then "\\high{#{children(node)}}"
    when 'xref' then reference(node)
    when 'glossterm'
      node['linkend'] ? reference(node, children(node)) : children(node)
    when 'link'
      if node['linkend']
        reference(node, children(node))
      else
        url = node['href']
        raise 'Link without href or linkend' unless url
        name = key(url)
        @urls[name] = url
        "\\goto{#{children(node)}}[url(#{name})]"
      end
    when 'math'
      @report['math'] += 1
      "\\mathematics{#{math(node)}}"
    when 'itemizedlist', 'orderedlist'
      bulleted = has_role?(node, 'bullets')
      option = node.name == 'orderedlist' ? 'n' : (bulleted ? '1' : 'none')
      layout = if node.name == 'orderedlist'
                 'CLLordered'
               else
                 bulleted ? 'CLLbulleted' : 'CLLunmarked'
               end
      "\n\\start#{layout}[#{option},packed]\n#{children(node)}\n\\stop#{layout}\n"
    when 'listitem' then "\\startitem #{children(node).strip}\\stopitem\n"
    when 'simplelist' then simplelist(node)
    when 'member' then children(node)
    when 'variablelist' then children(node)
    when 'varlistentry'
      terms = node.xpath('./term').map { |term| children(term) }.join(', ')
      body = node.xpath('./listitem').map { |item| children(item) }.join
      "\n\\noindentation{\\bf #{terms}}\\par\\startnarrower[left]#{body}\\stopnarrower\n"
    when 'blockquote' then "\n\\startnarrower[left]#{children(node)}\\stopnarrower\n"
    when 'bridgehead'
      # Anchors cannot stay in the title argument: ConTeXt processes it
      # more than once, and cross-references to them lose their page
      # numbers. Pass them through the heading's reference field instead,
      # as chapter and section titles already do. Index entries leave the
      # title for the same reason; any other id loses its anchor rather
      # than emitting a broken \reference inside the title.
      refs = [node['id'], *node.xpath('.//*[@id]').map { |item| item['id'] }].compact.map { |id| key(id) }
      clean = node.dup
      clean.xpath('.//anchor|.//indexterm').remove
      clean.xpath('.//*[@id]').each { |item| item.remove_attribute('id') }
      marks = node.xpath('.//indexterm').map { |item| render(item) }.join
      ref = refs.empty? ? '' : ",reference={#{refs.join(',')}}"
      tail = marks.empty? ? "\n" : "\n#{marks}\n"
      "\n\\subsubject[title={#{children(clean)}}#{ref}]#{tail}"
    when 'glossary'
      "\n\\startchapter[title={#{title(node)}},number=no]\n" +
        node.xpath('./para').map { |item| render(item) }.join +
        "\n\\startcolumns[n=2,balance=yes]\\switchtobodyfont[8.1bp]\\setupinterlinespace[line=9.72bp]\\setupwhitespace[none]\\setupindenting[no]\\setupalign[normal,verytolerant,extremestretch]\\setbreakpoints[compound]\n" +
        children(node, except: %w[title para]) + "\n\\stopcolumns\\stopchapter\n"
    when 'glossdiv'
      "\n\\blank[small]\\testpage[4]\\noindentation{\\bf #{title(node)}}\\par\\nobreak\n#{children(node, except: ['title'])}"
    when 'glossentry'
      "\n\\noindentation#{anchor(node)}{\\bf #{children(node.at_xpath('./glossterm'))}}\\par\\nobreak\n" +
        children(node, except: ['glossterm'])
    when 'glossdef'
      "\\startnarrower[left]#{children(node)}\\stopnarrower\n"
    when 'index'
      register = { 'general' => 'CLLgeneral', 'lojban-word' => 'CLLlojban' }.fetch(node['type'])
      "\n\\startchapter[title={#{title(node)}},number=no]\n\\begingroup\\switchtobodyfont[8.1bp]\\setupinterlinespace[line=9.72bp]\\placeregister[#{register}][n=2,balance=yes]\\endgroup\\stopchapter\n"
    when 'mediaobject', 'inlinemediaobject'
      image = node.at_xpath('.//imagedata')
      raise 'Media object without an image' unless image
      path = image['fileref']
      raise "Unsafe image path: #{path}" unless path&.match?(%r{\Aassets/media/[A-Za-z0-9_. /-]+\z}) && !path.split('/').include?('..')
      @report['images'] << path unless @report['images'].include?(path)
      path += '.png' if File.extname(path).downcase == '.gif'
      "\n\\par\\midaligned{#{anchor(node)}\\externalfigure[#{path}][maxwidth=.9\\textwidth,maxheight=150bp]}\\par\n"
    when 'guibutton', 'textobject' then ''
    when 'literallayout'
      "\n\\startlines\n#{node.text.lines.map { |line| esc(line.rstrip) }.join("\n")}\n\\stoplines\n"
    when 'filename' then "{\\tt #{children(node)}}"
    when 'citetitle' then "{\\it #{children(node)}}"
    else
      raise "Unsupported DocBook element #{node.name} at #{node.path}" unless TRANSPARENT.include?(node.name)
      children(node)
    end
    (%w[example glossentry mediaobject inlinemediaobject bridgehead].include?(node.name) ? '' : anchor(node)) + content
  end

  def to_tex
    info = @document.root.at_xpath('./info')
    book_title = plain(info&.at_xpath('./title'))
    body = children(@document.root, except: ['info'])
    credit = info ? info.xpath('./othercredit[not(orgname[contains(concat(" ", normalize-space(@role), " "), " publication-notice ")])]').map { |node| "#{esc(plain(node))}\\par" }.join("\n") : ''
    notice = info&.at_xpath('./othercredit/orgname[contains(concat(" ", normalize-space(@role), " "), " publication-notice ")]')
    notice_text = notice ? notice.children.map do |child|
      has_role?(child, 'publication-disclaimer') ? "\\crlf #{children(child)}" : render(child)
    end.join.strip : ''
    version = plain(info&.at_xpath('./releaseinfo/phrase[contains(concat(" ", normalize-space(@role), " "), " release-version ")]'))
    date = plain(info&.at_xpath('./releaseinfo/phrase[contains(concat(" ", normalize-space(@role), " "), " release-date ")]'))
    author = info ? info.xpath('./author/personname/*').map { |node| plain(node) }.join(' ') : ''
    subtitle = plain(info&.at_xpath('./subtitle'))
    urls = @urls.map { |name, url| "\\useURL[#{name}][{#{esc(url)}}][][]" }.join("\n")
    validate_see_targets
    languages = @languages.map { |lang| "\\CLLinstalllanguage{#{lang}}" }.join("\n")
    <<~TEX
      % Generated by docbook_to_context.rb. Do not edit.
      \\environment cll-layout
      #{languages}
      \\setupinteraction[title={#{esc(book_title)}},author={#{esc(author)}},color=black,contrastcolor=black]
      \\def\\CLLBookTitle{#{esc(book_title)}}
      #{urls}
      \\starttext
      \\begingroup
      \\setupfooter[style={\\switchtobodyfont[8bp]},color=CLLmuted]
      \\setupfootertexts[{#{esc(version)}}][{#{esc(date)}}]
      \\startstandardmakeup[footerstate=start]
      \\vfill
      {\\switchtobodyfont[52bp]\\setupalign[middle]#{esc(book_title)}\\par}
      \\blank[2cm]
      {\\switchtobodyfont[16bp]\\setupalign[middle]#{esc(author)}\\par}
      \\blank[big]
      \\startalignment[middle]
      #{esc(subtitle)}\\par
      #{credit}
      {\\switchtobodyfont[12bp]\\tf #{notice_text}\\par}
      \\stopalignment
      \\vfill
      \\stopstandardmakeup
      \\endgroup
      \\starttitle[title={Contents}]
      \\placecontent[criterium=all]
      \\stoptitle
      #{body}
      \\stoptext
    TEX
  end
end

if $PROGRAM_NAME == __FILE__
  abort 'Usage: docbook_to_context.rb INPUT.xml OUTPUT.tex REPORT.json' unless ARGV.length == 3
  begin
    document = Nokogiri::XML(File.open(ARGV[0])) { |config| config.strict.dtdload.noent.nonet }
    book = ContextBook.new(document)
    output = book.to_tex
    File.write(ARGV[1], output)
    File.write(ARGV[2], JSON.pretty_generate(book.report) + "\n")
    warn "ConTeXt: #{book.report['missing_references'].length} references outside the input" unless book.report['missing_references'].empty?
  rescue StandardError => error
    abort "ConTeXt conversion failed: #{error.message}"
  end
end
