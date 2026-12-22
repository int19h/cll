#!/bin/bash
#
# Build two fixture site folders and run scripts/gen-site-index.sh on them,
# and one unpacked HTML archive with the page of scripts/gen-version-page.sh:
#
#   <out-dir>/partial/site  newest release 1.3.7 with html,epub,pdf,pdf-weasyprint
#                           (no Markdown and no extra ePubs), prerelease 1.3.6-rc1,
#                           and past releases 1.3.6 and 1.3.5 (with an unlisted
#                           cll-weasyprint.pdf on 1.3.5 to test registry filtering).
#   <out-dir>/full/site     newest release 1.5.0 with all seven formats
#                           (html,epub,epub-ruby,epub-tables,pdf,pdf-weasyprint,markdown),
#                           prerelease 1.5.0-rc1, and past releases 1.3.7..1.3.2
#                           with release tag dates in a local Git repository.
#   <out-dir>/archive/1.5.0 the archive copy of version 1.5.0, to open from disk.
#
#   tests/site-index-fixtures.sh <out-dir>
set -euo pipefail
out="${1:?usage: site-index-fixtures.sh <out-dir>}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p "$out"
out="$(cd "$out" && pwd)"

# Local bare Git repository with release tags matching the published release dates.
git_repo="$out/tags.git"
"$root/scripts/safe-rm-tree.sh" --root "$out" "$git_repo" "$out/partial" "$out/full" "$out/archive"
git init -q --bare "$git_repo"
seed="$out/seed"
git init -q -b seed "$seed"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid

make_tag() { # <tag> <YYYY-MM-DD>
  GIT_AUTHOR_DATE="${2}T12:00:00Z" GIT_COMMITTER_DATE="${2}T12:00:00Z" \
    git -C "$seed" commit -q --allow-empty -m "$1"
  git -C "$seed" tag "$1"
}
make_tag v1.3.2 2026-07-17
make_tag v1.3.3 2026-08-30
make_tag v1.3.4 2026-08-31
make_tag v1.3.5 2026-09-26
make_tag v1.3.6 2026-10-30
make_tag v1.3.7 2026-11-08
make_tag v1.5.0 2026-12-20
git -C "$seed" push -q --tags "$git_repo"
"$root/scripts/safe-rm-tree.sh" --root "$out" "$seed"

populate_version() { # <site-dir> <ver> <with-fonts> <files: name=bytes ...>
  local sdir="$1" ver="$2" with_fonts="$3"
  shift 3
  local vdir="$sdir/$ver"
  mkdir -p "$vdir/xhtml_section_chunks" "$vdir/xhtml_no_chunks"
  printf '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>The Contemporary Lojban Language &mdash; %s</title></head><body><h1>Version %s</h1></body></html>\n' \
    "$ver" "$ver" > "$vdir/index.html"
  printf '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Section chunks %s</title></head><body><p>Section chunks %s</p></body></html>\n' \
    "$ver" "$ver" > "$vdir/xhtml_section_chunks/index.html"
  printf '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Copyright %s</title></head><body><p>Copyright %s</p></body></html>\n' \
    "$ver" "$ver" > "$vdir/xhtml_section_chunks/section-copyright.html"
  printf '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Single page %s</title></head><body><p>Single page %s</p></body></html>\n' \
    "$ver" "$ver" > "$vdir/xhtml_no_chunks/index.html"
  if [ "$with_fonts" = yes ]; then
    mkdir -p "$vdir/xhtml_section_chunks/assets/fonts/linux-libertine"
    for face in LinLibertine_R.otf LinLibertine_RI.otf LinLibertine_RB.otf; do
      cp -p "$root/assets/fonts/linux-libertine/$face" "$vdir/xhtml_section_chunks/assets/fonts/linux-libertine/$face"
    done
  fi
  for diff in diff_from_official diff_from_uncll diff_from_previous; do
    mkdir -p "$vdir/$diff"
    printf '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>%s %s</title></head><body><p>%s %s</p></body></html>\n' \
      "$diff" "$ver" "$diff" "$ver" > "$vdir/$diff/difference.html"
    printf '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>%s prefixed %s</title></head><body><p>%s prefixed %s</p></body></html>\n' \
      "$diff" "$ver" "$diff" "$ver" > "$vdir/$diff/difference_prefixed.html"
  done
  local spec name bytes
  for spec in "$@"; do
    name="${spec%%=*}"
    bytes="${spec#*=}"
    truncate -s "$bytes" "$vdir/$name"
  done
}

