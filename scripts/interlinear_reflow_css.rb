# frozen_string_literal: true

# The style rules of the interlinear examples that wrap (issue #443).
#
#   ruby scripts/interlinear_reflow_css.rb online|epub DIR
#
# The command reads every page in DIR after the HTML cleanup, collects the
# layout classes of the examples, and appends the rules for them to
# DIR/final.css. Every number comes from InterlinearReflow::Config.
# The command stops if a table with word rows was left plain, because the
# measuring code did not know its content.
#
# The layout ("structure I"): a box (.ix) holds the word rows (.r). Each
# row is a float of the full width, and each row except the last (.f) has a
# right margin of -100%, so all rows share one place. A cell (.k) is an
# inline block with the width of its column, so the cells of a row wrap
# like words, at the same places in each row. The room classes give each
# row the room of the rows above and below it, and the size switch puts
# the rows below each other where a column is too narrow.
require 'nokogiri'
require 'set'
require_relative 'interlinear_reflow'

module InterlinearReflow
  HEADER = '/* Interlinear examples that wrap to the screen width (issue #443). */'

  # The layout classes that the pages use.
  class Usage
    attr_reader :widths, :rooms, :groups, :plain, :tables, :blanks, :kr_paddings, :ruby

    def initialize
      @widths = Set.new
      # Room classes: [:d, R, A], [:e, R, B] and [:n, R, B, N].
      @rooms = Set.new
      # The room classes of the boxes of each m class and size class.
      @groups = Hash.new { |hash, key| hash[key] = Set.new }
      @plain = []
      @tables = 0
      # The empty lines of the cells: [W, N] for a cell of width class W
      # with N lines fewer than its row, and [nil, N] in a box of one row.
      @blanks = Set.new
      # The top paddings of the cells td.kr, in hundredths of 1em (ptN).
      @kr_paddings = Set.new
      # The ruby paragraphs of the ruby ePub (p.exr), and the paragraphs of
      # their rows of full width (div.exx).
      @ruby = 0
    end

    def add_document(document, name)
      document.xpath('//*[local-name()="table"]').each do |table|
        next unless InterlinearReflow.interlinear_table?(table)
        next unless InterlinearReflow.rows(table).any? { |row| InterlinearReflow.word_row?(row) }

        @plain << "#{name}: #{InterlinearReflow.table_label(table)}"
      end
      document.xpath('//*[contains(concat(" ", normalize-space(@class), " "), " ix ")]').each do |box|
        @tables += 1
        add_box(box, name)
      end
      document.xpath('//*[contains(concat(" ", normalize-space(@class), " "), " exr ")]').each do |paragraph|
        names = InterlinearReflow.classes(paragraph)
        unless paragraph.name == 'p' && [%w[exr], %w[exr exw]].include?(names)
          raise Error, "#{name}: a ruby paragraph #{paragraph.name} of class #{names.join(' ')}"
        end
        @ruby += 1
      end
    end

    def add_box(box, name)
      used = Set.new
      InterlinearReflow.box_rows(box).each do |row|
        row_classes = InterlinearReflow.classes(row)
        next if row_classes == ['x']
        raise Error, "#{name}: a row of class #{row_classes.join(' ')} in an example" unless row_classes.include?('r')

        below = nil
        (row_classes - %w[r j g f]).each do |cls|
          case cls
          when /\Ad(\d+)-(\d+)\z/ then used << [:d, $1.to_i, $2.to_i]
          when /\Ae(\d+)-(\d+)\z/ then used << (below = [:e, $1.to_i, $2.to_i])
          else raise Error, "#{name}: unknown row class #{cls}"
          end
        end
        row.element_children.each do |cell|
          cell_classes = InterlinearReflow.classes(cell)
          if cell_classes.first == 'kr' && cell.name == 'td'
            rest = cell_classes.drop(1)
            raise Error, "#{name}: a cell td.kr of class #{cell_classes.join(' ')}" unless rest.length <= 1 &&
                                                                                       rest.all? { |cls| cls.match?(/\Apt\d+\z/) }

            @kr_paddings.merge(rest.map { |cls| cls.delete_prefix('pt').to_i })
            next
          end
          raise Error, "#{name}: a cell of class #{cell_classes.join(' ')} in an example" unless cell_classes.include?('k')

          width = cell_classes.grep(/\Aw\d+\z/).first&.delete_prefix('w')&.to_i
          (cell_classes - ['k']).each do |cls|
            case cls
            when /\Aw(\d+)\z/ then @widths << $1.to_i
            when /\Ab(\d+)\z/
              raise Error, "#{name}: a cell of #{$1} empty lines in a row without room below" unless below

              @blanks << [width, $1.to_i]
            when /\An(\d+)\z/
              raise Error, "#{name}: a cell of #{$1} lines in a row without room below" unless below

              used << [:n, below[1], below[2], $1.to_i]
            else raise Error, "#{name}: unknown cell class #{cls}"
            end
          end
        end
      end
      @rooms.merge(used)
      (InterlinearReflow.classes(box) - ['ix']).each do |cls|
        # s: a box with one word row. It has a fixed rule.
        if cls == 's'
          next
        elsif cls.match?(/\Am\d+\z/) || InterlinearReflow.parse_size_class(cls)
          @groups[cls].merge(used)
        else
          raise Error, "#{name}: unknown box class #{cls}"
        end
      end
    end
  end

  module_function

  def number(value)
    text = format('%.2f', value).sub(/\.?0+\z/, '')
    text == '-0' ? '0' : text
  end

  def em(value) = "#{number(value)}em"

  # room(R, A) = A text lines and R text paddings.
  def room(rows, lines)
    em(lines * Config::LINE_HEIGHT_EM + rows * 2 * Config::TEXT_PADDING_EM)
  end

  # The same room with the lines in lh units: a reader that sets its own
  # line height on the cells (Play Books, about 1.6em, which wins over the
  # rules of the book) then gives the room of its own lines.
  def room_lh(rows, lines)
    "calc(#{lines} * 1lh + #{em(rows * 2 * Config::TEXT_PADDING_EM)})"
  end

  # The switch is low where value is negative and high where it is positive.
  # Where value is exactly 0 it gives 0, clamped. With from_high, it gives
  # high there instead, so a value that leans to high at 0 can share the
  # state of the other values at 0 (the rows below each other).
  def switch(low, value, high, from_high: false)
    gain = Config::SWITCH_GAIN
    step = "clamp(-1px, #{value} * #{gain}, 1px) * #{gain}"
    step = "#{high} + #{step}" if from_high
    "clamp(#{low}, #{step}, #{high})"
  end

  def cell_padding = em(2 * Config::CELL_PADDING_EM)

  # The top or bottom padding of a cell: the padding of its text, and the
  # room of the other rows.
  def room_padding(value) = "calc(#{em(Config::TEXT_PADDING_EM)} + #{value})"

  # With lh (the ePub), each room comes twice: first in em, then in lh. An
  # engine without the lh unit drops the second declaration and keeps the
  # first. In an engine with a line height of 1.25em, both are the same.
  def room_rules(box, rooms, lh: false)
    declare = lambda do |name, rows, lines, &value|
      forms = [room(rows, lines)] + (lh && lines.positive? ? [room_lh(rows, lines)] : [])
      forms.map { |form| "#{name}: #{value.call(form)};" }.join(' ')
    end
    rooms.sort.map do |kind, rows, lines, count|
      case kind
      when :d then "#{box} .r.d#{rows}-#{lines} > .k { #{declare.call('padding-top', rows, lines) { |v| yield v }} }"
      when :e then "#{box} .r.e#{rows}-#{lines} > .k { #{declare.call('padding-bottom', rows, lines) { |v| yield v }} }"
      when :n
        "#{box} .r.e#{rows}-#{lines} > .k.n#{count} { #{declare.call('padding-bottom', rows, lines - count + 1) { |v| yield v }} }"
      end
    end
  end

  # The rules of one switch group. neg is negative when the rows share one
  # place, and pos is its opposite. Where the rows are below each other,
  # each row but the last loses its negative margin, a cell gets the right
  # padding of a box with one row, and the room rules give no room.
  def group_rules(box, neg, pos, rooms, lh: false)
    pad = em(Config::CELL_PADDING_EM)
    [
      "#{box} .r.f { margin-right: #{switch('-100%', neg, '0px')}; }",
      "#{box} .k { padding-right: #{switch('0em', neg, pad, from_high: true)}; }"
    ] + room_rules(box, rooms, lh: lh) { |value| room_padding(switch('0px', pos, value)) }
  end

  def width_threshold(width)
    "#{width}ch + #{cell_padding} + #{Config::THRESHOLD_EXTRA_PX}px"
  end

  def width_group(box, width, rooms, lh: false)
    neg = "(#{width_threshold(width)} - 100%)"
    pos = "(100% - #{width}ch - #{cell_padding} - #{Config::THRESHOLD_EXTRA_PX}px)"
    group_rules(box, neg, pos, rooms, lh: lh)
  end

  # Only the ePub has size groups, so their rooms have the lh form too.
  def size_group(name, rooms)
    family, width, height = parse_size_class(name)
    factor = Config::BLOCKS.find { |block| block[:family] == family }.fetch(:factor)
    neg = "max(#{width}ch - 100%, #{em(height)} - #{factor}%)"
    pos = "min(100% - #{width}ch, #{factor}% - #{em(height)})"
    group_rules(".ix.#{name}", neg, pos, rooms, lh: true)
  end

  def m_number(name) = name[1..].to_i

  def sorted_groups(usage, pattern)
    usage.groups.keys.select { |name| name.match?(pattern) }.sort_by do |name|
      parsed = parse_size_class(name)
      parsed ? [parsed[1], parsed[2]] : [m_number(name)]
    end
  end

  def block(media, rules, indent = '')
    "#{indent}@media #{media} {\n#{rules.map { |rule| "#{indent}  #{rule}\n" }.join}#{indent}}\n"
  end

  # The fixed rules of the structure. The class twice on the box beats the
  # rules of master.css for "div.example-contents div" and
  # "div.example-contents table".
  def structure_rules(edition)
    gap = em(Config::LINE_GAP_EM)
    line = em(Config::LINE_HEIGHT_EM)
    pad = em(Config::TEXT_PADDING_EM)
    side = em(Config::CELL_PADDING_EM)
    math = em(Config::MATH_LINE_MARGIN_EM)
    border = edition == :online ? '1px dotted grey' : '1px dotted'
    # The ePub has a tbody around the rows of a box.
    child = edition == :online ? '.ix >' : '.ix > tbody >'
    # The strut of an empty cell: one line. In the ePub, in lh units after
    # the em form, as the room of the other rows.
    strut = edition == :online ? "height: #{line};" : "height: #{line}; height: 1lh;"
    rules = [
      # The box keeps an example whole at a page break. An ePub reader that
      # reads the @supports block below lets it break between two wrapped
      # lines. A reader that drops that block cuts an example by the order of
      # its elements, and a cut in a paired example would put glosses under
      # the wrong words.
      '.ix.ix { display: flow-root; text-align: left; padding-left: 1px; margin: 0; ' \
      'break-inside: avoid; page-break-inside: avoid; }',
      '.ix.ix::after { content: ""; display: block; clear: both; }',
      # widows and orphans: with the default of 2, Chromium moves the line
      # before the last one to the next page in a row that has one line more
      # than the other rows, and the rows then break at different lines.
      ".ix .r { display: block; float: left; width: 100%; box-sizing: border-box; font-style: normal; " \
      "font-weight: normal; line-height: #{line}; widows: 1; orphans: 1; }",
      '.ix .r.f { margin-right: -100%; }',
      # The right padding is 0, so a text can be 0.4em wider than the build
      # measured before it wraps. The switch rules set it to 0.4em where the
      # rows are below each other.
      # The cell has a margin of -1px, so it starts 1px before its row. A
      # cell of the greatest width then ends at the right edge of the row.
      # A reader whose row takes its width from its content (an HTML parse
      # adds a tbody around the rows) would else break the last letter of a
      # single word onto a line of its own.
      # The cell is an inline block in both editions. A grid cell would be a
      # block, and WebKit and Firefox find no phrase across two blocks.
      ".ix .k { display: inline-block; vertical-align: top; box-sizing: border-box; min-width: 0; " \
      "max-width: calc(100% + 1px); " \
      "padding: #{pad} 0 #{pad} #{side}; margin: 0 0 #{gap} -1px; border: 0; border-left: #{border}; " \
      "border-right: #{border}; white-space: normal; overflow-wrap: break-word; text-indent: 0; " \
      'break-inside: avoid; page-break-inside: avoid; }',
      # A box of one row: its cells have no width class. Online, the space
      # at the end of the cell text counts in the width of the cell too.
      ".ix.s .k { padding-right: #{edition == :online ? em(Config::ONE_ROW_PADDING_EM) : side}; }",
      # A cell lies over the cells of the other rows. Only the text takes a
      # pointer, so a pointer at a word reaches that word.
      '.ix .r, .ix .k { pointer-events: none; }',
      '.ix .k > .c { pointer-events: auto; }',
      # The text of a cell stays on the baseline. A reader that sizes each
      # line box to the glyphs in it (Apple Books) would raise a text at the
      # top of its line that has no tall letters, above the texts of the
      # other cells.
      # Online, the space at the end of the cell text stays in a copy:
      # without it, Chromium copies the words of two cells as one word. The
      # step writes the text with single spaces, none after a forced break,
      # and no line break character. A text in a cell with a width class
      # wraps before its end space, so the space moves no cell.
      *(edition == :online ? ['.ix .k > .c { white-space: pre-wrap; }'] : []),
      # Italic and bold on the text, not on the row: the ch unit of the cell
      # widths comes from the regular face of the row.
      '.ix .r.j .k > .c { font-style: italic; }',
      '.ix .r.g .k > .c { font-weight: bold; }',
      # The italic or bold text has other font metrics than the regular
      # strut of its cell. With the line height of the row, its inline box
      # would reach past the strut, and each line of the text would grow a
      # little: by half a pixel a line in Firefox and WebKit with some
      # fonts. The rows lie over each other and grow by different amounts,
      # so a long example drifts apart. With no line height of its own, the
      # text has an inline box of no height on its baseline, and the strut
      # alone gives the height of each line.
      '.ix .k > .c { line-height: 0; }',
      ".ix .k > .z { display: inline-block; vertical-align: top; #{strut} }",
      # An empty inline block has its baseline at its bottom edge. A reader
      # that places it on the baseline of its line (Apple Books) would raise
      # the line. A zero-width space gives the mark a line box, so its
      # baseline is the baseline of a line. The online edition needs no such
      # line, as it needs no empty lines (see blank_rules).
      *(edition == :online ? [] : [%(.ix .k > .z::before { #{silent('"\\200B"')} })]),
      # A forced break of a long cell text: an empty span.fb with a line
      # feed. The text stays one run, so a search, a copy and a screen
      # reader get each phrase across the break.
      %(#{FORCED_BREAK} { #{silent('"\\A"')} white-space: pre; }),
      # A comment of an itemized example was a paragraph, and is a span in
      # the box. master.css sets a span.comment smaller and upright, so the
      # comment takes the size and the style of its row again, as in the
      # old table.
      '.ix .k > .c .comment { font-size: inherit; font-style: inherit; }',
      # A subscript or a formula would make its line taller than the line
      # height, and the cell taller than the other cells of its column. A
      # subscript gets an inline box of no height. A formula is one box on
      # the line (the math element, or the inline block .math-nobreak around
      # it), so negative margins hold it in.
      '.ix .k > .c sub { line-height: 0; }',
      ".ix .k > .c math, .ix .k > .c .math-nobreak { margin-top: -#{math}; margin-bottom: -#{math}; }",
      # A group that keeps a formula with its punctuation (.math-keep,
      # white-space: nowrap) may wrap in a cell. The forced breaks keep each
      # of its lines to 20ch, but a column can be narrower than that.
      '.ix .k > .c .math-keep { text-wrap-mode: wrap; }',
      # A row of full width (an equation) below the word rows. A formula
      # does not wrap, so it scrolls in its own row.
      "#{child} .x { clear: both; margin: -#{gap} 0 #{gap} 0; overflow-x: auto; }"
    ]
  end

  # The rules of the boxes around an example (the classes rfw, rfe and rfo
  # of the build).
  def wrapper_rules(edition)
    gap = em(Config::LINE_GAP_EM)
    clip = edition == :online ? '' : ' overflow: clip visible;'
    rules = [
      # The margin below the last wrapped line moves to the wrapper, whose
      # plain margin is 0 everywhere. The class twice: master.css sets the
      # margin of "div.example-contents div".
      "div.rfw.rfw { overflow-x: auto; overflow-y: hidden;#{clip} " \
      "min-width: calc(#{em(Config::WRAPPER_MIN_WIDTH_EM)}); margin-bottom: calc(-#{gap}); }"
    ]
    # Online, an example in a cell of another table (the page of picture
    # captions): a table cell is never narrower than the least width of its
    # content. A wrapper of width 0 adds nothing to that least width, and
    # its minimum width gives it the whole cell. The outer table takes the
    # width of its box, or the cell would be only as wide as its text. The
    # ePub has no such table: the build turns it into blocks.
    if edition == :online
      # An example that ends with a wrapper (the build marks it with
      # the class rfw-end) gained a vertical scrollbar in the online
      # book (issue #591): the wrapper's bottom margin of -0.5em
      # collapses with the contents margin of 0.4em to -0.1em, so the
      # example's box ended a tenth of an em above its content. Raise
      # the ending wrapper's margin to -0.4em, so the two collapse to
      # 0, and take the tenth of an em back in the example's own
      # bottom margin. The ink and every following distance stay as
      # they were, in print as on screen.
      return rules + ['div.rfo > table { width: calc(100%); }',
                      'div.rfo td div.rfw.rfw { width: calc(0px); min-width: calc(100%); }',
                      'div.example-contents > div.rfw.rfw:last-child { margin-bottom: calc(-0.4em); }',
                      'div.example.rfw-end { margin-bottom: calc(-0.1em); }']
    end

    # master.css makes div.example, div.informaltable and div.table scroll
    # boxes (overflow-x: auto), and Chromium and Firefox do not split a
    # scroll box across pages. Around an example, the ePub clips the box of
    # the example. The rule uses the form with two values: a reader that
    # does not know it keeps the scroll box. display: flow-root keeps the formatting
    # context of the scroll box, so the margins of the content do not
    # collapse with the margins outside it.
    rules + [
      'div.rfe.rfe { overflow: clip visible; display: flow-root; }',
      # The title of an example stays with its first line.
      'div.rfe > div.example-title { break-after: avoid; page-break-after: avoid; }'
    ]
  end

  # The empty lines of a cell with fewer text lines than its row (class
  # bN). Apple Books places an inline-block cell by the baseline of its last
  # line box, whatever its vertical-align, so a cell with fewer lines would
  # stand lower than the other cells of its row. A block after the text
  # (::after) holds one line box, N lines below the last text line. Its
  # margins take back its height, so the cell keeps the height that its
  # padding gives it, also in a reader without generated content.
  #
  # Where the rows stand below each other, the room padding is 0, and the
  # block moves up onto the last text line, so nothing changes there. A
  # margin of the block can not see the width of the row, so the switch
  # reads the state from the width of the cell: the switch rules give a cell
  # of a width class a right padding of 0.4em where the rows stand below
  # each other, and 0 where they share one place. The width of its content
  # is then wN ch or wN ch + 0.4em. A cell of a box with one row has no width
  # class, and its padding is always the room of its row.
  #
  # The empty lines are for readers of the ePub that place a cell by its last
  # line (Apple Books). The online edition has none: a browser places the
  # cell by vertical-align, and Firefox does not find a phrase of several
  # words across a cell whose generated line holds text.
  def blank_rules(usage, edition)
    return [] if edition == :online

    line = em(Config::LINE_HEIGHT_EM)
    forms = ->(&value) { [value.call(line), value.call('1lh')] }
    declare = ->(name, values) { values.map { |value| "#{name}: #{value};" }.join(' ') }
    # In the ePub, each length stands in max() for Kindle, with a lower
    # bound that the value never goes below.
    bound = ->(value, floor) { "max(#{value}, #{floor})" }
    rules = usage.blanks.map(&:last).uniq.sort.map do |count|
      top = forms.call { |unit| bound.call("calc(#{count - 1} * #{unit})", '0px') }
      bottom = forms.call { |unit| bound.call("calc(#{count} * -#{unit})", "calc(#{count} * -#{unit})") }
      ".ix .k.b#{count}::after { #{declare.call('margin-top', top)} #{declare.call('margin-bottom', bottom)} }"
    end
    rules += usage.blanks.reject { |width, _| width.nil? }.sort.map do |width, count|
      size = number(width.to_f / Config::WIDTH_STEPS_PER_CH)
      value = "(100% - #{size}ch - #{em(Config::CELL_PADDING_EM / 2)})"
      gain = Config::SWITCH_GAIN
      room = ->(unit) { "clamp(0px, clamp(-1px, #{value} * #{gain}, 1px) * #{gain}, #{count} * #{unit})" }
      top = forms.call { |unit| bound.call("calc(#{room.call(unit)} - #{unit})", "-#{unit}") }
      bottom = forms.call { |unit| bound.call("calc(0px - #{room.call(unit)})", "calc(#{count} * -#{unit})") }
      ".ix .k.w#{width}.b#{count}::after { #{declare.call('margin-top', top)} #{declare.call('margin-bottom', bottom)} }"
    end
    counts = usage.blanks.map(&:last).uniq.sort
    return rules if counts.empty?

    # A zero-width space: the line box has no width, so it does not widen a
    # cell without a width class.
    # The block is at least one line high: a reader that drops the zero-width
    # space would give an empty block, whose margins would collapse through
    # each other and take back one line too many.
    rules << "#{counts.map { |count| ".ix .k.b#{count}::after" }.join(', ')} { #{silent('"\\200B"')} display: block; " \
             "min-height: max(#{line}, 0px); min-height: max(1lh, 0px); }"
  end

  # The rules for the widths, the room and the size switch.
  def size_rules(usage, edition)
    rules = usage.widths.sort.map do |width|
      size = number(width.to_f / Config::WIDTH_STEPS_PER_CH)
      ".ix .k.w#{width} { width: calc(#{size}ch + #{cell_padding} + 2px); }"
    end
    rules += blank_rules(usage, edition)
    rules += room_rules('.ix', usage.rooms, lh: edition != :online) { |value| room_padding("calc(#{value})") }
    m_groups = sorted_groups(usage, /\Am\d+\z/)
    if edition == :online
      m_groups.each { |name| rules.concat(width_group(".ix.#{name}", m_number(name), usage.groups[name])) }
    else
      family = Config::BLOCKS[0][:family]
      sorted_groups(usage, /\A#{family}\d/).each { |name| rules.concat(size_group(name, usage.groups[name])) }
    end
    m_groups.each do |name|
      rules << ".ix.#{name} { min-width: calc(#{width_threshold(m_number(name))}); min-width: clamp(0px, 0px, 0px); }"
    end
    rules
  end

  # Kindle applies no declaration with max() or clamp(), so each length of
  # the structure in the ePub stands inside max(). Kindle then shows its
  # plain table, and every other reader gets the same value: max(V, 0px)
  # for a length that is not negative, max(V, V) for a negative length.
  KINDLE_BLIND = %w[width min-width max-width height min-height max-height margin margin-left margin-right
                    margin-top margin-bottom padding padding-left padding-right padding-top padding-bottom].freeze

  def top_level_parts(value)
    parts = []
    depth = 0
    current = +''
    value.each_char do |char|
      depth += 1 if char == '('
      depth -= 1 if char == ')'
      if char == ' ' && depth.zero?
        parts << current unless current.empty?
        current = +''
      else
        current << char
      end
    end
    parts << current unless current.empty?
    parts
  end

  def kindle_blind_length(part)
    return part if part.match?(/\A(auto|none|inherit|initial|unset)\z/) || part.start_with?('max(')
    return 'max(0px, 0px)' if part.match?(/\A0(\.0+)?\z/)
    return "max(#{part}, #{part})" if part.start_with?('-')
    # The margin of a row that is not the last, from -100% to 0.
    return "max(#{part}, -100%)" if part.start_with?('clamp(-100%,')
    raise Error, "a negative length in a function: #{part}" if part.match?(/\A(calc|clamp)\(\s*-/)

    "max(#{part}, 0px)"
  end

  # Each declaration of a rule body for the ePub: lengths inside max(), and
  # !important on each padding. Some readers set the top and bottom padding
  # of a td in a way that wins over a normal rule, and the room for the
  # other rows is such a padding.
  def epub_declarations(body)
    body.split(';').map(&:strip).reject(&:empty?).map do |declaration|
      name, value = declaration.split(':', 2).map(&:strip)
      important = value.end_with?('!important')
      value = value.delete_suffix('!important').strip if important
      value = top_level_parts(value).map { |part| kindle_blind_length(part) }.join(' ') if KINDLE_BLIND.include?(name)
      important ||= name.start_with?('padding')
      "#{name}: #{value}#{' !important' if important}"
    end.join('; ')
  end

  def epub_rule(rule)
    match = /\A(.*?) \{ (.*?) \}\z/.match(rule)
    raise Error, "an unexpected rule: #{rule}" unless match

    "#{match[1]} { #{epub_declarations(match[2])}; }"
  end

  # The declarations of a generated text: first the text alone, then the
  # text with an empty alternative text, so that a screen reader says
  # nothing for it. A reader that does not know the second form keeps the
  # first.
  def silent(text) = "content: #{text}; content: #{text} / \"\";"

  # The rules with generated content. If Kindle can read them, Amazon
  # delivers the book as fixed pages, so in the ePub they stand in a block
  # that Kindle does not read.
  # The forced break is the one exception (see stylesheet): it stands at
  # the top level, as the br that it replaces reached every reader.
  def generated?(rule) = rule.match?(/::(after|before)\b[^{]*\{[^}]*\bcontent:/)

  # The whole stylesheet of an edition.
  def stylesheet(usage, edition)
    online = edition == :online
    structure = structure_rules(edition) + size_rules(usage, edition)
    css = +"#{HEADER}\n"
    # Online, a print keeps the layout too: without it, the div and span
    # elements of a box print as plain lines of words. The ePub keeps its
    # screen block, because its table elements print as a plain table.
    if online
      css << block(ONLINE_MEDIA, wrapper_rules(edition) + structure)
      return css
    end

    # The forced break stands at the top level: each reader that knows
    # generated content breaks the line, as it did at a br. The other
    # generated content stands in a block that Kindle does not read.
    forced_break = structure.select { |rule| rule.start_with?(FORCED_BREAK) }
    generated = structure.select { |rule| generated?(rule) } - forced_break
    structure = (structure - generated - forced_break).map { |rule| epub_rule(rule) }
    # Every rule that a reader needs stands in "@media screen": some readers
    # drop each @supports block and each "@media not" block.
    css << block(Config::BLOCKS[0][:media], wrapper_rules(edition) + structure)
    Config::BLOCKS[1..].each do |later|
      rules = sorted_groups(usage, /\A#{later[:family]}\d/).flat_map { |name| size_group(name, usage.groups[name]) }
      css << block(later[:media], rules.map { |rule| epub_rule(rule) })
    end
    # A reader that reads @supports gets the width half of the switch too,
    # and breaks an example between two wrapped lines.
    m_groups = sorted_groups(usage, /\Am\d+\z/)
    supports = m_groups.flat_map { |name| width_group(".ix.ix.#{name}", m_number(name), usage.groups[name], lh: true) }
                       .map { |rule| epub_rule(rule) }
    # The examples of the picture captions page stay whole: a page break
    # inside one would split a short example away from its label. The keep
    # rule comes after the rule that lets the other examples break, and its
    # selector is more specific.
    supports += [
      'div.rfe.rfe, div.rfe > div.example-contents, div.rfw.rfw, .ix.ix.ix { break-inside: auto; page-break-inside: auto; }',
      'div.rfl .ix.ix.ix { break-inside: avoid; page-break-inside: avoid; }'
    ]
    css << "@supports (display: flex) {\n#{block('screen', supports, '  ')}}\n"
    # The ePub table has a tbody around its rows, so an XHTML parser and an
    # HTML parser build the same tree. The rules select a row as a child of
    # the tbody. The tbody adds no box (display: contents): with a block
    # between the box and its floated rows, WebKit cuts the first line of
    # cells at the edge of a page column instead of moving the line to the
    # next column. A reader without display: contents keeps the block. The
    # row of full width and its cell are blocks, and the hidden cell td.kr
    # is for Kindle only.
    css << "table.ix { display: block; border-collapse: separate; border-spacing: 0; width: auto; }\n"
    css << "table.ix > tbody { display: block; display: contents; }\n"
    css << "#{epub_rule('.ix > tbody > tr.x, .ix > tbody > tr.x > td { display: block; padding: 0; text-align-last: auto; }')}\n"
    css << ".ix .kr { display: none; }\n"
    # The page of picture captions: the build turns its table into blocks,
    # a label above each caption. The label is a div: Play Books spreads a
    # short paragraph over the whole line.
    css << "div.rfl > div.rfr { margin: 0; padding: 0.4em 0; }\n"
    css << "div.rfl > div.rfr + div.rfr { border-top: 1px dotted grey; }\n"
    css << 'div.rfl > div.rfr > div.rfh { margin: 0 0 0.3em 0; text-indent: 0; text-align: left; text-align-last: left; ' \
           "break-after: avoid; page-break-after: avoid; }\n"
    css << "div.rfl > div.rfr > div.rfd { margin: 0; text-indent: 0; text-align: left; text-align-last: auto; }\n"
    # A translation stands at the left, below its example: master.css
    # centers a table, and only the tables inside div.example-contents get a
    # margin of 0 there. The others stand in a caption block or right in a
    # section (the catalogue and the sample dialogue). Only a translation
    # table keeps the class interlinear-gloss: a box does not have it.
    css << 'div.rfd > div.informaltable > table, div.example-contents > div.informaltable > table, ' \
           "section > div.informaltable > table.interlinear-gloss { margin-left: 0; margin-right: 0; }\n"
    forced_break.each { |rule| css << "#{rule}\n" }
    css << block('not amzn-kf8', generated)
    css << block('amzn-kf8', kindle_rules(usage))
    css << block(KOREADER_MEDIA, koreader_rules)
    RUBY_RULES.each { |rule| css << "#{rule}\n" } if usage.ruby.positive?
    css
  end

  # The ruby paragraphs of the ruby ePub, with the rules of the
  # probe books that Kindle showed as a normal book: the gloss over its word
  # at full size (Kindle shows ruby text at half size), and room for it in
  # the line height. The word (span.b) and the gloss (span.g) of a pair do
  # not break, so a line breaks only between pairs. They stand at the top
  # level, for Kindle. A paragraph
  # with no ruby (exw) needs no room. A row of full width (exx) stands at
  # the left, as in a box.
  RUBY_RULES = [
    '.exr { line-height: 3; font-style: italic; margin: 0.6em 0; text-align: left; }',
    '.exr rt { font-style: normal; }',
    '.exr rt .g { font-size: 200%; font-weight: bold; }',
    '.exr .b, .exr .g { white-space: nowrap; }',
    '.exr.exw { line-height: normal; }',
    # The bottom padding holds a display equation's room (reading.css
    # gives the equation a quarter em at its bottom and takes it back
    # with a negative margin, which would otherwise collapse through
    # this block), and a negative bottom margin takes the room back
    # below the block. The class twice, as master.css sets the margin
    # and padding of "div.example-contents div" to 0.
    '.exx.exx { margin-bottom: -0.25em; padding-bottom: 0.25em; text-align: left; }',
    # The table that holds such a block: the same padding and negative
    # margin, so the equation's room ends inside the example.
    'div.informaltable:has(> div.exx) { margin-bottom: -0.25em; padding-bottom: 0.25em; }'
  ].freeze

  ONLINE_MEDIA = 'screen, print'

  # The selector of the forced break of a long cell text.
  FORCED_BREAK = '.ix .k > .c .fb::before'

  # The media feature -cr-max-cre-dom-version is known only to the engine
  # of KOReader (crengine), and its own epub.css uses it. The value is
  # larger than any version, so the query is true in each version that knows
  # the feature, and false in every other reader.
  KOREADER_MEDIA = '(-cr-max-cre-dom-version: 99999999)'

  # KOReader reads the rules without a length (display, float) and drops
  # each declaration with max(). Each row would then be a float with no
  # width, and a short gloss row would stand beside its Lojban row. This
  # block gives it the plain table, with the lengths of the Kindle block.
  # The hidden cell td.kr stays hidden through the rule at the top level.
  def koreader_rules
    [
      'table.ix.ix { display: table; border-collapse: collapse; margin: 0.3em 0; padding: 0; }',
      'table.ix.ix > tbody { display: table-row-group; }',
      'table.ix.ix > tbody > tr.r { display: table-row; float: none; margin: 0; }',
      'table.ix.ix > tbody > tr.r > td.k { display: table-cell; padding: 0.2em 0.4em; margin: 0; vertical-align: top; ' \
      'text-align: left; }',
      # The empty lines of a cell (bN) and the line of the empty mark belong
      # to the layout only.
      'table.ix.ix > tbody > tr.r > td.k::after, table.ix.ix > tbody > tr.r > td.k > .z::before { display: none; }',
      'table.ix.ix > tbody > tr.x { display: table-row; }',
      'table.ix.ix > tbody > tr.x > td { display: table-cell; padding: 0.2em 0.4em; text-align: left; }'
    ]
  end

  # Kindle reads only this block of the layout rules: every length of the
  # structure stands inside max(). It shows a plain table, and keeps the
  # boxes around it as they are without the layout. The cell td.kr is a
  # real cell there: Kindle does not cut a table between the rows of a cell.
  # A td.kr of class ptN gets its top padding (Config::KR_ROW), with the
  # priority of the probe books that tested it. It has no padding on the
  # left and the right: its em space is wider than the no-break space of a
  # td.kr with no class, and with no side padding the cell is still no
  # wider than that one, so the table shows no less of its last word.
  # Kindle stops a cut by the line height and the top padding of the cell,
  # which this does not change.
  def kindle_rules(usage)
    [
      'div.rfw.rfw.rfw { overflow: visible; overflow-x: auto; min-width: 0; margin-bottom: 0; ' \
      'break-inside: avoid; page-break-inside: avoid; }',
      'div.rfe.rfe.rfe { overflow: visible; overflow-x: auto; }',
      'table.ix { border-collapse: collapse; margin: 0.3em 0; }',
      # Kindle applies no display to a table element: a safeguard only. A
      # box inside a table cell would get them, so the ePub has none there.
      'table.ix.ix > tbody { display: table-row-group; }',
      'table.ix tr.r > td { padding: 0.2em 0.4em; border-left: 1px dotted; border-right: 1px dotted; ' \
      'vertical-align: top; text-align: left; }',
      'table.ix tr.j > td { font-style: italic; }',
      'table.ix tr.g > td { font-weight: bold; }',
      'table.ix tr.x > td { padding: 0.2em 0.4em; text-align: left; }',
      # Kindle shows the inline block around a formula in a cell as a block.
      'table.ix.ix.ix tr.r > td .math-nobreak { display: inline; }',
      'table.ix.ix tr.r > td.kr { display: table-cell; }'
    ] + usage.kr_paddings.sort.map do |padding|
      "table.ix tr.r > td.kr.pt#{padding} { padding-top: #{em(padding / 100.0)} !important; " \
        'padding-left: 0 !important; padding-right: 0 !important; }'
    end
  end

  def pages(dir)
    Dir.glob('**/*.{html,xhtml}', base: dir).sort.reject { |path| path.start_with?('assets/') }
  end

  def collect(dir)
    usage = Usage.new
    pages(dir).each do |path|
      # Every page must parse. A page counts if its root is the XHTML html
      # element, whatever the order of its attributes.
      document = Nokogiri::XML(File.read(File.join(dir, path))) { |config| config.strict.nonet }
      root = document.root
      next unless root && root.name == 'html' && root.namespace&.href == 'http://www.w3.org/1999/xhtml'

      usage.add_document(document, path)
    end
    usage
  end
end

if $PROGRAM_NAME == __FILE__
  edition, dir = ARGV
  unless %w[online epub].include?(edition) && dir && File.directory?(dir)
    warn 'Usage: interlinear_reflow_css.rb online|epub DIR'
    exit 2
  end
  begin
    usage = InterlinearReflow.collect(dir)
    unless usage.plain.empty?
      warn "interlinear: #{usage.plain.length} tables left plain for unknown content:"
      usage.plain.each { |line| warn "  #{line}" }
      exit 1
    end
    final = File.join(dir, 'final.css')
    css = File.read(final)
    raise InterlinearReflow::Error, "#{final} already holds the rules" if css.include?(InterlinearReflow::HEADER)

    File.write(final, "#{css.chomp}\n#{InterlinearReflow.stylesheet(usage, edition.to_sym)}")
    warn "interlinear: #{usage.tables} examples, #{usage.ruby} ruby paragraphs, #{usage.widths.length} width classes, " \
         "#{usage.groups.length} switch groups"
  rescue InterlinearReflow::Error, Nokogiri::XML::SyntaxError => error
    warn "interlinear: #{error.message}"
    exit 1
  end
end
