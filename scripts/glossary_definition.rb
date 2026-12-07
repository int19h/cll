# frozen_string_literal: true

# The same presentation travels with a definition into an HTML card and
# into readers that copy an EPUB target without the publication stylesheet.
require 'nokogiri'

module GlossaryDefinition
  XML = Nokogiri::XML::Node::SaveOptions::AS_XML
  STYLES = {
    'p' => 'margin: 0; line-height: 1.35; %{alignment}; text-indent: 0; overflow-wrap: anywhere',
    'p + p' => 'margin-top: 0.4em',
    'a' => 'color: inherit',
    'a.lang-jbo' => 'font-style: italic',
    '.math-nobreak' => 'display: inline-block; text-indent: 0; white-space: nowrap',
    '.math-keep' => 'white-space: nowrap',
    'img.epub-ink-diagram' =>
      'display: block; margin-inline: auto; max-width: 60%; max-height: 350px; ' \
      'box-sizing: border-box; padding: 0.2em; background-color: #fff; ' \
      'background-image: linear-gradient(#fff, #fff); mix-blend-mode: normal'
  }.freeze

  def self.style(node, paragraph_alignment: 'text-align: start')
    node.css('a[lang="jbo"]').each do |link|
      link['class'] = (link['class'].to_s.split | ['lang-jbo']).join(' ')
    end
    STYLES.each do |selector, declarations|
      declarations = format(declarations, alignment: paragraph_alignment) if selector == 'p'
      node.css(selector).each do |element|
        element['style'] = [element['style'], declarations].compact.join('; ')
      end
    end
  end

  def self.card_html(definition)
    fragment = Nokogiri::XML::DocumentFragment.parse(definition.inner_html) { |c| c.strict.nonet }
    fragment.xpath('.//para').each { |para| para.name = 'p' }
    fragment.xpath('.//inlineequation').each { |equation| equation.replace(equation.children) }
    fragment.xpath('.//phrase').each do |phrase|
      phrase.name = 'span'
      phrase['class'] = phrase.remove_attribute('role').value if phrase['role']
    end
    fragment.xpath('.//foreignphrase').each { |phrase| phrase.name = 'em' }
    fragment.xpath('.//*[@xml:lang]').each do |node|
      node['lang'] = node.attribute_with_ns('lang', 'http://www.w3.org/XML/1998/namespace').remove.value
    end
    # Indentation is not token text. Keep it out of a math-only box.
    fragment.xpath('.//*[local-name()="math"]//*[./*]/text()[normalize-space(.) = ""]').unlink
    fragment.xpath('.//*[local-name()="math"]/text()[normalize-space(.) = ""]').unlink
    style(fragment)
    fragment.to_xml(save_with: XML)
  end
end
