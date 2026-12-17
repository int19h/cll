require 'nokogiri'

# Break points for a phone with a large text size (issue #479).
#
# DocBook joins a heading's label and its first word with a no-break space,
# as in "Chapter 10.&nbsp;Imaginary". Words joined by a slash, such as
# "Predication/sentence", have no break point either. When such a run is
# wider than the text column, the browser can only break it between two
# letters. This inserts an empty span after the no-break space that follows
# a label, and after a slash between two words. Only inside the large-text
# query of html-layout.css does the stylesheet give the span a zero-width
# space, as generated content with empty alternative text. So the default
# layout does not change, and copied text, find and the accessible name
# never contain the zero-width space.
#
# The span still splits the text where it stands, and Chromium then
# hyphenates the word after it, which it does not do in the plain run. So
# the run that holds the break points, between two points where a line can
# already break, goes into a second span that turns hyphenation off. Only
# the HTML editions use these spans: the PDFs and the ePub do not load that
# stylesheet.
module HtmlLargeTextBreaks
  CLASS = 'large-text-break'
  RUN_CLASS = 'large-text-run'
  NBSP = "\u00A0"
  # Text in these elements keeps its words whole: tables and examples
  # scroll, code and addresses are copied, and Lojban text stays as written.
  # The title in the reading bar stays on one line and ends in an ellipsis.
  SKIP_TAGS = %w[head script style pre code kbd samp math textarea table].freeze
  SKIP_DIV_CLASSES = %w[example informaltable table].freeze
  SKIP_CLASSES = %w[simplelist-scroll literallayout word-card uri filename literal email
                    reading-title] + [CLASS, RUN_CLASS]

  # The start of a word, or a bracket or quotation mark before one.
  WORD_START = /[\p{L}\p{N}(\[\u2018\u201C'"]/

  module_function

  def skip_element?(element)
    return true if SKIP_TAGS.include?(element.name)
    return true if element['lang'] == 'jbo' || element['xml:lang'] == 'jbo'

    classes = element['class'].to_s.split
    return true if element.name == 'div' && classes.intersect?(SKIP_DIV_CLASSES)

    classes.intersect?(SKIP_CLASSES)
  end

  def skipped?(node)
    node.ancestors.any? { |ancestor| ancestor.element? && skip_element?(ancestor) }
  end

  # The offsets in text after which a break goes. prev is the character
  # before the text, and nxt the character after it, in document order.
  def break_offsets(text, prev, nxt)
    return [] if text.include?('://')

    offsets = []
    chars = text.chars
    chars.each_with_index do |char, index|
      before = index.zero? ? prev : chars[index - 1]
      after = index + 1 < chars.size ? chars[index + 1] : nxt
      case char
      when NBSP
        # The no-break space after a label such as "10." or "A.".
        offsets << index + 1 if before == '.' && after.to_s.match?(WORD_START)
      when '/'
        # Words, and also "x4/terminating", "[rise]/[peak]" and
        # "mammal/'animal'/beast". Not a number such as 1/2.
        next if before.nil? || before.match?(/[[:space:]\/]/) || after.nil?
        next unless after.match?(WORD_START)
        next if before.match?(/\p{N}/) && after.match?(/\p{N}/)

        offsets << index + 1
      end
    end
    offsets
  end

  # A line can already break at a space, and after a hyphen or a dash.
  # Chromium hyphenates the text between two such points only when no slash
  # or no-break space joins it, so the run spans that text and no more.
  EDGE = /[ \t\r\n\-\u00AD\u2010-\u2014]/
  DASH = /[\-\u00AD\u2010-\u2014]/

  # The runs of text that hold the break points: from the point before the
  # first offset where a line can already break, to the point after the
  # last one. A no-break space is part of a run.
  def runs(text, offsets)
    offsets.map do |offset|
      start = offset.zero? ? nil : text.rindex(EDGE, offset - 1)
      start = start.nil? ? 0 : start + 1
      finish = text.index(EDGE, offset)
      finish = if finish.nil? then text.length
               elsif text[finish].match?(DASH) then finish + 1
               else finish
               end
      [start, finish]
    end.chunk_while { |left, right| right[0] < left[1] }.map do |group|
      [group.first[0], group.last[1], offsets.select { |offset| offset >= group.first[0] && offset <= group.last[1] }]
    end
  end

  def text_node(text, document)
    Nokogiri::XML::Text.new(text, document)
  end

  def add!(document)
    body = document.at_xpath('//*[local-name()="body"]')
    return 0 unless body

    texts = body.xpath('.//text()').to_a
    added = 0
    texts.each_with_index do |node, index|
      next unless node.content.include?(NBSP) || node.content.include?('/')
      next if skipped?(node)

      prev = index.zero? ? nil : texts[index - 1].content[-1]
      following = texts[(index + 1)..].find { |text| !text.content.empty? }
      nxt = following&.content&.[](0)
      text = node.content
      offsets = break_offsets(text, prev, nxt)
      next if offsets.empty?

      done = 0
      runs(text, offsets).each do |start, finish, points|
        node.add_previous_sibling(text_node(text[done...start], document)) if start > done
        run = Nokogiri::XML::Node.new('span', document)
        run.namespace = node.parent.namespace
        run['class'] = RUN_CLASS
        piece = start
        points.each do |offset|
          run.add_child(text_node(text[piece...offset], document)) if offset > piece
          mark = Nokogiri::XML::Node.new('span', document)
          mark.namespace = node.parent.namespace
          mark['class'] = CLASS
          run.add_child(mark)
          added += 1
          piece = offset
        end
        run.add_child(text_node(text[piece...finish], document)) if finish > piece
        node.add_previous_sibling(run)
        done = finish
      end
      if done < text.length
        node.content = text[done..]
      else
        node.unlink
      end
    end
    added
  end
end
