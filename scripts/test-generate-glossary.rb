#!/usr/bin/env ruby
# Issues #173 and #174: the glossary cache must change when the generator,
# util.rb, or the pronunciation files change, and spellings that share a slug
# must share one glossary ID. Run from anywhere. Exits 1 on failure.

require 'digest'
require 'fileutils'
require 'nokogiri'
require 'open3'
require 'tmpdir'
require_relative 'glossary_mathml'
require_relative 'word_cards'

repo = File.expand_path('..', __dir__)
failures = []
check = lambda { |ok, msg| failures << msg unless ok }
check.(GlossaryMathML.correct_tex('cinctu', "c i\t^2") == "{c i}\t^2",
       'whitespace prevented a known-base repair before a superscript')

# Check definitions and notes, including repairs that only the future cards use.
dictionary = Nokogiri::XML(File.read(File.join(repo, 'dictionary/all_words.xml'))) { |config| config.strict.nonet }
words_with_repairs = GlossaryMathML::TEX_CORRECTIONS.keys | GlossaryMathML::GROUPED_BASES.keys
blocks = dictionary.xpath('//valsi').each_with_object(Hash.new { |hash, word| hash[word] = [] }) do |entry, by_word|
  word = entry['word']
  next unless words_with_repairs.include?(word)

  entry.xpath('definition | notes').each do |field|
    field.text.split(GlossaryMathML::TOKENS).each do |part|
      by_word[word] << part[1...-1] if part.start_with?('$') && part.length > 1
    end
  end
end
GlossaryMathML::TEX_CORRECTIONS.each do |word, repairs|
  repairs.each_key do |tex|
    check.(blocks[word].any? { |block| block.gsub(GlossaryMathML::TEX_SPACE, '') == tex },
           "dictionary no longer uses repair for #{word}: $#{tex}$")
  end
end
GlossaryMathML::GROUPED_BASES.each do |word, bases|
  corrected = blocks[word].map { |tex| GlossaryMathML.correct_spelling(word, tex) }
  bases.each do |base|
    check.(corrected.any? { |tex| GlossaryMathML.group_bases(tex, [base]) != tex },
           "dictionary no longer uses grouping repair for #{word}: #{base}_")
  end
end

def stage_generator(repo, dir)
  scripts = File.join(dir, 'scripts')
  FileUtils.mkdir_p(File.join(dir, 'assets/media/vreji'))
  FileUtils.mkdir_p(File.join(scripts, 'weasyprint'))
  %w[generate_glossary.rb word_cards.rb util.rb glossary_mathml.rb inline_math.rb glossary-mathml.cjs mathjax_packages.rb mathjax_require.cjs mathml-signs.cjs
     weasyprint/mathjax.cjs weasyprint/package.json weasyprint/package-lock.json].each do |file|
    FileUtils.cp(File.join(repo, 'scripts', file), File.join(scripts, file))
  end
  FileUtils.mkdir_p(File.join(dir, 'dtd'))
  GlossaryMathML::DTD_FILES.each do |file|
    FileUtils.cp(File.join(repo, file), File.join(dir, file))
  end
  File.write(File.join(scripts, 'update_jbovlaste_xml.sh'), <<~'SH')
    #!/bin/bash
    cat > "$1/jbovlaste.xml" <<'EOF'
    <dictionary>
      <valsi word=".y."><definition>hesitation noise</definition></valsi>
      <valsi word=".ia"><definition>belief</definition></valsi>
      <valsi word="klama"><definition>to come or go</definition></valsi>
      <valsi word="na'e"><definition>other than</definition></valsi>
      <valsi word=".i,ov"><definition>Job (a name)</definition></valsi>
      <valsi word="lojbangirz"><definition>Logical Language Group (LLG)</definition></valsi>
      <valsi word="y"><definition> </definition></valsi>
    </dictionary>
    EOF
  SH
  FileUtils.chmod(0o755, File.join(scripts, 'update_jbovlaste_xml.sh'))
  scripts
end

def run_generator(scripts, build, *args, env: {})
  Open3.capture3(env, 'ruby', File.join(scripts, 'generate_glossary.rb'), *args, '-b', build)
end

def entry_map(xml)
  doc = Nokogiri::XML("<wrapper>#{xml}</wrapper>") { |config| config.strict.nonet }
  doc.xpath('//glossentry').map { |entry| [entry['xml:id'], entry.at('glossterm').text, entry.at('para').text] }
