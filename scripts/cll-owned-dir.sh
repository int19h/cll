#!/bin/bash
# Ownership-marker helper for folders and build slots cleared or replaced by
# scripts/diff_official and scripts/diff_upstream.
#
# Marker file: <dir>/.cll-generated
# Marker line: generated-by=<producer>
#
# An existing folder may be cleared only if:
#   1. It holds a regular non-symlink .cll-generated file naming one of the
#      allowed producers (--owner PRODUCER, repeatable), OR
#   2. --allow-legacy-diff-output is passed and the folder is a non-empty
#      legacy comparison output folder containing ONLY non-hidden regular files
#      (no subdirectories, no symbolic links, no dotfiles, no special files)
#      with extensions produced by the comparison writers: .html and .pdf.
#
# In every case, scripts/check-no-git-tree.sh also runs as a second line of
# defence so a Git worktree or storage directory dropped inside an owned folder
# is still preserved.
#
# Subcommands:
#   check [--label LABEL] [--allow-legacy-diff-output] --owner OWNER [--owner OWNER...] DIR
#   prepare --root ROOT [--label LABEL] [--allow-legacy-diff-output] --write-owner OWNER --owner OWNER [--owner OWNER...] DIR
#   check-file-slot [--label LABEL] PATH

set -euo pipefail
shopt -s inherit_errexit 2>/dev/null || true

script_dir="$(dirname "$(readlink -f "$0")")"
safe_rm_tree="$script_dir/safe-rm-tree.sh"
check_no_git_tree="$script_dir/check-no-git-tree.sh"
MARKER_NAME=".cll-generated"

fail() {
  echo "$*" >&2
  exit 1
}

usage() {
  echo "cll-owned-dir: usage: cll-owned-dir.sh <check|prepare|check-file-slot> ..." >&2
  exit 2
}

