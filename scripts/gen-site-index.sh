#!/bin/bash
#
# Add previews to the staged version pages and generate the top-level
# start page, the page of past versions, and the /latest/ redirect.
#
#   scripts/gen-site-index.sh <site-dir> [latest-version]
#
# Prerelease directories are deployed but omitted from the start page and
# the page of past versions. /latest/ selects a final release only. If no
# final release exists, the generator writes the pages without a /latest/
# redirect.
#
# When the deploy passes its release snapshot (SITE_RELEASES_JSON), only
# final releases whose GitHub release is published count for the start
# page, the page of past versions and /latest/. A draft keeps its own
# /X.Y.Z/ directory for the check before publication but is not offered
# as the current release. Without a snapshot, every final release counts,
# as before.
#
# The start page's text describes the newest release, and a release that
# changes what a format offers must update pages/index.html in the same
# change.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
# shellcheck source=site-versions.sh
. "$here/site-versions.sh"

site="${1:?usage: gen-site-index.sh <site-dir> [latest-version]}"
latest="${2-}"
repo="${GITHUB_REPOSITORY:?}"
server_url="${GITHUB_SERVER_URL:-https://github.com}"
# The display repository (links in pages) is separate from the workflow
# repository in GITHUB_REPOSITORY (releases, cache, Pages). The deploy
# passes it as DISPLAY_REPO_URL; direct callers fall back to the
# workflow repository.
export REPO_URL="${DISPLAY_REPO_URL:-${server_url%/}/$repo}"
# The square preview PNG at the site root, and its absolute address.
# OG_IMAGE_URL overrides the address; an explicitly empty value turns
# the tag off. SITE_URL comes from site-versions.sh (the deploy sets it
# from the Pages configuration). twitter:card stays summary everywhere.
export OG_IMAGE_URL="$(site_preview_url)"
og_image_url="$OG_IMAGE_URL"

env_file="${SITE_ENV_FILE:-$root/.env}"
read_var() {
  grep "^$1=" "$env_file" | head -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'
}
export TITLE="$(read_var TITLE)"
export ZBALERMORNA_TITLE="$(read_var ZBALERMORNA_TITLE)"
export PUBLISHER="$(read_var PUBLISHER)"
export REVISER="$(read_var REVISER)"
export AUTHOR="John Woldemar Cowan"
book_title="$TITLE"

# Use fixed text and validated version labels in version and redirect previews.
preview_tags() { # <title> <description>
  cat <<HTML
<meta name="description" content="$2">
<meta property="og:title" content="$1">
<meta property="og:description" content="$2">
<meta property="og:site_name" content="$book_title">
<meta property="og:type" content="website">
<meta name="twitter:card" content="summary">
<meta name="theme-color" content="#1f5f5b">
HTML
  if [ -n "$og_image_url" ]; then
    printf '<meta property="og:image" content="%s">\n' "$og_image_url"
  fi
}

