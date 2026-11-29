require_relative 'lint-mathml-tokens'

source = <<~XML
  <chapter xmlns:m="http://www.w3.org/1998/Math/MathML">
    <mmlmath><mo> &#x2d; </mo><mo>&apos;</mo><mo>*</mo></mmlmath>
    <m:math><m:mn>-2</m:mn><m:mi>’</m:mi></m:math>
    <mmlmath><mo>−</mo><mo>′</mo><mo>∗</mo><mo>&InvisibleTimes;</mo><mo>/</mo><mo>+</mo></mmlmath>
    <mmlinlinemath><mi>da'a</mi><mo>&gt;</mo><mn>2</mn></mmlinlinemath>
    <para>An asterisk (*) and a hyphen (-).</para>
    <!-- <mo>-</mo> -->
    <mmlmath><mo>if da'a</mo><mo>if da’a</mo><mo>&apos;′</mo></mmlmath>
  </chapter>
XML
errors = MathMLTokens.errors(source, 'math.xml')
expected = [
  %q{math.xml:2: <mo> uses "-", use "−" instead},
  %q{math.xml:2: <mo> uses "'", use "′" instead},
  %q{math.xml:2: <mo> uses "*", use "∗" instead},
  %q{math.xml:3: <mn> uses "-", use "−" instead},
  %q{math.xml:3: <mi> uses "’", use "′" instead},
  %q{math.xml:8: <mo> uses "'", use "′" instead}
]
abort "Unexpected lint results:\n#{errors.join("\n")}" unless errors == expected
puts 'MathML token lint passed'
