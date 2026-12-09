# frozen_string_literal: true

# The style rules of the interlinear examples that wrap (issue #443).
#
#   ruby scripts/interlinear_reflow_css.rb online|epub DIR
#
# The command reads every page in DIR after the HTML cleanup, collects the
# layout classes of the interlinear tables, and appends the rules for them
# to DIR/final.css. Every number comes from InterlinearReflow::Config.
# The command stops if a table with word rows was left plain, because the
# measuring code did not know its content.
require 'nokogiri'
require 'set'
require_relative 'interlinear_reflow'

module InterlinearReflow
  HEADER = '/* Interlinear examples that wrap to the screen width (issue #443). */'

  # The layout classes that the pages use.
  class Usage
    attr_reader :widths, :rooms, :groups, :plain, :tables

    def initialize
      @widths = Set.new
      # Room classes: [:d, R, A], [:e, R, B] and [:n, R, B, N].
      @rooms = Set.new
      # The room classes of the tables of each m class and size class.
      @groups = Hash.new { |hash, key| hash[key] = Set.new }
      @plain = []
      @tables = 0
    end

    def add_document(document, name)
      document.xpath('//*[local-name()="table"]').each do |table|
        next unless InterlinearReflow.interlinear_table?(table)

        word_rows = InterlinearReflow.rows(table).select { |row| InterlinearReflow.word_row?(row) }
        next if word_rows.empty?

        unless InterlinearReflow.classes(table).include?('rf')
          @plain << "#{name}: #{InterlinearReflow.table_label(table)}"
          next
        end
        @tables += 1
        add_table(table, word_rows, name)
      end
    end

    def add_table(table, word_rows, name)
      table_classes = InterlinearReflow.classes(table) - %w[interlinear-gloss interlinear-gloss-itemized rf]
      used = Set.new
      word_rows.each do |row|
        row_classes = InterlinearReflow.classes(row) - %w[jbo gloss w o]
        below = nil
        row_classes.each do |cls|
          case cls
          when /\Ad(\d+)-(\d+)\z/ then used << [:d, $1.to_i, $2.to_i]
          when /\Ae(\d+)-(\d+)\z/ then used << (below = [:e, $1.to_i, $2.to_i])
          else raise Error, "#{name}: unknown row class #{cls}"
          end
        end
        InterlinearReflow.cells(row).each do |cell|
          InterlinearReflow.classes(cell).each do |cls|
            case cls
            when /\Aw(\d+)\z/ then @widths << $1.to_i
            when /\An(\d+)\z/
              raise Error, "#{name}: a cell of #{$1} lines in a row without room below" unless below

              used << [:n, below[1], below[2], $1.to_i]
            else raise Error, "#{name}: unknown cell class #{cls}"
            end
          end
        end
      end
      @rooms.merge(used)
      table_classes.each do |cls|
        # s: a single-column table. rfs: a part split off the table before
        # it. Neither has rules of its own.
        if %w[s rfs].include?(cls)
          next
        elsif cls.match?(/\Am\d+\z/) || InterlinearReflow.parse_size_class(cls)
          @groups[cls].merge(used)
        else
          raise Error, "#{name}: unknown table class #{cls}"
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

  # The rules of one switch group. neg is negative when the rows share one
  # place, and pos is its opposite.
  def group_rules(selector, neg, pos, rooms)
    rules = [
      "#{selector} tr.o { margin-left: #{switch('-100% + 1px', neg, '0px')}; }",
      "#{selector} tr.w > td { padding-right: " \
      "#{switch(em(Config::CELL_PADDING_EM), neg, em(Config::BELOW_RIGHT_PADDING_EM), from_high: true)}; }"
    ]
    rooms.sort.each do |kind, rows, lines, count|
      case kind
      when :d
        rules << "#{selector} tr.d#{rows}-#{lines} > td { padding-top: #{switch('0px', pos, room(rows, lines))}; }"
      when :e
        rules << "#{selector} tr.e#{rows}-#{lines} > td { padding-bottom: #{switch('0px', pos, room(rows, lines))}; }"
      when :n
        rules << "#{selector} tr.e#{rows}-#{lines} > td.n#{count} { padding-bottom: " \
                 "#{switch('0px', pos, room(rows, lines - count + 1))}; }"
      end
    end
    rules
  end

  def width_threshold(width)
    "#{width}ch + #{cell_padding} + #{Config::THRESHOLD_EXTRA_PX}px"
  end

  def width_group(selector, width, rooms)
    neg = "(#{width_threshold(width)} - 100%)"
    pos = "(100% - #{width}ch - #{cell_padding} - #{Config::THRESHOLD_EXTRA_PX}px)"
    group_rules(selector, neg, pos, rooms)
  end

  def size_group(name, rooms)
    family, width, height = parse_size_class(name)
    factor = Config::BLOCKS.find { |block| block[:family] == family }.fetch(:factor)
    neg = "max(#{width}ch - 100%, #{em(height)} - #{factor}%)"
    pos = "min(100% - #{width}ch, #{factor}% - #{em(height)})"
    group_rules("table.rf.#{name}", neg, pos, rooms)
  end

  def m_number(name) = name[1..].to_i

  def sorted_groups(usage, pattern)
    usage.groups.keys.select { |name| name.match?(pattern) }.sort_by do |name|
      parsed = parse_size_class(name)
      parsed ? [parsed[1], parsed[2]] : [m_number(name)]
    end
  end

  def block(media, rules)
    "@media #{media} {\n#{rules.map { |rule| "  #{rule}\n" }.join}}\n"
  end

  # The whole stylesheet of an edition.
  def stylesheet(usage, edition)
    online = edition == :online
    color = online ? 'grey' : 'currentColor'
    gap = em(Config::LINE_GAP_EM)
    line = em(Config::LINE_HEIGHT_EM)
    pad = em(Config::TEXT_PADDING_EM)
    wrapper = online ? '' : ' overflow: clip visible;'
    first = [
      # The margin below the last wrapped line moves to the wrapper, whose
      # plain margin is 0 everywhere. A table outside an example (the
      # catalogue of selma'o) keeps its plain margin of 0.4em. The class
      # twice: master.css sets the margin of "div.example-contents div".
      "div.rfw.rfw { overflow-x: auto; overflow-y: hidden;#{wrapper} min-width: calc(#{em(Config::WRAPPER_MIN_WIDTH_EM)}); " \
      "margin-bottom: calc(-#{gap}); }",
      # The class twice: master.css sets the padding and the margin of
      # "div.example-contents table" to 0, which beats a single class.
      'table.rf.rf { display: flex; flex-wrap: wrap; align-content: flex-start; text-align: left; ' \
      "padding-left: calc(1px); break-inside: avoid; page-break-inside: avoid; }",
      'table.rf > tbody { display: contents; }',
      'table.rf tr.w { display: flex; flex-wrap: wrap; align-content: flex-start; flex-grow: 0; flex-shrink: 0; ' \
      'flex-basis: calc(100%); min-width: calc(0px); margin-right: calc(-1px); box-sizing: border-box; ' \
      'font-style: normal; font-weight: normal; }',
      'table.rf tr.w > td { display: flex; flex-grow: 0; flex-shrink: 0; align-items: flex-start; ' \
      'box-sizing: border-box; min-width: calc(0px); max-width: clamp(0px, 100%, 100%); ' \
      "padding-top: calc(0em); padding-bottom: calc(0em); margin-left: calc(-1px); margin-bottom: calc(#{gap}); " \
      'border-left-style: dotted; border-right-style: dotted; border-left-width: calc(1px); border-right-width: calc(1px); ' \
      "border-left-color: #{color}; border-right-color: #{color}; break-inside: avoid; page-break-inside: avoid; }",
      "table.rf tr.w > td > .c { flex: none; z-index: 1; line-height: calc(#{line}); min-height: calc(#{line}); " \
      "padding-top: calc(#{pad}); padding-bottom: calc(#{pad}); max-width: calc(100% + #{cell_padding}); " \
      'overflow-wrap: break-word; }',
      'table.rf.s tr.w > td > .c { max-width: calc(100%); }',
      'table.rf tr.jbo > td > .c { font-style: italic; }',
      'table.rf tr.gloss > td > .c { font-weight: bold; }',
      # A subscript or a formula would make its line taller than the line
      # height, and the cell taller than the other cells of its column. A
      # formula is one box on the line (the math element, or the inline
      # block .math-nobreak around it), so negative margins hold it in.
      'table.rf tr.w > td > .c sub { line-height: calc(0em); }',
      "table.rf tr.w > td > .c math, table.rf tr.w > td > .c .math-nobreak { margin-top: calc(-#{em(Config::MATH_LINE_MARGIN_EM)}); " \
      "margin-bottom: calc(-#{em(Config::MATH_LINE_MARGIN_EM)}); }",
      # A group that keeps a formula with its punctuation (.math-keep, white-space:
      # nowrap) may wrap in a cell. The forced breaks keep each of its lines
      # to 20ch, but a column can be narrower than that (200% on a phone).
      # text-wrap-mode is newer than flexbox in every engine, so a reader
      # without flexbox does not apply it.
      'table.rf tr.w > td > .c .math-keep { text-wrap-mode: wrap; }'
    ]
    usage.widths.sort.each do |width|
      size = number(width.to_f / Config::WIDTH_STEPS_PER_CH)
      first << "table.rf td.w#{width} { flex-basis: calc(#{size}ch + #{cell_padding} + 2px); }"
    end
    first << 'table.rf tr.o { margin-left: calc(-100% + 1px); }'
    usage.rooms.sort.each do |kind, rows, lines, count|
      case kind
      when :d then first << "table.rf tr.d#{rows}-#{lines} > td { padding-top: calc(#{room(rows, lines)}); }"
      when :e then first << "table.rf tr.e#{rows}-#{lines} > td { padding-bottom: calc(#{room(rows, lines)}); }"
      when :n
        first << "table.rf tr.e#{rows}-#{lines} > td.n#{count} { padding-bottom: calc(#{room(rows, lines - count + 1)}); }"
      end
    end
    m_groups = sorted_groups(usage, /\Am\d+\z/)
    if online
      m_groups.each { |name| first.concat(width_group("table.rf.#{name}", m_number(name), usage.groups[name])) }
    else
      family = Config::BLOCKS[0][:family]
      sorted_groups(usage, /\A#{family}\d/).each { |name| first.concat(size_group(name, usage.groups[name])) }
    end
    m_groups.each do |name|
      first << "table.rf.#{name} { min-width: calc(#{width_threshold(m_number(name))}); min-width: clamp(0px, 0px, 0px); }"
    end
    first << 'table.rf tr.x { display: flex; flex-grow: 0; flex-shrink: 0; flex-basis: calc(100%); min-width: calc(0px); }'
    # A formula does not wrap. If it is wider than the column, it scrolls in
    # its own row, because the wrapper of the ePub clips. The row has no
    # minimum width, or it would keep the width of the formula.
    first << "table.rf tr.x > td { flex: none; box-sizing: border-box; width: calc(100%); margin: calc(-#{gap}) 0 calc(#{gap}) 0; " \
             'overflow-x: auto; }'
    # A table with the layout in a cell of another table (the page of
    # picture captions): a table cell is never narrower than the least width
    # of its content, which for the layout is its widest column. A wrapper
    # of width 0 adds nothing to that least width, and its minimum width
    # gives it the whole cell. The outer table takes the width of its box,
    # or the cell would be only as wide as its plain text.
    first << 'div.rfo > table { width: calc(100%); }'
    first << 'div.rfo td div.rfw.rfw { width: calc(0px); min-width: calc(100%); }'
    # master.css makes div.example, div.informaltable and div.table scroll
    # boxes (overflow-x: auto), and Chromium and Firefox do not split a
    # scroll box across pages. Around a table with the layout, the ePub
    # clips the box of an example. The box of an outer table shows what it
    # does not hold, which only happens below a column of about 10em. A
    # reader without clip keeps the scroll box. Both rules use the form with
    # two values. Every engine that parses that form also has calc() and
    # flexbox, so a reader that drops the width rules above drops this rule
    # too, and keeps the formatting context of the scroll box. (The
    # one-value form would lose it there.) Without the scroll box, the box
    # would also lose its own formatting context, and the margins of its
    # content would collapse with the margins outside it. display: flow-root
    # keeps that context, so the space around an example stays as online.
    # Every engine with clip knows flow-root. The class twice beats the
    # single class of master.css.
    first << 'div.rfe.rfe { overflow: clip visible; display: flow-root; }' unless online
    first << 'div.rfo.rfo { overflow: visible visible; display: flow-root; }' unless online

    css = +"#{HEADER}\n"
    css << block(Config::BLOCKS[0][:media], first)
    return css if online

    Config::BLOCKS[1..].each do |later|
      rules = sorted_groups(usage, /\A#{later[:family]}\d/).flat_map { |name| size_group(name, usage.groups[name]) }
      css << block(later[:media], rules)
    end
    # master.css keeps every div.informaltable, the wrapper too, from a page
    # break, and the first block keeps the table from one. WebKit then
    # misplaces a table that fits on the page when it moves the two boxes
    # to the next page. The table keeps its rule, so the wrapper needs none.
    # A reader without flexbox shows a plain table and keeps the rule of
    # master.css on the wrapper.
    supports = ['div.rfw.rfw { break-inside: auto; page-break-inside: auto; }']
    supports += m_groups.flat_map { |name| width_group("table.rf.rf.#{name}", m_number(name), usage.groups[name]) }
    css << "@supports (display: flex) {\n#{block('screen', supports).gsub(/^/, '  ')}}\n"
    css << block('amzn-kf8', kindle_rules)
    css
  end

  # The Kindle block sets every property of the other blocks back to the
  # value of the plain table. The class rf five times wins over every rule
  # of the other blocks.
  def kindle_rules
    table = "table#{'.rf' * 5}"
    [
      'div.rfw.rfw.rfw { overflow: visible; overflow-x: auto; min-width: 0; margin-bottom: 0; ' \
      'break-inside: avoid; page-break-inside: avoid; }',
      'div.rfe.rfe.rfe { overflow: visible; overflow-x: auto; }',
      'div.rfo.rfo.rfo { overflow: visible; overflow-x: auto; }',
      'div.rfo.rfo.rfo > table { width: auto; }',
      'div.rfo.rfo.rfo td div.rfw.rfw.rfw { width: auto; min-width: 0; }',
      # No text-align: the first block sets the value that master.css gives
      # a table on screen, so the plain table has it too.
      "#{table} { display: table; padding-left: 0; min-width: 0; " \
      'break-inside: auto; page-break-inside: auto; }',
      "#{table} > tbody { display: table-row-group; }",
      "#{table} tr.w, #{table} tr.x { display: table-row; box-sizing: content-box; margin-left: 0; " \
      'margin-right: 0; min-width: 0; }',
      "#{table} tr.w > td, #{table} tr.x > td { display: table-cell; box-sizing: content-box; width: auto; " \
      "min-width: 0; max-width: none; margin: 0; padding: #{em(Config::TEXT_PADDING_EM)} #{em(Config::CELL_PADDING_EM)}; " \
      'break-inside: auto; page-break-inside: auto; }',
      "#{table} tr.x > td { overflow: visible; }",
      "#{table} tr.w > td { border-left: 1px dotted currentColor; border-right: 1px dotted currentColor; }",
      "#{table} tr.w > td:first-child { border-left: 0; }",
      "#{table} tr.w > td:last-child { border-right: 0; }",
      "#{table} tr.jbo { font-style: italic; }",
      "#{table} tr.gloss { font-weight: bold; }",
      "#{table} tr.w > td > .c sub { line-height: inherit; }",
      "#{table} tr.w > td > .c math, #{table} tr.w > td > .c .math-nobreak { margin-top: 0; margin-bottom: 0; }",
      "#{table} tr.w > td > .c .math-keep { text-wrap-mode: nowrap; }",
      "#{table} tr.w > td > .c { line-height: inherit; min-height: 0; padding-top: 0; padding-bottom: 0; " \
      'max-width: none; overflow-wrap: normal; z-index: auto; }'
    ]
  end

  def pages(dir)
    Dir.glob('**/*.{html,xhtml}', base: dir).sort.reject { |path| path.start_with?('assets/') }
  end

  def collect(dir)
    usage = Usage.new
    pages(dir).each do |path|
      text = File.read(File.join(dir, path))
      next unless text.include?('<html xmlns=')

      document = Nokogiri::XML(text) { |config| config.strict.nonet }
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
    warn "interlinear: #{usage.tables} tables, #{usage.widths.length} width classes, " \
         "#{usage.groups.length} switch groups"
  rescue InterlinearReflow::Error, Nokogiri::XML::SyntaxError => error
    warn "interlinear: #{error.message}"
    exit 1
  end
end