# --- 1. Partial-formats fixture (unmodified scripts/site-versions.sh)
mkdir -p "$out/partial/site"
cat > "$out/partial/versions.tsv" <<'TSV'
1.3.7	edition/1.3.7	html,epub,pdf,pdf-weasyprint
1.3.6	edition/1.3.6	html,epub,pdf,pdf-weasyprint
1.3.6-rc1	edition/1.3.6-rc1	html,pdf
1.3.5	edition/1.3.5	html,epub,pdf
TSV
populate_version "$out/partial/site" 1.3.7 yes \
  cll.pdf=6565854 cll-weasyprint.pdf=6577261 cll.epub=22306466
printf 'version=1.3.7\narchive_bytes=167142085\n' > "$out/partial/site/1.3.7/BUILD-INFO"
populate_version "$out/partial/site" 1.3.6 no \
  cll.pdf=6562537 cll-weasyprint.pdf=6577443 cll.epub=22352955
populate_version "$out/partial/site" 1.3.6-rc1 no cll.pdf=6500000
populate_version "$out/partial/site" 1.3.5 no \
  cll.pdf=4020445 cll.epub=19710698 cll-weasyprint.pdf=6500000

fixture_repo="${SITE_FIXTURE_REPOSITORY:-someone/fork}"
run_gen_index() { # <script> <tsv> <site-dir>
  # SITE_FIXTURE_SITE_URL, when set, is the fork's own Pages address;
  # without it the generator derives the address from the fixture
  # repository. OG_IMAGE_URL is forwarded only when the caller set it,
  # so an explicitly empty value turns the preview tag off.
  local extra=(SITE_VERSIONS_TSV="$2" SITE_GIT_DIR="$git_repo")
  if [ "${OG_IMAGE_URL+x}" = x ]; then extra+=("OG_IMAGE_URL=$OG_IMAGE_URL"); fi
  if [ -n "${SITE_FIXTURE_SITE_URL:-}" ]; then extra+=("SITE_URL=$SITE_FIXTURE_SITE_URL"); fi
  if [ -n "${SITE_FIXTURE_SERVER_URL:-}" ]; then
    env GITHUB_SERVER_URL="$SITE_FIXTURE_SERVER_URL" GITHUB_REPOSITORY="$fixture_repo" \
      "${extra[@]}" bash "$1" "$3" >/dev/null
  else
    env -u GITHUB_SERVER_URL GITHUB_REPOSITORY="$fixture_repo" \
      "${extra[@]}" bash "$1" "$3" >/dev/null
  fi
}

run_gen_index "$root/scripts/gen-site-index.sh" "$out/partial/versions.tsv" "$out/partial/site"

# --- 2. All-formats fixture (with a sandboxed site-versions.sh that registers
#        markdown as issue #569 does).
mkdir -p "$out/full/site" "$out/full/repo/scripts"
ln -s "$root/assets" "$out/full/repo/assets"
ln -s "$root/epub" "$out/full/repo/epub"
ln -s "$root/pages" "$out/full/repo/pages"
ln -s "$root/.env" "$out/full/repo/.env"
cp -p "$root/scripts/gen-site-index.sh" "$root/scripts/safe-rm-tree.sh" \
  "$root/scripts/epub_branding.rb" "$root/scripts/site-versions.sh" \
  "$root/scripts/update-served-sw.py" "$root/scripts/site-pages-lib.sh" \
  "$root/scripts/site_pages.py" "$out/full/repo/scripts/"

python3 - "$out/full/repo/scripts/site-versions.sh" <<'PY'
from pathlib import Path
import sys

