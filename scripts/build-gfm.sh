#!/bin/bash
# Build the GitHub Flavored Markdown edition (issue #560) into build/gfm/.
#
# Usage:
#   bash scripts/build-gfm.sh
#   bash scripts/build-gfm.sh --validated build/whole-book-validation [--out DIR]
#
# Without --validated the script first merges and validates the whole
# book into build/gfm-work (scripts/check-whole-book-validation.sh).
# With --validated DIR it consumes that directory's cll.xml and
# cll_processed_xhtml.xml as they are. The edition is rendered into a
# staging folder, checked, rendered a second time from the same inputs
# to confirm the Markdown bytes repeat, and only then moved into place.
set -euo pipefail
export PYTHONDONTWRITEBYTECODE=1

cd "$(dirname "$(readlink -f "$0")")/.."

validated=""
out="build/gfm"
while [ $# -gt 0 ]; do
  case "$1" in
    --validated) validated=${2:?"--validated needs a directory"}; shift 2 ;;
    --out) out=${2:?"--out needs a directory"}; shift 2 ;;
    *) echo "build-gfm: unknown argument: $1" >&2; exit 2 ;;
  esac
done

# The title page carries a date. Without SOURCE_DATE_EPOCH, take it from
# the source commit, so that two builds of one commit give the same bytes.
# The release workflow relies on this (issue #569).
if [ -z "${SOURCE_DATE_EPOCH:-}" ] && commit_time=$(git log -1 --format=%ct HEAD 2>/dev/null); then
  export SOURCE_DATE_EPOCH=$commit_time
fi

mkdir -p build/gfm-check
if [ -n "$validated" ]; then
  work=$validated
else
  work=build/gfm-work
  bash scripts/check-whole-book-validation.sh "$work"
fi
for f in cll.xml cll_processed_xhtml.xml; do
  [ -f "$work/$f" ] || { echo "build-gfm: missing input $work/$f" >&2; exit 1; }
done

# Python with Pillow/RAQM and cmarkgfm: reuse an existing tool venv,
# the system python3 when it already has the packages, else make the venv.
python=""
if [ -x build/gfm-tools/venv/bin/python ]; then
  python=build/gfm-tools/venv/bin/python
elif python3 -c 'import PIL, cmarkgfm; from PIL import features; raise SystemExit(0 if features.check("raqm") else 1)' 2>/dev/null; then
  python=python3
else
  python3 -m venv build/gfm-tools/venv
  # Exact versions keep the pictures byte-identical from build to build.
  build/gfm-tools/venv/bin/pip install --quiet "Pillow==13.0.0" "cmarkgfm==2025.10.22"
  python=build/gfm-tools/venv/bin/python
fi
"$python" -c 'import PIL, cmarkgfm; from PIL import features; raise SystemExit(0 if features.check("raqm") else "Pillow RAQM support is required")'

stage=build/gfm-check/stage
stage2=build/gfm-check/stage2
bash scripts/safe-rm-tree.sh --root build/gfm-check "$stage" "$stage2"
mkdir -p "$stage" "$stage2"

render() {
  ruby scripts/docbook_to_gfm.rb "$work/cll.xml" "$work/cll_processed_xhtml.xml" \
    "$1" "$2" "$3"
}
render "$stage" build/gfm-check/manifest.json build/gfm-check/zbalermorna.txt
render "$stage2" build/gfm-check/manifest2.json build/gfm-check/zbalermorna2.txt
list1=$(cd "$stage" && find . -name '*.md' -type f | LC_ALL=C sort)
list2=$(cd "$stage2" && find . -name '*.md' -type f | LC_ALL=C sort)
if [ "$list1" != "$list2" ]; then
  echo "build-gfm: repeat render produced a different set of Markdown files" >&2
  diff <(printf '%s\n' "$list1") <(printf '%s\n' "$list2") >&2 || true
  exit 1
fi
for f in "$stage"/*.md; do
  base=$(basename "$f")
  cmp --silent "$f" "$stage2/$base" || { echo "build-gfm: repeat render differs in $base" >&2; exit 1; }
done
echo "build-gfm: repeat render is byte-identical"
bash scripts/safe-rm-tree.sh --root build/gfm-check "$stage2"

"$python" scripts/gfm-zbalermorna.py build/gfm-check/zbalermorna.txt "$stage/assets/zbalermorna" assets/fonts/crisa-regular.otf
"$python" scripts/gfm-assets.py build/gfm-check/manifest.json "$stage"
"$python" scripts/check-gfm.py "$stage" build/gfm-check/manifest.json

out_parent=$(dirname "$out")
mkdir -p "$out_parent"
if [ -e "$out" ]; then
  bash scripts/safe-rm-tree.sh --root "$out_parent" "$out"
fi
mv "$stage" "$out"
echo "build-gfm: the GFM edition is in $out"
