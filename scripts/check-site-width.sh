#!/bin/bash
# Check the book versions selected by build-versions.sh.
#   check-site-width.sh [--comparisons] CHECKER SITE VERSION...
# A source-built version is checked in full: both HTML editions and its
# comparison pages. With --comparisons, only the comparison pages are
# checked. build-versions.sh passes it for a published version, whose
# book files come unchanged from its release but whose comparison pages
# each deploy builds again (issue #486).
set -euo pipefail
books=true
if [ "${1:-}" = --comparisons ]; then
  books=false
  shift
fi
checker="${1:?missing width checker}"
site="${2:?missing assembled site}"
shift 2
[ "$#" -gt 0 ] || { echo "No HTML versions selected" >&2; exit 1; }

paths=()
for version in "$@"; do
  book="$site/$version"
  if "$books"; then
    paths+=("$book/xhtml_section_chunks" "$book/xhtml_no_chunks")
  fi
  for comparison in diff_from_official diff_from_uncll diff_from_previous; do
    paths+=("$book/$comparison/"difference{,_prefixed}.html)
  done
done

status=0
for browser in chromium webkit; do
  time CLL_WIDTH_BROWSER="$browser" node "$checker" 320,390 "${paths[@]}" || status=1
done
exit "$status"
