#!/usr/bin/env ruby
# Indent-only HTML formatter and whitespace guard (issue #207).
# Run from anywhere: ruby scripts/test-html-format.rb

require 'minitest/autorun'
require 'nokogiri'
require 'open3'
require 'shellwords'
require 'fileutils'
require 'tmpdir'

ROOT = File.expand_path('..', __dir__)
require File.join(ROOT, 'scripts/html_format')
require File.join(ROOT, 'scripts/html_whitespace_guard')
require File.join(ROOT, 'scripts/html_stylesheet_scan')

PARSE = Nokogiri::XML::ParseOptions::STRICT | Nokogiri::XML::ParseOptions::NONET
DOCTYPE = '<!DOCTYPE html>'
META = '<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />'

def page(body, head: "#{META}<title>T</title>")
  <<~XML
    <!DOCTYPE html>
    <html xmlns="http://www.w3.org/1999/xhtml"><head>#{head}</head><body>#{body}</body></html>
  XML
end

def parse(text)
  Nokogiri::XML(text) { |config| config.options = PARSE }
end

def format_text(text)
  document = parse(text)
  HtmlFormat.ensure_content_type_meta!(document)
  before = HtmlFormat.write(document)
  HtmlFormat.format!(document)
  after = HtmlFormat.write(document)
  HtmlWhitespaceGuard.compare!(before, after, name: 'fixture')
  after
end

# The real cleanup shell. Optional lists patch a copy of the formatter
# the way a stylesheet change updates the constants, then the shell runs.
def run_cleanup(source, freeze_classes: nil, freeze_tags: nil, exclusion_classes: nil)
  Dir.mktmpdir do |dir|
    shell = File.join(ROOT, 'scripts/xhtml_postprocess_cleanup.sh')
    if freeze_classes || freeze_tags || exclusion_classes
      scripts = File.join(dir, 'scripts')
      Dir.mkdir(scripts)
      %w[xhtml_postprocess_cleanup.sh xhtml_postprocess_cleanup_file.rb html_table_spans.rb html_format.rb html_stylesheet_scan.rb html_whitespace_guard.rb inline_math.rb util.rb].each do |name|
        FileUtils.cp(File.join(ROOT, 'scripts', name), File.join(scripts, name))
      end
      format_path = File.join(scripts, 'html_format.rb')
      text = File.read(format_path)
      if freeze_classes
        replacement = "FREEZE_CLASSES = %w[#{freeze_classes.join(' ')}].freeze"
        rewritten = text.sub('FREEZE_CLASSES = [].freeze', replacement)
        raise 'freeze constant not patched' if rewritten == text
        text = rewritten
      end
      if freeze_tags
        replacement = "FREEZE_TAGS = %w[#{freeze_tags.join(' ')}].freeze"
        rewritten = text.sub('FREEZE_TAGS = [].freeze', replacement)
        raise 'freeze tag constant not patched' if rewritten == text
        text = rewritten
      end
      if exclusion_classes
        rewritten = text.sub(/EXCLUSION_CLASSES = %w\[(.*?)\]\.freeze/m) do
          "EXCLUSION_CLASSES = %w[#{Regexp.last_match(1)} #{exclusion_classes.join(' ')}].freeze"
        end
        raise 'exclusion constant not patched' if rewritten == text
        text = rewritten
      end
      File.write(format_path, text)
      shell = File.join(scripts, 'xhtml_postprocess_cleanup.sh')
    end
    pages = File.join(dir, 'pages')
    Dir.mkdir(pages)
    FileUtils.cp_r(File.join(ROOT, 'dtd'), File.join(pages, 'dtd'))
    path = File.join(pages, 'page.html')
    File.write(path, source)
    _out, err, status = Open3.capture3('bash', shell, pages)
    [status.success?, err, File.read(path)]
  end
end

# Whitespace runs become one space. A whitespace-only node that CSS drops
# (inside html or head, or between blocks) is omitted, so an indent at a
# free gap compares equal. A run beside inline text stays, so "AB" and
# "A B" differ.
#
# This is not an independent check of rendered text. ignorable_gap? drops
# a gap in head or html, and a gap between elements whose tags are on the
# block list, without asking a browser how it parses the page or which
# CSS applies. A head child that HTML moves into the body, or a table part
# in the wrong parent, can still compare equal. Formatter and guard tests
# cover those cases.
def collapsed_whitespace(text)
  document = parse(text)
  chunks = []
  document.xpath('//text()').each do |node|
    content = node.content
    if HtmlFormat.whitespace_only?(content)
      chunks << ' ' unless ignorable_gap?(node)
    else
      chunks << content.gsub(/[ \t\r\n\f]+/, ' ')
    end
  end
  chunks.join
end

# See collapsed_whitespace. This predicate does not model HTML parsing.
def ignorable_gap?(node)
  parent = node.parent
  return false unless parent&.element?
  return true if parent.name == 'html' || parent.name == 'head'
  return false unless HtmlFormat::BLOCK_TAG[parent.name]
  left = neighbor_element(node, :previous)
  right = neighbor_element(node, :next)
  (left.nil? || block_element?(left)) && (right.nil? || block_element?(right))
end

def neighbor_element(node, direction)
  current = node
  loop do
    current = direction == :previous ? current.previous : current.next
    return nil unless current
    next if current.text? && HtmlFormat.whitespace_only?(current.content)
    return current
  end
end

def block_element?(node)
  node.element? && HtmlFormat::BLOCK_TAG[node.name]
end

def rendered_chars(text)
  parse(text).xpath('//text()').map { |node| node.content.gsub(/[ \t\r\n\f]/, '') }.join
end

def element(text, name, attr = nil)
  node = parse(text).at_xpath("//*[local-name()='#{name}']#{attr}")
  raise "no #{name} in the page" unless node
  node
end

