#!/bin/bash
# Check just the book versions selected by build-versions.sh.
set -euo pipefail
checker="${1:?missing width checker}"
site="${2:?missing assembled site}"
shift 2
[ "$#" -gt 0 ] || { echo "No source-built HTML versions selected" >&2; exit 1; }

paths=()
for version in "$@"; do
  book="$site/$version"
  paths+=("$book/xhtml_section_chunks" "$book/xhtml_no_chunks")
  for comparison in diff_from_official diff_from_uncll diff_from_previous; do
    paths+=("$book/$comparison/"difference{,_prefixed}.html)
  done
done

status=0
for browser in chromium webkit; do
  time CLL_WIDTH_BROWSER="$browser" node "$checker" 320,390 "${paths[@]}" || status=1
done
exit "$status"
