#!/bin/bash
# Copy tracked XML entity and stylesheet files into <builddir>/xml without
# copying xml/docbook-xsl-1.78.1.zip, wiping an unpacked
# <builddir>/xml/docbook-xsl-1.78.1 tree, copying a legacy pre-upgrade
# xml/docbook-xsl-1.78.1 directory from an older checkout, or writing through
# any symbolic link in <builddir>/xml.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: sync-build-xml.sh <src-xml-dir> <dst-xml-dir>" >&2; exit 2; }
src_dir="$1"
dst_dir="$2"

script_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"
subdir_guard="$script_dir/check-build-subdir.sh"

while [[ "$dst_dir" == */ && "$dst_dir" != "/" ]]; do
  dst_dir="${dst_dir%/}"
done

[ -d "$src_dir" ] || { echo "sync-build-xml.sh: missing source directory: $src_dir" >&2; exit 1; }
[ ! -L "$dst_dir" ] || { echo "sync-build-xml.sh: destination must not be a symbolic link: $dst_dir" >&2; exit 1; }

dst_parent="$(dirname -- "$dst_dir")"
dst_base="$(basename -- "$dst_dir")"
"$subdir_guard" check-builddir "$repo_root" "$dst_parent" --allow-outside
parent_real="$(realpath -m -- "$dst_parent")"
mkdir -p -- "$parent_real"
"$subdir_guard" check-tree "$parent_real" "$dst_base" --no-inner-symlinks
dst_real="$parent_real/$dst_base"
mkdir -p -- "$dst_real"

while IFS= read -r -d '' entry; do
  base="$(basename -- "$entry")"
  target="$dst_real/$base"
  [ ! -L "$target" ] || { echo "sync-build-xml.sh: refusing symbolic link in destination: $target" >&2; exit 1; }
  if [ -e "$target" ] && [ ! -f "$target" ]; then
    echo "sync-build-xml.sh: destination entry is not a regular file: $target" >&2
    exit 1
  fi
  tmp="$(mktemp "$dst_real/.sync-xml.XXXXXX")"
  if ! cp -pfL -- "$entry" "$tmp"; then
    unlink -- "$tmp" 2>/dev/null || true
    exit 1
  fi
  chmod 0644 -- "$tmp"
  mv -f -- "$tmp" "$target"
done < <(find "$src_dir" -maxdepth 1 \( -type f -o -type l \) \( -name '*.xsl' -o -name '*.ent' \) -print0)
