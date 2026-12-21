require 'nokogiri'
require 'yaml'
# require 'byebug'

mydir=File.expand_path(File.dirname(__FILE__))
require "#{mydir}/util.rb"
require "#{mydir}/html_format.rb"
require "#{mydir}/html_whitespace_guard.rb"
require "#{mydir}/html_table_spans.rb"
require "#{mydir}/inline_math.rb"

page_path = ARGV[0].to_s
page_name = ARGV[1].to_s
page_name = page_path if page_name.empty?

begin
  $document = Nokogiri::XML(File.read(page_path)) do |config|
    config.options = Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NONET
  end
rescue Nokogiri::XML::SyntaxError => error
  warn "#{page_name}: parse error on the original side: #{error.message.to_s.strip}"
  $stderr.flush
  exit! 1
end

# Drop stuff we don't want, because display: none makes epub sad
$document.css('.glossary h3').remove
$document.css('.whole-index h3').remove
InlineMath.keep_rendered_edges($document)
book_title = ARGV[2].to_s
unless book_title.empty?
  require "#{mydir}/html_link_previews.rb"
  HtmlLinkPreviews.add!($document, book_title, og_image_url: ENV['CLL_OG_IMAGE_URL'])
end
# The online forms that play recordings. The page is in the book folder.
if ENV['CLL_EXAMPLE_AUDIO'] == 'yes'
  require "#{mydir}/html_example_audio.rb"
  HtmlExampleAudio.mark!($document)
end

# Only the HTML editions show these break points (issue #479).
if ENV['CLL_LARGE_TEXT_BREAKS'] == 'yes'
  require "#{mydir}/html_large_text_breaks.rb"
  HtmlLargeTextBreaks.add!($document)
end

mode = ENV.fetch('CLL_HTML_FORMAT', 'pretty')
unless %w[pretty none].include?(mode)
  warn "CLL_HTML_FORMAT must be pretty or none, not #{mode}"
  $stderr.flush
  exit! 1
end

begin
  HtmlTableSpans.normalize!($document)
rescue HtmlTableSpans::Error => error
  warn "#{page_name}: #{error.message}"
  $stderr.flush
  exit! 1
end

# Interlinear examples that wrap (issue #443): online, epub, epub-tables
# (the table ePub), epub-ruby (the ruby ePub) or plain. The PDF recipes
# leave the variable empty, so their HTML keeps the continuation marker and
# has no layout classes.
interlinear = ENV.fetch('CLL_INTERLINEAR', '')
unless interlinear.empty?
  unless %w[online epub epub-tables epub-ruby plain].include?(interlinear)
    warn "CLL_INTERLINEAR must be online, epub, epub-tables, epub-ruby or plain, not #{interlinear}"
    $stderr.flush
    exit! 1
  end
  interlinear = interlinear.tr('-', '_')
  require "#{mydir}/interlinear_reflow.rb"
  begin
    InterlinearReflow.transform!($document, interlinear.to_sym).each do |message|
      warn "#{page_name}: interlinear table left plain: #{message}"
    end
  rescue InterlinearReflow::Error => error
    warn "#{page_name}: #{error.message}"
    $stderr.flush
    exit! 1
  end
end

# The last part of the interlinear step comes after the formatter, which
# would put white space between the inline cells of the new structure.
# It returns the count of tables that it changed.
restructure = lambda do
  return 0 if interlinear.empty?

  InterlinearReflow.restructure!($document, interlinear.to_sym)
rescue InterlinearReflow::Error => error
  warn "#{page_name}: #{error.message}"
  $stderr.flush
  exit! 1
end

if mode == 'none'
  restructure.call
  print HtmlFormat.write($document)
else
  # The writer would insert a Content-Type meta at save time. Put it in the
  # tree first so both writes, and a second format, see the same element.
  HtmlFormat.ensure_content_type_meta!($document)
  before = HtmlFormat.write($document)
  HtmlFormat.format!($document)
  after = HtmlFormat.write($document)
  begin
    HtmlWhitespaceGuard.compare!(before, after, name: page_name)
  rescue HtmlWhitespaceGuard::Unsafe => error
    warn error.message
    $stderr.flush
    exit! 1
  end
  print restructure.call.zero? ? after : HtmlFormat.write($document)
end
$stdout.flush
exit! 0
