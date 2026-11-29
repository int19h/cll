require_relative 'lint-mathml-tokens'

source = <<~XML
  <chapter xmlns:m="http://www.w3.org/1998/Math/MathML">
    <mmlmath><mo> &#x2d; </mo><mo>&apos;</mo><mo>*</mo></mmlmath>
    <m:math><m:mn>-2</m:mn><m:mi>’</m:mi></m:math>
    <mmlmath><mi>x</mi><mo>−</mo><mi>y</mi><mo>′</mo><mo>∗</mo><mo>&InvisibleTimes;</mo><mo>/</mo><mo>+</mo></mmlmath>
    <mmlinlinemath><mi>da'a</mi><mo>&gt;</mo><mn>2</mn></mmlinlinemath>
    <para>An asterisk (*) and a hyphen (-).</para>
    <!-- <mo>-</mo> -->
    <mmlmath><mo>if da'a</mo><mo>if da’a</mo><mo>&apos;′</mo></mmlmath>
    <mmlmath><mrow><mspace width="1em"/><mo>±</mo><mi>x</mi></mrow></mmlmath>
    <mmlmath><mo form="prefix" lspace="0" rspace="0">−</mo><mi>b</mi><mo>−</mo><mn>2</mn></mmlmath>
  </chapter>
XML
errors = MathMLTokens.errors(source, 'math.xml')
expected = [
  %q{math.xml:2: <mo> uses "-", use "−" instead},
  %q{math.xml:2: <mo> uses "'", use "′" instead},
  %q{math.xml:2: <mo> uses "*", use "∗" instead},
  %q{math.xml:3: <mn> uses "-", use "−" instead},
  %q{math.xml:3: <mi> uses "’", use "′" instead},
  %q{math.xml:8: <mo> uses "'", use "′" instead},
  %q{math.xml:9: mark the unary ± with form="prefix" lspace="0" rspace="0"}
]
abort "Unexpected lint results:\n#{errors.join("\n")}" unless errors == expected

%w[− + ± ∓].each do |sign|
  bare = "<mo>#{sign}</mo>"
  marked = %(<mo form="prefix" lspace="0" rspace="0">#{sign}</mo>)
  [
    '%s<mo>(</mo><mi>x</mi><mo>)</mo>',
    '<mi>y</mi><mo>=</mo>%s<mi>x</mi>',
    '<mi>y</mi><mo>∗</mo>%s<mi>x</mi>',
    '<mo>(</mo>%s<mi>x</mi><mo>)</mo>',
    '<mo>|</mo>%s<mi>x</mi><mo>|</mo>',
    '<mi>y</mi><mstyle><mo>=</mo></mstyle><mrow>%s</mrow><mi>x</mi>'
  ].each do |row|
    errors = MathMLTokens.errors("<math>#{row % bare}</math>", 'unary.xml')
    abort "Missing unary diagnostic for #{row % bare}" unless errors.one? && errors.first.include?("unary #{sign}")
    errors = MathMLTokens.errors("<math>#{row % marked}</math>", 'unary.xml')
    abort errors.join("\n") unless errors.empty?
  end
  [
    '<mi>y</mi>%s<mi>x</mi>',
    '<mo>(</mo><mi>y</mi><mo>)</mo>%s<mi>x</mi>',
    '<mi>y</mi><mo>!</mo>%s<mi>x</mi>',
    '<mo>|</mo><mi>y</mi><mo>|</mo>%s<mi>x</mi>',
    '<mi>y</mi><mo form="postfix">…</mo>%s<mi>x</mi>'
  ].each do |row|
    errors = MathMLTokens.errors("<math>#{row % bare}</math>", 'binary.xml')
    abort errors.join("\n") unless errors.empty?
  end
end
puts 'MathML token lint passed'
