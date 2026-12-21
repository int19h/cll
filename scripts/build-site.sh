#!/bin/bash
#
# Build one published version of the book site into an output directory.
#
#   scripts/build-site.sh <src-tree> <version> <baseline-ref> <out-dir> \
#                         [<previous-ref> <previous-label>]
#
# <src-tree>  a checked-out worktree of the version's source (its own
#             cll_build / scripts / chapters are used to build it, so
#             each version builds with its own build system)
# <version>   the version label, e.g. 1.3
# <baseline-ref>
#             the git revision of the UnCLL 1.2.16 sources (normally
#             origin/baseline/uncll-1.2.16), the old side of
#             diff_from_uncll; pass "" to skip that diff.
# <out-dir>   site root; output goes to <out-dir>/<version>/
# <previous-ref> <previous-label>
#             the git revision of the previous release's sources (e.g.
#             origin/edition/1.3.4) and the label to link it under (e.g.
#             v1.3.4). Omit both for the oldest version, whose predecessor
#             is the UnCLL baseline: diff_from_previous then mirrors
#             diff_from_uncll for layout parity, without its own link.
#
# Git revisions are resolved in the repository of <src-tree>.
#
# FORMATS in the environment lists the formats to build, comma-separated
# (see scripts/site-versions.sh). It defaults to html,epub,pdf.
#
# Produces under <out-dir>/<version>/, for the listed formats only:
#   xhtml_section_chunks/   per-section browsable HTML        (html)
#   xhtml_no_chunks/        single-page HTML                  (html)
#   diff_from_official/     difference.html, difference_prefixed.html:
#                           the whole book with the changes since the
#                           official CLL 1.1 marked in place  (html)
#   diff_from_uncll/        same, since UnCLL 1.2.16          (html)
#   diff_from_previous/     same, since the previous release  (html)
#   cll.epub                                                  (epub)
#   cll-ruby.epub           most glosses over their words     (epub-ruby)
#   cll-tables.epub         one table per printed line        (epub-tables)
#   cll.pdf                 made by Prince                    (pdf)
#   cll-weasyprint.pdf      made by WeasyPrint                (pdf-weasyprint)
#   cll-typst.pdf           made by Typst                     (pdf-typst)
#   cll-context.pdf         made by ConTeXt                   (pdf-context)
#   index.html              version landing page              (always)
#
# A listed format whose tool is missing is an error, so a release never
# lacks a file that its row lists.
#
# DIFFS_ONLY=1 in the environment keeps the book files already in
# <out-dir>/<version>/ and makes only the diffs and index.html (issue
# #128: a published version serves the book files of its release).
#
# The diffs are computed on the DocBook sources (issue #127):
# scripts/docbook-diff.py writes annotated chapters into a copy of the
# version's tree (DocBook revisionflag on changed words and blocks,
# deleted material re-inserted, notes where moved material was), which is
# then built as xhtml_no_chunks. The driver is scripts/docbook-diff.xsl,
# around DocBook XSL's xhtml/changebars.xsl, unless that version's
# scripts/Makefile names xhtml5/docbook.xsl. Then the driver is
# scripts/docbook-diff-html5.xsl (issue #209). The diff pages load their
# images and CSS from the version's own xhtml_no_chunks/.
#
# Toolchain: the base XML/HTML build tools, Prince for pdf, and Java,
# rsvg-convert and fc-match for epub. WeasyPrint and Typst use their native
# cll_build targets and the version's pinned installers. ConTeXt uses its
# isolated container launcher.

# The source of "the official CLL 1.1" for diff_from_official: the tag
# v1.1-2016-08-26-html (commit 6c0556c7), the sources of "Version 1.1,
# Generated 2016-08-26", the build that lojban.org publishes at
# https://lojban.org/publications/cll/cll_v1.1_xhtml-section-chunks/
# (maintainer decision, issue #127). Its chapters are identical to those of
# bb905337, the source of the 2016 copy the site compared against before.
# The commit is named rather than the tag because the site workflow fetches
# branches only; the commit is on baseline/uncll-1.2.16. (The 2019-11-14
# official build, tag v1.1-2019-11-14-html, is efb2d7e4.)
CLL11_SOURCE="${CLL11_SOURCE:-6c0556c7b17f96b3bf41e8123ba18ef4868e056a}"
CLL11_LABEL="${CLL11_LABEL:-CLL 1.1 (the official book)}"
set -euo pipefail

