require 'minitest/autorun'
require 'open3'
require 'tempfile'

class SelmahoMarkupLintTest < Minitest::Test
  LINTER = File.join(__dir__, 'lint-selmaho-markup.rb')

  def lint(source)
    Tempfile.create(['selmaho', '.xml']) do |file|
      file.write("<chapter>#{source}</chapter>")
      file.flush
      Open3.capture3(RbConfig.ruby, LINTER, file.path)
    end
  end

  def test_valid_selmaho_and_cmavo_pass
    _, errors, status = lint(<<~XML)
      <cmavo-list>
        <cmavo-entry><cmavo>su'i</cmavo><selmaho>VUhU</selmaho><description>plus</description></cmavo-entry>
        <cmavo-entry><cmavo>pi'i</cmavo><selmaho>VUhU1</selmaho><description>times</description></cmavo-entry>
        <cmavo-entry><cmavo>zo'oi</cmavo><selmaho>ZOhOI*</selmaho><description>quote</description></cmavo-entry>
        <cmavo-entry><cmavo>na'ebo</cmavo><selmaho>NAhE+BO</selmaho><description>other than</description></cmavo-entry>
        <cmavo-entry><cmavo>lu'u</cmavo><selmaho>LAhE/NAhE+BO</selmaho><description>terminator</description></cmavo-entry>
        <cmavo-entry><cmavo>te'u</cmavo><selmaho>various</selmaho><description>terminator</description></cmavo-entry>
        <cmavo-entry><cmavo>vau</cmavo><selmaho>(none)</selmaho><description>terminator</description></cmavo-entry>
        <cmavo-entry><cmavo>.i</cmavo><selmaho>I</selmaho><description>sentence</description></cmavo-entry>
        <cmavo-entry><cmavo><valsi>pi</valsi><valsi>no'o</valsi></cmavo><selmaho>PA+PA</selmaho><description>portion</description></cmavo-entry>
      </cmavo-list>
      <interlinear-gloss-itemized>
        <jbo><cmavo>.i</cmavo></jbo>
        <gloss><cmavo>I</cmavo></gloss>
      </interlinear-gloss-itemized>
    XML
    assert status.success?, errors
  end

  def test_rejects_cmavo_and_malformed_text_inside_selmaho
    _, errors, status = lint(<<~XML)
      <cmavo-list>
        <cmavo-entry><selmaho>su'i</selmaho><description>plus</description></cmavo-entry>
        <cmavo-entry><selmaho>gei</selmaho><description>scientific notation</description></cmavo-entry>
        <cmavo-entry><selmaho>VUhU12</selmaho><description>two digits</description></cmavo-entry>
        <cmavo-entry><selmaho>hA</selmaho><description>leading h</description></cmavo-entry>
        <cmavo-entry><selmaho>PA+</selmaho><description>dangling plus</description></cmavo-entry>
        <cmavo-entry><selmaho><valsi>VUhU</valsi></selmaho><description>nested element</description></cmavo-entry>
        <cmavo-entry><selmaho></selmaho><description>empty</description></cmavo-entry>
      </cmavo-list>
    XML
    refute status.success?
    %w["su'i" "gei" "VUhU12" "hA" "PA+" "VUhU" ""].each do |bad|
      assert_includes errors, "<selmaho> holds #{bad}"
    end
  end

  def test_rejects_selmaho_inside_cmavo
    _, errors, status = lint(<<~XML)
      <cmavo-list>
        <cmavo-entry><cmavo>VUhU</cmavo><description>operators</description></cmavo-entry>
        <cmavo-entry><cmavo>NAhE+BO</cmavo><description>compound</description></cmavo-entry>
        <cmavo-entry><cmavo>UI*</cmavo><description>experimental</description></cmavo-entry>
        <cmavo-entry><cmavo><valsi>PA</valsi></cmavo><description>wrapped</description></cmavo-entry>
        <cmavo-entry><cmavo>[VUhU]</cmavo><description>bracketed</description></cmavo-entry>
      </cmavo-list>
      <interlinear-gloss-itemized>
        <jbo><cmavo>I</cmavo></jbo>
      </interlinear-gloss-itemized>
    XML
    refute status.success?
    %w["VUhU" "NAhE+BO" "UI*" "PA" "[VUhU]" "I"].each do |bad|
      assert_includes errors, "<cmavo> holds selma'o name #{bad}"
    end
  end
end
