#!/bin/bash
# Copy tracked XML entity and stylesheet files into <builddir>/xml without
# copying xml/docbook-xsl-1.78.1.zip, wiping an unpacked
# <builddir>/xml/docbook-xsl-1.78.1 tree, or copying a legacy pre-upgrade
# xml/docbook-xsl-1.78.1 directory from an older checkout.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: sync-build-xml.sh <src-xml-dir> <dst-xml-dir>" >&2; exit 2; }
src_dir="$1"
dst_dir="$2"

[ -d "$src_dir" ] || { echo "sync-build-xml.sh: missing source directory: $src_dir" >&2; exit 1; }
[ ! -L "$dst_dir" ] || { echo "sync-build-xml.sh: destination must not be a symbolic link: $dst_dir" >&2; exit 1; }
mkdir -p "$dst_dir"

find "$src_dir" -maxdepth 1 \( -type f -o -type l \) \( -name '*.xsl' -o -name '*.ent' \) -print0 \
  | while IFS= read -r -d '' entry; do
      base="$(basename -- "$entry")"
      cp -pfL -- "$entry" "$dst_dir/$base"
    done
