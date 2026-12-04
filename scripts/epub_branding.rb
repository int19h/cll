#!/usr/bin/env ruby
# Branding for the ePub, taken from .env so that no template names the book.
#
#   epub_branding.rb fill  < template > file   replaces REPLACETITLE,
#                                              REPLACEFILEAS, REPLACEPUBLISHER,
#                                              REPLACEREVISER
#   epub_branding.rb cover > cover.svg         writes a plain cover image
#
# The values come from the environment variables TITLE, LOJBAN_TITLE, PUBLISHER, REVISER,
# and AUTHOR. scripts/build_epub.sh reads all but AUTHOR from .env, like
# scripts/merge.sh does for the title page.

require "open3"
require "strscan"

def xml_escape(s)
  s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;")
end

def need(name)
  v = ENV[name].to_s.strip
  abort "epub_branding.rb: #{name} is empty" if v.empty?
  v
end

# "The Contemporary Lojban Language" -> "Contemporary Lojban Language, The"
def file_as(title)
  m = title.match(/\A(The|A|An) (.+)\z/)
  m ? "#{m[2]}, #{m[1]}" : title
end

# Greedy word wrap for the cover.
def wrap(text, width)
  lines = [""]
  text.split(/\s+/).each do |w|
    if lines.last.empty?
      lines[-1] = w
    elsif lines.last.length + 1 + w.length <= width
      lines[-1] += " " + w
    else
      lines << w
    end
  end
  lines
end

