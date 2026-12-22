#!/bin/bash
#
# Generate the pages of the site around the books: the start page, the page
# of each version, the page of past versions, and the /latest/ redirect.
# Add link previews to the served book pages.
#
#   scripts/gen-site-index.sh <site-dir> [latest-version]
#
# Every version directory gets its own page, <version>/index.html, also a
# prerelease and a draft (issue #611). The page replaces the copy that came
# with the version's HTML archive (scripts/gen-version-page.sh). The page
# of a version and the start page share one generator, scripts/site_pages.py.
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
# The pages describe what each format offers in that version. A release that
# changes what a format offers must update scripts/site_pages.py in the same
# change.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
# shellcheck source=site-pages-lib.sh
. "$here/site-pages-lib.sh"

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

# Use fixed text and a validated version label in the redirect preview.
preview_tags() { # <title> <description>
  cat <<HTML
<meta name="description" content="$2">
<meta property="og:title" content="$1">
<meta property="og:description" content="$2">
<meta property="og:site_name" content="$TITLE">
<meta property="og:type" content="website">
<meta name="twitter:card" content="summary">
<meta name="theme-color" content="#ffffff" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#2b2a27" media="(prefers-color-scheme: dark)">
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
for v in "${all_versions[@]}"; do
  if [ -z "${formats_of[$v]+x}" ]; then
    bi_formats=""
    if [ -f "$site/$v/BUILD-INFO" ]; then
      bi_formats="$(sed -n 's/^formats=//p' "$site/$v/BUILD-INFO" | head -n 1)"
    fi
    formats_of["$v"]="$(site_formats "$bi_formats")"
  fi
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
<title>$TITLE &mdash; latest release</title>
<meta http-equiv="refresh" content="0; url=../$latest/">
<link rel="canonical" href="../$latest/">
HTML
    preview_tags "$TITLE, latest release" \
      "Read or download the latest release ($latest)."
    cat <<HTML
<p>Redirecting to <a href="../$latest/">version $latest</a>&hellip;</p>
HTML
  } > "$site/latest/index.html"
fi

tmp="$(mktemp -d)"
trap '"$here/safe-rm-tree.sh" --root "$(dirname "$tmp")" "$tmp"' EXIT
prepare_pictures "$tmp"
draw_cover "$tmp" "$site/cover.png"
# The square link preview (1200 by 1200) at the site root. Every og:image
# that the deploy writes names this one PNG.
draw_picture social "$tmp" "$site/social.png"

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

# The formats and the tag date of every version, newest first. The start
# page and the page of past versions show only the listed ones.
git_dir="${SITE_GIT_DIR:-$root}"
versions_meta="$tmp/versions-meta.tsv"
for v in "${all_versions[@]}"; do
  tag_date=""
  if git -C "$git_dir" rev-parse -q --verify "refs/tags/v$v" >/dev/null 2>&1; then
    tag_date="$(git -C "$git_dir" log -1 --format=%cs "refs/tags/v$v" 2>/dev/null || true)"
  fi
  case " ${versions[*]} " in *" $v "*) listed=listed ;; *) listed="" ;; esac
  printf '%s\t%s\t%s\t%s\n' "$v" "${formats_of[$v]}" "$tag_date" "$listed"
done > "$versions_meta"

"$here/safe-rm-tree.sh" --root "$site" "$site/versions"
mkdir -p "$site/versions"
python3 "$here/site_pages.py" site "$site" "$latest" "$versions_meta" "${SITE_RELEASES_JSON:-}"

echo "wrote $site/index.html, $site/versions/index.html and the pages of ${all_versions[*]} (latest=${latest:-none}, final versions: ${versions[*]})"