# Collect valid directories, then keep final releases for the index.
mapfile -t all_versions < <(
  find "$site" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' \
    | grep -E "$SITE_VERSION_RE" | site_sort_versions | tac)
[ "${#all_versions[@]}" -gt 0 ] || { echo "no version dirs under $site" >&2; exit 1; }
versions=()
for v in "${all_versions[@]}"; do
  if ! site_is_prerelease "$v"; then versions+=("$v"); fi
done
# With a release snapshot, keep only published final releases. A version
# whose release is a draft, or that has no release, is not published.
if [ -n "${SITE_RELEASES_JSON:-}" ] && [ -f "$SITE_RELEASES_JSON" ]; then
  declare -A published_of
  while IFS= read -r pub_ver; do
    [ -n "$pub_ver" ] && published_of["$pub_ver"]=1
  done < <(python3 - "$SITE_RELEASES_JSON" <<'PY'
import json
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
if not isinstance(data, list):
    sys.exit("SITE_RELEASES_JSON must contain a list of releases")
for rel in data:
    tag = rel.get("tag_name") or ""
    if tag.startswith("v") and rel.get("draft") is not True:
        print(tag[1:])
PY
  )
  published_versions=()
  for v in "${versions[@]}"; do
    if [ -n "${published_of[$v]+x}" ]; then published_versions+=("$v"); fi
  done
  versions=("${published_versions[@]}")
fi
if [ -z "$latest" ] && [ "${#versions[@]}" -gt 0 ]; then latest="${versions[0]}"; fi
if [ -n "$latest" ]; then
  if ! site_is_version "$latest" || [ ! -d "$site/$latest" ]; then
    echo "unknown latest version: $latest" >&2; exit 1
  fi
  if site_is_prerelease "$latest"; then
    echo "latest must be a final release" >&2; exit 1
  fi
  if [ -n "${SITE_RELEASES_JSON:-}" ] && [ -f "$SITE_RELEASES_JSON" ]; then
    is_listed=false
    for v in "${versions[@]}"; do [ "$v" = "$latest" ] && is_listed=true; done
    if [ "$is_listed" != true ]; then
      echo "latest is not a published final release: $latest" >&2; exit 1
    fi
  fi
fi

# Read the formats of each version from versions.tsv through site_formats.
versions_tsv="${SITE_VERSIONS_TSV:-$root/pages/versions.tsv}"
tsv_rows="$(site_rows "$versions_tsv")"
declare -A formats_of
while IFS=$'\t' read -r row_ver _ row_formats; do
  [ -n "$row_ver" ] || continue
  formats_of["$row_ver"]="$row_formats"
done <<< "$tsv_rows"
for v in "${versions[@]}"; do
  if [ -z "${formats_of[$v]+x}" ]; then
    bi_formats=""
    if [ -f "$site/$v/BUILD-INFO" ]; then
      bi_formats="$(sed -n 's/^formats=//p' "$site/$v/BUILD-INFO" | head -n 1)"
    fi
    formats_of["$v"]="$(site_formats "$bi_formats")"
  fi
done

# The workflow runs this on the site copy after it restores the release
# cache. Insert into the generated head without rewriting the rest of the page.
# Site navigation lives only in this served copy: the version index in
# the archive and the cache carries no deployment address, so assembly
# adds a relative link to the site's start page (issue #576).
for v in "${all_versions[@]}"; do
  page="$site/$v/index.html"
  [ -f "$page" ] || continue
  python3 - "$page" "$(preview_tags "$book_title, version $v" "Read or download version $v.")" <<'PY'
from pathlib import Path
import sys

page = Path(sys.argv[1])
tags = (sys.argv[2] + "\n").encode("utf-8")
data = page.read_bytes()
head, end, rest = data.partition(b"</head>")
if not end:
    sys.exit(f"{page}: missing closing head tag")
if not head.endswith(tags):
    data = head + tags + end + rest
if b"All versions" not in data and b"</body>" in data:
    link = b'<p class="muted"><a href="../">All versions</a></p>\n'
    data = data.replace(b"</body>", link + b"</body>", 1)
page.write_bytes(data)
PY
done

# Add the preview image to every online book page of every version, as
# current tooling (issue #576). The served pages get the tag; a published
# release's book files and its HTML archive never change. Each page with
# a head ends with exactly one og:image: an existing tag (for example
# from a book build that set its own preview address) is corrected, and
# duplicates are removed. With an empty preview URL, no page gets one.
if [ -n "$og_image_url" ]; then
  python3 - "$site" "$og_image_url" "${all_versions[@]}" <<'PY'
from pathlib import Path
import re
import sys

site = Path(sys.argv[1])
url = sys.argv[2]
versions = sys.argv[3:]
tag = f'<meta property="og:image" content="{url}">'.encode("utf-8")
pattern = re.compile(rb'<meta[^>]*property="og:image"[^>]*>')
for version in versions:
    vdir = site / version
    if not vdir.is_dir():
        continue
    for page in sorted(vdir.rglob("*.html")):
        data = page.read_bytes()
        head, end, rest = data.partition(b"</head>")
        if not end:
            continue
        found = pattern.findall(head)
        if len(found) == 1 and found[0] == tag and head.endswith(tag + b"\n"):
            continue
        head = pattern.sub(b"", head)
        head = head.rstrip(b"\n") + b"\n" + tag + b"\n"
        page.write_bytes(head + end + rest)
PY
fi

# The preview tag changed the served book pages after their sw.js
# checksums were made; refresh those checksums and the build name they
# derive, so the offline download still installs and updates (issue #607).
python3 "$here/update-served-sw.py" "$site" "${all_versions[@]}"

# Remove an earlier redirect when the site contains only prereleases.
"$here/safe-rm-tree.sh" --root "$site" "$site/latest"
if [ -n "$latest" ]; then
  # GitHub Pages has no symlinks, so use a meta-refresh redirect.
  mkdir -p "$site/latest"
  {
    cat <<HTML
<!doctype html><meta charset="utf-8">
<title>$book_title &mdash; latest release</title>
<meta http-equiv="refresh" content="0; url=../$latest/">
<link rel="canonical" href="../$latest/">
HTML
    preview_tags "$book_title, latest release" \
      "Read or download the latest release ($latest)."
    cat <<HTML
<p>Redirecting to <a href="../$latest/">version $latest</a>&hellip;</p>
HTML
  } > "$site/latest/index.html"
fi

# Render the cover at 800 by 1250 pixels from the branding settings in .env.
for tool in rsvg-convert fc-match; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "gen-site-index.sh: $tool is missing (install librsvg2-bin and fontconfig)" >&2
    exit 1
  }
done
tmp="$(mktemp -d)"
trap '"$here/safe-rm-tree.sh" --root "$(dirname "$tmp")" "$tmp"' EXIT
export FONTCONFIG_FILE="$(realpath -- "$root/epub/cover-fonts.conf")"
export XDG_CACHE_HOME="$tmp/fontconfig"
need_cover_font() {
  local font="$root/assets/fonts/$1" family="$2" style="$3" expected matched
  if [ ! -f "$font" ] || [ ! -r "$font" ]; then
    echo "gen-site-index.sh: missing bundled font $font" >&2
    exit 1
  fi
  expected="$(printf '%s\n%s\n%s' "$(realpath -- "$font")" "$family" "$style")"
  matched="$(fc-match -f '%{file}\n%{family}\n%{style}' "$family:style=$style")"
  if [ "$matched" != "$expected" ]; then
    echo "gen-site-index.sh: expected $family $style from $font, got: ${matched:-no font}" >&2
    exit 1
  fi
}
for face in 'R:Regular' 'RB:Bold' 'RI:Italic' 'RBI:Bold Italic'; do
  need_cover_font "linux-libertine/LinLibertine_${face%%:*}.otf" "Linux Libertine O" "${face#*:}"