end

Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  File.write(File.join(build, 'cll_preglossary.xml'),
             "<book><para><valsi>cinctu</valsi><valsi>cmatce</valsi><valsi>.alis.</valsi>" \
             "<valsi>lo'u</valsi><valsi>lonu</valsi><valsi>ce</valsi><valsi>ki</valsi><valsi>lujvo</valsi><valsi>do</valsi><valsi>to</valsi><valsi>by</valsi></para></book>")
  dictionary = File.join(scripts, 'update_jbovlaste_xml.sh')
  File.write(dictionary, <<~'SH')
    #!/bin/bash
    cat > "$1/jbovlaste.xml" <<'EOF'
    <dictionary>
      <valsi word="cinctu" type="experimental gismu"><rafsi>cit</rafsi><definition>[$ci _{1}=ct_{1}$] teaches $ci_{2}$, $x_2$=$x_3$ &amp; $2 &lt; 10^{-2}$-less.</definition><notes>$x_2$ &amp; {cmatce}, {unknown}, {lo broda}, {.alis.}, {lo’u}, {lonu}, {lo ke'oi (((ckule nixli) cmalu) melbi)}, and {LSD!en}, {cmatce!en}, {cmatce!jbo}, {mot!fra}. Reply to lujvo.</notes><glossword word="teach" sense="a definition"/><glossword word="generic lujvo"/><glossword word="ce ki"/><glossword word="lo’u"/><glossword word="do to by"/><glossword word="&lt;b&gt; &amp; term"/><examples><example><source>mi cinctu</source><target language="English"><translation>I teach.</translation></target></example></examples></valsi>
      <valsi word="cmatce" type="fu'ivla"><definition>$x 1 = c1 = m1$ is tiny.</definition></valsi>
      <valsi word=".alis."><definition>A name.</definition></valsi>
      <valsi word="lo'u"><definition>Open quotation.</definition></valsi>
      <valsi word="lonu"><definition>An event.</definition></valsi>
      <valsi word="ce"><definition>set connective</definition></valsi>
      <valsi word="ki"><definition>sticky modal</definition></valsi>
      <valsi word="lujvo"><definition>compound word</definition></valsi>
      <valsi word="do"><definition>you</definition></valsi>
      <valsi word="to"><definition>parenthesis</definition></valsi>
      <valsi word="by"><definition>letter B</definition></valsi>
    </dictionary>
    EOF
  SH

  stdout, stderr, status = run_generator(scripts, build)
  check.(status.success?, "MathML glossary failed:\n#{stderr}")
  if status.success?
    if ENV['CLL_MATHJAX_DIR'].to_s.empty?
      check.(stderr.include?('Installing pinned MathJax'), 'clean glossary did not install MathJax')
      check.(Dir.glob(File.join(build, 'glossary-mathjax/*/.complete')).size == 1, 'install did not finish in the selected build directory')
    end
    doc = Nokogiri::XML("<wrapper>#{stdout}</wrapper>") { |config| config.strict.nonet }
    ns = {'m' => 'http://www.w3.org/1998/Math/MathML'}
    check.(doc.xpath('//inlineequation/m:math', ns).size == 6, 'each TeX block must produce its own inline MathML')
    bound = doc.xpath('//glossentry[@xml:id="valsi-cinctu"]//phrase[@role="math-keep"]')
    runs = bound.map { |phrase| phrase.xpath('text()').map(&:content) }
    check.(runs == [['[', ']'], [','], ['='], ['-less.']], "wrong attached text: #{runs.inspect}")
    check.(bound[2].xpath('.//inlineequation').size == 2, 'an attached run between equations must bind both')
    check.(doc.xpath('//m:math[count(*) != 1]', ns).empty?, 'an expression must have one outer MathML row or expression')
    formula = doc.at_xpath('//m:math/m:mrow[m:mo = "<"]', ns)
    check.(formula && formula.at_xpath('m:msup', ns), 'math with XML metacharacters lost its comparison or exponent')
    aliases = doc.at_xpath('//glossentry[@xml:id="valsi-cinctu"]//m:math', ns)
    bases = aliases.xpath('m:mrow/m:msub/m:mrow[1]', ns).map { |node| node.element_children.map(&:text).join }
    check.(bases == %w[ci ct], "multi-letter subscript bases changed: #{bases.inspect}")
    check.(!stderr.include?('malformed glossary slot'), "ordinary whitespace prevented a known repair:\n#{stderr}")
    repaired = doc.xpath('//glossentry[@xml:id="valsi-cmatce"]//m:msub/m:mi', ns).map(&:text)
    check.(repaired == %w[x c m], "missing underscores were not repaired: #{repaired.inspect}")
    check.(doc.at_xpath('//glossentry[@xml:id="valsi-cinctu"]//para').text.include?(' & '), 'prose was not XML-escaped')
    check.(doc.xpath('//@data-latex | //@data-mjx-texclass').empty?, 'MathJax-only metadata leaked into DocBook')
    script, log, result = run_generator(scripts, build, '--word-cards')
    check.(result.success? && script.start_with?('window.CLL_WORDS = '), "word card data failed:\n#{log}")
    if result.success?
      cards = JSON.parse(script.strip.delete_prefix('window.CLL_WORDS = ').delete_suffix(';'))
      check.(cards.keys.sort == %w[valsi-alis valsi-by valsi-ce valsi-cinctu valsi-cmatce valsi-do valsi-ki valsi-lohu valsi-lonu valsi-lujvo valsi-to], 'card IDs differ from glossary IDs')
      check.(cards.values.none? { |entry| entry.key?('longNotes') }, 'card data must leave layout to the browser')
      card = cards.fetch('valsi-cinctu')
      definition = Nokogiri::XML::DocumentFragment.parse(card.fetch('definition'))
      check.(definition.text.gsub(/\s+/, '') ==
             doc.at_xpath('//glossentry[@xml:id="valsi-cinctu"]//para').text.gsub(/\s+/, ''),
             'card definition differs from the glossary')
      check.(definition.xpath('.//m:math', ns).size == 5, 'card definition lost glossary MathML')
      check.(definition.xpath('.//span[@class="math-nobreak" and count(*) = 1 and m:math and not(text())]', ns).size == 5,
             'card math boxes must contain only one formula')
      notes = Nokogiri::XML("<notes>#{card.fetch('notes')}</notes>")
      check.(notes.xpath('.//m:math', ns).size == 1, 'card notes lost MathML')
      check.(notes.at_xpath('//a[@href="#valsi-cmatce"]')&.text == 'cmatce' &&
             notes.at_xpath('//em')&.text == 'unknown', 'note links do not match the glossary')
      links = notes.xpath('//a').to_h { |ref| [ref['href'], [ref.text, ref['lang']]] }
      check.(links == {'#valsi-cmatce' => %w[cmatce jbo], '#valsi-alis' => %w[.alis. jbo],
                       '#valsi-lohu' => %w[lo’u jbo], '#valsi-lonu' => %w[lonu jbo]},
             "dotted name, apostrophe or compound links differ: #{links.inspect}")
      emphasis = notes.xpath('//em').map { |ref| [ref.text, ref['lang']] }
      check.(emphasis == [['unknown', 'jbo'], ['lo broda', 'jbo'],
                          ["lo ke'oi (((ckule nixli) cmalu) melbi)", 'jbo'], ['LSD', 'en'],
                          ['cmatce', 'en'], ['cmatce', 'jbo'], ['mot', 'fra']] &&
             !notes.root.text.match?(/[{}]/), 'phrase references or language suffix leaked')
      check.(card.fetch('glosses') == 'teach; generic lujvo; ce ki; lo’u; do to by; <b> & term',
             "glosses should be plain text: #{card.fetch('glosses')}")
      check.(notes.xpath('//span[@lang]').empty? && notes.root.text.end_with?('Reply to lujvo.'),
             'plain note text should inherit the page language')
      check.(card.values_at('type', 'rafsi', 'examples') == ['gismu', ['cit'], 1],
             'card shows incorrect dictionary metadata')
      cmatce = cards.fetch('valsi-cmatce')
      check.(cmatce['type'] == "zi'evla" && !cmatce.key?('notes'),
             'card translated the type incorrectly or invented notes')

      partial = File.join(dir, 'partial')
      FileUtils.mkdir_p(partial)
      File.write(File.join(partial, 'cll_preglossary.xml'), '<book><para><valsi>cinctu</valsi></para></book>')
      script, log, result = run_generator(scripts, partial, '--word-cards')
      check.(result.success?, "partial word card data failed:\n#{log}")
      if result.success?
        partial_cards = JSON.parse(script.strip.delete_prefix('window.CLL_WORDS = ').delete_suffix(';'))
        check.(partial_cards.keys == ['valsi-cinctu'], 'partial build included unselected glossary entries')
        partial_card = partial_cards.fetch('valsi-cinctu')
        check.(partial_card['glosses'] == card['glosses'], 'gloss languages depend on the selected glossary')
        partial_notes = Nokogiri::XML("<notes>#{partial_card.fetch('notes')}</notes>")
        check.(partial_notes.xpath('//a').empty? &&
               partial_notes.xpath('//*[@lang]').map { |ref| [ref.text, ref['lang']] } ==
               notes.xpath('//*[@lang]').map { |ref| [ref.text, ref['lang']] },
               'note languages depend on the selected glossary')
      end
    end
    # A checkout prepared by the old native installer can build offline.
    packages, log, result = Open3.capture3('ruby', File.join(scripts, 'mathjax_packages.rb'), build)
    check.(result.success?, "could not locate fixture packages:\n#{log}")
    offline_build = File.join(dir, 'offline-build')
    legacy = File.join(offline_build, 'weasyprint-tools')
    FileUtils.mkdir_p(legacy)
    FileUtils.cp(File.join(build, 'cll_preglossary.xml'), offline_build)
    %w[package.json package-lock.json].each do |file|
      FileUtils.cp(File.join(scripts, 'weasyprint', file), legacy)
    end
    FileUtils.ln_s(File.join(packages.strip, 'node_modules'), legacy)
    offline_env = {'CLL_MATHJAX_DIR' => nil, 'npm_config_offline' => 'true'}
    resolver = File.join(scripts, 'mathjax_packages.rb')
    selected, log, result = Open3.capture3(offline_env, 'ruby', resolver, offline_build)
    check.(result.success? && selected.strip == legacy, "selected legacy installation did not take precedence:\n#{log}")
    output, log, result = run_generator(scripts, offline_build, env: offline_env)
    check.(result.success? && output == stdout, "offline legacy installation failed:\n#{log}")
    check.(!File.exist?(File.join(offline_build, 'glossary-mathjax')), 'offline legacy build created a second installation')

    default_legacy = File.join(build, 'weasyprint-tools')
    FileUtils.mkdir_p(default_legacy)
    FileUtils.cp(Dir.glob(File.join(legacy, 'package*.json')), default_legacy)
    FileUtils.ln_s(File.join(packages.strip, 'node_modules'), default_legacy)
    File.open(File.join(legacy, 'package-lock.json'), 'a') { |f| f.puts }
    selected, log, result = Open3.capture3(offline_env, 'ruby', resolver, offline_build, chdir: offline_build)
    expected = ENV['CLL_MATHJAX_DIR'].to_s.empty? ? packages.strip : default_legacy
    check.(result.success? && selected.strip == expected, "did not fall back to the source checkout's matching installation:\n#{log}")
    check.(!File.exist?(File.join(offline_build, 'glossary-mathjax')), 'source fallback created a second installation')

    invalid_env = offline_env.merge('CLL_MATHJAX_DIR' => File.join(dir, 'missing'))
    _output, log, result = run_generator(scripts, build, env: invalid_env)
    check.(!result.success? && log.include?('Invalid CLL_MATHJAX_DIR') && log.include?('missing MathJax entry point'),
           "cached glossary did not reject an invalid override:\n#{log}")

    MathJaxPackages::ENTRY_POINTS.each do |missing|
      partial = File.join(legacy, "#{File.basename(missing)}-partial-install")
      FileUtils.mkdir_p(File.join(partial, 'node_modules/@mathjax'))
      MathJaxPackages::ENTRY_POINTS.each do |entry|
        name = entry.split('/').take(2).join('/')
        if entry == missing
          stub = File.join(partial, 'node_modules', entry)
          FileUtils.mkdir_p(File.dirname(stub))
          File.write(stub, '')
        else
          FileUtils.ln_s(File.join(packages.strip, 'node_modules', name), File.join(partial, 'node_modules', name))
        end
      end
      _path, log, result = Open3.capture3(offline_env.merge('CLL_MATHJAX_DIR' => partial), 'ruby', resolver, build)
      check.(!result.success? && log.include?('resolved outside the selected MathJax installation'),
             "accepted an override that loads #{missing} from its parent:\n#{log}")
    end
    complete = File.join(legacy, 'complete-link')
    FileUtils.ln_s(packages.strip, complete)
    path, log, result = Open3.capture3(offline_env.merge('CLL_MATHJAX_DIR' => complete), 'ruby', resolver, build)
    check.(result.success? && path.strip == complete, "rejected a symlink to the complete installation:\n#{log}")

    %w[glossary_mathml.rb inline_math.rb glossary-mathml.cjs mathjax_packages.rb mathjax_require.cjs mathml-signs.cjs
       weasyprint/mathjax.cjs weasyprint/package.json weasyprint/package-lock.json].each do |file|
      File.open(File.join(scripts, file), 'a') { |f| f.puts }
      _output, log, result = run_generator(scripts, build)
      check.(result.success? && log.include?('Generating new glossary file.'), "editing #{file} reused the cache:\n#{log}")
      if file == 'glossary_mathml.rb'
        check.(!log.include?('Installing pinned MathJax'), 'converter change reinstalled the same package pins')
      end
    end
  end

  if status.success?
    File.open(File.join(dir, GlossaryMathML::MATHML_DTD), 'a') { |file| file.puts }
    _out, stderr, status = run_generator(scripts, build)
    check.(status.success? && stderr.include?('Generating new glossary file.'), "DTD changes did not invalidate the cache:\n#{stderr}")
  end

  source = File.read(dictionary)
  token = '\mmlToken{mi}[href="#valsi-cmatce" style="color:red" id="fixture" class="fixture" mathvariant="bold"]{z}'
  File.write(dictionary, source.sub('$2 &lt; 10^{-2}$') { "$#{token}$" }.sub('<notes>$x_2$') { "<notes>$#{token}$" })
  xml, stderr, status = run_generator(scripts, build)
  check.(status.success?, "failed to filter a glossary token:\n#{stderr}")
  script, stderr, status = run_generator(scripts, build, '--word-cards')
  check.(status.success?, "failed to filter a card token:\n#{stderr}")
  if status.success?
    card = JSON.parse(script.strip.delete_prefix('window.CLL_WORDS = ').delete_suffix(';')).fetch('valsi-cinctu')
    [xml, card.fetch('definition'), card.fetch('notes')].each do |markup|
      fragment = Nokogiri::XML::DocumentFragment.parse(markup)
      stylized = fragment.xpath('.//*[local-name()="mi" and text()="z"]')
      check.(stylized.size == 1 && stylized.first.keys == ['mathvariant'] && stylized.first['mathvariant'] == 'bold',
             "MathML must keep the variant and strip link, style, ID and class: #{stylized}")
    end
  end
  [
    '\frac{a}{??}?', '?\frac{??}{a}', '\frac{??}{?}', '?\sqrt{??}',
    '??\quad?', '?\quad??', '\phantom{???}', '?\phantom{?}??', '???^2',
    '50\%', '\alpha _1', '{ab} _2', '{ab} ^2', 'a\quad 2'
  ].each do |tex|
    File.write(dictionary, source.sub('$2 &lt; 10^{-2}$') { "$#{tex}$" })
    stdout, stderr, status = run_generator(scripts, build)
    check.(status.success? && stdout.include?('<math '), "glossary rejected visible boundaries in #{tex}:\n#{stderr}")
    check.(!stderr.include?('malformed glossary slot'), "valid TeX triggered a slot warning: #{tex}")
  end

  # Keep the structure and layout from the base/AMS presentation fixtures.
  layout_cases = [
    ['\boxed{x}', 'menclose[@notation="box"]'],
    ['\surd', 'mo'], ['\sqrt{x}', 'msqrt'],
    ['\pmod{2}', 'mspace[@linebreak="nobreak"]', 2],
    ['\binom{n}{k}', 'mfrac[@linethickness="0"]'], ['\frac{a}{b}', 'mfrac'],
    ['\cfrac[l]{a}{b}', 'mfrac[@numalign="left"][@denomalign="left"]'],
    ['\overline{x}', 'mover'], ['\underline{x}', 'munder'],
    ['\phantom{x}', 'mphantom'], ['\smash{x}', 'mpadded[@height="0"][@depth="0"]'],
    ['\underbrace{x+y}', 'munder'], ['\begin{matrix}x&y\\\\z&w\end{matrix}', 'mtable'],
    ['\hspace{1em}', 'mspace[@width="1em"]']
  ]
  layouts = GlossaryMathML.render(layout_cases.map { |tex,| ['layout', "$#{tex}$"] }, build_dir: build)
  layouts.zip(layout_cases).each do |markup, (tex, selector, count)|
    fragment = Nokogiri::XML::DocumentFragment.parse(markup) { |config| config.strict.nonet }
    check.(fragment.xpath(".//m:#{selector}", 'm' => 'http://www.w3.org/1998/Math/MathML').size == (count || 1),
           "MathML layout lost for #{tex}: #{markup}")
  end

  sign_cases = [
    'x=-y+10^{-2}\pm z+\frac{+a}{-b}', '-(x+1)', 'x \cdot +y', 'x=(\pm y)',
    '\left|-x\right|-y', '(x)-y', 'x!-y', 'x \mathrel{=} -y'
  ]
  File.write(dictionary, source.sub('$2 &lt; 10^{-2}$') { sign_cases.map { |tex| "$#{tex}$" }.join(' ') })
  stdout, stderr, status = run_generator(scripts, build)
  check.(status.success?, "glossary sign conversion failed:\n#{stderr}")
  sign_doc = Nokogiri::XML("<wrapper>#{stdout}</wrapper>")
  grouped_signs = sign_doc.xpath('//*[local-name()="mo"][@form="prefix"]')
  check.(grouped_signs.map(&:text) == %w[− − + − − + ± − −], 'unary sign positions were not preserved')
  check.(grouped_signs.all? { |sign| sign['lspace'] == '0' && sign['rspace'] == '0' },
         'a unary operator kept binary spacing')
  operators = sign_doc.xpath('//*[local-name()="mo"]').select { |node| %w[− + ±].include?(node.text) }
  check.(operators.count { |op| !op['form'] && !op['rspace'] && !op['lspace'] } == 7,
         'binary operators lost their spacing')

  sign_table = JSON.parse(File.read(File.join(__dir__, 'test-mathml-signs.json')))
  sign_inputs = sign_table.map { |label, tex, _mathml, _forms| [label, "$#{tex}$"] }
  GlossaryMathML.render(sign_inputs, build_dir: build).zip(sign_table).each do |markup, (label, _tex, _mathml, expected)|
    fragment = Nokogiri::XML::DocumentFragment.parse(markup) { |config| config.strict }
    signs = fragment.xpath('.//*[local-name()="mo"]').select { |node| %w[+ − ± ∓].include?(node.text) }
    check.(signs.map { |sign| sign['form'] } == expected, "wrong sign forms for #{label}: #{markup}")
    check.(signs.all? { |sign| !sign['form'] || (sign['lspace'] == '0' && sign['rspace'] == '0') },
           "a unary or postfix sign kept extra spacing for #{label}")
  end

  ['x4', 'x 4', 'ab_5', 'ab _2', 'a b ^2'].each do |tex|
    File.write(dictionary, source.sub('$2 &lt; 10^{-2}$') { "$#{tex}$" })
    stdout, stderr, status = run_generator(scripts, build)
    check.(status.success? && stdout.include?('<math ') && stderr.include?("cinctu: $#{tex}$: possible malformed glossary slot"),
           "missing slot warning for #{tex}:\n#{stderr}")
  end

  {
    '\begin{aligned}a&=b\\\\c&=d\end{aligned}' => '<mtable',
    '\begin{matrix}a&b\\\\c&d\end{matrix}' => '<mtable',
    '\begin{smallmatrix}a&b\\\\c&d\end{smallmatrix}' => '<mtable',
    '\begin{cases}a&b\\\\c&d\end{cases}' => '<mtable',
    '\overset{!}{=}' => '<mover'
  }.each do |tex, element|
    File.write(dictionary, source.sub('$2 &lt; 10^{-2}$') { "$#{tex.gsub('&', '&amp;')}$" })
    stdout, stderr, status = run_generator(scripts, build)
    check.(status.success? && stdout.include?(element) && !stdout.match?(/\sdata-[\w-]+=/),
           "glossary did not emit valid MathML for #{tex}:\n#{stderr}")
  end

  {
    '\notARealTeXCommand' => 'Undefined control sequence',
    '\mmlToken{mi}[onclick="unused"]{z}' => 'not a recognized attribute',
    '\ref{missing}' => 'could not resolve an equation reference',
    '1 + \eqref{missing}' => 'could not resolve an equation reference',
    '\sqrt{\ref{missing}}' => 'could not resolve an equation reference',
    '\phantom{\eqref{missing}}' => 'could not resolve an equation reference',
    '\sqrt{???}' => 'question-mark placeholder',
    '\frac{?}{???}' => 'question-mark placeholder',
    '{?}{?}{?}' => 'question-mark placeholder',
    '\text{???}' => 'question-mark placeholder',
    '???' => 'question-mark placeholder',
    '' => 'empty inline TeX block',
    ' ' => 'empty inline TeX block',
    '{}' => 'TeX produced an empty expression',
    '50%' => 'unescaped % starts a TeX comment',
    'x_1 % x_2' => 'unescaped % starts a TeX comment',
    'x\\\\%' => 'unescaped % starts a TeX comment',
    'x\\\\y' => 'line break cannot be rendered reliably',
    'x\newline y' => 'line break cannot be rendered reliably',
    '\[x\]' => 'Undefined control sequence',
    '\begin{equation}x\end{equation}' => 'display environment',
    'x\tag{A}' => 'has no visible output',
    '\label{a}x' => 'has no visible output',
    '\DeclareMathOperator{\m}{mock}' => 'has no visible output'
  }.each do |tex, diagnostic|
    File.write(dictionary, source.sub('$2 &lt; 10^{-2}$') { "$#{tex}$" })
    stdout, stderr, status = run_generator(scripts, build)
    check.(!status.success? && stdout.empty? && stderr.include?("cinctu: $#{tex}$") && stderr.include?(diagnostic),
           "glossary did not reject #{tex} with its word and diagnostic:\n#{stderr}")
  end

  File.write(dictionary, source.sub('$2 &lt; 10^{-2}$') { '$$x_1$$ shown' })
  stdout, stderr, status = run_generator(scripts, build)
  check.(!status.success? && stdout.empty? && stderr.include?('cinctu: $$: empty inline TeX block'),
         "display-style delimiters leaked text into the glossary:\n#{stderr}")

  # Ensure a non-MathML attribute that survives filtering fails at conversion.
  File.write(dictionary, source)
  converter = File.join(scripts, 'glossary-mathml.cjs')
  File.write(converter, File.read(converter).sub('return visitor.visitTree(node);') do
    "return visitor.visitTree(node).replace('<msub>', '<msub bogus=\"1\">');"
  end)
  stdout, stderr, status = run_generator(scripts, build)
  check.(!status.success? && stdout.empty? &&
         stderr.include?("cinctu: $ci _{1}=ct_{1}$: invalid MathML for the book's DTD") &&
         stderr.include?('No declaration for attribute bogus'),
         "glossary did not reject a non-MathML attribute with its original expression:\n#{stderr}")
end

words = <<~XML
  <?xml version="1.0"?>
  <book>
    <valsi>.y.</valsi>
    <valsi>y</valsi>
    <valsi valid="false">y</valsi>
    <valsi valid="maybe">ia</valsi>
    <valsi>.ia</valsi>
    <valsi>ia</valsi>
    <valsi>klama</valsi>
    <valsi>na'e</valsi>
    <valsi>nahe</valsi>
    <valsi>ke'e</valsi>
    <valsi>ui</valsi>
    <jbophrase>ke ... ke'e</jbophrase>
  </book>
XML

Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  File.write(File.join(build, 'cll_preglossary.xml'), words)

  stdout, stderr, status = run_generator(scripts, build, '-t')
  check.(status.success?, "testing glossary failed\n#{stderr}")
  if status.success?
    rows = entry_map(stdout)
    ids = rows.map(&:first)
    check.(ids == ids.uniq, "testing mode repeated an ID: #{ids.inspect}")
    check.(ids.count('valsi-y') == 1, 'testing mode did not collapse .y. and y')
    check.(ids.count('valsi-ia') == 1, 'testing mode did not collapse .ia and ia')
    check.(ids.count('valsi-nahe') == 1, 'testing mode did not collapse na\'e and nahe')
    check.(ids.include?('valsi-klama'), 'klama lost its existing ID')
    check.(ids.include?('valsi-kehe'), "ke'e lost its existing ID")
    check.(ids.include?('valsi-ke'), 'a frame word was dropped')
    check.(!ids.include?('valsi-ui') || ids.count('valsi-ui') == 1, 'ui was duplicated')
    terms = rows.map { |id, term, _defn| [id, term] }.to_h
    check.(terms['valsi-y'] == '.y.', "testing entry for y shows #{terms['valsi-y'].inspect}")
    check.(terms['valsi-nahe'] == "na'e", "testing entry for nahe shows #{terms['valsi-nahe'].inspect}")
  end

  stdout, stderr, status = run_generator(scripts, build)
  check.(status.success?, "regular glossary failed\n#{stderr}")
  if status.success?
    rows = entry_map(stdout)
    ids = rows.map(&:first)
    check.(ids == ids.uniq, "regular mode repeated an ID: #{ids.inspect}")
    by_id = rows.map { |id, term, defn| [id, [term, defn]] }.to_h
    check.(by_id['valsi-y'] == ['.y.', 'hesitation noise'], "y entry is #{by_id['valsi-y'].inspect}")
    check.(by_id['valsi-ia'] == ['.ia', 'belief'], "ia entry is #{by_id['valsi-ia'].inspect}")
    check.(by_id['valsi-klama'] == ['klama', 'to come or go'], "klama entry is #{by_id['valsi-klama'].inspect}")
    # The match is per spelling: "nahe" shares the ID valsi-nahe with
    # "na'e", but it differs from "na'e" inside the word, not only in
    # outer pause dots, so it has no match of its own. The group gets no
    # entry, "nahe" is reported missing, and the conflict is named, so
    # validation fails instead of linking "nahe" to "na'e". (Testing mode
    # above still collapses the spellings to the existing ID.)
    check.(!ids.include?('valsi-nahe'), "\"nahe\" still took the entry of \"na'e\": #{by_id['valsi-nahe'].inspect}")
    check.(stderr.include?('NO JBOVLASTE DEFINITION FOUND FOR WORD "nahe"'), '"nahe" was not reported missing')
    check.(stderr.include?('share the ID "valsi-nahe"'), 'the valsi-nahe group conflict is silent')
    check.(!ids.include?('valsi-ui'), 'an undefined word still produced an entry')
    check.(stderr.include?('NO JBOVLASTE DEFINITION FOUND FOR WORD "ui"'), 'missing definitions are silent')
  end
end

Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  pre = File.join(build, 'cll_preglossary.xml')
  File.write(pre, <<~XML)
    <?xml version="1.0"?>
    <book><para><valsi>klama</valsi><jbophrase>ke ... ke'e</jbophrase></para></book>
  XML
  md5 = Digest::MD5.file(pre).hexdigest
  File.write(File.join(build, "glossary.xml-#{md5}--testing"), 'STALE CACHE ' * 20)

  stdout, stderr, status = run_generator(scripts, build, '-t')
  check.(status.success?, "cache setup run failed\n#{stderr}")
  check.(stdout.include?('xml:id="valsi-ke"'), 'current generator did not emit the frame word')
  check.(!stdout.include?('STALE CACHE'), 'an older cache name was reused')
  check.(stderr.include?('Generating new glossary file.'), "first run did not generate:\n#{stderr}")

  stdout, stderr, status = run_generator(scripts, build, '-t')
  check.(status.success?, "cache hit failed\n#{stderr}")
  check.(stderr.include?('Glossary file already exists; using.'), "second run regenerated:\n#{stderr}")
  check.(stdout.include?('xml:id="valsi-ke"'), 'cache hit dropped the frame word')

  File.write(File.join(dir, 'assets/media/vreji/klama.mp3'), '')
  stdout, stderr, status = run_generator(scripts, build, '-t')
  check.(status.success?, "audio rerun failed\n#{stderr}")
  check.(stderr.include?('Generating new glossary file.'), "adding a pronunciation file reused the cache:\n#{stderr}")
  check.(stdout.include?('<guibutton>klama</guibutton>'), 'the new pronunciation file did not add a button')

  File.write(File.join(scripts, 'util.rb'), File.read(File.join(scripts, 'util.rb')) + "\n# cache bust\n")
  _stdout, stderr, status = run_generator(scripts, build, '-t')
  check.(status.success?, "util.rb rerun failed\n#{stderr}")
  check.(stderr.include?('Generating new glossary file.'), "editing util.rb reused the cache:\n#{stderr}")

  generator = File.join(scripts, 'generate_glossary.rb')
  File.write(generator, File.read(generator).sub('placeholder definition', 'edited definition'))
  stdout, stderr, status = run_generator(scripts, build, '-t')
  check.(status.success?, "generator rerun failed\n#{stderr}")
  check.(stderr.include?('Generating new glossary file.'), "editing the generator reused the cache:\n#{stderr}")
  check.(stdout.include?('edited definition'), 'the edited generator did not reach the output')
  check.(!stdout.include?('placeholder definition'), 'the edited generator kept the old definition')
end

# Issue #292: a book spelling with no dictionary entry of its own still gets
# the entry of a dictionary spelling that differs only in outer pause
# dots, as bare "y" does with ".y.". A partial build whose chapters use
# only the bare spelling otherwise links to a glossary entry that nothing
# defines. The fallback goes no further: ".i.ov" shares the ID valsi-i_ov
# with the name ".i,ov", but an internal period and an internal comma are
# different words, so ".i.ov" must stay undefined and keep its warning.
# The staged dictionary defines ".y.", ".ia", ".i,ov", and "lojbangirz",
# and "y" with an empty definition.
Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  File.write(File.join(build, 'cll_preglossary.xml'), <<~XML)
    <?xml version="1.0"?>
    <book><para><valsi>y</valsi><valsi>ia</valsi><valsi>.lojbangirz.</valsi><valsi>.i.ov</valsi><valsi>na'e</valsi></para></book>
  XML

  stdout, stderr, status = run_generator(scripts, build)
  check.(status.success?, "alias-only glossary failed\n#{stderr}")
  if status.success?
    by_id = entry_map(stdout).map { |id, term, defn| [id, [term, defn]] }.to_h
    check.(by_id['valsi-y'] == ['.y.', 'hesitation noise'], "bare y entry is #{by_id['valsi-y'].inspect}")
    check.(by_id['valsi-ia'] == ['.ia', 'belief'], "bare ia entry is #{by_id['valsi-ia'].inspect}")
    check.(by_id['valsi-lojbangirz'] == ['lojbangirz', 'Logical Language Group (LLG)'], "dotted .lojbangirz. entry is #{by_id['valsi-lojbangirz'].inspect}")
    check.(by_id['valsi-nahe'] == ["na'e", 'other than'], "na'e alone lost its existing ID: #{by_id['valsi-nahe'].inspect}")
    check.(!by_id.key?('valsi-i_ov'), ".i.ov took the entry of the name .i,ov: #{by_id['valsi-i_ov'].inspect}")
    check.(stderr.include?('glossary: "y" uses the dictionary spelling ".y."'), 'the y fallback is silent')
    check.(stderr.include?('glossary: ".lojbangirz." uses the dictionary spelling "lojbangirz"'), 'the .lojbangirz. fallback is silent')
    check.(stderr.include?('NO JBOVLASTE DEFINITION FOUND FOR WORD ".i.ov"'), '.i.ov lost its missing-definition warning')
  end
end

# Issue #292, round 3: the match is decided per book spelling, not per
# ID group. "i,ov" matches the name ".i,ov" by its outer dot, and the
# book spelling ".i,ov" matches it exactly, but ".i.ov" in the same
# group matches nothing of its own. It must be reported missing and the
# group must get no entry, so validation fails instead of linking
# ".i.ov" to Job through its group mate. Bare "y" in the same input is
# the positive control.
Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  pre = File.join(build, 'cll_preglossary.xml')

  [%w[i,ov .i.ov], %w[.i,ov .i.ov]].each do |mate, stray|
    File.write(pre, <<~XML)
      <?xml version="1.0"?>
      <book><para><valsi>#{mate}</valsi><valsi>#{stray}</valsi><valsi>y</valsi></para></book>
    XML
    stdout, stderr, status = run_generator(scripts, build)
    check.(status.success?, "mixed-group glossary (#{mate}) failed\n#{stderr}")
    next unless status.success?
    by_id = entry_map(stdout).map { |id, term, defn| [id, [term, defn]] }.to_h
    check.(by_id['valsi-y'] == ['.y.', 'hesitation noise'], "control y entry is #{by_id['valsi-y'].inspect}")
    check.(!by_id.key?('valsi-i_ov'), "\"#{stray}\" took the entry of the name .i,ov through \"#{mate}\": #{by_id['valsi-i_ov'].inspect}")
    check.(stderr.include?('NO JBOVLASTE DEFINITION FOUND FOR WORD ".i.ov"'), "\"#{stray}\" was not reported missing beside \"#{mate}\"")
    check.(stderr.include?('share the ID "valsi-i_ov"'), 'the valsi-i_ov group conflict is silent')
    check.(!stderr.include?('glossary: ".i.ov" uses the dictionary spelling'), "\".i.ov\" still claims a dictionary spelling beside \"#{mate}\"")
  end
end

# Cmavo-list cells: a cell spelling without an entry of its own must not
# join a slug group and remove a body word's entry. Here the "nahe" cell
# shares the ID valsi-nahe with the body word "na'e", which the staged
# dictionary defines. The cell word is dropped before grouping, so the
# "na'e" entry survives; the preprocessed book leaves the cell plain and
# reports it instead. The "klama" gismu cells have an entry of their own
# and produce one with no body word, and the ".y." cell joins the body
# "y" as before.
Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  File.write(File.join(build, 'cll_preglossary.xml'), <<~XML)
    <?xml version="1.0"?>
    <book>
      <para><valsi>na'e</valsi><valsi>y</valsi></para>
      <cmavo-list>
        <cmavo-entry><cmavo>nahe</cmavo><gismu>klama</gismu></cmavo-entry>
        <cmavo-entry><cmavo>.y.</cmavo><gismu>klama</gismu></cmavo-entry>
      </cmavo-list>
    </book>
  XML

  stdout, stderr, status = run_generator(scripts, build)
  check.(status.success?, "cell-word glossary failed\n#{stderr}")
  if status.success?
    by_id = entry_map(stdout).map { |id, term, defn| [id, [term, defn]] }.to_h
    check.(by_id['valsi-nahe'] == ["na'e", 'other than'], "the nahe cell removed na'e's entry: #{by_id['valsi-nahe'].inspect}")
    check.(!stderr.include?('share the ID "valsi-nahe"'), 'the valsi-nahe group conflict is back')
    check.(by_id['valsi-klama'] == ['klama', 'to come or go'], "a cell word with an entry produced none: #{by_id['valsi-klama'].inspect}")
    check.(by_id['valsi-y'] == ['.y.', 'hesitation noise'], "the .y. cell stopped joining y: #{by_id['valsi-y'].inspect}")
  end
end

# A <valsi> wrapped in a table cell is a cell spelling, not body prose:
# a wrapped spelling without an entry of its own must not join a slug
# group and remove a body word's entry either. Here the wrapped "nahe"
# shares the ID valsi-nahe with the body word "na'e", which the staged
# dictionary defines. The entry survives with the "na'e" term and no
# group conflict; a wrapped "klama", which has an entry of its own,
# still produces one.
Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  File.write(File.join(build, 'cll_preglossary.xml'), <<~XML)
    <?xml version="1.0"?>
    <book>
      <para><valsi>na'e</valsi></para>
      <cmavo-list>
        <cmavo-entry><cmavo><valsi>nahe</valsi></cmavo><gismu>ui</gismu></cmavo-entry>
        <cmavo-entry><cmavo><valsi>klama</valsi></cmavo><gismu>y</gismu></cmavo-entry>
      </cmavo-list>
    </book>
  XML

  stdout, stderr, status = run_generator(scripts, build)
  check.(status.success?, "wrapped-word glossary failed\n#{stderr}")
  if status.success?
    by_id = entry_map(stdout).map { |id, term, defn| [id, [term, defn]] }.to_h
    check.(by_id['valsi-nahe'] == ["na'e", 'other than'], "the wrapped nahe removed na'e's entry: #{by_id['valsi-nahe'].inspect}")
    check.(!stderr.include?('share the ID "valsi-nahe"'), 'the valsi-nahe group conflict is back')
    check.(by_id['valsi-klama'] == ['klama', 'to come or go'], "a wrapped cell word with an entry produced none: #{by_id['valsi-klama'].inspect}")
  end
end

# A wrapped cell spelling counts its visible text only, as the
# preprocessor does: hidden text inside the <valsi> must not join the
# slug. Here "klama" appears only inside a wrapped phrase cell with a
# display-none letter (the cell as a whole names no word), so without
# the visible-text rule its entry would vanish under "klamax".
Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  File.write(File.join(build, 'cll_preglossary.xml'), <<~XML)
    <?xml version="1.0"?>
    <book>
      <cmavo-list>
        <cmavo-entry><cmavo>tense+ <valsi>klama<phrase role="display-none">x</phrase></valsi></cmavo><gismu>y</gismu></cmavo-entry>
      </cmavo-list>
    </book>
  XML

  stdout, stderr, status = run_generator(scripts, build)
  check.(status.success?, "hidden-text cell-word glossary failed\n#{stderr}")
  if status.success?
    by_id = entry_map(stdout).map { |id, term, defn| [id, [term, defn]] }.to_h
    check.(by_id['valsi-klama'] == ['klama', 'to come or go'], "hidden text removed klama's entry: #{by_id['valsi-klama'].inspect}")
    check.(!stderr.include?('klamax'), 'hidden text leaked into the glossary')
  end
end

# Only a <cmavo> or <gismu> whose parent is a <cmavo-entry> counts as a
# table cell. A wrapped spelling elsewhere, such as in an example, is
# body prose: without an entry of its own it sinks the shared group
# loudly instead of silently taking over another word's entry.
Dir.mktmpdir do |dir|
  scripts = stage_generator(repo, dir)
  build = File.join(dir, 'build')
  FileUtils.mkdir_p(build)
  File.write(File.join(build, 'cll_preglossary.xml'), <<~XML)
    <?xml version="1.0"?>
    <book>
      <para><valsi>na'e</valsi></para>
      <example><para>see <cmavo><valsi>nahe</valsi></cmavo> here</para></example>
    </book>
  XML

  stdout, stderr, status = run_generator(scripts, build)
  check.(status.success?, "example-wrapped glossary failed\n#{stderr}")
  if status.success?
    by_id = entry_map(stdout).map { |id, term, defn| [id, [term, defn]] }.to_h
    check.(by_id['valsi-nahe'].nil?, "an example-wrapped spelling kept na'e's entry quiet: #{by_id['valsi-nahe'].inspect}")
    check.(stderr.include?('share the ID "valsi-nahe"'), 'the example-wrapped conflict is silent')
  end
end

if failures.empty?
  puts 'test-generate-glossary: cache key and glossary IDs are stable'
else
  puts 'test-generate-glossary: FAIL'
  failures.each { |failure| puts "  #{failure}" }
  exit 1
end
