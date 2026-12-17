# frozen_string_literal: true

# DocBook XSL 1.78.1 renders index links and labels as strings. Keep its
# sorting and link generation, but pass the text through our language-only
# templates before writing it. XHTML5 imports this XHTML index stylesheet.
require 'tempfile'

path = ARGV.fetch(0)
raise "Refusing to patch symbolic link: #{path}" if File.symlink?(path)

# Refuse any symbolic-link directory along the unpacked DocBook XSL hierarchy
# (<builddir>/xml/docbook-xsl-1.78.1/xhtml/autoidx.xsl) so a linked directory
# cannot redirect the patch into a checkout or external tree.
dir = File.dirname(path)
3.times do
  raise "Refusing to patch inside symbolic-link directory: #{dir}" if File.symlink?(dir)
  parent = File.dirname(dir)
  break if parent == dir
  dir = parent
end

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
if patched != original
  target_dir = File.dirname(path)
  Tempfile.create(['.autoidx-', '.xsl'], target_dir, binmode: true) do |tmp|
    tmp_path = tmp.path
    begin
      tmp.write(patched)
      tmp.close
      File.chmod(0o644, tmp_path)
      raise "Refusing to replace symbolic link: #{path}" if File.symlink?(path)
      File.rename(tmp_path, path)
    rescue StandardError
      File.unlink(tmp_path) if File.exist?(tmp_path)
      raise
    end
  end
end