done
need_cover_font "drakono/unicode-drakono.otf" "Untitled1" "Regular"
ruby "$root/scripts/epub_branding.rb" cover \
  | rsvg-convert --width 800 --height 1250 --output "$tmp/cover.png"
chmod 644 "$tmp/cover.png"
cp -p "$tmp/cover.png" "$site/cover.png"
# The square link preview (1200 by 1200) at the site root. Every og:image
# that the deploy writes names this one PNG.
ruby "$root/scripts/epub_branding.rb" social \
  | rsvg-convert --output "$tmp/social.png"
chmod 644 "$tmp/social.png"
cp -p "$tmp/social.png" "$site/social.png"

# Serve Linux Libertine from the newest version's online book so the browser
# reuses the font files when the reader opens the book. When the newest
# version has no online book fonts on disk, copy the three faces to fonts/.
"$here/safe-rm-tree.sh" --root "$site" "$site/fonts"
have_three_faces() {
  [ -s "$1/LinLibertine_R.otf" ] && [ -s "$1/LinLibertine_RI.otf" ] && [ -s "$1/LinLibertine_RB.otf" ]
}
font_dir=""
if [ -n "$latest" ] && site_has_format "${formats_of[$latest]}" html; then
  if have_three_faces "$site/$latest/xhtml_section_chunks/assets/fonts/linux-libertine"; then
    font_dir="$latest/xhtml_section_chunks/assets/fonts/linux-libertine"
  elif have_three_faces "$site/$latest/xhtml_no_chunks/assets/fonts/linux-libertine"; then
    font_dir="$latest/xhtml_no_chunks/assets/fonts/linux-libertine"
  fi
fi
if [ -z "$font_dir" ]; then
  mkdir -p "$site/fonts"
  for face in LinLibertine_R.otf LinLibertine_RI.otf LinLibertine_RB.otf; do
    cp -p "$root/assets/fonts/linux-libertine/$face" "$site/fonts/$face"
  done
  font_dir="fonts"
fi

python3 - "$root/pages/site.css" "$site/site.css" "$font_dir" <<'PY'
from pathlib import Path
import sys

template, dest, font_dir = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
dest.write_text(template.read_text(encoding="utf-8").replace("{{FONT_DIR}}", font_dir), encoding="utf-8")
PY
cp -p "$root/pages/theme.js" "$site/theme.js"

# Collect formats, registered filenames, and tag dates for the final releases.
git_dir="${SITE_GIT_DIR:-$root}"
meta_tsv="$tmp/versions-meta.tsv"
: > "$meta_tsv"
for v in "${versions[@]}"; do
  tag_date=""
  if git -C "$git_dir" rev-parse -q --verify "refs/tags/v$v" >/dev/null 2>&1; then
    tag_date="$(git -C "$git_dir" log -1 --format=%cs "refs/tags/v$v" 2>/dev/null || true)"
  fi
  printf '%s\t%s\t%s\n' "$v" "${formats_of[$v]}" "$tag_date" >> "$meta_tsv"
done

files_tsv="$tmp/format-files.tsv"
: > "$files_tsv"
for f in "${SITE_FORMATS[@]}"; do
  printf '%s\t%s\n' "$f" "$(site_format_field "$f" 2)" >> "$files_tsv"
done

"$here/safe-rm-tree.sh" --root "$site" "$site/versions"
mkdir -p "$site/versions"

python3 - "$site" "${latest}" "$root/pages" "$meta_tsv" "$files_tsv" "${SITE_RELEASES_JSON:-}" <<'PY'
from pathlib import Path
import html
import json
import os
import sys

site = Path(sys.argv[1])
latest = sys.argv[2]
templates = Path(sys.argv[3])
meta_path = Path(sys.argv[4])
files_path = Path(sys.argv[5])
releases_json_path = sys.argv[6]

REPO_URL = os.environ["REPO_URL"]
MONTHS = [
    "", "January", "February", "March", "April", "May", "June",
    "July", "August", "September", "October", "November", "December",
]

title = os.environ["TITLE"]
author = os.environ["AUTHOR"]
reviser = os.environ["REVISER"]
publisher = os.environ["PUBLISHER"]
OG_IMAGE_URL = os.environ.get("OG_IMAGE_URL", "")

def with_og_image(template_text: str) -> str:
    # The templates carry one og:image line with a placeholder. An empty
    # preview URL removes the line; twitter:card stays summary either way.
    line = '<meta property="og:image" content="{{OG_IMAGE_URL}}">\n'
    if OG_IMAGE_URL:
        return template_text.replace("{{OG_IMAGE_URL}}", esc(OG_IMAGE_URL))
    return template_text.replace(line, "")

format_templates = {}
for line in files_path.read_text(encoding="utf-8").splitlines():
    if line:
        fmt, tmpl = line.split("\t", 1)
        format_templates[fmt] = tmpl

DEFAULT_FILES = {
    "html": "cll-{version}-html.tar.gz",
    "epub": "cll.epub",
    "epub-ruby": "cll-ruby.epub",
    "epub-tables": "cll-tables.epub",
    "pdf": "cll.pdf",
    "pdf-weasyprint": "cll-weasyprint.pdf",
}

