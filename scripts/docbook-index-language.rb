# frozen_string_literal: true

# DocBook XSL 1.78.1 renders index links and labels as strings. Keep its
# sorting and link generation, but pass the text through our language-only
# templates before writing it. XHTML5 imports this XHTML index stylesheet.
path = ARGV.fetch(0)
original = File.binread(path)
patched = original.dup
%w[primary secondary tertiary].each do |level|
  bare = %(<xsl:value-of select="#{level}"/>)
  scoped = %(<xsl:apply-templates select="#{level}" mode="cll.index.language"/>)
  raise "Unexpected DocBook index template for #{level}" unless patched.include?(scoped) || patched.scan(bare).length == 1
  patched.sub!(bare, scoped)
end
bare_title = '<xsl:value-of select="$title"/>'
scoped_title = '<xsl:apply-templates select="exslt:node-set($title)/node()" mode="cll.index.language"/>'
if patched.include?(bare_title)
  raise 'Unexpected number of DocBook index title templates' unless patched.scan(bare_title).length == 2
  patched.gsub!(bare_title, scoped_title)
else
  raise 'Unexpected DocBook index title templates' unless patched.scan(scoped_title).length == 2
end
File.binwrite(path, patched) if patched != original
