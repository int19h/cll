module HtmlLinkPreviews
  BOOK_DESCRIPTION = 'A community edition of The Complete Lojban Language. Learn how current Lojban works, from pronunciation and word formation to grammar and usage.'
  THEME_COLOR = '#1f5f5b'
  MAX_DESCRIPTION_LENGTH = 300
  OMIT_INLINE = '.status-label, .status-label-inline, .footnote, .footnoteref, .display-none, .indexterm, script'
  LIST_INTRO = /\AThe following (?:experimental )?(?:cmavo|gismu)\b.*? discussed in this section[:.]/
  EXAMPLE_INTROS = [
    'Consider the ', 'Consider this ', 'Let us consider', 'Let us now consider',
    "Let's look at", 'Suppose we say', 'Using the facilities', 'What does it mean',
    'What happens if', 'We cannot express this', 'There are two plausible Lojban translations',
    'The following brief dialogue is from', 'The Lojban bridi corresponding to Example'
  ].freeze
  CROSS_REFERENCE_INTRO = /\A(?:This section is a logical continuation\b|\(The complete list of\b)/
  CONTINUATION = /\A(?:and|or|which|when|where|has|is|that|we)\b/
  EXCLUDED_BLOCK = '.example, .blockquote, blockquote, .informaltable, .table, table, .simplelist-scroll, ' \
                   '.itemizedlist, .orderedlist, .variablelist, .bullets, ul, ol, dl, ' \
                   '.figure, .mediaobject, .equation, .informalequation, pre, .status-note, .display-none'
  SENTENCE_END = /[.!?]+(?: ?[”’"')\]])*(?= |\z)/
  NON_SENTENCE_PERIOD = /(?:\b(?:Mr|Mrs|Ms|Dr|Prof|St|vs|cf|e\.g|i\.e|[A-Z])|(?:\A| )\.\S+)\z/
  PLACE_NUMBER = /(?<![[:alnum:]_])x[0-9]+(?![[:alnum:]_])/
  SUBSCRIPTS = '₀₁₂₃₄₅₆₇₈₉'
  PROSE_PAGES = '.section, .chapter, .appendix, .part, .preface'

  def self.add!(document, book_title, og_image_url: nil)
    head = document.at_css('head')
    title = plain_text(head.at_css('title'))
    book_title = compact(book_title)
    # In document order, the outermost book or chunk precedes its contents.
    page = document.at_css('body').at_css(".book, #{PROSE_PAGES}, .glossary, .index")
    is_book = page&.matches?('.book')
    preview_title = is_book ? book_title : "#{title} | #{book_title}"
    description = truncate(prose(page).to_s) || truncate(fallback(page, title, book_title))
    image_url = og_image_url.to_s.strip

    tags = {
      'description' => description,
      'og:title' => preview_title,
      'og:description' => description,
      'og:site_name' => book_title,
      'og:type' => is_book ? 'website' : 'article',
      'twitter:card' => 'summary',
      'theme-color' => THEME_COLOR
    }
    # An empty preview image URL leaves the tag out, so the HTML archive
    # stays relocatable with no link to any website (issue #576).
    tags['og:image'] = image_url unless image_url.empty?
    tags.each do |key, content|
      meta = document.create_element('meta', 'content' => content)
      meta[key.start_with?('og:') ? 'property' : 'name'] = key
      head.add_child(meta)
    end
  end

  def self.prose(page)
    # Only read paragraphs owned by this page. A chapter can also contain
    # its first section when DocBook renders that section in the same chunk.
    return unless page&.matches?(PROSE_PAGES)

    candidates = page.element_children.to_a
    if page.matches?('.chapter, .appendix')
      first_section = candidates.find { |child| child.matches?('.section') }
      candidates.concat(first_section.element_children.to_a) if first_section
    end
    candidates.each do |paragraph|
      next unless paragraph.name == 'p'
      next if paragraph.matches?('.status-note, .display-none')

      text = plain_text(paragraph)
      # DocBook can split a sentence around an example or a definition.
      if text.match?(CONTINUATION)
        next if paragraph.matches?('.noindent')
        if paragraph.previous_element&.matches?('.blockquote')
          text = text.sub(/\A[^.!?]*[.!?] /, '')
          next if text.match?(CONTINUATION)
        end
      end
      following = paragraph.next_element
      following = following.next_element while following&.matches?('p.allowbreaks') && following.text.strip.empty?
      next if text.empty? || lead_in?(text, following)

      text = end_before_block(text) if following&.matches?(EXCLUDED_BLOCK)
      return text unless text.empty?
    end
    nil
  end

  def self.end_before_block(text)
    last_end = nil
    text.scan(SENTENCE_END) do
      ending = Regexp.last_match
      next if ending[0].start_with?('.') && text[0...ending.begin(0)].match?(NON_SENTENCE_PERIOD)

      # Punctuation inside a quote or parentheses can precede more of
      # the same sentence, as in “What?” he asked.
      if ending[0].match?(/[”’"')\]]/) && text[ending.end(0)..].match?(/\A [[:lower:]]/)
        next
      end
      last_end = ending.end(0)
    end

    return text[0...last_end] if last_end

    # A complete introduction can end in a colon before a list or example.
    text.end_with?(':') ? text : ''
  end

  def self.lead_in?(text, following)
    return true if text.match?(LIST_INTRO)
    return true if text.match?(CROSS_REFERENCE_INTRO)
    return true if text.start_with?('A few other points:', "Well, that's quite a list", 'Except as noted,')
    return false unless following

    # A label for a table is often marked up as a paragraph.
    return true if following.matches?('.informaltable, .table') && text.length < 45
    return true if following.matches?('.blockquote') && text.end_with?(' has the place structure:')

    following.matches?('.example') && text.length < 100 && text.start_with?(*EXAMPLE_INTROS)
  end

  def self.plain_text(node)
    copy = node.dup
    copy.css(OMIT_INLINE).remove
    compact(copy.text).gsub(/ ([,;:!?])(?= |\z)/, '\\1')
  end

  def self.compact(text)
    text.gsub(/[[:space:]]+/, ' ').strip.gsub(PLACE_NUMBER) do |place|
      place.tr('0123456789', SUBSCRIPTS)
    end
  end

  def self.fallback(page, title, book_title)
    case
    when page&.matches?('.book')
      BOOK_DESCRIPTION
    when page&.matches?('.glossary')
      "Look up Lojban words and their definitions in the glossary of #{book_title}."
    when page&.matches?('.index')
      "Use the #{title} to find words and topics in #{book_title}."
    else
      "Explore “#{title}” in #{book_title}, a reference to current Lojban."
    end
  end

  def self.truncate(text)
    return if text.empty?
    return text if text.length <= MAX_DESCRIPTION_LENGTH

    prefix = text[0, MAX_DESCRIPTION_LENGTH].rpartition(' ').first
    "#{prefix}…" unless prefix.empty?
  end
end