def format_file(fmt: str, version: str) -> str:
    tmpl = format_templates.get(fmt, DEFAULT_FILES[fmt])
    return tmpl.replace("{version}", version)

# Final versions in newest-first order.
versions = []
formats_of = {}
dates_of = {}
for line in meta_path.read_text(encoding="utf-8").splitlines():
    if not line:
        continue
    ver, fmts, iso_date = line.split("\t")
    versions.append(ver)
    formats_of[ver] = set(filter(None, fmts.split(",")))
    dates_of[ver] = iso_date

prev_of = {}
for idx, ver in enumerate(versions):
    prev_of[ver] = versions[idx + 1] if idx + 1 < len(versions) else ""

releases_data = None
if releases_json_path and Path(releases_json_path).is_file():
    releases_data = json.loads(Path(releases_json_path).read_text(encoding="utf-8"))

def format_date(iso_date: str) -> str:
    if not iso_date:
        return ""
    parts = iso_date.split("-")
    if len(parts) != 3:
        return ""
    year, month, day = int(parts[0]), int(parts[1]), int(parts[2])
    return f"{MONTHS[month]} {day}, {year}"

def format_size(num_bytes: int) -> str:
    if num_bytes < 1000:
        return f"{num_bytes}&nbsp;B"
    for unit, label in ((1_000, "KB"), (1_000_000, "MB"), (1_000_000_000, "GB")):
        val = num_bytes / unit
        if round(val, 1) < 10:
            return f"{val:.1f}&nbsp;{label}"
        if round(val) < 1000:
            return f"{round(val)}&nbsp;{label}"
    return f"{num_bytes / 1_000_000_000:.1f}&nbsp;GB"

def non_empty(path: Path) -> bool:
    return path.is_file() and path.stat().st_size > 0

def archive_size_bytes(ver: str, archive_name: str):
    local = site / ver / archive_name
    if non_empty(local):
        return local.stat().st_size
    build_info = site / ver / "BUILD-INFO"
    if build_info.is_file():
        for line in build_info.read_text(encoding="utf-8", errors="replace").splitlines():
            if line.startswith("archive_bytes="):
                raw = line.split("=", 1)[1].strip()
                if raw.isdigit() and int(raw) > 0:
                    return int(raw)
    if isinstance(releases_data, list):
        for tag in (f"v{ver}", "site-build-cache"):
            for rel in releases_data:
                if rel.get("tag_name") == tag:
                    for asset in rel.get("assets") or []:
                        if asset.get("name") == archive_name and isinstance(asset.get("size"), int) and asset["size"] > 0:
                            return asset["size"]
    return None

def esc(text: str) -> str:
    return html.escape(text, quote=True)

ARROW_RIGHT = '<svg class="sign" viewBox="0 0 24 24" aria-hidden="true"><path d="M4 12h15M13 6l6 6-6 6"/></svg>'
ARROW_OUT = '<svg class="sign" viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6h9v9M18 6 6 18"/></svg>'
ARROW_DOWN = '<svg class="sign" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 4v11M7 11l5 5 5-5M5 20h14"/></svg>'
COVER_IMG = '      <img src="cover.png" width="800" height="1250" alt="The cover of the book: the title in Zbalermorna and in English on green, and the Lojban logo on black">'

def render_tiles(class_name: str, tiles: list[str]) -> str:
    inner = "\n".join(tiles)
    return f'      <div class="{class_name}">\n{inner}\n      </div>'

