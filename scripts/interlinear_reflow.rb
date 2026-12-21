# frozen_string_literal: true

# Interlinear examples that wrap to the screen width (issue #443).
#
# The shared HTML cleanup calls InterlinearReflow.transform! on each page of
# the online HTML and of the ePub, after HtmlTableSpans, and after the
# formatting of the page it calls InterlinearReflow.restructure!. The PDF
# recipes call neither. scripts/interlinear_reflow_css.rb then writes the
# style rules for the classes that the pages use.
#
# transform! does these things to each interlinear table with word rows
# (rows of class jbo or gloss):
#   - In the online HTML and in the main ePub, it joins the rows that
#     xml_preprocess.rb marked as continuation lines. In the table ePub
#     (edition epub_tables), it only removes the marker: a reader such as
#     Kindle scales a wide table down, so each printed line stays its own
#     table.
#   - It splits a table in which a jbo row follows a gloss row into one
#     table for each printed line (class rfs on each later part).
#   - It wraps the content of each word cell in span.c (div.c if the cell
#     holds paragraphs), breaks a cell text that is wider than the line
#     limit, and measures each cell in Linux Libertine.
#   - It writes the classes of the layout: rf, s, mM and the size classes on
#     the table, w, o, dR-A and eR-B on a word row, the width class, nN and
#     (in the ePub) bN on a word cell, x on another row, rfw on the wrapper,
#     online rfo on each div.informaltable or div.table around the wrapper,
#     and in the ePub rfe on each div.example around it.
# A table with content that the measuring code does not know stays plain.
#
# restructure! then replaces each table of the layout with a box of the
# class ix and the ARIA role table, without white space between its parts:
#   - Online: div.ix > div.r (role row) > span.k (role cell) > span.c. A
#     row of full width is div.x > div (role cell).
#   - ePub: table.ix > tbody > tr.r > td.k > span.c. The tbody holds every
#     row, so an XHTML parser and an HTML parser (which adds a tbody where
#     the markup has none) build the same tree. A Lojban row
#     with gloss rows after it starts with a hidden cell td.kr that spans
#     them, or, in a table with more than one Lojban row, the first word row
#     starts with one td.kr that spans all word rows. A row of full width is
#     tr.x > td with a colspan. Both ePub editions have the same markup.
#   - The ruby ePub (edition epub_ruby) is the table ePub in which each
#     example that ruby can hold is joined as in the main ePub and turned
#     into ruby paragraphs (join_for_ruby!, rubify!). The other examples
#     keep the boxes of the table ePub, one for each printed line.
# A word row has the class j (Lojban) or g (gloss), f on each word row but
# the last, and its room classes. A cell keeps its width class, nN and bN. The
# box keeps s, mM and the size classes. An empty cell holds span.z.
require 'nokogiri'

