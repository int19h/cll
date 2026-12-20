#!/usr/bin/env ruby
# Branding for the ePub and the social preview, taken from .env so that no
# template names the book.
#
#   epub_branding.rb fill   < template > file   replaces REPLACETITLE,
#                                               REPLACEFILEAS, REPLACEPUBLISHER,
#                                               REPLACEREVISER, REPLACEVERSION
#   epub_branding.rb cover  > cover.svg         writes a plain cover image
#   epub_branding.rb social > social.svg        writes a square preview image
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

def text_lines(lines, y, step, size, extra = "", x: COVER_WIDTH / 2)
  lines.each_with_index.map do |line, i|
    %(  <text x="#{x}" y="#{y + i * step}" font-size="#{size}"#{extra}>#{xml_escape(line)}</text>)
  end
end

def zbalermorna_title
  need("ZBALERMORNA_TITLE").split.map { |codepoint| Integer(codepoint, 16) }.pack("U*")
end

COVER_WIDTH = 1600
COVER_HEIGHT = 2500
SOCIAL_SIZE = 1200
TITLE_LINE_STEP = 180
BACKGROUND = "#3f9b0b"   # grass green
# The yellow of the Lojban title and the credits has 3:1 contrast with the
# background. The border of the white arrows is as dark as the border of the
# red ring.
YELLOW = "#fff382"
ARROWS, OUTLINE = "#ffffff", "#4d4d4d"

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
  fonts = File.expand_path(ENV.fetch("FONTCONFIG_FILE") { File.expand_path("../epub/cover-fonts.conf", __dir__) })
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

def arrange_cover(blocks, title_lines)
  below = COVER_HEIGHT + title_lines * TITLE_LINE_STEP
  extents = blocks.map { |block| ink_box(block, COVER_WIDTH, COVER_HEIGHT, below) }
  ink_height = extents.sum { |_, _, top, bottom| bottom - top }
  max_width = extents.map { |left, right, _, _| right - left }.max
  minimum_gap = COVER_HEIGHT * 0.075
  gap_count = blocks.length + 1
  scale = [1.0, COVER_WIDTH * 0.9 / max_width, (COVER_HEIGHT - gap_count * minimum_gap) / ink_height].min
  gap = (COVER_HEIGHT - scale * ink_height) / gap_count
  y = gap
  x = COVER_WIDTH / 2.0 * (1 - scale)
  blocks.zip(extents).map do |block, (_, _, top, bottom)|
    translated_y = y - scale * top
    y += scale * (bottom - top) + gap
    %(<g transform="translate(#{x} #{translated_y}) scale(#{scale})">#{block}</g>)
  end.join("\n")
end

# Give the blocks the same ink width (80% of the square when they fit) and
# equal vertical gaps above, between and below them.
def arrange_social(blocks)
  extents = blocks.map { |block| ink_box(block, SOCIAL_SIZE, SOCIAL_SIZE) }
  unit_heights = extents.map { |left, right, top, bottom| (bottom - top) / (right - left) }
  margin = SOCIAL_SIZE * 0.1
  gap_count = blocks.length + 1
  width = [SOCIAL_SIZE - 2 * margin, (SOCIAL_SIZE - gap_count * margin) / unit_heights.sum].min
  gap = (SOCIAL_SIZE - width * unit_heights.sum) / gap_count
  y = gap
  blocks.zip(extents).map do |block, (left, right, top, bottom)|
    scale = width / (right - left)
    translated_x = SOCIAL_SIZE / 2.0 - scale * (left + right) / 2.0
    translated_y = y - scale * top
    y += scale * (bottom - top) + gap
    %(<g transform="translate(#{translated_x} #{translated_y}) scale(#{scale})">#{block}</g>)
  end.join("\n")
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
RED, RED_OUTLINE = "#fc6c92", "#9c1136"
BLUE, BLUE_OUTLINE = "#3b84fd", "#072b9a"

def logo(cx, cy, scale)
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
  # area again, background first, under a mask. So no edge is drawn twice,
  # and the edge of the mask leaves no seam. Each region lies inside the
  # drawing, so it does not change the measured size of the logo.
  region = lambda do |name, rects, content|
    id = "#{name}#{suffix}"
    shapes = rects.map { |x, y, rw, rh| %(<rect x="#{x}" y="#{y}" width="#{rw}" height="#{rh}") }
    mask = %(<mask id="#{id}" maskUnits="userSpaceOnUse" x="-200" y="-200" width="400" height="400">) +
      shapes.map { |rect| %(#{rect} fill="#ffffff"/>) }.join + "</mask>"
    backdrop = shapes.map { |rect| %(#{rect} fill="#{BACKGROUND}"/>) }.join
    %(#{mask}<g mask="url(##{id})">#{backdrop}#{content}</g>)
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

if $PROGRAM_NAME == __FILE__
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
    lojban_title = zbalermorna_title
    credits = text_lines(["by"], 0, 0, 80, ' font-style="italic" font-weight="bold"')
    credits += text_lines([need("AUTHOR")], 110, 0, 90, ' font-style="italic" font-weight="bold"')
    credits += text_lines(["revised by #{need("REVISER")}"], 230, 0, 70, ' font-style="italic"')
    text_blocks = [
      [text_lines([lojban_title], 0, 0, 147, ' font-family="Vrude" xml:lang="jbo"'), YELLOW],
      [text_lines(lines, 0, TITLE_LINE_STEP, 150, ' font-weight="bold"'), "#ffffff"],
      [credits, YELLOW],
    ].map do |block, color|
      %(<g fill="#{color}" font-family="Linux Libertine O" text-anchor="middle">#{block.join("\n")}</g>)
    end
    blocks = text_blocks << logo(COVER_WIDTH / 2, 0, 1.5)
    background = %(<rect width="#{COVER_WIDTH}" height="#{COVER_HEIGHT}" fill="#{BACKGROUND}"/>)
    puts cover_svg(title, background + "\n" + arrange_cover(blocks, lines.length))
  when "social"
    title_line = text_lines([zbalermorna_title], 0, 0, 147, ' font-family="Vrude" xml:lang="jbo"', x: SOCIAL_SIZE / 2)
    blocks = [
      %(<g fill="#{YELLOW}" text-anchor="middle">#{title_line.join("\n")}</g>),
      logo(SOCIAL_SIZE / 2, 0, 1),
    ]
    background = %(<rect width="#{SOCIAL_SIZE}" height="#{SOCIAL_SIZE}" fill="#{BACKGROUND}"/>)
    puts svg_document(SOCIAL_SIZE, SOCIAL_SIZE, ENV["TITLE"].to_s.strip, background + "\n" + arrange_social(blocks))
  else
    abort "usage: epub_branding.rb fill|cover|social"
  end
end