src="$(cd "${1:?usage: build-site.sh <src-tree> <version> <baseline-ref> <out-dir> [<previous-ref> <previous-label>]}" && pwd)"
version="${2:?missing version}"
baseline="${3-}"
outdir="$(mkdir -p "${4:?missing out-dir}" && cd "$4" && pwd)"
previous="${5-}"
prevlabel="${6-}"

tools="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=site-versions.sh
. "$tools/site-versions.sh"
formats="$(site_formats "${FORMATS:-}")"
has() { site_has_format "$formats" "$1"; }
# The HTML archive is built with an empty preview address, so it has no
# og:image and no website address (issue #576). The deploy adds the tag
# to the served pages when it assembles the site. A fork's book links to
# its own repository: derive the reading-bar source address from the
# Actions context when the caller has not set it.
export CLL_OG_IMAGE_URL=""
if [ -z "${CLL_BOOK_SOURCE_URL:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
  CLL_BOOK_SOURCE_URL="${GITHUB_SERVER_URL:-https://github.com}"
  CLL_BOOK_SOURCE_URL="${CLL_BOOK_SOURCE_URL%/}/$GITHUB_REPOSITORY"
  export CLL_BOOK_SOURCE_URL
fi

# The previous-release arguments come as a pair: both empty (the oldest
# version, whose predecessor is the UnCLL baseline) or both set — and a
# supplied previous revision must actually exist. Fail fast rather than
# publish a missing or falsely labelled diff.
if { [ -n "$previous" ] && [ -z "$prevlabel" ]; } || { [ -z "$previous" ] && [ -n "$prevlabel" ]; }; then
  echo "build-site.sh: <previous-ref> and <previous-label> must be given together (got '$previous' / '$prevlabel')" >&2
  exit 1
fi
need_rev() { # <rev> <what>
  git -C "$src" rev-parse -q --verify "$1^{commit}" >/dev/null || {
    echo "build-site.sh: $2 '$1' is not a commit in the repository of $src" >&2
    exit 1
  }
}
if has html; then
  [ -z "$previous" ] || need_rev "$previous" "previous release"
  [ -z "$baseline" ] || need_rev "$baseline" "baseline"
  # An HTML version requires the official comparison commit.
  need_rev "$CLL11_SOURCE" "CLL 1.1 source (CLL11_SOURCE)"
fi

dest="$outdir/$version"
if [ -z "${DIFFS_ONLY:-}" ]; then "$tools/safe-rm-tree.sh" --root "$outdir" "$dest"; fi
mkdir -p "$dest"
cd "$src"
# Annotated comparison trees have no Git metadata. Resolve the edition's
# version here and pass it to those copies and any container launcher.
if [ -x scripts/build-version.sh ]; then
  CLL_BUILD_VERSION="$(scripts/build-version.sh)"
  export CLL_BUILD_VERSION
fi

if [ -n "${DIFFS_ONLY:-}" ]; then
  # A published version keeps the book files of its release (restored into
  # <out-dir>/<version>/ by build-versions.sh); only the comparison pages
  # and the landing page are made again. The diffs need only the sources,
  # and their pages load their assets from the restored xhtml_no_chunks/.
  if has html && [ ! -s "$dest/xhtml_no_chunks/index.html" ]; then
    echo "DIFFS_ONLY: no restored xhtml_no_chunks in $dest" >&2; exit 1
  fi
  echo "==> [$version] keeping the released book files; rebuilding the diffs only"
else
echo "==> [$version] formats: $formats"
if has html; then
  echo "==> [$version] building xhtml_section_chunks + xhtml_no_chunks in $src"
  mkdir -p "$src/build"
  "$tools/safe-rm-tree.sh" --root "$src/build" "$src/build/xhtml_section_chunks" \
    "$src/build/xhtml_section_chunks.done" "$src/build/xhtml_no_chunks" \
    "$src/build/xhtml_no_chunks.done" "$src/build/cll.xml" \
    "$src/build/cll_processed_xhtml.xml"
  for target in $(site_format_field html 4); do
    ./cll_build -n -T "$target"
  done
  [ -s build/xhtml_section_chunks/index.html ] || { echo "no section-chunks output" >&2; exit 1; }
  [ -s build/xhtml_no_chunks/index.html ]      || { echo "no no-chunks output" >&2; exit 1; }

  "$tools/safe-rm-tree.sh" --root "$dest" "$dest/xhtml_section_chunks" "$dest/xhtml_no_chunks"
  cp -pr build/xhtml_section_chunks "$dest/xhtml_section_chunks"
  cp -pr build/xhtml_no_chunks      "$dest/xhtml_no_chunks"
  find "$dest" -name 'sed*' -type f -delete 2>/dev/null || true
fi

# Build one downloadable file and copy it into <dest>. The output of an
# earlier build is removed first, so a stale file never passes.
download() { # <format> <file> <command...>
  local fmt="$1" file="$2"; shift 2
  echo "==> [$version] building $file ($fmt)"
  rm -f "build/$file"
  "$@"
  [ -s "build/$file" ] || { echo "no $file output" >&2; exit 1; }
  cp -p "build/$file" "$dest/$file"
}
need_tool() { # <format> <command>
  command -v "$2" >/dev/null 2>&1 || { echo "build-site.sh: $1 needs $2, which is missing" >&2; exit 1; }
}
need_launcher() { # <format> <launcher>
  [ -x "$src/$2" ] || { echo "build-site.sh: $1 needs $2, which version $version does not have" >&2; exit 1; }
}
# Install optional native dependencies only for the requested formats.
# Each version supplies its own pinned installer and build target.
for toolchain in $(site_toolchains "$formats"); do
  case "$toolchain" in
    prince) need_tool pdf prince ;;
    java)
      need_tool epub java
      need_tool epub rsvg-convert
      need_tool epub fc-match ;;
    weasyprint)
      need_launcher pdf-weasyprint scripts/install-weasyprint.sh
      ./scripts/install-weasyprint.sh ;;
    typst)
      need_launcher pdf-typst scripts/install_typst.sh
      ./scripts/install_typst.sh build/typst-tools
      export TYPST="$src/build/typst-tools/typst" ;;
    base|container) ;;
    *) echo "unsupported toolchain: $toolchain" >&2; exit 1 ;;
  esac