def build_start_page():
    description = (
        "A new edition of The Complete Lojban Language, the reference grammar of Lojban, "
        "brought up to date with the language as people speak and write it today. "
        "Read it online, or download it as a PDF or an ePub."
    )
    if not latest:
        cover_html = f'    <div class="cover">\n{COVER_IMG}\n    </div>'
        release_and_buttons = '      <p class="release">No final releases are available.</p>'
        main_body = ""
        license_line = "    <p>Section 1.8 of the book, Boring legalities, gives the license of the text.</p>"
    else:
        fmts = formats_of[latest]
        vdir = site / latest
        has_sections = "html" in fmts and non_empty(vdir / "xhtml_section_chunks/index.html")
        has_single = "html" in fmts and non_empty(vdir / "xhtml_no_chunks/index.html")
        has_html = has_sections or has_single
        has_markdown = "markdown" in fmts

        epub_file = format_file("epub", latest)
        epub_ruby_file = format_file("epub-ruby", latest)
        epub_tables_file = format_file("epub-tables", latest)
        pdf_file = format_file("pdf", latest)
        weasy_file = format_file("pdf-weasyprint", latest)
        html_archive = format_file("html", latest)

        has_epub = "epub" in fmts and non_empty(vdir / epub_file)
        has_epub_ruby = "epub-ruby" in fmts and non_empty(vdir / epub_ruby_file)
        has_epub_tables = "epub-tables" in fmts and non_empty(vdir / epub_tables_file)
        has_pdf = "pdf" in fmts and non_empty(vdir / pdf_file)
        has_weasy = "pdf-weasyprint" in fmts and non_empty(vdir / weasy_file)

        online_href = (
            f"{latest}/xhtml_section_chunks/index.html" if has_sections else
            f"{latest}/xhtml_no_chunks/index.html" if has_single else
            ""
        )
        if online_href:
            cover_label = f"Read version {esc(latest)} online"
            cover_html = (
                f'    <a class="cover" href="{esc(online_href)}" aria-label="{cover_label}" title="{cover_label}">\n'
                f"{COVER_IMG}\n"
                f"    </a>"
            )
        elif non_empty(vdir / "index.html"):
            cover_label = f"Version {esc(latest)}"
            cover_html = (
                f'    <a class="cover" href="{esc(latest)}/" aria-label="{cover_label}" title="{cover_label}">\n'
                f"{COVER_IMG}\n"
                f"    </a>"
            )
        else:
            cover_html = (
                f'    <div class="cover">\n'
                f"{COVER_IMG}\n"
                f"    </div>"
            )

        action_parts = [
            f'      <p class="release"><b>Version {esc(latest)}</b> '
            f'<a href="{REPO_URL}/releases/tag/v{esc(latest)}">What is new in this version</a></p>'
        ]

        # The theme selector, word cards and offline reading of the online
        # book arrived in 1.5.0; earlier versions do not promise them.
        def version_number(ver: str):
            return tuple(int(p) for p in ver.split("-")[0].split(".") if p.isdigit())

        has_web_features = version_number(latest) >= (1, 5, 0)
        read_for = (
            "in your browser, with a night mode and word pop-ups"
            if has_web_features else "in your browser"
        )
        online_desc = (
            "The book as web pages. A bar at the top opens the contents and sets the theme: "
            "Automatic, Light or Dark. A linked Lojban word shows a card with its glossary definition. "
            "After the first visit, with data saver off, the browser keeps a copy of the form that you opened, "
            "so that form also opens with no network."
            if has_web_features else "The book as web pages."
        )
        # The ePub pop-up glossary and wrapping examples also arrived in
        # 1.5.0; the 1.3.7 ePub has ordinary glossary links and fixed tables.
        epub_note = (
            "For Apple Books, Google Play Books and most other apps. "
            "A long example wraps onto more lines, and most examples keep each gloss under its word."
            if has_web_features else
            "For Apple Books, Google Play Books and most other apps. "
            "Most examples keep each gloss under its word in tables that do not wrap, "
            "so a long example can be wider than the page."
        )
        epub_para = (
            "An EPUB 3 book for e-book apps and e-readers. The settings of the app control the "
            "text size and the theme. A linked Lojban word opens its glossary definition, in a pop-up in "
            "Apple Books, Google Play Books and Kindle."
            if has_web_features else
            "An EPUB 3 book for e-book apps and e-readers. The settings of the app control the "
            "text size and the theme. A linked Lojban word is an ordinary link to its glossary definition."
        )

        read_tiles = []
        if online_href:
            read_tiles.append(
                f'        <a class="tile first" href="{esc(online_href)}">\n'
                f'          <span class="name">Read online</span>\n'
                f"          {ARROW_RIGHT}\n"
                f'          <span class="for">{read_for}</span>\n'
                f"        </a>"
            )
        if has_markdown:
            read_tiles.append(
                f'        <a class="tile" href="{REPO_URL}/tree/markdown/v{esc(latest)}">\n'
                f'          <span class="name">Markdown</span>\n'
                f"          {ARROW_OUT}\n"
                f'          <span class="for">read it on GitHub</span>\n'
                f"        </a>"
            )
        if read_tiles:
            read_cls = "tiles" if len(read_tiles) >= 2 else "tiles one"
            action_parts.append('      <h2 class="kicker" id="read">Read</h2>')
            action_parts.append(render_tiles(read_cls, read_tiles))

        download_tiles = []
        if has_pdf:
            sz = format_size((vdir / pdf_file).stat().st_size)
            download_tiles.append(
                f'        <a class="tile" href="{esc(latest)}/{esc(pdf_file)}">\n'
                f'          <span class="name">PDF</span>\n'
                f"          {ARROW_DOWN}\n"
                f'          <span class="for">for print and for PDF viewers</span>\n'
                f'          <span class="size">{sz}</span>\n'
                f"        </a>"
            )
        if has_epub:
            sz = format_size((vdir / epub_file).stat().st_size)
            download_tiles.append(
                f'        <a class="tile" href="{esc(latest)}/{esc(epub_file)}">\n'
                f'          <span class="name">ePub</span>\n'
                f"          {ARROW_DOWN}\n"
                f'          <span class="for">for Apple Books, Google Play Books and most other apps</span>\n'
                f'          <span class="size">{sz}</span>\n'
                f"        </a>"
            )
        if has_epub_ruby:
            sz = format_size((vdir / epub_ruby_file).stat().st_size)
            download_tiles.append(
                f'        <a class="tile" href="{esc(latest)}/{esc(epub_ruby_file)}">\n'
                f'          <span class="name">ePub</span>\n'
                f"          {ARROW_DOWN}\n"
                f'          <span class="for">glosses over words in most examples, preferred on Kindle and in KOReader</span>\n'
                f'          <span class="size">{sz}</span>\n'
                f"        </a>"
            )
        if download_tiles:
            dl_cls = (
                "tiles" if len(download_tiles) == 3 else
                "tiles two" if len(download_tiles) == 2 else
                "tiles one"
            )
            action_parts.append('      <h2 class="kicker" id="download">Download</h2>')
            action_parts.append(render_tiles(dl_cls, download_tiles))

        release_and_buttons = "\n\n".join(action_parts)

        # ---- Formats in detail
        format_sections = []
        if has_html:
            items = []
            if has_sections:
                items.append(
                    f'          <li><span class="what"><a href="{esc(latest)}/xhtml_section_chunks/index.html">Section by section</a> '
                    f'<span class="note">One page for each section. Recorded examples have a listen button.</span></span></li>'
                )
            if has_single:
                items.append(
                    f'          <li><span class="what"><a href="{esc(latest)}/xhtml_no_chunks/index.html">Single page</a> '
                    f'<span class="note">The whole book on one page. The first visit downloads about 21&nbsp;MB.</span></span></li>'
                )
            arch_bytes = archive_size_bytes(latest, html_archive)
            arch_size_html = f' <span class="size">{format_size(arch_bytes)}</span>' if arch_bytes else ""
            items.append(
                f'          <li><span class="what"><a href="{REPO_URL}/releases/download/v{esc(latest)}/{esc(html_archive)}">'
                f'<code>{esc(html_archive)}</code></a> '
                f'<span class="note">Both forms to read from disk, with the recordings and the comparison pages.</span></span>'
                f'{arch_size_html}</li>'
            )
            format_sections.append(
                '    <section class="format">\n'
                '      <h3><span class="kind">In the browser</span> Online book</h3>\n'
                '      <div class="body">\n'
                f'        <p>{online_desc}</p>\n'
                '        <ul class="files">\n'
                + "\n".join(items) + "\n"
                '        </ul>\n'
                '      </div>\n'
                '    </section>'
            )

        epub_items = []
        epub_count = int(has_epub) + int(has_epub_ruby) + int(has_epub_tables)
        if has_epub:
            sz = format_size((vdir / epub_file).stat().st_size)
            epub_items.append(
                f'          <li><span class="what"><a href="{esc(latest)}/{esc(epub_file)}"><code>{esc(epub_file)}</code></a> '
                f'<span class="note">{epub_note}</span></span> '
                f'<span class="size">{sz}</span></li>'
            )
        if has_epub_ruby:
            sz = format_size((vdir / epub_ruby_file).stat().st_size)
            epub_items.append(
                f'          <li><span class="what"><a href="{esc(latest)}/{esc(epub_ruby_file)}"><code>{esc(epub_ruby_file)}</code></a> '
                f'<span class="note">In most examples, each gloss stands over its word, and the words wrap like text. '
                f'Some examples keep one table for each printed line. '
                f'Preferred on Kindle and in KOReader.</span></span> '
                f'<span class="size">{sz}</span></li>'
            )
        if has_epub_tables:
            sz = format_size((vdir / epub_tables_file).stat().st_size)
            # With no other ePub in the release, there is nothing to compare.
            try_it = (
                " Try it if the other two files do not show the examples well in your app." if epub_count == 3 else
                " Try it if the other file does not show the examples well in your app." if epub_count == 2 else
                ""
            )
            epub_items.append(
                f'          <li><span class="what"><a href="{esc(latest)}/{esc(epub_tables_file)}"><code>{esc(epub_tables_file)}</code></a> '
                f'<span class="note">Each printed line of an example is a plain table of its own. '
                f'Preferred on Kindle, which shrinks a wide table and can show it at full size.{try_it}</span></span> '
                f'<span class="size">{sz}</span></li>'
            )
        if epub_items:
            differ = " The files differ only in the examples with word-by-word glosses." if epub_count > 1 else ""
            format_sections.append(
                '    <section class="format">\n'
                '      <h3><span class="kind">E-book</span> ePub</h3>\n'
                '      <div class="body">\n'
                f'        <p>{epub_para}{differ}</p>\n'
                '        <ul class="files">\n'
                + "\n".join(epub_items) + "\n"
                '        </ul>\n'
                '      </div>\n'
                '    </section>'
            )

        pdf_items = []
        if has_pdf:
            sz = format_size((vdir / pdf_file).stat().st_size)
            pdf_items.append(
                f'          <li><span class="what"><a href="{esc(latest)}/{esc(pdf_file)}"><code>{esc(pdf_file)}</code></a> '
                f'<span class="note">The main PDF, made by Prince.</span></span> '
                f'<span class="size">{sz}</span></li>'
            )
        if has_weasy:
            sz = format_size((vdir / weasy_file).stat().st_size)
            pdf_items.append(
                f'          <li><span class="what"><a href="{esc(latest)}/{esc(weasy_file)}"><code>{esc(weasy_file)}</code></a> '
                f'<span class="note">A second rendering of the same text, made by WeasyPrint. '
                f'Its lines and pages break in other places, so its page numbers differ.</span></span> '
                f'<span class="size">{sz}</span></li>'
            )
        if pdf_items:
            format_sections.append(
                '    <section class="format">\n'
                '      <h3><span class="kind">Print</span> PDF</h3>\n'
                '      <div class="body">\n'
                '        <p>For print and for PDF viewers, on a page of 159 \u00d7 240&nbsp;mm. '
                'The contents, the indexes and the cross-references give page numbers, '
                'and a bookmark outline follows the chapters and sections.</p>\n'
                '        <ul class="files">\n'
                + "\n".join(pdf_items) + "\n"
                '        </ul>\n'
                '      </div>\n'
                '    </section>'
            )

        if has_markdown:
            format_sections.append(
                '    <section class="format">\n'
                '      <h3><span class="kind">On GitHub</span> Markdown</h3>\n'
                '      <div class="body">\n'
                '        <p>The book as GitHub Flavored Markdown: one file for each chapter and appendix, '
                'with the glossary, both indexes and the pictures. GitHub shows the files as formatted pages, '
                'and the plain files also read well in a terminal.</p>\n'
                '        <ul class="files">\n'
                f'          <li><span class="what"><a href="{REPO_URL}/tree/markdown/v{esc(latest)}">Browse on GitHub</a> '
                f'<span class="note">The Markdown edition of version {esc(latest)}.</span></span></li>\n'
                f'          <li><span class="what"><a href="{REPO_URL}/archive/refs/tags/markdown/v{esc(latest)}.zip">Download as a zip file</a> '
                f'<span class="note">The same files, packed by GitHub.</span></span></li>\n'
                '        </ul>\n'
                '      </div>\n'
                '    </section>'
            )

        body_parts = [
            '  <h2 id="formats">The formats in detail</h2>\n'
            '  <p class="lead">Every format holds the whole book. Each release keeps the files that it had on the day of its publication.</p>'
        ]
        if format_sections:
            body_parts.append('  <div class="formats">\n' + "\n\n".join(format_sections) + '\n  </div>')
        body_parts.append(
            f'  <p class="lead" style="margin-top:1rem">Each format has known limits. '
            f'The <a href="{REPO_URL}#reading-formats">Reading formats</a> section of the README lists them, '
            f'with the apps and devices that were tested.</p>'
        )

        # ---- What changed
        change_items = []
        has_comparisons = False
        prev_ver = prev_of[latest]
        if "html" in fmts:
            def diff_item(folder: str, label_html: str, desc: str):
                nonlocal has_comparisons
                diff_main = vdir / folder / "difference.html"
                if not non_empty(diff_main):
                    return
                has_comparisons = True
                prefixed = vdir / folder / "difference_prefixed.html"
                markers = (
                    f' <span class="note">(<a href="{esc(latest)}/{folder}/difference_prefixed.html">with text markers</a>)</span>'
                    if non_empty(prefixed) else ""
                )
                change_items.append(
                    f'    <li><a href="{esc(latest)}/{folder}/difference.html">{label_html}</a>, {desc}{markers}</li>'
                )

            if prev_ver:
                diff_item("diff_from_previous", f"Compared with version {esc(prev_ver)}", "the previous release")
            diff_item("diff_from_official", "Compared with CLL 1.1", "the official book")
            diff_item("diff_from_uncll", "Compared with unCLL 1.2.16", "an earlier community version")

        change_items.append(
            f'    <li><a href="{REPO_URL}/releases/tag/v{esc(latest)}">Release notes for version {esc(latest)}</a> on GitHub</li>'
        )
        changes_lead = (
            '  <p class="lead">The comparison pages show the whole book with the changes marked in place.</p>\n'
            if has_comparisons else ""
        )
        body_parts.append(
            '  <h2 id="changes">What changed</h2>\n'
            + changes_lead
            + '  <ul class="plain">\n'
            + "\n".join(change_items)
            + '\n  </ul>'
        )
        main_body = "\n\n".join(body_parts) + "\n"

        if has_sections:
            license_line = (
                f'    <p>Section 1.8 of the book, '
                f'<a href="{esc(latest)}/xhtml_section_chunks/section-copyright.html">Boring legalities</a>, '
                f'gives the license of the text.</p>'
            )
        else:
            license_line = "    <p>Section 1.8 of the book, Boring legalities, gives the license of the text.</p>"

    out = (templates / "index.html").read_text(encoding="utf-8")
    for key, val in (
        ("{{TITLE}}", esc(title)),
        ("{{REPO_URL}}", esc(REPO_URL)),
        ("{{DESCRIPTION}}", esc(description)),
        ("{{AUTHOR}}", esc(author)),
        ("{{REVISER}}", esc(reviser)),
        ("{{PUBLISHER}}", esc(publisher)),
        ("{{COVER}}", cover_html),
        ("{{RELEASE_AND_BUTTONS}}", release_and_buttons),
        ("{{MAIN_BODY}}", main_body),
        ("{{LICENSE_LINE}}", license_line),
    ):
        out = out.replace(key, val)
    (site / "index.html").write_text(with_og_image(out), encoding="utf-8")


