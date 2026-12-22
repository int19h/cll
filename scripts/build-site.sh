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
#
# The page of the version, index.html, comes from gen-version-page.sh (for
# the archive) and gen-site-index.sh (for the site).
#
# Two modes, set in the environment. Without one, both parts run.
#   BOOK_ONLY=1   make the book files, all but the diffs
#   DIFFS_ONLY=1  keep the book files already in <out-dir>/<version>/ and
#                 make only the diffs (issue #128: a published version
#                 serves the book files of its release)
#
# The build cache (issue #612). CLL_SITE_CACHE in the environment names a
# folder with the output of the two expensive steps. Without it, every step
# runs. An entry is a folder with a file named key, which lists the inputs
# of the step in plain lines. If it equals the key of this run, the output
# is reused. Otherwise the step runs and replaces the entry.
#
#   book/                key, files/     the book files (book_key)
#   diff_from_official/  key, index.html the built page of the annotated
#   diff_from_uncll/                     tree, before docbook-diff.py
#   diff_from_previous/                  finishes it (make_diff)
#
# Everything else is cheap and runs each time, so it needs no key.
#
# CLL_TOOLCHAIN       the versions of the tools of the HTML build. It is in
#                     every key.
# CLL_BOOK_TOOLCHAIN  the versions of the tools that only the book files
#                     need. It is in the key of the book files.
# scripts/build-versions.sh sets both.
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
# Toolchain: the base XML/HTML build tools. scripts/build-book.sh lists the
# tools of the other formats.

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
cache=""
if [ -n "${CLL_SITE_CACHE:-}" ]; then cache="$(mkdir -p "$CLL_SITE_CACHE" && cd "$CLL_SITE_CACHE" && pwd)"; fi

tools="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=site-versions.sh
. "$tools/site-versions.sh"
formats="$(site_formats "${FORMATS:-}")"
has() { site_has_format "$formats" "$1"; }
# The HTML archive is built with an empty preview address, so it has no
# og:image and no deployment address (issue #576). The deploy adds the
# tag to the served pages when it assembles the site. The reading bar
# links to the display repository (DISPLAY_REPO_URL from the deploy,
# else the workflow repository) when the caller has not set a source
# address explicitly. That source link is part of the book, not a
# deployment address.
export CLL_OG_IMAGE_URL=""
if [ -z "${CLL_BOOK_SOURCE_URL:-}" ]; then
  if [ -n "${DISPLAY_REPO_URL:-}" ]; then
    CLL_BOOK_SOURCE_URL="$DISPLAY_REPO_URL"
    export CLL_BOOK_SOURCE_URL
  elif [ -n "${GITHUB_REPOSITORY:-}" ]; then
    CLL_BOOK_SOURCE_URL="${GITHUB_SERVER_URL:-https://github.com}"
    CLL_BOOK_SOURCE_URL="${CLL_BOOK_SOURCE_URL%/}/$GITHUB_REPOSITORY"
    export CLL_BOOK_SOURCE_URL
  fi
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

# The variables that this script passes to a build of the version. They are
# in every key. If a build gets another variable, add it here.
build_env() {
  local name
  for name in CLL_BUILD_VERSION CLL_BOOK_SOURCE_URL CLL_OG_IMAGE_URL; do echo "$name=${!name-}"; done
}
# True when a cache entry was made from the inputs of this key.
cached() { # <entry> <key>
  [ -n "$cache" ] && [ -f "$cache/$1/key" ] && [ "$(< "$cache/$1/key")" = "$2" ]
}
# Replace a cache entry. The key comes last, so a stopped copy has none.
store() { # <entry> <key> <file or folder> <its name in the entry>
  [ -n "$cache" ] || return 0
  "$tools/safe-rm-tree.sh" --root "$cache" "$cache/$1"
  mkdir -p "$cache/$1"
  cp -pr "$3" "$cache/$1/$4"
  printf '%s\n' "$2" > "$cache/$1/key"
}

