#!/usr/bin/env ruby
# frozen_string_literal: true

# Rewrite ePub content pages into the HTML5 contract (issue #209).
# The navigation document is not an argument. The stylesheet writes it.

require 'nokogiri'
require_relative 'util'
require_relative 'epub_diagrams'
require_relative 'epub_glossary'

XHTML = 'http://www.w3.org/1999/xhtml'
EPUB_NS = 'http://www.idpf.org/2007/ops'
MATHML = 'http://www.w3.org/1998/Math/MathML'
MATH_NAMESPACES = { 'm' => MATHML }.freeze
PARSE = Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NONET

def fail!(message)
  warn message
  exit 1
end

def display_lines(math)
  row = math.at_xpath('./m:mrow', MATH_NAMESPACES)
  return [math] unless row

  # Break at the explicit top-level clause boundary, never inside an operand.
  divider = row.xpath('./m:mo', MATH_NAMESPACES).find { |operator| operator.text.strip == ', then' }
  return [math] unless divider

  continuation = math.dup(2)
  continuation_row = math.document.create_element('mrow')
  continuation_row.namespace = row.namespace
  continuation.add_child(continuation_row)
  divider.xpath('following-sibling::*').each { |child| continuation_row.add_child(child) }
  divider.content = ','
  then_word = divider.dup
  then_word.content = 'then '
  continuation_row.prepend_child(then_word)
  line = math.document.create_element('div')
  line.namespace = math.parent.namespace
  math.add_next_sibling(line)
  line.add_child(continuation)
  [math, continuation]
end

def pack_display_math(math)
  # XHTML supplies the block. Use the same inline MathML box as the short
  # formulas, with display-style fractions inside it.
  math.remove_attribute('display')
  math['displaystyle'] = 'true'
  # Play Books stacks the children of an mrow placed directly in an mfrac.
  # An unmodified mpadded keeps each row together without changing its size.
  math.xpath('.//m:mfrac/m:mrow', MATH_NAMESPACES).each do |row|
    padding = math.document.create_element('mpadded')
    padding.namespace = row.namespace
    row.add_previous_sibling(padding)
    padding.add_child(row)
  end
  box = math.document.create_element('span', class: 'math-nobreak')
  box.namespace = math.parent.namespace
  math.add_previous_sibling(box)
  box.add_child(math)
end

fail!('usage: ruby scripts/epub_pages.rb PAGE.html ...') if ARGV.empty?

documents = ARGV.to_h do |path|
  begin
    document = Nokogiri::XML(File.read(path)) { |config| config.options = PARSE }
  rescue Nokogiri::XML::SyntaxError => error
    fail!("#{path}: #{error.message.to_s.strip}")
  end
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
  body.xpath('.//m:math[@display="block"]', MATH_NAMESPACES).each do |math|
    display_lines(math).each { |line| pack_display_math(line) }
  end
  EpubDiagrams.mark(body)
  [path, document]
end

EpubGlossary.apply(documents)
documents.each do |path, document|
  File.write(path, serialize_page(document, mode: :epub))
end