module InterlinearReflow
  # Every tunable number of the layout. The style rules and the build use
  # only these values.
  module Config
    # The longest text line of a word cell, in ch. A wider cell text gets
    # forced line breaks after a hyphen, a slash, a space or a no-break space.
    LINE_LIMIT_CH = 20.0
    # The safety margin on a measured column width (7 percent).
    WIDTH_MARGIN = 1.07
    # A column width is rounded up to a multiple of 0.1ch. The class wN
    # means N tenths of 1ch.
    WIDTH_STEPS_PER_CH = 10
    # The line height of a cell text, and the padding above and below it.
    LINE_HEIGHT_EM = 1.25
    TEXT_PADDING_EM = 0.2
    # The gap between two wrapped lines of an example.
    LINE_GAP_EM = 0.5
    # The left padding of a word cell, and its right padding with the rows
    # below each other. With the rows in one place, the right padding is 0.
    CELL_PADDING_EM = 0.4
    # The right padding of a word cell in an online box of one row (class
    # s). Its cells have no width class, and the cell text has
    # white-space: pre-wrap online, so the space at the end of the text
    # (0.25em in the book fonts) counts in the width of the cell. With it,
    # the gap is the 0.4em of the other cells.
    ONE_ROW_PADDING_EM = 0.15
    # The minimum width of the wrapper of an example.
    WRAPPER_MIN_WIDTH_EM = 3
    # The width half of the switch: a table that is narrower than
    # M ch + 2 * CELL_PADDING_EM + this many pixels has its rows below each
    # other (two borders, the left padding of the table, and slack).
    THRESHOLD_EXTRA_PX = 6
    # The gain of the switch values: clamp(lower, clamp(-1px, x * GAIN, 1px)
    # * GAIN, upper).
    SWITCH_GAIN = 9999
    # The height half of the switch. Each block takes the page height as
    # FACTOR percent of the column width. The first block applies to every
    # screen, and each later block wins over the block before it.
    BLOCKS = [
      { family: 'g', factor: 30, media: 'screen' },
      { family: 'h', factor: 90, media: 'screen and (orientation: portrait)' },
      { family: 'k', factor: 150,
        media: 'screen and (orientation: portrait) and (max-device-width: 500px)' }
    ].freeze
    # The size of 1ch in em that the shape numbers assume. The shape number
    # of a block is 1 / (FACTOR / 100 * CH_EM), rounded to 0.01.
    CH_EM = 0.55
    # The outer width of a column for the height half: its width class plus
    # the padding of 0.8em and the border, for a font in which 1em is at most
    # 2.3ch.
    COLUMN_EXTRA_CH = 2.1
    # The height of a row that is not a word row (an equation), for the
    # height half: OTHER_ROW_EM for each line of the formula (each mtr of
    # an mtable), and FRACTION_EXTRA_EM more for each fraction. Measured in
    # the three engines: one line 1.7 to 2.0em, a fraction 2.4 to 2.8em,
    # and two lines with a fraction (Example 18.120) 5.4 to 5.9em.
    OTHER_ROW_EM = 2.5
    FRACTION_EXTRA_EM = 1.0
    # A MathML subscript is this fraction of the size of its base, and a
    # MathML place name is this much wider than its glyphs. The values are
    # calibrated against Chromium, WebKit and Firefox.
    MATH_SCRIPT_SCALE = 0.71
    MATH_EXTRA_EM = 0.12
    # A formula in a cell has this negative margin above and below, so it
    # does not make its line taller (Firefox draws x with a subscript 0.12em
    # taller than a line).
    MATH_LINE_MARGIN_EM = 0.25
    # The size of sub and sup text (the browser's "smaller").
    SMALLER_SCALE = 0.83
    # The cell td.kr of the ePub, for Kindle. Kindle makes no page cut in a
    # table above a line of space characters that stands directly in a
    # cell with a rowspan. A table of two word rows with one text line each
    # has no other place for a cut, so its td.kr holds one no-break space.
    # In each other table, td.kr holds one em space, whose line is about
    # half as tall in Kindle, and a top padding moves that line near the
    # bottom of the table. The padding in thousandths of 1em:
    # KR_ROW * rows + KR_LINE * (the text lines above one, over the rows)
    # - KR_OFFSET. The numbers come from Kindle at its default settings: a
    # row of one line is 1.357em high, each more line adds 1.023em, and the
    # padding aims 1.4em above the bottom of the rows.
    KR_ROW = 1357
    KR_LINE = 1023
    KR_OFFSET = 1400
  end

  class Error < StandardError; end

  FONT_DIR = File.expand_path('../assets/fonts', __dir__)
  WORD_ROWS = %w[jbo gloss].freeze
  CONTINUATION = 'continuation'
  MATHML = 'http://www.w3.org/1998/Math/MathML'
  BREAK_AFTER = ['-', '/', ' ', " "].freeze
  HARD_BREAK_AFTER = ['-', '/'].freeze

  # The elements and classes that may appear in a word cell. Anything else
  # leaves the table plain. The class tokens must be one of the listed sets,
  # in any order.
  KNOWN_HTML = {
    'span' => [%w[quote], %w[phrase], %w[cited-form], %w[foreignphrase], %w[example-label],
               %w[emphasis], %w[mathphrase], %w[math-keep], %w[math-nobreak math-compact]],
    'em' => [[], %w[foreignphrase], %w[glossterm]],
    'a' => [%w[indexterm], %w[glossterm]],
    'p' => [%w[sumti], %w[selbri], %w[elidable], %w[cmavo], %w[comment]],
    'sub' => [[]]
  }.freeze
  KNOWN_MATHML = %w[math mrow msub mi mn mo].freeze
  # The elements that do not break inside (white-space: nowrap or atomic).
  ATOMIC_CLASSES = %w[math-nobreak].freeze
  # The elements with white-space: nowrap. A line breaks inside them only
  # after a hyphen or a slash, with a forced break, so a formula keeps the
  # punctuation next to it.
  NOWRAP_CLASSES = %w[math-keep].freeze

  # A minimal reader of the advance widths of an OpenType font.
  class Font
    attr_reader :units

    def initialize(path)
      @data = File.binread(path)
      tables = {}
      count = u16(4)
      count.times do |index|
        record = 12 + index * 16
        tables[@data[record, 4]] = u32(record + 8)
      end
      @units = u16(tables.fetch('head') + 18)
      metrics = u16(tables.fetch('hhea') + 34)
      hmtx = tables.fetch('hmtx')
      @advances = Array.new(metrics) { |glyph| u16(hmtx + glyph * 4) }
      @cmap = read_cmap(tables.fetch('cmap'))
    end

    # The advance of a character in em, or nil if the font has no glyph.
    def advance(char)
      glyph = @cmap[char.ord]
      return nil if glyph.nil? || glyph.zero?

      @advances[[glyph, @advances.length - 1].min].to_f / @units
    end

    private

    def u16(offset) = @data.getbyte(offset) << 8 | @data.getbyte(offset + 1)
    def u32(offset) = u16(offset) << 16 | u16(offset + 2)
    def s16(offset) = (value = u16(offset)) >= 0x8000 ? value - 0x10000 : value

    def read_cmap(base)
      subtables = (0...u16(base + 2)).map do |index|
        record = base + 4 + index * 8
        [u16(record), u16(record + 2), base + u32(record + 4)]
      end
      full = subtables.find { |platform, encoding, _| platform == 3 && encoding == 10 } ||
             subtables.find { |platform, encoding, _| platform.zero? && encoding >= 4 }
      return read_format12(full[2]) if full && u16(full[2]) == 12

      basic = subtables.find { |platform, encoding, _| platform == 3 && encoding == 1 } ||
              subtables.find { |platform, _, _| platform.zero? }
      raise Error, 'no Unicode cmap' unless basic && u16(basic[2]) == 4

      read_format4(basic[2])
    end

    def read_format12(offset)
      map = {}
      u32(offset + 12).times do |index|
        group = offset + 16 + index * 12
        first = u32(group)
        last = u32(group + 4)
        glyph = u32(group + 8)
        (first..last).each { |code| map[code] = glyph + code - first }
      end
      map
    end

    def read_format4(offset)
      map = {}
      segments = u16(offset + 6) / 2
      ends = offset + 14
      starts = ends + segments * 2 + 2
      deltas = starts + segments * 2
      ranges = deltas + segments * 2
      segments.times do |index|
        last = u16(ends + index * 2)
        first = u16(starts + index * 2)
        delta = s16(deltas + index * 2)
        range = u16(ranges + index * 2)
        (first..last).each do |code|
          next if code == 0xFFFF

          glyph = if range.zero?
                    (code + delta) & 0xFFFF
                  else
                    address = ranges + index * 2 + range + (code - first) * 2
                    value = u16(address)
                    value.zero? ? 0 : (value + delta) & 0xFFFF
                  end
          map[code] = glyph
        end
      end
      map
    end
  end

  # The faces of the book font, and the math font.
  class Fonts
    FACES = {
      regular: 'linux-libertine/LinLibertine_R.otf',
      italic: 'linux-libertine/LinLibertine_RI.otf',
      bold: 'linux-libertine/LinLibertine_RB.otf',
      bold_italic: 'linux-libertine/LinLibertine_RBI.otf'
    }.freeze

    def initialize(dir = FONT_DIR)
      @faces = FACES.to_h { |face, file| [face, Font.new(File.join(dir, file))] }
      @math = Font.new(File.join(dir, 'libertinus-math/LibertinusMath-Regular.otf'))
      @zero = @faces[:regular].advance('0')
    end

    # The width of a text in ch (the "0" of the regular face), or nil if a
    # character has no glyph.
    def text_ch(text, face, scale = 1.0)
      total = 0.0
      text.each_char do |char|
        width = @faces.fetch(face).advance(char)
        return nil if width.nil?

        total += width
      end
      total * scale / @zero
    end

    def math_ch(text, scale)
      total = 0.0
      text.each_char do |char|
        width = @math.advance(char)
        return nil if width.nil?

        total += width
      end
      total * scale / @zero
    end

    def em_ch(value) = value / @zero
  end

  # A piece of the text of a cell: a run of characters or an atomic box.
  Item = Struct.new(:width, :node, :offset, :space, :breakable)

  class UnknownContent < StandardError; end

  module_function

  def fonts
    @fonts ||= Fonts.new
  end

  def classes(node) = node['class'].to_s.split
  def element?(node, name) = node.element? && node.name == name

  def add_class(node, *names)
    node['class'] = (classes(node) + names).uniq.join(' ')
  end

  def remove_class(node, name)
    rest = classes(node) - [name]
    if rest.empty?
      node.remove_attribute('class')
    else
      node['class'] = rest.join(' ')
    end
  end

  def interlinear_table?(node)
    element?(node, 'table') && (classes(node) & %w[interlinear-gloss interlinear-gloss-itemized]).any?
  end

  def rows(table)
    table.xpath('./*[local-name()="tr"] | ./*[local-name()="tbody"]/*[local-name()="tr"]')
  end

  # The rows of a box: its children online, the children of its tbody in
  # the ePub.
  def box_rows(box)
    body = box.element_children.find { |child| child.name == 'tbody' }
    (body || box).element_children
  end

  def word_row?(row) = (classes(row) & WORD_ROWS).any?
  def row_kind(row) = (classes(row) & WORD_ROWS).first
  def marked?(row) = classes(row).include?(CONTINUATION)
  def cells(row) = row.element_children.select { |cell| cell.name == 'td' || cell.name == 'th' }

  # The editions of the step. :online is the online HTML. :epub is the main
  # ePub, and :epub_tables the table ePub: the same markup, with no join.
  # :epub_ruby, the ruby ePub, is :epub_tables in which each example that
  # ruby can hold is joined and becomes ruby paragraphs (join_for_ruby!,
  # rubify!). :plain (the comparison pages) only removes the markers.
  EDITIONS = %i[online epub epub_tables epub_ruby plain].freeze
  # The editions that join the continuation lines.
  # The ruby ePub joins only the examples that become ruby
  # (join_for_ruby!).
  JOINED = %i[online epub].freeze

  def epub?(edition) = %i[epub epub_tables epub_ruby].include?(edition)

  def check_edition!(edition)
    raise Error, "unknown edition #{edition}" unless EDITIONS.include?(edition)
  end

  # Returns the tables left plain for unknown content, as messages.
  def transform!(document, edition)
    check_edition!(edition)

    tables = document.xpath('//*[local-name()="table"]').select { |table| interlinear_table?(table) }
    # Plain mode (the comparison pages) only removes the markers. Its tables
    # can hold rows that the comparison duplicated, so it checks nothing.
    tables.each { |table| check_markers!(table) } unless edition == :plain
    if edition == :epub_ruby
      tables = join_for_ruby!(tables)
    elsif JOINED.include?(edition)
      tables = join!(tables)
    else
      tables.each { |table| rows(table).each { |row| remove_class(row, CONTINUATION) if marked?(row) } }
    end
    return [] if edition == :plain

    tables = tables.flat_map { |table| split!(table) }
    plain = []
    tables.each do |table|
      next unless rows(table).any? { |row| word_row?(row) }

      begin
        layout!(table, edition)
      rescue UnknownContent => error
        plain << "#{table_label(table)}: #{error.message}"
      end
    end
    mark_wrapped_ends!(document) if edition == :online
    plain
  end

  # Online only: a div.example whose contents end with a wrapper
  # (div.rfw) gets the class rfw-end, so that html-layout.css can take
  # the tenth of an em of the collapsed wrapper margin back in the
  # example's own bottom margin (issue #591). A screen :has() rule
  # would do this from the stylesheet, but Chromium restyles the whole
  # single page for one (tests/browser-reading-bar.cjs forbids it).
  def mark_wrapped_ends!(document)
    document.xpath('//*[local-name()="div"]').each do |node|
      next unless classes(node).include?('example')

      contents = node.element_children.find do |child|
        element?(child, 'div') && classes(child).include?('example-contents')
      end
      next unless contents

      last = contents.element_children.last
      if last && element?(last, 'div') && classes(last).include?('rfw')
        add_class(node, 'rfw-end')
      end
    end
  end

  def table_label(table)
    example = table.ancestors.find { |node| node.element? && node['id'] && classes(node).include?('example') }
    text = table.text.gsub(/\s+/, ' ').strip[0, 40]
    example ? "#{example['id']} (#{text})" : "table (#{text})"
  end

  # A marked gloss row needs a marked jbo row before it in its table.
  def check_markers!(table)
    seen_jbo = false
    rows(table).each do |row|
      next unless marked?(row)

      case row_kind(row)
      when 'jbo' then seen_jbo = true
      when 'gloss'
        raise Error, "#{table_label(table)}: a continuation gloss row has no continuation jbo row before it" unless seen_jbo
      else
        raise Error, "#{table_label(table)}: a continuation marker on a row that is not a word row"
      end
    end
  end

  # The joining rules of the online HTML and the main ePub. Returns the
  # tables that remain.
  def join!(tables)
    tables.reject do |table|
      join_inside!(table)
      join_previous!(table)
    end
  end

  # Rule 1: a printed line whose first jbo row is marked joins the printed
  # line before it in its table.
  def join_inside!(table)
    target = nil
    printed_lines(table).each do |line|
      first = line.find { |row| row_kind(row) == 'jbo' }
      if target && first && marked?(first)
        append_line!(target, line.select { |row| word_row?(row) }, table)
        line.each { |row| row.remove if word_row?(row) }
      else
        target = line
      end
    end
  end

  # Append the cells of the word rows of a continuation to the word rows of
  # the printed line before it: the n-th row of a kind joins the n-th row of
  # that kind. In the source each printed line pairs its cells by position
  # on its own, so the rows of the earlier line first get the same length:
  # empty cells at the end of the shorter rows.
  def append_line!(line, rows_to_add, table)
    words = line.select { |row| word_row?(row) }
    width = words.map { |row| cells(row).length }.max || 0
    words.each do |row|
      (width - cells(row).length).times do
        cell = row.document.create_element('td')
        cell.namespace = row.namespace
        row.add_child(cell)
      end
    end
    counts = Hash.new(0)
    rows_to_add.each do |row|
      kind = row_kind(row)
      into = words.select { |other| row_kind(other) == kind }[counts[kind]]
      raise Error, "#{table_label(table)}: a continuation row has no #{kind} row to join" unless into

      counts[kind] += 1
      cells(row).each { |cell| into.add_child(cell) }
    end
  end

  # Rule 2: a table whose first jbo row is marked joins the last printed
  # line of the previous table of its example. Rule 3: a marked row with
  # nothing to join loses its marker. Returns true if the table was removed.
  def join_previous!(table)
    first = rows(table).find { |row| row_kind(row) == 'jbo' }
    unless first && marked?(first)
      rows(table).each { |row| remove_class(row, CONTINUATION) }
      return false
    end

    wrapper = table.parent
    previous = wrapper&.previous_element
    target = previous && previous.element_children.find { |child| interlinear_table?(child) }
    unless wrapper && classes(wrapper).include?('informaltable') && target &&
           classes(previous).include?('informaltable')
      rows(table).each { |row| remove_class(row, CONTINUATION) }
      return false
    end
    unless rows(target).all? { |row| word_row?(row) }
      raise Error, "#{table_label(table)}: the table before a continuation has other rows than word rows"
    end

    append_line!(printed_lines(target).last, rows(table).select { |row| word_row?(row) }, table)
    rows(table).reject { |row| word_row?(row) }.each do |row|
      (target.at_xpath('./*[local-name()="tbody"]') || target).add_child(row)
    end
    wrapper.remove
    true
  end

  # The printed lines of a table: each is a run of jbo rows and the gloss
  # rows after it. A row that is not a word row stays with the printed line
  # before it (or the first one).
  def printed_lines(table)
    lines = []
    rows(table).each do |row|
      kind = row_kind(row)
      previous = lines.last&.reverse&.find { |other| word_row?(other) }
      if lines.empty? || (kind == 'jbo' && previous && row_kind(previous) == 'gloss')
        lines << [row]
      else
        lines.last << row
      end
    end
    lines
  end

  # A table in which a jbo row follows a gloss row holds more than one
  # printed line. Rows that lie over each other in the layout must pair word
  # by word, so each printed line becomes its own table, with its own
  # wrapper. Returns the tables.
  def split!(table)
    lines = printed_lines(table)
    return [table] if lines.length < 2

    wrapper = table.parent
    unless wrapper && classes(wrapper).include?('informaltable') && wrapper.element_children.length == 1
      raise Error, "#{table_label(table)}: a table with more than one printed line has no wrapper of its own"
    end

    body = table.at_xpath('./*[local-name()="tbody"]')
    after = wrapper
    lines.drop(1).map do |line|
      new_wrapper = empty_copy(wrapper)
      new_table = empty_copy(table)
      # rfs marks a part split off the table before it (for the checks).
      add_class(new_table, 'rfs')
      new_wrapper.add_child(new_table)
      into = new_table
      if body
        into = empty_copy(body)
        new_table.add_child(into)
      end
      line.each { |row| into.add_child(row) }
      after.add_next_sibling(new_wrapper)
      after = new_wrapper
      new_table
    end.unshift(table)
  end

  # A copy of an element without its children and without its id.
  def empty_copy(node)
    copy = node.document.create_element(node.name)
    copy.namespace = node.namespace
    node.attribute_nodes.each do |attribute|
      next if attribute.name == 'id'

      prefix = attribute.namespace&.prefix
      copy[prefix ? "#{prefix}:#{attribute.name}" : attribute.name] = attribute.value
    end
    copy
  end

  # The face of an element's text, from the face of its parent.
  def face_of(node, face)
    italic = %i[italic bold_italic].include?(face)
    bold = %i[bold bold_italic].include?(face)
    italic = true if node.name == 'em'
    bold = true if classes(node).include?('selbri')
    if italic && bold then :bold_italic
    elsif italic then :italic
    elsif bold then :bold
    else :regular
    end
  end

  def check_known!(node)
    node.traverse do |child|
      next unless child.element?

      if child.namespace&.href == MATHML
        raise UnknownContent, "MathML element #{child.name}" unless KNOWN_MATHML.include?(child.name)
        next
      end
      allowed = KNOWN_HTML[child.name]
      next if child == node

      unless allowed&.any? { |names| names.sort == classes(child).sort }
        raise UnknownContent, "element #{child.name}#{classes(child).map { |name| ".#{name}" }.join}"
      end
    end
  end

  # The items of the text of a node, in document order.
  def items(node, face, scale, list = [], nowrap: false)
    node.children.each do |child|
      if child.text?
        child.content.each_char.with_index do |char, offset|
          space = char.match?(/[ \t\n\r]/)
          width = space ? fonts.text_ch(' ', face, scale) : fonts.text_ch(char, face, scale)
          raise UnknownContent, "no glyph for U+#{char.ord.to_s(16).upcase}" if width.nil?

          breakable = nowrap ? HARD_BREAK_AFTER.include?(char) : BREAK_AFTER.include?(char) || space
          list << Item.new(width, child, offset, space, breakable)
        end
      elsif child.element?
        if child.namespace&.href == MATHML
          list << Item.new(math_width(child, scale) + Config::MATH_EXTRA_EM * scale * em_scale, nil, nil, false, false)
        elsif (classes(child) & ATOMIC_CLASSES).any?
          inner = items(child, face_of(child, face), scale)
          list << Item.new(line_width(inner), nil, nil, false, false)
        else
          child_scale = child.name == 'sub' ? scale * Config::SMALLER_SCALE : scale
          items(child, face_of(child, face), child_scale, list,
                nowrap: nowrap || (classes(child) & NOWRAP_CLASSES).any?)
        end
      end
    end
    list
  end

  # 1em in ch.
  def em_scale = fonts.em_ch(1.0)

  def math_width(node, scale)
    case node.name
    when 'mi'
      text = node.text
      if text.length == 1 && text.match?(/[a-z]/)
        text = [0x1D44E + text.ord - 'a'.ord].pack('U')
        text = "ℎ" if node.text == 'h'
      elsif text.length == 1 && text.match?(/[A-Z]/)
        text = [0x1D434 + text.ord - 'A'.ord].pack('U')
      end
      fonts.math_ch(text, scale) || raise(UnknownContent, "no math glyph in #{node.text}")
    when 'mn', 'mo'
      fonts.math_ch(node.text, scale) || raise(UnknownContent, "no math glyph in #{node.text}")
    else
      node.element_children.each_with_index.sum do |child, index|
        sub = %w[msub].include?(node.name) && index.positive? ? Config::MATH_SCRIPT_SCALE : 1.0
        math_width(child, scale * sub)
      end
    end
  end

  # The width of a line: white space collapses, and leading and trailing
  # white space takes no room.
  def line_width(list)
    width = 0.0
    pending = 0.0
    started = false
    previous_space = false
    list.each do |item|
      if item.space
        pending = item.width if started && !previous_space
        previous_space = true
      else
        width += pending + item.width
        pending = 0.0
        started = true
        previous_space = false
      end
    end
    width
  end

  # Break a cell text that is wider than the limit. Returns the widths of
  # its lines in ch.
  def break_cell!(content, face)
    list = items(content, face, 1.0)
    return [line_width(list)] if line_width(list) <= Config::LINE_LIMIT_CH

    # Pieces end after a break character.
    pieces = [[]]
    list.each do |item|
      pieces.last << item
      pieces << [] if item.breakable
    end
    pieces.pop if pieces.last.empty?
    lines = [[]]
    breaks = []
    pieces.each do |piece|
      if lines.last.any? { |item| !item.space } &&
         line_width(lines.last + piece) > Config::LINE_LIMIT_CH
        breaks << lines.last.last
        lines << []
      end
      lines.last.concat(piece)
    end
    # Insert the breaks from the end, so that earlier offsets stay valid.
    # A break is an empty span.fb, and the stylesheet gives it a generated
    # line feed. A br would end the text run, so a search, a copy or a
    # screen reader would lose each phrase across the break.
    breaks.reverse_each do |item|
      text = item.node
      rest = text.content[(item.offset + 1)..]
      text.content = text.content[0..item.offset]
      mark = forced_break(text)
      text.add_next_sibling(mark)
      mark.add_next_sibling(text.document.create_text_node(rest)) unless rest.empty?
    end
    lines.map { |line| line_width(line) }
  end

  def block_content?(cell)
    cell.element_children.any? { |child| child.name == 'p' }
  end

  # Wrap the content of a word cell, break and measure it. Returns the
  # widths of its lines in ch.
  def prepare_cell!(cell, face)
    wrapper = cell.document.create_element(block_content?(cell) ? 'div' : 'span')
    wrapper['class'] = 'c'
    cell.children.each { |child| wrapper.add_child(child) }
    cell.add_child(wrapper)
    break_cell!(wrapper, face)
  end

  def round_up(value, steps)
    (value * steps - 1e-9).ceil
  end

  def layout!(table, edition)
    word_rows = rows(table).select { |row| word_row?(row) }
    other_rows = rows(table).reject { |row| word_row?(row) }
    wrapper = table.parent
    unless wrapper && classes(wrapper).include?('informaltable')
      raise UnknownContent, 'the table has no informaltable wrapper'
    end

    face = { 'jbo' => :italic, 'gloss' => :bold }
    # Check every cell before the first change, so that a table with unknown
    # content stays exactly as it was.
    word_rows.each do |row|
      cells(row).each do |cell|
        raise UnknownContent, 'a cell spans columns or rows' if cell['colspan'] || cell['rowspan']

        check_known!(cell)
        items(cell, face.fetch(row_kind(row)), 1.0)
      end
    end
    measured = word_rows.map do |row|
      cells(row).map { |cell| prepare_cell!(cell, face.fetch(row_kind(row))) }
    end
    lines = measured.map { |row| row.map(&:length).max || 1 }
    columns = measured.map(&:length).max
    widths = (0...columns).map do |index|
      widest = measured.map { |row| row[index]&.max || 0.0 }.max
      round_up(widest * Config::WIDTH_MARGIN, Config::WIDTH_STEPS_PER_CH)
    end

    single = word_rows.length == 1
    if single
      add_class(table, 'rf', 's')
    else
      widest = widths.max.to_f / Config::WIDTH_STEPS_PER_CH
      add_class(table, 'rf', "m#{round_up(widest, 1)}")
      if epub?(edition)
        size_pairs(widths, lines, other_rows.sum { |row| other_row_height(row) }).each_with_index do |(width, height), block|
          add_class(table, size_class(Config::BLOCKS[block][:family], width, height))
        end
      end
    end

    word_rows.each_with_index do |row, index|
      names = ['w']
      if index.positive?
        names << 'o' << "d#{index}-#{lines[0...index].sum}"
      end
      below = [word_rows.length - 1 - index, lines[(index + 1)..].sum + lines[index] - 1]
      names << "e#{below[0]}-#{below[1]}" unless below == [0, 0]
      add_class(row, *names)
      cells(row).each_with_index do |cell, column|
        names = []
        names << "w#{widths[column]}" unless single
        count = [measured[index][column].length, 1].max
        names << "n#{count}" if count > 1
        # bN (ePub only): the cell has N text lines fewer than its row. Its
        # generated empty lines put its last line box on the last line of
        # the row.
        names << "b#{lines[index] - count}" if epub?(edition) && lines[index] > count
        add_class(cell, *names) unless names.empty?
      end
    end
    other_rows.each { |row| add_class(row, 'x') }
    add_class(wrapper, 'rfw')
    # The boxes around the wrapper. master.css makes div.example,
    # div.informaltable and div.table scroll boxes, and Chromium and Firefox
    # do not split a scroll box across pages.
    # - rfe, the ePub only: a div.example. Its rules clip it instead.
    # - rfo, online only: a div.informaltable or div.table, the box of a
    #   table that holds the table in one of its cells. Its rules keep the
    #   least width of the table out of that cell. The ePub turns such a
    #   table into blocks (unnest_boxes!).
    wrapper.ancestors.each do |node|
      next unless element?(node, 'div')

      if classes(node).include?('example')
        add_class(node, 'rfe') if epub?(edition)
      elsif (classes(node) & %w[informaltable table]).any?
        add_class(node, 'rfo') if edition == :online
      end
    end
  end

  # The last part of the step: each table with the layout becomes
  # "structure I", rows of inline cells that lie over each other. The
  # cleanup calls it after it formats the page, because the formatter would
  # put white space between the cells, and an inline cell shows it.
  #   online: div.ix[role=table] > div.r[role=row] > span.k[role=cell]
  #   epub:   table.ix[role=table] > tbody > tr.r[role=row] > td.k[role=cell]
  # The ePub keeps table elements: some readers keep a table whole at a
  # page break and cut any other box, and Kindle needs a real table. A
  # reader without the style rules then shows a plain table.
  def restructure!(document, edition)
    check_edition!(edition)
    return 0 if edition == :plain

    tables = document.xpath('//*[local-name()="table"]').select do |table|
      interlinear_table?(table) && classes(table).include?('rf')
    end
    tables.each { |table| restructure_table!(table, edition) }
    unnest_boxes!(document) if epub?(edition)
    rubify!(document) if edition == :epub_ruby
    tables.length
  end

  # Kindle lays out a box inside a table cell with the display and the
  # float of its table elements, and no rule of its own block reaches that
  # box. So in the ePub, each layout table with a box in a cell (the page of
  # picture captions) becomes blocks, one for each row:
  #   div.rfl > div.rfr > (div.rfh, div.rfd)
  # The label and the caption keep their child nodes, with their ids and
  # index anchors. A table of another form stops the build, and so does a
  # box that still stands in a table cell.
  def unnest_boxes!(document)
    boxes = document.xpath('//*[local-name()="table"]').select { |node| classes(node).include?('ix') }
    outer = boxes.filter_map do |box|
      cell = box.ancestors.find { |node| node.element? && %w[td th].include?(node.name) }
      cell&.ancestors&.find { |node| element?(node, 'table') }
    end
    outer.uniq.each { |table| unnest_table!(table) }
    boxes.each do |box|
      if box.ancestors.any? { |node| node.element? && %w[td th].include?(node.name) }
        raise Error, "#{table_label(box)}: a box inside a table cell"
      end
    end
  end

  def unnest_table!(table)
    holder = table.parent
    fail_with = ->(why) { raise Error, "a layout table with a box in a cell: #{why}" }
    unless holder.element? && holder.name == 'div' && (classes(holder) & %w[informaltable table]).any? &&
           holder.element_children.length == 1
      fail_with.call('it does not stand alone in a div.informaltable or div.table')
    end
    # A colgroup or col holds no content, and the blocks have no columns.
    parts = table.element_children.reject { |part| %w[colgroup col].include?(part.name) }
    fail_with.call('it has an element other than tr or tbody') unless parts.all? { |part| %w[tr tbody].include?(part.name) }
    parts.select { |part| part.name == 'tbody' }.each do |body|
      fail_with.call('a tbody has an element other than tr') unless body.element_children.all? { |row| row.name == 'tr' }
    end
    make = lambda do |name, kind|
      node = table.document.create_element(name)
      node.namespace = table.namespace
      node['class'] = kind
      node
    end
    list = make.call('div', 'rfl')
    list['id'] = holder['id'] if holder['id']
    rows(table).each do |row|
      cells = row.element_children
      unless cells.length == 2 && cells.all? { |cell| cell.name == 'td' && !cell['rowspan'] && !cell['colspan'] }
        fail_with.call('a row without exactly two td cells, or with a span')
      end
      fail_with.call('a cell with an id') if cells.any? { |cell| cell['id'] }
      out = list.add_child(make.call('div', 'rfr'))
      %w[rfh rfd].zip(cells).each do |kind, cell|
        part = out.add_child(make.call('div', kind))
        cell.children.each { |child| part.add_child(child) }
      end
    end
    holder.replace(list)
    list
  end

  # The ruby ePub. Kindle shows a box as a plain table, and it
  # shrinks a wide table. Ruby is the one form found that reflows in Kindle
  # and keeps each gloss with its word, so each box that can be turned into
  # ruby becomes one paragraph p.exr of its words. Each word with a gloss is
  # a ruby element: the word is the base and the gloss the ruby text, in a
  # span.g (Kindle shows ruby text at half size, and its rule doubles it).
  # Kindle indexes the bases as running text and not the ruby text, so a
  # search finds a Lojban phrase, and the glosses are not searched or
  # spoken.
  #   - A forced break (span.fb) goes. The hyphen, slash or space before it
  #     stays.
  #   - Two gloss rows give one ruby text: the glosses with " / " between.
  #   - A word with no gloss stands with no ruby element. A paragraph of a
  #     box with no gloss row has the class exw too.
  #   - A gloss with an empty word gets a no-break space as its base.
  #   - A column with neither word nor gloss goes.
  #   - A row of full width becomes a block div.exx after the paragraph. It
  #     is a div, because the cell can hold a block, such as an equation.
  #   - Each ruby text has a no-break space at each end, inside span.g.
  #     Where a gloss is wider than its word, Apple Books lets it reach over
  #     the space between two pairs, and two glosses then touch.
  # A box with MathML in a word cell, with more than one Lojban row, with no
  # Lojban row, with a row of full width or a gloss row before its Lojban
  # row, or with a ruby pair longer than RUBY_PAIR_LIMIT stays a table. The
  # step decides this for each example in its joined form (join_for_ruby!),
  # and an example that stays a table keeps one box for each printed line,
  # as in the table ePub, with each of its boxes. Kindle and KOReader shrink
  # or squeeze a wide table. Kindle delivers the whole book as fixed pages
  # if it meets rb with rtc, nested ruby, or MathML in ruby text, so the
  # step stops the build if the result has any of them.
  def rubify!(document)
    kept = document.xpath("//*[contains(concat(' ', normalize-space(@class), ' '), ' #{RUBY_KEPT} ')]")
    document.xpath('//*[local-name()="table"]').select { |node| classes(node).include?('ix') }.each do |box|
      next if box.ancestors.any? { |node| node.element? && classes(node).include?(RUBY_KEPT) }

      parts = ruby_paragraphs(box)
      box.add_next_sibling(parts.first)
      parts.each_cons(2) { |before, after| before.add_next_sibling(after) }
      box.remove
    end
    kept.each { |node| remove_class(node, RUBY_KEPT) }
    unmark_wrappers!(document)
    check_ruby!(document)
  end

  # The class that join_for_ruby! puts on an example that stays a table, so
  # that rubify! keeps its boxes. rubify! removes it.
  RUBY_KEPT = 'rfk'

  # The space at each end of a ruby text (see rubify!).
  RUBY_SPACE = "\u00a0"

  # The ruby ePub joins an example that becomes ruby, and keeps an example
  # that stays a table as the table ePub does: one table for each printed
  # line, with no join. It decides on the joined form of the example, so
  # that a reason in one printed line keeps the whole example a table, and
  # an example never mixes ruby and tables. Returns the tables that remain.
  def join_for_ruby!(tables)
    ruby_groups(tables).flat_map do |example, members|
      next join!(members) unless ruby_kept?(example, members)

      (example ? [example] : members.map(&:parent)).each { |node| add_class(node, RUBY_KEPT) }
      members.each { |table| rows(table).each { |row| remove_class(row, CONTINUATION) if marked?(row) } }
      members
    end
  end

  # The tables that can join each other, as [example, tables]: the tables of
  # one example (a div of class example), or a table outside an example
  # with the continuation tables that follow it directly (example nil).
  def ruby_groups(tables)
    groups = []
    tables.each do |table|
      example = table.ancestors.find { |node| node.element? && classes(node).include?('example') }
      last = groups.last
      if last && (example ? last[0] == example : last[0].nil? && continues?(table, last[1].last))
        last[1] << table
      else
        groups << [example, [table]]
      end
    end
    groups
  end

  # Whether a table joins the table before it (join_previous!).
  def continues?(table, before)
    first = rows(table).find { |row| row_kind(row) == 'jbo' }
    first && marked?(first) && table.parent&.previous_element == before.parent
  end

  # Whether the joined form of a group has a box with a reason to stay a
  # table. The join runs on a copy: of the example, or of the wrappers of
  # the tables outside an example.
  def ruby_kept?(example, members)
    if example
      copy = example.dup
      all = example.xpath('.//*[local-name()="table"]').select { |table| interlinear_table?(table) }
    else
      copy = members.first.document.create_element('div')
      node = members.first.parent
      loop do
        copy.add_child(node.dup)
        break if node == members.last.parent

        node = node.next_sibling
      end
      all = members
    end
    copies = copy.xpath('.//*[local-name()="table"]').select { |table| interlinear_table?(table) }
    joined = join!(members.map { |table| copies[all.index(table)] })
    joined.flat_map { |table| split!(table) }.any? do |table|
      next false unless rows(table).any? { |row| word_row?(row) }

      ruby_reason_of(rows(table).map do |row|
        next [nil, [], false] unless word_row?(row)

        [row_kind(row), cells(row).map { |cell| cell.text.split.join(' ') }, row.xpath('.//*[local-name()="math"]').any?]
      end)
    end
  end

  # Why a box stays a table in the ruby ePub, or nil.
  def ruby_reason(box)
    ruby_reason_of(box_rows(box).map do |row|
      names = classes(row)
      next [nil, [], false] unless names.include?('r')

      words = row.element_children.select { |cell| classes(cell).include?('k') }
      [names.include?('j') ? 'jbo' : 'gloss', words.map { |cell| cell.text.split.join(' ') },
       row.xpath('.//*[local-name()="math"]').any?]
    end)
  end

  # The reason for rows given as [kind, cell texts, MathML?], where kind is
  # jbo, gloss, or nil for a row of full width.
  def ruby_reason_of(rows)
    words = rows.select(&:first)
    lojban = words.select { |kind, _, _| kind == 'jbo' }
    return 'MathML in a word cell' if words.any? { |_, _, math| math }
    return 'more than one Lojban row' if lojban.length > 1
    return 'no Lojban row' if lojban.empty?
    return 'a row before the Lojban row' unless rows.first.equal?(lojban.first)
    last_word = rows.rindex(&:first)
    return 'a row of full width before a word row' if rows[0...last_word].any? { |kind, _, _| kind.nil? }
    return "a word or gloss longer than #{RUBY_PAIR_LIMIT} characters" if ruby_pair_lengths(words).max.to_i > RUBY_PAIR_LIMIT

    nil
  end

  # A ruby pair cannot break across lines. A pair wider than the page runs
  # past its right edge, where Kindle cuts it. A pair of at most this many
  # characters fits a phone 320 px wide with text at 125%. A box with a
  # longer pair stays a table, which Kindle shrinks and can show at full
  # size.
  RUBY_PAIR_LIMIT = 26

  # The length of each ruby pair of a box: the longer of its word and its
  # ruby text (the glosses with " / " between). A column with no gloss has
  # no ruby and can break.
  def ruby_pair_lengths(words)
    texts = words.map { |_, cells, _| cells }
    jbo = texts.first
    width = texts.map(&:length).max.to_i
    (0...width).filter_map do |column|
      gloss = texts.drop(1).map { |row| row[column].to_s }.reject(&:empty?).join(' / ')
      [jbo[column].to_s.length, gloss.length].max unless gloss.empty?
    end
  end

  def ruby_paragraphs(box)
    rows = box_rows(box).to_a
    lojban = rows.first
    glosses = rows.select { |row| classes(row).include?('g') }
    make = lambda do |name, names = nil|
      node = box.document.create_element(name)
      node.namespace = box.namespace
      node['class'] = names if names
      node
    end
    text = ->(content) { box.document.create_text_node(content) }
    word_cells = ->(row) { row.element_children.select { |cell| classes(cell).include?('k') } }
    jbo = word_cells.call(lojban)
    gloss_rows = glosses.map { |row| word_cells.call(row) }
    paragraph = make.call('p', glosses.empty? ? 'exr exw' : 'exr')
    paragraph['lang'] = 'jbo'
    paragraph['xml:lang'] = 'jbo'
    width = ([jbo.length] + gloss_rows.map(&:length)).max
    width.times do |column|
      base = ruby_cell_nodes(jbo[column])
      gloss = gloss_rows.map { |cells| ruby_cell_nodes(cells[column]) }.reject(&:empty?)
      next if base.empty? && gloss.empty?

      paragraph.add_child(text.call(' ')) unless paragraph.children.empty?
      if gloss.empty?
        base.each { |node| paragraph.add_child(node) }
        next
      end
      ruby = paragraph.add_child(make.call('ruby'))
      # The word stands in span.b, which cannot break across lines, as
      # the gloss in span.g cannot. Chromium breaks a pair at a space or
      # hyphen inside it, and the CSS of the ruby element cannot stop
      # that: Chromium then does not break before the pair at all.
      word = ruby.add_child(make.call('span', 'b'))
      base.empty? ? word.add_child(text.call("\u00a0")) : base.each { |node| word.add_child(node) }
      annotation = ruby.add_child(make.call('rt'))
      annotation['lang'] = 'en'
      annotation['xml:lang'] = 'en'
      span = annotation.add_child(make.call('span', 'g'))
      span.add_child(text.call(RUBY_SPACE))
      gloss.each_with_index do |nodes, index|
        span.add_child(text.call(' / ')) if index.positive?
        nodes.each { |node| span.add_child(node) }
      end
      span.add_child(text.call(RUBY_SPACE))
    end
    others = rows.reject { |row| classes(row).include?('r') }.map do |row|
      out = make.call('div', 'exx')
      %w[lang xml:lang].each { |name| out[name] = row[name] if row[name] }
      row.element_children.first.children.each { |child| out.add_child(child) }
      out
    end
    [paragraph] + others
  end

  # The content of a word cell of a box for a ruby paragraph: the children
  # of its span.c without the forced breaks and the space at the end, or
  # nothing for an empty cell (span.z) or a column that the row lacks.
  def ruby_cell_nodes(cell)
    return [] if cell.nil?

    content = cell.element_children.first
    return [] if content.nil? || classes(content).include?('z')

    content.xpath('.//*[local-name()="span"][contains(concat(" ", @class, " "), " fb ")]').each(&:remove)
    last = content.children.last
    last.content = last.content.rstrip if last&.text?
    content.children.each { |child| child.remove if child.text? && child.content.empty? }
    return [] if content.children.empty? || content.text.strip.empty? && content.element_children.empty?

    content.children.to_a
  end

  # A wrapper div.rfw, and a div.example of class rfe, keep their class only
  # while a box stands in them: its rules are for the layout of a box.
  def unmark_wrappers!(document)
    %w[rfw rfe].each do |name|
      document.xpath("//*[contains(concat(' ', normalize-space(@class), ' '), ' #{name} ')]").each do |node|
        next if node.xpath('.//*[local-name()="table"][contains(concat(" ", @class, " "), " ix ")]').any?

        remove_class(node, name)
      end
    end
  end

  def check_ruby!(document)
    found = lambda do |path|
      node = document.at_xpath(path)
      node && "#{table_label(node)}: #{node.name}"
    end
    {
      'rb or rtc, which makes Kindle deliver the book as fixed pages' => '//*[local-name()="rb" or local-name()="rtc"]',
      'ruby inside ruby, which makes Kindle deliver the book as fixed pages' =>
        '//*[local-name()="ruby"]//*[local-name()="ruby"]',
      'MathML in ruby, which makes Kindle deliver the book as fixed pages' =>
        '//*[local-name()="ruby"]//*[local-name()="math"]',
      'a line break in ruby text, which Kindle drops' => '//*[local-name()="rt"]//*[local-name()="br"]'
    }.each do |what, path|
      where = found.call(path)
      raise Error, "#{where}: #{what}" if where
    end
  end

  BOX_CLASS = /\A(s|m\d+|[ghk]\d+-\d+)\z/
  ROOM_CLASS = /\A[de]\d+-\d+\z/
  CELL_CLASS = /\A[wnb]\d+\z/

  def restructure_table!(table, edition)
    epub = epub?(edition)
    all = rows(table).to_a
    words = all.select { |row| classes(row).include?('w') }
    other = all - words
    raise Error, "#{table_label(table)}: a row of the layout is neither w nor x" unless other.all? { |row| classes(row).include?('x') }

    make = lambda do |name, names, role|
      node = table.document.create_element(name)
      node.namespace = table.namespace
      node['class'] = names.join(' ') unless names.empty?
      node['role'] = role if role
      node
    end
    box = make.call(epub ? 'table' : 'div', ['ix'] + classes(table).grep(BOX_CLASS), 'table')
    width = words.map { |row| cells(row).length }.max
    out_rows = []
    all.each do |row|
      if words.include?(row)
        names = ['r', row_kind(row) == 'jbo' ? 'j' : 'g']
        names << 'f' unless row.equal?(words.last)
        out = make.call(epub ? 'tr' : 'div', names + classes(row).grep(ROOM_CLASS), 'row')
        %w[lang xml:lang].each { |name| out[name] = row[name] if row[name] }
        cells(row).each do |cell|
          out.add_child(restructure_cell(cell, make.call(epub ? 'td' : 'span', ['k'] + classes(cell).grep(CELL_CLASS), 'cell')))
        end
      else
        out = make.call(epub ? 'tr' : 'div', ['x'], 'row')
        inner = make.call(epub ? 'td' : 'div', [], 'cell')
        inner['colspan'] = width.to_s if epub
        out.add_child(inner)
        cells(row).each do |cell|
          cell.children.each_with_index do |child, index|
            next if index.zero? && child.text? && child.content.strip.empty?

            inner.add_child(child)
          end
        end
      end
      out_rows << out
    end
    add_spanning_cell!(out_rows, make) if epub
    parent = epub ? box.add_child(make.call('tbody', [], nil)) : box
    out_rows.each { |row| parent.add_child(row) }
    table.replace(box)
    box
  end

  # The content of one word cell in its new cell. The text stays in its
  # span.c. Each run of white space becomes one space, and one space ends
  # the text, inside the span: without it a search and a screen reader get
  # the words of a row as one word, because no white space stands between
  # two cells. An empty cell holds an empty span.z. In an itemized table,
  # div.c > p becomes span.c > span with the class of the paragraph.
  def restructure_cell(cell, out)
    content = cell.element_children.first
    unless cell.element_children.length == 1 && classes(content) == ['c'] &&
           cell.children.all? { |child| child.equal?(content) || child.text? && child.content.strip.empty? }
      raise Error, "#{table_label(cell.ancestors('table').first)}: a word cell of an unknown form"
    end

    if content.name == 'div'
      paragraph = content.element_children.first
      unless content.element_children.length == 1 && paragraph.name == 'p' &&
             content.children.all? { |child| child.equal?(paragraph) || child.text? && child.content.strip.empty? }
        raise Error, "#{table_label(cell.ancestors('table').first)}: an itemized cell of an unknown form"
      end
      content.name = 'span'
      paragraph.name = 'span'
      content.children.each { |child| child.remove unless child.equal?(paragraph) }
      content = paragraph if paragraph.children.any? { |child| !child.text? || !child.content.strip.empty? }
      paragraph.remove unless content.equal?(paragraph)
      wrapper = cell.element_children.first
    else
      wrapper = content
    end
    collapse_space!(content)
    # A cell with only no-break spaces (the placeholder of an empty cell in
    # the source) shows nothing, as an empty cell does.
    if content.children.empty? || (content.element_children.empty? && content.text.match?(/\A[\u00a0 ]*\z/))
      out.add_child(empty_cell(out))
      return out
    end
    if content.equal?(wrapper)
      content.add_child(content.document.create_text_node(' '))
    else
      content.add_next_sibling(content.document.create_text_node(' '))
    end
    out.add_child(wrapper)
    out
  end

  # The forced break of a cell text: an empty span.fb.
  def forced_break(node)
    span = node.document.create_element('span')
    span.namespace = node.parent.namespace
    span['class'] = 'fb'
    span
  end

  def forced_break?(node)
    node.element? && node.name == 'span' && classes(node).include?('fb')
  end

  def empty_cell(node)
    span = node.document.create_element('span')
    span.namespace = node.namespace
    span['class'] = 'z'
    span
  end

  # White space in the text of a cell, outside MathML: each run becomes one
  # space, also across the edges of inline elements, and the text has none
  # at its start, at its end, or after a forced break (span.fb). A no-break
  # space is white space here too: the cell has the width of its text and
  # the build sets each break, so a no-break space has no task left, and a
  # copied text with plain spaces works in more tools. The online cell text
  # has white-space: pre-wrap, so each space that stays shows.
  def collapse_space!(node)
    pieces = []
    walk = lambda do |parent|
      parent.children.each do |child|
        if child.text?
          pieces << child
        elsif forced_break?(child)
          pieces << :break
        elsif child.element? && child.namespace&.href != MATHML && !child.children.empty?
          walk.call(child)
        elsif child.element?
          pieces << :content
        end
      end
    end
    walk.call(node)
    pieces.each { |piece| piece.content = piece.content.gsub(/[ \u00a0\t\n\r\f]+/, ' ') unless piece.is_a?(Symbol) }
    # Before each text: is there a space or a line start? After it: the end?
    space_before = true
    pieces.each_with_index do |piece, index|
      if piece == :break
        space_before = true
        next
      elsif piece == :content
        space_before = false
        next
      end
      piece.content = piece.content.sub(/\A /, '') if space_before
      # A text of only white space after this one merges into this space or
      # goes away, so the next break or content decides.
      rest = pieces[(index + 1)..].reject { |other| other.is_a?(Nokogiri::XML::Node) && other.content.strip.empty? }
      # A space before a break stays: the build puts a break in place of the
      # space between two words, and the text keeps the words apart. With
      # pre-wrap, a space at the end of a line hangs and takes no width.
      piece.content = piece.content.sub(/ \z/, '') if rest.empty?
      space_before = piece.content.end_with?(' ') if !piece.content.empty?
    end
    pieces.each { |piece| piece.remove if piece.is_a?(Nokogiri::XML::Node) && piece.content.empty? }
  end

  # The ePub cell td.kr: the first cell of a Lojban row, over that row and
  # the gloss rows after it. Kindle does not cut a table between the rows of
  # such a cell, and every other reader hides it. A table with more than one
  # Lojban row gets one cell over all its word rows. The rows of full width
  # get one column more. See Config::KR_ROW for its content and its class
  # ptN (a top padding of N hundredths of 1em).
  def add_spanning_cell!(rows, make)
    words = rows.select { |row| classes(row).include?('r') }
    lojban = words.select { |row| classes(row).include?('j') }
    spans = []
    if lojban.length > 1
      spans << [words.first, words.length]
    else
      words.each_with_index do |row, index|
        next unless classes(row).include?('j')

        count = 1
        count += 1 while index + count < words.length && !classes(words[index + count]).include?('j')
        spans << [row, count] if count > 1
      end
    end
    spans.each do |row, count|
      spanned = words[words.index(row), count]
      padding = kr_padding(count, spanned.sum { |other| row_lines(other) - 1 })
      cell = make.call('td', ['kr'] + (padding ? ["pt#{padding}"] : []), nil)
      cell['rowspan'] = count.to_s
      cell['aria-hidden'] = 'true'
      cell.add_child(row.document.create_text_node(padding ? "\u2003" : "\u00a0"))
      row.children.first ? row.children.first.add_previous_sibling(cell) : row.add_child(cell)
    end
    return if spans.empty?

    (rows - words).each do |row|
      inner = row.element_children.first
      inner['colspan'] = (inner['colspan'].to_i + 1).to_s
    end
  end

  # The text lines of a word row of a box: the most lines of its cells
  # (their class nN), else 1.
  def row_lines(row)
    row.element_children.flat_map { |cell| classes(cell).grep(/\An\d+\z/) }.map { |name| name[1..].to_i }.max || 1
  end

  # The top padding of td.kr in hundredths of 1em, for a cell over ROWS
  # rows with EXTRA text lines above one in all, or nil for a cell over two
  # rows of one line each, which keeps its no-break space and no padding.
  def kr_padding(rows, extra)
    return nil if rows == 2 && extra.zero?

    (Config::KR_ROW * rows + Config::KR_LINE * extra - Config::KR_OFFSET + 5) / 10
  end

  # The name of a size class: the family letter, W in ch and H in
  # hundredths of 1em. g80-755 is the pair W = 80ch, H = 7.55em of the
  # first block.
  def size_class(family, width, height)
    "#{family}#{width}-#{(height * 100).round}"
  end

  def parse_size_class(name)
    match = /\A([a-z])(\d+)-(\d+)\z/.match(name)
    match && [match[1], match[2].to_i, match[3].to_i / 100.0]
  end

  def shape_number(factor)
    (1.0 / (factor / 100.0 * Config::CH_EM)).round(2)
  end

  # The lines into which the columns wrap at a width.
  def wrap_count(columns, width)
    count = 1
    current = 0.0
    columns.each do |column|
      if current.positive? && current + column > width + 1e-9
        count += 1
        current = 0.0
      end
      current += column
    end
    count
  end

  # The height in em that the height half assumes for a row that is not a
  # word row.
  def other_row_height(row)
    # The ePub packaging (group_display_clauses in epub_pages.rb) later
    # puts the clause after ", then" on a line of its own.
    clauses = row.xpath('.//m:mo', 'm' => MATHML).count { |operator| operator.text.strip == ', then' }
    formula_lines = [row.xpath('.//m:mtr', 'm' => MATHML).length, 1].max + clauses
    fractions = row.xpath('.//m:mfrac', 'm' => MATHML).length
    formula_lines * Config::OTHER_ROW_EM + fractions * Config::FRACTION_EXTRA_EM
  end

  # One pair (W in ch, H in em) for each block. OTHER_HEIGHT is the height
  # in em of the rows that are not word rows.
  def size_pairs(widths, lines, other_height)
    columns = widths.map { |width| width.to_f / Config::WIDTH_STEPS_PER_CH + Config::COLUMN_EXTRA_CH }
    pitch = lines.sum * Config::LINE_HEIGHT_EM + lines.length * 2 * Config::TEXT_PADDING_EM + Config::LINE_GAP_EM
    extra = other_height
    sums = []
    columns.each_index do |first|
      total = 0.0
      columns[first..].each do |column|
        total += column
        sums << total
      end
    end
    candidates = sums.uniq.sort.select { |sum| sum >= columns.max - 1e-9 }
    least = {}
    (1..columns.length).each do |count|
      width = candidates.find { |candidate| wrap_count(columns, candidate) <= count }
      least[count] = (width / 2.0 - 1e-9).ceil * 2
    end
    Config::BLOCKS.map do |block|
      shape = shape_number(block[:factor])
      count = least.keys.min_by do |key|
        [[least[key] / shape, key * pitch + extra].max, key]
      end
      [least[count], (count * pitch + extra).round(2)]
    end
  end
end
