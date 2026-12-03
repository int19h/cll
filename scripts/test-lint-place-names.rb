require 'minitest/autorun'
require 'open3'
require 'tempfile'

class PlaceNamesTest < Minitest::Test
  LINTER = File.join(__dir__, 'lint-place-names.rb')
  SUBSCRIPT = 'x<subscript>2</subscript>'

  def lint(source)
    Tempfile.create(['places', '.xml']) do |file|
      file.write("<chapter>#{source}</chapter>")
      file.flush
      Open3.capture3(RbConfig.ruby, LINTER, file.path)
    end
  end

  def test_explicit_math_is_exempt
    _, errors, status = lint(<<~XML)
      <dbmath>#{SUBSCRIPT}</dbmath>
      <para><dbinlinemath>#{SUBSCRIPT}</dbinlinemath></para>
      <mmlmath>#{SUBSCRIPT}</mmlmath>
      <mmlinlinemath>#{SUBSCRIPT}</mmlinlinemath>
      <equation><mathphrase><emphasis>#{SUBSCRIPT}</emphasis></mathphrase></equation>
      <informalequation><math xmlns="http://www.w3.org/1998/Math/MathML">#{SUBSCRIPT}</math></informalequation>
      <inlineequation><mathphrase>#{SUBSCRIPT}</mathphrase></inlineequation>
    XML
    assert status.success?, errors
  end

  def test_prose_definitions_and_glosses_still_need_place_markup
    _, errors, status = lint(<<~XML)
      <para>#{SUBSCRIPT} goes.</para>
      <definition><content>#{SUBSCRIPT} goes.</content></definition>
      <interlinear-gloss><gloss>[#{SUBSCRIPT}=] go</gloss></interlinear-gloss>
      <equation><title>The #{SUBSCRIPT} place</title><mathphrase>#{SUBSCRIPT}</mathphrase></equation>
      <informalequation><mathphrase>#{SUBSCRIPT}</mathphrase><caption>The #{SUBSCRIPT} place</caption></informalequation>
      <para><place>2</place></para>
    XML
    refute status.success?
    assert_equal [1, 2, 3, 4, 5], errors.scan(/places[^:]*:(\d+): write <place>x2<\/place>/).flatten.map(&:to_i)
    assert_includes errors, '<place> needs a full place name'
  end
end
