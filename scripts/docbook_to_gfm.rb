#!/usr/bin/env ruby
# Convert the merged DocBook book (scripts/merge.sh output) to the GitHub
# Flavored Markdown edition (issue #560). Body structure, validity flags and
# original example children come from the merged source; index terms come
# from the preprocessed DocBook (cll_processed_xhtml.xml), which carries the
# generated word terms. See docs/gfm-edition.md.
#
# Usage: docbook_to_gfm.rb MERGED.xml PROCESSED.xml OUTDIR MANIFEST.json ZBALE.txt
require 'json'
require 'nokogiri'
require 'fileutils'
require_relative 'status_labels'
require_relative 'gloss-cells'

class GfmError < StandardError; end

class DocBookGfm
  STEMS = (1..22).map { |i| format('%02d', i) } + %w[a01 a03]
  READING_ORDER = STEMS + %w[glossary index-words index-general]
  SUB_DIGITS = '₀₁₂₃₄₅₆₇₈₉'
  SUP_DIGITS = '⁰¹²³⁴⁵⁶⁷⁸⁹'
  BLOCK_CHILDREN = %w[example informaltable table cmavo-list itemizedlist orderedlist
                      variablelist interlinear-gloss interlinear-gloss-itemized
                      mediaobject dbmath mmlmath definition grammar-template blockquote
                      literallayout simplelist].freeze

  # Coverage (spec §8 check 1): every element name and role token in the
  # merged input has one explicit disposition. Anything else fails the
  # build instead of being silently skipped or read as plain text.
  ELEMENT_RENDER = %w[
    appendix attitudinal-scale blockquote book bridgehead caption chapter
    citetitle cmavo cmavo-entry cmavo-list cmavo-list-head cmevla comment
    compound-cmavo content dbinlinemath dbmath definition description
    diphthong elidable emphasis example filename foreignphrase gismu gloss
    glossary glossdef glossdiv glossentry glossterm grammar-template
    imagedata imageobject informaltable inlineequation interlinear-gloss
    interlinear-gloss-itemized ipa itemizedlist jbo jbophrase letteral link
    listitem literallayout lojbanization lujvo-making math mediaobject
    member mfrac mi mmlinlinemath mmlmath mn mo modal-place morphology
    mrow msqrt msub msup natlang orderedlist para phrase place
    pronunciation pseudo-cmavo quote rafsi rafsi-group score section selbri
    selmaho series simplelist subscript sumti superscript table tbody td
    term textobject th thead title tr valsi variablelist varlistentry
    veljvo xref
  ].freeze
  ELEMENT_OMIT = %w[colgroup guibutton].freeze
  ELEMENT_METADATA = %w[
    anchor author firstname index indexterm info orgname othercredit
    othername personname primary releaseinfo secondary see subtitle
    surname tertiary
  ].freeze
  ROLE_RENDER = %w[
    IPA X-SAMPA bold bullets cited-form direction example-label hangul
    logical-vowel long math-compact math-keep math-nobreak mmlinlinemath
    movement parallel-text place-structure pronunciation status-mark
    status-note text-diagram ungrammatical zbalermorna
  ].freeze
  ROLE_OMIT = %w[allowbreaks display-none indent noindent twocolumn].freeze
  ROLE_METADATA = %w[
    compound-cmavo-example gloss-lint-labeled-terminators
    interlinear-gloss-example lojbanization-example lujvo-example
    lujvo-making-example pronunciation-example publication-notice
    release-date release-separator release-version reviser-credit
  ].freeze

  attr_reader :stats, :manifest, :zbalermorna_strings, :media_files

  def initialize(merged_path, processed_path)
    @current_file = merged_path
    @document = load_doc(merged_path)
    check_coverage(@document)
    @processed = load_doc(processed_path)
    @stats = Hash.new(0)
    @zbalermorna_strings = []
    @media_files = []
    @manifest = {'alignments' => [], 'counts' => {}, 'inline_math' => [], 'files' => []}
    build_registry
  end

  def load_doc(path)
    doc = Nokogiri::XML(File.open(path)) { |c| c.strict.dtdload.noent.nonet }
    doc.remove_namespaces!
    doc
  end

  def check_coverage(doc)
    elements = ELEMENT_RENDER + ELEMENT_OMIT + ELEMENT_METADATA
    roles = ROLE_RENDER + ROLE_OMIT + ROLE_METADATA
    doc.xpath('//*').each do |node|
      fail_at(node, "no disposition for element #{node.name}") unless elements.include?(node.name)
      node['role'].to_s.split.each do |token|
        fail_at(node, "no disposition for role #{token}") unless roles.include?(token)
      end
    end
  end

  # ---------- small helpers ----------

  def role?(node, *tokens)
    return false unless node&.element?
    roles = node['role'].to_s.split
    tokens.any? { |t| roles.include?(t) }
  end

  def plain(node)
    return '' unless node
    copy = node.dup
    copy.xpath('.//indexterm | .//anchor | .//guibutton').remove
    copy.text.gsub(/\s+/, ' ').strip
  end

  def fail_at(node, msg)
    enc = node.ancestors.find { |a| a['id'] } if node.respond_to?(:ancestors)
    raise GfmError, "#{msg} (element=#{node.name} role=#{node['role'].inspect} " \
      "enclosing=#{enc&.[]('id').inspect} file=#{@current_file} line=#{node.line})"
  end

  def display_width(str)
    str.each_char.sum do |ch|
      o = ch.ord
      if ch.match?(/\p{Mn}|\p{Me}/) || o.zero?
        0
      elsif (0x1100..0x115F).cover?(o) || (0x2E80..0x9FFF).cover?(o) ||
            (0xA000..0xA4CF).cover?(o) || (0xAC00..0xD7A3).cover?(o) ||
            (0xF900..0xFAFF).cover?(o) || (0xFE30..0xFE6F).cover?(o) ||
            (0xFF00..0xFF60).cover?(o) || (0xFFE0..0xFFE6).cover?(o) ||
            (0x1F300..0x1FAFF).cover?(o) || (0x20000..0x2FFFD).cover?(o)
        2
      else
        1
      end
    end
  end

  def escape_text(text, in_cell: false)
    t = text.gsub('\\', '\\\\').gsub('`', '\\`').gsub('*', '\\*')
    t = t.gsub('<', '\\<')
    t = t.gsub('|', '\\|') if in_cell
    t.gsub('$', '`$`')
  end

  def code_span(content, in_cell: false)
    c = content.to_s
    c = c.gsub('|', '\\|') if in_cell
    longest = c.scan(/`+/).map(&:length).max || 0
    delim = '`' * (longest + 1)
    pad = (c.start_with?('`', ' ') || c.end_with?('`', ' ')) ? ' ' : ''
    "#{delim}#{pad}#{c}#{pad}#{delim}"
  end

  def fence(lang, body)
    longest = body.scan(/`+/).map(&:length).max || 0
    delim = '`' * [longest + 1, 3].max
    "#{delim}#{lang}\n#{body.sub(/\n+\z/, '')}\n#{delim}"
  end

  def protect_line_start(line)
    return line if line.empty?
    case line
    when /\A#/ then "\\#{line}"
    when /\A([-*+>])( )/, /\A([-*+])( \[)/ then "\\#{line}"
    when /\A(\d+)([.)] )/ then line.sub(/([.)])/, '\\\1')
    when /\A\|/ then "\\#{line}"
    else line
    end
  end

  def sub_digits(text, sup: false)
    table = sup ? SUP_DIGITS : SUB_DIGITS
    text.each_char.map do |ch|
      case ch
      when '0'..'9' then table[ch.to_i]
      when '+' then sup ? '⁺' : '₊'
      when '-' then sup ? '⁻' : '₋'
      when '=' then sup ? '⁼' : '₌'
      when '(' then sup ? '⁽' : '₍'
      when ')' then sup ? '⁾' : '₎'
      end
    end.join
  end

  def simple_script?(text)
    text.match?(/\A[0-9+\-=()]+\z/)
  end

  # ---------- registry: files, numbers, destinations ----------

  def build_registry
    @components = [] # [{node:, stem:, label:}]
    @numbers = {}    # node.path => "6.1" etc
    @file_of_path = {}
    @order_of = {}   # node.path => sequence index for sections/components
    root = @document.root
    chapters = root.element_children.select { |n| %w[chapter appendix].include?(n.name) }
    raise GfmError, 'the book has no chapters or appendices' if chapters.empty?
    sequence = 0
    chapter_count = 0
    appendix_count = 0
    chapters.each do |comp|
      stem = if comp.name == 'chapter'
               chapter_count += 1
               format('%02d', chapter_count)
             else
               appendix_count += 1
               # The second appendix source file is a03.xml.
               appendix_count == 2 ? 'a03' : format('a%02d', appendix_count)
             end
      label = comp.name == 'chapter' ? chapter_count.to_s : appendix_letter(appendix_count)
      @components << {node: comp, stem: stem, label: label}
      @numbers[comp.path] = label
      @order_of[comp.path] = (sequence += 1)
      comp.xpath('.//*').each { |n| @file_of_path[n.path] = "#{stem}.md" }
      @file_of_path[comp.path] = "#{stem}.md"
      number_sections(comp, label, sequence_ref = [sequence])
      sequence = sequence_ref[0]
      comp.xpath('.//example').each_with_index { |n, j| @numbers[n.path] = "#{label}.#{j + 1}" }
      table_number = 0
      comp.xpath('.//table').each do |n|
        table_number += 1
        @numbers[n.path] = "#{label}.#{table_number}"
        (@table_seq ||= {})[n.path] = table_number
      end
      comp.xpath('.//cmavo-list[title]').each do |n|
        table_number += 1
        @numbers[n.path] = "#{label}.#{table_number}"
        (@table_seq ||= {})[n.path] = table_number
      end
      @manifest['counts'][stem] = {
        'sections' => comp.xpath('.//section').size,
        'bridgeheads' => comp.xpath('.//bridgehead').size,
        'examples' => comp.xpath('.//example').size,
        'tables' => table_number
      }
    end
    glossary = @document.at_xpath('/book/glossary')
    glossary&.xpath('.//*')&.each { |n| @file_of_path[n.path] = 'glossary.md' }
    @file_of_path[glossary.path] = 'glossary.md' if glossary

    build_destinations
  end

  def appendix_letter(number)
    letters = +''
    n = number
    while n > 0
      n, rem = (n - 1).divmod(26)
      letters.prepend((65 + rem).chr)
    end
    letters
  end

  def number_sections(parent, prefix, sequence_ref)
    parent.xpath('./section').each_with_index do |sec, i|
      @numbers[sec.path] = "#{prefix}.#{i + 1}"
      @order_of[sec.path] = (sequence_ref[0] += 1)
      number_sections(sec, @numbers[sec.path], sequence_ref)
    end
  end

  def component_of(node)
    @components.find { |c| c[:node].path == node.path || node.ancestors.any? { |a| a.path == c[:node].path } }
  end

  # @dest_by_id: exact source id => {file:, name:, label:, emit: bool set later}
  # @dest_emitted: set of "file#name" that get an explicit <a name>
  def build_destinations
    @by_id = {}
    @document.xpath('//*[@id]').each do |n|
      raise GfmError, "duplicate id #{n['id']}" if @by_id.key?(n['id'])
      @by_id[n['id']] = n
    end
    @dest_by_id = {}
    @always_emit = {} # "file#name" => true

    register = lambda do |id, file, name, label, always: false|
      @dest_by_id[id] = {file: file, name: name, label: label}
      @always_emit["#{file}##{name}"] = true if always && name
    end

    @components.each do |c|
      comp = c[:node]
      file = "#{c[:stem]}.md"
      kind = comp.name == 'chapter' ? 'Chapter' : 'Appendix'
      register.call(comp['id'], file, comp['id'].downcase, "#{kind} #{c[:label]}", always: true) if comp['id']
      comp.at_xpath('./title')&.xpath('.//anchor')&.each do |a|
        register.call(a['id'], file, comp['id'].downcase, "#{kind} #{c[:label]}")
      end
      comp.xpath('.//section').each do |sec|
        next unless sec['id']
        register.call(sec['id'], file, sec['id'].downcase, "Section #{@numbers[sec.path]}", always: true)
        sec.at_xpath('./title')&.xpath('.//anchor')&.each do |a|
          register.call(a['id'], file, sec['id'].downcase, "Section #{@numbers[sec.path]}")
        end
      end
      comp.xpath('.//example').each do |ex|
        anchor = ex.at_xpath('./title/anchor') || ex.at_xpath('./title//anchor')
        fail_at(ex, 'example has no title anchor') unless anchor && anchor['id']
        name = anchor['id'].downcase
        label = "Example #{@numbers[ex.path]}"
        register.call(anchor['id'], file, name, label, always: true)
        register.call(ex['id'], file, name, label) if ex['id']
      end
      comp.xpath('.//table | .//cmavo-list[title]').each do |t|
        seq = @table_seq[t.path]
        name = "table-#{c[:label].downcase}-#{seq}"
        (@table_anchor ||= {})[t.path] = name
        @always_emit["#{file}##{name}"] = true
        register.call(t['id'], file, name, "Table #{@numbers[t.path]}") if t['id']
      end
    end

    # EBNF rule anchor pairs.
    @document.xpath('//anchor').each do |a|
      id = a['id']
      next unless id
      if id =~ /\Acll_bnf-(\d+)\z/ || id =~ /\Ab(\d+)\z/
        n = Regexp.last_match(1)
        file = file_of(a)
        pair = a.parent.at_xpath("anchor[@id='cll_bnf-#{n}']")
        label = pair&.[]('xreflabel') || a['xreflabel'] || "BNF rule ##{n}"
        register.call(id, file, "cll_bnf-#{n}", label, always: true)
      end
    end

    # All remaining ids: lowercase own name in their file.
    @by_id.each do |id, node|
      next if @dest_by_id.key?(id)
      if node.name == 'glossentry' || node.ancestors.any? { |a| a.name == 'glossary' }
        @dest_by_id[id] = {file: 'glossary.md', name: nil, label: plain(node.at_xpath('glossterm') || node)}
      else
        @dest_by_id[id] = {file: file_of(node), name: id.downcase,
                           label: node['xreflabel'] || structural_label(node)}
      end
    end

    # Which lowercase names are actually targeted by an emitted link?
    targeted = {}
    @document.xpath('//*[@linkend]').each do |n|
      dest = @dest_by_id[n['linkend']]
      targeted["#{dest[:file]}##{dest[:name]}"] = true if dest && dest[:name]
    end
    @emit_anchor = @always_emit.merge(targeted)
    @emit_anchor['a03.md#status-legend'] = true
    @emit_anchor['README.md#reading-key'] = true
  end

  def file_of(node)
    return @file_of_path[node.path] if @file_of_path[node.path]
    anc = node.ancestors.find { |a| @file_of_path[a.path] }
    anc ? @file_of_path[anc.path] : 'README.md'
  end

  def structural_label(node)
    owner = node
    if node.name == 'anchor'
      owner = node.ancestors.find { |a| %w[example section chapter appendix table bridgehead mediaobject].include?(a.name) } || node.parent
    end
    num = @numbers[owner.path]
    prefix = {'chapter' => 'Chapter', 'section' => 'Section', 'example' => 'Example',
              'table' => 'Table', 'appendix' => 'Appendix'}[owner.name]
    return "#{prefix} #{num}" if prefix && num
    return node['xreflabel'] if node['xreflabel']
    plain(owner.at_xpath('title') || owner)
  end

  def dest_for_id(id, from_node)
    dest = @dest_by_id[id]
    fail_at(from_node, "unresolved linkend #{id.inspect}") unless dest
    dest
  end

  def href_for(dest)
    return dest[:file] unless dest[:name]
    dest[:file] == @current_file ? "##{dest[:name]}" : "#{dest[:file]}##{dest[:name]}"
  end

  def anchor_tag(name)
    %(<a name="#{name}"></a>)
  end

  def emit_anchor?(file, name)
    @emit_anchor["#{file}##{name}"]
  end

  def info_field(xpath)
    plain(@document.at_xpath("/book/info/#{xpath}"))
  end

  def book_title
    info_field('title')
  end

  def book_version
    info_field("releaseinfo/phrase[contains(concat(' ', normalize-space(@role), ' '), ' release-version ')]")
  end

  def running_head
    "#{book_title} · #{book_version} · [Contents](README.md) · [Reading key](README.md#reading-key)"
  end

  def status_href
    @current_file == 'a03.md' ? '#status-legend' : 'a03.md#status-legend'
  end

  # ---------- inline rendering ----------

  LOJBAN_INLINE = %w[valsi jbophrase cmevla letteral diphthong rafsi morphology
                     cmavo gismu pseudo-cmavo veljvo].freeze

  def lang_of(node)
    n = node
    while n&.element?
      return n['lang'] if n['lang']
      n = n.parent
    end
    nil
  end

  def validity_prefix(node)
    return '†' if node['valid'] == 'false' || role?(node, 'ungrammatical')
    return '‡' if node['valid'] == 'iffy'
    ''
  end

  # Render children as one inline string. ctx keys: in_cell, quote_depth,
  # code_text (plain text for db math), no_wrap (inside lojban span).
  def inline_children(node, ctx = {})
    out = +''
    node.children.each do |child|
      if child.element? && %w[subscript superscript].include?(child.name)
        out.sub!(/ \z/, '')
      end
      out << inline_node(child, ctx)
    end
    out
  end

  def inline_node(node, ctx = {})
    in_cell = ctx[:in_cell]
    if node.text? || node.type == Nokogiri::XML::Node::ENTITY_REF_NODE
      text = node.text.gsub(/\s+/, ' ')
      return text if ctx[:code_text] || ctx[:plain_text]
      return escape_text(text, in_cell: in_cell)
    end
    return '' if node.comment?
    fail_at(node, "unsupported node type in inline context") unless node.element?
    @stats[node.name] += 1
    name = node.name
    return '' if name == 'indexterm' || name == 'guibutton'
    return '' if role?(node, 'display-none')

    case name
    when 'anchor'
      id = node['id']
      return '' unless id
      dest = @dest_by_id[id]
      return '' unless dest && dest[:name]
      # Title anchors and rule anchors are emitted with their owner.
      owner = node.ancestors.find { |a| %w[title term bridgehead].include?(a.name) }
      return '' if owner
      return '' unless dest[:file] == @current_file && dest[:name] == id.downcase && emit_anchor?(dest[:file], dest[:name])
      anchor_tag(dest[:name])
    when 'xref'
      dest = dest_for_id(node['linkend'], node)
      target = @by_id[node['linkend']]
      label = target&.[]('xreflabel') || dest[:label]
      "[#{escape_label(label)}](#{href_for(dest)})"
    when 'link', 'ulink'
      label = inline_children(node, ctx).strip
      if node['href']
        "[#{label}](#{node['href']})"
      else
        dest = dest_for_id(node['linkend'], node)
        "[#{label}](#{href_for(dest)})"
      end
    when 'glossterm'
      # Authored glossterm in running text: keep text, no automatic link.
      inline_children(node, ctx)
    when 'quote'
      depth = (ctx[:quote_depth] || 0) + 1
      inner = inline_children(node, ctx.merge(quote_depth: depth))
      depth.odd? ? "“#{inner}”" : "‘#{inner}’"
    when 'place'
      text = plain(node)
      if text =~ /\A([A-Za-z])([0-9]+)\z/
        "#{Regexp.last_match(1)}#{sub_digits(Regexp.last_match(2))}"
      elsif node.element_children.empty?
        ctx[:code_text] || ctx[:plain_text] ? text : escape_text(text, in_cell: in_cell)
      else
        inline_children(node, ctx)
      end
    when 'subscript', 'superscript'
      sup = name == 'superscript'
      text = plain(node)
      if simple_script?(text) && node.xpath('.//subscript | .//superscript').empty?
        sub_digits(text, sup: sup)
      else
        inner = inline_children(node, ctx).gsub(/\s+/, ' ').strip
        sup ? "<sup>#{inner}</sup>" : "<sub>#{inner}</sub>"
      end
    when 'emphasis'
      inner = inline_children(node, ctx)
      if role?(node, 'bold')
        "**#{inner}**"
      elsif inner.strip.match?(/\A(`+)(.+)\1\z/m)
        # An emphasized Lojban word: bold around its code span keeps
        # the emphasis visible now that code carries no italics.
        "**#{inner.strip}**"
      elsif inner.strip.match?(/\A_[^_]+_\z/) || inner.strip.match?(/\A<em>.+<\/em>\z/m)
        # Already one italic span (a foreign phrase): a second pair of
        # underscores would render as bold.
        inner
      else
        underscore(inner)
      end
    when 'citetitle'
      underscore(inline_children(node, ctx))
    when 'filename', 'ipa'
      code_span(inline_children(node, ctx.merge(code_text: true)).strip, in_cell: in_cell)
    when 'dbinlinemath', 'dbmath'
      textual_math(node, ctx)
    when 'mmlinlinemath', 'mmlmath', 'math'
      tex = mathml_tex(node)
      if name == 'math' && node.ancestors.any? { |a| a.name == 'glossary' }
        glossary_math(node, tex)
      else
        recorded = "$#{tex}$"
        @manifest['inline_math'] << recorded
        recorded
      end
    when 'foreignphrase'
      render_language_span(node, ctx)
    when 'phrase'
      render_phrase(node, ctx)
    when *LOJBAN_INLINE
      return inline_children(node, ctx) if ctx[:code_text] || ctx[:plain_text]
      rendered = lojban_render(node, ctx)
      return '' if rendered.empty?
      "#{validity_prefix(node)}#{rendered}"
    when 'jbo', 'gloss'
      # Inline jbo/gloss outside an alignment (e.g. in a definition cell).
      if name == 'jbo' && !ctx[:code_text]
        lojban_render(node, ctx)
      else
        inline_children(node, ctx)
      end
    when 'para', 'simpara', 'listitem'
      inline_children(node, ctx)
    when 'natlang', 'comment', 'sumti', 'selbri', 'elidable', 'content', 'term',
         'title', 'caption', 'member', 'selmaho', 'series', 'description',
         'attitudinal-scale', 'modal-place', 'rafsi-group', 'score'
      inline_children(node, ctx)
    when 'inlineequation', 'informalequation', 'mathphrase'
      inline_children(node, ctx)
    when 'simplelist'
      simplelist_inline(node, ctx)
    when 'inlinemediaobject'
      fail_at(node, 'inlinemediaobject is not used in this book')
    when 'grammar-template', 'definition'
      template_inline(node, ctx)
    else
      fail_at(node, "unsupported inline element #{name}")
    end
  end

  def escape_label(label)
    escape_text(label.to_s.gsub(/\s+/, ' ').strip).gsub('[', '\\[').gsub(']', '\\]')
  end

  def underscore(inner)
    return '' if inner.empty?
    stripped = inner.strip
    return inner if stripped.empty?
    # Underscore emphasis fails inside words; use HTML there.
    if inner.match?(/[A-Za-z0-9]\z/) && inner.include?('_')
      "<em>#{inner}</em>"
    else
      "_#{inner}_"
    end
  end

  def render_language_span(node, ctx)
    if role?(node, 'zbalermorna')
      return zbalermorna_img(plain(node))
    end
    lang = node['lang'].to_s
    if lang == 'jbo'
      return lojban_render(node, ctx)
    end
    inner = inline_children(node, ctx)
    return '' if inner.strip.empty?
    if lang == 'ko' || lang.start_with?('zh') || role?(node, 'hangul') || plain(node).match?(/\A[^\x00-\x7F]+\z/)
      inner
    elsif lang.empty? || lang == 'en'
      inner
    else
      underscore(inner.strip)
    end
  end

  def render_phrase(node, ctx)
    roles = node['role'].to_s.split
    inner = inline_children(node, ctx)
    if roles.include?('zbalermorna')
      return zbalermorna_img(plain(node))
    end
    if roles.include?('status-mark')
      note = StatusLabels.describe(node['condition'], inline: true)
      return inner unless note
      suffix = note.also_line.empty? ? "([#{note.label_text}](#{status_href}))" :
        "([#{note.label_text}](#{status_href}), #{note.also_line})"
      return "#{inner.rstrip} #{suffix}"
    end
    return inner if roles.include?('example-label')
    return "**#{inner.strip}**" if roles.include?('logical-vowel') || roles.include?('bold')
    return code_span(inline_children(node, ctx.merge(code_text: true)).strip, in_cell: ctx[:in_cell]) if roles.include?('IPA') || roles.include?('X-SAMPA') || roles.include?('monospace')
    return inner if roles.include?('math-keep') || roles.include?('math-nobreak') || roles.include?('math-compact')
    lang = node['lang'].to_s
    if lang == 'jbo' || roles.include?('cited-form') || roles.include?('rafsi') ||
       roles.include?('jbo') || roles.include?('jbophrase') || roles.include?('pronunciation-jbo') || roles.include?('compound-cmavo-jbo')
      return lojban_render(node, ctx)
    end
    return "*#{inner.strip}*" if roles.include?('selbri') == false && roles.include?('gloss')
    return "**#{inner.strip}**" if roles.include?('selbri') || roles.include?('gloss')
    if !lang.empty? && lang != 'en'
      text = plain(node)
      return inner if lang == 'ko' || lang.start_with?('zh') || role?(node, 'hangul') ||
                      text.match?(/\A[^\x00-\x7F]+\z/) || text.strip.length <= 1
      return underscore(inner.strip)
    end
    inner
  end

  # --- Lojban runs: one code span per contiguous Lojban run ---
  #
  # A Lojban element can contain nested Lojban words, English labels,
  # quoted material in another language, and validity marks. Splitting
  # its children into Lojban and other segments first, then putting
  # each Lojban segment in one code span, keeps labels and quotations
  # outside the code and never doubles a nested word's marks.

  def lojban_element?(node)
    return false unless node.element?
    return true if LOJBAN_INLINE.include?(node.name) || node.name == 'jbo'
    if %w[phrase foreignphrase].include?(node.name)
      return false if role?(node, 'example-label', 'zbalermorna')
      roles = node['role'].to_s.split
      return true if node['lang'].to_s == 'jbo' ||
                     (roles & %w[cited-form rafsi jbo jbophrase pronunciation-jbo compound-cmavo-jbo]).any?
    end
    false
  end

  # A plain phrase with no language of its own (or only a transparent
  # math wrapper role) groups its content without overriding the
  # language already in force.
  def transparent_phrase?(node)
    return false unless node.element? && node.name == 'phrase'
    return false unless node['lang'].to_s.empty?
    roles = node['role'].to_s.split
    roles.empty? || (roles - %w[math-keep math-nobreak math-compact]).empty?
  end

  def lojban_segments(node, ctx, inherited_base = nil)
    # Bare text takes the container's own language: an English-labelled
    # container (a pseudo-cmavo like [N]roi) keeps its brackets roman
    # while a nested cited form is still Lojban.
    base = if node['lang'] && node['lang'] != 'jbo'
             :other
           elsif node['lang'] == 'jbo'
             :jbo
           else
             inherited_base || :jbo
           end
    segments = []
    node.children.each do |child|
      if child.text? || child.type == Nokogiri::XML::Node::ENTITY_REF_NODE
        text = child.text.gsub(/\s+/, ' ')
        # Lojban segments become code spans, where Markdown escapes do
        # not work, so their text stays raw (pipes in table cells are
        # escaped by code_span itself). Other bare text keeps escaping.
        rendered_text = if base == :jbo || ctx[:code_text]
                          text
                        else
                          escape_text(text, in_cell: ctx[:in_cell])
                        end
        segments << [base, rendered_text]
      elsif child.comment?
        next
      elsif child.element? && child.name == 'comment'
        inner = clean_inline(inline_children(child, ctx))
        segments << [:other, "_#{inner}_"] unless inner.empty?
      elsif transparent_phrase?(child)
        segments.concat(lojban_segments(child, ctx, base))
      elsif lojban_element?(child)
        prefix = validity_prefix(child)
        segments << [:other, prefix] unless prefix.empty?
        segments.concat(lojban_segments(child, ctx))
      elsif %w[subscript superscript].include?(child.name)
        segments.last[1] = segments.last[1].sub(/ \z/, '') if segments.last && segments.last[0] == :jbo
        rendered = inline_node(child, ctx)
        segments << [(rendered.include?('<') ? :other : base), rendered]
      else
        rendered = inline_node(child, ctx)
        segments << [:other, rendered] unless rendered.empty?
      end
    end
    segments
  end

  def assemble_lojban(segments, bold: false, in_cell: false)
    merged = []
    segments.each do |type, text|
      if type == :jbo && merged.last && merged.last[0] == :jbo
        merged.last[1] = "#{merged.last[1]}#{text}"
      else
        merged << [type, text.dup]
      end
    end
    # Effective segments with the space that precedes each, so the
    # boundary rules below can look at both neighbours.
    effective = []
    pending_space = false
    merged.each do |type, text|
      lead = text.start_with?(' ')
      trail = text.end_with?(' ')
      content = text.strip
      if content.empty?
        pending_space = true if lead || trail
        next
      end
      effective << {type: type, content: content, space_before: lead || pending_space}
      pending_space = trail
    end
    out = +''
    effective.each_with_index do |seg, idx|
      out << ' ' if idx > 0 && seg[:space_before]
      if seg[:type] != :jbo
        out << seg[:content]
        next
      end
      content = seg[:content]
      tokens = content.split(' ')
      lead_punct = nil
      trail_punct = nil
      prev_seg = idx > 0 ? effective[idx - 1] : nil
      next_seg = effective[idx + 1]
      # A standalone punctuation token touching a non-Lojban neighbour
      # with no intervening space stays outside the code span, so the
      # label punctuation keeps its shape (the zoi .X. text .X pattern).
      if prev_seg && prev_seg[:type] != :jbo && !seg[:space_before] &&
         tokens.first && tokens.first.match?(/\A[^\p{L}\p{N}]+\z/)
        lead_punct = tokens.shift
      end
      if next_seg && next_seg[:type] != :jbo && !next_seg[:space_before] &&
         tokens.last && tokens.last.match?(/\A[^\p{L}\p{N}]+\z/)
        trail_punct = tokens.pop
      end
      out << lead_punct if lead_punct
      out << ' ' if lead_punct && !tokens.empty?
      unless tokens.empty?
        span = code_span(tokens.join(' '), in_cell: in_cell)
        out << (bold ? "**#{span}**" : span)
      end
      out << ' ' if trail_punct && !tokens.empty?
      out << trail_punct if trail_punct
    end
    out
  end

  def lojban_render(node, ctx, bold: false)
    return inline_children(node, ctx) if ctx[:code_text] || ctx[:plain_text]
    assemble_lojban(lojban_segments(node, ctx), bold: bold, in_cell: ctx[:in_cell])
  end

  def zbalermorna_img(text)
    str = text.to_s
    @zbalermorna_strings << str unless @zbalermorna_strings.include?(str)
    codes = str.each_codepoint.map { |cp| format('%04X', cp) }
    fname = codes.join('-')
    alt = 'Zbalermorna ' + codes.map { |c| "U+#{c}" }.join(' ')
    %(<img src="assets/zbalermorna/#{fname}.png" height="28" alt="#{alt}">)
  end

def template_inline(node, ctx)
  if node.at_xpath('.//link | .//xref')
    inline_children(node, ctx)
  else
    code_span(plain(node), in_cell: ctx[:in_cell])
  end
end

  def simplelist_inline(node, ctx)
    node.xpath('./member').map { |m| inline_children(m, ctx).strip }.join(', ')
  end

  # Textual math is a code span of ordinary notation. When a script
  # needs HTML sub/superscripts, the whole expression becomes an HTML
  # code element instead, so no tags ever show inside backticks.
  def textual_math(node, ctx = {})
    body = inline_children(node, ctx.merge(code_text: true)).gsub(/\s+/, ' ').strip
    body = body.gsub(/ (<su[bp]>)/, '\\1')
               .gsub(/<(sub|sup)> /, '<\\1>')
               .gsub(%r{ </(sub|sup)>}, '</\\1>')
    if body.include?('<sub>') || body.include?('<sup>')
      escaped = body.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
      escaped = escaped.gsub('&lt;sub&gt;', '<sub>').gsub('&lt;/sub&gt;', '</sub>')
                       .gsub('&lt;sup&gt;', '<sup>').gsub('&lt;/sup&gt;', '</sup>')
      escaped = escaped.gsub('|', '\\|') if ctx[:in_cell]
      "<code>#{escaped}</code>"
    else
      code_span(body, in_cell: ctx[:in_cell])
    end
  end

  # ---------- MathML -> TeX ----------

  def mathml_tex(node)
    case node.name
    when 'mmlmath', 'mmlinlinemath', 'math', 'mrow'
      node.element_children.map { |e| mathml_tex(e) }.join
    when 'mn', 'mi'
      node.text.strip
    when 'mo'
      value = node.text
      return '' if value.strip == "\u2062" || value == '&InvisibleTimes;'
      v = value.strip
      case v
      when '−', '-' then ' - '
      when '+' then ' + '
      when '=' then ' = '
      when '±' then ' \pm '
      when '×' then ' \times '
      when ',' then ','
      when '' then ''
      else
        if v =~ /\A,\s*(.+)\z/
          ",\\quad \\text{#{Regexp.last_match(1)} }"
        elsif v.match?(/\A[A-Za-z]/)
          "\\text{#{v} }"
        else
          v
        end
      end
    when 'mfrac'
      els = node.element_children
      fail_at(node, 'mfrac needs two children') unless els.size == 2
      "\\frac{#{mathml_tex(els[0]).strip}}{#{mathml_tex(els[1]).strip}}"
    when 'msqrt'
      "\\sqrt{#{node.element_children.map { |e| mathml_tex(e) }.join.strip}}"
    when 'msup', 'msub'
      els = node.element_children
      fail_at(node, "#{node.name} needs two children") unless els.size == 2
      base = mathml_tex(els[0]).strip
      # A compound base (an mrow of several letters) needs braces, or the
      # script attaches to its last letter only: ${ci}_1$, not $ci_1$.
      base = "{#{base}}" if els[0].name == 'mrow' && els[0].element_children.size > 1
      script = mathml_tex(els[1]).strip
      op = node.name == 'msup' ? '^' : '_'
      script.length == 1 && script.match?(/[0-9A-Za-z]/) ? "#{base}#{op}#{script}" : "#{base}#{op}{#{script}}"
    else
      if node.text? then node.text
      else fail_at(node, "unsupported MathML element #{node.name}")
      end
    end
  end

  def glossary_math(node, _tex)
    # Simple x<sub>1</sub>-shaped slots become Unicode; anything needing
    # grouping stays TeX.
    msub = node.name == 'math' ? node.at_xpath('./msub') : nil
    if msub && node.element_children.size == 1
      base, script = msub.element_children
      b = plain(base)
      s = plain(script)
      return "#{b}#{sub_digits(s)}" if b.length == 1 && simple_script?(s)
    end
    tex = mathml_tex(node)
    recorded = "$#{tex.strip}$"
    @manifest['inline_math'] << recorded
    recorded
  end

  # ---------- gloss tables ----------

  # Cells for one ordinary jbo/gloss row, using the shared helper.
  def gloss_cells(row_node, kind)
    copy = row_node.dup
    # The shared helper decodes the `--` join marker inside a nested
    # language span only when it can see xml:lang; this converter removed
    # namespaces, so decode those nested text nodes on the detached copy
    # first (top-level text is the helper's own job).
    copy.xpath('.//*[@lang]').each do |span|
      span.xpath('.//text()[contains(., "--")]').each do |text|
        text.content = text.content.gsub('--', "\u00A0")
      end
    end
    holder = Nokogiri::XML::Node.new('holder', row_node.document)
    holder.add_child(copy)
    tr = table_row_by_words(copy)
    # Normalize the decoded join (a nonbreaking space) right after
    # splitting, before rendering decides whether a cell has content:
    # a join-only cell is an empty position, not a starred space.
    tr.xpath('.//text()').each do |text|
      text.content = text.content.gsub("\u00A0", ' ')
    end
    tr.element_children.map do |td|
      cell_text = if kind == 'jbo'
                    lojban_render(td, {in_cell: true})
                  else
                    inline_children(td, {in_cell: true, gloss_kind: kind})
                  end
      cell_text.gsub("\u00A0", ' ').gsub(/\s+/, ' ').strip
    end
  end

  def continuation?(row_node)
    row_node.text.gsub(/\s+/, ' ').strip.start_with?('…')
  end

  def itemized_cells(row_node, kind)
    cells = []
    surplus_comments = []
    row_node.element_children.each do |child|
      case child.name
      when 'sumti', 'cmavo'
        cells << if kind == 'jbo'
                   lojban_render(child, {in_cell: true})
                 else
                   inline_children(child, {in_cell: true}).strip
                 end
      when 'selbri'
        cells << if kind == 'jbo'
                   lojban_render(child, {in_cell: true}, bold: true)
                 else
                   inline_children(child, {in_cell: true}).strip
                 end
      when 'elidable'
        inner = inline_children(child, {in_cell: true}).strip
        if kind == 'jbo'
          rendered = lojban_render(child, {in_cell: true})
          cells << if rendered.empty?
                     '-'
                   elsif child['elidable'] == 'false'
                     rendered
                   elsif (m = rendered.match(/\A(`+)(.*)\1\z/m))
                     code_span("[#{m[2]}]", in_cell: true)
                   else
                     "[#{rendered}]"
                   end
        else
          cells << (inner.empty? ? '-' : inner)
        end
      when 'comment'
        inner = inline_children(child, {in_cell: true}).strip
        cells << (inner.empty? ? '' : "_#{inner}_")
      else
        fail_at(child, "unsupported itemized gloss child #{child.name}")
      end
    end
    # Bare text between itemized children is formatting whitespace.
    [cells, surplus_comments]
  end

  def padded_table(rows, empty_header: false)
    width = rows.map(&:size).max || 0
    rows = rows.map { |r| r + [''] * (width - r.size) }
    header = empty_header ? ([''] * width) : rows.first
    body = empty_header ? rows : rows[1..]
    all = [header] + body
    widths = (0...width).map do |i|
      [3, *all.map { |r| display_width(r[i].to_s) }].max
    end
    fmt = lambda do |cells|
      '|' + cells.each_with_index.map { |c, i| " #{c}#{' ' * (widths[i] - display_width(c.to_s))} " }.join('|') + '|'
    end
    lines = [fmt.call(header), '|' + widths.map { |w| " #{'-' * w} " }.join('|') + '|']
    body.each { |r| lines << fmt.call(r) }
    lines.join("\n")
  end

  def plain_table(header, body_rows)
    width = ([header] + body_rows).map(&:size).max || 0
    return '' if width.zero?
    pad = ->(r) { r + [''] * (width - r.size) }
    fmt = ->(cells) { '|' + pad.call(cells).map { |c| " #{c} " }.join('|') + '|' }
    lines = [fmt.call(header), '|' + ([' --- '] * width).join('|') + '|']
    body_rows.each { |r| lines << fmt.call(r) }
    lines.join("\n")
  end

  # One alignment: {jbo: [rows], gloss: [rows], itemized:, validity:,
  #                 surplus: [remarks]}
  def render_alignment(al)
    blocks = []
    blocks << (al[:validity] == 'false' ? '**[invalid here]**' : '**[iffy]**') if al[:validity]
    if al[:gloss].empty?
      al[:jbo].each do |row|
        if al[:itemized]
          line = row.reject(&:empty?).join(' ')
          blocks << line unless line.strip.empty?
        else
          cells = row.reject(&:empty?)
          inners = cells.map { |c| c.match(/\A(`+)(.*)\1\z/m)&.[](2) }
          if inners.all?
            inner = inners.join(' ')
            blocks << code_span(inner) unless inner.empty?
          else
            line = cells.join(' ')
            blocks << line unless line.empty?
          end
        end
      end
    else
      rows = al[:jbo] + al[:gloss]
      table = padded_table(rows, empty_header: al[:itemized])
      blocks << table
      @manifest['alignments'] << {
        'file' => @current_file,
        'first_row' => table.lines.first.chomp,
        'width' => rows.map(&:size).max
      }
    end
    al[:surplus].each { |s| blocks << "_#{s}_" }
    blocks
  end

  # Render an interlinear-gloss(-itemized) element into blocks. Continuation
  # joins are resolved against @pending_alignment; call flush_gloss before
  # any intervening side material.
  def flush_gloss(blocks)
    return unless @pending_alignment
    blocks.concat(render_alignment(@pending_alignment))
    @pending_alignment = nil
  end

  def render_gloss_group(node, blocks)
    itemized = node.name == 'interlinear-gloss-itemized'
    children = node.element_children
    i = 0
    while i < children.size
      child = children[i]
      case child.name
      when 'jbo', 'jbophrase'
        jbo_rows = []
        validity = nil
        cont = false
        while i < children.size && %w[jbo jbophrase].include?(children[i].name)
          r = children[i]
          cont ||= continuation?(r)
          validity ||= (r['valid'] if %w[false iffy].include?(r['valid']))
          validity ||= 'false' if role?(r, 'ungrammatical')
          if itemized
            cells, = itemized_cells(r, 'jbo')
            jbo_rows << cells
          elsif r.name == 'jbophrase'
            jbo_rows << [:phrase, r]
          else
            jbo_rows << gloss_cells(r, 'jbo')
          end
          i += 1
        end
        gloss_rows = []
        surplus = []
        while i < children.size && children[i].name == 'gloss'
          g = children[i]
          cont ||= continuation?(g)
          if itemized
            if g.element_children.any?
              cells, = itemized_cells(g, 'gloss')
            else
              cells = gloss_cells(g, 'gloss')
            end
            width = jbo_rows.map { |r| r[0].is_a?(Symbol) ? 0 : r.size }.max || 0
            if cells.size > width
              extra = cells[width..]
              extra_cells = g.element_children[width..] || []
              if extra_cells.all? { |c| c.name == 'comment' }
                surplus.concat(extra.map { |c| c.gsub(/\A_|_\z/, '') }.reject(&:empty?))
                cells = cells[0, width]
              else
                fail_at(g, "itemized gloss row has #{cells.size} cells for #{width} Lojban cells")
              end
            elsif cells.size < width
              fail_at(g, "itemized gloss row has #{cells.size} cells for #{width} Lojban cells")
            end
            gloss_rows << cells
          else
            gloss_rows << gloss_cells(g, 'gloss')
          end
          i += 1
        end
        if jbo_rows.any? { |r| r[0].is_a?(Symbol) }
          # Unglossed jbophrase lines.
          flush_gloss(blocks)
          jbo_rows.each do |kind, rnode|
            rendered = lojban_render(rnode, {})
            blocks << "#{validity_prefix(rnode)}#{rendered}" unless rendered.empty?
          end
        else
          unless gloss_rows.empty?
            jbo_rows.each do |jr|
              gloss_rows.each do |gr|
                fail_at(node, "gloss width mismatch: #{gr.size} gloss cells for #{jr.size} Lojban cells") if gr.size != jr.size
              end
            end
          end
          alignment = {jbo: jbo_rows, gloss: gloss_rows, itemized: itemized,
                       validity: validity, surplus: surplus}
          if cont && @pending_alignment && @pending_alignment[:itemized] == itemized
            jbo_rows.each_with_index do |row, k|
              if @pending_alignment[:jbo][k]
                @pending_alignment[:jbo][k] += row
              else
                @pending_alignment[:jbo] << row
              end
            end
            gloss_rows.each_with_index do |row, k|
              if @pending_alignment[:gloss][k]
                @pending_alignment[:gloss][k] += row
              else
                @pending_alignment[:gloss] << row
              end
            end
            @pending_alignment[:surplus].concat(surplus)
            @pending_alignment[:validity] ||= validity
          else
            flush_gloss(blocks)
            @pending_alignment = alignment
          end
        end
      when 'natlang'
        flush_gloss(blocks)
        text = inline_children(child, {}).strip
        blocks << "> #{text}" unless text.empty?
        i += 1
      when 'dbmath'
        flush_gloss(blocks)
        blocks << textual_math(child, {})
        i += 1
      when 'mmlmath'
        flush_gloss(blocks)
        blocks << fence('math', mathml_tex(child).strip)
        i += 1
      when 'para'
        flush_gloss(blocks)
        blocks.concat(render_para(child))
        i += 1
      when 'comment'
        flush_gloss(blocks)
        text = inline_children(child, {}).strip
        blocks << "_#{text}_" unless text.empty?
        i += 1
      else
        fail_at(child, "unsupported interlinear gloss child #{child.name}")
      end
    end
  end

  # ---------- block rendering ----------

  def clean_inline(str)
    str.gsub(/[ \t]+/, ' ').strip
  end

  def render_para(node, ctx = {})
    return [] if role?(node, 'display-none')
    roles = node['role'].to_s.split
    if roles.include?('status-note')
      body = clean_inline(inline_children(node, ctx))
      note = StatusLabels.describe(node['condition'])
      line = if note
               prefix = "**[#{note.label_text}](#{status_href})**"
               prefix += note.also_line.empty? ? ' ' : " (#{note.also_line}) "
               "> #{prefix}#{body}"
             else
               warn "bare status note without a status condition (#{@current_file} line #{node.line})"
               "> **Rule status** #{body}"
             end
      return body.empty? ? [] : [line]
    end
    # Split around embedded blocks.
    blocks = []
    buf = +''
    flush = lambda do
      text = clean_inline(buf)
      blocks << protect_line_start(text) unless text.empty?
      buf = +''
    end
    node.children.each do |child|
      if child.element? && BLOCK_CHILDREN.include?(child.name) &&
         !(child.name == 'simplelist' && child['type'] == 'inline') &&
         !(child.name == 'grammar-template' || child.name == 'definition')
        flush.call
        blocks.concat(render_block(child, ctx))
      elsif child.element? && %w[grammar-template definition].include?(child.name)
        flush.call
        blocks.concat(render_block(child, ctx))
      else
        buf.sub!(/ \z/, '') if child.element? && %w[subscript superscript].include?(child.name)
        buf << inline_node(child, ctx)
      end
    end
    flush.call
    if blocks.empty? && (roles & %w[allowbreaks twocolumn indent noindent]).any?
      return []
    end
    blocks
  end

  def render_blocks(node, ctx = {}, except: [])
    blocks = []
    node.element_children.each do |child|
      next if except.include?(child.name)
      blocks.concat(render_block(child, ctx))
    end
    flush_gloss(blocks)
    blocks
  end

  def maybe_block_anchor(node, blocks)
    id = node['id']
    return blocks unless id && !@structural_anchor_done&.include?(node.path)
    dest = @dest_by_id[id]
    return blocks unless dest && dest[:name] && dest[:name] == id.downcase
    return blocks unless emit_anchor?(dest[:file], dest[:name])
    return blocks if %w[chapter appendix section example mediaobject].include?(node.name)
    [anchor_tag(dest[:name])] + blocks
  end

  def render_block(node, ctx = {})
    return [] if node.comment? || node.text?
    @stats[node.name] += 1
    # A pending gloss alignment belongs to its own position: every other
    # block flushes it first, so it can never drift past a paragraph, a
    # heading, or into the next catalogue entry.
    prefix = []
    flush_gloss(prefix) unless %w[interlinear-gloss interlinear-gloss-itemized].include?(node.name)
    blocks = prefix + render_block_inner(node, ctx)
    maybe_block_anchor(node, blocks)
  end

  def render_block_inner(node, ctx = {})
    case node.name
    when 'para', 'simpara'
      render_para(node, ctx)
    when 'title', 'indexterm', 'anchor', 'guibutton', 'colgroup'
      []
    when 'section'
      render_section(node, ctx)
    when 'bridgehead'
      render_bridgehead(node, ctx)
    when 'example'
      render_example(node, ctx)
    when 'interlinear-gloss', 'interlinear-gloss-itemized'
      blocks = []
      render_gloss_group(node, blocks)
      blocks
    when 'pronunciation', 'compound-cmavo', 'lojbanization', 'lujvo-making'
      render_example_family(node, ctx)
    when 'mediaobject'
      render_media(node)
    when 'itemizedlist', 'orderedlist'
      [render_list(node, ctx)]
    when 'variablelist'
      render_variablelist(node, ctx)
    when 'simplelist'
      render_simplelist(node, ctx)
    when 'informaltable', 'table'
      render_table(node, ctx)
    when 'cmavo-list'
      render_cmavo_list(node, ctx)
    when 'blockquote'
      inner = render_blocks(node, ctx)
      inner.map { |b| b.lines.map { |l| l.chomp.empty? ? '>' : "> #{l.chomp}" }.join("\n") }
    when 'definition'
      body = clean_inline(inline_children(node, ctx))
      return [] if body.empty?
      ctx[:in_cell] ? [body] : ["> **Definition** #{body}"]
    when 'grammar-template'
      render_template(node, ctx)
    when 'dbmath'
      [textual_math(node, ctx)]
    when 'mmlmath'
      [fence('math', mathml_tex(node).strip)]
    when 'literallayout'
      text = node.text
      lines = text.lines.map(&:chomp)
      lines.shift while lines.first && lines.first.strip.empty?
      lines.pop while lines.last && lines.last.strip.empty?
      indent = lines.reject { |l| l.strip.empty? }.map { |l| l[/\A */].length }.min || 0
      [fence('text', lines.map { |l| l[indent..] || '' }.join("\n"))]
    when 'jbophrase'
      rendered = lojban_render(node, ctx)
      rendered.empty? ? [] : ["#{validity_prefix(node)}#{rendered}"]
    when 'jbo'
      rendered = lojban_render(node, ctx)
      rendered.empty? ? [] : [rendered]
    when 'natlang'
      text = clean_inline(inline_children(node, ctx))
      text.empty? ? [] : ["> #{text}"]
    when *LOJBAN_INLINE, 'phrase', 'foreignphrase', 'emphasis', 'quote', 'xref', 'link',
         'glossterm', 'filename', 'citetitle', 'place', 'dbinlinemath', 'mmlinlinemath', 'math'
      text = clean_inline(inline_node(node, ctx))
      text.empty? ? [] : [protect_line_start(text)]
    else
      fail_at(node, "unsupported block element #{node.name}")
    end
  end

  def render_template(node, ctx)
    # A template with links keeps its inline markup; a literal template
    # becomes a code span. In cells and members there is no added label.
    list = node.at_xpath('./itemizedlist | ./orderedlist')
    if list && !ctx[:in_cell]
      lines = ['> **Pattern**']
      list.xpath('./listitem').each do |li|
        lines << "> - #{code_span(plain(li))}"
      end
      return [lines.join("\n")]
    end
    has_link = !node.at_xpath('.//link | .//xref').nil?
    if has_link
      body = clean_inline(inline_children(node, ctx))
      return [] if body.empty?
      return [body] if ctx[:in_cell]
      ["> **Pattern** #{body}"]
    else
      raw = plain(node)
      return [] if raw.empty?
      if ctx[:in_cell]
        [code_span(raw, in_cell: true)]
      else
        ["> **Pattern** #{code_span(raw)}"]
      end
    end
  end

  def heading_level_for_section(node)
    depth = node.ancestors.count { |a| a.name == 'section' }
    depth + 2
  end

  def visible_title(node)
    title = node.at_xpath('./title')
    return '' unless title
    copy = title.dup
    copy.xpath('.//anchor | .//indexterm').remove
    clean_inline(inline_children(copy, {}))
  end

  def render_section(node, ctx)
    blocks = []
    level = heading_level_for_section(node)
    name = node['id']&.downcase
    blocks << anchor_tag(name) if name
    blocks << "#{'#' * level} #{@numbers[node.path]}. #{visible_title(node)}"
    node.element_children.each do |child|
      next if child.name == 'title'
      blocks.concat(render_block(child, ctx))
    end
    flush_gloss(blocks)
    blocks
  end

  def render_bridgehead(node, ctx)
    blocks = []
    level = heading_level_for_section(node.parent) + 1
    level = 3 if node.parent.nil? || node.parent.name != 'section'
    anchor = node.at_xpath('./anchor')
    name = node['id']&.downcase || anchor&.[]('id')&.downcase
    blocks << anchor_tag(name) if name && emit_anchor?(@current_file, name)
    copy = node.dup
    copy.xpath('./anchor').remove
    text = clean_inline(inline_children(copy, ctx))
    blocks << "#{'#' * level} #{text}"
    blocks
  end

  def render_list(node, ctx)
    ordered = node.name == 'orderedlist'
    items = node.xpath('./listitem')
    lines = []
    items.each_with_index do |li, idx|
      marker = ordered ? "#{idx + 1}. " : '- '
      item_blocks = []
      li.element_children.each { |c| item_blocks.concat(render_block(c, ctx)) }
      if li.element_children.empty?
        text = clean_inline(inline_children(li, ctx))
        item_blocks = [text] unless text.empty?
      end
      indent = ' ' * marker.length
      if item_blocks.empty?
        lines << marker.rstrip
      else
        first = item_blocks.first
        first_lines = first.lines.map(&:chomp)
        lines << "#{marker}#{first_lines.first}"
        first_lines[1..].each { |l| lines << "#{indent}#{l}" }
        item_blocks[1..].each do |b|
          lines << ''
          b.lines.each { |l| lines << "#{indent}#{l.chomp}" }
        end
      end
    end
    lines.join("\n")
  end

  def render_simplelist(node, ctx)
    members = node.xpath('./member')
    if node['type'] == 'inline'
      text = members.map { |m| clean_inline(inline_children(m, ctx)) }.join(', ')
      return text.empty? ? [] : [text]
    end
    if ctx[:in_cell]
      return [members.map { |m| clean_inline(inline_children(m, ctx.merge(in_cell: true))) }.join('<br>')]
    end
    columns = [node['columns'].to_i, 1].max
    if columns == 1
      return [members.map { |m| "- #{clean_inline(inline_children(m, ctx))}" }.join("\n")]
    end
    rows_count = (members.size.to_f / columns).ceil
    grid = Array.new(rows_count) { Array.new(columns, '') }
    members.each_with_index do |m, i|
      x, y = node['type'] == 'horiz' ? [i % columns, i / columns] : [i / rows_count, i % rows_count]
      grid[y][x] = clean_inline(inline_children(m, ctx.merge(in_cell: true)))
    end
    [plain_table(Array.new(columns, ''), grid)]
  end

  def render_media(node)
    image = node.at_xpath('./imageobject/imagedata')
    fail_at(node, 'mediaobject without imagedata') unless image
    fileref = image['fileref']
    if (diagram = node.xpath('./textobject').find { |t| role?(t, 'text-diagram') })
      phrase = diagram.at_xpath('./phrase')
      fail_at(diagram, 'text-diagram textobject without phrase') unless phrase
      lines = phrase.text.lines.map { |l| l.chomp.gsub(/\s+\z/, '') }
      lines.shift while lines.first && lines.first.strip.empty?
      lines.pop while lines.last && lines.last.strip.empty?
      indent = lines.reject { |l| l.strip.empty? }.map { |l| l[/\A */].length }.min || 0
      return [fence('text', lines.map { |l| (l[indent..] || '').sub(/ +\z/, '') }.join("\n"))]
    end
    alt = plain(node.xpath('./textobject').find { |t| !role?(t, 'text-diagram') })
    @media_files << fileref unless @media_files.include?(fileref)
    anchor = ''
    id = node['id']
    if id && emit_anchor?(@current_file, id.downcase)
      anchor = anchor_tag(id.downcase)
    end
    # Chapter pictures are centered. The converter rounds the display
    # width to the nearest pixel, using the smaller of the natural
    # width, 528 px (60% of an assumed 880 px column) and the width at
    # 350 px tall. On narrower screens a picture can fill the column.
    # The anchor stays before the centered paragraph: inside it, the
    # anchor would sit at the baseline-aligned image's bottom, so a
    # caption link would scroll past most of the picture. The empty
    # paragraphs GitHub makes around this form are invisible.
    width = picture_display_width(node, fileref)
    escaped_alt = alt.gsub('&', '&amp;').gsub('"', '&quot;').gsub('<', '&lt;').gsub('>', '&gt;').gsub('$', '&#36;')
    ["#{anchor}<p align=\"center\"><img src=\"#{fileref}\" alt=\"#{escaped_alt}\" width=\"#{width}\"></p>"]
  end

  def picture_display_width(node, fileref)
    fail_at(node, "referenced picture is missing: #{fileref}") unless File.file?(fileref)
    header = File.binread(fileref, 24)
    unless header&.bytesize == 24 && header[0, 8] == "\x89PNG\r\n\x1A\n".b
      fail_at(node, "referenced picture is not a PNG: #{fileref}")
    end
    natural_width, natural_height = header[16, 8].unpack('N2')
    [natural_width, 528, 350.0 * natural_width / natural_height].min.round
  end

  # ---------- examples ----------

  # An example made only of natural-language paragraphs quotes them,
  # like the translation of a Lojban example. A paragraph qualifies when
  # it carries no place, definition, pattern, math, or block markup and
  # is not a place-structure line (a literal place token such as ka1).
  # The example converts as a whole or not at all, and examples with a
  # visible title are left alone.
  def natlang_sentence_para?(para)
    return false if role?(para, 'status-note')
    return false if para['lang'] && para['lang'] != 'en'
    descendants = para.xpath('.//*').map(&:name)
    return false if (descendants & %w[place definition grammar-template]).any?
    return false if (descendants & BLOCK_CHILDREN).any?
    return false if (descendants & %w[dbinlinemath mmlinlinemath math]).any?
    plain(para).scan(/\b[a-z]{1,3}\d+\b/).empty?
  end

  def render_example(node, ctx)
    flush = []
    blocks = []
    anchor = node.at_xpath('./title/anchor') || node.at_xpath('./title//anchor')
    name = anchor['id'].downcase
    blocks << "**Example #{@numbers[node.path]}** #{anchor_tag(name)}"
    title = node.at_xpath('./title')
    visible_title = ''
    if title
      copy = title.dup
      copy.xpath('.//anchor | .//indexterm').remove
      visible_title = clean_inline(inline_children(copy, ctx))
      blocks << visible_title unless visible_title.empty?
    end
    content = node.element_children.reject { |child| child.name == 'title' }
    quote_paras = visible_title.empty? && content.any? &&
                  content.all? { |child| child.name == 'para' && natlang_sentence_para?(child) }
    saved = @pending_alignment
    @pending_alignment = nil
    content.each do |child|
      if quote_paras
        render_para(child, ctx).each do |block|
          blocks << block.lines.map { |line| "> #{line.chomp}" }.join("\n")
        end
      else
        blocks.concat(render_block(child, ctx))
      end
    end
    flush_gloss(blocks)
    @pending_alignment = saved
    blocks
  end

  def render_example_family(node, ctx)
    blocks = []
    case node.name
    when 'pronunciation'
      node.element_children.each do |child|
        case child.name
        when 'jbo'
          rendered = lojban_render(child, ctx)
          blocks << rendered unless rendered.empty?
        when 'ipa'
          blocks << code_span(inline_children(child, ctx.merge(code_text: true)).strip)
        when 'comment'
          inner = clean_inline(inline_children(child, ctx))
          blocks << "_#{inner}_" unless inner.empty?
        when 'natlang'
          inner = clean_inline(inline_children(child, ctx))
          blocks << "> #{inner}" unless inner.empty?
        else
          blocks.concat(render_block(child, ctx))
        end
      end
    when 'compound-cmavo'
      node.element_children.each do |child|
        fail_at(child, "unsupported compound-cmavo child #{child.name}") unless child.name == 'jbo'
        rendered = lojban_render(child, ctx)
        blocks << rendered unless rendered.empty?
      end
    when 'lojbanization'
      node.element_children.each do |child|
        case child.name
        when 'natlang'
          inner = lojbanization_line(child, ctx)
          blocks << "> #{inner}" unless inner.strip.empty?
        when 'jbo'
          inner = lojbanization_line(child, ctx, lojban: true)
          blocks << inner unless inner.strip.empty?
        else
          blocks.concat(render_block(child, ctx))
        end
      end
    when 'lujvo-making'
      node.element_children.each do |child|
        case child.name
        when 'jbo'
          rendered = lojban_render(child, ctx)
          blocks << rendered unless rendered.empty?
        when 'veljvo'
          rendered = lojban_render(child, ctx)
          blocks << "from #{rendered}" unless rendered.empty?
        when 'gloss'
          inner = clean_inline(inline_children(child, ctx))
          blocks << "**#{inner}**" unless inner.empty?
        when 'natlang'
          inner = clean_inline(inline_children(child, ctx))
          blocks << "> #{inner}" unless inner.empty?
        when 'rafsi'
          rendered = lojban_render(child, ctx)
          blocks << rendered unless rendered.empty?
        when 'score'
          math_node = child.at_xpath('./dbinlinemath') || child
          blocks << textual_math(math_node, ctx)
        else
          blocks.concat(render_block(child, ctx))
        end
      end
    end
    blocks
  end

  # Lojbanization lines keep embedded comments outside the language span.
  def lojbanization_line(node, ctx, lojban: false)
    parts = []
    node.children.each do |child|
      if child.element? && child.name == 'comment'
        inner = clean_inline(inline_children(child, ctx))
        parts << "_#{inner}_" unless inner.empty?
      else
        parts << inline_node(child, ctx)
      end
    end
    return lojban_render(node, ctx) if lojban
    parts.join.gsub(/\s+/, ' ').strip
  end

  # ---------- tables ----------

  # Cell content renders in document order with the ordinary inline
  # renderer, so text between inline elements survives. Only genuinely
  # stacked content (separate paragraphs, simple-list members, other
  # blocks) earns a <br>.
  def render_cell(cell)
    inner_ctx = {in_cell: true}
    segments = []
    buffer = +''
    flush_buffer = lambda do
      text = clean_inline(buffer)
      segments << text unless text.empty?
      buffer = +''
    end
    cell.children.each do |child|
      if child.element? && %w[para simpara].include?(child.name)
        flush_buffer.call
        text = clean_inline(inline_children(child, inner_ctx))
        segments << text unless text.empty?
      elsif child.element? && child.name == 'simplelist' && child['type'] != 'inline'
        flush_buffer.call
        segments << child.xpath('./member').map { |m| clean_inline(inline_children(m, inner_ctx)) }.reject(&:empty?).join('<br>')
      elsif child.element? && BLOCK_CHILDREN.include?(child.name)
        flush_buffer.call
        rendered = render_block(child, inner_ctx).map { |b| b.gsub(/\n+/, '<br>') }.reject(&:empty?)
        segments.concat(rendered)
      else
        buffer << inline_node(child, inner_ctx)
      end
    end
    flush_buffer.call
    result = segments.reject { |s| s.nil? || s.empty? }.join('<br>')
    lang = cell['lang']
    if lang == 'jbo' && !result.empty? && !result.match?(/[*_`<\[]/)
      result = code_span(result, in_cell: true)
    end
    result
  end

  def table_rows(node)
    rows = []
    header = nil
    add = lambda do |tr, is_header|
      cells = []
      x = 0
      width_hint = tr.element_children.sum { |c| c['colspan'].to_s == '0' ? 1 : [c['colspan'].to_i, 1].max }
      tr.element_children.each do |cell|
        fail_at(cell, 'rowspan is not used in this book') if cell['rowspan'].to_i > 1
        span = cell['colspan'].to_s == '0' ? 0 : [cell['colspan'].to_i, 1].max
        content = render_cell(cell)
        if span.zero?
          cells << content
          cells << '' # at least one following covered position; width fixup below
          x += 2
        else
          cells << content
          (span - 1).times { cells << '' }
          x += span
        end
      end
      is_header ? (header = cells) : (rows << cells)
    end
    node.xpath('./thead/tr').each { |tr| add.call(tr, true) }
    body_rows = node.xpath('./tr | ./tbody/tr | ./tfoot/tr')
    # A leading row holding one colspan="0" language label is the header.
    first = body_rows.first
    if header.nil? && first && first.element_children.size == 1 &&
       first.element_children.first['colspan'].to_s == '0'
      add.call(first, true)
      body_rows = body_rows[1..]
    end
    body_rows.each { |tr| add.call(tr, false) }
    width = ([header].compact + rows).map(&:size).max || 0
    # colspan="0" spans to the table edge: covered cells are already empty
    # and short rows are padded to the common width by plain_table.
    header ||= Array.new(width, '')
    [header, rows]
  end

  def render_table(node, ctx)
    # Section 1.7 picture captions: flatten the outer table.
    section = node.ancestors.find { |a| a.name == 'section' }
    if section && section['id'] == 'section-captions'
      blocks = []
      node.xpath('./tr | ./tbody/tr').each do |tr|
        cells = tr.element_children
        next if cells.size < 2
        label = clean_inline(inline_children(cells[0], ctx))
        blocks << "**#{label}**"
        cells[1].element_children.each do |child|
          if child.name == 'para'
            blocks.concat(render_para(child, ctx))
          else
            blocks.concat(render_block(child, ctx))
          end
        end
        flush_gloss(blocks)
      end
      return blocks
    end
    # A table whose cells hold cmavo lists (section 18.2): one combined list.
    if !node.at_xpath('.//cmavo-list').nil?
      lists = node.xpath('.//cmavo-list')
      if lists.size >= 1 && node.xpath('.//example').empty?
        combined_rows = []
        header = nil
        lists.each do |list|
          h, r = cmavo_rows(list)
          header ||= h
          fail_at(list, 'nested cmavo lists have different columns') unless h == header
          combined_rows.concat(r)
        end
        return [plain_table(header, combined_rows)]
      end
    end
    blocks = []
    if node.name == 'table'
      caption = node.at_xpath('./caption')
      title = node.at_xpath('./title')
      caption_text = clean_inline(inline_children(caption || title, ctx)) if caption || title
      num = @numbers[node.path]
      anchor = @table_anchor[node.path]
      label = +"**Table #{num}.**"
      label << " #{caption_text}" if caption_text && !caption_text.empty?
      label << " #{anchor_tag(anchor)}"
      blocks << label
    end
    header, rows = table_rows(node)
    blocks << plain_table(header, rows)
    blocks
  end

  CMAVO_HEADINGS = {
    'cmavo' => 'cmavo', 'pseudo-cmavo' => 'cmavo', 'selmaho' => "selma'o",
    'series' => 'series', 'gismu' => 'gismu', 'rafsi' => 'rafsi', 'rafsi-group' => 'rafsi'
  }.freeze

  def cmavo_heading(child)
    case child.name
    when 'description'
      role = child['role'].to_s.split.first
      {'direction' => 'direction', 'movement' => 'movement',
       'place-structure' => 'place structure'}[role] || 'meaning'
    when 'attitudinal-scale'
      child['point'].to_s
    when 'modal-place'
      child['se'] ? child['se'].to_s : 'plain'
    else
      CMAVO_HEADINGS.fetch(child.name) { fail_at(child, "unsupported cmavo entry child #{child.name}") }
    end
  end

  def cmavo_cell(child)
    case child.name
    when 'rafsi-group'
      # Members keep their own marks; the group's punctuation stays outside.
      clean_inline(inline_children(child, {in_cell: true}))
    when 'cmavo', 'pseudo-cmavo', 'gismu', 'rafsi'
      lojban_render(child, {in_cell: true})
    when 'selmaho'
      plain(child)
    else
      clean_inline(inline_children(child, {in_cell: true}))
    end
  end

  # Returns [header, rows, long_paragraphs].
  def cmavo_rows(node)
    head = node.at_xpath('./cmavo-list-head')
    entries = node.xpath('./cmavo-entry')
    long_paras = []
    data_entries = []
    entries.each do |entry|
      kids = entry.element_children
      if kids.size == 1 && kids[0].name == 'description' && role?(kids[0], 'long')
        long_paras << clean_inline(inline_children(kids[0], {}))
      else
        data_entries << entry
      end
    end
    if head
      header = head.element_children.map { |td| clean_inline(inline_children(td, {in_cell: true})) }
      rows = data_entries.map do |entry|
        entry.element_children.map { |c| cmavo_cell(c) }
      end
      return [header, rows, long_paras]
    end
    # Column identity = heading + occurrence within the row.
    per_entry = data_entries.map do |entry|
      counts = Hash.new(0)
      entry.element_children.map do |child|
        h = cmavo_heading(child)
        counts[h] += 1
        {heading: h, occ: counts[h], value: cmavo_cell(child)}
      end
    end
    max_occ = Hash.new(0)
    per_entry.each { |row| row.each { |c| max_occ[c[:heading]] = [max_occ[c[:heading]], c[:occ]].max } }
    columns = [] # [{heading:, occ:, label:}]
    scale_order = %w[sai cu'i nai]
    per_entry.each do |row|
      row.each do |c|
        key = [c[:heading], c[:occ]]
        next if columns.any? { |col| [col[:heading], col[:occ]] == key }
        col = {heading: c[:heading], occ: c[:occ]}
        # Insert missing scale points in sai, cu'i, nai order.
        if scale_order.include?(c[:heading])
          pos = columns.rindex { |col2| scale_order.include?(col2[:heading]) }
          ins = columns.index { |col2| scale_order.include?(col2[:heading]) && scale_order.index(col2[:heading]) > scale_order.index(c[:heading]) }
          if ins then columns.insert(ins, col)
          elsif pos then columns.insert(pos + 1, col)
          else columns << col
          end
        else
          columns << col
        end
      end
    end
    columns.each do |col|
      col[:label] = max_occ[col[:heading]] > 1 ? "#{col[:heading]} #{col[:occ]}" : col[:heading]
    end
    header = columns.map { |c| c[:label] }
    rows = per_entry.map do |row|
      values = {}
      row.each { |c| values[[c[:heading], c[:occ]]] = c[:value] }
      columns.map { |col| values[[col[:heading], col[:occ]]] || '' }
    end
    [header, rows, long_paras]
  end

  def render_cmavo_list(node, ctx)
    blocks = []
    title = node.at_xpath('./title')
    if title
      num = @numbers[node.path]
      anchor = @table_anchor[node.path]
      caption_text = clean_inline(inline_children(title, ctx))
      label = +"**Table #{num}.**"
      label << " #{caption_text}" unless caption_text.empty?
      label << " #{anchor_tag(anchor)}"
      blocks << label
    end
    header, rows, long_paras = cmavo_rows(node)
    # A description-only list has no table: emit just its paragraphs.
    table = plain_table(header, rows)
    blocks << table unless table.empty?
    long_paras.each { |p| blocks << p unless p.empty? }
    blocks
  end

  # ---------- variable lists, PEG, EBNF, cross-reference ----------

  def under_section?(node, id)
    node.ancestors.any? { |a| a.name == 'section' && a['id'] == id }
  end

  def render_variablelist(node, ctx)
    return render_cross_reference(node) if under_section?(node, 'section-cross-reference')
    return render_peg_list(node) if under_section?(node, 'section-peg-grammar')
    return render_ebnf_list(node) if under_section?(node, 'section-EBNF')
    blocks = []
    node.xpath('./varlistentry').each do |entry|
      term = entry.at_xpath('./term')
      term_text = clean_inline(inline_children(term, ctx)) if term
      blocks << "**#{term_text}**" if term_text && !term_text.empty?
      listitem = entry.at_xpath('./listitem')
      if listitem
        listitem.element_children.each { |c| blocks.concat(render_block(c, ctx)) }
        if listitem.element_children.empty?
          text = clean_inline(inline_children(listitem, ctx))
          blocks << protect_line_start(text) unless text.empty?
        end
      end
    end
    blocks
  end

  def render_peg_list(node)
    rules = node.xpath('./varlistentry').map do |entry|
      term = plain(entry.at_xpath('./term'))
      para = entry.at_xpath('./listitem/para') || entry.at_xpath('./listitem')
      directive = nil
      body_parts = []
      para.children.each do |child|
        if child.element? && child.name == 'emphasis' && plain(child).start_with?('#:')
          directive = plain(child)
        elsif child.text?
          body_parts << child.text.gsub(/\s+/, ' ')
        elsif child.element?
          body_parts << plain(child)
        end
      end
      body = body_parts.join.gsub(/\s+/, ' ').strip
      {rule: "#{term} #{body}".strip, directive: directive}
    end
    blocks = []
    run = []
    flush = lambda do
      blocks << fence('text', run.join("\n")) unless run.empty?
      run = []
    end
    rules.each do |r|
      if r[:directive]
        flush.call
        blocks << "#{code_span(r[:rule])} _#{r[:directive]}_"
      else
        run << r[:rule]
      end
    end
    flush.call
    blocks
  end

  def parse_ebnf_rules
    return @ebnf_rules if @ebnf_rules
    section = @document.at_xpath("//section[@id='section-EBNF']")
    fail_at(section, 'EBNF section missing') unless section
    @ebnf_rules = section.xpath('.//varlistentry').map do |entry|
      term = entry.at_xpath('./term')
      body_node = entry.at_xpath('./listitem')
      sub = term.at_xpath('./subscript')
      num = sub ? plain(sub) : nil
      term_copy = term.dup
      term_copy.xpath('.//anchor | .//subscript').remove
      name = plain(term_copy).sub(/\s*=\z/, '').strip
      body = plain(body_node)
      {name: name, num: num, body: body, entry: entry}
    end
  end

  def render_ebnf_list(node)
    blocks = []
    node.xpath('./varlistentry').each do |entry|
      rule = parse_ebnf_rules.find { |r| r[:entry].path == entry.path }
      fail_at(entry, 'unparsed EBNF entry') unless rule
      if rule[:num]
        blocks << "**Rule #{rule[:num]}** #{anchor_tag("cll_bnf-#{rule[:num]}")} #{code_span("#{rule[:name]} = #{rule[:body]}")}"
      else
        blocks << "#{code_span("#{rule[:name]} =")} “#{rule[:body]}”"
      end
    end
    blocks
  end

  def render_cross_reference(node)
    rules = parse_ebnf_rules
    numbered = rules.select { |r| r[:num] }
    fail_at(node, 'no numbered EBNF rules') if numbered.empty?
    refs = Hash.new { |h, k| h[k] = [] }
    numbered.each do |rule|
      tokens = rule[:body].scan(/[A-Za-z][A-Za-z0-9'-]*/).uniq
      tokens.each { |tok| refs[tok] << rule }
    end
    keys = refs.keys.sort
    generated = keys.map do |key|
      referring = refs[key].sort_by { |r| "#{r[:name]}=" }
      [key, referring.map { |r| r[:num].to_i }]
    end
    # Verify against the printed source list.
    source = node.xpath('./varlistentry').map do |entry|
      key = plain(entry.at_xpath('./term'))
      nums = entry.xpath('.//xref').map { |x| x['linkend'].sub('cll_bnf-', '').to_i }
      [key, nums]
    end
    if source != generated
      diff = (0...[source.size, generated.size].max).find { |i| source[i] != generated[i] }
      raise GfmError, "generated cross-reference differs from the printed list at entry #{diff}: " \
        "source=#{source[diff].inspect} generated=#{generated[diff].inspect} " \
        "(counts source=#{source.size} generated=#{generated.size})"
    end
    rows = generated.map do |key, nums|
      links = nums.map { |n| "[#{n}](#cll_bnf-#{n})" }.join(', ')
      [code_span(key, in_cell: true), links]
    end
    [plain_table(['Name', 'Rules that refer to it'], rows)]
  end

  # ---------- glossary and indexes ----------

  def render_glossary(head_lines)
    blocks = []
    glossary = @document.at_xpath('/book/glossary')
    fail_at(@document.root, 'glossary missing') unless glossary
    glossary.xpath('./para').each { |p| blocks.concat(render_para(p)) }
    @current_file = 'glossary.md'
    glossary.xpath('./glossdiv').each do |div|
      letter = plain(div.at_xpath('./title'))
      blocks << "## #{letter}"
      div.xpath('./glossentry').each do |entry|
        term_node = entry.at_xpath('./glossterm')
        term = plain(term_node)
        glossdef = entry.at_xpath('./glossdef')
        paras = glossdef.xpath('./para').map do |p|
          clean_inline(inline_children(p, {}))
        end.reject(&:empty?)
        # The headword is code when the source marks the term as
        # Lojban, as every glossterm in the book does; a term marked
        # with another language stays bold plain text.
        headword = if term_node['lang'].to_s == 'jbo'
                     "**#{code_span(term)}**"
                   else
                     "**#{escape_text(term)}**"
                   end
        if paras.empty?
          blocks << headword
        else
          blocks << "#{headword} #{paras.first}"
          paras[1..].each { |p| blocks << protect_line_start(p) }
        end
      end
    end
    assemble_file('glossary.md', '# Lojban Words Glossary', nil, blocks)
  end

  def location_label(processed_node)
    owner = processed_node.ancestors.find { |a| %w[section chapter appendix].include?(a.name) && a['id'] } ||
            processed_node.at_xpath('ancestor::*[@id][1]')
    return nil unless owner
    dest = @dest_by_id[owner['id']]
    return nil unless dest
    # Map owner id to the merged node for its number.
    merged = @by_id[owner['id']]
    return nil unless merged
    merged_owner = if %w[section chapter appendix].include?(merged.name)
                     merged
                   else
                     merged.ancestors.find { |a| %w[section chapter appendix].include?(a.name) } || merged
                   end
    dest = @dest_by_id[merged_owner['id']] if merged_owner['id']
    return nil unless dest
    num = @numbers[merged_owner.path]
    label = if merged_owner.name == 'section'
              num
            elsif merged_owner.name == 'chapter'
              "Chapter #{num}"
            elsif merged_owner.name == 'appendix'
              "Appendix #{num}"
            end
    return nil unless label
    order = @order_of[merged_owner.path] || 0
    {label: label, file: dest[:file], name: dest[:name], order: order}
  end

  # What is Lojban in an index part comes from the part's own markup,
  # as in the chapters: a part the source marks as Lojban (its language
  # or a valsi/jbophrase role) is one code span; inside any other part,
  # only the runs the source marks as Lojban take code spans and the
  # rest stays plain prose. The preprocessed DocBook marks every
  # word-index primary one way or the other (a generated term carries
  # role="valsi" with the language; a hand-written English primary
  # carries xml:lang="en"), so the index type alone never decides.
  def index_part_jbo?(node)
    node['lang'].to_s == 'jbo' || role?(node, 'valsi', 'jbophrase') ||
      lojban_element?(node)
  end

  def render_index_part(node)
    return code_span(plain(node)) if index_part_jbo?(node)
    rendered = node.children.map do |child|
      if child.text? || child.type == Nokogiri::XML::Node::ENTITY_REF_NODE
        escape_text(child.text.gsub(/\s+/, ' ')).gsub('[', '\\[').gsub(']', '\\]')
      elsif child.element?
        render_index_part(child)
      else
        ''
      end
    end
    rendered.join.gsub(/\s+/, ' ').strip
  end

  def render_index(type, stem, heading)
    entries = {} # path-array => {locations: [], see: nil}
    rendered_by_parts = {} # path-array => rendered path parts
    order_seen = 0
    @processed.xpath('//indexterm').each do |node|
      next unless node['type'] == type
      next if node.ancestors.any? { |a| role?(a, 'display-none') || a.name == 'guibutton' }
      part_nodes = %w[primary secondary tertiary].filter_map do |nm|
        node.at_xpath("./#{nm}")
      end
      parts = part_nodes.map { |child| plain(child) }
      next if parts.empty?
      rendered_by_parts[parts] ||= part_nodes.map { |child| render_index_part(child) }
      entry = (entries[parts] ||= {locations: [], seen: {}, see: nil})
      see_node = node.at_xpath('./see')
      entry[:see] = render_index_part(see_node) if see_node
      seealso_node = node.at_xpath('./seealso')
      entry[:seealso] = render_index_part(seealso_node) if seealso_node
      loc = location_label(node)
      next unless loc
      key = "#{loc[:file]}##{loc[:name]}"
      unless entry[:seen][key]
        entry[:seen][key] = true
        entry[:locations] << loc
      end
    end
    sorted = entries.sort_by do |parts, _|
      [parts.map { |p| p.downcase }, parts]
    end
    lines = sorted.map do |parts, entry|
      path = rendered_by_parts[parts].join(' › ')
      if entry[:see]
        "- #{path} — see #{entry[:see]}"
      else
        locs = entry[:locations].sort_by { |l| l[:order] }
        loc_text = locs.map do |l|
          href = l[:name] ? "#{l[:file]}##{l[:name]}" : l[:file]
          "[#{l[:label]}](#{href})"
        end.join(', ')
        line = "- #{path} — #{loc_text}"
        line += "; see also #{entry[:seealso]}" if entry[:seealso]
        line
      end
    end
    @current_file = "#{stem}.md"
    assemble_file("#{stem}.md", "# #{heading}", nil, [lines.join("\n")])
  end

  # ---------- file assembly ----------

  def assemble_file(filename, h1, anchor_name, blocks)
    parts = []
    parts << anchor_tag(anchor_name) if anchor_name
    parts << h1
    parts << running_head
    parts.concat(blocks.reject { |b| b.nil? || b.strip.empty? })
    stem = filename.sub(/\.md\z/, '')
    idx = READING_ORDER.index(stem)
    if idx
      nav = []
      nav << "[Previous](#{READING_ORDER[idx - 1]}.md)" if idx > 0
      nav << '[Contents](README.md)'
      nav << "[Next](#{READING_ORDER[idx + 1]}.md)" if idx < READING_ORDER.size - 1
      parts << nav.join(' · ')
    end
    text = parts.join("\n\n")
    # Padded table rows end with a pipe, never with spaces, so stripping
    # trailing whitespace cannot disturb their alignment.
    text = text.gsub(/[ \t]+$/, '')
    "#{text}\n"
  end

  def render_component(comp)
    node = comp[:node]
    stem = comp[:stem]
    @current_file = "#{stem}.md"
    @pending_alignment = nil
    kind = node.name == 'chapter' ? "Chapter #{comp[:label]}" : "Appendix #{comp[:label]}"
    h1 = "# #{kind}. #{visible_title(node)}"
    blocks = []
    node.element_children.each do |child|
      next if child.name == 'title'
      blocks.concat(render_block(child))
    end
    flush_gloss(blocks)
    assemble_file(@current_file, h1, node['id']&.downcase, blocks)
  end

  def section_by_number(number)
    @document.xpath('//section').find { |s| @numbers[s.path] == number }
  end

  def render_readme(files_toc)
    parts = []
    parts << "# #{book_title}"
    subtitle = info_field('subtitle')
    parts << escape_text(subtitle) unless subtitle.empty?
    author = @document.xpath('/book/info/author/personname/*').map { |n| plain(n) }.join(' ').strip
    parts << escape_text(author) unless author.empty?
    @document.xpath('/book/info/othercredit/orgname').each do |org|
      next if role?(org, 'publication-notice')
      text = plain(org)
      parts << escape_text(text) unless text.empty?
    end
    release = @document.at_xpath('/book/info/releaseinfo')
    release_text = +''
    release&.children&.each do |child|
      if child.text?
        release_text << child.text.gsub(/\s+/, '')
      elsif child.element?
        release_text << plain(child) unless role?(child, 'release-separator')
        release_text << child.text if role?(child, 'release-separator')
      end
    end
    parts << escape_text(release_text.strip) unless release_text.strip.empty?
    notice = @document.at_xpath("/book/info/othercredit/orgname[contains(concat(' ', normalize-space(@role), ' '), ' publication-notice ')]")
    if notice
      copy = notice.dup
      disclaimer_node = copy.at_xpath("./phrase[contains(concat(' ', normalize-space(@role), ' '), ' publication-disclaimer ')]")
      disclaimer = disclaimer_node ? plain(disclaimer_node) : ''
      disclaimer_node&.remove
      notice_text = plain(copy)
      parts << escape_text(notice_text) unless notice_text.empty?
      parts << escape_text(disclaimer) unless disclaimer.empty?
    end
    credits = section_by_number('1.5')
    copyright = section_by_number('1.8')
    credits_href = credits ? "01.md##{credits['id'].downcase}" : '01.md'
    copyright_href = copyright ? "01.md##{copyright['id'].downcase}" : '01.md'
    parts << "[Credits](#{credits_href}) · [Copyright and licenses](#{copyright_href})"
    parts << anchor_tag('reading-key')
    parts << <<~KEY.chomp
      ## Reading this edition

      - In the raw text, backquotes mark `Lojban` and underscores mark _italics_. Double asterisks mark **bold**. Backquotes also mark IPA in square brackets, grammar rules and formulas, as the printed book's own fonts do.
      - Spaces align the columns of each gloss table in the raw file. Read down each column from the Lojban to its literal translation in plain text. The printed book uses italics for Lojban and bold for the literal translation, as described in [Section 1.3](01.md#section-conventions). In this edition, bold code marks an emphasized Lojban word or a chapter 2 predicate. A column can hold a whole phrase. Square brackets around a Lojban particle show that it can be left out. A translation follows in a block quote when the book gives one.
      - † means invalid in the use shown. ‡ marks a doubtful, unusual or experimental use. A whole line carries the label **[invalid here]** or **[iffy]**. The surrounding text explains the intended reading.
      - Follow a status label to the [guide to rule status](a03.md#status-legend).
      - Search the [glossary](glossary.md) for a headword in bold code at the start of a line, for example `` **`klama`** ``. The [word index](index-words.md) and [general index](index-general.md) link to sections.
      - Image descriptions appear in the Markdown. The alternative text for Zbalermorna images lists the characters' Unicode numbers.
    KEY
    parts << '## Contents'
    parts << files_toc.join("\n")
    text = parts.join("\n\n")
    "#{text.gsub(/[ \t]+$/, '')}\n"
  end

  def toc_entries
    lines = []
    @components.each do |comp|
      node = comp[:node]
      kind = node.name == 'chapter' ? "Chapter #{comp[:label]}" : "Appendix #{comp[:label]}"
      title = plain(node.at_xpath('./title')).gsub('[', '\\[').gsub(']', '\\]')
      lines << "- [#{kind}. #{title}](#{comp[:stem]}.md##{node['id'].downcase})"
      append_toc_sections(node, comp[:stem], 1, lines)
    end
    lines << '- [Lojban Words Glossary](glossary.md)'
    lines << '- [Lojban Words Index](index-words.md)'
    lines << '- [General Index](index-general.md)'
    lines
  end

  def append_toc_sections(parent, stem, depth, lines)
    parent.xpath('./section').each do |sec|
      title = plain(sec.at_xpath('./title')).gsub('[', '\\[').gsub(']', '\\]')
      lines << "#{'  ' * depth}- [#{@numbers[sec.path]}. #{title}](#{stem}.md##{sec['id'].downcase})"
      append_toc_sections(sec, stem, depth + 1, lines)
    end
  end

  def convert(outdir)
    FileUtils.mkdir_p(outdir)
    outputs = {}
    @components.each do |comp|
      text = render_component(comp)
      outputs["#{comp[:stem]}.md"] = text
    end
    outputs['glossary.md'] = render_glossary(nil) if @document.at_xpath('/book/glossary')
    index_types = @document.xpath('/book/index').map { |n| [n['type'], plain(n.at_xpath('./title'))] }
    stem_for = {'lojban-word' => 'index-words', 'general' => 'index-general'}
    index_types.each do |type, title|
      stem = stem_for[type]
      raise GfmError, "unexpected index type #{type.inspect}" unless stem
      outputs["#{stem}.md"] = render_index(type, stem, title)
    end
    @current_file = 'README.md'
    outputs['README.md'] = render_readme(toc_entries)

    outputs.each do |name, text|
      File.write(File.join(outdir, name), text)
      @manifest['files'] << {'name' => name, 'bytes' => text.bytesize}
    end
    @manifest['media'] = @media_files.sort
    outputs
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: #{$PROGRAM_NAME} MERGED.xml PROCESSED.xml OUTDIR MANIFEST.json ZBALE.txt" unless ARGV.size == 5
  merged, processed, outdir, manifest_path, zbale_path = ARGV
  begin
    converter = DocBookGfm.new(merged, processed)
    converter.convert(outdir)
    File.write(manifest_path, JSON.pretty_generate(converter.manifest))
    File.write(zbale_path, converter.zbalermorna_strings.join("\n") + "\n")
    converter.manifest['files'].each { |f| puts "gfm: #{f['name']} #{f['bytes']} bytes" }
    warn "GFM conversion stats: #{converter.stats.to_h.sort.to_h.to_json}"
  rescue GfmError => e
    warn "GFM conversion failed: #{e.message}"
    exit 1
  end
end
