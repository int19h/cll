# Shared by the renderer and the gloss lint.
require 'nokogiri'

def table_row_by_words node
  newchildren = []
  merge_with_previous = false
  node.children.each do |child|
    if child.text?
      words = child.text.gsub('--',"\u00A0").split( %r{\s+} )
      # Hide ellipses for now
      words.delete('…')
      words.each_index do |word_index|
        word = words[word_index]
        td = node.document.parse("<td></td>").first

        if word =~ %r{^\s*$}
          next
        end

        # Handle dashes
        if word == '[-]'
          td.content = '-'
        elsif word == '-'
          td.content = ''
        else
          td.content = word
        end

        if merge_with_previous
          newchildren.last << td.content
          merge_with_previous = false
        else
          newchildren << td
        end

        # Handle word-hyphen-quote, i.e.: lerfu-<quote>c</quote>,
        # which should stay together
        if word_index == words.length-1 && word[-1] == "-" && child.next && !(child.next.text?) && child.next.element? && child.next.name == 'quote'
          merge_with_previous = true
        end
        # Keep attached text with its subscript or place name.
        # For a place, whitespace before the element starts a new cell.
        if word_index == words.length-1 && child.next&.name == 'place' && child.text !~ /\s\z/
          merge_with_previous = true
        end
        # Handle word-subscript, i.e.: a<subscript>1</subscript>,
        # which should stay together
        if word_index == words.length-1 && child.next && !(child.next.text?) && child.next.element? && child.next.name == 'subscript'
          merge_with_previous = true
        end
      end
    elsif child.element?
      # Copy the inline node directly to preserve its text and whitespace.
      newchildren << node.document.create_element('td') unless merge_with_previous
      inline = child.dup
      if %w[jbo gloss].include?(node.name) && inline['xml:lang']
        # A quotation can use the row's no-split marker inside a language span.
        inline.xpath('.//text()[contains(., "--")]').each do |text|
          text.content = text.content.gsub('--', "\u00A0")
        end
      end
      newchildren.last << inline
      merge_with_previous = false

      # Handle the text coming right after an element, for example <place>x1</place>--and--…
      # or a trailing punctuation token after <quote>John</quote>., without merging a closing
      # parenthesis that glosses a terminator or a Lojban word starting with a period
      # (such as a zoi closing delimiter after <phrase>…</phrase>.ku'ot.).
      if child.next && child.next.text? &&
         (%w(= - / ]).include?(child.next.text[0]) || child.next.text.match?(/\A[.,;:?!]+(?:\s|\z)/))
          merge_with_previous = true
      end
    end
  end
  newnode = node.replace( "<tr class='#{node.name}'></tr>" ).first
  newnode['xml:lang'] = node['xml:lang'] if node['xml:lang']
  newnode.children = Nokogiri::XML::NodeSet.new( node.document, newchildren )

  return newnode
end
