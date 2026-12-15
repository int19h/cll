# frozen_string_literal: true

# Mark each numbered example that has a recording, for the listen button of
# assets/scripts/sance-next.js. The recording of Example 12.56 is
# assets/media/examples/12.56.ogg in the book folder. The mark is the file
# name in a data-audio attribute on div.example. The script then adds the
# buttons at load and requests a recording only when a reader presses one.
#
# Only the online HTML forms that load the script get the mark. The ePub,
# the PDFs and the one-page form have no audio.
module HtmlExampleAudio
  FOLDER = 'assets/media/examples'
  XHTML = 'http://www.w3.org/1999/xhtml'
  # The label of a numbered example, "Example 12.56.", with any spaces. The
  # book's examples have no title text; a DocBook title would follow the label.
  LABEL = /\AExample[[:space:]]+([0-9A-Z]+\.[0-9]+)\.(?:[[:space:]]|\z)/

  module_function

  # Returns the count of examples that got a mark.
  def mark!(document, folder: FOLDER)
    marked = 0
    document.xpath('//h:div[contains(concat(" ", normalize-space(@class), " "), " example ")]' \
                   '/h:div[contains(concat(" ", normalize-space(@class), " "), " example-title ")]',
                   'h' => XHTML).each do |title|
      label = title.text.gsub(/[[:space:]]+/, ' ').strip
      number = LABEL.match(label)&.[](1)
      next unless number
      name = "#{number}.ogg"
      next unless File.file?(File.join(folder, name))
      title.parent['data-audio'] = name
      marked += 1
    end
    marked
  end
end
