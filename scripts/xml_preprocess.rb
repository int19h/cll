require 'nokogiri'
require 'yaml'
# require 'byebug'

mydir=File.expand_path(File.dirname(__FILE__))
require "#{mydir}/util.rb"

#**************************************************
# FUNCTIONS
#**************************************************

# Splits a node's text up by words into table columns
#
# The reason this gets complicated is things like:
#
#     <gloss>The-one-named <quote>bear</quote> [past] creates the story.</gloss>
#
# We want to break up all the bits except the quote/subscript, and still keep it all in one row.
#
require_relative 'gloss-cells'
require_relative 'inline_math'


AS_XML = Nokogiri::XML::Node::SaveOptions::AS_XML

def raw_xml(node_or_set)
  node_or_set.to_xml(save_with: AS_XML)
end

# True when a node is removed text on a comparison page: the node itself
# or an ancestor carries revisionflag="deleted". Legacy markup that only
# older editions use (dbmath, dbinlinemath) is accepted only there; see
# the Math section below.
def in_deleted_text?(node)
  node['revisionflag'] == 'deleted' ||
    node.ancestors.any? { |ancestor| ancestor.element? && ancestor['revisionflag'] == 'deleted' }
end

# Add index information ; put the index entry element as the first
# child of this node
def indexify!( node:, indextype:, role: nil )
  if role == nil
    role = node.name
  end
  node.children.first.add_previous_sibling %Q{<indexterm type="#{indextype}"><primary role="#{role}">#{node.text}</primary></indexterm>}
  return node
end

# Converts a node's name and sets the role (to the old name by
# default), with an optional language
def convert!( node:, newname:, role: nil, lang: nil )
  unless role
    role = node.name
  end
  if lang
    node['xml:lang'] ||= lang
  end
  if ['tr', 'td'].include? newname
    node['class'] = role
  else
    node['role'] = role
  end
  node.name = newname
  node
end

# Loops over the children of a node, complaining if a bad child is
# found and handling non-element children.
def handle_children( node:, allowed_children_names:, ignore_others: false, &proc )
  node.children.each do |child|
    unless child.element?
      next
    end

    if ! allowed_children_names.include?( child.name )
      if ignore_others
        next
      else
        abort "Found a bad element, #{child.name}, as a child of #{node.name}.  Context: #{node.to_xml}"
      end
    end

    yield child
  end
end

# Wrap node in a glossary entry
def glossify node, orignode
  $stderr.puts "glosscheck: #{orignode} -- #{orignode['glossary']} -- #{orignode['valid']}"
  if orignode['glossary'] == 'false' or orignode['valid'] == 'false' or orignode['valid'] == 'maybe'
    return node
  else
    convert!( node: node, newname: 'glossterm' )
    node['linkend'] = "valsi-#{slugify(orignode.text)}"
    return node
  end
end

# Makes something into a table/informaltable with one colgroup
def tableify node

  # Convert title to caption (see
  # http://www.sagehill.net/docbookxsl/Tables.html )
  node.css("title").each { |e| convert!( node: e, newname: 'caption' ) }
  caption = node.css('caption')
  node.css('caption').remove

  # Add a colgroup and caption as the first children, to make docbook happy
  node.children.first.add_previous_sibling "#{raw_xml(caption)}<colgroup/>"

  # Save the old name
  if ! node['role']
    node['role'] = node.name
  end
  if ! node['class']
    node['class'] = node.name
  end

  # Turn it into a table
  if node.css('caption').length > 0
    node.name = 'table'
  else
    node.name = 'informaltable'
  end

  return node
end

# Break a table into two tables; anything that matches css_string
# goes into the second table, preserving order
def table_split( node, css_string )
  if node['split'] != 'false' && node.css(css_string).length > 0 && node.css(css_string).length != node.children.length
    newnode = node.clone
    newnode.children.each do |child|
      unless child.element?
        next
      end

      if child.css(css_string).length == 0
        child.remove
      end
    end
    node.children.each do |child|
      unless child.element?
        next
      end

      if child.css(css_string).length > 0
        child.remove
      end
    end
    node.add_next_sibling newnode
  end

  node
end

#**************************************************
# MAIN CODE
#**************************************************

$document = Nokogiri::XML(File.open ARGV[0]) do |config|
  config.default_xml
  config.strict
  config.options = Nokogiri::XML::ParseOptions::DTDLOAD   # Needed for the external DTD to be loaded
end

# A Lojban row keeps its language regardless of how it is laid out below.
$document.css('jbo,jbophrase').each { |node| node['xml:lang'] ||= 'jbo' }

##      <lujvo-making>
##        <jbo>bralo'i</jbo>
##        <gloss><quote>big-boat</quote></gloss>
##        <natlang>ship</natlang>
##      </lujvo-making>
#
# Turn lujvo-making into an informaltable with one column per row
$document.css('lujvo-making').each do |node|
  # Convert children into docbook elements
  node.css('jbo,natlang,gloss').each { |e| convert!( node: e, newname: 'para' ) }
  node.css('score').each { |e| convert!( node: e, newname: 'para', role: 'lujvo-score' ) }
  node.css('rafsi').each { |e| convert!( node: e, newname: 'foreignphrase', lang: 'jbo' ) }
  node.css('veljvo').each do |e|
    self_hidden = has_role?(e, 'display-none')
    hidden = hidden_element?(e)
    convert!( node: e, newname: 'foreignphrase', lang: 'jbo' )
    e['role'] = "#{e['role']} display-none" if self_hidden
    indexify!(node: e, indextype: 'lojban-phrase') unless hidden
    e.replace("<para>from #{raw_xml(e)}</para>")
  end

  # Make things into rows
  node.element_children.each do |child|
    row = child.replace("<tr><td>#{raw_xml(child)}</td></tr>").first
    row['xml:lang'] = child['xml:lang'] if has_role?(child, 'jbo')
  end

  tableify node
end

# Handle interlinear-gloss, making word-by-word tables.
#
#     <interlinear-gloss>
#       <jbo>pa re ci vo mu xa ze bi so no</jbo>
#       <gloss>one two three four five six seven eight nine zero</gloss>
#       <natlang><mmlinlinemath><mn>1234567890</mn></mmlinlinemath></natlang>
#       <natlang>one billion, two hundred and thirty-four million, five hundred and sixty-seven thousand, eight hundred and ninety.</natlang>
#       
#     </interlinear-gloss>
$document.css('interlinear-gloss').each do |node|
  unless (node.css('jbo').length > 0 or node.css('jbophrase').length > 0) and (node.css('natlang').length > 0 or node.css('gloss').length > 0 or node.css('dbmath').length > 0 or node.css('mmlmath').length > 0)
    abort "Found a bad interlinear-gloss element; it must have one jbo or jbophrase sub-element and at least one gloss, natlang, or mmlmath sub-element.  Context: #{node.to_xml}"
  end

  handle_children( node: node, allowed_children_names: [ 'jbo', 'jbophrase', 'gloss', 'dbmath', 'mmlmath', 'natlang', 'para' ] ) do |child|
    if child.name == 'jbo' or child.name == 'gloss'
      # A line that starts with "…" continues the line before it.
      # table_row_by_words deletes the "…", so mark the row first. The
      # screen editions join such rows (scripts/interlinear_reflow.rb).
      # The class has no style rule, so the PDFs do not change.
      continued = child.text.lstrip.start_with?('…')
      row = table_row_by_words child
      row['class'] = "#{row['class']} continuation" if continued
    elsif child.name == 'dbmath'
      # Legacy plain-text formula from an older edition; only removed
      # text on a comparison page may hold one (see the Math section).
      abort "Found dbmath outside removed text in an interlinear-gloss.  Context: #{node.to_xml}" unless in_deleted_text?(child)

      child.replace("<tr class='informalequation'><td colspan='0'>#{raw_xml(child)}</td></tr>")
    elsif child.name == 'mmlmath'
      child.replace("<tr class='informalequation'><td colspan='0'>#{raw_xml(child)}</td></tr>" )
    else
      phrase_row = child.name == 'jbophrase'
      convert!( node: child, newname: 'para' )
      row = child.replace("<tr class='para'><td colspan='0'>#{raw_xml(child)}</td></tr>" ).first
      row['xml:lang'] = child['xml:lang'] if phrase_row
    end
  end

  tableify node

  # If there are natlang, comment or para lines, turn it into *two* tables
  table_split( node, 'td[colspan="0"] [role~=natlang],td[colspan="0"] [role~=comment],td[colspan="0"] [role~=para]' )
end

# handle interlinear-gloss-itemized
#
#   <interlinear-gloss-itemized>
#     <jbo>
#       <sumti>mi</sumti>
#       <elidable>cu</elidable>
#       <selbri>vecnu</selbri>
#       <sumti>ti</sumti>
#       <sumti>ta</sumti>
#       <sumti>zo'e</sumti>
#     </jbo>
#     ...
$document.css('interlinear-gloss-itemized').each do |node|
  handle_children( node: node, allowed_children_names: [ 'jbo', 'gloss', 'natlang', 'sumti', 'selbri', 'elidable', 'comment' ] ) do |child|
    if child.name == 'jbo' or child.name == 'gloss'
      handle_children( node: child, allowed_children_names: [ 'sumti', 'selbri', 'elidable', 'cmavo', 'comment' ] ) do |grandchild|
        if grandchild.name == 'elidable'
          if grandchild.text == ''
            grandchild.content = '-'
          else
            if grandchild[:elidable] != 'false'
              grandchild.prepend_child(Nokogiri::XML::Text.new('[', $document))
              grandchild.add_child(Nokogiri::XML::Text.new(']', $document))
            end
          end
        end
        convert!( node: grandchild, newname: 'para' )
      end

      child.children.each { |e| e.element? && e.replace("<td>#{raw_xml(e)}</td>") }
      child['class'] = child.name
      child.name = 'tr'
    else
      convert!( node: child, newname: 'para' )

      child.replace("<tr class='para'><td colspan='0'>#{raw_xml(child)}</td></tr>")
    end
  end

  tableify node

  # If there are natlang, comment or para lines, turn it into *two* tables
  table_split( node, 'td[colspan="0"] [role~=natlang],td[colspan="0"] [role~=comment],td[colspan="0"] [role~=para]' )
end


# Math
# Older editions wrote formulas as plain text in dbmath and dbinlinemath.
# The chapters use MathML instead, so these elements survive only inside
# removed text (revisionflag="deleted") that a comparison page renders.
# They render as the plain text they always were; the revision flag on
# the converted node marks them as removed. Outside removed text they
# stay an error. The GFM, Typst and ConTeXt converters never see them:
# they do not render comparisons.
$document.css('dbinlinemath').each do |node|
  abort "Found dbinlinemath outside removed text.  Context: #{node.to_xml}" unless in_deleted_text?(node)

  convert!(node: node, newname: 'mathphrase')
  node.replace("<inlineequation role='dbinlinemath'>#{raw_xml(node)}</inlineequation>")
end

$document.css('dbmath').each do |node|
  abort "Found dbmath outside removed text.  Context: #{node.to_xml}" unless in_deleted_text?(node)

  convert!(node: node, newname: 'mathphrase')
  node.replace("<informalequation role='dbmath'>#{raw_xml(node)}</informalequation>")
end

$document.css('mmlinlinemath').each do |node|
  children = raw_xml(node.children)
  convert!(node: node, newname: 'inlineequation')
  node.inner_html = "<math>#{children}</math>"
end

$document.css('mmlmath').each do |node|
  content = raw_xml(node.children)
  convert!(node: node, newname: 'informalequation')
  node.inner_html = "<math display='block'>#{content}</math>"
end

##       <pronunciation>
##         <jbo>.e'o ko ko kurji</jbo>
##         <jbo role="pronunciation">.E'o ko ko KURji</jbo>
##       </pronunciation>
##
##       <compound-cmavo>
##         <jbo>.iseci'i</jbo>
##         <jbo>.i se ci'i</jbo>
##       </compound-cmavo>
$document.css('pronunciation, compound-cmavo').each do |node|
  handle_children( node: node, allowed_children_names: [ 'jbo', 'ipa', 'natlang', 'comment' ] ) do |child|
    role = "#{node.name}-#{child.name}"
    convert!( node: child, newname: 'para', role: role )
    child.replace(%Q{<listitem role="#{role}">#{raw_xml(child)}</listitem>}) 
  end

  convert!( node: node, newname: 'itemizedlist' )
end

## <valsi>risnyjelca</valsi> (heart burn) might have a place structure like:</para>
$document.css('valsi').each do |node|
  # We make a glossary entry unless it's marked valid=false, but
  # don't insert links in titles, please.  Or index references.
  # Hidden (display-none) lists feed the glossary without linking to it.
  self_hidden = has_role?(node, 'display-none')
  if node[:valid] == 'false' or node[:valid] == 'maybe' or hidden_element?(node) or [ 'title', 'term', 'primary', 'secondary' ].include? node.parent.name
    convert!( node: node, newname: 'foreignphrase', lang: 'jbo' )
    node['role'] = "#{node['role']} display-none" if self_hidden
  else
    orignode = node.dup
    node = glossify node, orignode
    wrapper_role = self_hidden ? " role='display-none'" : ''
    node = node.replace("<foreignphrase#{wrapper_role} xml:lang='jbo'>#{raw_xml(node)}</foreignphrase>")
    indexify!( node: node, indextype: 'lojban-word', role: orignode.name )
    # $stderr.puts "valsi: #{node.to_xml}"
  end
end

##    <simplelist>
##      <member><grammar-template>
##          X .i BAI bo Y
##      </grammar-template></member>
$document.css('grammar-template').each do |node|
  # Phrasal version
  if [ 'title', 'term', 'member', 'secondary', 'td' ].include? node.parent.name
    convert!( node: node, newname: 'phrase' )
  else
    # Block version
    convert!( node: node, newname: 'para' )
    node.replace("<blockquote role='grammar-template'>#{raw_xml(node)}</blockquote>")
  end
end

## <para><definition><content>x1 is a nest/house/lair/den for inhabitant x2</content></definition></para>
$document.css('definition').each do |node|
  node.css('content').each do |child|
    convert!( node: child, newname: 'phrase', role: 'definition-content' )
  end
  if [ 'title', 'term', 'member', 'secondary', 'td' ].include? node.parent.name
    # Phrasal version
    convert!( node: node, newname: 'phrase' )
  else
    # Block version
    convert!( node: node, newname: 'para' )
    node.replace("<blockquote role='definition'>#{raw_xml(node)}</blockquote>")
  end
end

# Turn it into an informaltable with maximally wide rows
$document.css('lojbanization').each do |node|
  handle_children( node: node, allowed_children_names: [ 'jbo', 'natlang' ] ) do |child|
    origname=child.name
    convert!( node: child, newname: 'para', role: child['role'] )
    row = child.replace("<tr class='#{origname}'><td colspan='0'>#{raw_xml(child)}</td></tr>").first
    row['xml:lang'] = child['xml:lang'] if origname == 'jbo'
  end
  tableify node
end

$document.css('jbophrase').each do |node|
  # Don't insert links in titles, please.  Or index references.
  # Hidden (display-none) elements feed the glossary only, not the index.
  self_hidden = has_role?(node, 'display-none')
  if ! [ 'title', 'term', 'primary', 'secondary' ].include? node.parent.name
    # A jbophrase makes an *index* entry.  A frame such as "ke ... ke'e"
    # also links each of its words to the glossary, as a valsi does.
    hidden = hidden_element?(node)
    frame = jbophrase_frame( node.text ) unless hidden || node.element_children.any? || [ 'false', 'maybe' ].include?(node[:valid])
    if frame
      linked = frame.each_with_index.map do |part, i|
        if i.even?
          term = %Q{<glossterm role="valsi" linkend="valsi-#{slugify(part)}">#{part}</glossterm>}
          %Q{<indexterm type="lojban-word"><primary role="valsi">#{part}</primary></indexterm>#{term}}
        else
          # The ellipsis is notation; each neighbouring word keeps its link.
          part.sub(/\.\.\.|…/) { |notation| %Q{<phrase role="example-label" xml:lang="en">#{notation}</phrase>} }
        end
      end
    end
    indexify!( node: node, indextype: 'lojban-phrase' ) unless hidden
    if frame
      # Keep the phrase's index entry, which indexify! put first (when present).
      node.children.drop(1).each(&:remove)
      node.add_child linked.join
    end
  end

  convert!( node: node, newname: 'foreignphrase', lang: 'jbo' )

  if node.parent.name == 'example'
    convert!( node: node, newname: 'para', role: 'jbophrase' )
  end

  node['role'] = "#{node['role']} display-none" if self_hidden
end

# The glossary entries once, for every cell below: scanning the whole
# book per cell costs about 18 seconds on the full book.
cmavo_glossary_entries = glossary_entries( $document )
$document.css('cmavo-list').each do |node|
  #     Handle cmavo-list
  #
  #     <cmavo-list>
  #       <cmavo-list-head>
  #         <td>cmavo</td>
  #         <td>gismu</td>
  #         <td>comments</td>
  #       </cmavo-list-head>
  #       <title>Monosyllables of the form CVV:</title>
  #       <cmavo-entry>
  #         <cmavo>nu</cmavo>
  #         <description>event of</description>
  #       </cmavo-entry>
  #
  #       More:
  #
  #      <cmavo-entry>
  #        <cmavo>pu'u</cmavo>
  #        <description>process of</description>
  #        <gismu>pruce</gismu>
  #        <rafsi>pup</rafsi>
  #        <description role="place-structure">x1 is a process of (the bridi)</description>
  #      </cmavo-entry>
  #       <cmavo-entry>
  #         <gismu>fasnu</gismu>
  #         <rafsi>nun</rafsi>
  #         <description role="place-structure">x1 is an event of (the bridi)</description>
  # 
  # other options:
  # 
  #         <modal-place>as said by</modal-place>
  #         <modal-place se="se">expressing</modal-place>
  # 
  #         <series>mi-series</series>
  # 
  #         <pseudo-cmavo>[N]roi</pseudo-cmavo>
  # 
  #         <attitudinal-scale point="sai">discovery</attitudinal-scale>
  # 
  #       </cmavo-entry>
  handle_children( node: node, allowed_children_names: [ 'cmavo-list-head', 'title', 'cmavo-entry' ] ) do |child|
    if child.name == 'cmavo-list-head'
      origname=child.name
      new = convert!( node: child, newname: 'tr' )
      new.replace( %Q{<thead role="#{origname}">#{raw_xml(new)}</thead>} )
    elsif child.name == 'title'
      # do nothing
    elsif child.name == 'cmavo-entry'
      #         <cmavo>ju'i</cmavo>
      #         <gismu>[jundi]</gismu>
      #         <attitudinal-scale point="sai">attention</attitudinal-scale>
      #         <attitudinal-scale point="cu'i">at ease</attitudinal-scale>
      #         <attitudinal-scale point="nai">ignore me/us</attitudinal-scale>
      #         <description role="long">
      # 
      #           <quote>Attention/Lo/Hark/Behold/Hey!/Listen, X</quote>; indicates an important communication that the listener should listen to.
      #         </description>

      # A cmavo or gismu cell links its word to the glossary, exactly
      # as a <valsi> is linked, when the cell holds one word or exactly
      # one bracketed word. A <valsi> already inside the cell counts as
      # the cell's text under the same rules. A split cell of two or
      # more adjacent <valsi> parts (rule 12) keeps each part's own
      # link, with no space between the parts. The link points at a
      # glossary entry in this same document, so a word the dictionary
      # lacks stays plain text instead of breaking validation, the way
      # valid="maybe" does, and is reported. An opted-out cell
      # (glossary="false", valid="false" or valid="maybe", on the cell
      # or on a <valsi> inside it) never links. Every other cell shape
      # stays plain and silent.
      handle_children( node: child, allowed_children_names: [ 'gismu', 'cmavo', 'selmaho', 'series', 'rafsi-group', 'rafsi', 'compound', 'modal-place', 'attitudinal-scale', 'pseudo-cmavo', 'description' ] ) do |grandchild|
        if [ 'gismu', 'cmavo' ].include?( grandchild.name )
          unlinked = link_cmavo_list_cell!( grandchild, cmavo_glossary_entries )
          Array( unlinked ).each do |word|
            $stderr.puts %Q{cmavo-list: no glossary entry for "#{word}", leaving the cell unlinked}
          end
        end
        role=grandchild.name
        if grandchild[:role]
          role=grandchild[:role]
        elsif grandchild.name == 'series'
          role='cmavo-series'
        elsif grandchild.name == 'compound'
          role='cmavo-compound'
        elsif grandchild.name == 'modal-place'
          role="modal-place-#{grandchild[:se]}"
        elsif grandchild.name == 'attitudinal-scale'
          role="attitudinal-scale-#{grandchild[:point]}".gsub("'",'h')
        end

        lang = 'jbo' if %w[cmavo gismu rafsi compound pseudo-cmavo].include?(grandchild.name)
        convert!( node: grandchild, newname: 'para', role: role, lang: lang )
      end

      child.children.each do |e|
        next unless e.element?
        inner = %w[cmavo gismu].include?(e['role']) ? e : raw_xml(e)
        e.replace("<td class='#{e['role']}'>#{inner}</td>")
      end
      convert!( node: child, newname: 'tr' )
    else
      abort "Bad node in cmavo-list: #{child.to_xml}"
    end

  end

  tableify node
end

# A split compound cell (rule 12) must read as one word. The table
# markup above pretty-prints newlines around and inside the link units,
# and the outputs would collapse them into one rendered space
# ("roi nai"). Drop every whitespace-only text node inside a run of two
# or more adjacent <valsi>-pass link units: the whitespace between the
# units and the whitespace around each unit's link. Spaced cells never
# reach this pass with link units (they unwrap to plain text), so every
# remaining foreignphrase run here is a split cell.
$document.css("td.cmavo, td.gismu").each do |cell|
  holders = [cell]
  cell.traverse { |node| holders << node if node != cell && node.element? }
  holders.each do |parent|
    kids = parent.children.to_a
    i = 0
    while i < kids.size
      if kids[i].element? && kids[i].name == 'foreignphrase'
        run = [kids[i]]
        j = i + 1
        while j + 1 < kids.size && kids[j].text? && kids[j].text =~ /\A\s+\z/ &&
              kids[j + 1].element? && kids[j + 1].name == 'foreignphrase'
          run << kids[j + 1]
          j += 2
        end
        if run.size > 1
          run.each do |unit|
            ws = []
            unit.traverse { |node| ws << node if node.text? && node.text =~ /\A\s+\z/ }
            ws.each( &:remove )
          end
          ((i + 1)...j).step(2) do |k|
            kids[k].remove if kids[k].text? && kids[k].text =~ /\A\s+\z/
          end
        end
        i = j
      end
      i += 1
    end
  end
end

$document.css('.rafsi-group rafsi').each do |node|
  convert!( node: node, newname: 'phrase', lang: 'jbo' )
end

$document.css('letteral,diphthong,cmevla,morphology,rafsi').each do |node|
  convert!( node: node, newname: 'foreignphrase', lang: 'jbo' )
end

# Bare lexical headwords and targets are Lojban. Mixed labels identify
# their own runs, leaving the surrounding text in the book's language.
$document.css('indexterm[type="lojban-word"]').each do |term|
  term.css('primary, see, seealso').each do |label|
    next if label.at_xpath('.//*[@xml:lang]')
    label['xml:lang'] ||= 'jbo'
  end
end

$document.css('comment').each do |node|
  convert!( node: node, newname: 'emphasis' )
end

$document.css('comment').each do |node|
  convert!( node: node, newname: 'emphasis' )
end

# Drop attributes that docbook doesn't recognize
$document.xpath('//@glossary').remove
$document.xpath('//@delineated').remove
$document.xpath('//@elidable').remove
$document.xpath('//@valid').remove
$document.xpath('//@split').remove
$document.xpath('//@se').remove
$document.xpath('//@point').remove

$document.xpath('//*[local-name()="math"]').each { |math| InlineMath.single_row(math) }
$document.xpath('//*[local-name()="inlineequation" or local-name()="place"]').each do |node|
  InlineMath.keep_together(node) if InlineMath.atom?(node)
end

# No pretty-printing: the formatter would put whitespace between the
# separately linked parts of a split compound cell (rule 12), and the
# HTML and PDF outputs would read "roi nai". The tree already has those
# parts adjacent with no text between them, and every consumer parses
# this file, so indentation would only add insignificant bytes.
doc = $document.to_xml( save_with: Nokogiri::XML::Node::SaveOptions::AS_XML )
# Put in our own header
header = File.open( 'scripts/header.xml', 'r' ) { |f| f.read }
doc = doc.gsub( %r{^.*<book [^>]*>}m, header )

puts doc

exit 0