class StylesheetExclusion < Minitest::Test
  def assert_unreadable(css, needle)
    error = assert_raises(HtmlStylesheetScan::Unreadable) do
      HtmlStylesheetScan.exclusion(css, source: 'fixture.css')
    end
    assert_includes error.message, 'fixture.css'
    assert_includes error.message, needle
  end

  def test_real_stylesheets_match_the_constant
    tags = []
    classes = []
    preserve_tags = []
    preserve_classes = []
    Dir[File.join(ROOT, 'assets/css/*.css')].sort.each do |path|
      found = HtmlStylesheetScan.classify(File.read(path), source: path)
      tags.concat(found[0])
      classes.concat(found[1])
      preserve_tags.concat(found[2])
      preserve_classes.concat(found[3])
    end
    compared = comparison_sets
    tags.concat(compared[0])
    classes.concat(compared[1])
    preserve_tags.concat(compared[2])
    preserve_classes.concat(compared[3])
    assert_equal HtmlFormat::EXCLUSION_TAGS.sort, tags.uniq.sort
    assert_equal HtmlFormat::EXCLUSION_CLASSES.sort, classes.uniq.sort
    assert_equal HtmlFormat::FREEZE_TAGS.sort, preserve_tags.uniq.sort
    assert_equal HtmlFormat::FREEZE_CLASSES.sort, preserve_classes.uniq.sort
  end

  def test_each_unreadable_construct_names_the_rule
    assert_unreadable('div\x { display: block }', 'div\x')
    assert_unreadable('@import "other.css";', '@import')
    assert_unreadable('@layer widgets { p { display: block } }', '@layer')
    assert_unreadable('p[hidden] { display: none }', 'p[hidden]')
    assert_unreadable('#main { display: block }', '#main')
    assert_unreadable('p:first-child { display: block }', 'p:first-child')
    assert_unreadable('p:before { display: block }', 'p:before')
    # ::before is the pseudo-element box, not the element.
    tags, classes, preserve_tags, preserve_classes = HtmlStylesheetScan.classify(
      'p.status-note::before { position: absolute; display: block }', source: 'fixture.css'
    )
    assert_empty tags
    assert_empty classes
    assert_empty preserve_tags
    assert_empty preserve_classes
    assert_unreadable('p { display: var(--d) }', 'var(--d)')
    assert_unreadable("p { display: block }\n/* oops", 'comment')
    assert_unreadable('p { display: \62 lock }', '\62')
    assert_unreadable('@page { display: block }', '@page')
    assert_unreadable('@font-face { display: block }', '@font-face')
    assert_unreadable('@page { white-space: pre }', '@page')
    assert_unreadable('@font-face { float: left }', '@font-face')
    assert_unreadable('@page { position: absolute }', '@page')
    assert_unreadable('@font-face { all: initial }', '@font-face')
    assert_unreadable('p:first-child { white-space: pre }', 'p:first-child')
    tags, classes, = HtmlStylesheetScan.classify(
      'div.index dd:empty { display: none }', source: 'fixture.css'
    )
    assert_empty tags
    assert_empty classes
    assert_unreadable('dd:empty span { display: none }', 'dd:empty span')
    assert_unreadable('div { white-space: var(--w) }', 'var(--w)')
  end

  def test_a_comment_hides_a_display_rule_and_ordinary_constructs_parse
    css = <<~CSS
      /* p.secret { display: none } */
      img[src$=".png"] { width: 1px; }
      p::before { content: "\\25C6"; }
      @media screen and (max-width: 800px) { .kept { color: red; } }
      @page chapter:left { @top-left { content: "x"; } }
      @font-face { font-family: "A"; src: url("a.otf"); }
      div:nth-last-child(3) { padding: 0; }
      .shown { display: block; }
      @media { h1 { display: none } }
      @supports (display: flex) { span.box { display: block } }
    CSS
    tags, classes = HtmlStylesheetScan.exclusion(css, source: 'safe.css')
    assert_equal %w[h1], tags.uniq.sort
    assert_empty classes
    refute_includes classes, 'secret'
  end

  # Only the last compound is the subject. display:block, list-item, and a
  # table box exclude nothing. inline-table and every other display value
  # exclude, and so does a visibility value other than visible.
  def test_only_the_subject_is_excluded_and_block_display_is_harmless
    css = <<~CSS
      .article > .titlepage hr { display: none }
      .whole-index h3 { display: none }
      .book > .titlepage .release-version, .release-date { display: block }
      p { display: block }
      li { display: list-item }
      div { display: table }
      td { display: table-cell }
      tr { display: table-row }
      caption { display: table-caption }
      col { display: table-column }
      colgroup { display: table-column-group }
      thead { display: table-header-group }
      tbody { display: table-row-group }
      tfoot { display: table-footer-group }
      span.tutci { display: inline-block }
      div.as-table { display: inline-table }
      section.row { display: flex }
      p.hidden { visibility: hidden }
      p.collapsed { visibility: collapse }
      div.skip { content-visibility: hidden; display: block }
      div.auto { content-visibility: auto }
      p.gone { display: none }
      p.shown { visibility: visible }
      p.clear { content-visibility: visible }
      p.both { display: none; display: block }
      p.hidden-again { display: block; display: none }
      p.important { display: block; display: none !important }
      p.early { display: none !important; display: block }
      p.forced { display: none; display: block !important }
    CSS
    tags, classes = HtmlStylesheetScan.exclusion(css, source: 'subject.css')
    assert_equal %w[div h3 hr p section span], tags.uniq.sort
    assert_equal %w[as-table auto collapsed early gone hidden hidden-again important row skip tutci], classes.uniq.sort
    refute_includes tags, 'li'
    refute_includes classes, 'release-version'
    refute_includes classes, 'release-date'
    refute_includes classes, 'shown'
    refute_includes classes, 'both'
    refute_includes classes, 'forced'
    refute_includes classes, 'clear'
  end

  def test_each_flow_and_whitespace_property
    assert_sets('.probe { white-space: pre }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: pre-wrap }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: pre-line }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: break-spaces }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: nowrap }')
    assert_sets('.probe { white-space: normal }')
    # Only collapse is safe for the longhand. Every other keyword, including
    # normal and nowrap, freezes. A later safe collapse still clears.
    assert_sets('.probe { white-space-collapse: collapse }')
    assert_sets('.probe { white-space-collapse: preserve }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: preserve-breaks }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: preserve-spaces }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: discard }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: break-spaces }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: normal }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: nowrap }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: pre }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: preserve; white-space-collapse: normal }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: preserve; white-space-collapse: nowrap }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: normal; white-space-collapse: preserve }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: nowrap; white-space-collapse: preserve }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: preserve; white-space-collapse: normal !important }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space-collapse: preserve; white-space-collapse: collapse !important }')
    assert_sets('.probe { white-space: collapse }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: preserve }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: preserve-breaks }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: preserve-spaces }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: initial }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: inherit }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: foo(bar) }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: normal; white-space: preserve }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: normal; white-space: made-up }', preserve_classes: %w[probe])
    assert_sets('.probe { float: left }', classes: %w[probe])
    assert_sets('.probe { float: right }', classes: %w[probe])
    assert_sets('.probe { float: inline-start }', classes: %w[probe])
    assert_sets('.probe { float: none }')
    assert_sets('.probe { position: absolute }', classes: %w[probe])
    assert_sets('.probe { position: fixed }', classes: %w[probe])
    assert_sets('.probe { position: sticky }', classes: %w[probe])
    assert_sets('.probe { position: running(title-version) }', classes: %w[probe])
    assert_sets('.probe { position: static }')
    # relative stays in the flow. Excluding it would exclude the tag p
    # from p.status-note in the book stylesheet.
    assert_sets('p.status-note { position: relative }')
    assert_sets('div.probe { all: initial }', tags: %w[div], classes: %w[probe])
    assert_sets('div.probe { all: unset }', tags: %w[div], classes: %w[probe])
    assert_sets('div.probe { all: revert }', tags: %w[div], classes: %w[probe])
    assert_sets('.probe { display: block; float: left }', classes: %w[probe])
    assert_sets('.probe { float: left !important; float: none }', classes: %w[probe])
    assert_sets('.probe { float: left; float: none !important }')
    assert_sets('.probe { white-space: normal; white-space: pre !important }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: pre !important; white-space: normal }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: pre; white-space: nowrap !important }')
    assert_sets('p.probe { white-space: pre; float: left }', tags: %w[p], classes: %w[probe], preserve_tags: %w[p], preserve_classes: %w[probe])
    # A keyword that is not on the safe list is unsafe and wins. A malformed
    # value is dropped and does not replace an earlier declaration.
    assert_sets('.probe { float: top }', classes: %w[probe])
    assert_sets('.probe { float: left; float: top }', classes: %w[probe])
    assert_sets('.probe { float: none; float: top }', classes: %w[probe])
    assert_sets('.probe { float: unset }', classes: %w[probe])
    assert_sets('.probe { float: inherit }', classes: %w[probe])
    assert_sets('.probe { float: left; float: }', classes: %w[probe])
    assert_sets('.probe { float: left; float: top) }', classes: %w[probe])
    assert_sets('.probe { float: }')
    assert_sets('.probe { position: running(title-date) }', classes: %w[probe])
    assert_sets('.probe { position: unset }', classes: %w[probe])
    assert_sets('.probe { position: other() }', classes: %w[probe])
    assert_sets('.probe { display: made-up }', classes: %w[probe])
    assert_sets('.probe { display: math }', classes: %w[probe])
    assert_sets('.probe { display: ruby-text-container }', classes: %w[probe])
    assert_sets('.probe { display: inline-list-item }', classes: %w[probe])
    assert_sets('.probe { display: none; display: made-up }', classes: %w[probe])
    assert_sets('.probe { display: block; display: made-up }', classes: %w[probe])
    assert_sets('.probe { display: inline; display: bogus }', classes: %w[probe])
    assert_sets('.probe { display: none; display: }', classes: %w[probe])
    assert_sets('.probe { display: block; display: }')
    assert_sets('.probe { display: none; display: block) }', classes: %w[probe])
    assert_sets('.probe { display: inline flex }', classes: %w[probe])
    assert_sets('.probe { display: unset }', classes: %w[probe])
    assert_sets('.probe { display: flow-root }', classes: %w[probe])
    assert_sets('div.probe { all: block }', tags: %w[div], classes: %w[probe])
    assert_sets('div.probe { all: initial; all: block }', tags: %w[div], classes: %w[probe])
    assert_sets('div.probe { all: revert-layer }', tags: %w[div], classes: %w[probe])
    assert_sets('.probe { content-visibility: unset }', classes: %w[probe])
    assert_sets('.probe { visibility: unset }', classes: %w[probe])
    assert_sets('.probe { white-space: pre; white-space: }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: pre; white-space: bar) }', preserve_classes: %w[probe])
    assert_sets('.probe { white-space: }')
  end

  # ::before, ::after, and ::marker style a generated box and are skipped.
  # Any other pseudo-element on a relevant rule fails the scan. The message
  # names the rule. A list that mixes an ordinary member with one of those
  # pseudo-elements fails as a whole.
  def test_selector_list_members_are_separate
    ['.probe, p::before', 'p::before, .probe'].each do |selector|
      assert_sets("#{selector} { display: none }", classes: %w[probe])
      assert_sets("#{selector} { white-space: pre }", preserve_classes: %w[probe])
    end
    ['p.y, .x::after', '.x::after, p.y'].each do |selector|
      assert_sets("#{selector} { white-space: pre }", preserve_tags: %w[p], preserve_classes: %w[y])
    end
    assert_sets('.x::before, p.y { display: inline }', tags: %w[p], classes: %w[y])
    assert_sets('.x::before { display: inline }')
    assert_sets('p::marker { display: none }')
    assert_sets('p.status-note::before { position: absolute }')
    assert_unreadable('p::first-line { display: block }', 'p::first-line')
    assert_unreadable('details::details-content { white-space: pre }', 'details::details-content')
    assert_unreadable('.probe::first-line { white-space: pre }', '.probe::first-line')
    assert_unreadable('.probe::first-letter { float: left }', '.probe::first-letter')
    assert_unreadable('div::part(label) { display: none }', 'div::part(label)')
    assert_unreadable('div::slotted(span) { white-space: pre }', 'div::slotted(span)')
    assert_unreadable('::part(label) { display: none }', '::part(label)')
    assert_unreadable('::slotted(span) { white-space: pre }', '::slotted(span)')
    assert_unreadable('::before > p { display: none }', '::before')
    assert_unreadable('.probe, p::details-content { display: none }', '.probe, p::details-content')
    assert_unreadable('p::first-line, .probe { white-space: normal }', 'p::first-line, .probe')
  end

  def test_a_missing_comparison_stylesheet_names_the_fetch
    error = assert_raises(RuntimeError) do
      comparison_sets(refs: ['no-such-ref-207'], fetch: false)
    end
    assert_includes error.message, 'git fetch origin pages'
    assert_includes error.message, 'origin/pages'
  end

  def assert_sets(css, tags: [], classes: [], preserve_tags: [], preserve_classes: [])
    found = HtmlStylesheetScan.classify(css, source: 'fixture.css')
    assert_equal tags.sort, found[0].uniq.sort, css
    assert_equal classes.sort, found[1].uniq.sort, css
    assert_equal preserve_tags.sort, found[2].uniq.sort, css
    assert_equal preserve_classes.sort, found[3].uniq.sort, css
  end

  GIT_STATIC_LOCAL_VARS = %w[
    GIT_ALTERNATE_OBJECT_DIRECTORIES
    GIT_CONFIG
    GIT_CONFIG_PARAMETERS
    GIT_CONFIG_COUNT
    GIT_OBJECT_DIRECTORY
    GIT_DIR
    GIT_WORK_TREE
    GIT_IMPLICIT_WORK_TREE
    GIT_GRAFT_FILE
    GIT_INDEX_FILE
    GIT_NO_REPLACE_OBJECTS
    GIT_REPLACE_REF_BASE
    GIT_PREFIX
    GIT_SHALLOW_FILE
    GIT_COMMON_DIR
  ].freeze

  def clean_git_env
    base = GIT_STATIC_LOCAL_VARS.each_with_object({}) { |k, h| h[k] = nil }
    listed, _err, st = Open3.capture3(base, 'git', 'rev-parse', '--local-env-vars')
    if st.success?
      listed.each_line do |line|
        var = line.strip
        base[var] = nil if var.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)
      end
    end
    base
  end

  def comparison_sets(refs: %w[origin/pages pages], fetch: true)
    git_env = clean_git_env
    text = nil
    refs.each do |ref|
      shown, _err, status = Open3.capture3(git_env, 'git', 'show', "#{ref}:scripts/docbook-diff-style.xsl", chdir: ROOT)
      if status.success?
        text = shown
        break
      end
    end
    if text.nil?
      if fetch
        Dir.mktmpdir('cll-pages-fetch-') do |scratch|
          _init, _err, st = Open3.capture3(git_env, 'git', 'init', '--bare', '-q', scratch)
          raise 'cannot initialize temporary Git store' unless st.success?
          origin_url, _err, url_st = Open3.capture3(git_env, 'git', 'remote', 'get-url', 'origin', chdir: ROOT)
          unless url_st.success? && !origin_url.strip.empty?
            raise 'the comparison stylesheet on origin/pages is not available. Fetch it with: git fetch origin pages'
          end
          url = origin_url.strip
          url = File.expand_path(url, ROOT) if !url.start_with?('/') && url !~ %r{\A[A-Za-z][A-Za-z0-9+.-]*://} && url !~ /\A[^\/]+:/ && File.exist?(File.expand_path(url, ROOT))
          _add, _err, add_st = Open3.capture3(git_env, 'git', '-C', scratch, 'remote', 'add', 'origin', url)
          unless add_st.success?
            raise 'the comparison stylesheet on origin/pages is not available. Fetch it with: git fetch origin pages'
          end
          _fetched, _err, status = Open3.capture3(git_env, 'git', '-C', scratch, 'fetch', '--depth=1', 'origin', 'pages')
          unless status.success?
            raise 'the comparison stylesheet on origin/pages is not available. Fetch it with: git fetch origin pages'
          end
          text, _err, status = Open3.capture3(git_env, 'git', '-C', scratch, 'show', 'FETCH_HEAD:scripts/docbook-diff-style.xsl')
          unless status.success?
            raise 'the comparison stylesheet on origin/pages is not available. Fetch it with: git fetch origin pages'
          end
        end
      else
        raise 'the comparison stylesheet on origin/pages is not available. Fetch it with: git fetch origin pages'
      end
    end
    match = text.match(%r{<xsl:template name="cll.diff.styles">\s*<xsl:text>(.*?)</xsl:text>}m)
    raise 'the comparison page has no cll.diff.styles text' unless match
    HtmlStylesheetScan.classify(match[1], source: 'docbook-diff-style.xsl')
  end
end

class VisibleBlocks < Minitest::Test
  def block?(body, name, attr = '')
    HtmlFormat.visible_block?(element(page(body), name, attr))
  end

  def test_block_list_and_exclusion_set
    assert block?('<div class="chapter">x</div>', 'div', '[@class="chapter"]')
    assert block?('<h1>x</h1>', 'h1')
    assert block?('<pre>x</pre>', 'pre')
    assert block?('<table><tr><td>x</td></tr></table>', 'td')
    assert block?('<div class="chapter extra">x</div>', 'div')
    assert block?('<p>x</p>', 'p')
    assert block?('<div class="book">x</div>', 'div')
    assert block?('<div class="chapter book">x</div>', 'div')
    refute block?('<h3>x</h3>', 'h3')
    refute block?('<hr />', 'hr')
    refute block?('<head><title>T</title></head>', 'head')
    refute block?('<br />', 'br')
    refute block?('<span class="tutci">x</span>', 'span')
    refute block?('<div hidden="hidden">x</div>', 'div')
    refute block?('<p hidden="">x</p>', 'p')
    assert block?('<h2 style="clear: both">x</h2>', 'h2')
    assert block?('<ul style="list-style-type: disc; ">x</ul>', 'ul')
    assert block?('<h2 style="clear: both; list-style-type: disc">x</h2>', 'h2')
    refute block?('<div style="display:none">x</div>', 'div')
    refute block?('<div style="display: inline">x</div>', 'div')
    refute block?('<div style="float:left">x</div>', 'div')
    refute block?('<div style="position:absolute">x</div>', 'div')
    refute block?('<div style="all: initial">x</div>', 'div')
    refute block?('<div style="white-space: pre">x</div>', 'div')
    refute block?('<div style="white-space: nowrap">x</div>', 'div')
    refute block?('<div style="clear: left">x</div>', 'div')
    pre_style = element(page('<div style="white-space: pre-wrap">x</div>'), 'div')
    refute HtmlFormat.visible_block?(pre_style)
    assert HtmlFormat.verbatim?(pre_style)
    nowrap = element(page('<div style="white-space: nowrap">x</div>'), 'div')
    refute HtmlFormat.verbatim?(nowrap)
    collapse = element(page('<div style="white-space-collapse: collapse">x</div>'), 'div')
    refute HtmlFormat.verbatim?(collapse)
    cleared = element(page('<div style="white-space: pre; white-space: nowrap">x</div>'), 'div')
    refute HtmlFormat.verbatim?(cleared)
    kept = element(page('<div style="white-space-collapse: preserve; white-space-collapse: normal">x</div>'), 'div')
    assert HtmlFormat.verbatim?(kept)
    kept_wrap = element(page('<div style="white-space-collapse: preserve; white-space-collapse: nowrap">x</div>'), 'div')
    assert HtmlFormat.verbatim?(kept_wrap)
    # normal is well-formed and not safe, so it wins and still preserves.
    # made-up wins the same way. collapse is safe and clears. An empty
    # value is malformed and does not replace pre.
    made_up = element(page('<div style="white-space: normal; white-space: made-up">x</div>'), 'div')
    assert HtmlFormat.verbatim?(made_up)
    shorthand = element(page('<div style="white-space: preserve">x</div>'), 'div')
    assert HtmlFormat.verbatim?(shorthand)
    breaks = element(page('<div style="white-space: preserve-breaks">x</div>'), 'div')
    assert HtmlFormat.verbatim?(breaks)
    spaces = element(page('<div style="white-space: preserve-spaces">x</div>'), 'div')
    assert HtmlFormat.verbatim?(spaces)
    initial_ws = element(page('<div style="white-space: initial">x</div>'), 'div')
    assert HtmlFormat.verbatim?(initial_ws)
    cleared_longhand = element(page('<div style="white-space-collapse: preserve; white-space-collapse: collapse">x</div>'), 'div')
    refute HtmlFormat.verbatim?(cleared_longhand)
    dropped = element(page('<div style="white-space: pre; white-space: ">x</div>'), 'div')
    assert HtmlFormat.verbatim?(dropped)
    only_bad = element(page('<div style="white-space: )">x</div>'), 'div')
    refute HtmlFormat.verbatim?(only_bad)
    math = element(page('<div style="display: math">x</div>'), 'div')
    refute HtmlFormat.visible_block?(math)
    refute HtmlFormat.verbatim?(math)
    clear = element(page('<h2 style="clear: both">x</h2>'), 'h2')
    refute HtmlFormat.verbatim?(clear)
    refute block?('<div><colgroup></colgroup></div>', 'colgroup')
    refute block?('<div><col /></div>', 'col')
    refute block?('<div><thead></thead></div>', 'thead')
    refute block?('<div><tbody></tbody></div>', 'tbody')
    refute block?('<div><tfoot></tfoot></div>', 'tfoot')
    refute block?('<div><tr></tr></div>', 'tr')
    refute block?('<div><td></td></div>', 'td')
    refute block?('<div><th></th></div>', 'th')
    refute block?('<div><caption></caption></div>', 'caption')
    refute block?('<table><td>x</td></table>', 'td')
    assert block?('<table><caption>c</caption></table>', 'caption')
    assert block?('<table><colgroup><col /></colgroup></table>', 'colgroup')
    assert block?('<table><colgroup><col /></colgroup></table>', 'col')
    assert block?('<table><col /></table>', 'col')
    assert block?('<table><thead><tr><th>h</th></tr></thead></table>', 'thead')
    assert block?('<table><tbody><tr><td>a</td></tr></tbody></table>', 'tbody')
    assert block?('<table><tfoot><tr><td>a</td></tr></tfoot></table>', 'tfoot')
    assert block?('<table><tr><td>a</td></tr></table>', 'tr')
    assert block?('<table><thead><tr><th>h</th></tr></thead></table>', 'tr')
    assert block?('<table><tr><td>a</td><th>b</th></tr></table>', 'td')
    assert block?('<table><tr><td>a</td><th>b</th></tr></table>', 'th')
    refute block?('<div><tbody><tr><td>A</td></tr></tbody></div>', 'tr')
    refute block?('<div><tbody><tr><td>A</td></tr></tbody></div>', 'td')
    refute block?('<div><thead><tr><td>A</td></tr></thead></div>', 'td')
    nested = element(page('<div><tbody><tr><td><p>a</p></td></tr></tbody></div>'), 'tbody')
    assert HtmlFormat.verbatim?(nested)
    inner = element(page('<table><tbody><tr><td><table><tr><td>A</td></tr></table></td></tr></tbody></table>'), 'td', "[text()='A']")
    assert HtmlFormat.visible_block?(inner)
    refute HtmlFormat.verbatim?(inner)
    foreign = parse(page('<div xmlns="">x</div>')).at_xpath('//*[local-name()="div" and namespace-uri()=""]')
    refute HtmlFormat.visible_block?(foreign)
    spaced = element(page('<div xml:space="preserve" class="chapter">x</div>'), 'div')
    assert HtmlFormat.visible_block?(spaced)
    assert HtmlFormat.verbatim?(spaced)
  end

  def test_free_gaps
    doc = parse(page('<div class="chapter"><div class="section">a</div><p>b</p><div class="section">c</div></div>'))
    chapter = doc.at_xpath('//*[@class="chapter"]')
    sigs, = HtmlFormat.split_children(chapter)
    assert HtmlFormat.free_gap?(chapter, nil, sigs[0])
    assert HtmlFormat.free_gap?(chapter, sigs[0], sigs[1])
    assert HtmlFormat.free_gap?(chapter, sigs[1], sigs[2])
    assert HtmlFormat.free_gap?(chapter, sigs[2], nil)

    both = parse(page('<div class="chapter"><div class="section">a</div><div class="section">b</div></div>'))
    parent = both.at_xpath('//*[@class="chapter"]')
    children, = HtmlFormat.split_children(parent)
    assert HtmlFormat.free_gap?(parent, children[0], children[1])
    assert HtmlFormat.free_gap?(parent, children[1], nil)

    pre = parse(page('<pre><div class="section">a</div></pre>')).at_xpath('//*[local-name()="pre"]')
    inner, = HtmlFormat.split_children(pre)
    refute HtmlFormat.free_gap?(pre, nil, inner[0])

    head = parse(page('<p>a</p>')).at_xpath('//*[local-name()="head"]')
    heads, = HtmlFormat.split_children(head)
    assert HtmlFormat.free_gap?(head, nil, heads[0])
    assert HtmlFormat.free_gap?(head, heads[0], heads[1])
    assert HtmlFormat.free_gap?(head, heads[-1], nil)
    refute HtmlFormat.free_gap?(head, nil, nil)

    html = parse(page('<p>a</p>')).at_xpath('//*[local-name()="html"]')
    html_kids, = HtmlFormat.split_children(html)
    assert HtmlFormat.free_gap?(html, nil, html_kids[0])
    refute HtmlFormat.free_gap?(html, html_kids[0], html_kids[1])
    assert HtmlFormat.free_gap?(html, html_kids[1], nil)

    ruled = parse(page('<div class="chapter"><div class="section">a</div><hr /><div class="section">b</div></div>'))
    ruled_parent = ruled.at_xpath('//*[@class="chapter"]')
    ruled_sigs, = HtmlFormat.split_children(ruled_parent)
    refute HtmlFormat.free_gap?(ruled_parent, ruled_sigs[0], ruled_sigs[1])
    refute HtmlFormat.free_gap?(ruled_parent, ruled_sigs[1], ruled_sigs[2])

    noted = parse(page('<div class="chapter"><div class="section">a</div><!-- n --><div class="section">b</div></div>'))
    noted_parent = noted.at_xpath('//*[@class="chapter"]')
    noted_sigs, = HtmlFormat.split_children(noted_parent)
    refute HtmlFormat.free_gap?(noted_parent, noted_sigs[0], noted_sigs[1])

    [chapter, parent, pre, head, html, ruled_parent, noted_parent].each do |node|
      assert_flags_match(node)
    end
  end

  def test_a_marked_head_keeps_its_gaps
    %w[class="tutci" id="x" style="display:inline" hidden="hidden"].each do |attr|
      marked = parse(%(<html xmlns="http://www.w3.org/1999/xhtml"><head #{attr}><style>/*A*/</style><style>/*B*/</style></head><body><p>a</p></body></html>))
      head = marked.at_xpath('//*[local-name()="head"]')
      sigs, = HtmlFormat.split_children(head)
      refute HtmlFormat.free_gap?(head, nil, sigs[0]), attr
      refute HtmlFormat.free_gap?(head, sigs[0], sigs[1]), attr
      refute HtmlFormat.free_gap?(head, sigs[1], nil), attr
      html = marked.at_xpath('//*[local-name()="html"]')
      refute HtmlFormat.free_gap?(html, nil, head), attr
      assert_flags_match(head)
      assert_flags_match(html)
    end
    styled = parse(page('<p>a</p>', head: '<style class="tutci">/*A*/</style><style class="tutci">/*B*/</style>'))
    head = styled.at_xpath('//*[local-name()="head"]')
    sigs, = HtmlFormat.split_children(head)
    refute HtmlFormat.free_gap?(head, sigs[0], sigs[1])
    broken = parse(page('<p>a</p>', head: '<title>T</title><br /><meta name="g" content="x" />'))
    head = broken.at_xpath('//*[local-name()="head"]')
    sigs, = HtmlFormat.split_children(head)
    refute HtmlFormat.free_gap?(head, sigs[0], sigs[1])
    refute HtmlFormat.free_gap?(head, sigs[1], sigs[2])
    assert_flags_match(head)

    # A script or meta with no namespace is still head metadata. The
    # generated pages write those elements that way. A title in another
    # namespace, and non-whitespace text, are not.
    scripted = parse(page('<p>a</p>', head: %(#{META}<script xmlns="" type="text/javascript">a</script>)))
    script_head = scripted.at_xpath('//*[local-name()="head"]')
    script_html = scripted.at_xpath('//*[local-name()="html"]')
    assert HtmlFormat.free_gap?(script_html, nil, script_head)
    foreign = parse(%(<html xmlns="http://www.w3.org/1999/xhtml"><head>#{META}<title xmlns="urn:probe">A</title></head><body><p>a</p></body></html>))
    foreign_head = foreign.at_xpath('//*[local-name()="head"]')
    foreign_html = foreign.at_xpath('//*[local-name()="html"]')
    refute HtmlFormat.free_gap?(foreign_html, nil, foreign_head)
    text = parse(page('<p>a</p>', head: %(#{META}<title>T</title>A<meta name="x" content="x" />B)))
    text_head = text.at_xpath('//*[local-name()="head"]')
    refute HtmlFormat.free_gap?(text.at_xpath('//*[local-name()="html"]'), nil, text_head)
    prefixed = parse(page('<p>a</p>', head: %(#{META}<x:title xmlns:x="urn:probe">A</x:title>)))
    prefixed_head = prefixed.at_xpath('//*[local-name()="head"]')
    refute HtmlFormat.free_gap?(prefixed.at_xpath('//*[local-name()="html"]'), nil, prefixed_head)
  end

  # A span is not head metadata. HTML parsing moves it into the body, so
  # neither a gap inside that head nor the gap before head is free.
  def test_a_non_metadata_head_child_keeps_every_head_gap
    marked = parse(page('<p>Body</p>', head: %(#{META}<title>T</title><link rel="stylesheet" href="final.css" /><span>A</span><span>B</span>)))
    head = marked.at_xpath('//*[local-name()="head"]')
    sigs, = HtmlFormat.split_children(head)
    (sigs.length + 1).times do |index|
      left = index.zero? ? nil : sigs[index - 1]
      right = index == sigs.length ? nil : sigs[index]
      refute HtmlFormat.free_gap?(head, left, right)
    end
    html = marked.at_xpath('//*[local-name()="html"]')
    refute HtmlFormat.free_gap?(html, nil, head)
    assert_flags_match(head)
    assert_flags_match(html)
  end

  def assert_flags_match(parent)
    sigs, = HtmlFormat.split_children(parent)
    flags = HtmlFormat.free_gap_flags(parent, sigs)
    assert_equal sigs.length + 1, flags.length
    (sigs.length + 1).times do |index|
      left = index.zero? ? nil : sigs[index - 1]
      right = index == sigs.length ? nil : sigs[index]
      assert_equal HtmlFormat.free_gap?(parent, left, right), flags[index]
    end
  end

  def test_a_foreign_subtree_and_xml_space_are_verbatim
    math = element(page('<math xmlns="http://www.w3.org/1998/Math/MathML"><mi>x</mi></math>'), 'math')
    assert HtmlFormat.verbatim?(math)
    script = parse(page('<p>a</p>', head: %(#{META}<script xmlns="" type="text/javascript">a</script>))).at_xpath('//*[local-name()="script"]')
    assert HtmlFormat.verbatim?(script)
    refute HtmlFormat.verbatim?(element(page('<div class="chapter">a</div>'), 'div'))
  end
end

class FormatterOutput < Minitest::Test
  def test_blocks_are_indented_and_a_paragraph_is_not_wrapped
    pretty = format_text(page('<div class="chapter"> <div class="section">x</div><div class="section">y</div></div>'))
    assert_includes pretty, "<div class=\"section\">x</div>\n      <div class=\"section\">y</div>\n    </div>"
    paras = format_text(page('<div class="chapter"><p>One</p><p>Two</p></div>'))
    assert_includes paras, "<p>One</p>\n      <p>Two</p>"
    # Existing whitespace must be replaced, not merged and then deleted.
    messy = page("<div class=\"chapter\">\n <div class=\"section\">x</div>\n  <div class=\"section\">y</div>\n </div>")
    once = format_text(messy)
    assert_includes once, "<div class=\"chapter\">\n      <div class=\"section\">x</div>\n      <div class=\"section\">y</div>\n    </div>"
    assert_equal once, format_text(once)
    long = 'word ' * 80
    text = format_text(page("<p>#{long}</p>"))
    assert_includes text, "<p>#{long}</p>"
    refute_match(%r{<p>[^<]*\n}, text)
  end

  def test_table_cells_start_lines_and_keep_their_text
    pretty = format_text(page('<div><table><tr><td>mi</td><td>klama</td></tr></table></div>'))
    assert_includes pretty, "<td>mi</td>\n          <td>klama</td>"
    refute_includes pretty, "<td>\n"
    assert_equal pretty, format_text(pretty)
  end

  def test_inline_text_and_verbatim_text_stay_byte_for_byte
    inline = format_text(page('<p id="quotes"><a class="indexterm" id="index"/>the <span><em>error-correction quotes</em></span> <span>lo\'ai</span>, sa\'ai, and le\'ai</p><table><tr><td id="connective"><span>ga</span> <span>nai</span> - <span>gi</span></td></tr></table>'))
    assert_includes inline, '</span> <span>lo\'ai</span>, sa\'ai'
    assert_includes inline, '<span>ga</span> <span>nai</span> - <span>gi</span>'
    kept = format_text(page("<pre>  a\n b</pre>"))
    assert_includes kept, "<pre>  a\n b</pre>"
    js = "\n    keep this line\n    "
    head = %(#{META}<script xmlns="" type="text/javascript">#{js}</script>)
    scripted = format_text(page('<p>a</p>', head: head))
    assert_includes scripted, "<script xmlns=\"\" type=\"text/javascript\">#{js}</script>"
    foreign = format_text(page('<div xmlns="">  <span>a</span> </div>'))
    assert_includes foreign, '<div xmlns="">  <span>a</span> </div>'
    spaced = format_text(page('<div xml:space="preserve">a  b</div>'))
    assert_includes spaced, '<div xml:space="preserve">a  b</div>'
    odd = format_text(page("<p>\n\t </p>"))
    assert_includes odd, "<p>\n\t </p>"
    marked = "a\u00A0b\u200Bc"
    assert_includes format_text(page("<p>#{marked}</p>")), marked
  end

  def test_excluded_parents_keep_their_whitespace
    book = page("<div class=\"book\">\t<div class=\"chapter\">x</div></div>")
    assert_includes format_text(book), "<div class=\"book\">\n      <div class=\"chapter\">x</div>\n    </div>"
    hidden = page("<div class=\"display-none\">\t<div class=\"chapter\">x</div></div>")
    assert_includes format_text(hidden), "<div class=\"display-none\">\t<div class=\"chapter\">x</div>"
    heading = page("<h3>\t<span>x</span></h3>")
    assert_includes format_text(heading), "<h3>\t<span>x</span></h3>"
  end

  def test_head_children_each_start_a_line
    head = %(#{META}<title>Chapter</title><link rel="stylesheet" href="final.css" type="text/css" />)
    pretty = format_text(page('<p>Hi</p>', head: head))
    assert_match(%r{<html xmlns="http://www.w3.org/1999/xhtml">\n  <head>\n}, pretty)
    refute_match(%r{<html[^>]*><head>}, pretty)
    assert_includes pretty, "</head><body>"
    assert_includes pretty, "<head>\n    <meta http-equiv=\"Content-Type\" content=\"text/html; charset=utf-8\" />\n"
    assert_includes pretty, "\n    <title>Chapter</title>\n    <link rel=\"stylesheet\" href=\"final.css\" type=\"text/css\" />\n  </head>"
  end

  def test_a_missing_content_type_meta_is_stable
    bare = page('<div class="chapter"><div class="section">x</div></div>', head: '<title>T</title>')
    once = format_text(bare)
    assert_equal 1, once.scan('Content-Type').length
    meta = parse(once).at_xpath('/h:html/h:head/h:meta', 'h' => 'http://www.w3.org/1999/xhtml')
    refute_nil meta
    assert_equal 'http://www.w3.org/1999/xhtml', meta.namespace.href
    assert_equal 'Content-Type', meta['http-equiv']
    assert_equal 'text/html; charset=utf-8', meta['content']
    assert_equal once, format_text(once)
    already = page('<p>a</p>')
    again = format_text(already)
    kept = parse(again).at_xpath('/h:html/h:head/h:meta', 'h' => 'http://www.w3.org/1999/xhtml')
    assert_equal 'text/html; charset=utf-8', kept['content']
    assert_equal 1, again.scan('Content-Type').length
  end

  def test_the_prolog_and_empty_elements_survive_a_second_format
    source = page('<p>a<br />b</p>')
    once = format_text(source)
    assert once.start_with?("<!DOCTYPE html>\n")
    refute_includes once, '<?xml'
    assert_equal once, format_text(once)
    assert_includes rendered_chars(once), 'ab'
  end

  def test_a_comment_between_blocks_keeps_the_bytes_around_it
    source = page("<div class=\"chapter\"><div class=\"section\">a</div> \n<!-- n --><div class=\"section\">b</div></div>")
    assert_includes format_text(source), "</div> \n<!-- n --><div"
  end
end

class GuardMutations < Minitest::Test
  def refute_guard(before, after, needle)
    error = assert_raises(HtmlWhitespaceGuard::Unsafe) do
      HtmlWhitespaceGuard.compare!(before, after, name: 'chapter-tour.html')
    end
    assert_includes error.message, 'chapter-tour.html'
    assert_includes error.message, needle
  end

  def test_free_whitespace_may_change_and_other_whitespace_may_not
    pretty = format_text(page('<div class="chapter"><div class="section">x</div></div>'))
    moved = pretty.sub(/\n +<div class="section">/, "\n<div class=\"section\">")
    refute_equal pretty, moved
    HtmlWhitespaceGuard.compare!(pretty, moved, name: 'chapter-tour.html')
    error = assert_raises(HtmlWhitespaceGuard::Unsafe) do
      HtmlWhitespaceGuard.compare!(pretty, moved, name: 'chapter-tour.html', strict: true)
    end
    assert_includes error.message, 'whitespace'

    # A space in the same text node as a letter is text, not a free gap.
    hugged = format_text(page('<p>a <em>b</em></p>'))
    refute_guard(hugged, hugged.sub('a <em>', 'a<em>'), 'text differs')
    inline = format_text(page('<p><em>a</em> <em>b</em></p>'))
    refute_guard(inline, inline.sub('</em> <em>', '</em><em>'), 'whitespace')
    refute_guard(inline, inline.sub('</em> <em>', "</em>\n<em>"), 'whitespace')
    pre = format_text(page('<pre><span>a</span> <span>b</span></pre>'))
    refute_guard(pre, pre.sub('</span> <span>', '</span><span>'), 'whitespace')
  end

  def test_two_whitespace_nodes_differ_from_one_outside_a_free_gap
    left = parse(page('<p> <em>a</em></p>'))
    right = parse(page('<p> <em>a</em></p>'))
    em = left.at_xpath('//*[local-name()="em"]')
    em.previous.add_previous_sibling(Nokogiri::XML::Text.new(' ', left))
    error = assert_raises(HtmlWhitespaceGuard::Unsafe) do
      HtmlWhitespaceGuard.compare_children(left, right, 'chapter-tour.html', false)
    end
    assert_includes error.message, 'chapter-tour.html'
  end

  def test_non_whitespace_changes_are_rejected
    pretty = format_text(page('<p id="i" class="plain">a <em>b</em></p>'))
    refute_guard(pretty, pretty.sub('>a <', '>z <'), 'text differs')
    refute_guard(pretty, pretty.sub('<em>', '<strong>').sub('</em>', '</strong>'), 'became')
    moved_ns = page('<p>a</p>').sub('http://www.w3.org/1999/xhtml', 'urn:other')
    refute_guard(page('<p>a</p>'), moved_ns, 'namespace http://www.w3.org/1999/xhtml became urn:other')
    refute_guard(page('<math xmlns="http://www.w3.org/1998/Math/MathML"><mi>x</mi></math>'),
                 page('<math xmlns="urn:math"><mi>x</mi></math>'),
                 'namespace http://www.w3.org/1998/Math/MathML became urn:math')
    refute_guard(pretty, pretty.sub('id="i" class="plain"', 'class="plain" id="i"'), 'attributes')
    refute_guard(pretty, pretty.sub('class="plain"', 'class="other"'), 'attributes')
    refute_guard(page('<div xmlns:z="urn:z">t</div>'), page('<div xmlns:z="urn:other">t</div>'), 'namespace')
    left = '<div xmlns:a="urn:a" xmlns:b="urn:b">t</div>'
    right = '<div xmlns:b="urn:b" xmlns:a="urn:a">t</div>'
    refute_guard(page(left), page(right), 'namespace')
    refute_guard(page('<!-- note -->'), page('<!-- notes -->'), 'comment')
    refute_guard(page('<?mark yes?><p>a</p>'), page('<?mark no?><p>a</p>'), 'processing instruction')
  end

  def test_prolog_changes_are_rejected
    source = page('<p>a</p>')
    declared = %(<?xml version="1.0" encoding="UTF-8"?>\n#{source})
    refute_guard(source, declared, 'XML declaration')
    refute_guard(source, source.sub('<!DOCTYPE html>', '<!DOCTYPE html SYSTEM "other.dtd">'), 'DOCTYPE')
    subset = source.sub('<!DOCTYPE html>', '<!DOCTYPE html [<!ELEMENT html ANY>]>')
    refute_guard(source, subset, 'DOCTYPE')
    refute_guard("\uFEFF#{source}", source, 'XML declaration')
    refute_guard(source, source.sub('<p>a</p>', '<a id="x"/>'), 'self-closed non-void element a')
    refute_guard(source, source.sub('<p>a</p>', '<br></br>'), 'void element br has an end tag')
  end

  def test_a_tag_that_ends_on_the_last_byte_is_closed
    source = page('<p>a</p>').delete_suffix("\n")
    assert source.end_with?('</html>')
    HtmlWhitespaceGuard.compare!(source, source, name: 'eof.html')
    refute_guard(source.sub('</html>', '</htm'), source.sub('</html>', '</htm'), 'unclosed tag')
    refute_guard(source.sub('<p>a</p>', '<p title="a>'), source.sub('<p>a</p>', '<p title="a>'), 'unclosed tag')
  end

  def test_a_multibyte_page_is_scanned_in_linear_time
    piece = '<p>coi rò <a id="x"></a><span></span><br /></p>'
    source = page(piece * 8000)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    HtmlWhitespaceGuard.check_contract!(source, 'long.html', 'original')
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    assert_operator elapsed, :<, 3.0
    broken = source.sub('<a id="x"></a>', '<a id="x"/>')
    error = assert_raises(HtmlWhitespaceGuard::Unsafe) do
      HtmlWhitespaceGuard.check_contract!(broken, 'long.html', 'formatted')
    end
    assert_includes error.message, 'self-closed non-void element a'
    svg = source.sub('<br />', '<svg xmlns="http://www.w3.org/2000/svg"><br></br></svg>')
    HtmlWhitespaceGuard.check_contract!(svg, 'long.html', 'original')
  end

  def test_named_entities_and_parse_errors_name_the_page
    HtmlWhitespaceGuard.compare!(page('&amp;&lt;&gt;&quot;&apos;&#65;'), page('&amp;&lt;&gt;&quot;&apos;&#65;'), name: 'chapter-tour.html')
    refute_guard(page('&nbsp;'), page('&nbsp;'), '&nbsp;')
    refute_guard(page('&z;'), page('&z;'), '&z;')
    broken = page('<p>a</p>').sub('<p>a</p>', '<p>a</p')
    error = assert_raises(HtmlWhitespaceGuard::Unsafe) do
      HtmlWhitespaceGuard.compare!(broken, page('<p>a</p>'), name: 'chapter-tour.html')
    end
    assert_includes error.message, 'chapter-tour.html'
    assert_includes error.message, 'original side'
    error = assert_raises(HtmlWhitespaceGuard::Unsafe) do
      HtmlWhitespaceGuard.compare!(page('<p>a</p>'), broken, name: 'chapter-tour.html')
    end
    assert_includes error.message, 'formatted side'
  end
end

class CleanupIntegration < Minitest::Test
  def test_none_mode_changes_no_gap_and_an_unknown_mode_fails
    source = page('<p id="quotes"><a class="indexterm" id="index"></a>the <span>lo\'ai</span> <span>sa\'ai</span></p>')
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'sample.html')
      File.write(file, source)
      env = ENV.to_h.merge('CLL_HTML_FORMAT' => 'none')
      stdout, stderr, status = Open3.capture3(env, 'ruby', File.join(ROOT, 'scripts/xhtml_postprocess_cleanup_file.rb'), file, chdir: ROOT)
      assert status.success?, stderr
      HtmlWhitespaceGuard.compare!(source, stdout, name: file, strict: true)
      env['CLL_HTML_FORMAT'] = 'fancy'
      _stdout, stderr, status = Open3.capture3(env, 'ruby', File.join(ROOT, 'scripts/xhtml_postprocess_cleanup_file.rb'), file, chdir: ROOT)
      refute status.success?
      assert_includes stderr, 'CLL_HTML_FORMAT'
    end
  end

  def test_cleanup_keeps_the_page_when_the_guard_fails
    Dir.mktmpdir do |dir|
      scripts = File.join(dir, 'scripts')
      Dir.mkdir(scripts)
      %w[xhtml_postprocess_cleanup.sh xhtml_postprocess_cleanup_file.rb html_table_spans.rb html_format.rb html_stylesheet_scan.rb html_whitespace_guard.rb inline_math.rb util.rb].each do |name|
        FileUtils.cp(File.join(ROOT, 'scripts', name), File.join(scripts, name))
      end
      cleanup = File.join(scripts, 'xhtml_postprocess_cleanup_file.rb')
      source = File.read(cleanup)
      patched = source.sub("HtmlFormat.format!($document)\n") do
        <<~'RUBY'
          HtmlFormat.format!($document)
            em = $document.at_xpath('//*[local-name()="em"]')
            gap = em&.next_sibling
            gap.unlink if gap&.text? && !gap.content.empty? && gap.content.match?(/\A[ \t\n\r\f]+\z/)
        RUBY
      end
      refute_equal source, patched
      File.write(cleanup, patched)
      pages = File.join(dir, 'pages')
      Dir.mkdir(pages)
      FileUtils.cp_r(File.join(ROOT, 'dtd'), File.join(pages, 'dtd'))
      path = File.join(pages, 'chapter-tour.html')
      File.write(path, page('<p><em>a</em> <em>b</em></p>'))
      original = File.binread(path)
      _out, err, status = Open3.capture3('bash', File.join(scripts, 'xhtml_postprocess_cleanup.sh'), pages)
      refute status.success?, err
      assert_equal original, File.binread(path)
      assert_includes err, 'chapter-tour.html'
      refute_match(/chapter-tour\.html\./, err)
    end
  end

  def test_epub_pages_follow_the_contract
    js = "\nkeep this line\n"
    head = %(#{META}<title>Chapter</title><link rel="stylesheet" href="final.css" type="text/css" /><script xmlns="" type="text/javascript">#{js}</script>)
    body = '<p>Reader</p><dl class="toc"><dt id="valsi-bridi">Word</dt><dd></dd></dl><table style="border: 1; " class="simplelist"><tr><td>a</td></tr></table>'
    source = page(body, head: head)
    file = Tempfile.new(['epub-page', '.html'])
    file.write(source)
    file.close
    _out, err, status = Open3.capture3('ruby', File.join(ROOT, 'scripts/epub_pages.rb'), file.path)
    assert status.success?, err
    edited = File.read(file.path)
    assert edited.start_with?("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE html>\n")
    assert_includes edited, '<title>Chapter</title>'
    assert_includes edited, 'href="final.css"'
    assert_includes edited, 'xmlns:epub="http://www.idpf.org/2007/ops"'
    assert_includes edited, '<body class="epub">'
    assert_includes edited, '<ul class="dl toc">'
    assert_includes edited, '<li id="valsi-bridi" class="dt">Word</li>'
    assert_includes edited, '<li class="dd"></li>'
    refute_includes edited, 'http-equiv'
    refute_includes edited, '<script'
    refute_includes edited, 'keep this line'
    refute_includes edited, '<dl'
    refute_includes edited, '<dt'
    refute_includes edited, '<dd'
    refute_includes edited, 'border: 1'
    assert_includes edited, 'class="simplelist"'
  ensure
    file&.unlink
  end

  def test_epub_border_cleanup_matches_only_the_unitless_declaration
    body = '<table style="border: 1; "></table>' \
           '<table style="border: 1px solid"></table>' \
           '<table style="border: 1 solid red"></table>' \
           '<table style="color: red; border: 1; width: 2px"></table>'
    file = Tempfile.new(['epub-border', '.html'])
    file.write(page(body))
    file.close
    _out, err, status = Open3.capture3('ruby', File.join(ROOT, 'scripts/epub_pages.rb'), file.path)
    assert status.success?, err
    edited = File.read(file.path)
    refute_includes edited, 'border: 1;'
    assert_includes edited, 'border: 1px solid'
    assert_includes edited, 'border: 1 solid red'
    assert_includes edited, 'color: red;'
    assert_includes edited, 'width: 2px'
  ensure
    file&.unlink
  end

  def test_empty_elements_and_a_pre_survive_cleanup
    body = "<p>coi rò <a id=\"x\"></a><span></span><br /></p><script></script><pre>\nline</pre>"
    ok, err, cleaned = run_cleanup(page(body))
    assert ok, err
    assert_includes cleaned, 'coi rò'
    assert_includes cleaned, '<a id="x"></a>'
    assert_includes cleaned, '<span></span>'
    assert_includes cleaned, '<script></script>'
    assert_includes cleaned, "<pre>\nline</pre>"
    assert_includes cleaned, '<br />'
    assert_includes cleaned, '<!DOCTYPE html>'
    refute_includes cleaned, '<?xml'
    refute_includes cleaned, '<a id="x"/>'
    refute_includes cleaned, '<span/>'
    refute_includes cleaned, '<script/>'
    refute_includes cleaned, '<br></br>'
    refute_includes cleaned, '<br/>'
  end
end

class ReviewerCases < Minitest::Test
  def assert_cleanup(source, snippet, **options)
    once = format_text(source)
    assert_includes once, snippet
    assert_equal once, format_text(once)
    ok, err, cleaned = run_cleanup(source, **options)
    assert ok, err
    assert_includes cleaned, snippet
    assert_equal cleaned, format_text(cleaned)
  end

  def assert_patched(source, snippet, **options)
    ok, err, cleaned = run_cleanup(source, **options)
    assert ok, err
    assert_includes cleaned, snippet
  end

  def test_hidden_and_inline_style_do_not_open_a_gap
    hidden = '<div><span>A</span><div hidden="hidden"></div><div hidden="hidden"></div><span>B</span></div>'
    assert_cleanup(page(hidden), hidden)
    none = '<div><span>A</span><div style="display:none"></div><div style="display:none"></div><span>B</span></div>'
    assert_cleanup(page(none), none)
    inline = '<div><div style="display:inline">a</div><div style="display:inline">b</div></div>'
    assert_cleanup(page(inline), inline)
    floated = '<div><span>A</span><div style="float:left">F</div><div style="float:left">G</div><span>B</span></div>'
    assert_cleanup(page(floated), floated)
    pinned = '<div><span>A</span><div style="position:absolute">F</div><div style="position:absolute">G</div><span>B</span></div>'
    assert_cleanup(page(pinned), pinned)
    reset = '<div><span>A</span><div style="all: initial">F</div><div style="all: unset">G</div><span>B</span></div>'
    assert_cleanup(page(reset), reset)
  end

  def test_preserving_white_space_freezes_the_subtree
    direct = '<div style="white-space: pre-wrap"><p>a</p><p>b</p></div>'
    assert_cleanup(page(direct), direct)
    nested = '<div style="white-space: pre"><div><p>a</p><p>b</p></div></div>'
    assert_cleanup(page(nested), nested)
    %w[pre pre-line break-spaces].each do |value|
      body = %(<div style="white-space: #{value}"><p>a</p><p>b</p></div>)
      assert_cleanup(page(body), body)
    end
    inherited = '<div class="ws"><div><p>a</p><p>b</p></div></div>'
    assert_patched(page(inherited), inherited, freeze_classes: ['ws'])
    # preserve, preserve-breaks, and preserve-spaces are not safe. The
    # scanner records the same freeze set for each. Inline styles use that
    # table directly; a stylesheet subject uses the freeze constant.
    %w[preserve preserve-breaks preserve-spaces].each do |value|
      nested = %(<div style="white-space: #{value}"><div><div>A</div><div>B</div></div></div>)
      assert_cleanup(page(nested), nested)
    end
    styled = '<div class="probe"><div><p>a</p><p>b</p></div></div>'
    assert_patched(page(styled), styled, freeze_classes: ['probe'])
  end

  def test_a_stylesheet_subject_is_not_a_gap_block
    body = '<div><span>A</span><div class="probe">F</div><div class="probe">G</div><span>B</span></div>'
    assert_patched(page(body), body, exclusion_classes: ['probe'])
  end

  def test_a_revealed_head_keeps_its_bytes
    source = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      #{DOCTYPE}
      <html xmlns="http://www.w3.org/1999/xhtml"><head class="tutci"><meta http-equiv="Content-Type" content="text/html; charset=UTF-8" /><title>T</title><style type="text/css" class="tutci">/*A*/</style><style type="text/css" class="tutci">/*B*/</style></head><body><p>Body</p></body></html>
    XML
    once = format_text(source)
    assert_includes once, '<html xmlns="http://www.w3.org/1999/xhtml"><head class="tutci">'
    assert_includes once, '<style type="text/css" class="tutci">/*A*/</style><style type="text/css" class="tutci">/*B*/</style>'
    assert_equal once, format_text(once)
    ok, err, cleaned = run_cleanup(source)
    assert ok, err
    assert_includes cleaned, '<html xmlns="http://www.w3.org/1999/xhtml"><head class="tutci">'
    assert_includes cleaned, '/*A*/</style><style type="text/css" class="tutci">/*B*/'
  end

  def test_misplaced_table_parts_stay_joined_and_a_real_table_indents
    %w[colgroup col thead tbody tfoot tr td th caption].each do |tag|
      empty = tag == 'col' ? '<col />' : "<#{tag}></#{tag}>"
      body = "<div><span>A</span>#{empty}#{empty}<span>B</span></div>"
      assert_cleanup(page(body), body)
    end
    table = '<div><table><caption>c</caption><colgroup><col /><col /></colgroup><thead><tr><th>h</th></tr></thead><tbody><tr><td><p>a</p><p>b</p></td><td>d</td></tr></tbody><tfoot><tr><td>f</td></tr></tfoot></table></div>'
    pretty = format_text(page(table))
    assert_includes pretty, "<caption>c</caption>\n        <colgroup>"
    assert_includes pretty, "<col />\n          <col />"
    assert_includes pretty, "<th>h</th>"
    assert_match(%r{<p>a</p>\n +<p>b</p>}, pretty)
    assert_equal pretty, format_text(pretty)
    ok, err, cleaned = run_cleanup(page(table))
    assert ok, err
    assert_match(%r{<p>a</p>\n +<p>b</p>}, cleaned)
  end

  # The cleanup shell reads the freeze and exclusion constants, not the
  # style element. The scanner tests record which constant a rule would
  # set. These runs check that constant through the real shell.
  def test_a_generated_pseudo_element_does_not_hide_another_selector
    hidden = '<div><span>A</span><div class="probe"></div><div class="probe"></div><span>B</span></div>'
    assert_patched(page(hidden), hidden, exclusion_classes: ['probe'])
    frozen = '<div class="probe"><div>A</div><div>B</div></div>'
    assert_patched(page(frozen), frozen, freeze_classes: ['probe'])
    py = '<p class="y"><div>A</div><div>B</div></p>'
    assert_patched(page(py), py, freeze_tags: ['p'], freeze_classes: ['y'])
  end

  # A later keyword that is not collapse still freezes. collapse clears.
  # An empty value and an unbalanced bracket are dropped.
  def test_an_unlisted_collapse_value_keeps_a_preserved_subtree
    body = '<div class="probe"><div>A</div><div>B</div></div>'
    assert_patched(page(body), body, freeze_classes: ['probe'])
    %w[normal nowrap].each do |value|
      inline = %(<div style="white-space-collapse: preserve; white-space-collapse: #{value}"><div>A</div><div>B</div></div>)
      assert_cleanup(page(inline), inline)
    end
    safe = '<div style="white-space-collapse: collapse"><div><p>a</p><p>b</p></div></div>'
    pretty = format_text(page(safe))
    assert_match(%r{<p>a</p>\n +<p>b</p>}, pretty)
    ok, err, cleaned = run_cleanup(page(safe))
    assert ok, err
    assert_match(%r{<p>a</p>\n +<p>b</p>}, cleaned)
    opened = '<div style="white-space-collapse: preserve; white-space-collapse: collapse"><div><p>a</p><p>b</p></div></div>'
    opened_pretty = format_text(page(opened))
    assert_match(%r{<p>a</p>\n +<p>b</p>}, opened_pretty)
    ok, err, cleaned = run_cleanup(page(opened))
    assert ok, err
    assert_match(%r{<p>a</p>\n +<p>b</p>}, cleaned)
    dropped = '<div style="white-space: )"><div><p>a</p><p>b</p></div></div>'
    dropped_pretty = format_text(page(dropped))
    assert_match(%r{<p>a</p>\n +<p>b</p>}, dropped_pretty)
    ok, err, cleaned = run_cleanup(page(dropped))
    assert ok, err
    assert_match(%r{<p>a</p>\n +<p>b</p>}, cleaned)
    kept = '<div style="white-space: pre; white-space: bar)"><p>a</p><p>b</p></div>'
    assert_cleanup(page(kept), kept)
  end

  def test_an_unlisted_display_value_is_not_a_gap_block
    %w[math ruby-text-container inline-list-item].each do |value|
      body = %(<div><span>A</span><div style="display: #{value}">F</div><div style="display: #{value}">G</div><span>B</span></div>)
      assert_cleanup(page(body), body)
    end
    styled = '<div><span>A</span><div class="probe">F</div><div class="probe">G</div><span>B</span></div>'
    assert_patched(page(styled), styled, exclusion_classes: ['probe'])
  end

  def test_a_misplaced_table_subtree_stays_joined
    nested = '<div><span>L</span><tbody><tr><td>A</td><td>B</td></tr></tbody><span>R</span></div>'
    assert_cleanup(page(nested), nested)
    row = '<div><span>L</span><tr><td>A</td><td>B</td></tr><span>R</span></div>'
    assert_cleanup(page(row), row)
    %w[thead tbody tfoot].each do |tag|
      body = %(<div><span>L</span><#{tag}><tr><td>A</td><td>B</td></tr></#{tag}><#{tag}><tr><td>A</td><td>B</td></tr></#{tag}><span>R</span></div>)
      assert_cleanup(page(body), body)
    end
    inner = '<div><tbody><tr><td><p>a</p><p>b</p></td></tr></tbody></div>'
    assert_cleanup(page(inner), inner)
    nested_table = '<table><tbody><tr><td><table><tbody><tr><td><p>a</p><p>b</p></td></tr></tbody></table></td></tr></tbody></table>'
    pretty = format_text(page(nested_table))
    assert_match(%r{<p>a</p>\n +<p>b</p>}, pretty)
    ok, err, cleaned = run_cleanup(page(nested_table))
    assert ok, err
    assert_match(%r{<p>a</p>\n +<p>b</p>}, cleaned)
  end

  def test_a_span_in_head_stays_joined
    head = %(#{META}<title>T</title><link rel="stylesheet" href="final.css" /><span>A</span><span>B</span>)
    source = page('<p>Body</p>', head: head)
    once = format_text(source)
    assert_includes once, '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
    assert_includes once, '<span>A</span><span>B</span>'
    assert_includes once, "#{META}<title>T</title><link rel=\"stylesheet\" href=\"final.css\" /><span>A</span>"
    assert_equal once, format_text(once)
    ok, err, cleaned = run_cleanup(source)
    assert ok, err
    assert_includes cleaned, '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
    assert_includes cleaned, '<span>A</span><span>B</span>'
    assert_includes cleaned, '<title>T</title><link rel="stylesheet" href="final.css" /><span>A</span>'
  end

  # Non-whitespace text ends an HTML head. The metas after it are body
  # content, so a gap between them would become a space.
  def test_text_in_head_stays_joined
    head = %(#{META}<title>T</title><link rel="stylesheet" href="final.css" />A<meta name="x" content="x" /><meta name="y" content="y" />B)
    source = page('<p>Body</p>', head: head)
    once = format_text(source)
    assert_includes once, '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
    assert_includes once, '/>A<meta name="x" content="x" /><meta name="y" content="y" />B</head>'
    assert_equal once, format_text(once)
    ok, err, cleaned = run_cleanup(source)
    assert ok, err
    assert_includes cleaned, '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
    assert_includes cleaned, '/>A<meta name="x" content="x" /><meta name="y" content="y" />B</head>'
  end

  # HTML uses the qualified name. x:title is not a title element, even
  # though its local name is title.
  def test_a_prefixed_head_name_stays_joined
    head = %(#{META}<title>T</title><link rel="stylesheet" href="final.css" /><x:title xmlns:x="urn:probe">A</x:title><x:title xmlns:x="urn:probe">B</x:title>)
    source = page('<p>Body</p>', head: head)
    once = format_text(source)
    assert_includes once, '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
    assert_includes once, '<x:title xmlns:x="urn:probe">A</x:title><x:title xmlns:x="urn:probe">B</x:title>'
    assert_equal once, format_text(once)
    ok, err, cleaned = run_cleanup(source)
    assert ok, err
    assert_includes cleaned, '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
    assert_includes cleaned, '<x:title xmlns:x="urn:probe">A</x:title><x:title xmlns:x="urn:probe">B</x:title>'
  end
end

class ReviewCorpus < Minitest::Test
  CORPUS = File.join(ROOT, 'tests/fixtures/html-format/corpus')
  MUTATIONS = File.join(ROOT, 'tests/fixtures/html-format/mutations')

  def test_corpus_pages_keep_collapsed_whitespace
    paths = Dir[File.join(CORPUS, '*.html')].sort
    assert paths.length > 100, "expected the copied review corpus, found #{paths.length}"
    failures = []
    paths.each do |path|
      check_page(path, failures)
    rescue StandardError => error
      failures << "#{path}: #{error}"
    end
    assert_empty failures.take(20)
  end

  def test_a_whitespace_mutation_is_not_accepted
    before_path = File.join(MUTATIONS, 'span-space-before.html')
    after_path = File.join(MUTATIONS, 'span-space-after.html')
    before_text = File.read(before_path)
    after_text = File.read(after_path)
    refute_equal collapsed_whitespace(before_text), collapsed_whitespace(after_text)
    error = assert_raises(HtmlWhitespaceGuard::Unsafe) do
      HtmlWhitespaceGuard.compare!(before_text, after_text, name: before_path)
    end
    assert_includes error.message, 'whitespace'
  end

  def check_page(path, failures)
    text = File.read(path)
    if entity_problem?(text, path)
      return
    end
    once = format_text(text)
    twice = format_text(once)
    failures << "#{File.basename(path)}: a second format changed the bytes" unless once == twice
    unless collapsed_whitespace(text) == collapsed_whitespace(once)
      failures << "#{File.basename(path)}: collapsed whitespace changed"
    end
  rescue HtmlWhitespaceGuard::Unsafe, Nokogiri::XML::SyntaxError => error
    failures << "#{File.basename(path)}: #{error}"
  end

  def entity_problem?(text, path)
    HtmlWhitespaceGuard.check_entities(text, path, 'original')
    false
  rescue HtmlWhitespaceGuard::Unsafe
    true
  end
end
