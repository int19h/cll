#!/bin/bash
#
# Add previews to the staged version pages and generate the top-level
# landing page and /latest/ redirect.
#
#   scripts/gen-site-index.sh <site-dir> [latest-version]
#
# Prerelease directories are deployed but omitted from this index.
# /latest/ selects a final release only. If no final release exists, the
# generator writes the index without a /latest/ redirect.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/site-versions.sh"

site="${1:?usage: gen-site-index.sh <site-dir> [latest-version]}"
latest="${2-}"
book_title='The Contemporary Lojban Language'

# Use fixed text and validated version labels in preview attributes.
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
if [ -z "$latest" ] && [ "${#versions[@]}" -gt 0 ]; then latest="${versions[0]}"; fi
if [ -n "$latest" ]; then
  if ! site_is_version "$latest" || [ ! -d "$site/$latest" ]; then
    echo "unknown latest version: $latest" >&2; exit 1
  fi
  if site_is_prerelease "$latest"; then
    echo "latest must be a final release" >&2; exit 1
  fi
fi

# The workflow runs this on the site copy after it restores the release
# cache. Insert into the generated head without rewriting the rest of the page.
for v in "${all_versions[@]}"; do
  page="$site/$v/index.html"
  [ -f "$page" ] || continue
  python3 - "$page" "$(preview_tags "$book_title, version $v" "Read or download version $v.")" <<'PY'
from pathlib import Path
import sys

page = Path(sys.argv[1])
tags = (sys.argv[2] + "\n").encode("utf-8")
head, end, rest = page.read_bytes().partition(b"</head>")
if not end:
    sys.exit(f"{page}: missing closing head tag")
if not head.endswith(tags):
    page.write_bytes(head + tags + end + rest)
PY
done

# Remove an earlier redirect when the site contains only prereleases.
"$(dirname "${BASH_SOURCE[0]}")/safe-rm-tree.sh" --root "$site" "$site/latest"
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

# top-level landing page
# Keep the fixed description within the book's 300-character preview limit.
description='Browse editions of The Contemporary Lojban Language, a community reference for current Lojban. Read online or find downloads.'
{
  cat <<HTML
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$book_title</title>
HTML
  preview_tags "$book_title" "$description"
  cat <<HTML
<style>body{font:16px/1.5 system-ui,sans-serif;max-width:44rem;margin:3rem auto;padding:0 1rem}
h1{font-size:1.6rem}a{color:#0b6}li{margin:.5rem 0}.muted{color:#666;font-size:.9rem}
.latest{font-weight:600}</style>
</head><body>
<h1>The Contemporary Lojban Language</h1>
<p>A community edition of <i>The Complete Lojban Language</i>, updated to describe
current Lojban, with every change labelled by its level of authority. An unofficial
publication &mdash; not by the LLG.</p>
<h2>Versions</h2>
<ul>
HTML
  if [ "${#versions[@]}" -eq 0 ]; then
    echo '<li>No final releases are available.</li>'
  fi
  for v in "${versions[@]}"; do
    tag=""
    [ "$v" = "$latest" ] && tag="$tag <span class=\"muted\">(latest)</span>"
    printf '<li class="%s"><a href="%s/">%s</a>%s' \
      "$([ "$v" = "$latest" ] && echo latest)" "$v" "$v" "$tag"
    echo '<div>'
    site_format_links "$site/$v" "$v" "$v/"
    echo '</div></li>'
  done
  cat <<HTML
</ul>
<p class="muted">Each version offers the book in some of these formats: online
(section-by-section and single-page) with visual diffs against the official
CLL&nbsp;1.1, against UnCLL&nbsp;1.2.16, and against the previous release, and
as a downloadable PDF or ePub. The page of each version lists its formats.
Prereleases are available through their GitHub release pages.
Source: <a href="https://github.com/int19h/cll">github.com/int19h/cll</a>.</p>
</body></html>
HTML
} > "$site/index.html"

echo "wrote $site/index.html (latest=${latest:-none}, final versions: ${versions[*]})"
