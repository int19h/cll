# frozen_string_literal: true

module EpubDiagrams
  def self.mark(node)
    node.xpath('.//h:img[@src]', 'h' => 'http://www.w3.org/1999/xhtml').each do |image|
      source = image['src'].delete_prefix('./')
      next unless source.match?(%r{\Aassets/media/chapter-[^/]+\.png\z})

      image.add_class('epub-ink-diagram')
      image.add_class('epub-predication-diagram') if source == 'assets/media/chapter-2-diagram.svg.png'
    end
  end
end
