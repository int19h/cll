#!/bin/bash

set -e

usage() {
  echo "Usage: build_epub.sh BASE-DIR [--cover | --tables | --ruby]" >&2
  exit 1
}
[ -n "${1-}" ] && [ "$#" -le 2 ] || usage
case "${2-}" in
  ""|--cover|--tables|--ruby) ;;
  *) usage ;;
esac

basedir="$1"
builddir="${CLL_EPUB_BUILD_DIR:-$basedir/build}"
# The book has three ePub files (issue #443). cll.epub, the default, joins
# the printed lines of a split example, as the online HTML does.
# cll-tables.epub, the table ePub, keeps each printed line of an example a
# table of its own (--tables). cll-ruby.epub, the ruby ePub, shows each
# example that it can as ruby, each gloss over its word (--ruby). All files
# have the same title. Each file has its own identifier, because a reader
# app treats two files with one identifier as one book. This edition has
# no ISBN. The ISBN of the first edition belongs to that edition, so fixed
# UUIDs identify the files of this edition instead.
suffix=""
identifier="urn:uuid:b3a48812-3799-4068-aa0c-794b61a9f218"
if [ "${2-}" = "--tables" ]
then
  suffix="-tables"
  identifier="urn:uuid:c5f46350-8be8-433e-91df-7251ad631160"
elif [ "${2-}" = "--ruby" ]
then
  suffix="-ruby"
  identifier="urn:uuid:72ea353d-5b89-40c5-9e99-848f00267d48"
fi
xhtmldir="$builddir/epub$suffix-xhtml"
epubbuilddir="$builddir/epub$suffix"
archive="$builddir/cll$suffix.epub"
srcdir="$basedir/epub"
cover="$builddir/epub-cover.png"

# The title and the publisher come from .env, like the title page that
# scripts/merge.sh makes. No template names the book.
read_var() {
  grep "^$1=" "$basedir/.env" | head -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'
}
export TITLE="$(read_var TITLE)"
export ZBALERMORNA_TITLE="$(read_var ZBALERMORNA_TITLE)"
export PUBLISHER="$(read_var PUBLISHER)"
export PUBLISHER_DISCLAIMER="$(read_var PUBLISHER_DISCLAIMER)"
export REVISER="$(read_var REVISER)"
export AUTHOR="John Woldemar Cowan"
brand="ruby $basedir/scripts/epub_branding.rb"
safe_rm_tree="$basedir/scripts/safe-rm-tree.sh"

if [ "${2-}" = "--cover" ]
then
  for tool in rsvg-convert fc-match
  do
    if ! command -v "$tool" >/dev/null
    then
      echo "The EPUB cover needs $tool (install librsvg2-bin and fontconfig on Debian and Ubuntu)." >&2
      exit 1
    fi
  done
  set -o pipefail
  mkdir -p -- "$builddir"
  export FONTCONFIG_FILE="$(realpath -- "$srcdir/cover-fonts.conf")"
  export XDG_CACHE_HOME="$(realpath -- "$builddir")/epub-cover-cache"
  need_cover_font() {
    local font="$basedir/assets/fonts/$1" family="$2" style="$3" expected matched
    if [ ! -f "$font" ] || [ ! -r "$font" ]
    then
      echo "The EPUB cover needs the bundled font $font." >&2
      exit 1
    fi
    expected=$(printf '%s\n%s\n%s' "$(realpath -- "$font")" "$family" "$style")
    matched=$(fc-match -f '%{file}\n%{family}\n%{style}' "$family:style=$style")
    if [ "$matched" != "$expected" ]
    then
      echo "The EPUB cover expected $family $style from $font, but Fontconfig resolved: ${matched:-no font}." >&2
      exit 1
    fi
  }
  for face in 'R:Regular' 'RB:Bold' 'RI:Italic' 'RBI:Bold Italic'
  do
    need_cover_font "linux-libertine/LinLibertine_${face%%:*}.otf" "Linux Libertine O" "${face#*:}"
  done
  # Untitled1 is the internal family name of Drakono.
  need_cover_font "drakono/unicode-drakono.otf" "Untitled1" "Regular"
  cover_tmp=$(mktemp "$builddir/epub-cover.XXXXXX")
  trap 'rm -f -- "$cover_tmp"' EXIT
  $brand cover | rsvg-convert --width 1920 --height 3000 --output "$cover_tmp"
  chmod 644 -- "$cover_tmp"
  mv -- "$cover_tmp" "$cover"
  exit 0
fi

"$safe_rm_tree" --root "$builddir" "$epubbuilddir"
mkdir $epubbuilddir/

