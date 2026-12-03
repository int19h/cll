# Split comparison rows with the renderer from the edition being compared.
require 'nokogiri'
require File.expand_path(ARGV.fetch(0))

document = Nokogiri::XML(STDIN.read) { |config| config.strict.nonet }
document.root.element_children.each do |row|
  result = table_row_by_words(row)
  result.element_children.each do |cell|
    cell.name = 'phrase'
    cell['role'] = 'diff-gloss-cell'
  end
end
print document.root.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::AS_XML)
