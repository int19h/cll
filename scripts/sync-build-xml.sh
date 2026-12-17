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
mkdir -p -- "$dst_dir"

while IFS= read -r -d '' entry; do
  base="$(basename -- "$entry")"
  tmp="$(mktemp "$dst_dir/.sync-xml.XXXXXX")"
  if ! cp -pfL -- "$entry" "$tmp"; then
    unlink -- "$tmp" 2>/dev/null || true
    exit 1
  fi
  chmod 0644 -- "$tmp"
  mv -f -- "$tmp" "$dst_dir/$base"
done < <(find "$src_dir" -maxdepth 1 \( -type f -o -type l \) \( -name '*.xsl' -o -name '*.ent' \) -print0)
