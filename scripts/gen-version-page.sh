#!/bin/bash
#
# Write the page of one version for its HTML archive, with its cover and
# its theme script.
#
#   scripts/gen-version-page.sh <version-dir> <version> <formats> \
#                               <repository-url> [<previous-version>]
#
# <version-dir>       the folder that the archive packs. The command writes
#                     index.html, cover.png and theme.js there, and nothing
#                     else.
# <version>           the version, such as 1.5.0 or 1.5.0-rc1
# <formats>           the formats of the version, comma-separated (see
#                     scripts/site-versions.sh). The page shows a format only
#                     when its files are in <version-dir>, so call this after
#                     the book files and the comparison pages are in place.
# <repository-url>    the repository that the page links to for the source,
#                     the release notes, the Markdown edition and the issues
# <previous-version>  the version that diff_from_previous/ compares with.
#                     Without it, the page does not offer that comparison.
#
# The page opens from disk. It has no link out of <version-dir>, no preview
# tags and no address of the deployed site. gen-site-index.sh writes the
# served page over it, from the same generator (scripts/site_pages.py).
#
# The output depends only on the arguments, on <version-dir>, and on .env,
# pages/, epub/, assets/ and scripts/ of this checkout. It has no date, and
# the command uses no network. The same input gives the same bytes.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
# shellcheck source=site-pages-lib.sh
. "$here/site-pages-lib.sh"

usage='usage: gen-version-page.sh <version-dir> <version> <formats> <repository-url> [<previous-version>]'
dir="${1:?$usage}"
version="${2:?$usage}"
formats="$(site_formats "${3:?$usage}")"
export REPO_URL="${4:?$usage}"
previous="${5-}"
[ -d "$dir" ] || { echo "gen-version-page.sh: no folder $dir" >&2; exit 1; }
for v in "$version" ${previous:+"$previous"}; do
  site_is_version "$v" || { echo "gen-version-page.sh: '$v' is not a version number" >&2; exit 1; }
done

tmp="$(mktemp -d)"
trap '"$here/safe-rm-tree.sh" --root "$(dirname "$tmp")" "$tmp"' EXIT
prepare_pictures "$tmp"
draw_cover "$tmp" "$dir/cover.png"
python3 "$here/site_pages.py" archive "$dir" "$version" "$formats" "$previous"
echo "wrote $dir/index.html, $dir/cover.png and $dir/theme.js"
