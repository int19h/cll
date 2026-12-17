#!/usr/bin/env ruby
# frozen_string_literal: true

require 'minitest/autorun'
require 'nokogiri'
require 'tmpdir'
require_relative 'html_example_audio'

class HtmlExampleAudioTest < Minitest::Test
  def page(body)
    Nokogiri::XML(<<~HTML) { |config| config.strict.nonet }
      <html xmlns="http://www.w3.org/1999/xhtml">
        <head><title>T</title></head>
        <body>#{body}</body>
      </html>
    HTML
  end

  def interlinear_example(label, jbo, classes: 'example interlinear-gloss-example', id: nil, gloss: 'gloss', natlang: nil)
    cells = jbo.split.map { |word| "<td>#{word}</td>" }.join
    nat = natlang ? %(<div class="informaltable"><table class="interlinear-gloss"><tr class="para"><td colspan="1"><p class="natlang">#{natlang}</p></td></tr></table></div>) : ''
    %(<div class="#{classes}"#{id ? %( id="#{id}") : ''}>) +
      %(<div class="example-title">#{label}<span id="a"></span></div>) +
      %(<div class="example-contents"><div class="informaltable"><table class="interlinear-gloss">) +
      %(<tr class="jbo" lang="jbo" xml:lang="jbo">#{cells}</tr>) +
      %(<tr class="gloss"><td>#{gloss}</td></tr></table></div>#{nat}</div></div>)
  end

  def pronunciation_example(label, lines, id:)
    items = lines.map { |line| %(<li class="listitem"><p lang="jbo" xml:lang="jbo" class="pronunciation-jbo">#{line}</p></li>) }.join
    %(<div class="pronunciation-example example" id="#{id}">) +
      %(<div class="example-title">#{label}<span id="a"></span></div>) +
      %(<div class="pronunciation-example example-contents"><div class="itemizedlist"><ul class="itemizedlist">#{items}</ul></div></div></div>)
  end

  def marks(body, recordings, table: nil)
    Dir.mktmpdir do |folder|
      recordings.each { |name| File.write(File.join(folder, name), '') }
      document = page(body)
      count = table ? HtmlExampleAudio.mark!(document, folder: folder, table: table) : HtmlExampleAudio.mark!(document, folder: folder)
      [count, document.css('div').select { |div| div['data-audio'] }.map { |div| [div['id'], div['data-audio']] }]
    end
  end

  def test_keys_by_xml_id_when_number_and_recording_disagree
    # example-random-id-ULHn is recorded in 6.65.ogg ("doi .djan.") and moved to
    # a different printed number (6.60). Even when 6.60.ogg also exists on disk,
    # the example must get 6.65.ogg, and an unmapped example numbered 6.60 must
    # get no recording.
    body = interlinear_example("Example\u00a06.60.\u00a0", 'doi .djan.', id: 'example-random-id-ULHn') +
           interlinear_example('Example 6.60.', 'mi klama lo zarci', id: 'unmapped-example')
    count, marked = marks(body, %w[6.60.ogg 6.65.ogg])
    assert_equal 1, count
    assert_equal [%w[example-random-id-ULHn 6.65.ogg]], marked
  end

  def test_omits_mark_when_example_text_changed
    # All three IDs have recordings in scripts/example-recordings.tsv, but each
    # example's Lojban text differs from the recorded source text:
    # - example-random-id-hrtj (1.1.ogg): "mi klama le zarci" -> "lo"
    # - example-random-id-PutX (6.7.ogg): "le nanmu cu ninmu" -> "le mlatu cu gerku"
    # - example-random-id-gr7Y (6.42.ogg): "ci lo [ro] gerku cu blabi" -> dropped "ro"
    body = interlinear_example('Example 1.1.', 'mi klama lo zarci', id: 'example-random-id-hrtj') +
           interlinear_example('Example 6.8.', 'le mlatu cu gerku', id: 'example-random-id-PutX') +
           interlinear_example('Example 6.40.', 'ci lo gerku cu blabi', id: 'example-random-id-gr7Y')
    count, marked = marks(body, %w[1.1.ogg 6.7.ogg 6.8.ogg 6.40.ogg 6.42.ogg])
    assert_equal 0, count
    assert_empty marked
  end

  def test_rejects_changed_pronunciation_comma_in_example_3_4
    # A1: 3.6.ogg recorded example-random-id-RxtI with the old reading
    # ".meiin." / ".mei,in." ("May Een"). The book now teaches ".meiin." /
    # ".me,iin." ("Meh Yeen") and warns against "May Een".
    changed = pronunciation_example('Example 3.4.', %w[.meiin. .me,iin.], id: 'example-random-id-RxtI')
    count, marked = marks(changed, %w[3.4.ogg 3.6.ogg 3.7.ogg])
    assert_equal 0, count
    assert_empty marked

    # The original reading still matches 3.6.ogg.
    original = pronunciation_example('Example 3.6.', %w[.meiin. .mei,in.], id: 'example-random-id-RxtI')
    count_orig, marked_orig = marks(original, %w[3.6.ogg])
    assert_equal 1, count_orig
    assert_equal [%w[example-random-id-RxtI 3.6.ogg]], marked_orig
  end

  def test_allows_ordinary_silent_comma_change
    # Positive control: silent syllable-comma repositions in ordinary brivla
    # examples (4.40 and 4.46) keep their buttons.
    body = +''
    body << %(<div class="lujvo-example example" id="example-random-id-qJeE"><div class="example-title">Example 4.40.</div>) +
            %(<div class="example-contents"><div class="informaltable"><table class="lujvo-making">) +
            %(<tr lang="jbo"><td><p class="jbo" lang="jbo">kul,nr,farsi zei lolgai</p></td></tr></table></div></div></div>)
    body << %(<div class="lojbanization-example example" id="example-random-id-ufin"><div class="example-title">Example 4.46.</div>) +
            %(<div class="example-contents"><div class="informaltable"><table class="lojbanization">) +
            %(<tr class="jbo"><td><p class="jbo">spageti <span class="comment">(Lojbanize)</span></p></td></tr>) +
            %(<tr class="jbo"><td><p class="jbo">cid,jr,spageti <span class="comment">(prefix long rafsi)</span></p></td></tr>) +
            %(<tr class="jbo"><td><p class="jbo">djar,spageti <span class="comment">(prefix short rafsi)</span></p></td></tr>) +
            %(</table></div></div></div>)
    count, marked = marks(body, %w[4.40.ogg 4.46.ogg])
    assert_equal 2, count
    assert_equal [%w[example-random-id-qJeE 4.40.ogg], %w[example-random-id-ufin 4.46.ogg]], marked
  end

  def test_keeps_button_when_redundant_guide_removed_in_reviewed_pronunciation_examples
    # A2: each of these four recordings says the base word once while the old
    # text listed two syllabication guides. Dropping a redundant guide keeps
    # the button.
    body = pronunciation_example('Example 3.19.', %w[sairgoi sair,goi], id: 'example-random-id-WHAV') +
           pronunciation_example('Example 3.20.', %w[klezba kle,zba], id: 'example-random-id-nK5r') +
           pronunciation_example('Example 3.26.', %w[bisydja BI,sy,dja], id: 'example-random-id-hNb7') +
           pronunciation_example('Example 3.27.', %w[da'udja da'U,dja], id: 'example-random-id-5g4j')
    count, marked = marks(body, %w[3.21.ogg 3.22.ogg 3.28.ogg 3.29.ogg])
    assert_equal 4, count
    assert_equal [
      %w[example-random-id-WHAV 3.21.ogg],
      %w[example-random-id-nK5r 3.22.ogg],
      %w[example-random-id-hNb7 3.28.ogg],
      %w[example-random-id-5g4j 3.29.ogg],
    ], marked

    # A new/unseen guide on a reviewed example, a changed base word, or a
    # dropped line on an unreviewed pronunciation example must still fail.
    bad = pronunciation_example('Example 3.19.', %w[sairgoi sa,ir,goi], id: 'example-random-id-WHAV') +
          pronunciation_example('Example 3.20.', %w[klezbo kle,zba], id: 'example-random-id-nK5r') +
          pronunciation_example('Example 3.28.', ["e'u bridi", "e'u BRI,di", "E'u BRI,di"], id: 'example-random-id-Ki4a')
    count_bad, marked_bad = marks(bad, %w[3.21.ogg 3.22.ogg 3.30.ogg])
    assert_equal 0, count_bad
    assert_empty marked_bad
  end

  def test_drops_button_when_spoken_word_or_repeated_word_is_removed
    table = {
      'spoken' => HtmlExampleAudio::Entry.new(
        file: '1.1.ogg', id: 'spoken', source_number: '1.1', kind: 'jbo', source_text: 'mi klama le zarci'
      ),
      'repeated' => HtmlExampleAudio::Entry.new(
        file: '2.1.ogg', id: 'repeated', source_number: '2.1', kind: 'jbo', source_text: 'broda broda'
      ),
    }
    body = interlinear_example('Example 1.1.', 'mi klama', id: 'spoken') +
           interlinear_example('Example 2.1.', 'broda', id: 'repeated')
    count, marked = marks(body, %w[1.1.ogg 2.1.ogg], table: table)
    assert_equal 0, count
    assert_empty marked
  end

  def test_strict_normalization_allows_typography_and_rejects_sound_or_stress_changes
    table = {
      'dots' => HtmlExampleAudio::Entry.new(file: '2.32.ogg', id: 'dots', source_number: '2.32', kind: 'jbo', source_text: 'mi cu sutra klama la meris.'),
      'comma' => HtmlExampleAudio::Entry.new(file: '4.40.ogg', id: 'comma', source_number: '4.40', kind: 'jbo', source_text: 'kulnr,farsi zei lolgai'),
      'dash' => HtmlExampleAudio::Entry.new(file: '7.5.ogg', id: 'dash', source_number: '7.5', kind: 'jbo', source_text: "mi'e .djan. doi .frank. mi cusku lu mi bajra li'u -- do"),
      'apostrophe' => HtmlExampleAudio::Entry.new(file: '4.55.ogg', id: 'apostrophe', source_number: '4.55', kind: 'jbo', source_text: 'bang,r,kore,a'),
      'stress' => HtmlExampleAudio::Entry.new(file: '4.8.ogg', id: 'stress', source_number: '4.8', kind: 'pronunciation', source_text: 'le RE. NANmu'),
    }
    body = interlinear_example('Example 2.32.', 'mi cu sutra klama la .meris.', id: 'dots') +
           interlinear_example('Example 4.40.', 'kul,nr,farsi zei lolgai', id: 'comma') +
           interlinear_example('Example 7.5.', "mi'e .djan. doi .frank. mi cusku lu mi bajra li'u - do", id: 'dash') +
           interlinear_example('Example 4.55.', "bangrkore'a", id: 'apostrophe') +
           pronunciation_example('Example 4.8.', ['le re NANmu'], id: 'stress')
    count, marked = marks(body, %w[2.32.ogg 4.40.ogg 7.5.ogg 4.55.ogg 4.8.ogg], table: table)
    assert_equal 3, count
    assert_equal [%w[dots 2.32.ogg], %w[comma 4.40.ogg], %w[dash 7.5.ogg]], marked
  end

  def test_extracts_all_example_shapes_and_ignores_comments_and_inline_gloss_phrases
    body = +''
    # lujvo-making (no class="jbo" on tr, only on p.jbo)
    body << %(<div class="lujvo-example example" id="example-random-id-v5YD"><div class="example-title">Example 4.23.</div>) +
            %(<div class="example-contents"><div class="informaltable"><table class="lujvo-making">) +
            %(<tr lang="jbo"><td><p class="jbo" lang="jbo">sampli</p></td></tr></table></div></div></div>)
    # lojbanization with English span.comment inside p.jbo
    body << %(<div class="lojbanization-example example" id="example-random-id-ufin"><div class="example-title">Example 4.46.</div>) +
            %(<div class="example-contents"><div class="informaltable"><table class="lojbanization">) +
            %(<tr class="jbo"><td><p class="jbo">spageti <span class="comment">(Lojbanize)</span></p></td></tr>) +
            %(<tr class="jbo"><td><p class="jbo">cid,jr,spageti <span class="comment">(prefix long rafsi)</span></p></td></tr>) +
            %(<tr class="jbo"><td><p class="jbo">djar,spageti <span class="comment">(prefix short rafsi)</span></p></td></tr>) +
            %(</table></div></div></div>)
    # pronunciation IPA
    body << %(<div class="pronunciation-example example" id="example-random-id-k2Kb"><div class="example-title">Example 3.14.</div>) +
            %(<div class="example-contents"><ul><li><p class="pronunciation-ipa">[boŋ gɪ ˈnan ba]</p></li></ul></div></div>)
    # direct jbophrase with an indexterm anchor
    body << %(<div class="interlinear-gloss-example example" id="example-random-id-GPcS"><div class="example-title">Example 2.25.</div>) +
            %(<div class="example-contents"><p class="jbophrase" lang="jbo"><a class="indexterm" id="idx1"></a>sutra tavla</p></div></div>)
    # inline foreignphrase inside gloss/natlang must not pollute the Lojban text
    body << interlinear_example(
      'Example 6.83.', "mi cusku lo'u li--mi le'u",
      id: 'example-random-id-UMDQ',
      gloss: 'I say <span class="foreignphrase">li mi</span>',
      natlang: 'I say <span class="foreignphrase">li mi</span>'
    )
    count, marked = marks(body, %w[4.23.ogg 4.46.ogg 3.16.ogg 2.25.ogg 6.88.ogg])
    assert_equal 5, count
    assert_equal [
      %w[example-random-id-v5YD 4.23.ogg],
      %w[example-random-id-ufin 4.46.ogg],
      %w[example-random-id-k2Kb 3.16.ogg],
      %w[example-random-id-GPcS 2.25.ogg],
      %w[example-random-id-UMDQ 6.88.ogg],
    ], marked
  end

  def test_ignores_other_titles_and_blocks
    body = interlinear_example('Table 6.65.', 'doi .djan.', id: 'example-random-id-ULHn') +
           interlinear_example('Example 6.65 and more', 'doi .djan.', id: 'example-random-id-ULHn') +
           interlinear_example('Example 6.65.2.', 'doi .djan.', id: 'example-random-id-ULHn') +
           %(<div class="informalexample" id="example-random-id-ULHn"><div class="example-title">Example 6.65.</div><div class="example-contents"><p class="jbophrase">doi .djan.</p></div></div>) +
           %(<div class="examples" id="example-random-id-ULHn"><div class="example-title">Example 6.65.</div><div class="example-contents"><p class="jbophrase">doi .djan.</p></div></div>)
    count, marked = marks(body, %w[6.65.ogg])
    assert_equal 0, count
    assert_empty marked
  end

  def test_leaves_the_text_alone
    document = page(interlinear_example('Example 5.1.', 'doi .djan.', id: 'example-random-id-ULHn'))
    before = document.at_css('body').text
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, '6.65.ogg'), '')
      HtmlExampleAudio.mark!(document, folder: folder)
    end
    assert_equal before, document.at_css('body').text
    assert_equal %w[class id data-audio], document.at_css('#example-random-id-ULHn').keys
  end

  def test_committed_table_matches_recording_files
    table = HtmlExampleAudio.load_table
    repo_root = File.expand_path('..', __dir__)
    disk_files = Dir.glob(File.join(repo_root, 'assets/media/examples/*.ogg')).map { |p| File.basename(p) }.sort
    table_files = table.values.map(&:file).sort
    assert_equal disk_files, table_files, 'scripts/example-recordings.tsv must cover every assets/media/examples/*.ogg file'
  end
end
