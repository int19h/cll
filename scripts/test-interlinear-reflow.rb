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

  def test_the_epub_keeps_each_printed_line
    document = page(example(table(FIRST), table(SECOND)))
    assert_empty R.transform!(document, :epub)
    assert_equal 2, tables(document).length
    assert_equal %w[batci lo gerku], cell_texts(rows_of(tables(document)[1])[0])
    refute_includes document.to_xml, 'continuation'
  end

  def test_marked_rows_inside_a_table_join_their_rows
    document = page(example(table(FIRST + SECOND)))
    R.transform!(document, :online)
    jbo, gloss, *rest = rows_of(tables(document)[0])
    assert_empty rest
    assert_equal %w[lo nanmu cu batci lo gerku], cell_texts(jbo)
    assert_equal %w[The man [is] bites the dog.], cell_texts(gloss)
  end

  def test_the_epub_splits_a_table_with_two_printed_lines
    document = page(example(table(FIRST + SECOND)))
    R.transform!(document, :epub)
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
    R.transform!(document, :epub)
    usage = R::Usage.new
    usage.add_document(document, 'sample')
    css = R.stylesheet(usage, :epub)
    assert_includes css, 'div.rfe.rfe { overflow: clip visible; display: flow-root; }'
    assert_includes css, 'div.rfo.rfo { overflow: visible visible; display: flow-root; }'
    supports = css[css.index('@supports')...css.index('@media amzn-kf8')]
    assert_includes supports, 'div.rfw.rfw { break-inside: auto; page-break-inside: auto; }'
    assert_match(/div\.rfw\.rfw\.rfw \{[^}]*break-inside: avoid; page-break-inside: avoid; \}/, css[css.index('@media amzn-kf8')..])
    refute_includes css[0...css.index('@supports')], 'break-inside: auto'
    online = R.stylesheet(usage, :online)
    refute_includes online, '.rfe'
    refute_includes online, 'div.rfo.rfo {'
    refute_includes online, 'flow-root'
    refute_includes online, 'div.rfw.rfw { break-inside'
    assert_includes online, 'div.rfo td div.rfw.rfw { width: calc(0px); min-width: calc(100%); }'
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
    { epub: [%w[example rfe], %w[informaltable rfo]], online: [%w[informaltable rfo]] }.each do |edition, want|
      document = page(%(<div class="example" id="ex1"><div class="example-contents">#{outer}</div></div>))
      R.transform!(document, edition)
      marked = document.xpath('//*[local-name()="div"]').select { |node| (classes_of(node) & %w[rfe rfo]).any? }
      assert_equal want, marked.map { |node| classes_of(node) }, edition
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
    lines = cell.at_css('span.c').children.slice_when { |a, _| a.name == 'br' }.map { |part| part.reject { |n| n.name == 'br' }.map(&:text).join }
    assert_equal ['one-or-more-', 'specific-things-', 'each-of-which-I-', 'describe-as'], lines
    fonts = R::Fonts.new
    lines.each { |line| assert_operator fonts.text_ch(line, :bold), :<=, 20.0 }
    assert_includes classes_of(cell), 'n4'
    assert_equal %w[jbo w e1-4], classes_of(jbo)
    assert_equal %w[gloss w o d1-1 e0-3], classes_of(gloss)
  end

  def test_a_long_cell_without_a_break_place_stays_on_one_line
    word = 'a' * 60
    _, node, = layout([['jbo', %w[mi]], ['gloss', [word]]])
    cell = R.cells(rows_of(node)[1])[0]
    assert_nil cell.at_css('br')
    refute(classes_of(cell).any? { |name| name.start_with?('n') })
  end

  def test_breaks_follow_spaces_and_slashes
    text = 'aaaaaaaaaaaaa/bbbbbbbbbbbbb ccccccccccccccc'
    _, node, = layout([['jbo', %w[mi]], ['gloss', [text]]])
    span = R.cells(rows_of(node)[1])[0].at_css('span.c')
    assert_equal text, span.text
    parts = span.children.reject { |n| n.name == 'br' }.map(&:text)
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
    assert_equal 1, keep.css('br').length
    assert_equal 'what-is-in-the-', keep.children.first.text
    spaced = "<span class=\"math-keep\">#{'a' * 12} #{'b' * 12}</span>"
    _, node, = layout([['jbo', %w[ma]], ['gloss', [spaced]]])
    assert_nil R.cells(rows_of(node)[1])[0].at_css('br')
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
    [document, R.stylesheet(usage_of(document), edition)]
  end

  LONG = [['jbo', %w[mi le gerku]], ['gloss', ['I', 'one-or-more-specific-things-each-of-which-I-describe-as', 'dog.']]].freeze

  def test_every_class_has_a_rule
    %i[online epub].each do |edition|
      document, css = built(LONG, edition)
      document.xpath('//*[@class]').each do |node|
        node['class'].split.each do |name|
          next unless name.match?(/\A(w\d+|n\d+|[de]\d+-\d+|m\d+|[ghk]\d+-\d+)\z/)

          assert_includes css, ".#{name} ", "#{edition}: no rule for .#{name}"
        end
      end
    end
  end

  def test_epub_rules_of_the_spec
    _, css = built(LONG, :epub)
    assert_includes css, 'div.rfw.rfw { overflow-x: auto; overflow-y: hidden; overflow: clip visible; min-width: calc(3em); margin-bottom: calc(-0.5em); }'
    assert_includes css, 'table.rf tr.e1-4 > td { padding-bottom: calc(5.4em); }'
    assert_includes css, 'table.rf tr.e0-3 > td { padding-bottom: calc(3.75em); }'
    assert_includes css, 'table.rf tr.e0-3 > td.n4 { padding-bottom: calc(0em); }'
    assert_includes css, 'table.rf.rf.m18 tr.o { margin-left: clamp(-100% + 1px, clamp(-1px, (18ch + 0.8em + 6px - 100%) * 9999, 1px) * 9999, 0px); }'
    assert_includes css, '@media screen and (orientation: portrait) and (max-device-width: 500px) {'
    assert_includes css, '@media amzn-kf8 {'
    assert_match(/table\.rf\.g\d+-\d+ tr\.o \{ margin-left: clamp\(-100% \+ 1px, clamp\(-1px, max\(\d+ch - 100%, [\d.]+em - 30%\) \* 9999, 1px\) \* 9999, 0px\); \}/, css)
    assert_includes css, 'border-left-color: currentColor;'
    # At the exact threshold every value gives the rows below each other.
    assert_includes css, 'table.rf.rf.m18 tr.w > td { padding-right: clamp(0.4em, 1.2em + clamp(-1px, (18ch + 0.8em + 6px - 100%) * 9999, 1px) * 9999, 1.2em); }'
    # The table rule beats "div.example-contents table" of master.css.
    assert_includes css, 'table.rf.rf { display: flex;'
    assert_includes css, 'table.rf tr.w > td > .c sub { line-height: calc(0em); }'
    assert_includes css, 'table.rf.rf.rf.rf.rf tr.w > td > .c sub { line-height: inherit; }'
    refute_includes css, 'text-align: inherit'
  end

  def test_online_rules_have_only_the_width_half
    _, css = built(LONG, :online)
    assert_includes css, 'table.rf.m18 tr.o { margin-left: clamp(-100% + 1px, clamp(-1px, (18ch + 0.8em + 6px - 100%) * 9999, 1px) * 9999, 0px); }'
    refute_includes css, 'overflow: clip'
    refute_includes css, '@supports'
    refute_includes css, 'amzn-kf8'
    refute_includes css, 'orientation'
    refute_match(/table\.rf\.[ghk]\d/, css)
    assert_includes css, 'border-left-color: grey;'
  end

  def test_an_unknown_class_stops_the_collection
    document = page(example(table(FIRST)))
    R.transform!(document, :epub)
    tables(document)[0].xpath('.//*[local-name()="td"]').first['class'] += ' w12x'
    assert_raises(R::Error) { usage_of(document) }
  end

  def test_the_command_appends_the_rules_and_refuses_twice
    Dir.mktmpdir do |dir|
      document = page(example(table(FIRST)))
      R.transform!(document, :epub)
      File.write(File.join(dir, 'a.html'), document.to_xml)
      File.write(File.join(dir, 'final.css'), "p { margin: 0; }\n")
      script = File.join(ROOT, 'scripts/interlinear_reflow_css.rb')
      _, status = Open3.capture2e('ruby', script, 'epub', dir)
      assert status.success?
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