done
for f in ${formats//,/ }; do
  [ "$f" != html ] || continue
  file="$(site_format_file "$f" "$version")"
  target="$(site_format_field "$f" 4)"
  # Prince's make target uses a completion marker rather than the PDF.
  # Remove that marker as well as the file before a fresh build.
  rm -f "build/$target.done"
  if [ "$(site_format_field "$f" 5)" = container ]; then
    need_launcher "$f" "$target"
    download "$f" "$file" "./$target"
  else
    download "$f" "$file" ./cll_build -n -T "$target"
  fi
done
fi  # DIFFS_ONLY

# Produce one visual diff: the book of <src-tree> with the changes since
# <old-ref> marked, published as <dest>/<outname>/difference{,_prefixed}.html.
# The annotated tree and its build live under this src tree's build/ and
# are removed afterwards.
make_diff() {
  local oldref="$1" outname="$2" oldlabel="$3"
  local d="$src/build/site_diff/$outname"
  mkdir -p "$src/build/site_diff"
  "$tools/safe-rm-tree.sh" --root "$src/build/site_diff" "$d"; mkdir -p "$d"
  # a copy of the version's tree, without what the HTML build does not use
  tar -C "$src" --exclude=./.git --exclude=./build --exclude=./official \
      --exclude=./orig --exclude=./epub --exclude=./coverage -cf - . | tar -C "$d" -xf -
  mkdir -p "$d/build"
  python3 "$tools/docbook-diff.py" --repo "$src" --stats "$d/build/dbdiff-stats.json" \
    "$oldref" "$src" "$d"
  # Choose the driver from the version's own Makefile, before the line
  # below replaces it. A version that still imports xhtml/docbook.xsl
  # keeps today's driver. Only a version that names the xhtml5 base
  # uses the new one, so this can merge before that base does.
  diff_driver=docbook-diff.xsl
  if grep -q -F 'xhtml5/docbook.xsl' "$d/scripts/Makefile"; then
    diff_driver=docbook-diff-html5.xsl
  fi
  cp "$tools/$diff_driver" "$d/xml/docbook2html_diff.xsl"
  cp "$tools/docbook-diff-style.xsl" "$d/xml/docbook-diff-style.xsl"
  echo "==> [$version] comparison driver for $outname: $diff_driver"
  sed -i 's|^\(xhtml_nochunks: xsl_file = \).*|\1xml/docbook2html_diff.xsl|' "$d/scripts/Makefile"
  grep -qx 'xhtml_nochunks: xsl_file = xml/docbook2html_diff.xsl' "$d/scripts/Makefile" || {
    echo "build-site.sh: cannot point $d/scripts/Makefile at the diff stylesheet" >&2
    exit 1
  }
  # A comparison page needs no offline worker (issue #205). Since #246, the
  # HTML build writes one unless the make variable offline is "no", and its
  # file checks could stop a comparison build.
  ( cd "$d" && offline=no ./cll_build -n -T xhtml_nochunks )
  [ -s "$d/build/xhtml_no_chunks/index.html" ] || { echo "no diff output for $outname" >&2; exit 1; }
  "$tools/safe-rm-tree.sh" --root "$dest" "$dest/$outname"
  python3 "$tools/docbook-diff.py" finish "$d/build/xhtml_no_chunks/index.html" "$dest/$outname" \
    --old-label "$oldlabel" --new-label "$version" --assets ../xhtml_no_chunks/ \
    --stats "$d/build/dbdiff-stats.json"
  "$tools/safe-rm-tree.sh" --root "$src/build/site_diff" "$d"
}

# The diffs are HTML pages that load their assets from xhtml_no_chunks/,
# so only a version with html has them.
"$tools/safe-rm-tree.sh" --root "$dest" "$dest/diff_from_official" "$dest/diff_from_uncll" "$dest/diff_from_previous"
if has html; then
  if [ -n "$baseline" ]; then
    echo "==> [$version] diffing vs UnCLL baseline ($baseline)"
    make_diff "$baseline" diff_from_uncll "UnCLL 1.2.16"
  else
    echo "==> [$version] no baseline; skipping diff"
  fi

  echo "==> [$version] diffing vs official CLL 1.1 ($CLL11_SOURCE)"
  make_diff "$CLL11_SOURCE" diff_from_official "$CLL11_LABEL"

  if [ -n "$previous" ]; then
    echo "==> [$version] diffing vs previous release ($prevlabel, $previous)"
    make_diff "$previous" diff_from_previous "$prevlabel"
  elif [ -d "$dest/diff_from_uncll" ]; then
    # oldest published version: its predecessor is the UnCLL baseline
    echo "==> [$version] no previous release; mirroring diff_from_uncll as diff_from_previous"
    "$tools/safe-rm-tree.sh" --root "$dest" "$dest/diff_from_previous"
    cp -pr "$dest/diff_from_uncll" "$dest/diff_from_previous"
  fi
else
  echo "==> [$version] no html format; skipping the diffs"
fi

prerelease=""
site_is_prerelease "$version" && prerelease=" ($(site_prerelease_label "$version"))"
{
cat <<HTML
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>The Contemporary Lojban Language &mdash; $version</title>
<style>body{font:16px/1.5 system-ui,sans-serif;max-width:44rem;margin:3rem auto;padding:0 1rem}
h1{font-size:1.5rem}a{color:#0b6}li{margin:.4rem 0}.muted{color:#666;font-size:.9rem}</style>
</head><body>
<h1>The Contemporary Lojban Language &mdash; version $version$prerelease</h1>
<p class="muted">An unofficial publication, community edition (not by the LLG).</p>
<ul>
HTML
echo '<li>'
site_format_links "$dest" "$version" ""
echo '</li>'
if [ -s "$dest/diff_from_official/difference.html" ]; then
  echo '<li><a href="diff_from_official/difference.html">Changes marked vs CLL&nbsp;1.1 (the official book)</a>
    &middot; <a href="diff_from_official/difference_prefixed.html">(with text markers)</a></li>'
fi
if [ -s "$dest/diff_from_uncll/difference.html" ]; then
  echo '<li><a href="diff_from_uncll/difference.html">Changes marked vs UnCLL&nbsp;1.2.16</a>
    &middot; <a href="diff_from_uncll/difference_prefixed.html">(with text markers)</a></li>'
fi
if [ -n "$prevlabel" ] && [ -s "$dest/diff_from_previous/difference.html" ]; then
  echo '<li><a href="diff_from_previous/difference.html">Changes marked vs '"$prevlabel"' (previous release)</a>
    &middot; <a href="diff_from_previous/difference_prefixed.html">(with text markers)</a></li>'
fi
cat <<HTML
</ul>
HTML
# Without a site address (a local build with no SITE_URL and no
# GITHUB_REPOSITORY), the archive start page omits the list link rather
# than naming another site.
if [ -n "$SITE_URL" ]; then
  printf '<p class="muted"><a href="%s">All versions</a></p>\n' "$SITE_URL"
fi
cat <<HTML
</body></html>
HTML
} > "$dest/index.html"

echo "==> [$version] done: $dest"
