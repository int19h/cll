#!/usr/bin/env ruby
# frozen_string_literal: true

# Interlinear examples that wrap (issue #443): the HTML step and the rules.
# Run from anywhere: ruby scripts/test-interlinear-reflow.rb

require 'minitest/autorun'
require 'nokogiri'
require 'open3'
require 'tmpdir'

ROOT = File.expand_path('..', __dir__)
require File.join(ROOT, 'scripts/interlinear_reflow_css')

R = InterlinearReflow

def page(body)
  Nokogiri::XML(<<~XML) { |config| config.strict.nonet }
    <html xmlns="http://www.w3.org/1999/xhtml"><body>#{body}</body></html>
  XML
end

def table(rows, wrapper: true)
  html = +'<table class="interlinear-gloss">'
  rows.each do |kind, cells|
    if %w[jbo gloss].include?(kind.split.first)
      lang = kind.start_with?('jbo') ? ' lang="jbo" xml:lang="jbo"' : ''
      html << %(<tr class="#{kind}"#{lang}>#{cells.map { |cell| "<td>#{cell}</td>" }.join}</tr>)
    else
      html << %(<tr class="#{kind}"><td colspan="#{cells}">#{kind}</td></tr>)
    end
  end
  html << '</table>'
  wrapper ? %(<div class="informaltable">#{html}</div>) : html
end

def example(*tables, id: 'ex1')
  %(<div class="example" id="#{id}"><div class="example-contents">#{tables.join}</div></div>)
end

def tables(document) = document.xpath('//*[local-name()="table"]').to_a
def rows_of(node) = R.rows(node).to_a
def cell_texts(row) = R.cells(row).map { |cell| cell.text }
def classes_of(node) = node['class'].to_s.split

FIRST = [['jbo', %w[lo nanmu cu]], ['gloss', %w[The man [is]]]].freeze
SECOND = [['jbo continuation', %w[batci lo gerku]], ['gloss continuation', %w[bites the dog.]]].freeze

class JoinTest < Minitest::Test
  def test_a_continuation_table_joins_the_previous_table_online
    document = page(example(table(FIRST), table(SECOND)))
    assert_empty R.transform!(document, :online)
    assert_equal 1, tables(document).length
    jbo, gloss = rows_of(tables(document)[0])
    assert_equal %w[lo nanmu cu batci lo gerku], cell_texts(jbo)
    assert_equal %w[The man [is] bites the dog.], cell_texts(gloss)
    assert_equal 1, document.css('div.informaltable').length
    refute_includes document.to_xml, 'continuation'
  end

  # The main ePub joins as the online HTML does (it wraps). The table ePub
  # keeps each printed line as a table of its own, because Kindle scales a
  # wide table down.
  def test_the_main_epub_joins_and_the_table_epub_keeps_each_printed_line
    document = page(example(table(FIRST), table(SECOND)))
    assert_empty R.transform!(document, :epub)
    assert_equal 1, tables(document).length
    assert_equal %w[lo nanmu cu batci lo gerku], cell_texts(rows_of(tables(document)[0])[0])
    refute_includes document.to_xml, 'continuation'
    document = page(example(table(FIRST), table(SECOND)))
    assert_empty R.transform!(document, :epub_tables)
    assert_equal 2, tables(document).length
    assert_equal %w[batci lo gerku], cell_texts(rows_of(tables(document)[1])[0])
    refute_includes document.to_xml, 'continuation'
  end

  def test_an_unknown_edition_stops
    assert_raises(R::Error) { R.transform!(page(example(table(FIRST))), :epub_rich) }
    assert_raises(R::Error) { R.restructure!(page(example(table(FIRST))), :tables) }
  end

  def test_marked_rows_inside_a_table_join_their_rows
    document = page(example(table(FIRST + SECOND)))
    R.transform!(document, :online)
    jbo, gloss, *rest = rows_of(tables(document)[0])
    assert_empty rest
    assert_equal %w[lo nanmu cu batci lo gerku], cell_texts(jbo)
    assert_equal %w[The man [is] bites the dog.], cell_texts(gloss)
  end

  def test_the_table_epub_splits_a_table_with_two_printed_lines
    document = page(example(table(FIRST + SECOND)))
    R.transform!(document, :epub_tables)
    assert_equal 2, tables(document).length
    assert_equal 2, document.xpath('//*[local-name()="div"]').count { |node| classes_of(node).include?('informaltable') }
    assert_equal %w[lo nanmu cu], cell_texts(rows_of(tables(document)[0])[0])
    assert_equal %w[batci lo gerku], cell_texts(rows_of(tables(document)[1])[0])
    tables(document).each do |node|
      assert_equal 2, rows_of(node).length
      assert_includes classes_of(node.parent), 'rfw'
    end
  end

  def test_the_stylesheet_takes_a_split_table
    document = page(example(table(FIRST + SECOND)))
    R.transform!(document, :epub_tables)
    R.restructure!(document, :epub_tables)
    usage = R::Usage.new
    usage.add_document(document, 'sample')
    assert_equal 2, usage.tables
    css = R.stylesheet(usage, :epub)
    assert_includes css, 'div.rfe.rfe { overflow: clip visible; display: flow-root; }'
    refute_includes css, 'rfo'
    supports = css[css.index('@supports')...css.index('@media amzn-kf8')]
    assert_includes supports, 'div.rfe.rfe, div.rfe > div.example-contents, div.rfw.rfw, .ix.ix.ix { break-inside: auto; page-break-inside: auto; }' \
                              "\n    div.rfl .ix.ix.ix { break-inside: avoid; page-break-inside: avoid; }\n"
    assert_match(/div\.rfw\.rfw\.rfw \{[^}]*break-inside: avoid; page-break-inside: avoid; \}/, css[css.index('@media amzn-kf8')..])
    refute_includes css[0...css.index('@supports')], 'break-inside: auto'
    online = R.stylesheet(usage, :online)
    refute_includes online, '.rfe'
    refute_includes online, 'div.rfo.rfo {'
    refute_includes online, 'div.rfw.rfw { break-inside'
    assert_includes online, 'div.rfo td div.rfw.rfw { width: calc(0px); min-width: calc(100%); }'
    # A cell starts 1px before its row, so it may be 1px wider than the row.
    assert_includes online, 'min-width: 0; max-width: calc(100% + 1px); '
    # Online, the rows are children of the box, and the rooms stay in em.
    assert_includes online, '.ix > .x { clear: both;'
    refute_match(/\blh\b|tbody > \.|\.ix > tbody/, online)
  end

  def test_two_jbo_rows_above_one_gloss_row_stay_one_table
    rows = [['jbo', %w[lo nanmu]], ['jbo', %w[le nanmu]], ['gloss', %w[the man]]]
    document = page(example(table(rows)))
    R.transform!(document, :epub)
    assert_equal 1, tables(document).length
  end

  def test_an_other_row_stays_with_the_printed_line_before_it
    rows = FIRST + [['informalequation', 3], ['jbo', %w[batci lo gerku]], ['gloss', %w[bites the dog.]]]
    document = page(example(table(rows)))
    R.transform!(document, :epub)
    kinds = tables(document).map { |node| rows_of(node).map { |row| classes_of(row).first } }
    assert_equal [%w[jbo gloss informalequation], %w[jbo gloss]], kinds
  end

  def test_the_online_html_splits_what_stays_in_the_class_after_joining
    rows = FIRST + [['jbo', %w[batci lo gerku]], ['gloss', %w[bites the dog.]]]
    document = page(example(table(rows)))
    R.transform!(document, :online)
    assert_equal 2, tables(document).length
  end

  def test_a_split_does_not_copy_ids
    document = page(example(table(FIRST + SECOND)))
    tables(document)[0]['id'] = 't1'
    tables(document)[0].parent['id'] = 'w1'
    R.transform!(document, :epub)
    assert_equal 1, document.xpath('//*[@id="t1"]').length
    assert_equal 1, document.xpath('//*[@id="w1"]').length
  end

  def test_the_epub_marks_every_scroll_box_around_the_wrapper
    inner = table(FIRST)
    outer = %(<div class="informaltable"><table class="vertsep"><tr><td>#{inner}</td></tr></table></div>)
    { epub: [%w[example rfe]], online: [%w[informaltable rfo]] }.each do |edition, want|
      document = page(%(<div class="example" id="ex1"><div class="example-contents">#{outer}</div></div>))
      R.transform!(document, edition)
      marked = document.xpath('//*[local-name()="div"]').select { |node| (classes_of(node) & %w[rfe rfo]).any? }
      assert_equal want, marked.map { |node| classes_of(node) }, edition
    end
  end

  # In the ePub, the build turns an outer table with a box in a cell into
  # blocks, a label above each caption: Kindle damages a box inside a table
  # cell. The online outer table stays, with the class rfo.
  OUTER = %(<div class="informaltable"><table class="vertsep"><colgroup/><tr><td><a id="i1" class="indexterm"/>Chapter 7</td>) +
          %(<td>%<inner>s</td></tr><tr><td>Chapter 8</td><td><p id="p2">text</p></td></tr></table></div>)

  def outer_page(outer = OUTER)
    page(%(<div class="example" id="ex1"><div class="example-contents">#{format(outer, inner: table(FIRST))}</div></div>))
  end

  def test_the_epub_turns_an_outer_table_into_blocks
    document = outer_page
    R.transform!(document, :epub)
    R.restructure!(document, :epub)
    assert_empty document.xpath('//*[local-name()="table" and @class="vertsep"]')
    list = document.xpath('//*[local-name()="div" and @class="rfl"]')
    assert_equal 1, list.length
    rows = list.first.element_children
    assert_equal [%w[rfr rfh rfd]] * 2, rows.map { |row| [row['class'], *row.element_children.map { |part| part['class'] }] }
    assert_equal ['Chapter 7', 'Chapter 8'], rows.map { |row| row.element_children.first.text.strip }
    assert_equal 'i1', rows[0].element_children[0].element_children.first['id']
    assert_equal 'p2', rows[1].element_children[1].element_children.first['id']
    box = document.xpath('//*[local-name()="table" and contains(@class, "ix")]').first
    assert box.ancestors.include?(rows[0].element_children[1])
    refute(box.ancestors.any? { |node| %w[td th].include?(node.name) })
    assert_empty document.xpath('//*[contains(@class, "rfo")]')

    document = outer_page
    R.transform!(document, :online)
    R.restructure!(document, :online)
    assert_equal 1, document.xpath('//*[local-name()="table" and @class="vertsep"]').length
    assert_equal 1, document.xpath('//*[local-name()="div" and contains(@class, "rfo")]').length
    assert_empty document.xpath('//*[contains(@class, "rfl")]')
  end

  def test_an_outer_table_of_another_form_stops_the_build
    {
      'three cells' => OUTER.sub('<td>Chapter 8</td>', '<td>Chapter 8</td><td>x</td>'),
      'a th' => OUTER.sub('<td>Chapter 8</td>', '<th>Chapter 8</th>'),
      'a colspan' => OUTER.sub('<td>Chapter 8</td><td>', '<td colspan="2">Chapter 8'),
      'a caption' => OUTER.sub('<table class="vertsep">', '<table class="vertsep"><caption>c</caption>'),
      'a thead' => OUTER.sub('<table class="vertsep">', '<table class="vertsep"><thead><tr><td>a</td><td>b</td></tr></thead>'),
      'no div around the table' => OUTER.sub('<div class="informaltable">', '<div class="other">'),
      'a list in the cell' => %(<div class="informaltable"><table class="vertsep"><tr><td>Chapter 7</td><td><ul><li>%<inner>s</li></ul></td></tr></table></div>)
    }.each do |name, outer|
      document = outer_page(outer)
      R.transform!(document, :epub)
      if name == 'a list in the cell'
        R.restructure!(document, :epub)
        refute_empty document.xpath('//*[@class="rfl"]'), name
        next
      end
      assert_raises(R::Error, name) { R.restructure!(document, :epub) }
    end
  end

  def test_the_outer_table_rules_stay_online
    usage = R::Usage.new
    epub = R.stylesheet(usage, :epub)
    online = R.stylesheet(usage, :online)
    refute_includes epub, 'rfo'
    assert_includes online, "  div.rfo > table { width: calc(100%); }\n"
    assert_includes online, "  div.rfo td div.rfw.rfw { width: calc(0px); min-width: calc(100%); }\n"
    refute_includes online, '.rfl'
    blocks = "div.rfl > div.rfr { margin: 0; padding: 0.4em 0; }\n" \
             "div.rfl > div.rfr + div.rfr { border-top: 1px dotted grey; }\n" \
             'div.rfl > div.rfr > div.rfh { margin: 0 0 0.3em 0; text-indent: 0; text-align: left; text-align-last: left; ' \
             "break-after: avoid; page-break-after: avoid; }\n" \
             "div.rfl > div.rfr > div.rfd { margin: 0; text-indent: 0; text-align: left; text-align-last: auto; }\n"
    # The translation tables stand at the left.
    left = 'div.rfd > div.informaltable > table, div.example-contents > div.informaltable > table, ' \
           "section > div.informaltable > table.interlinear-gloss { margin-left: 0; margin-right: 0; }\n"
    # At the top level, outside every block.
    fb = ".ix .k > .c .fb::before { content: \"\\A\"; content: \"\\A\" / \"\"; white-space: pre; }\n"
    assert_includes epub, ".ix .kr { display: none; }\n#{blocks}#{left}#{fb}@media not amzn-kf8 {\n"
    refute_includes online, 'section > div.informaltable'
    # A cell is an inline block in both editions: a grid item is a block,
    # and Firefox and WebKit then find no phrase across cells. The text of a
    # cell stays on the baseline.
    [online, epub].each do |css|
      assert_includes css, '.ix .k { display: inline-block; vertical-align: top; '
      refute_includes css, 'inline-grid'
      refute_includes css, 'justify-items'
      refute_includes css, '.ix .k > .c { min-width'
      refute_includes css, '.ix .k > .c { vertical-align'
      refute_includes css, 'anywhere'
    end
  end

  def test_only_the_epub_marks_the_example
    [[:epub, 1], [:online, 0]].each do |edition, count|
      document = page(example(table(FIRST)))
      R.transform!(document, edition)
      assert_equal count, document.xpath('//*[local-name()="div"]').count { |node| classes_of(node).include?('rfe') }
    end
  end

  def test_an_equation_row_moves_to_the_end_of_the_joined_table
    document = page(example(table(FIRST), table(SECOND + [['informalequation', 3]])))
    R.transform!(document, :online)
    kinds = rows_of(tables(document)[0]).map { |row| classes_of(row).first }
    assert_equal %w[jbo gloss informalequation], kinds
  end

  def test_a_continuation_with_nothing_before_it_stays
    document = page(example(table(SECOND)))
    R.transform!(document, :online)
    assert_equal %w[batci lo gerku], cell_texts(rows_of(tables(document)[0])[0])
    refute_includes document.to_xml, 'continuation'
  end

  def test_a_continuation_does_not_join_across_examples
    document = page(example(table(FIRST)) + example(table(SECOND), id: 'ex2'))
    R.transform!(document, :online)
    assert_equal 2, tables(document).length
  end

  def test_a_gloss_continuation_without_a_jbo_continuation_stops
    rows = [['jbo', %w[lo]], ['gloss continuation', %w[the]]]
    error = assert_raises(R::Error) { R.transform!(page(example(table(rows))), :epub) }
    assert_match(/no continuation jbo row/, error.message)
  end

  def test_a_previous_table_with_other_rows_stops
    previous = table(FIRST + [['informalequation', 3]])
    error = assert_raises(R::Error) { R.transform!(page(example(previous, table(SECOND))), :online) }
    assert_match(/other rows than word rows/, error.message)
  end

  # The columns of a table: for each cell position, the texts of the word
  # rows (nil where a row is shorter).
  def columns(node)
    word = rows_of(node).select { |row| %w[jbo gloss].include?(classes_of(row).first) }
    width = word.map { |row| R.cells(row).length }.max
    (0...width).map { |i| word.map { |row| R.cells(row)[i]&.text } }
  end

  UNEVEN = [['jbo', %w[lo nanmu]], ['gloss', %w[the man from]]].freeze
  REST = [['jbo continuation', %w[cu klama]], ['gloss continuation', %w[goes there]]].freeze

  def test_a_join_to_a_table_with_uneven_rows_keeps_the_pairs
    document = page(example(table(UNEVEN), table(REST)))
    R.transform!(document, :online)
    assert_equal [%w[lo the], %w[nanmu man], ['', 'from'], %w[cu goes], %w[klama there]],
                 columns(tables(document)[0])
  end

  def test_a_join_inside_a_table_with_uneven_rows_keeps_the_pairs
    document = page(example(table(UNEVEN + REST)))
    R.transform!(document, :online)
    assert_equal 1, tables(document).length
    assert_equal [%w[lo the], %w[nanmu man], ['', 'from'], %w[cu goes], %w[klama there]],
                 columns(tables(document)[0])
  end

  def test_three_printed_lines_with_uneven_rows_keep_the_pairs
    third = [['jbo continuation', %w[.i]], ['gloss continuation', %w[and so on]]]
    document = page(example(table(UNEVEN), table(REST), table(third)))
    R.transform!(document, :online)
    assert_equal [%w[lo the], %w[nanmu man], ['', 'from'], %w[cu goes], %w[klama there],
                  %w[.i and], [nil, 'so'], [nil, 'on']], columns(tables(document)[0])
  end

  def test_a_longer_jbo_row_gets_an_empty_gloss
    rows = [['jbo', %w[lo nanmu cu]], ['gloss', %w[the man]]]
    document = page(example(table(rows), table(REST)))
    R.transform!(document, :online)
    assert_equal [%w[lo the], %w[nanmu man], ['cu', ''], %w[cu goes], %w[klama there]],
                 columns(tables(document)[0])
  end

  def test_a_join_goes_to_the_last_printed_line_of_the_previous_table
    two = [['jbo', %w[a b]], ['gloss', %w[A B]], ['jbo', %w[c]], ['gloss', %w[C D]]]
    document = page(example(table(two), table(REST)))
    R.transform!(document, :online)
    # The previous table holds two printed lines, so the online HTML splits it.
    assert_equal [[%w[a A], %w[b B]], [%w[c C], ['', 'D'], %w[cu goes], %w[klama there]]],
                 tables(document).map { |node| columns(node) }
  end

  def test_plain_mode_takes_any_markers
    rows = [['jbo', %w[lo]], ['gloss continuation', %w[the]]]
    document = page(example(table(rows)))
    assert_empty R.transform!(document, :plain)
    refute_includes document.to_xml, 'continuation'
  end

  def test_plain_mode_only_removes_the_marker
    document = page(example(table(FIRST), table(SECOND)))
    assert_empty R.transform!(document, :plain)
    assert_equal 2, tables(document).length
    refute_includes document.to_xml, 'continuation'
    refute_includes document.to_xml, 'rf'
  end
end

class LayoutTest < Minitest::Test
  def layout(rows, edition = :epub)
    document = page(example(table(rows)))
    plain = R.transform!(document, edition)
    [document, tables(document)[0], plain]
  end

  def test_classes_of_an_ordinary_table
    _, node, plain = layout(FIRST)
    assert_empty plain
    assert_includes classes_of(node), 'rf'
    assert(classes_of(node).any? { |name| name.match?(/\Am\d+\z/) })
    assert_equal 3, classes_of(node).count { |name| R.parse_size_class(name) }
    jbo, gloss = rows_of(node)
    assert_equal %w[jbo w e1-1], classes_of(jbo)
    assert_equal %w[gloss w o d1-1], classes_of(gloss)
    assert_includes classes_of(node.parent), 'rfw'
  end

  def test_the_online_html_has_no_size_classes
    _, node, = layout(FIRST, :online)
    assert_equal 0, classes_of(node).count { |name| R.parse_size_class(name) }
  end

  def test_cells_of_a_column_share_one_width_class
    _, node, = layout([['jbo', %w[lo nanmu]], ['gloss', ['The', 'man-who-is-tall']]])
    jbo, gloss = rows_of(node)
    R.cells(jbo).zip(R.cells(gloss)).each do |top, bottom|
      assert_equal classes_of(top).grep(/\Aw\d/), classes_of(bottom).grep(/\Aw\d/)
      refute_empty classes_of(top).grep(/\Aw\d/)
    end
  end

  def test_width_is_the_widest_line_with_the_margin_rounded_up
    _, node, = layout([['jbo', %w[lo]], ['gloss', %w[The]]])
    fonts = R::Fonts.new
    widest = [fonts.text_ch('lo', :italic), fonts.text_ch('The', :bold)].max
    expected = (widest * 1.07 * 10 - 1e-9).ceil
    assert_equal ["w#{expected}"], classes_of(R.cells(rows_of(node)[0])[0])
  end

  def test_every_word_cell_has_one_wrapper
    document, node, = layout(FIRST)
    R.cells(rows_of(node)[1]).each do |cell|
      assert_equal 1, cell.children.length
      assert_equal 'span', cell.children[0].name
      assert_equal %w[c], classes_of(cell.children[0])
    end
    assert_empty document.xpath('//*[@style]')
  end

  def test_a_cell_with_paragraphs_gets_a_div_wrapper
    rows = [['jbo', ['<p class="sumti">mi</p>', '<p class="selbri">klama</p>']],
            ['gloss', ['<p class="sumti">I</p>', '<p class="selbri">go</p>']]]
    _, node, plain = layout(rows)
    assert_empty plain
    wrapper = R.cells(rows_of(node)[0])[0].children[0]
    assert_equal 'div', wrapper.name
    assert_equal %w[c], classes_of(wrapper)
    assert_equal 'p', wrapper.children[0].name
  end

  def test_a_long_cell_breaks_after_hyphens_and_keeps_its_text
    long = 'one-or-more-specific-things-each-of-which-I-describe-as'
    _, node, = layout([['jbo', %w[mi le gerku]], ['gloss', ['I', long, 'dog.']]])
    jbo, gloss = rows_of(node)
    cell = R.cells(gloss)[1]
    assert_equal long, cell.text
    fb = ->(n) { n.element? && n['class'] == 'fb' }
    lines = cell.at_css('span.c').children.slice_when { |a, _| fb.call(a) }.map { |part| part.reject(&fb).map(&:text).join }
    # Each break is an empty span.fb, not a br: the text stays one run.
    assert_nil cell.at_css('br')
    assert_equal 3, cell.css('span.fb').length
    assert(cell.css('span.fb').all? { |n| n.children.empty? })
    assert_equal ['one-or-more-', 'specific-things-', 'each-of-which-I-', 'describe-as'], lines
    fonts = R::Fonts.new
    lines.each { |line| assert_operator fonts.text_ch(line, :bold), :<=, 20.0 }
    assert_includes classes_of(cell), 'n4'
    assert_equal %w[jbo w e1-4], classes_of(jbo)
    assert_equal %w[gloss w o d1-1 e0-3], classes_of(gloss)
    # The other cells of the gloss row get the empty lines up to the four
    # lines of the row. The Lojban row has one line, so no empty lines.
    assert_equal [%w[b3], %w[n4], %w[b3]], R.cells(gloss).map { |c| classes_of(c).grep(/\A[nb]\d/) }
    assert(R.cells(jbo).none? { |c| classes_of(c).any? { |name| name.match?(/\Ab\d/) } })
  end

  def test_a_long_cell_without_a_break_place_stays_on_one_line
    word = 'a' * 60
    _, node, = layout([['jbo', %w[mi]], ['gloss', [word]]])
    cell = R.cells(rows_of(node)[1])[0]
    assert_nil cell.at_css('span.fb')
    refute(classes_of(cell).any? { |name| name.start_with?('n') })
  end

  def test_breaks_follow_spaces_and_slashes
    text = 'aaaaaaaaaaaaa/bbbbbbbbbbbbb ccccccccccccccc'
    _, node, = layout([['jbo', %w[mi]], ['gloss', [text]]])
    span = R.cells(rows_of(node)[1])[0].at_css('span.c')
    assert_equal text, span.text
    parts = span.children.reject { |n| n.element? && n['class'] == 'fb' }.map(&:text)
    assert_equal ['aaaaaaaaaaaaa/', 'bbbbbbbbbbbbb ', 'ccccccccccccccc'], parts
  end

  def test_rooms_of_three_rows
    rows = [['jbo', %w[ke melbi]], ['jbo', %w[melbi bo]], ['gloss', %w[( pretty]]]
    _, node, = layout(rows)
    assert_equal [%w[jbo w e2-2], %w[jbo w o d1-1 e1-1], %w[gloss w o d2-2]], rows_of(node).map { |row| classes_of(row) }
  end

  def test_a_single_row_table
    _, node, = layout([['jbo', %w[mi tavla do]]])
    assert_equal %w[interlinear-gloss rf s], classes_of(node)
    assert_equal %w[jbo w], classes_of(rows_of(node)[0])
    assert(R.cells(rows_of(node)[0]).all? { |cell| cell['class'].nil? })
  end

  def test_other_rows_get_class_x
    _, node, = layout(FIRST + [['informalequation', 3]])
    assert_equal %w[informalequation x], classes_of(rows_of(node)[2])
  end

  def test_unknown_content_leaves_the_table_plain
    rows = [['jbo', %w[lo nanmu]], ['gloss', ['The', '<code>man</code>']]]
    document = page(example(table(rows)))
    before = document.to_xml
    plain = R.transform!(document, :epub)
    assert_equal 1, plain.length
    assert_match(/element code/, plain[0])
    assert_equal before, document.to_xml
  end

  def test_a_character_without_a_glyph_leaves_the_table_plain
    document = page(example(table([['jbo', %w[lo]], ['gloss', ["\u{1F600}"]]])))
    assert_match(/no glyph/, R.transform!(document, :epub)[0])
    refute_includes document.to_xml, 'rf'
  end

  def test_a_long_cell_breaks_after_a_hyphen_inside_math_keep_but_not_after_a_space
    math = '<span class="math-nobreak math-compact"><math xmlns="http://www.w3.org/1998/Math/MathML">' \
           '<msub><mi>x</mi><mn>1</mn></msub></math></span>'
    text = "<span class=\"math-keep\">what-is-in-the-#{math}-place.</span>"
    _, node, plain = layout([['jbo', %w[ma]], ['gloss', [text]]])
    assert_empty plain
    keep = R.cells(rows_of(node)[1])[0].at_css('span.math-keep')
    assert_equal 1, keep.css('span.fb').length
    assert_equal 'what-is-in-the-', keep.children.first.text
    spaced = "<span class=\"math-keep\">#{'a' * 12} #{'b' * 12}</span>"
    _, node, = layout([['jbo', %w[ma]], ['gloss', [spaced]]])
    assert_nil R.cells(rows_of(node)[1])[0].at_css('span.fb')
  end

  def test_mathml_place_names_are_known
    math = '<span class="math-keep"><span class="math-nobreak math-compact"><math xmlns="http://www.w3.org/1998/Math/MathML">' \
           '<msub><mi>x</mi><mn>1</mn></msub></math></span>=</span>'
    _, node, plain = layout([['jbo', %w[fa mi]], ['gloss', [math, 'I']]])
    assert_empty plain
    width = classes_of(R.cells(rows_of(node)[1])[0]).grep(/\Aw/).first[1..].to_i
    assert_operator width, :>, 10
  end
end

class SizePairTest < Minitest::Test
  def test_pairs_of_example_10_14
    widths = [41, 66, 73, 74, 76, 106, 70, 65, 88, 50, 34, 52]
    assert_equal [[58, 7.6], [32, 15.2], [26, 19.0]], R.size_pairs(widths, [1, 1], 0)
  end

  def test_an_equation_row_adds_to_the_height
    assert_equal [[22, 6.3], [16, 10.1], [16, 10.1]], R.size_pairs([125, 46], [1, 1], 2.5)
  end

  def test_the_height_of_a_formula_row_counts_its_lines_and_fractions
    row = Nokogiri::XML(<<~XML).root
      <tr xmlns="http://www.w3.org/1999/xhtml"><td><math xmlns="http://www.w3.org/1998/Math/MathML">
        <mtable><mtr><mtd><mi>a</mi></mtd></mtr><mtr><mtd><mfrac><mi>b</mi><mi>c</mi></mfrac></mtd></mtr></mtable>
      </math></td></tr>
    XML
    assert_in_delta 6.0, R.other_row_height(row), 1e-9
    clause = Nokogiri::XML(<<~XML).root
      <tr xmlns="http://www.w3.org/1999/xhtml"><td><math xmlns="http://www.w3.org/1998/Math/MathML">
        <mrow><mi>a</mi><mo>, then</mo><mfrac><mi>b</mi><mi>c</mi></mfrac></mrow>
      </math></td></tr>
    XML
    assert_in_delta 6.0, R.other_row_height(clause), 1e-9
    plain = Nokogiri::XML('<tr xmlns="http://www.w3.org/1999/xhtml"><td>x</td></tr>').root
    assert_in_delta 2.5, R.other_row_height(plain), 1e-9
  end

  def test_the_width_is_at_least_the_widest_column
    R.size_pairs([10, 300, 10], [1, 1], 0).each { |width, _| assert_operator width, :>=, 32.1 }
  end

  def test_shape_numbers
    assert_equal [6.06, 2.02, 1.21], R::Config::BLOCKS.map { |block| R.shape_number(block[:factor]) }
  end

  def test_size_class_names_round_trip
    assert_equal ['g', 80, 7.55], R.parse_size_class(R.size_class('g', 80, 7.55))
  end
end

class StylesheetTest < Minitest::Test
  def usage_of(document)
    usage = R::Usage.new
    usage.add_document(document, 'test')
    usage
  end

  def built(rows, edition)
    document = page(example(table(rows)))
    R.transform!(document, edition)
    R.restructure!(document, edition)
    [document, R.stylesheet(usage_of(document), edition)]
  end

  LONG = [['jbo', %w[mi le gerku]], ['gloss', ['I', 'one-or-more-specific-things-each-of-which-I-describe-as', 'dog.']]].freeze

  def test_every_class_has_a_rule
    %i[online epub].each do |edition|
      document, css = built(LONG + [['informalequation', 3]], edition)
      names = document.xpath('//*[@class]').flat_map { |node| node['class'].split }.uniq
      # Classes whose rules stand outside this stylesheet: the first
      # three in master.css, and rfw-end in html-layout.css (its margin
      # rule is screen-only, issue #591).
      names -= %w[example example-contents informaltable rfw-end]
      %w[ix r j g f k c x rfw].each { |name| assert_includes names, name, edition } if edition == :online
      names.each { |name| assert_match(/\.#{Regexp.escape(name)}(?![\w-])/, css, "#{edition}: no rule for .#{name}") }
    end
  end

  def test_epub_rules_of_the_spec
    _, css = built(LONG, :epub)
    assert_includes css, 'div.rfw.rfw { overflow-x: auto; overflow-y: hidden; overflow: clip visible; min-width: calc(3em); margin-bottom: calc(-0.5em); }'
    # Each length of the structure inside max(), and !important on padding.
    # Each room in em, then in lh units (a reader that sets its own line
    # height keeps the room of its own lines). A room of no line has no lh
    # form.
    assert_includes css, '.ix .r.e1-4 > .k { padding-bottom: max(calc(0.2em + calc(5.4em)), 0px) !important; ' \
                         'padding-bottom: max(calc(0.2em + calc(calc(4 * 1lh + 0.4em))), 0px) !important; }'
    assert_includes css, '.ix .r.e0-3 > .k { padding-bottom: max(calc(0.2em + calc(3.75em)), 0px) !important; ' \
                         'padding-bottom: max(calc(0.2em + calc(calc(3 * 1lh + 0em))), 0px) !important; }'
    assert_includes css, '.ix .r.e0-3 > .k.n4 { padding-bottom: max(calc(0.2em + calc(0em)), 0px) !important; }'
    assert_includes css, '1.65em)), 0px) !important; padding-top: max(calc(0.2em + clamp(0px, clamp(-1px, (100% - 18ch - 0.8em - 6px) * 9999, 1px) * 9999, calc(1 * 1lh + 0.4em))), 0px) !important; }'
    assert_includes css, '.ix .k > .z { display: inline-block; vertical-align: top; height: max(1.25em, 0px); height: max(1lh, 0px); }'
    assert_includes css, '.ix.ix.m18 .r.f { margin-right: max(clamp(-100%, clamp(-1px, (18ch + 0.8em + 6px - 100%) * 9999, 1px) * 9999, 0px), -100%); }'
    assert_includes css, '.ix .k { display: inline-block; vertical-align: top; ' \
                         'box-sizing: border-box; min-width: max(0px, 0px); ' \
                         'max-width: max(calc(100% + 1px), 0px); padding: max(0.2em, 0px) max(0px, 0px) max(0.2em, 0px) max(0.4em, 0px) !important; ' \
                         'margin: max(0px, 0px) max(0px, 0px) max(0.5em, 0px) max(-1px, -1px);'
    assert_includes css, '.ix .r.f { margin-right: max(-100%, -100%); }'
    assert_includes css, '@media screen and (orientation: portrait) and (max-device-width: 500px) {'
    assert_match(/\.ix\.g\d+-\d+ \.r\.f \{ margin-right: max\(clamp\(-100%, clamp\(-1px, max\(\d+ch - 100%, [\d.]+em - 30%\) \* 9999, 1px\) \* 9999, 0px\), -100%\); \}/, css)
    # At the exact threshold every value gives the rows below each other.
    assert_includes css, '.ix.ix.m18 .k { padding-right: max(clamp(0em, 0.4em + clamp(-1px, (18ch + 0.8em + 6px - 100%) * 9999, 1px) * 9999, 0.4em), 0px) !important; }'
    assert_includes css, '.ix .r, .ix .k { pointer-events: none; }'
    assert_includes css, '.ix .k > .c { pointer-events: auto; }'
    # The forced break stands at the top level, once, so that each reader
    # with generated content breaks the line. The other generated content
    # stands in a block that Kindle does not read.
    fb = ".ix .k > .c .fb::before { content: \"\\A\"; content: \"\\A\" / \"\"; white-space: pre; }\n"
    assert_includes css, "\n#{fb}@media not amzn-kf8 {\n"
    assert_equal 1, css.scan('.fb::before').length
    assert_includes css, "@media not amzn-kf8 {\n  .ix.ix::after { content: \"\"; display: block; clear: both; }\n" \
                         "  .ix .k > .z::before { content: \"\\200B\"; content: \"\\200B\" / \"\"; }\n" \
                         "  .ix .k.b3::after { content: \"\\200B\"; content: \"\\200B\" / \"\"; display: block; " \
                         "min-height: max(1.25em, 0px); min-height: max(1lh, 0px); }\n}\n"
    assert_equal 7, css.scan('content:').length
    # The text has no line height of its own: the strut gives each line.
    assert_includes css, '  .ix .k > .c { line-height: 0; }'
    # The empty lines of a cell: one line box 3 lines below the text, and
    # margins that take back its height. The switch reads the state from
    # the width of the cell content (wN ch + 0.4em when paired).
    assert_includes css, '.ix .k.b3::after { margin-top: max(calc(2 * 1.25em), 0px); margin-top: max(calc(2 * 1lh), 0px); ' \
                         'margin-bottom: max(calc(3 * -1.25em), calc(3 * -1.25em)); margin-bottom: max(calc(3 * -1lh), calc(3 * -1lh)); }'
    assert_includes css, '.ix .k.w25.b3::after { margin-top: max(calc(clamp(0px, clamp(-1px, (100% - 2.5ch - 0.2em) * 9999, 1px) * 9999, ' \
                         '3 * 1.25em) - 1.25em), -1.25em);'
    assert_includes css, '  table.ix.ix > tbody > tr.r > td.k::after, table.ix.ix > tbody > tr.r > td.k > .z::before { display: none; }'
    assert_includes css, "table.ix { display: block; border-collapse: separate; border-spacing: 0; width: auto; }\n"
    # One tbody around the rows: each rule names the rows through it.
    assert_includes css, "table.ix > tbody { display: block; display: contents; }\n"
    assert_includes css, ".ix > tbody > tr.x, .ix > tbody > tr.x > td { display: block; padding: max(0px, 0px) !important; text-align-last: auto; }\n" \
                         ".ix .kr { display: none; }\n"
    assert_includes css, '  .ix > tbody > .x { clear: both;'
    refute_match(/(\.ix|table\.ix[.\w]*) > (tr|\.r|\.x)\b/, css)
    assert_includes css, "  table.ix { border-collapse: collapse; margin: 0.3em 0; }\n  table.ix.ix > tbody { display: table-row-group; }\n"
    # The block for Kindle, then the block for KOReader with plain lengths.
    # The gloss row of LONG has four lines, so td.kr has a top padding of
    # 1.357 * 2 + 1.023 * 3 - 1.4 = 4.383em.
    assert_includes css, "  table.ix.ix tr.r > td.kr { display: table-cell; }\n" \
                         "  table.ix tr.r > td.kr.pt438 { padding-top: 4.38em !important; padding-left: 0 !important; padding-right: 0 !important; }\n}\n" \
                         "@media (-cr-max-cre-dom-version: 99999999) {\n"
    assert_includes css, "  table.ix.ix > tbody > tr.x > td { display: table-cell; padding: 0.2em 0.4em; text-align: left; }\n"
    assert_includes css, "@media (-cr-max-cre-dom-version: 99999999) {\n  table.ix.ix { display: table; border-collapse: collapse; margin: 0.3em 0; padding: 0; }\n" \
                         "  table.ix.ix > tbody { display: table-row-group; }\n"
    assert_includes css, '  table.ix.ix > tbody > tr.r > td.k { display: table-cell; padding: 0.2em 0.4em; margin: 0; vertical-align: top; text-align: left; }'
    # The copy rule, the one-row padding and the print media are online only.
    refute_includes css, 'pre-wrap'
    refute_includes css, 'print'
    assert_includes css, '.ix.s .k { padding-right: max(0.4em, 0px) !important; }'
    assert_includes css, '.ix .k > .c .comment { font-size: inherit; font-style: inherit; }'
    refute_includes css, 'flex: '
    refute_includes css, 'table.rf'
  end

  def test_online_rules_have_only_the_width_half
    _, css = built(LONG, :online)
    assert_includes css, '.ix.m18 .r.f { margin-right: clamp(-100%, clamp(-1px, (18ch + 0.8em + 6px - 100%) * 9999, 1px) * 9999, 0px); }'
    assert_includes css, '.ix.ix::after { content: ""; display: block; clear: both; }'
    assert_includes css, 'border-left: 1px dotted grey;'
    refute_includes css, 'overflow: clip'
    assert css.start_with?("#{R::HEADER}\n@media screen, print {\n")
    assert_includes css, '.ix .k > .c { white-space: pre-wrap; }'
    assert_includes css, '.ix.s .k { padding-right: 0.15em; }'
    assert_includes css, '.ix .k > .c .comment { font-size: inherit; font-style: inherit; }'
    # The empty lines and the line of the empty mark are for the ePub only.
    refute_includes css, '::after { margin'
    refute_includes css, 'content: "\\200B"'
    # The forced break of a long cell text, with an empty alternative text.
    assert_includes css, '.ix .k > .c .fb::before { content: "\\A"; content: "\\A" / ""; white-space: pre; }'
    assert_includes css, '.ix .k > .c { line-height: 0; }'
    refute_includes css, 'cre-dom-version'
    refute_includes css, '@supports'
    refute_includes css, 'amzn-kf8'
    refute_includes css, 'orientation'
    refute_includes css, 'max('
    refute_includes css, '!important'
    refute_match(/\.ix\.[ghk]\d/, css)
  end

  def test_an_unknown_class_stops_the_collection
    document = page(example(table(FIRST)))
    R.transform!(document, :epub)
    R.restructure!(document, :epub)
    document.at_xpath('//*[contains(@class, "k w")]')['class'] += ' w12x'
    assert_raises(R::Error) { usage_of(document) }
  end

  def test_the_command_appends_the_rules_and_refuses_twice
    Dir.mktmpdir do |dir|
      document = page(example(table(FIRST)))
      R.transform!(document, :epub)
      R.restructure!(document, :epub)
      File.write(File.join(dir, 'a.html'), document.to_xml)
      File.write(File.join(dir, 'final.css'), "p { margin: 0; }\n")
      script = File.join(ROOT, 'scripts/interlinear_reflow_css.rb')
      output, status = Open3.capture2e('ruby', script, 'epub', dir)
      assert status.success?, output
      css = File.read(File.join(dir, 'final.css'))
      assert css.start_with?("p { margin: 0; }\n#{R::HEADER}")
      _, status = Open3.capture2e('ruby', script, 'epub', dir)
      refute status.success?
    end
  end

  def test_the_command_fails_for_a_table_left_plain
    Dir.mktmpdir do |dir|
      document = page(example(table([['jbo', %w[lo]], ['gloss', ['<code>x</code>']]])))
      R.transform!(document, :epub)
      File.write(File.join(dir, 'a.html'), document.to_xml)
      File.write(File.join(dir, 'final.css'), '')
      output, status = Open3.capture2e('ruby', File.join(ROOT, 'scripts/interlinear_reflow_css.rb'), 'epub', dir)
      refute status.success?
      assert_match(/1 tables left plain/, output)
    end
  end
end

class RestructureTest < Minitest::Test
  def boxes_of(body, edition)
    document = page(body)
    R.transform!(document, edition)
    count = R.restructure!(document, edition)
    [document, document.xpath('//*[contains(concat(" ", @class, " "), " ix ")]').to_a, count]
  end

  def test_the_online_box_is_made_of_div_and_span_with_roles
    document, (box,), count = boxes_of(example(table(FIRST)), :online)
    assert_equal 1, count
    assert_equal ['div', 'table'], [box.name, box['role']]
    assert_equal 'ix', classes_of(box).first
    rows = box.element_children
    assert_equal [%w[div row], %w[div row]], rows.map { |row| [row.name, row['role']] }
    assert_equal %w[r j f], classes_of(rows[0]).first(3)
    assert_equal %w[r g], classes_of(rows[1]).first(2)
    assert_equal 'jbo', rows[0]['lang']
    cell = rows[1].element_children[0]
    assert_equal ['span', 'cell', 'k'], [cell.name, cell['role'], classes_of(cell).first]
    assert_equal '<span class="c">The </span>', cell.children.map(&:to_xml).join
    assert_empty document.xpath('//*[contains(@class, "interlinear-gloss")]')
    assert_empty document.xpath('//*[local-name()="table"]')
    refute_match(/>\s+</, box.to_xml(save_with: 0))
  end

  # One tbody holds every row, so an HTML parser, which adds a tbody where
  # the markup has none, builds the same tree as an XHTML parser.
  def test_the_epub_box_is_a_table_with_one_tbody
    _, (box,), = boxes_of(example(table(FIRST)), :epub)
    assert_equal ['table', 'table'], [box.name, box['role']]
    assert_equal [['tbody', nil, nil]], box.element_children.map { |body| [body.name, body['class'], body['role']] }
    assert_equal %w[tr tr], R.box_rows(box).map(&:name)
    assert(box.xpath('.//*[local-name()="td"]').all? { |cell| %w[k kr].include?(classes_of(cell).first) })
    kr = R.box_rows(box)[0].element_children[0]
    assert_equal ['kr', '2', 'true', nil, "\u00a0"], [kr['class'], kr['rowspan'], kr['aria-hidden'], kr['role'], kr.text]
  end

  def test_two_lojban_rows_get_one_spanning_cell
    rows = [['jbo', %w[a b]], ['jbo', %w[c d]], ['gloss', %w[A B]]]
    _, (box,), = boxes_of(example(table(rows)), :epub)
    spans = R.box_rows(box).map { |row| row.element_children[0] }.select { |cell| classes_of(cell).first == 'kr' }
    assert_equal [['3']], [spans.map { |cell| cell['rowspan'] }]
    assert_same R.box_rows(box)[0], spans[0].parent
    # Three rows of one line: an em space and 1.357 * 3 - 1.4 = 2.671em.
    assert_equal [%w[kr pt267], "\u2003"], [classes_of(spans[0]), spans[0].text]
  end

  # td.kr for Kindle: a table of two rows of one line keeps a no-break
  # space and no class. Each other table gets an em space and the top
  # padding 1.357 * rows + 1.023 * (lines above one) - 1.4 em, in
  # hundredths, as the class ptN. The values are those of the plan for the
  # shapes of the book.
  def test_the_spanning_cell_moves_its_line_near_the_bottom_of_the_table
    long = "#{'x' * 15} #{'y' * 15}"
    {
      FIRST => [%w[kr], "\u00a0"],
      [['jbo', %w[a b]], ['gloss', %w[A B]], ['gloss', %w[C D]]] => [%w[kr pt267], "\u2003"],
      [['jbo', %w[a b]], ['gloss', [long, 'B']]] => [%w[kr pt234], "\u2003"],
      [['jbo', %w[a b]], ['gloss', [long, 'B']], ['gloss', %w[C D]]] => [%w[kr pt369], "\u2003"],
      [['jbo', %w[a b]], ['gloss', %w[A B]], ['gloss', %w[C D]], ['gloss', %w[E F]]] => [%w[kr pt403], "\u2003"]
    }.each do |rows, (names, space)|
      document, (box,), = boxes_of(example(table(rows)), :epub)
      kr = R.box_rows(box)[0].element_children[0]
      assert_equal [names, space], [classes_of(kr), kr.text], rows.inspect
      assert_equal rows.length.to_s, kr['rowspan']
      usage = R::Usage.new
      usage.add_document(document, 'sample')
      kindle = R.stylesheet(usage, :epub)[/@media amzn-kf8 \{.*?\n\}\n/m]
      padding = names[1]&.delete_prefix('pt')&.to_i
      want = padding ? ["  table.ix tr.r > td.kr.pt#{padding} { padding-top: #{R.em(padding / 100.0)} !important; padding-left: 0 !important; padding-right: 0 !important; }\n"] : []
      assert_equal want, kindle.scan(/^  table\.ix tr\.r > td\.kr\.pt.*\n/), rows.inspect
    end
  end

  def test_the_stylesheet_stops_at_a_spanning_cell_of_another_class
    document, = boxes_of(example(table(FIRST)), :epub)
    document.at_xpath('//*[@class="kr"]')['class'] = 'kr wide'
    usage = R::Usage.new
    assert_raises(R::Error) { usage.add_document(document, 'sample') }
  end

  def test_the_two_epub_editions_have_the_same_markup
    rows = [['jbo', %w[a b]], ['gloss', %w[A B]], ['gloss', %w[C D]]]
    epub, = boxes_of(example(table(rows)), :epub)
    tables, = boxes_of(example(table(rows)), :epub_tables)
    assert_equal epub.to_xml, tables.to_xml
  end

  def test_a_single_row_has_no_spanning_cell
    _, (box,), = boxes_of(example(table([['jbo', %w[a b]]])), :epub)
    assert_empty box.xpath('.//*[@class="kr"]')
    assert_includes classes_of(box), 's'
  end

  def test_a_row_of_full_width_spans_every_column
    _, (box,), = boxes_of(example(table(FIRST + [['informalequation', 3]])), :epub)
    row = R.box_rows(box).last
    assert_equal ['x'], classes_of(row)
    assert_equal ['4', 'cell'], [row.element_children[0]['colspan'], row.element_children[0]['role']]
    _, (online,), = boxes_of(example(table(FIRST + [['informalequation', 3]])), :online)
    assert_equal ['div', nil], [online.element_children.last.element_children[0].name, online.element_children.last.element_children[0]['colspan']]
  end

  def test_white_space_collapses_and_no_break_spaces_become_spaces
    rows = [['jbo', ["lo\n   nanmu", 'cu']], ['gloss', ["the\u00a0\u00a0man ", '[is]']]]
    _, (box,), = boxes_of(example(table(rows)), :online)
    texts = box.xpath('.//*[@class="c"]').map(&:text)
    assert_equal ['lo nanmu ', 'cu ', 'the man ', '[is] '], texts
  end

  # The online cell text has white-space: pre-wrap, so the text has single
  # spaces across inline elements, none at the start of a line, and no line
  # break character. A break stands after the space between two words, so
  # the text keeps the words apart.
  def test_spaces_collapse_across_elements_and_around_a_break
    long = "to\u00a0someone by some standard of <em> beauty </em> and of\u00a0\u00a0taste"
    rows = [['jbo', ['<span class="quote">lo </span> <em> nanmu</em>', 'melbi']], ['gloss', ['the man', long]]]
    _, (box,), = boxes_of(example(table(rows)), :online)
    refute_nil box
    cells = box.xpath('.//*[@class="c"]')
    assert_equal '<span class="quote">lo </span><em>nanmu</em> ', cells[0].children.map(&:to_xml).join
    gloss = cells[3].children.map(&:to_xml).join
    assert_includes gloss, '<span class="fb"/>', gloss
    refute_includes gloss, '<br'
    assert_match(%r{ <span class="fb"/>}, gloss)
    refute_match(%r{<span class="fb"/> }, gloss)
    cells.each { |c| refute_match(/[\n\r\u00a0]|  /, c.text) }
    assert_equal 'to someone by some standard of beauty and of taste ', gloss.gsub(/<[^>]+>/, '')
  end

  def test_an_empty_cell_holds_an_empty_span
    rows = [['jbo', %w[lo nanmu cu]], ['gloss', ['The', '', '[is]']]]
    _, (box,), = boxes_of(example(table(rows)), :online)
    cell = box.element_children[1].element_children[1]
    assert_equal '<span class="z"/>', cell.children.map(&:to_xml).join
  end

  def test_a_cell_with_only_a_no_break_space_is_empty
    rows = [['jbo', %w[lo nanmu]], ['gloss', ['The', "\u00a0"]]]
    _, (box,), = boxes_of(example(table(rows)), :online)
    cell = box.element_children[1].element_children[1]
    assert_equal '<span class="z"/>', cell.children.map(&:to_xml).join
  end

  def test_an_itemized_cell_keeps_its_paragraph_classes
    rows = [['jbo', ['<p class="sumti">mi</p>', '<p class="selbri">klama</p>']],
            ['gloss', ['<p class="sumti">I</p>', '<p class="selbri">go</p>']]]
    _, (box,), = boxes_of(example(table(rows)), :epub)
    content = R.box_rows(box)[1].element_children.last.element_children[0]
    assert_equal ['span', %w[c]], [content.name, classes_of(content)]
    assert_equal '<span class="selbri">go</span> ', content.children.map(&:to_xml).join
  end

  def test_plain_mode_restructures_nothing
    document = page(example(table(FIRST)))
    R.transform!(document, :plain)
    assert_equal 0, R.restructure!(document, :plain)
    assert_equal 1, tables(document).length
  end
end

# The ruby ePub: each box that can be ruby becomes a paragraph
# of ruby pairs, the Lojban word as the base and its gloss as the ruby text.
class RubyTest < Minitest::Test
  MATH = '<span class="math-nobreak math-compact"><math xmlns="http://www.w3.org/1998/Math/MathML">' \
         '<msub><mi>x</mi><mn>1</mn></msub></math></span>'

  def ruby_page(body)
    document = page(body)
    assert_empty R.transform!(document, :epub_ruby)
    R.restructure!(document, :epub_ruby)
    document
  end

  def paragraphs(document, name = 'exr')
    document.xpath("//*[contains(concat(' ', @class, ' '), ' #{name} ')]").to_a
  end

  def boxes(document) = document.xpath('//*[contains(concat(" ", @class, " "), " ix ")]').to_a
  def flat(node) = node.to_xml(save_with: 0)
  # Each ruby text has a no-break space at each end.
  def spaced(gloss) = "\u00a0#{gloss}\u00a0"

  def test_a_box_becomes_one_paragraph_of_ruby_pairs_in_the_form_that_kindle_showed
    document = ruby_page(example(table(FIRST), table(SECOND)))
    (paragraph,) = paragraphs(document)
    assert_empty boxes(document)
    rt = ->(gloss) { %(<rt lang="en" xml:lang="en"><span class="g">&#xA0;#{gloss}&#xA0;</span></rt>) }
    pairs = %w[lo nanmu cu batci lo gerku].zip(%w[The man [is] bites the dog.])
    expected = %(<p class="exr" lang="jbo" xml:lang="jbo">) +
               pairs.map { |word, gloss| %(<ruby><span class="b">#{word}</span>#{rt.call(gloss)}</ruby>) }.join(' ') + '</p>'
    assert_equal expected, flat(paragraph)
    # The layout classes of a box go with it.
    refute_match(/\brf[we]\b/, document.to_xml)
    assert_equal 'informaltable', paragraph.parent['class']
  end

  def test_two_gloss_rows_give_one_ruby_text_with_a_slash
    document = ruby_page(example(table([['jbo', %w[mi klama]], ['gloss', %w[I go]], ['gloss', %w[me come]]])))
    (paragraph,) = paragraphs(document)
    assert_equal ['I / me', 'go / come'].map { |gloss| spaced(gloss) }, paragraph.css('rt').map(&:text)
  end

  def test_empty_cells_drop_the_ruby_or_the_column_and_an_empty_word_gets_a_no_break_space
    document = ruby_page(example(table([['jbo', ['mi', '', 'cu', '', 'klama']], ['gloss', ['I', 'own', '', '', 'go']]])))
    (paragraph,) = paragraphs(document)
    assert_equal %(<p class="exr" lang="jbo" xml:lang="jbo"><ruby><span class="b">mi</span><rt lang="en" xml:lang="en"><span class="g">&#xA0;I&#xA0;</span></rt></ruby> ) +
                 %(<ruby><span class="b">&#xA0;</span><rt lang="en" xml:lang="en"><span class="g">&#xA0;own&#xA0;</span></rt></ruby> cu ) +
                 %(<ruby><span class="b">klama</span><rt lang="en" xml:lang="en"><span class="g">&#xA0;go&#xA0;</span></rt></ruby></p>),
                 flat(paragraph)
  end

  def test_a_gloss_row_longer_than_the_lojban_row_keeps_its_glosses
    document = ruby_page(example(table([['jbo', %w[mi]], ['gloss', %w[I go]]])))
    (paragraph,) = paragraphs(document)
    assert_equal ['mi', "\u00a0"], paragraph.css('ruby').map { |ruby| ruby.children.first.text }
    assert_equal %w[I go].map { |gloss| spaced(gloss) }, paragraph.css('rt').map(&:text)
  end

  # A word with a space stays one word in span.b, with its plain space, so
  # a search for the typed phrase finds it, and the pair does not break.
  def test_a_word_with_a_space_stands_in_one_span_with_its_space
    document = ruby_page(example(table([['jbo', ['la .ibymym.', 'skami']], ['gloss', %w[IBM computers]]])))
    (paragraph,) = paragraphs(document)
    assert_equal [['b'], ['b']], paragraph.css('ruby').map { |ruby| ruby.element_children.first['class'].split }
    assert_equal ['la .ibymym.', 'skami'], paragraph.css('ruby > span.b').map(&:text)
    assert_equal [2, 2], paragraph.css('ruby').map { |ruby| ruby.children.length }
  end

  # A forced break goes, and the hyphen before it stays.
  def test_a_long_gloss_loses_its_forced_breaks
    long = 'specific-things-described'
    document = ruby_page(example(table([['jbo', %w[le]], ['gloss', [long]]])))
    (paragraph,) = paragraphs(document)
    assert_equal [spaced(long)], paragraph.css('rt').map(&:text)
    assert_empty document.css('.fb')
  end

  def test_a_row_of_full_width_becomes_a_block_after_the_ruby_paragraph
    document = ruby_page(example(table(FIRST + [['informalequation', 3]])))
    (paragraph,) = paragraphs(document)
    after = paragraph.next_element
    assert_equal ['div', 'exx', 'informalequation'], [after.name, after['class'], after.text]
  end

  def test_a_box_without_gloss_rows_becomes_words_with_no_ruby
    document = ruby_page(example(table([['jbo', %w[mi klama]]])))
    (paragraph,) = paragraphs(document)
    assert_equal %(<p class="exr exw" lang="jbo" xml:lang="jbo">mi klama</p>), flat(paragraph)
  end

  # Kindle delivers the whole book as fixed pages for MathML in ruby text.
  def test_a_box_with_mathml_or_two_lojban_rows_stays_a_table_with_its_layout
    document = ruby_page(example(table([['jbo', %w[li xy]], ['gloss', ['the-number', MATH]]]), id: 'm') +
                         example(table([['jbo', %w[mi]], ['jbo', %w[do]], ['gloss', %w[I]]]), id: 'j') +
                         example(table(FIRST), id: 'r'))
    assert_equal 2, boxes(document).length
    assert_equal 1, paragraphs(document).length
    boxes(document).each do |box|
      assert_equal 'table', box.name
      assert_includes classes_of(box.parent), 'rfw'
      assert_includes classes_of(box.ancestors('div').find { |node| classes_of(node).include?('example') }), 'rfe'
      assert box.at_xpath('.//*[local-name()="td"][contains(@class, "kr")]')
    end
    refute_includes classes_of(document.at_xpath('//*[@id="r"]')), 'rfe'
    assert_equal ['MathML in a word cell', 'more than one Lojban row'], boxes(document).map { |box| R.ruby_reason(box) }
  end

  # An example decides on its joined form. If it stays a table, it keeps one
  # box for each printed line, exactly as in the table ePub, and none of its
  # lines becomes ruby, though the first line alone could.
  def test_an_example_that_stays_a_table_keeps_its_printed_lines_as_in_the_table_epub
    long = [['jbo continuation', %w[batci lo gerku]], ['gloss continuation', ['bites', 'a' * 30, 'dog.']]]
    body = example(table(FIRST), table(long))
    document = ruby_page(body)
    tables = page(body)
    assert_empty R.transform!(tables, :epub_tables)
    R.restructure!(tables, :epub_tables)
    assert_empty paragraphs(document)
    assert_equal 2, boxes(document).length
    assert_equal boxes(tables).map { |box| flat(box) }, boxes(document).map { |box| flat(box) }
    refute_match(/\brfk\b/, document.to_xml)
    assert_equal [nil, "a word or gloss longer than #{R::RUBY_PAIR_LIMIT} characters"],
                 boxes(document).map { |box| R.ruby_reason(box) }
  end

  # Outside an example, each table decides with the continuation tables
  # that follow it, and no more.
  def test_a_table_outside_an_example_decides_with_its_continuations_only
    long = [['jbo', %w[mi]], ['gloss', ['a' * 30]]]
    document = ruby_page(%(<div class="section">#{table(long)}#{table(FIRST)}#{table(SECOND)}</div>))
    assert_equal 1, boxes(document).length
    (paragraph,) = paragraphs(document)
    assert_equal 6, paragraph.css('ruby').length
    refute_match(/\brfk\b/, document.to_xml)
  end

  # A ruby pair cannot break, and Kindle cuts a pair that runs past the page.
  def test_a_box_with_a_ruby_pair_over_the_limit_stays_a_table
    limit = R::RUBY_PAIR_LIMIT
    document = ruby_page(example(table([['jbo', %w[le nanmu]], ['gloss', ['a' * (limit + 1), 'man']]]), id: 'g') +
                         example(table([['jbo', %w[le nanmu]], ['gloss', ['a' * 10, 'man']],
                                        ['gloss', ['b' * (limit - 12), 'x']]]), id: 's') +
                         example(table([['jbo', %w[le nanmu]], ['gloss', ['a' * limit, 'man']]]), id: 'f') +
                         example(table([['jbo', ['l' * (limit + 5), 'mi']], ['gloss', ['', 'I']]]), id: 'w'))
    assert_equal ["a word or gloss longer than #{limit} characters"] * 2, boxes(document).map { |box| R.ruby_reason(box) }
    assert_equal 2, paragraphs(document).length
  end

  def test_the_step_stops_at_ruby_that_kindle_does_not_take
    document = ruby_page(example(table(FIRST)))
    rt = document.at_css('rt span')
    rt.add_child(Nokogiri::XML(%(<math xmlns="http://www.w3.org/1998/Math/MathML"><mi>x</mi></math>)).root)
    error = assert_raises(R::Error) { R.check_ruby!(document) }
    assert_match(/MathML in ruby/, error.message)
    document = ruby_page(example(table(FIRST)))
    document.at_css('ruby').add_child(document.create_element('rtc'))
    assert_raises(R::Error) { R.check_ruby!(document) }
  end

  def test_the_main_and_table_epub_keep_their_boxes
    %i[epub epub_tables].each do |edition|
      document = page(example(table(FIRST)))
      R.transform!(document, edition)
      R.restructure!(document, edition)
      assert_empty paragraphs(document)
      assert_equal 1, boxes(document).length
    end
  end

  def test_the_stylesheet_has_the_ruby_rules_only_with_ruby_paragraphs
    document = ruby_page(example(table(FIRST)) + example(table([['jbo', %w[mi]], ['jbo', %w[do]], ['gloss', %w[I]]]), id: 'j'))
    usage = R::Usage.new
    usage.add_document(document, 'sample')
    assert_equal [1, 1], [usage.tables, usage.ruby]
    css = R.stylesheet(usage, :epub)
    assert css.end_with?(R::RUBY_RULES.map { |rule| "#{rule}\n" }.join)
    plain = page(example(table(FIRST)))
    R.transform!(plain, :epub)
    R.restructure!(plain, :epub)
    usage = R::Usage.new
    usage.add_document(plain, 'sample')
    refute_includes R.stylesheet(usage, :epub), '.exr'
  end
end

class PreprocessTest < Minitest::Test
  # The marker comes from scripts/xml_preprocess.rb. Run the real script on
  # a small book and read the classes of its rows.
  def test_continuation_rows_are_marked
    book = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <book xmlns="http://docbook.org/ns/docbook" xmlns:xlink="http://www.w3.org/1999/xlink" version="5.0">
        <chapter xml:id="c1"><title>T</title><section xml:id="s1"><title>T</title>
          <example xml:id="e1" role="interlinear-gloss-example"><title/>
            <interlinear-gloss><jbo>lo nanmu</jbo><gloss>the man</gloss></interlinear-gloss>
            <interlinear-gloss><jbo>… batci</jbo><gloss>… bites</gloss></interlinear-gloss>
          </example>
        </section></chapter>
      </book>
    XML
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'cll.xml')
      File.write(path, book)
      output, error, status = Open3.capture3('ruby', File.join(ROOT, 'scripts/xml_preprocess.rb'), path)
      skip "xml_preprocess.rb needs the full book: #{error.lines.last}" unless status.success?
      classes = output.scan(/<tr class="([^"]*)"/).flatten.map(&:split)
      assert_equal [%w[jbo], %w[gloss], %w[jbo continuation], %w[gloss continuation]], classes
      refute_includes output, '…'
    end
  end
end