# cp -pr epub/META-INF epub/content.opf epub/mimetype epub/toc.xhtml epub-temp
cp -pr $srcdir/META-INF $srcdir/mimetype $epubbuilddir/
cp -pr "$xhtmldir"/* $epubbuilddir/
"$safe_rm_tree" --root "$epubbuilddir" "$epubbuilddir/dtd"
# Keep the ConTeXt renderer's source files out of the reader package.
"$safe_rm_tree" --root "$epubbuilddir" "$epubbuilddir/assets/context"
# Drakono is used only to draw the cover PNG.
"$safe_rm_tree" --root "$epubbuilddir" "$epubbuilddir/assets/fonts/drakono"

# Each content page: drop scripts, rename lists, and write the ePub contract.
html_pages=()
while IFS= read -r -d '' page
do
  html_pages+=("$page")
done < <(find "$epubbuilddir" \( -name '*.html' -o -name '*.xhtml' \) -type f -print0)
if [ "${#html_pages[@]}" -eq 0 ]
then
  echo "No HTML pages in $epubbuilddir ; bailing."
  exit 1
fi
# Keep the shared diagram sizing when a reader rewrites src.
sed -i 's@img\[src\$="/chapter-2-diagram\.svg\.png"\]@img.epub-predication-diagram@' "$epubbuilddir/final.css"
cat "$srcdir/reading-colors.css" "$srcdir/diagrams.css" "$srcdir/typography.css" >> "$epubbuilddir/final.css"
# The stylesheet run wrote the finished navigation document (issue #208).
navdir="$builddir/epub-nav"
for navfile in toc.xhtml spine.txt
do
  if [ ! -f "$navdir/$navfile" ]
  then
    echo "The navigation file $navdir/$navfile is missing ; bailing."
    exit 1
  fi
done
cp -p "$navdir/toc.xhtml" "$epubbuilddir/toc.xhtml"
ruby "$basedir/scripts/epub_pages.rb" --nav "$epubbuilddir/toc.xhtml" "${html_pages[@]}"
$brand fill <"$srcdir/cover.html" >"$epubbuilddir/cover.html"
font_python=${CLL_EPUB_FONT_PYTHON:-}
if [ -z "$font_python" ]; then
  font_tools="$builddir/epub-font-tools"
  bash "$basedir/scripts/install-epub-font-tools.sh" "$font_tools"
  font_python="$font_tools/bin/python"
fi
"$font_python" -B -E -s "$basedir/scripts/epub_css.py" "$epubbuilddir"
"$font_python" -B -E -s "$basedir/scripts/epub_fonts.py" "$epubbuilddir" "$basedir"

nav_properties=nav
if grep -q '<math' "$navdir/toc.xhtml"
then
  nav_properties="nav mathml"
fi
version="$(xmllint --nonet --loaddtd --xpath 'normalize-space(/*[local-name()="book"]/*[local-name()="info"]/*[local-name()="releaseinfo"])' "$builddir/cll.xml")"
RELEASEINFO="$version" $brand fill <$srcdir/content.opf.s1 | \
  sed -e "s/REPLACEDATE/$(date -u +%Y-%m-%dT%H:%M:%SZ)/" \
      -e "s/REPLACEIDENTIFIER/$identifier/" \
      -e "s/properties=\"nav\"/properties=\"$nav_properties\"/" >$epubbuilddir/content.opf

cd $epubbuilddir/

for file in $(find -type f | grep -P -v '/(mimetype|toc.xhtml|cover.html|final.css|content.opf|META-INF.*)$' | sed 's;^.\/;;')
do
  case "$file" in
    *.otf) type="font/otf" ;;
    *.ttf) type="font/ttf" ;;
    *.woff) type="font/woff" ;;
    *.woff2) type="font/woff2" ;;
    *.gif) type="image/gif" ;;
    *.jpg|*.jpeg) type="image/jpeg" ;;
    *.png) type="image/png" ;;
    *.svg) type="image/svg+xml" ;;
    *.webp) type="image/webp" ;;
    *.avif) type="image/avif" ;;
    *.jxl) type="image/jxl" ;;
    *.css) type="text/css" ;;
    *.js) type="text/javascript" ;;
    *.html|*.xhtml) type="application/xhtml+xml" ;;
    *.ncx) type="application/x-dtbncx+xml" ;;
    *.txt) type="text/plain" ;; # Font licenses and source notes.
    *)
      echo "No type found for $file ; bailing."
      exit 1
      ;;
  esac

  properties=""
  if [[ $type == application/xhtml+xml ]] && grep -q '<math' "$file"
  then
    properties="properties=\"mathml\""
  fi

  id="$(echo $file | tr -d '_./-')"
  echo "<item id=\"$id\" $properties href=\"$file\" media-type=\"$type\"/>" >>$epubbuilddir/content.opf
done

cat $srcdir/content.opf.s2 >>$epubbuilddir/content.opf

# The spine is the stylesheet's own list of the pages, in reading order.
while IFS= read -r ref || [ -n "$ref" ]
do
  [ -n "$ref" ] || continue
  if [ ! -f "$epubbuilddir/$ref" ]
  then
    echo "Spine file $ref is not in the package ; bailing."
    exit 1
  fi
  id="$(echo $ref | tr -d '_./-')"
  echo "<itemref linear=\"yes\" idref=\"$id\"/>" >>$epubbuilddir/content.opf
done <"$navdir/spine.txt"
cat $srcdir/content.opf.s3 >>$epubbuilddir/content.opf

cp -- "$cover" "$epubbuilddir/assets/media/cover.png"

rm -f -- "$archive"

zip -q -X -r "$archive" mimetype *
