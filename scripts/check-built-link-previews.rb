#!/usr/bin/env ruby
# Compare real HTML builds of the same book content to catch preview regressions.

require 'nokogiri'

reference, current = ARGV
abort "Usage: #{$PROGRAM_NAME} REFERENCE_BUILD CURRENT_BUILD" unless ARGV.length == 2

fields = %w[description og:title og:description og:site_name og:type twitter:card theme-color]
read_previews = lambda do |path|
  document = Nokogiri::XML(File.binread(path)) { |config| config.strict.nonet }
  metas = document.css('head > meta').group_by { |meta| meta['property'] || meta['name'] }
  fields.to_h do |field|
    nodes = metas.fetch(field, [])
    abort "#{path}: expected exactly one #{field} tag, found #{nodes.length}" unless nodes.length == 1
    value = nodes.first['content']
    abort "#{path}: empty #{field}" if value.nil? || value.empty?
    [field, value]
  end
end

changed = false
%w[xhtml_section_chunks xhtml_no_chunks].each do |edition|
  pages = [reference, current].map do |build|
    Dir.glob('*.html', base: File.join(build, edition)).sort
  end
  abort "#{reference}/#{edition}: no HTML pages" if pages.first.empty?
  unless pages.first == pages.last
    warn "#{edition}: missing pages #{(pages.first - pages.last).inspect}"
    warn "#{edition}: added pages #{(pages.last - pages.first).inspect}"
    changed = true
  end

  fallbacks = [0, 0]
  compared = pages.first & pages.last
  differences = 0
  compared.each do |page|
    before, after = [reference, current].each_with_index.map do |build, index|
      values = read_previews.call(File.join(build, edition, page))
      fallbacks[index] += 1 if values.fetch('description').start_with?('Explore “')
      values
    end
    next if before == after

    differences += 1
    fields.each do |field|
      next if before[field] == after[field]

      warn "#{edition}/#{page} #{field}: #{before[field].inspect} → #{after[field].inspect}"
    end
  end
  puts "#{edition}: #{compared.length} pages compared, #{differences} changed; generic descriptions #{fallbacks.join(' → ')}"
  changed = true if differences.positive?
end

exit 1 if changed