def build_versions_page():
    versions_desc = f"Every release of {title}, with its files and its comparison pages."
    if not latest:
        about_html = (
            '    <p class="about">Every earlier release stays online, with the files that it had '
            'on the day of its publication and with its own comparison pages.</p>'
        )
        versions_body = '  <p class="lead">No final releases are available.</p>'
    else:
        about_html = (
            '    <p class="about">Every earlier release stays online, with the files that it had '
            'on the day of its publication and with its own comparison pages. '
            f'The newest version is <a href="../">{esc(latest)}</a>.</p>'
        )
        latest_idx = versions.index(latest)
        past_versions = versions[latest_idx + 1 :]
        if not past_versions:
            versions_body = '  <p class="lead">There are no earlier releases yet.</p>'
        else:
            rows_html = []
            for ver in past_versions:
                fmts = formats_of[ver]
                vdir = site / ver
                date_str = format_date(dates_of.get(ver, ""))
                date_span = f' <span class="date">{esc(date_str)}</span>' if date_str else ""

                has_sections = "html" in fmts and non_empty(vdir / "xhtml_section_chunks/index.html")
                has_single = "html" in fmts and non_empty(vdir / "xhtml_no_chunks/index.html")
                has_html = has_sections or has_single

                read_items = []
                if has_sections:
                    read_items.append(f'          <li><a href="../{esc(ver)}/xhtml_section_chunks/index.html">Section by section</a></li>')
                if has_single:
                    read_items.append(f'          <li><a href="../{esc(ver)}/xhtml_no_chunks/index.html">Single page</a></li>')
                if "markdown" in fmts:
                    read_items.append(f'          <li><a href="{REPO_URL}/tree/markdown/v{esc(ver)}">Markdown on GitHub</a></li>')

                dl_items = []
                pdf_file = format_file("pdf", ver)
                weasy_file = format_file("pdf-weasyprint", ver)
                epub_file = format_file("epub", ver)
                epub_ruby_file = format_file("epub-ruby", ver)
                epub_tables_file = format_file("epub-tables", ver)
                html_archive = format_file("html", ver)

                if "pdf" in fmts and non_empty(vdir / pdf_file):
                    dl_items.append(f'          <li><a href="../{esc(ver)}/{esc(pdf_file)}">PDF</a></li>')
                if "pdf-weasyprint" in fmts and non_empty(vdir / weasy_file):
                    dl_items.append(f'          <li><a href="../{esc(ver)}/{esc(weasy_file)}">PDF by WeasyPrint</a></li>')
                if "epub" in fmts and non_empty(vdir / epub_file):
                    dl_items.append(f'          <li><a href="../{esc(ver)}/{esc(epub_file)}">ePub</a></li>')
                if "epub-ruby" in fmts and non_empty(vdir / epub_ruby_file):
                    dl_items.append(f'          <li><a href="../{esc(ver)}/{esc(epub_ruby_file)}">ePub with glosses over words</a></li>')
                if "epub-tables" in fmts and non_empty(vdir / epub_tables_file):
                    dl_items.append(f'          <li><a href="../{esc(ver)}/{esc(epub_tables_file)}">ePub with plain tables</a></li>')
                if has_html:
                    dl_items.append(
                        f'          <li><a href="{REPO_URL}/releases/download/v{esc(ver)}/{esc(html_archive)}">Online book as an archive</a></li>'
                    )
                if "markdown" in fmts:
                    dl_items.append(
                        f'          <li><a href="{REPO_URL}/archive/refs/tags/markdown/v{esc(ver)}.zip">Markdown as a zip file</a></li>'
                    )

                change_items = []
                prev_ver = prev_of[ver]
                if "html" in fmts:
                    if prev_ver and non_empty(vdir / "diff_from_previous/difference.html"):
                        change_items.append(
                            f'          <li><a href="../{esc(ver)}/diff_from_previous/difference.html">Compared with {esc(prev_ver)}</a></li>'
                        )
                    if non_empty(vdir / "diff_from_official/difference.html"):
                        change_items.append(
                            f'          <li><a href="../{esc(ver)}/diff_from_official/difference.html">Compared with CLL 1.1</a></li>'
                        )
                    if non_empty(vdir / "diff_from_uncll/difference.html"):
                        change_items.append(
                            f'          <li><a href="../{esc(ver)}/diff_from_uncll/difference.html">Compared with unCLL 1.2.16</a></li>'
                        )
                change_items.append(
                    f'          <li><a href="{REPO_URL}/releases/tag/v{esc(ver)}">Release notes</a></li>'
                )

                def cell(label: str, items: list[str]) -> str:
                    if not items:
                        return "        <td></td>"
                    body = "\n".join(items)
                    return f'        <td data-label="{esc(label)}"><ul>\n{body}\n        </ul></td>'

                rows_html.append(
                    "      <tr>\n"
                    f'        <td class="v"><a href="../{esc(ver)}/">{esc(ver)}</a>{date_span}</td>\n'
                    + cell("Read online", read_items) + "\n"
                    + cell("Download", dl_items) + "\n"
                    + cell("What changed", change_items) + "\n"
                    "      </tr>"
                )

            versions_body = (
                '  <table class="versions">\n'
                '    <thead>\n'
                '      <tr><th scope="col">Version</th><th scope="col">Read online</th>'
                '<th scope="col">Download</th><th scope="col">What changed</th></tr>\n'
                '    </thead>\n'
                '    <tbody>\n'
                + "\n".join(rows_html) + "\n"
                '    </tbody>\n'
                '  </table>'
            )

    out = (templates / "versions.html").read_text(encoding="utf-8")
    for key, val in (
        ("{{TITLE}}", esc(title)),
        ("{{REPO_URL}}", esc(REPO_URL)),
        ("{{VERSIONS_DESCRIPTION}}", esc(versions_desc)),
        ("{{VERSIONS_ABOUT}}", about_html),
        ("{{VERSIONS_BODY}}", versions_body),
    ):
        out = out.replace(key, val)
    (site / "versions" / "index.html").write_text(with_og_image(out), encoding="utf-8")


build_start_page()
build_versions_page()
PY

echo "wrote $site/index.html and $site/versions/index.html (latest=${latest:-none}, final versions: ${versions[*]})"