def text_lines(lines, y, step, size, extra = "")
  lines.each_with_index.map do |line, i|
    %(  <text x="#{COVER_WIDTH / 2}" y="#{y + i * step}" font-size="#{size}"#{extra}>#{xml_escape(line)}</text>)
  end
end

# Cover branding supports only native words (cmavo, gismu and lujvo).
# It does not detect borrowings. See chapters/03.xml for radicals and glides.
# Use dedicated diphthong glyphs because librsvg disables standard ligatures.
# https://jackhumbert.github.io/zbalermorna/unicode/
ZLM_CONSONANTS = "ptkflscmxbdgvrzjn"
ZLM_BASES = ZLM_CONSONANTS.chars.zip(
  (0xED80..0xED88).to_a + (0xED90..0xED97).to_a
).to_h.merge("." => 0xED89, "'" => 0xED8A, "i" => 0xEDAA, "u" => 0xEDAB).freeze
ZLM_MARKS = %w[a e i o u y ai ei oi au].zip(0xEDA0..0xEDA9).to_h.freeze

def unsupported_zbalermorna_word(word, reason)
  abort "epub_branding.rb: unsupported Zbalermorna cover word: #{word} (#{reason}). " \
    "The cover encoder supports only native words (cmavo, gismu and lujvo) and does not detect borrowings."
end

def zbalermorna(title)
  title.split.map do |word|
    unsupported_zbalermorna_word(word, "written commas are unsupported") if word.include?(",")
    if word.match?(/[^.]\.+[^.]/)
      unsupported_zbalermorna_word(word, "put a space between words separated by a period")
    end
    if word.match?(/(?<![aeiouy])'|'(?![aeiouy])/)
      unsupported_zbalermorna_word(word, "an apostrophe must be between vowels")
    end
    if word.match?(/[#{ZLM_CONSONANTS}]\.*\z/)
      unsupported_zbalermorna_word(word, "words ending in a consonant are unsupported")
    end
    if word.match?(/[#{ZLM_CONSONANTS}'][iu][aeiouy]/)
      unsupported_zbalermorna_word(word, "a glide cannot follow a consonant or apostrophe")
    end

    # A leading glide needs no pause radical. Other vowel onsets use one
    # whether or not the Latin spelling includes the period.
    spelling = word.sub(/\A\.(?=[iu][aeiouy])/, "")
    spelling = ".#{spelling}" if spelling.match?(/\A(?![iu][aeiouy])[aeiouy]/)
    letters = StringScanner.new(spelling)
    codepoints = []
    until letters.eos?
      radical = letters.scan(/[#{ZLM_CONSONANTS}.']|[iu](?=[aeiouy])/)
      unsupported_zbalermorna_word(word, "expected a radical") unless radical
      codepoints << ZLM_BASES.fetch(radical)
      vowel = letters.scan(/ai|ei|oi|au|[aeoy]|[iu](?![aeiouy])/)
      codepoints << ZLM_MARKS.fetch(vowel) if vowel
    end
    codepoints.pack("U*")
  end.join(" ")
end

COVER_WIDTH = 1600
COVER_HEIGHT = 2500
TITLE_LINE_STEP = 180
BACKGROUND = "#3f9b0b"   # grass green
OUTLINE = "#1f4d06"      # separates the white shapes of the logo

def cover_svg(title, body)
  <<~SVG
    <?xml version="1.0" encoding="UTF-8"?>
    <svg xmlns="http://www.w3.org/2000/svg" version="1.1" width="#{COVER_WIDTH}" height="#{COVER_HEIGHT}" viewBox="0 0 #{COVER_WIDTH} #{COVER_HEIGHT}">
      <title>#{xml_escape(title)}</title>
      #{body}
    </svg>
  SVG
end

def cover_ink(block, below)
  fonts = ENV.fetch("FONTCONFIG_FILE") { File.expand_path("../epub/cover-fonts.conf", __dir__) }
  above = -COVER_HEIGHT
  dimensions = [above, below].map do |anchor|
    # Export the ink of the block plus a reference square. A square above
    # the ink makes the height give its bottom, and one below gives its top.
    probe = %(<g id="measure">#{block}<rect x="#{COVER_WIDTH / 2}" y="#{anchor}" width="1" height="1"/></g>)
    output, error, status = Open3.capture3({"FONTCONFIG_FILE" => fonts},
      "rsvg-convert", "--format", "svg", "--export-id", "measure", stdin_data: cover_svg("", probe))
    box = output[/viewBox="([^"]+)"/, 1]
    abort "epub_branding.rb: could not measure cover ink: #{error}" unless status.success? && box
    box.split.map(&:to_f).last(2)
  end
  upper, lower = dimensions
  [below + 1 - lower[1], above + upper[1], [upper[0], lower[0]].max]
rescue Errno::ENOENT
  abort "epub_branding.rb: the cover needs rsvg-convert to measure its blocks"
end

def arrange_cover(blocks, title_lines)
  extents = blocks.map { |block| cover_ink(block, COVER_HEIGHT + title_lines * TITLE_LINE_STEP) }
  ink_height = extents.sum { |top, bottom, _| bottom - top }
  max_width = extents.map(&:last).max
  minimum_gap = COVER_HEIGHT * 0.075
  gap_count = blocks.length + 1
  scale = [1.0, COVER_WIDTH * 0.9 / max_width, (COVER_HEIGHT - gap_count * minimum_gap) / ink_height].min
  gap = (COVER_HEIGHT - scale * ink_height) / gap_count
  y = gap
  x = COVER_WIDTH / 2.0 * (1 - scale)
  blocks.zip(extents).map do |block, (top, bottom, _)|
    translated_y = y - scale * top
    y += scale * (bottom - top) + gap
    %(<g transform="translate(#{x} #{translated_y}) scale(#{scale})">#{block}</g>)
  end.join("\n")
end

# The Lojban logo, as on the cover of the first edition: two linked rings over
# a cross of four arrows, in white. The drawing is centered on (cx, cy), and
# the logo is about 330 by 210 units before scaling. The left ring lies over
# the right one at the top crossing, and under it at the bottom crossing.
def logo(cx, cy, scale)
  l, v, w, h, k = 162, 100, 7, 20, 30   # arm lengths, shaft, head width, head length
  pts = [[w, -w], [w, -(v - k)], [h, -(v - k)], [0, -v], [-h, -(v - k)], [-w, -(v - k)],
         [-w, -w], [-(l - k), -w], [-(l - k), -h], [-l, 0], [-(l - k), h], [-(l - k), w],
         [-w, w], [-w, v - k], [-h, v - k], [0, v], [h, v - k], [w, v - k],
         [w, w], [l - k, w], [l - k, h], [l, 0], [l - k, -h], [l - k, -w]]
  cross = pts.map { |x, y| "#{x},#{y}" }.join(" ")
  r, d = 57, 37.5                       # ring radius, half the distance of the centers
  ring = lambda do |x, extra = ""|
    %(<circle cx="#{x}" cy="0" r="#{r}" fill="none" stroke="#{OUTLINE}" stroke-width="20"#{extra}/>) +
      %(<circle cx="#{x}" cy="0" r="#{r}" fill="none" stroke="#ffffff" stroke-width="13"#{extra}/>)
  end
  <<~LOGO.chomp
    <g transform="translate(#{cx} #{cy}) scale(#{scale})">
        <clipPath id="lower-half"><rect x="-200" y="20" width="400" height="200"/></clipPath>
        <polygon points="#{cross}" fill="#ffffff" stroke="#{OUTLINE}" stroke-width="4" stroke-linejoin="miter"/>
        #{ring.call(d)}
        #{ring.call(-d)}
        #{ring.call(d, ' clip-path="url(#lower-half)"')}
      </g>
  LOGO
end

case ARGV[0]
when "fill"
  title = need("TITLE")
  out = STDIN.read
  out = out.gsub("REPLACETITLE", xml_escape(title))
           .gsub("REPLACEFILEAS", xml_escape(file_as(title)))
           .gsub("REPLACEPUBLISHER") { xml_escape([need("PUBLISHER"), ENV["PUBLISHER_DISCLAIMER"].to_s.strip].reject(&:empty?).join(" ")) }
           .gsub("REPLACEREVISER", xml_escape(need("REVISER")))
           .gsub("REPLACEVERSION") { xml_escape(need("RELEASEINFO")) }
  print out
when "cover"
  title = need("TITLE")
  lines = wrap(title, 12)
  lojban_title = zbalermorna(need("LOJBAN_TITLE"))
  credits = text_lines(["by"], 0, 0, 80, ' font-style="italic" font-weight="bold"')
  credits += text_lines([need("AUTHOR")], 110, 0, 90, ' font-style="italic" font-weight="bold"')
  credits += text_lines(["revised by #{need("REVISER")}"], 230, 0, 70, ' font-style="italic"')
  text_blocks = [
    text_lines([lojban_title], 0, 0, 147, ' font-family="Vrude" xml:lang="jbo"'),
    text_lines(lines, 0, TITLE_LINE_STEP, 150, ' font-weight="bold"'),
    credits,
  ].map do |block|
    %(<g fill="#ffffff" font-family="Linux Libertine O" text-anchor="middle">#{block.join("\n")}</g>)
  end
  blocks = text_blocks << logo(COVER_WIDTH / 2, 0, 1.5)
  background = %(<rect width="#{COVER_WIDTH}" height="#{COVER_HEIGHT}" fill="#{BACKGROUND}"/>)
  puts cover_svg(title, background + "\n" + arrange_cover(blocks, lines.length))
else
  abort "usage: epub_branding.rb fill|cover"
end
