#!/bin/bash
# Prepare and patch <builddir>/xml/docbook-xsl-1.78.1 from tracked
# xml/docbook-xsl-1.78.1.zip (or fallback <builddir>/docbook-xsl-1.78.1.zip).
#
# Validates the destination hierarchy under <builddir> before trusting any
# cached tree, opening locks, deleting, unpacking, or patching files so no
# symbolic link can redirect writes or deletes outside <builddir> (issues #541,
# PR #546 A1-A3).
set -euo pipefail

quiet_if_ready="no"
if [ "${1:-}" = "--quiet-if-ready" ]; then
  quiet_if_ready="yes"
  shift
fi

[ $# -eq 1 ] || { echo "usage: prepare-docbook-xsl.sh [--quiet-if-ready] <builddir>" >&2; exit 2; }
builddir="$1"

script_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"
subdir_guard="$script_dir/check-build-subdir.sh"
safe_rm_tree="$script_dir/safe-rm-tree.sh"
patcher="$script_dir/docbook-index-language.rb"

"$subdir_guard" check-builddir "$repo_root" "$builddir" --allow-outside
build_real="$(realpath -m -- "$builddir")"
mkdir -p -- "$build_real"

validate_xsl_destination() {
  "$subdir_guard" check-tree "$build_real" xml --no-inner-symlinks
  "$subdir_guard" check-file-slot "$build_real" docbook-xsl-1.78.1.zip
  "$subdir_guard" check-file-slot "$build_real" .docbook-xsl.lock
}

validate_xsl_destination

run_locked() {
  validate_xsl_destination
  mkdir -p -- "$build_real/xml"

  local xsl_zip="$repo_root/xml/docbook-xsl-1.78.1.zip"
  local xsl_display_zip="xml/docbook-xsl-1.78.1.zip"
  local expected_md5="51ed42fe67ed513763c5bd9f1abd680b"

  if [ -f "$xsl_zip" ] \
    && [ "$(md5sum "$xsl_zip" 2>&1)" = "$expected_md5  $xsl_zip" ]; then
    if [ "$quiet_if_ready" != "yes" ]; then
      echo "xsl already downloaded; if you think this is in error, delete $xsl_display_zip"
    fi
  else
    xsl_zip="$build_real/docbook-xsl-1.78.1.zip"
    xsl_display_zip="$builddir/docbook-xsl-1.78.1.zip"
    if [ -f "$xsl_zip" ] && [ ! -L "$xsl_zip" ] \
      && [ "$(md5sum "$xsl_zip" 2>&1)" = "$expected_md5  $xsl_zip" ]; then
      if [ "$quiet_if_ready" != "yes" ]; then
        echo "xsl already downloaded in $xsl_display_zip; if you think this is in error, delete $xsl_display_zip"
      fi
    else
      "$safe_rm_tree" --root "$build_real" "$xsl_zip" "$build_real/xml/docbook-xsl-1.78.1"
      local tmp_zip
      tmp_zip="$(mktemp "$build_real/.docbook-xsl-zip.XXXXXX")"
      if ! wget https://astuteinternet.dl.sourceforge.net/project/docbook/docbook-xsl/1.78.1/docbook-xsl-1.78.1.zip -O "$tmp_zip"; then
        unlink -- "$tmp_zip" 2>/dev/null || true
        exit 1
      fi
      if [ "$(md5sum "$tmp_zip" 2>&1)" != "$expected_md5  $tmp_zip" ]; then
        unlink -- "$tmp_zip" 2>/dev/null || true
        echo "prepare-docbook-xsl.sh: downloaded DocBook XSL archive failed MD5 verification" >&2
        exit 1
      fi
      chmod 0644 -- "$tmp_zip"
      mv -f -- "$tmp_zip" "$xsl_zip"
    fi
  fi

  local xsl_dir="$build_real/xml/docbook-xsl-1.78.1"
  local stamp="$xsl_dir/.cll-prepared"
  if [ -d "$xsl_dir" ] \
    && [ -f "$xsl_dir/xhtml/autoidx.xsl" ] \
    && [ "$(find -P "$xsl_dir" ! -name '.cll-prepared' | sort | wc -l 2>&1)" = '1945' ]; then
    if [ "$quiet_if_ready" != "yes" ]; then
      echo "xsl already unpacked; if you think this is in error, delete $builddir/xml/docbook-xsl-1.78.1/ and/or $xsl_display_zip"
    fi
    ruby "$patcher" --root "$build_real" "$xsl_dir/xhtml/autoidx.xsl"
    if [ ! -f "$stamp" ] \
      || [ "$xsl_zip" -nt "$stamp" ] \
      || [ "$patcher" -nt "$stamp" ] \
      || [ "$script_dir/prepare-docbook-xsl.sh" -nt "$stamp" ] \
      || [ "$subdir_guard" -nt "$stamp" ] \
      || [ "$xsl_dir/xhtml/autoidx.xsl" -nt "$stamp" ]; then
      : > "$stamp"
      chmod 0644 -- "$stamp"
    fi
  else
    "$safe_rm_tree" --root "$build_real" "$xsl_dir"
    local tmp_unpack
    tmp_unpack="$(mktemp -d "$build_real/xml/.docbook-xsl-unpack.XXXXXX")"
    if ! unzip -q "$xsl_zip" -d "$tmp_unpack"; then
      "$safe_rm_tree" --root "$build_real" "$tmp_unpack"
      exit 1
    fi
    local inner_link
    inner_link="$(find -P "$tmp_unpack" -type l -print -quit)"
    if [ -n "$inner_link" ] \
      || [ ! -d "$tmp_unpack/docbook-xsl-1.78.1" ] \
      || [ ! -f "$tmp_unpack/docbook-xsl-1.78.1/xhtml5/docbook.xsl" ] \
      || [ ! -f "$tmp_unpack/docbook-xsl-1.78.1/xhtml5/chunk.xsl" ] \
      || [ ! -f "$tmp_unpack/docbook-xsl-1.78.1/xhtml/autoidx.xsl" ] \
      || [ "$(find -P "$tmp_unpack/docbook-xsl-1.78.1" ! -name '.cll-prepared' | sort | wc -l 2>&1)" != '1945' ]; then
      "$safe_rm_tree" --root "$build_real" "$tmp_unpack"
      echo -e "\n\nI don't see valid unpacked xsl in $builddir/xml/docbook-xsl-1.78.1; bailing.\n\n" >&2
      exit 1
    fi
    if ! ruby "$patcher" --root "$build_real" "$tmp_unpack/docbook-xsl-1.78.1/xhtml/autoidx.xsl"; then
      "$safe_rm_tree" --root "$build_real" "$tmp_unpack"
      exit 1
    fi
    : > "$tmp_unpack/docbook-xsl-1.78.1/.cll-prepared"
    chmod 0644 -- "$tmp_unpack/docbook-xsl-1.78.1/.cll-prepared"
    mv -- "$tmp_unpack/docbook-xsl-1.78.1" "$xsl_dir"
    rmdir -- "$tmp_unpack"
  fi
}

if command -v flock >/dev/null 2>&1; then
  (
    exec 9>>"$build_real/.docbook-xsl.lock"
    flock 9
    run_locked
  )
else
  run_locked
fi
