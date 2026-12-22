#!/bin/bash
#
# Build the book files of one version from its source tree: the HTML and
# the downloadable files. scripts/build-site.sh calls it when it has no
# cached book files.
#
#   scripts/build-book.sh <src-tree> <dest> <version>
#
# <src-tree>  a checked-out worktree of the version's source
# <dest>      the folder that gets the files, <out-dir>/<version>/
# <version>   the version label, e.g. 1.3
#
# FORMATS in the environment lists the formats to build, comma-separated.
# The version's own build reads CLL_BUILD_VERSION, CLL_BOOK_SOURCE_URL and
# CLL_OG_IMAGE_URL from the environment.
#
# The build cache reuses the book files as long as their inputs stay the
# same (book_key in scripts/build-site.sh). The key holds the hash of this
# script and the registry line of each format. It does not hold the hash of
# site-versions.sh or of any other script. So before this script uses
# another helper, script or variable, add that input to book_key.
# scripts/test-site-versions.sh checks the helpers and the scripts.
#
# A listed format whose tool is missing is an error, so a release never
# lacks a file that its row lists.
#
# Toolchain: the base XML/HTML build tools, Prince for pdf, and Java,
# rsvg-convert and fc-match for epub. WeasyPrint and Typst use their native
# cll_build targets and the version's pinned installers. ConTeXt uses its
# isolated container launcher.
set -euo pipefail
src="$(cd "${1:?usage: build-book.sh <src-tree> <dest> <version>}" && pwd)"
dest="$(cd "${2:?missing destination}" && pwd)"
version="${3:?missing version}"
tools="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=site-versions.sh
. "$tools/site-versions.sh"
formats="$(site_formats "${FORMATS:-}")"
has() { site_has_format "$formats" "$1"; }
cd "$src"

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
  command -v "$2" >/dev/null 2>&1 || { echo "build-book.sh: $1 needs $2, which is missing" >&2; exit 1; }
}
need_launcher() { # <format> <launcher>
  [ -x "$src/$2" ] || { echo "build-book.sh: $1 needs $2, which version $version does not have" >&2; exit 1; }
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
