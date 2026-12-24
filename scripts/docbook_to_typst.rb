#!/usr/bin/env ruby
# Convert the shared, preprocessed DocBook tree, without an HTML or XSL stage.
require 'json'
require 'nokogiri'
require 'fileutils'
require 'optparse'
require_relative 'status_labels'

class DocBookTypst
  attr_reader :document, :references, :stats

  def initialize(path, allow_missing: false)
    @allow_missing = allow_missing
    @document = Nokogiri::XML(File.open(path)) { |c| c.strict.dtdload.noent.nonet }
    @document.remove_namespaces!
    @references = {}
    @numbers = {}
    @stats = Hash.new(0)
    @indexes = {}
    @index_types = @document.xpath('/book/index').map { |n| n['type'] }
    @document.xpath('//*[@id]').each do |n|
      raise "Duplicate XML ID: #{n['id']}" if @references.key?(n['id'])
      @references[n['id']] = n
    end
    number_components
    @index_entries = {}
    @document.xpath('//indexterm').each do |n|
      next unless @index_types.include?(n['type'])
      # Hidden paragraphs and controls do not occur in the print output.
      next if n.ancestors.any? { |a| has_role?(a, 'display-none') || a.name == 'guibutton' }
      path = %w[primary secondary tertiary].filter_map { |name| n.at_xpath(name) }
      next if path.empty?
      key = JSON.generate([n['type'], *path.map { |p| plain(p) }])
      @indexes[n.path] = key
      @index_entries[key] ||= {type: n['type'], nodes: path, see: [], seealso: []}
      %w[see seealso].each { |name| @index_entries[key][name.to_sym] |= n.xpath(name).map { |x| plain(x) } }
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
    chapter = 0
    appendix = 0
    @document.root.element_children.each do |component|
      case component.name
      when 'chapter'
        chapter += 1
        @numbers[component.path] = chapter.to_s
      when 'appendix'
        appendix += 1
        @numbers[component.path] = appendix_letter(appendix)
      end
      number_sections(component, @numbers[component.path])
      %w[example table figure].each do |kind|
        component.xpath(".//#{kind}").each_with_index do |node, i|
          @numbers[node.path] = [@numbers[component.path], i + 1].compact.join('.')
        end
      end
    end
  end

  def number_sections(parent, prefix)
    parent.xpath('./section').each_with_index do |section, i|
      @numbers[section.path] = [prefix, i + 1].compact.join('.')
      number_sections(section, @numbers[section.path])
    end
  end

  def q(value)
    # JSON string syntax is also valid Typst string syntax for these characters.
    JSON.generate(value.to_s).gsub("\u2028", '\\u{2028}').gsub("\u2029", '\\u{2029}')
  end

  def plain(node)
    return '' unless node
    copy = node.dup
    copy.xpath('.//indexterm | .//anchor').remove
    copy.text.gsub(/\s+/, ' ').strip
  end

  def children(node, except: [])
    block = %w[book chapter section article appendix example glossary glossdiv glossdef variablelist varlistentry itemizedlist orderedlist listitem mediaobject].include?(node.name)
    body = node.children.reject { |n| (n.element? && except.include?(n.name)) || (block && n.text? && n.text.strip.empty?) }.map { |n| render(n) }.join
    in_language(node, body)
  end

  def in_language(node, body)
    return body if body.empty? || !node['lang']
    # Typst's lang parameter takes an ISO 639 language code.
    "#text(lang: #{q(node['lang'].split('-').first)})[#{body}]"
  end

  def has_role?(node, *tokens)
    return false unless node&.element?
    roles = node['role'].to_s.split
    tokens.any? { |token| roles.include?(token) }
  end

  # Strip leading whitespace (and the gap after leading metadata nodes) so
  # the prose starts flush, as in print where HTML collapses the space.
  def trim_note_leading_edge(node)
    leading = true
    node.children.each do |child|
      break unless leading
      if child.text?
        child.content = child.text.lstrip
        leading = false unless child.text.empty?
      elsif child.element?
        invisible = %w[indexterm anchor].include?(child.name) || has_role?(child, 'display-none') || child.name == 'guibutton'
        leading = false unless invisible
      end
    end
  end

  def anchor(node)
    node['id'] ? "#metadata(none)#label(#{q(node['id'])})" : ''
  end

  def content(text)
    "[#{text}]"
  end

  # XML indentation at a paragraph boundary is not visible in HTML. Keep
  # index and anchor nodes in place while trimming the surrounding text.
  def trim_list_paragraph_edge(node, trailing: false)
    nodes = node.children.to_a
    nodes.reverse! if trailing
    nodes.each do |child|
      if child.text?
        child.content = trailing ? child.text.rstrip : child.text.lstrip
        return true unless child.text.empty?
      elsif child.element?
        next if %w[indexterm anchor guibutton].include?(child.name) || has_role?(child, 'display-none')
        return true if child.children.empty?
        return true if trim_list_paragraph_edge(child, trailing: trailing)
      end
    end
    false
  end

  def styled(node, body)
    roles = node['role'].to_s.split
    lang = node['lang'].to_s
    lojban_form = lang == 'jbo' &&
      (node.name == 'foreignphrase' || (node.name == 'phrase' && roles.include?('rafsi')))
    if roles.include?('zbalermorna')
      body = "#text(font: \"Crisa CLL\", size: 1.1em, weight: \"regular\", style: \"normal\", ligatures: true)[#{body}]"
    elsif lang == 'ko'
      body = "#text(font: \"Noto Serif KR\")[#{body}]"
    elsif lang.start_with?('zh')
      body = "#text(font: \"Noto Serif SC\")[#{body}]"
    elsif lojban_form || (roles & %w[jbo jbophrase pronunciation-jbo compound-cmavo-jbo]).any?
      body = "#emph[#{body}]"
    end
    body = "#strong[#{body}]" if (roles & %w[selbri gloss bold]).any?
    body = "#text(size: 1.2em, weight: \"bold\")[#{body}]" if roles.include?('logical-vowel')
    body = "#text(font: \"DejaVu Sans Mono\")[#{body}]" if (roles & %w[monospace X-SAMPA]).any?
    if roles.include?('status-mark')
      mark = StatusLabels.describe(node['condition'], inline: true)
      if mark
        # Code-mode strings: markup-mode "..." would print as smart quotes.
        short = "#super[#smallcaps(#{q(mark.inline_short.gsub(' ', " ").gsub('-', "‑"))})#text(#{q(mark.glyph)})]"
      else
        short = "#super[#text(#{q(" " + StatusLabels::BARE_MARK_GLYPH)})]"
      end
      body = "#underline(stroke: (paint: gray, dash: \"dotted\"))[#{body}]#{short}"
    end
    body
  end

  def target_text(id)
    node = @references[id]
    unless node
      raise "Unresolved cross-reference: #{id}" unless @allow_missing
      warn "Reference outside this excerpt: #{id}"
      return "#{id} (outside this excerpt)"
    end
    return node['xreflabel'] if node['xreflabel']
    if node.name == 'anchor'
      node = node.ancestors.find { |a| %w[example section chapter article appendix figure table bridgehead].include?(a.name) } || node.parent
    end
    number = @numbers[node.path]
    prefix = {'chapter' => 'Chapter', 'section' => 'Section', 'example' => 'Example', 'table' => 'Table', 'figure' => 'Figure', 'appendix' => 'Appendix'}[node.name]
    return "#{prefix} #{number}" if prefix && number
    plain(node.at_xpath('title') || node)
  end

  KNOWN_MATH_IDENTIFIERS = %w[abc pi sum tan].freeze
  SYMBOL_IDENTIFIERS = {'π' => 'pi', 'φ' => 'phi.alt', '∞' => 'oo', 'ℵ' => 'aleph'}.freeze

  def math(node)
    elements = node.element_children
    case node.name
    when 'math', 'mrow' then elements.map { |e| math(e) }.reject(&:empty?).join(' ')
    when 'mn'
      value = node.text.strip
      if value.match?(/\A[0-9]+(?:\.[0-9]+)?\z/)
        value
      elsif value.match?(/\A(?=[0-9.,]*[0-9])[0-9.,]+\z/)
        "upright(#{q(value)})"
      else
        raise "Unsupported MathML number: #{value.inspect}"
      end
    when 'mi'
      value = node.text.strip
      # Quoted strings retain surrounding spaces in Typst math. Emit native
      # letters and symbols. Reject unsupported identifiers rather than
      # treating them as text or executable Typst syntax.
      if value.match?(/\A[A-Za-z]\z/)
        value
      elsif SYMBOL_IDENTIFIERS.key?(value)
        SYMBOL_IDENTIFIERS.fetch(value)
      elsif KNOWN_MATH_IDENTIFIERS.include?(value)
        "upright(#{q(value)})"
      else
        raise "Unsupported MathML identifier: #{value.inspect}"
      end
    when 'mtext'
      "upright(#{q(node.text)})"
    when 'mo'
      value = node.text.strip
      return '' if value.match?(/\A[\u2061-\u2064]\z/)
      {'−' => '-', '-' => '-', '+' => '+', '=' => '=', '≠' => 'eq.not',
       '±' => 'plus.minus', '×' => 'times', '∗' => 'ast.op', '÷' => 'div'}.fetch(value) do
        # The source uses mo for connecting words too. Keep them upright,
        # with a clause gap after a leading comma and no gap before it.
        if value.start_with?(',') && value[1..].strip.match?(/\A[[:alpha:]]/)
          "\\, quad upright(#{q(value[1..].strip)})"
        elsif value == ':' && node['lspace'] == '0'
          'class("normal", ":")'
        elsif value == '?' && node['form'] == 'infix'
          'class("binary", "?")'
        elsif value.empty?
          ''
        else
          "upright(#{q(value)})"
        end
      end
    when 'mfrac'
      raise 'mfrac requires two children' unless elements.size == 2
      "frac(#{math(elements[0])}, #{math(elements[1])})"
    when 'msub', 'msup', 'msubsup'
      positions = {'msub' => %w[b], 'msup' => %w[t], 'msubsup' => %w[b t]}.fetch(node.name)
      raise "Wrong number of children for #{node.name}" unless elements.size == 1 + positions.size
      base, *scripts = elements
      base = base.name == 'mi' && base.text.strip.empty? ? '' : math(base)
      attachments = positions.zip(scripts).map { |position, script| "#{position}: #{math(script)}" }
      "attach(#{base.empty? ? '#[]' : base}, #{attachments.join(', ')})"
    when 'msqrt' then "sqrt(#{elements.map { |e| math(e) }.join(' ')})"
    else raise "Unsupported MathML element: #{node.name} at line #{node.line}"
    end
  end

  def table(node)
    rows = node.xpath('./tr | ./thead/tr | ./tbody/tr | ./tfoot/tr')
    raise "Unsupported table structure at line #{node.line}" if rows.empty?
    width = rows.map { |r| r.element_children.sum { |c| [c['colspan'].to_i, 1].max } }.max
    cells = []
    rows.each_with_index do |row, y|
      x = 0
      row.element_children.each do |cell|
        span = cell['colspan'] == '0' ? width - x : [cell['colspan'].to_i, 1].max
        raise "Unsupported table rowspan at line #{cell.line}" if cell['rowspan'].to_i > 1
        body = in_language(row, children(cell))
        row_classes = row['class'].to_s.split
        body = "#emph[#{body}]" if row_classes.include?('jbo')
        body = "#strong[#{body}]" if row_classes.include?('gloss') || row.parent.name == 'thead' || cell.name == 'th'
        cells << "table.cell(x: #{x}, y: #{y}, colspan: #{span}, #{content(anchor(cell) + body)})"
        x += span
      end
    end
    caption = node.at_xpath('caption')
    title = caption ? "#block(sticky: true, above: 0pt, below: 3pt)[#strong[#text(#{q("Table #{@numbers[node.path]} ")})#{children(caption)}]]" : ''
    border = node['class'].to_s.split.include?('noborder') ? 'false' : 'true'
    vertical = node['class'].to_s.split.include?('vertsep') ? 'true' : 'false'
    "#{title}#cll-table(#{width}, border: #{border}, rows: #{rows.size}, vertsep: #{vertical}, #{cells.join(",\n")})\n"
  end

  def simplelist(node)
    members = node.xpath('./member')
    return members.map { |m| children(m) }.join('#text(", ")') if node['type'] == 'inline'
    columns = [node['columns'].to_i, 1].max
    rows = (members.size.to_f / columns).ceil
    cells = []
    members.each_with_index do |member, i|
      x, y = node['type'] == 'horiz' ? [i % columns, i / columns] : [i / rows, i % rows]
      cells << "table.cell(x: #{x}, y: #{y})[#{anchor(member)}#{children(member)}]"
    end
    "#cll-table(#{columns}, border: false, #{cells.join(',')})\n"
  end

  def render(node)
    if node.text? || node.type == Nokogiri::XML::Node::ENTITY_REF_NODE
      text = node.text.gsub(/\s+/, ' ')
      return text.empty? ? '' : "#text(#{q(text)})"
    end
    return '' unless node.element?
    return '' if node.name == 'guibutton' || has_role?(node, 'display-none')
    @stats[node.name] += 1
    body = case node.name
    when 'book' then children(node, except: ['info'])
    when 'chapter', 'article', 'appendix', 'section'
      title = node.at_xpath('title')
      level = node.name == 'section' ? node.ancestors.count { |a| a.name == 'section' } + 2 : 1
      marks = anchor(node) + (title ? title.xpath('.//anchor | .//indexterm').map { |n| render(n) }.join : '')
      clean_title = title&.dup
      clean_title&.xpath('.//anchor | .//indexterm')&.remove
      number = @numbers[node.path]
      prefix = case node.name
               when 'chapter' then "Chapter #{number}"
               when 'appendix' then "Appendix #{number}"
               when 'section' then number
               else ''
               end
      "#cll-heading(#{level}, #{q(prefix)}, #{q(plain(title))}, marks: [#{marks}])[#{clean_title ? children(clean_title) : ''}]\n#{children(node, except: ['title'])}"
    when 'para', 'simpara'
      if node.ancestors.any? { |parent| %w[itemizedlist orderedlist].include?(parent.name) }
        trim_list_paragraph_edge(node)
        trim_list_paragraph_edge(node, trailing: true)
      end
      roles = node['role'].to_s.split
      if (roles & %w[allowbreaks twocolumn]).any? && plain(node).empty?
        ''
      else
        trim_note_leading_edge(node) if roles.include?('status-note')
        body = anchor(node) + styled(node, children(node))
        if roles.include?('status-note')
          note = StatusLabels.describe(node['condition'])
          if note
            "#cll-status(token: #{q(note.token)}, glyph: #{q(note.glyph)}, " \
              "label: #{q(note.label_text)}, also: #{q(note.also_line)})[#{body}]\n"
          else
            "#cll-status[#{body}]\n"
          end
        else
          indent = node.parent.name == 'section' && !roles.include?('noindent') && node.previous_element&.name != 'title'
          "#cll-par(indent: #{indent})[#{body}]\n"
        end
      end
    when 'example'
      title = node.at_xpath('title')
      title_body = anchor(node) + (title ? children(title) : '')
      number = @numbers.fetch(node.path)
      allow_breaks = has_role?(node, 'allowbreaks') || has_role?(node.previous_element, 'allowbreaks')
      "#cll-example(#{q(number)}, breakable: #{allow_breaks})[#{title_body}][#{children(node, except: ['title'])}]\n"
    when 'informaltable', 'table' then table(node)
    when 'foreignphrase', 'phrase'
      text = styled(node, children(node))
      has_role?(node, 'math-keep') ? "#box[#{text}]" : text
    when 'emphasis' then has_role?(node, 'bold') ? "#strong[#{children(node)}]" : "#emph[#{children(node)}]"
    when 'quote' then "#text(\"“\")#{children(node)}#text(\"”\")"
    when 'place' then "#box[x#sub[#{node.text[1..]}]]"
    when 'subscript' then "#sub[#{children(node)}]"
    when 'superscript' then "#super[#{children(node)}]"
    when 'anchor' then ''
    when 'xref'
      caption = target_text(node['linkend'])
      @references.key?(node['linkend']) ? "#cll-ref(#{q(node['linkend'])}, #{q(caption)})" : "#text(#{q(caption)})"
    when 'link', 'ulink'
      href = node['href'] || node['url']
      dest = href ? q(href) : "label(#{q(node['linkend'])})"
      target_text(node['linkend']) unless href
      if href || @references.key?(node['linkend'])
        "#link(#{dest})[#{children(node)}]"
      else
        children(node)
      end
    when 'glossterm'
      if node['linkend'] && @references.key?(node['linkend'])
        "#link(label(#{q(node['linkend'])}))[#{children(node)}]"
      else
        children(node)
      end
    when 'indexterm'
      key = @indexes[node.path]
      key && !node.at_xpath('see') ? "#metadata(#{q(key)})<cll-index>" : ''
    when 'index'
      entries = @index_entries.select { |_, v| v[:type] == node['type'] }.sort_by do |_, v|
        v[:nodes].map { |n| (n['sortas'] || plain(n)).downcase }
      end
      previous = []
      items = entries.map do |key, entry|
        path = entry[:nodes].map { |n| plain(n) }
        # Print each parent once, including parents that have no page references.
        parents = path[0...-1].each_with_index.filter_map do |_, depth|
          next if previous[0..depth] == path[0..depth]
          "(depth: #{depth}, key: none, body: [#{children(entry[:nodes][depth])}], see: (), seealso: ())"
        end
        previous = path
        parents << "(depth: #{path.size - 1}, key: #{q(key)}, body: [#{children(entry[:nodes].last)}], see: #{tuple(entry[:see])}, seealso: #{tuple(entry[:seealso])})"
        parents
      end.flatten
      "#cll-heading(1, \"\", #{q(plain(node.at_xpath('title')))})[#{children(node.at_xpath('title'))}]\n#cll-index((#{items.join(",\n")}#{items.empty? ? '' : ','}))\n"
    when 'glossary'
      title = node.at_xpath('title')
      "#cll-heading(1, \"\", #{q(plain(title))})[#{children(title)}]\n#{node.xpath('./para').map { |p| render(p) }.join}#columns(2, gutter: 5mm)[#set text(size: 0.9em)\n#{children(node, except: ['title', 'para'])}]\n"
    when 'glossdiv'
      "#block(sticky: true, above: 5pt, below: 2pt)[#strong[#{children(node.at_xpath('title'))}]]#{children(node, except: ['title'])}"
    when 'glossentry'
      "#cll-gloss[#{anchor(node)}#{children(node.at_xpath('glossterm'))}][#{children(node.at_xpath('glossdef'))}]\n"
    when 'itemizedlist', 'orderedlist'
      items = node.xpath('./listitem').map { |li| content(anchor(li) + styled(li, children(li))) }
      kind = node.name == 'orderedlist' ? 'numbered' : (has_role?(node, 'bullets') ? 'bullets' : 'plain')
      in_example = node.ancestors.any? { |parent| parent.name == 'example' }
      "#cll-list(kind: #{q(kind)}, in-example: #{in_example}, #{items.join(',')})\n"
    when 'simplelist' then simplelist(node)
    when 'variablelist' then children(node)
    when 'varlistentry'
      "#cll-gloss[#{node.xpath('./term').map { |n| children(n) }.join('#text(", ")')}][#{children(node.at_xpath('listitem'))}]\n"
    when 'blockquote' then "#block(inset: (left: 2em), above: 4.5pt, below: 4.5pt)[#{children(node)}]\n"
    when 'bridgehead'
      marks = anchor(node) + node.xpath('.//anchor | .//indexterm').map { |n| render(n) }.join
      clean = node.dup
      clean.xpath('.//anchor | .//indexterm').remove
      "#cll-heading(3, \"\", #{q(plain(node))}, marks: [#{marks}])[#{children(clean)}]\n"
    when 'citetitle' then "#emph[#{children(node)}]"
    when 'filename', 'literal', 'code' then "#text(font: \"DejaVu Sans Mono\")[#{children(node)}]"
    when 'literallayout', 'programlisting', 'screen' then "#raw(#{q(node.text)}, block: true)\n"
    when 'mediaobject', 'inlinemediaobject'
      image = node.at_xpath('imageobject/imagedata')
      raise "Missing image at line #{node.line}" unless image
      path = image['fileref']
      raise "Unsafe image path: #{path}" unless path && path.start_with?('assets/') && !path.split('/').include?('..')
      "#cll-image(#{q(path)}, #{q(plain(node.at_xpath('textobject')))})\n"
    when 'math' then "#math.equation(block: #{node['display'] == 'block'}, $#{math(node)}$)"
    when 'inlineequation', 'informalequation', 'mathphrase', 'glossdef', 'term', 'listitem', 'caption', 'title', 'member'
      children(node)
    when 'footnote' then "#footnote[#{children(node)}]"
    else raise "Unsupported DocBook element: #{node.name} at line #{node.line}"
    end
    # A two-column hint applies to the following table, as in the Prince CSS.
    if has_role?(node.previous_element, 'twocolumn')
      body = "#columns(2, gutter: 5mm)[#{body}]"
    end
    (%w[chapter article appendix section para simpara example glossentry bridgehead].include?(node.name) ? '' : anchor(node)) + body
  end

  def tuple(values)
    '(' + values.map { |v| q(v) }.join(',') + (values.empty? ? '' : ',') + ')'
  end

  def convert
    info = @document.at_xpath('/book/info')
    raise 'Missing book info' unless info
    title = plain(info.at_xpath('title'))
    author = info.xpath('author/personname/*').map { |n| plain(n) }.join(' ')
    credits = info.xpath('othercredit/orgname[not(contains(concat(" ", normalize-space(@role), " "), " publication-notice "))]').map { |n| plain(n) }
    notice = info.at_xpath('othercredit/orgname[contains(concat(" ", normalize-space(@role), " "), " publication-notice ")]')&.dup
    disclaimer = plain(notice&.at_xpath('phrase[contains(concat(" ", normalize-space(@role), " "), " publication-disclaimer ")]'))
    notice&.xpath('phrase[contains(concat(" ", normalize-space(@role), " "), " publication-disclaimer ")]')&.remove
    version = plain(info.at_xpath('releaseinfo/phrase[contains(concat(" ", normalize-space(@role), " "), " release-version ")]'))
    date = plain(info.at_xpath('releaseinfo/phrase[contains(concat(" ", normalize-space(@role), " "), " release-date ")]'))
    "// Generated from preprocessed DocBook. Do not edit.\n#import \"book.typ\": *\n" \
      "#show: cll-book.with(title: #{q(title)}, author: #{q(author)})\n" \
      "#cll-title(#{q(title)}, #{q(plain(info.at_xpath('subtitle')))}, #{q(author)}, #{tuple(credits)}, version: #{q(version)}, date: #{q(date)}, notice: #{q(plain(notice))}, disclaimer: #{q(disclaimer)})\n" \
      "#outline(title: [Table of Contents], depth: 2)\n" + render(@document.root)
  end
end

if $PROGRAM_NAME == __FILE__
  options = {}
  OptionParser.new do |parser|
    parser.on('--allow-missing-references') { options[:allow_missing] = true }
  end.parse!
  abort 'Usage: docbook_to_typst.rb [--allow-missing-references] INPUT.xml OUTPUT.typ' unless ARGV.size == 2
  begin
    converter = DocBookTypst.new(ARGV[0], **options)
    result = converter.convert
    File.write(ARGV[1] + '.tmp', result)
    File.rename(ARGV[1] + '.tmp', ARGV[1])
    warn "Typst conversion: #{converter.stats.to_json}"
  rescue StandardError => e
    warn "Typst conversion failed: #{e.message}"
    exit 1
  end
end
