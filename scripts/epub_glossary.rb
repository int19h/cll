# frozen_string_literal: true

require 'set'
require_relative 'glossary_definition'

module EpubGlossary
  # Only words a reader can reach need noterefs.
  HIDDEN_CONTAINERS = '.display-none, .guibutton, .whole-index h3, [hidden], [aria-hidden="true"], [inert], template, dialog:not([open])'
  HIDDEN_STYLE = /(?:\A|;)\s*(?:display\s*:\s*none|visibility\s*:\s*(?:hidden|collapse)|
                              content-visibility\s*:\s*hidden)\s*(?:!\s*important\s*)?(?=;|\z)/ix

  def self.hidden_containers(document)
    hidden = document.css(HIDDEN_CONTAINERS).to_set
    document.css('[style]').each do |node|
      style = node['style'].gsub(%r{/\*.*?\*/}m, ' ')
      hidden.add(node) if HIDDEN_STYLE.match?(style)
    end
    hidden
  end

  def self.definition_target(definition, fragment)
    target = Nokogiri::XML::Node.new('div', definition.document)
    target.namespace = definition.namespace
    target['id'] = "def-#{fragment}"
    target['epub:type'] = 'footnote'
    target['role'] = 'doc-footnote'
    definition.children.each { |child| target.add_child(child) }
    definition.add_child(target)
    target
  end

  def self.combine_letter_groups(document)
    document.css('section.glossary').each do |section|
      combined = nil
      section.element_children.each do |group|
        list = group.element_children.first
        unless group.matches?('div.glossdiv') && group['class'] == 'glossdiv' &&
               (group.keys - %w[class id]).empty? && group.element_children.one? &&
               list.name == 'ul' && list['class'] == 'dl epub-glossary-entries' && list.keys == ['class']
          combined = nil
          next
        end
        if combined
          # These groups have no displayed heading. Keep their anchors
          # while removing the list boundary that Play Books paginates at.
          entries = list.element_children
          entries.first['id'] = group['id'] if group['id']
          entries.each { |entry| combined.add_child(entry) }
          group.remove
        else
          combined = list
        end
      end
    end
  end

  def self.apply(documents)
    definitions = {}
    documents.each do |path, document|
      document.css('section.glossary li.dt[id^="valsi-"]').each do |term|
        definition = term.next_element
        unless definition&.matches?('li.glossdef') && definition.element_children.first&.name == 'p'
          abort "#{path}: no definition paragraph for #{term['id']}"
        end
        # A reader may copy this row into a pop-up along with the
        # definition. Let the headword mark the entry in the appendix.
        definition['class'] = (definition['class'].split - ['dd']).join(' ')
        list = definition.parent
        list.add_class('epub-glossary-entries')
        # A single list item gives the reader a block to keep together.
        entry = document.create_element('li', class: 'glossary-entry')
        entry.namespace = term.namespace
        term.add_previous_sibling(entry)
        term.name = 'div'
        definition.name = 'div'
        entry.add_child(term)
        entry.add_child(definition)
        # Explicit alignment keeps Play Books from spreading the last line
        # of an English glossary paragraph that ends with inline math.
        GlossaryDefinition.style(definition, paragraph_alignment: 'text-align: left; text-align-last: left')
        definitions[[File.expand_path(path), term['id']]] = definition
      end
      combine_letter_groups(document)
    end

    targets = {}
    documents.each do |path, document|
      hidden = hidden_containers(document)
      document.css('a.glossterm[href]').each do |link|
        file, fragment = link['href'].split('#', 2)
        next unless fragment&.start_with?('valsi-') && !file.match?(%r{\A(?:[a-z][a-z0-9+.-]*:|//)}i)
        if hidden.include?(link) || link.ancestors.any? { |ancestor| hidden.include?(ancestor) }
          link.name = 'span'
          link.remove_attribute('href')
          next
        end

        dest = file.empty? ? File.expand_path(path) : File.expand_path(file, File.dirname(path))
        key = [dest, fragment]
        definition = definitions.fetch(key) { abort "#{path}: no glossary definition for #{link['href']}" }
        target = targets[key] ||= definition_target(definition, fragment)
        link['href'] = "#{file}##{target['id']}"
        link['epub:type'] = 'noteref'
        link['role'] = 'doc-noteref'
      end
    end
  end
end
