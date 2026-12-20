#!/usr/bin/env ruby
# Branding for the ePub, the README cover, and the social previews, taken from
# .env so that no template names the book.
#
#   epub_branding.rb fill         < template > file   replaces REPLACETITLE,
#                                                     REPLACEFILEAS, REPLACEPUBLISHER,
#                                                     REPLACEREVISER, REPLACEVERSION
#   epub_branding.rb cover        > cover.svg         writes the ePub cover image
#   epub_branding.rb readme-cover > readme-cover.svg  writes the outlined README cover
#   epub_branding.rb social       > social.svg        writes the 1200x1200 preview
#   epub_branding.rb social-640   > social-640.svg    writes the 640x640 preview
#   epub_branding.rb social-wide  > social-wide.svg   writes the 1280x640 preview
#
# The values come from TITLE, ZBALERMORNA_TITLE, PUBLISHER, REVISER and AUTHOR.
# scripts/build_epub.sh reads all but AUTHOR from .env, like
# scripts/merge.sh does for the title page.

require "open3"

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

def text_lines(lines, y, step, size, extra = "", x: COVER_WIDTH / 2, escaped: false)
  lines.each_with_index.map do |line, i|
    content = escaped ? line : xml_escape(line)
    %(  <text x="#{x}" y="#{y + i * step}" font-size="#{size}"#{extra}>#{content}</text>)
  end
end

def zbalermorna_title
  need("ZBALERMORNA_TITLE").split.map { |codepoint| Integer(codepoint, 16) }.pack("U*")
end

def fontconfig_file
  File.expand_path(ENV.fetch("FONTCONFIG_FILE") { File.expand_path("../epub/cover-fonts.conf", __dir__) })
end

COVER_WIDTH = 1600
COVER_HEIGHT = 2500
README_VIEW_WIDTH = 1800
README_WIDTH = 432
README_HEIGHT = 600
SOCIAL_SIZE = 1200
SOCIAL_SMALL_SIZE = 640
SOCIAL_WIDE_WIDTH = 1280
SOCIAL_WIDE_HEIGHT = 640
TITLE_LINE_STEP = 180
ZBALERMORNA_FONT = "Untitled1"   # internal family name of Drakono (unicode-drakono.otf)
BACKGROUND = "#2b6907"           # dark grass green
LOWER_BACKGROUND = "#000000"     # the lower or left part, under the arc
ARC_SAG = 0.12                   # how far the arc drops, as a part of the span
# A black outline around the letters on the green. The stroke is drawn under
# the fill, so only its outer half shows.
TEXT_OUTLINE = ' stroke="#000000" stroke-width="8" stroke-linejoin="round" paint-order="stroke"'
# The yellow of the Lojban title and the credits has 5.88:1 contrast with the
# green background (white has 6.72:1, and the green has 3.13:1 with the black).
# The three logo borders have the same luminance (0.072), giving 2.45:1 with
# the black, 2.41:1 to 3.15:1 with the ring fills, and 8.59:1 against white.
YELLOW = "#fff382"
ARROWS, OUTLINE = "#ffffff", "#4c4c4c"

def svg_document(width, height, title, body)
  heading = title.empty? ? "" : "\n  <title>#{xml_escape(title)}</title>"
  <<~SVG
    <?xml version="1.0" encoding="UTF-8"?>
    <svg xmlns="http://www.w3.org/2000/svg" version="1.1" width="#{width}" height="#{height}" viewBox="0 0 #{width} #{height}">#{heading}
      #{body}
    </svg>
  SVG
end

def cover_svg(title, body)
  svg_document(COVER_WIDTH, COVER_HEIGHT, title, body)
end

def ink_box(block, width, height, below = height)
  fonts = fontconfig_file
  left_anchor, right_anchor = -2 * width, 3 * width
  above = -height
  dimensions = [[left_anchor, above], [right_anchor, below]].map do |anchor_x, anchor_y|
    # Export the ink of the block plus a reference square. A square above
    # and to the left makes the size give the right and bottom edges, and
    # one below and to the right gives the left and top edges.
    probe = %(<g id="measure">#{block}<rect x="#{anchor_x}" y="#{anchor_y}" width="1" height="1"/></g>)
    output, error, status = Open3.capture3({"FONTCONFIG_FILE" => fonts},
      "rsvg-convert", "--format", "svg", "--export-id", "measure",
      stdin_data: svg_document(width, height, "", probe))
    box = output[/viewBox="([^"]+)"/, 1]
    abort "epub_branding.rb: could not measure ink: #{error}" unless status.success? && box
    box.split.map(&:to_f).last(2)
  end
  upper, lower = dimensions
  [right_anchor + 1 - lower[0], left_anchor + upper[0], below + 1 - lower[1], above + upper[1]]
rescue Errno::ENOENT
  abort "epub_branding.rb: rsvg-convert is needed to measure the SVG blocks"
end

# Spaces the blocks down the cover. spacing[i] is the size of the gap above
# block i, and spacing.last the gap under the last block, in units of the
# smallest gap. These sizes set the size of a gap unit. gaps, if given, are
# the gaps that the cover really has. grow maps the index of a block to the
# number of gap units of height that the block grows by, up to the width limit.
# match maps the index of a block to [index of another block, ratio]: the
# block gets the scale of the other block times the ratio.
def arrange_cover(blocks, title_lines, spacing, gaps: spacing, grow: {}, match: {})
  below = COVER_HEIGHT + title_lines * TITLE_LINE_STEP
  extents = blocks.map do |block|
    left, right, top, bottom = ink_box(block, COVER_WIDTH, COVER_HEIGHT, below)
    [top, bottom, right - left]
  end
  ink_height = extents.sum { |top, bottom, _| bottom - top }
  max_width = extents.map(&:last).max
  minimum_gap = COVER_HEIGHT * 0.075
  scale = [1.0, COVER_WIDTH * 0.9 / max_width, (COVER_HEIGHT - spacing.sum * minimum_gap) / ink_height].min
  scales = [scale] * blocks.length
  unit = (COVER_HEIGHT - scale * ink_height) / spacing.sum
  grow.each do |i, units|
    top, bottom, width = extents[i]
    scales[i] = [scale * (1 + units * unit / (scale * (bottom - top))), COVER_WIDTH * 0.9 / width].min
  end
  match.each do |i, (other, ratio)|
    scales[i] = [scales[other] * ratio, COVER_WIDTH * 0.9 / extents[i][2]].min
  end
  gap = (COVER_HEIGHT - blocks.each_index.sum { |i| scales[i] * (extents[i][1] - extents[i][0]) }) / gaps.sum
  y = 0
  placed = blocks.zip(extents, scales).each_with_index.map do |(block, (top, bottom, _), s), i|
    y += gaps[i] * gap
    translated_y = y - s * top
    y += s * (bottom - top)
    x = COVER_WIDTH / 2.0 * (1 - s)
    [%(<g transform="translate(#{x} #{translated_y}) scale(#{s})">#{block}</g>),
     translated_y + s * top, translated_y + s * bottom, translated_y, s]
  end
  [placed.map(&:first).join("\n"), placed.map { |_, top, bottom, ty, s| [top, bottom, ty, s] }]
end

# The lower part of a page, in black under a gentle upward arc. The arc runs
# from (0, side) through (width / 2, peak) to (width, side), as part of a circle.
def lower_half(width, height, peak, side)
  half, sag = width / 2.0, side - peak
  radius = (half**2 + sag**2) / (2 * sag)
  %(<path d="M 0 #{side} A #{radius} #{radius} 0 0 1 #{width} #{side} L #{width} #{height} L 0 #{height} Z" fill="#{LOWER_BACKGROUND}"/>)
end

# The left part of the 2:1 preview, in black behind a gentle rightward arc
# from (side, 0) through (peak, height / 2) to (side, height).
def left_half(height, peak, side)
  half, sag = height / 2.0, peak - side
  radius = (half**2 + sag**2) / (2 * sag)
  %(<path d="M #{side} 0 A #{radius} #{radius} 0 0 1 #{side} #{height} L 0 #{height} L 0 0 Z" fill="#{LOWER_BACKGROUND}"/>)
end

# The Lojban logo, as on the cover of the first edition: two linked rings over
# a cross of four white arrows. The left ring is red and the right ring is
# blue, in the hues of the roljbogu'e gears, a little brighter. The borders
# keep the dark colors of the gears. The drawing is centered on
# (cx, cy), and the logo is about 330 by 210 units before scaling.
# Each horizontal arrow lies over the outer side of a ring and under the inner
# sides of both rings. Each vertical arrow lies between
# the rings where it crosses them: at the top crossing the order from the
# bottom is right ring, arrow, left ring, and at the bottom crossing it is
# left ring, arrow, right ring.
RED, RED_OUTLINE = "#fc6c92", "#971134"
BLUE, BLUE_OUTLINE = "#3b84fd", "#0939ca"

def logo(cx, cy, scale, backdrop = BACKGROUND)
  @logo_count = (@logo_count || 0) + 1
  suffix = @logo_count == 1 ? "" : "-#{@logo_count}"
  l, v, w, h, k = 162, 100, 7, 20, 30   # arm lengths, shaft, head width, head length
  pts = [[w, -w], [w, -(v - k)], [h, -(v - k)], [0, -v], [-h, -(v - k)], [-w, -(v - k)],
         [-w, -w], [-(l - k), -w], [-(l - k), -h], [-l, 0], [-(l - k), h], [-(l - k), w],
         [-w, w], [-w, v - k], [-h, v - k], [0, v], [h, v - k], [w, v - k],
         [w, w], [l - k, w], [l - k, h], [l, 0], [l - k, -h], [l - k, -w]]
  cross = pts.map { |x, y| "#{x},#{y}" }.join(" ")
  upright = [[w, -(v - k)], [h, -(v - k)], [0, -v], [-h, -(v - k)], [-w, -(v - k)],
             [-w, v - k], [-h, v - k], [0, v], [h, v - k], [w, v - k]].map { |x, y| "#{x},#{y}" }.join(" ")
  level = [[-(l - k), -w], [-(l - k), -h], [-l, 0], [-(l - k), h], [-(l - k), w],
           [l - k, w], [l - k, h], [l, 0], [l - k, -h], [l - k, -w]].map { |x, y| "#{x},#{y}" }.join(" ")
  arrows = lambda do |extra = "", points = cross|
    %(<polygon points="#{points}" fill="#{ARROWS}" stroke="#{OUTLINE}" stroke-width="4" stroke-linejoin="miter"#{extra}/>)
  end
  r, d = 57, 37.5                       # ring radius, half the distance of the centers
  ring = lambda do |x, color, outline, extra = ""|
    %(<circle cx="#{x}" cy="0" r="#{r}" fill="none" stroke="#{outline}" stroke-width="20"#{extra}/>) +
      %(<circle cx="#{x}" cy="0" r="#{r}" fill="none" stroke="#{color}" stroke-width="13"#{extra}/>)
  end
  # Three regions are drawn again where the order of the shapes differs from
  # the base drawing. In the two outer regions, the horizontal arrows cross
  # over the outer sides of the rings. In the top and bottom regions, a
  # vertical arrow passes between the rings. Each region paints its whole
  # area again, in the backdrop color first, under a mask. So no edge is drawn
  # twice, and the edge of the mask leaves no seam. Each region lies inside the
  # drawing, so it does not change the measured size of the logo.
  region = lambda do |name, rects, content|
    id = "#{name}#{suffix}"
    shapes = rects.map { |x, y, rw, rh| %(<rect x="#{x}" y="#{y}" width="#{rw}" height="#{rh}") }
    mask = %(<mask id="#{id}" maskUnits="userSpaceOnUse" x="-200" y="-200" width="400" height="400">) +
      shapes.map { |rect| %(#{rect} fill="#ffffff"/>) }.join + "</mask>"
    paint = shapes.map { |rect| %(#{rect} fill="#{backdrop}"/>) }.join
    %(#{mask}<g mask="url(##{id})">#{paint}#{content}</g>)
  end
  blue = ring.call(d, BLUE, BLUE_OUTLINE)
  red = ring.call(-d, RED, RED_OUTLINE)
  <<~LOGO.chomp
    <g transform="translate(#{cx} #{cy}) scale(#{scale})">
        #{arrows.call}
        #{blue}
        #{red}
        #{region.call("outer-sides", [[-115, -30, 65, 60], [50, -30, 65, 60]], blue + red + arrows.call("", level))}
        #{region.call("top-crossing", [[-30, -62, 60, 53]], arrows.call("", level) + blue + arrows.call("", upright) + red)}
        #{region.call("bottom-crossing", [[-30, 9, 60, 53]], arrows.call("", level) + red + arrows.call("", upright) + blue)}
      </g>
  LOGO
end

def cover_body(title)
  lines = wrap(title, 12)
  lojban_title = zbalermorna_title
  credits = text_lines(["by"], 0, 0, 80, ' font-style="italic" font-weight="bold"')
  credits += text_lines([need("AUTHOR")], 110, 0, 90, ' font-style="italic" font-weight="bold" fill="#ffffff"')
  credits += text_lines(["revised by #{need("REVISER")}"], 230, 0, 70, ' font-style="italic"')
  logo_block = logo(COVER_WIDTH / 2, 0, 1.5, LOWER_BACKGROUND)
  # The outline of the title keeps its width after the title grows, so the
  # title is built twice.
  build = lambda do |title_scale|
    title_outline = TEXT_OUTLINE.sub('stroke-width="8"', %(stroke-width="#{8.0 / title_scale}"))
    [
      [text_lines([lojban_title], 0, 0, 147, %( font-family="#{ZBALERMORNA_FONT}" xml:lang="jbo")), YELLOW, ""],
      [text_lines(lines, 0, TITLE_LINE_STEP, 150, ' font-weight="bold"'), "#ffffff", title_outline],
      [credits, YELLOW, ""],
    ].map do |block, color, outline|
      %(<g fill="#{color}"#{outline} font-family="Linux Libertine O" text-anchor="middle">#{block.join("\n")}</g>)
    end << logo_block
  end
  # The boundary between green and black lies between the title and "by".
  # The top of the arc is one gap under the title and a third of a gap above
  # "by", and the arc drops ARC_SAG of the cover width to the edges. The gaps
  # at the top and in the black part are half a gap. The title grows by one
  # gap, and the gaps share the rest of the height.
  # The first letter of the zbalermorna title is as tall as a lowercase "c"
  # in the font of the title, with the outline of the title.
  glyph_height = lambda do |text, attributes|
    _, _, top, bottom = ink_box(%(<text x="0" y="0"#{attributes}>#{xml_escape(text)}</text>), COVER_WIDTH, COVER_HEIGHT)
    bottom - top
  end
  letter_height = glyph_height.call(lojban_title[0], %( font-family="#{ZBALERMORNA_FONT}" font-size="147"))
  layout = lambda do |title_scale|
    outline = TEXT_OUTLINE.sub('stroke-width="8"', %(stroke-width="#{8.0 / title_scale}"))
    ratio = glyph_height.call("c", ' font-family="Linux Libertine O" font-weight="bold" font-size="150"' + outline) /
      letter_height
    arrange_cover(build.call(title_scale), lines.length, [1, 1, 4.0 / 3, 1, 1],
                  gaps: [0.5, 1, 4.0 / 3, 0.5, 0.5], grow: {1 => 1}, match: {0 => [1, ratio]})
  end
  arranged, places = layout.call(layout.call(1.0)[1][1][3])
  _, title_bottom, = places[1]
  by_top, = places[2]
  peak = title_bottom + (by_top - title_bottom) * 3 / 4
  side = peak + ARC_SAG * COVER_WIDTH
  background = %(<rect width="#{COVER_WIDTH}" height="#{COVER_HEIGHT}" fill="#{BACKGROUND}"/>) +
    lower_half(COVER_WIDTH, COVER_HEIGHT, peak, side)
  background + "\n" + arranged
end

# Writes the README cover with a 200-unit transparent strip on the right and
# converts all text to outlines through Cairo so readers need no bundled fonts.
def readme_cover_svg(title)
  wide = svg_document(README_VIEW_WIDTH, COVER_HEIGHT, "", cover_body(title))
  outlined, error, status = Open3.capture3({"FONTCONFIG_FILE" => fontconfig_file},
    "rsvg-convert", "--format", "svg", stdin_data: wide)
  abort "epub_branding.rb: could not outline README cover: #{error}" unless status.success?
  resized = outlined.sub(
    /(<svg\b[^>]*?)\bwidth="#{README_VIEW_WIDTH}" height="#{COVER_HEIGHT}"( viewBox="0 0 #{README_VIEW_WIDTH} #{COVER_HEIGHT}")/,
    %(\\1width="#{README_WIDTH}" height="#{README_HEIGHT}"\\2)
  )
  abort "epub_branding.rb: unexpected SVG header from rsvg-convert" if resized == outlined
  resized
rescue Errno::ENOENT
  abort "epub_branding.rb: rsvg-convert is needed to outline the README cover"
end

# Square preview (1200x1200 or 640x640): the Zbalermorna title on green above
# the logo on black, both at 80% ink width when they fit, with four gap units
# (one above the title, two across the arc boundary, and one below the logo)
# and no gap under 7.5% of the side.
def social_square_svg(size)
  title_line = text_lines([zbalermorna_title], 0, 0, 147,
    %( font-family="#{ZBALERMORNA_FONT}" xml:lang="jbo"), x: size / 2)
  blocks = [
    %(<g fill="#{YELLOW}" text-anchor="middle">#{title_line.join("\n")}</g>),
    logo(size / 2, 0, 1, LOWER_BACKGROUND),
  ]
  extents = blocks.map { |block| ink_box(block, size, size) }
  unit_heights = extents.map { |left, right, top, bottom| (bottom - top) / (right - left) }
  margin = size * 0.1
  minimum_gap = size * 0.075
  gap_units = [1, 2, 1]
  width = [size - 2 * margin, (size - gap_units.sum * minimum_gap) / unit_heights.sum].min
  gap = (size - width * unit_heights.sum) / gap_units.sum
  y = 0.0
  tops = []
  arranged = blocks.zip(extents, gap_units).map do |block, (left, right, top, bottom), units|
    y += units * gap
    scale = width / (right - left)
    translated_x = size / 2.0 - scale * (left + right) / 2.0
    translated_y = y - scale * top
    tops << y
    y += scale * (bottom - top)
    %(<g transform="translate(#{translated_x} #{translated_y}) scale(#{scale})">#{block}</g>)
  end.join("\n")
  peak = tops[1] - gap
  side = peak + ARC_SAG * size
  background = %(<rect width="#{size}" height="#{size}" fill="#{BACKGROUND}"/>) +
    lower_half(size, size, peak, side)
  svg_document(size, size, ENV["TITLE"].to_s.strip, background + "\n" + arranged)
end

# 2:1 preview (1280x640): keeps the logo (on black at the left) and the
# two-line Zbalermorna title (on green at the right) inside the centered
# 1.91:1 safe area. In the two-line title, the space between the first two
# words is narrowed by 0.15 em so it is half as wide as the font's space.
def social_wide_svg
  width, height = SOCIAL_WIDE_WIDTH, SOCIAL_WIDE_HEIGHT
  safe = height * 1.91
  cut = (width - safe) / 2.0
  gap = 0.075 * safe
  words = zbalermorna_title.split(" ")
  lines =
    if words.length >= 3
      first = [xml_escape(words[0]), *words[1..-2].map { |w| %(<tspan dx="#{-0.15 * 147}">#{xml_escape(w)}</tspan>) }].join(" ")
      [first, xml_escape(words[-1])]
    else
      words.map { |w| xml_escape(w) }
    end
  title_lines = text_lines(lines, 0, 165, 147,
    %( font-family="#{ZBALERMORNA_FONT}" xml:lang="jbo"), x: width / 2, escaped: true)
  title_block = %(<g fill="#{YELLOW}" text-anchor="middle">#{title_lines.join("\n")}</g>)
  logo_block = logo(width / 2, 0, 1, LOWER_BACKGROUND)

  ll, lr, lt, lb = ink_box(logo_block, width, height)
  tl, tr, tt, tb = ink_box(title_block, width, height)
  lw, lh = lr - ll, lb - lt
  tw, th = tr - tl, tb - tt

  logo_width = 0.35 * safe + gap / 4.0
  logo_scale = logo_width / lw
  logo_x = cut + gap / 2.0 - logo_scale * ll
  logo_y = height / 2.0 - logo_scale * (lt + lb) / 2.0

  peak = cut + gap / 2.0 + logo_width + gap
  room_left = peak + gap
  room_right = cut + safe - gap
  title_scale = [(room_right - room_left) / tw, 0.8 * height / th].min
  title_x = (room_left + room_right) / 2.0 - title_scale * (tl + tr) / 2.0
  title_y = height / 2.0 - title_scale * (tt + tb) / 2.0

  side = peak - ARC_SAG * height
  background = %(<rect width="#{width}" height="#{height}" fill="#{BACKGROUND}"/>) +
    left_half(height, peak, side)
  arranged = [
    %(<g transform="translate(#{logo_x} #{logo_y}) scale(#{logo_scale})">#{logo_block}</g>),
    %(<g transform="translate(#{title_x} #{title_y}) scale(#{title_scale})">#{title_block}</g>),
  ].join("\n")
  svg_document(width, height, ENV["TITLE"].to_s.strip, background + "\n" + arranged)
end

if $PROGRAM_NAME == __FILE__
  case ARGV
  when ["fill"]
    title = need("TITLE")
    out = STDIN.read
    out = out.gsub("REPLACETITLE", xml_escape(title))
             .gsub("REPLACEFILEAS", xml_escape(file_as(title)))
             .gsub("REPLACEPUBLISHER") { xml_escape([need("PUBLISHER"), ENV["PUBLISHER_DISCLAIMER"].to_s.strip].reject(&:empty?).join(" ")) }
             .gsub("REPLACEREVISER", xml_escape(need("REVISER")))
             .gsub("REPLACEVERSION") { xml_escape(need("RELEASEINFO")) }
    print out
  when ["cover"]
    title = need("TITLE")
    puts cover_svg(title, cover_body(title))
  when ["readme-cover"]
    puts readme_cover_svg(need("TITLE"))
  when ["social"]
    puts social_square_svg(SOCIAL_SIZE)
  when ["social-640"]
    puts social_square_svg(SOCIAL_SMALL_SIZE)
  when ["social-wide"]
    puts social_wide_svg
  else
    abort "usage: epub_branding.rb fill|cover|readme-cover|social|social-640|social-wide"
  end
end