p = Path(sys.argv[1])
text = p.read_text(encoding="utf-8")
if "markdown" not in text:
    text = text.replace(
        "SITE_FORMATS=()\n",
        "SITE_FORMAT_REGISTRY+=('markdown|markdown|Markdown|markdown|none')\nSITE_FORMATS=()\n",
    )
p.write_text(text, encoding="utf-8")
PY

cat > "$out/full/versions.tsv" <<'TSV'
1.5.0	edition/1.5.0	html,epub,epub-ruby,epub-tables,pdf,pdf-weasyprint,markdown
1.5.0-rc1	edition/1.5.0-rc1	html,epub,pdf
1.3.7	edition/1.3.7	html,epub,pdf,pdf-weasyprint
1.3.6	edition/1.3.6	html,epub,pdf,pdf-weasyprint
1.3.5	edition/1.3.5
1.3.4	edition/1.3.4
1.3.3	edition/1.3.3
1.3.2	edition/1.3.2
TSV

populate_version "$out/full/site" 1.5.0 yes \
  cll.pdf=6300000 cll-weasyprint.pdf=6300000 \
  cll.epub=6200000 cll-ruby.epub=6200000 cll-tables.epub=6200000
printf 'version=1.5.0\narchive_bytes=170000000\n' > "$out/full/site/1.5.0/BUILD-INFO"
# A real-format sw.js in both HTML forms of 1.5.0, as the book build
# writes it (checksums of the files as built, before the deploy's
# og:image step changes the pages).
python3 - "$out/full/site/1.5.0" <<'PY'
import base64
import hashlib
import json
import sys
from pathlib import Path

vdir = Path(sys.argv[1])
TEMPLATE = (
    "/* Generated by scripts/xhtml_postprocess_offline.rb. Do not edit. */\n"
    "'use strict';\n"
    "const BUILD = '@BUILD@';\n"
    "// [path relative to the book folder, Subresource Integrity value]\n"
    "const PRECACHE = @PRECACHE@;\n"
    "// Paths that the worker stores when a page first uses them.\n"
    "const LAZY = new Set(@LAZY@);\n"
    "const CACHE = 'cll-book:' + BUILD;\n"
)
FORMS = {
    "xhtml_section_chunks": ["index.html", "section-copyright.html"],
    "xhtml_no_chunks": ["index.html"],
}
for form, names in FORMS.items():
    folder = vdir / form
    entries = []
    for name in names:
        digest = hashlib.sha256((folder / name).read_bytes()).digest()
        entries.append([name, "sha256-" + base64.b64encode(digest).decode("ascii")])
    payload = json.dumps([entries, [], TEMPLATE], separators=(",", ":"), ensure_ascii=False)
    build = hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]
    out = TEMPLATE.replace("@BUILD@", build)
    out = out.replace("@PRECACHE@", "[\n" + ",\n".join(
        json.dumps(entry, separators=(",", ":")) for entry in entries) + "\n]")
    out = out.replace("@LAZY@", "[]")
    (folder / "sw.js").write_text(out, encoding="utf-8")
PY
populate_version "$out/full/site" 1.5.0-rc1 no cll.pdf=6300000 cll.epub=6200000
populate_version "$out/full/site" 1.3.7 no \
  cll.pdf=6565854 cll-weasyprint.pdf=6577261 cll.epub=22306466
populate_version "$out/full/site" 1.3.6 no \
  cll.pdf=6562537 cll-weasyprint.pdf=6577443 cll.epub=22352955
for old in 1.3.5 1.3.4 1.3.3 1.3.2; do
  populate_version "$out/full/site" "$old" no cll.pdf=4000000 cll.epub=20000000
done

run_gen_index "$out/full/repo/scripts/gen-site-index.sh" "$out/full/versions.tsv" "$out/full/site"

# --- 3. The archive copy of version 1.5.0.
mkdir -p "$out/archive"
cp -a "$out/full/site/1.5.0" "$out/archive/1.5.0"
bash "$root/scripts/gen-version-page.sh" "$out/archive/1.5.0" 1.5.0 \
  html,epub,epub-ruby,epub-tables,pdf,pdf-weasyprint,markdown "https://github.com/$fixture_repo" 1.3.7 >/dev/null
