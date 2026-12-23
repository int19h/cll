#!/bin/bash
#
# What gen-site-index.sh and gen-version-page.sh share: the branding from
# .env, the pictures drawn from it, and the file names of the formats for
# scripts/site_pages.py. Source this file after setting $root to the
# checkout that holds pages/, epub/, assets/ and scripts/.

# shellcheck source=site-versions.sh
. "$root/scripts/site-versions.sh"

read_var() {
  grep "^$1=" "$root/.env" | head -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'
}
export TITLE="$(read_var TITLE)"
export ZBALERMORNA_TITLE="$(read_var ZBALERMORNA_TITLE)"
export PUBLISHER="$(read_var PUBLISHER)"
export REVISER="$(read_var REVISER)"
export AUTHOR="John Woldemar Cowan"

# The release file of each registered format, one "format TAB file" line
# each. {version} stays for site_pages.py to fill in.
export SITE_FORMAT_FILES="$(
  for f in "${SITE_FORMATS[@]}"; do
    printf '%s\t%s\n' "$f" "$(site_format_field "$f" 2)"
  done
)"

need_cover_font() { # <file> <family> <style>
  local font="$root/assets/fonts/$1" family="$2" style="$3" expected matched
  if [ ! -f "$font" ] || [ ! -r "$font" ]; then
    echo "${0##*/}: missing bundled font $font" >&2
    exit 1
  fi
  expected="$(printf '%s\n%s\n%s' "$(realpath -- "$font")" "$family" "$style")"
  matched="$(fc-match -f '%{file}\n%{family}\n%{style}' "$family:style=$style")"
  if [ "$matched" != "$expected" ]; then
    echo "${0##*/}: expected $family $style from $font, got: ${matched:-no font}" >&2
    exit 1
  fi
}

# Make sure that the pictures are drawn with the bundled fonts only.
# Fontconfig keeps its cache in <scratch-dir>.
prepare_pictures() { # <scratch-dir>
  local tool face
  for tool in rsvg-convert fc-match; do
    command -v "$tool" >/dev/null 2>&1 || {
      echo "${0##*/}: $tool is missing (install librsvg2-bin and fontconfig)" >&2
      exit 1
    }
  done
  export FONTCONFIG_FILE="$(realpath -- "$root/epub/cover-fonts.conf")"
  export XDG_CACHE_HOME="$1/fontconfig"
  for face in 'R:Regular' 'RB:Bold' 'RI:Italic' 'RBI:Bold Italic'; do
    need_cover_font "linux-libertine/LinLibertine_${face%%:*}.otf" "Linux Libertine O" "${face#*:}"
  done
  need_cover_font "drakono/unicode-drakono.otf" "Untitled1" "Regular"
}

# Draw one picture of scripts/epub_branding.rb as a PNG. The scratch
# folder keeps a failed run from leaving a damaged file at <dest>.
draw_picture() { # <kind> <scratch-dir> <dest> [rsvg-convert options...]
  local kind="$1" scratch="$2" dest="$3"
  shift 3
  ruby "$root/scripts/epub_branding.rb" "$kind" \
    | rsvg-convert "$@" --output "$scratch/$kind.png"
  chmod 644 "$scratch/$kind.png"
  cp -p "$scratch/$kind.png" "$dest"
}

# The cover at 800 by 1250 pixels, for the start page and the version pages.
draw_cover() { # <scratch-dir> <dest>
  draw_picture cover "$1" "$2" --width 800 --height 1250
}