[ $# -ge 1 ] || usage
subcmd="$1"
shift

has_valid_owner_marker() { # <dir> <owner...>
  local dir="$1"
  shift
  local marker="$dir/$MARKER_NAME" line="" owner
  [ -f "$marker" ] && [ ! -L "$marker" ] || return 1
  IFS= read -r line < "$marker" || [ -n "$line" ] || return 1
  for owner in "$@"; do
    if [ "$line" = "generated-by=$owner" ]; then
      return 0
    fi
  done
  return 1
}

# Exact upgrade rule for unmarked legacy comparison output folders:
#   - non-empty directory
#   - every entry is a non-symlink, non-hidden regular file
#   - every filename ends with .html or .pdf (the sole extensions written by
#     the old scripts/diff.js + optional Prince PDF comparison pipeline)
check_legacy_diff_output() { # <dir> <out-reason-var>
  local dir="$1" reason_var="$2"
  local entries=() entry base
  local old_nullglob old_dotglob
  old_nullglob="$(shopt -p nullglob || true)"
  old_dotglob="$(shopt -p dotglob || true)"
  shopt -s nullglob dotglob
  entries=("$dir"/*)
  eval "$old_nullglob"
  eval "$old_dotglob"

  if [ "${#entries[@]}" -eq 0 ]; then
    printf -v "$reason_var" '%s' "directory is empty and has no $MARKER_NAME marker"
    return 1
  fi
  for entry in "${entries[@]}"; do
    base="$(basename -- "$entry")"
    if [ -L "$entry" ]; then
      printf -v "$reason_var" '%s' "contains symbolic link '$base' and has no $MARKER_NAME marker"
      return 1
    fi
    if [ -d "$entry" ]; then
      printf -v "$reason_var" '%s' "contains subdirectory '$base' and has no $MARKER_NAME marker"
      return 1
    fi
    if [ ! -f "$entry" ]; then
      printf -v "$reason_var" '%s' "contains non-regular entry '$base' and has no $MARKER_NAME marker"
      return 1
    fi
    case "$base" in
      .*)
        printf -v "$reason_var" '%s' "contains hidden file '$base' instead of a valid $MARKER_NAME marker"
        return 1
        ;;
      *.html|*.pdf)
        ;;
      *)
        printf -v "$reason_var" '%s' "contains unexpected file '$base' (only .html and .pdf regular files are accepted in unmarked legacy comparison folders)"
        return 1
        ;;
    esac
  done
  return 0
}

verify_dir_clearable() { # <label> <allow_legacy> <dir> <owner...>
  local label="$1" allow_legacy="$2" dir="$3"
  shift 3
  [ -n "$dir" ] || fail "refusing to clear empty $label"
  [ ! -L "$dir" ] \
    || fail "refusing to clear $label '$dir': path is a symbolic link; move or delete '$dir' by hand and rerun"
  [ -e "$dir" ] || return 0
  [ -d "$dir" ] \
    || fail "refusing to clear $label '$dir': path exists and is not a directory; move or delete '$dir' by hand and rerun"

  local git_err=""
  git_err="$("$check_no_git_tree" --label "$label" "$dir" 2>&1)" \
    || fail "$git_err; move or delete '$dir' by hand and rerun"

  if has_valid_owner_marker "$dir" "$@"; then
    return 0
  fi

  if [ "$allow_legacy" = yes ]; then
    local legacy_reason=""
    if check_legacy_diff_output "$dir" legacy_reason; then
      return 0
    fi
    fail "refusing to clear unmarked $label '$dir' ($legacy_reason); move or delete '$dir' by hand and rerun"
  fi

  if [ -e "$dir/$MARKER_NAME" ] || [ -L "$dir/$MARKER_NAME" ]; then
    fail "refusing to clear $label '$dir': invalid or unexpected $MARKER_NAME ownership marker; move or delete '$dir' by hand and rerun"
  fi
  fail "refusing to clear unmarked $label '$dir' (missing $MARKER_NAME ownership marker); move or delete '$dir' by hand and rerun"
}

case "$subcmd" in
  check)
    label="output path"
    allow_legacy=no
    owners=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --label) [ $# -ge 2 ] || usage; label="$2"; shift 2 ;;
        --allow-legacy-diff-output) allow_legacy=yes; shift ;;
        --owner) [ $# -ge 2 ] || usage; owners+=("$2"); shift 2 ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
      esac
    done
    [ $# -eq 1 ] && [ "${#owners[@]}" -ge 1 ] || usage
    verify_dir_clearable "$label" "$allow_legacy" "$1" "${owners[@]}"
    ;;

  prepare)
    root=""
    label="output path"
    allow_legacy=no
    write_owner=""
    owners=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --root) [ $# -ge 2 ] || usage; root="$2"; shift 2 ;;
        --label) [ $# -ge 2 ] || usage; label="$2"; shift 2 ;;
        --allow-legacy-diff-output) allow_legacy=yes; shift ;;
        --write-owner) [ $# -ge 2 ] || usage; write_owner="$2"; shift 2 ;;
        --owner) [ $# -ge 2 ] || usage; owners+=("$2"); shift 2 ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
      esac
    done
    [ $# -eq 1 ] && [ -n "$root" ] && [ -n "$write_owner" ] && [ "${#owners[@]}" -ge 1 ] || usage
    dir="$1"
    verify_dir_clearable "$label" "$allow_legacy" "$dir" "${owners[@]}"

    if [ ! -e "$dir" ]; then
      mkdir -p "$dir" || fail "cannot create $label '$dir'"
      [ -d "$dir" ] && [ ! -L "$dir" ] || fail "$label '$dir' must be a real directory"
      printf 'generated-by=%s\n' "$write_owner" > "$dir/$MARKER_NAME" \
        || fail "cannot write $MARKER_NAME in '$dir'"
    else
      # Write/refresh the ownership marker first, then remove every other entry
      # while keeping .cll-generated in place throughout the replacement.
      [ ! -L "$dir/$MARKER_NAME" ] && [ ! -d "$dir/$MARKER_NAME" ] \
        || fail "refusing to overwrite non-file $MARKER_NAME in '$dir'"
      printf 'generated-by=%s\n' "$write_owner" > "$dir/$MARKER_NAME" \
        || fail "cannot update $MARKER_NAME in '$dir'"
      shopt -s nullglob dotglob
      to_delete=()
      for entry in "$dir"/*; do
        base="$(basename -- "$entry")"
        [ "$base" = "$MARKER_NAME" ] && continue
        to_delete+=("$entry")
      done
      shopt -u nullglob dotglob
      if [ "${#to_delete[@]}" -gt 0 ]; then
        "$safe_rm_tree" --root "$root" "${to_delete[@]}"
      fi
    fi
    ;;

  check-file-slot)
    label="build file slot"
    if [ "${1:-}" = "--label" ]; then
      [ $# -ge 3 ] || usage
      label="$2"
      shift 2
    fi
    [ $# -eq 1 ] || usage
    slot="$1"
    [ ! -L "$slot" ] \
      || fail "refusing to clear $label '$slot': path is a symbolic link; move or delete '$slot' by hand and rerun"
    if [ -e "$slot" ]; then
      [ -f "$slot" ] \
        || fail "refusing to clear $label '$slot': expected a regular file, found a directory or special file; move or delete '$slot' by hand and rerun"
    fi
    ;;

  *)
    usage
    ;;
esac
