# frozen_string_literal: true

require 'json'
require 'nokogiri'
require_relative 'glossary_definition'

module WordCards
  def self.script(glossary)
    cards = glossary.xpath('.//glossentry').to_h do |entry|
      word = entry.at_xpath('glossterm').xpath('text()').map(&:text).join.strip
      definition = GlossaryDefinition.card_html(entry.at_xpath('glossdef'))
      card = {word: word, definition: definition}
      # scripts/generate_glossary.rb writes this marker when the word has a recording.
      marker = entry.at_xpath('glossterm/guibutton')&.text&.strip
      card[:audio] = "#{marker}.mp3" unless marker.nil? || marker.empty?
      [entry['xml:id'], card]
    end
    "window.CLL_WORDS = #{JSON.generate(cards)};\n"
  end
end

if $PROGRAM_NAME == __FILE__
  abort 'usage: ruby scripts/word_cards.rb BOOK.xml' unless ARGV.length == 1
  # Only the generated paragraphs are read. The external DocBook DTD is
  # not required and no entity from the chapter text is expanded.
  book = Nokogiri::XML(File.read(ARGV.fetch(0))) { |c| c.nonet }
  print WordCards.script(book.root)
end