# The inputs of the book files. See the header of scripts/build-book.sh.
book_key() { # <commit>
  local f
  echo "book-build"
  echo "toolchain=${CLL_TOOLCHAIN:-} ${CLL_BOOK_TOOLCHAIN:-}"
  echo "commit=$1"
  echo "build_book_sha256=$(sha256sum < "$tools/build-book.sh" | cut -c1-64)"
  echo "plan=$(for f in ${formats//,/ }; do site_format_field "$f" 1-; done | paste -sd';')"
  build_env
}
has_book_files() { # <folder>
  local f
  if has html; then
    [ -s "$1/xhtml_section_chunks/index.html" ] && [ -s "$1/xhtml_no_chunks/index.html" ] || return 1
  fi
  for f in $(site_download_files "$formats" "$version"); do [ -s "$1/$f" ] || return 1; done
}

if [ -n "${DIFFS_ONLY:-}" ]; then
  # The diffs need only the sources, and their pages load their assets
  # from the xhtml_no_chunks/ that is already in place.
  if has html && [ ! -s "$dest/xhtml_no_chunks/index.html" ]; then
    echo "DIFFS_ONLY: no xhtml_no_chunks in $dest" >&2; exit 1
  fi
else
  commit="$(git rev-parse HEAD)"
  key="$(book_key "$commit")"
  if cached book "$key" && has_book_files "$cache/book/files"; then
    cp -pr "$cache/book/files/." "$dest/"
    echo "==> [$version] book files: reused ($formats)"
  else
    FORMATS="$formats" "$tools/build-book.sh" "$src" "$dest" "$version"
    store book "$key" "$dest" files
    echo "==> [$version] book files: built ($formats)"
  fi
  if [ -n "${BOOK_ONLY:-}" ]; then exit 0; fi
fi

# Produce one visual diff: the book of <src-tree> with the changes since
# <old-ref> marked, published as <dest>/<outname>/difference{,_prefixed}.html.
# The annotated tree and its build live under this src tree's build/ and
# are removed afterwards.
#
# The build of the tree is the expensive step, so its page is cached. The
# key holds a hash of the whole tree, and the tree holds the result of the
# annotation, the driver and the edited Makefile. So no list of tool files
# is necessary. To keep the key exact, nothing changes the tree between the
# hash and the build, and nothing but docbook-diff.py finish changes the
# page after the build. The labels are not in the key: only finish reads
# them.
make_diff() {
  local oldref="$1" outname="$2" oldlabel="$3"
  local d="$src/build/site_diff/$outname"
  local build=(env offline=no ./cll_build -n -T xhtml_nochunks)
  local tree key page how
  mkdir -p "$src/build/site_diff"
  "$tools/safe-rm-tree.sh" --root "$src/build/site_diff" "$d"; mkdir -p "$d"
  # A copy of the version's tracked files, without what the HTML build does
  # not use. A build of the book leaves other files in the tree, and they
  # must not reach the comparison or its key.
  git -C "$src" ls-files -z -- . ':!official' ':!orig' ':!epub' ':!coverage' \
    | tar -C "$src" --null -T - -cf - | tar -C "$d" -xf -
  mkdir -p "$d/build"
  python3 "$tools/docbook-diff.py" --repo "$src" --stats "$d/build/dbdiff-stats.json" \
    "$oldref" "$d" "$d"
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
  #
  # build/ holds only the statistics, which have timings and which only
  # finish reads.
  tree="$(cd "$d" && tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
    --exclude=./build -cf - . | sha256sum | cut -c1-64)"
  key="$(echo "comparison-build"; echo "toolchain=${CLL_TOOLCHAIN:-}"; echo "command=${build[*]}"
    build_env; echo "tree=$tree")"
  page="$cache/$outname/index.html"
  if cached "$outname" "$key" && [ -s "$page" ]; then
    how="reused the built page"
  else
    how="built the page"
    page="$d/build/xhtml_no_chunks/index.html"
    ( cd "$d" && "${build[@]}" )
    [ -s "$page" ] || { echo "no diff output for $outname" >&2; exit 1; }
    store "$outname" "$key" "$page" index.html
  fi
  echo "==> [$version] $outname: $how (tree ${tree:0:12})"
  "$tools/safe-rm-tree.sh" --root "$dest" "$dest/$outname"
  python3 "$tools/docbook-diff.py" finish "$page" "$dest/$outname" \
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

echo "==> [$version] done: $dest"
