#!/usr/bin/env ruby
# frozen_string_literal: true

# Rewrite ePub content pages into the HTML5 contract (issue #209).
# The stylesheet writes the navigation document. Apply the same MathML fixes there.

require 'nokogiri'
require_relative 'util'
require_relative 'epub_diagrams'
require_relative 'epub_glossary'

XHTML = 'http://www.w3.org/1999/xhtml'
EPUB_NS = 'http://www.idpf.org/2007/ops'
MATHML = 'http://www.w3.org/1998/Math/MathML'
MATH_NAMESPACES = { 'm' => MATHML }.freeze
INVISIBLE_OPERATORS = /\A[\u2061-\u2064]\z/
PARSE = Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NONET

def fail!(message)
  warn message
  exit 1
end

def read_page(path)
  Nokogiri::XML(File.read(path)) { |config| config.options = PARSE }
rescue Nokogiri::XML::SyntaxError => error
  fail!("#{path}: #{error.message.to_s.strip}")
end

def protect_math(node)
  # Play Books stacks the children of an mrow placed directly in an mfrac.
  # An attribute-free mpadded protects both inline and display operands.
  rows = node.xpath('.//m:mfrac/m:mrow', MATH_NAMESPACES)
  rows.each do |row|
    padding = node.document.create_element('mpadded')
    padding.namespace = row.namespace
    row.add_previous_sibling(padding)
    padding.add_child(row)
  end
  # Play Books adds width to invisible operators even with zero side spacing.
  # A zero-width box removes that gap while retaining the operator token.
  operators = node.xpath('.//m:math//m:mo', MATH_NAMESPACES).select do |operator|
    INVISIBLE_OPERATORS.match?(operator.text.strip)
  end
  operators.each do |operator|
    operator['lspace'] = '0'
    operator['rspace'] = '0'
    padding = node.document.create_element('mpadded', width: '0')
    padding.namespace = operator.namespace
    operator.add_previous_sibling(padding)
    padding.add_child(operator)
  end
  !rows.empty? || !operators.empty?
end

def group_display_clauses(math)
  row = math.at_xpath('./m:mrow', MATH_NAMESPACES)
  return unless row

  # Break at the explicit top-level clause boundary, never inside an operand.
  divider = row.xpath('./m:mo', MATH_NAMESPACES).find { |operator| operator.text.strip == ', then' }
  return unless divider

  continuation = math.document.create_element('mrow')
  continuation.namespace = row.namespace
  divider.xpath('following-sibling::*').each { |child| continuation.add_child(child) }
  divider.content = ','
  then_word = divider.dup
  then_word.content = 'then '
  continuation.prepend_child(then_word)

  # Reserve depth below the first clause so the radical has a clear gap.
  space = math.document.create_element('mspace', depth: '0.65em')
  space.namespace = row.namespace
  row.add_child(space)

  # Give both clauses their own visual line within the same math object.
  table = math.document.create_element('mtable', columnalign: 'left')
  table.namespace = row.namespace
  math.add_child(table)
  [row, continuation].each do |clause|
    line = math.document.create_element('mtr')
    line.namespace = table.namespace
    table.add_child(line)
    cell = math.document.create_element('mtd', style: 'text-align: left')
    cell.namespace = line.namespace
    line.add_child(cell)
    # Table cells reset display style. Keep fractions at display size.
    style = math.document.create_element('mstyle', displaystyle: 'true')
    style.namespace = cell.namespace
    cell.add_child(style)
    style.add_child(clause)
  end
end

def pack_display_math(math)
  # XHTML supplies the block. Use the same inline MathML box as the short
  # formulas, with display-style fractions inside it.
  math.remove_attribute('display')
  math['displaystyle'] = 'true'
  group_display_clauses(math)
  box = math.document.create_element('span', class: 'math-nobreak')
  box.namespace = math.parent.namespace
  math.add_previous_sibling(box)
  box.add_child(math)
end

if ARGV.first == '--nav'
  ARGV.shift
  navigation = ARGV.shift || fail!('--nav requires the packaged navigation path')
  document = read_page(navigation)
  File.write(navigation, document.to_xml) if protect_math(document)
end

fail!('usage: ruby scripts/epub_pages.rb [--nav TOC.xhtml] PAGE.html ...') if ARGV.empty?

documents = ARGV.to_h do |path|
  document = read_page(path)
  document.xpath('//*[local-name()="script"]').each(&:remove)
  html = document.at_xpath('/h:html', 'h' => XHTML)
  fail!("#{path}: page has no html element") unless html
  html.add_namespace_definition('epub', EPUB_NS)
  body = document.at_xpath('/h:html/h:body', 'h' => XHTML)
  fail!("#{path}: page has no body element") unless body
  classes = body['class'].to_s.split
  classes << 'epub' unless classes.include?('epub')
  body['class'] = classes.join(' ')
  # xhtml5 turns the HTML border attribute into "border: 1", which is not
  # valid CSS. The ePub stylesheet draws the old inset rules instead.
  document.xpath('//h:table', 'h' => XHTML).each do |table|
    style = table['style']
    next if style.nil?
    cleaned = style.gsub(/border\s*:\s*1\s*;/, '').strip
    if cleaned.empty?
      table.remove_attribute('style')
    elsif cleaned != style
      table['style'] = cleaned
    end
  end
  listed = document.xpath('//h:dl|//h:dt|//h:dd', 'h' => XHTML).to_a
  listed.each do |node|
    old_name = node.name
    node.name = old_name == 'dl' ? 'ul' : 'li'
    current = node['class']
    node['class'] = current.nil? || current.empty? ? old_name : "#{old_name} #{current}"
  end
  protect_math(body)
  body.xpath('.//m:math[@display="block"]', MATH_NAMESPACES).each { |math| pack_display_math(math) }
  EpubDiagrams.mark(body)
  [path, document]
end

EpubGlossary.apply(documents)
documents.each do |path, document|
  File.write(path, serialize_page(document, mode: :epub))
end
