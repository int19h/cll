# frozen_string_literal: true

# DocBook XSL 1.78.1 renders index links and labels as strings. Keep its
# sorting and link generation, but pass the text through our language-only
# templates before writing it. XHTML5 imports this XHTML index stylesheet.
require 'tempfile'

args = ARGV.dup
explicit_root = nil
if args[0] == '--root'
  args.shift
  explicit_root = args.shift or raise 'docbook-index-language.rb: --root requires a directory'
end
raise 'usage: docbook-index-language.rb [--root BUILD_ROOT] PATH' unless args.length == 1

raw_path = args.fetch(0)
raise "Refusing to patch symbolic link: #{raw_path}" if File.symlink?(raw_path)

# Resolve the build root once (allowing a top-level build/ link) and refuse
# symbolic links only on components strictly below that root.
abs_lex = File.expand_path(raw_path)
root_real =
  if explicit_root
    File.realpath(explicit_root)
  else
    repo_build = File.expand_path('../build', __dir__)
    File.exist?(repo_build) ? File.realpath(repo_build) : nil
  end

matched_prefix = nil
if root_real
  parts = abs_lex.split('/').reject(&:empty?)
  cur_pref = ''
  parts.each do |part|
    cur_pref = "#{cur_pref}/#{part}"
    if File.exist?(cur_pref) && File.realpath(cur_pref) == root_real
      matched_prefix = cur_pref
      break
    end
  end
  if explicit_root && matched_prefix.nil?
    raise "Target #{raw_path} lies outside build root #{root_real}"
  end
end

if matched_prefix
  rel = abs_lex.delete_prefix(matched_prefix).sub(%r{\A/+}, '')
  raise "Target #{raw_path} must lie strictly below build root #{root_real}" if rel.empty?
  cur = root_real
  rel.split('/').each do |part|
    next if part.empty?
    cur = File.join(cur, part)
    raise "Refusing to patch symbolic link: #{cur}" if File.symlink?(cur)
  end
  path = cur
else
  # Standalone invocation outside repo/build: inspect only DocBook XSL wrapper
  # directories so an enclosing linked scratch root is never rejected.
  dir = File.dirname(abs_lex)
  while File.basename(dir).match?(/\A(?:xhtml|xml|docbook-xsl-[^\/]+|\.docbook-xsl-unpack\.[^\/]+)\z/)
    raise "Refusing to patch inside symbolic-link directory: #{dir}" if File.symlink?(dir)
    parent = File.dirname(dir)
    break if parent == dir
    dir = parent
  end
  path = File.join(File.realpath(File.dirname(abs_lex)), File.basename(abs_lex))
  raise "Refusing to patch symbolic link: #{path}" if File.symlink?(path)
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
