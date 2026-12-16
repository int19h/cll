#!/bin/bash
# External ownership-record helper for folders and build slots cleared or
# replaced by scripts/Makefile, scripts/diff_official, and scripts/diff_upstream.
#
# No marker file is ever placed inside an output folder. Instead, each owned
# folder <root>/<name> has an external record at <root>/.cll-owned/<name>:
#   generated-by=<producer>
#   realpath=<resolved-dir>
#   dev_ino=<device>:<inode>
#
# The record is written before the folder is created and removed after the
# folder is removed. Because the record binds both canonical path and
# device:inode (and symbolic links are always refused), a folder linked,
# renamed, or recreated by the user is never covered by a stale sibling record.
#
# Upgrade paths when no external record exists at <root>/.cll-owned/<name>:
#   1. An empty real directory (not a symbolic link and not a mount point /
#      separate device from <root>) holds no user data, so it is adopted and
#      its external record is written.
#   2. With --allow-legacy-diff-output: a non-empty legacy comparison output
#      folder whose top level contains only non-hidden, non-symlink regular
#      files ending in .html or .pdf and zero, one, or both real (non-symlink)
#      subdirectories named diff_old_xhtml_no_chunks and
#      diff_new_xhtml_no_chunks (plus an optional harmless .cll-generated
#      regular file from round 9 builds).
#   3. A folder carrying a valid in-folder .cll-generated regular file from a
#      round 9 build naming an allowed --owner.
#
# scripts/check-no-git-tree.sh also runs (unless --skip-git-tree-check is set
# for build/upstream-tree itself) as a second line of defence.
#
# Subcommands:
#   check --root ROOT [--label LABEL] [--allow-legacy-diff-output] [--skip-git-tree-check] --owner OWNER... DIR
#   create --root ROOT [--label LABEL] --write-owner OWNER DIR
#   remove-unchecked --root ROOT DIR   (unchecked clear for scripts/Makefile, issue #532)
#   clean-root ROOT                    (retire recorded folders and .cll-owned for make clean)
#   clear-if-exists --root ROOT [--label LABEL] [--allow-legacy-diff-output] [--skip-git-tree-check] --owner OWNER... DIR
#   prepare --root ROOT [--label LABEL] [--allow-legacy-diff-output] --write-owner OWNER --owner OWNER... DIR
#   check-file-slot [--label LABEL] PATH

set -euo pipefail
shopt -s inherit_errexit 2>/dev/null || true

script_dir="$(dirname "$(readlink -f "$0")")"
safe_rm_tree="$script_dir/safe-rm-tree.sh"
check_no_git_tree="$script_dir/check-no-git-tree.sh"
OWNED_REG_NAME=".cll-owned"
ROUND9_MARKER_NAME=".cll-generated"

fail() {
  echo "$*" >&2
  exit 1
}

usage() {
  echo "cll-owned-dir: usage: cll-owned-dir.sh <check|create|remove-unchecked|clean-root|clear-if-exists|prepare|check-file-slot> ..." >&2
  exit 2
}

[ $# -ge 1 ] || usage
subcmd="$1"
shift

resolve_root_and_record() { # <root> <dir> <out-root-real> <out-rec-file> <out-expected-dir>
  local root_arg="$1" dir_arg="$2" out_root="$3" out_rec="$4" out_exp="$5"
  local r_real base reg_dir
  r_real="$(realpath -- "$root_arg")" || fail "cannot resolve root '$root_arg'"
  [ -d "$r_real" ] || fail "root '$root_arg' is not a directory"
  base="$(basename -- "${dir_arg%/}")"
  [ -n "$base" ] && [ "$base" != "." ] && [ "$base" != ".." ] && [ "$base" != "$OWNED_REG_NAME" ] \
    || fail "invalid managed directory name '$dir_arg'"
  reg_dir="$r_real/$OWNED_REG_NAME"
  [ ! -L "$reg_dir" ] \
    || fail "ownership registry '$reg_dir' must not be a symbolic link"
  printf -v "$out_root" '%s' "$r_real"
  printf -v "$out_rec" '%s' "$reg_dir/$base"
  printf -v "$out_exp" '%s' "$r_real/$base"
}

owner_in_list() { # <candidate> <owner...>
  local cand="$1" owner
  shift
  for owner in "$@"; do
    if [ "$cand" = "$owner" ]; then
      return 0
    fi
  done
  return 1
}

has_round9_in_folder_marker() { # <dir> <owner...>
  local dir="$1"
  shift
  local marker="$dir/$ROUND9_MARKER_NAME" line=""
  [ -f "$marker" ] && [ ! -L "$marker" ] || return 1
  IFS= read -r line < "$marker" || [ -n "$line" ] || return 1
  case "$line" in
    generated-by=*)
      owner_in_list "${line#generated-by=}" "$@"
      return $?
      ;;
  esac
  return 1
}

check_external_record() { # <rec-file> <expected-real> <dir> <out-status-var> <out-reason-var> <owner...>
  local rec_file="$1" expected_real="$2" dir="$3" status_var="$4" reason_var="$5"
  shift 5

  if [ -L "$rec_file" ]; then
    printf -v "$status_var" '%s' "stale"
    printf -v "$reason_var" '%s' "ownership record '$rec_file' is a symbolic link"
    return 1
  fi
  if [ ! -e "$rec_file" ]; then
    printf -v "$status_var" '%s' "absent"
    printf -v "$reason_var" '%s' "missing ownership record '$rec_file'"
    return 1
  fi
  if [ ! -f "$rec_file" ]; then
    printf -v "$status_var" '%s' "stale"
    printf -v "$reason_var" '%s' "ownership record '$rec_file' is not a regular file"
    return 1
  fi

  local rec_owner="" rec_real="" rec_dev_ino="" rec_state="" line key val
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      generated-by=*) rec_owner="${line#generated-by=}" ;;
      realpath=*)     rec_real="${line#realpath=}" ;;
      dev_ino=*)      rec_dev_ino="${line#dev_ino=}" ;;
      state=*)        rec_state="${line#state=}" ;;
    esac
  done < "$rec_file"

  if [ -z "$rec_owner" ] || ! owner_in_list "$rec_owner" "$@"; then
    printf -v "$status_var" '%s' "stale"
    printf -v "$reason_var" '%s' "ownership record '$rec_file' has unexpected producer '${rec_owner:-<empty>}'"
    return 1
  fi

  local actual_real="" actual_dev_ino=""
  actual_real="$(realpath -- "$dir" 2>/dev/null)" || actual_real=""
  if [ -z "$actual_real" ] || [ "$actual_real" != "$expected_real" ] || [ "$rec_real" != "$actual_real" ]; then
    printf -v "$status_var" '%s' "stale"
    printf -v "$reason_var" '%s' "stale ownership record '$rec_file' path '$rec_real' does not match '$actual_real'"
    return 1
  fi

  if [ "$rec_state" = "creating" ] && [ -z "$rec_dev_ino" ]; then
    local nonempty=""
    nonempty="$(find -P "$dir" -mindepth 1 -print -quit 2>/dev/null || echo nonempty)"
    if [ -z "$nonempty" ]; then
      printf -v "$status_var" '%s' "valid"
      return 0
    fi
    printf -v "$status_var" '%s' "stale"
    printf -v "$reason_var" '%s' "incomplete ownership record '$rec_file' cannot cover non-empty folder"
    return 1
  fi

  actual_dev_ino="$(stat -c '%d:%i' -- "$dir" 2>/dev/null)" || actual_dev_ino=""
  if [ -z "$rec_dev_ino" ] || [ -z "$actual_dev_ino" ] || [ "$rec_dev_ino" != "$actual_dev_ino" ]; then
    printf -v "$status_var" '%s' "stale"
    printf -v "$reason_var" '%s' "stale ownership record '$rec_file' (recorded $rec_dev_ino, found $actual_dev_ino; folder was replaced or renamed)"
    return 1
  fi

  printf -v "$status_var" '%s' "valid"
  return 0
}

# Exact upgrade rule for unmarked legacy comparison output folders:
#   - non-empty directory containing at least one legacy comparison output entry
#   - at the top level, every entry is either:
#       * a real (non-symlink) subdirectory named diff_old_xhtml_no_chunks or
#         diff_new_xhtml_no_chunks (the old writer's copied book folders; their
#         contents are not inspected further), or
#       * a non-symlink regular file ending with .html or .pdf (plus an optional
#         harmless .cll-generated regular file left by a round 9 build)
check_legacy_diff_output() { # <dir> <out-reason-var>
  local dir="$1" reason_var="$2"
  local entries=() entry base legacy_entry_count=0
  local old_nullglob old_dotglob
  old_nullglob="$(shopt -p nullglob || true)"
  old_dotglob="$(shopt -p dotglob || true)"
  shopt -s nullglob dotglob
  entries=("$dir"/*)
  eval "$old_nullglob"
  eval "$old_dotglob"

  if [ "${#entries[@]}" -eq 0 ]; then
    printf -v "$reason_var" '%s' "directory is empty and has no ownership record"
    return 1
  fi
  for entry in "${entries[@]}"; do
    base="$(basename -- "$entry")"
    if [ -L "$entry" ]; then
      printf -v "$reason_var" '%s' "contains symbolic link '$base' and has no ownership record"
      return 1
    fi
    if [ -d "$entry" ]; then
      case "$base" in
        diff_old_xhtml_no_chunks|diff_new_xhtml_no_chunks)
          legacy_entry_count=$((legacy_entry_count + 1))
          continue
          ;;
        *)
          printf -v "$reason_var" '%s' "contains subdirectory '$base' and has no ownership record"
          return 1
          ;;
      esac
    fi
    if [ ! -f "$entry" ]; then
      printf -v "$reason_var" '%s' "contains non-regular entry '$base' and has no ownership record"
      return 1
    fi
    case "$base" in
      "$ROUND9_MARKER_NAME")
        ;;
      .*)
        printf -v "$reason_var" '%s' "contains hidden file '$base' and has no ownership record"
        return 1
        ;;
      *.html|*.pdf)
        legacy_entry_count=$((legacy_entry_count + 1))
        ;;
      *)
        printf -v "$reason_var" '%s' "contains unexpected file '$base' (only .html and .pdf regular files and diff_old_xhtml_no_chunks/diff_new_xhtml_no_chunks folders are accepted in unmarked legacy comparison folders)"
        return 1
        ;;
    esac
  done
  if [ "$legacy_entry_count" -eq 0 ]; then
    printf -v "$reason_var" '%s' "contains no legacy comparison outputs and has no external ownership record"
    return 1
  fi
  return 0
}

try_adopt_empty_unrecorded_dir() { # <root_real> <rec_file> <expected_real> <label> <dir> <adopt_owner>
  local root_real="$1" rec_file="$2" expected_real="$3" label="$4" dir="$5" adopt_owner="$6"
  [ -n "$adopt_owner" ] || return 1
  [ ! -L "$dir" ] && [ -d "$dir" ] && [ -r "$dir" ] && [ -x "$dir" ] || return 1
  local actual_real=""
  actual_real="$(realpath -- "$dir" 2>/dev/null)" || return 1
  [ "$actual_real" = "$expected_real" ] || return 1

  local first_entry=""
  if ! first_entry="$(find -P "$dir" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)"; then
    return 1
  fi
  [ -z "$first_entry" ] || return 1

  local dir_dev="" root_dev=""
  dir_dev="$(stat -c '%d' -- "$dir" 2>/dev/null)" || return 1
  root_dev="$(stat -c '%d' -- "$root_real" 2>/dev/null)" || return 1
  if [ "$dir_dev" != "$root_dev" ]; then
    fail "refusing to clear unmarked $label '$dir' (directory is on a different filesystem or mount point than '$root_real'); unmount, move or delete '$dir' by hand and rerun"
  fi
  if command -v mountpoint >/dev/null 2>&1 && mountpoint -q -- "$dir"; then
    fail "refusing to clear unmarked $label '$dir' (directory is a mount point); unmount, move or delete '$dir' by hand and rerun"
  fi

  local reg_dir="" actual_dev_ino=""
  reg_dir="$(dirname -- "$rec_file")"
  mkdir -p "$reg_dir" || fail "cannot create ownership registry '$reg_dir'"
  [ -d "$reg_dir" ] && [ ! -L "$reg_dir" ] \
    || fail "ownership registry '$reg_dir' must be a real directory"
  [ ! -L "$rec_file" ] && [ ! -e "$rec_file" ] \
    || fail "ownership record '$rec_file' already exists"
  actual_dev_ino="$(stat -c '%d:%i' -- "$dir")" || fail "cannot stat '$dir'"
  printf 'generated-by=%s\nrealpath=%s\ndev_ino=%s\n' \
    "$adopt_owner" "$expected_real" "$actual_dev_ino" > "$rec_file" \
    || fail "cannot write ownership record '$rec_file'"
  return 0
}

verify_dir_clearable() { # <root> <label> <allow_legacy> <skip_git_check> <adopt_owner> <dir> <owner...>
  local root_arg="$1" label="$2" allow_legacy="$3" skip_git="$4" adopt_owner="$5" dir="$6"
  shift 6
  [ -n "$dir" ] || fail "refusing to clear empty $label"
  [ ! -L "$dir" ] \
    || fail "refusing to clear $label '$dir': path is a symbolic link; move or delete '$dir' by hand and rerun"

  local root_real="" rec_file="" expected_real=""
  resolve_root_and_record "$root_arg" "$dir" root_real rec_file expected_real

  [ -e "$dir" ] || return 0
  [ -d "$dir" ] \
    || fail "refusing to clear $label '$dir': path exists and is not a directory; move or delete '$dir' by hand and rerun"

  local dir_parent_real=""
  dir_parent_real="$(realpath -- "$(dirname -- "${dir%/}")")" \
    || fail "cannot resolve parent of '$dir'"
  [ "$dir_parent_real/$(basename -- "${dir%/}")" = "$expected_real" ] \
    || fail "refusing to clear $label '$dir': directory does not sit directly under '$root_real'"

  if [ "$skip_git" != yes ]; then
    local git_err=""
    git_err="$("$check_no_git_tree" --label "$label" "$dir" 2>&1)" \
      || fail "$git_err; move or delete '$dir' by hand and rerun"
  fi

  local rec_status="" rec_reason=""
  if check_external_record "$rec_file" "$expected_real" "$dir" rec_status rec_reason "$@"; then
    return 0
  fi

  # A stale or mismatched external record means the folder at $dir was replaced,
  # linked, or renamed after the record was written; never fall through to
  # empty-folder adoption or legacy upgrade on a stale record.
  if [ "$rec_status" = "stale" ]; then
    fail "refusing to clear $label '$dir' ($rec_reason); move or delete '$dir' by hand and rerun"
  fi

  # An empty real folder with no record holds no user data: adopt it (unless it
  # is a mount point) and write its external ownership record.
  if try_adopt_empty_unrecorded_dir "$root_real" "$rec_file" "$expected_real" "$label" "$dir" "$adopt_owner"; then
    return 0
  fi

  # Upgrade from a round 9 build whose in-folder .cll-generated marker matches.
  if has_round9_in_folder_marker "$dir" "$@"; then
    return 0
  fi

  if [ "$allow_legacy" = yes ]; then
    local legacy_reason=""
    if check_legacy_diff_output "$dir" legacy_reason; then
      return 0
    fi
    fail "refusing to clear unmarked $label '$dir' ($legacy_reason); move or delete '$dir' by hand and rerun"
  fi

  fail "refusing to clear unmarked $label '$dir' ($rec_reason); move or delete '$dir' by hand and rerun"
}

create_owned_dir() { # <root> <label> <write_owner> <dir>
  local root_arg="$1" label="$2" write_owner="$3" dir="$4"
  [ ! -L "$dir" ] && [ ! -e "$dir" ] \
    || fail "cannot create $label '$dir': path already exists"

  local root_real="" rec_file="" expected_real="" reg_dir=""
  resolve_root_and_record "$root_arg" "$dir" root_real rec_file expected_real
  reg_dir="$(dirname -- "$rec_file")"
  mkdir -p "$reg_dir" || fail "cannot create ownership registry '$reg_dir'"
  [ -d "$reg_dir" ] && [ ! -L "$reg_dir" ] \
    || fail "ownership registry '$reg_dir' must be a real directory"
  [ ! -L "$rec_file" ] && [ ! -d "$rec_file" ] \
    || fail "ownership record '$rec_file' must not be a link or directory"

  # Write the record BEFORE creating the folder.
  printf 'generated-by=%s\nrealpath=%s\nstate=creating\n' "$write_owner" "$expected_real" > "$rec_file" \
    || fail "cannot write ownership record '$rec_file'"

  if ! mkdir -p "$dir" || [ ! -d "$dir" ] || [ -L "$dir" ]; then
    rm -f -- "$rec_file"
    fail "cannot create $label '$dir'"
  fi

  local actual_real="" actual_dev_ino=""
  actual_real="$(realpath -- "$dir")" || fail "cannot resolve '$dir'"
  [ "$actual_real" = "$expected_real" ] \
    || { "$safe_rm_tree" --root "$root_real" "$dir"; rm -f -- "$rec_file"; fail "$label '$dir' resolved to unexpected path '$actual_real'"; }
  actual_dev_ino="$(stat -c '%d:%i' -- "$dir")" || fail "cannot stat '$dir'"

  printf 'generated-by=%s\nrealpath=%s\ndev_ino=%s\n' \
    "$write_owner" "$actual_real" "$actual_dev_ino" > "$rec_file" \
    || fail "cannot finalize ownership record '$rec_file'"
}

# Removes $dir and its external record without checking ownership; callers that
# protect user data must call verify_dir_clearable first (clear-if-exists/prepare).
# Direct remove-unchecked exists only for scripts/Makefile's pre-existing HTML
# output folder clear, tracked in issue #532.
remove_dir_and_record_unchecked() { # <root> <dir>
  local root_arg="$1" dir="$2"
  local root_real="" rec_file="" expected_real=""
  resolve_root_and_record "$root_arg" "$dir" root_real rec_file expected_real
  if [ -e "$dir" ] || [ -L "$dir" ]; then
    "$safe_rm_tree" --root "$root_real" "$dir"
  fi
  # Remove the ownership record AFTER the folder is removed.
  rm -f -- "$rec_file"
}

clean_owned_root() { # <root>
  local root_arg="$1"
  [ -n "$root_arg" ] || fail "clean-root requires a build root path"
  local r_real="" reg_dir=""
  r_real="$(realpath -- "$root_arg")" || fail "cannot resolve root '$root_arg'"
  [ -d "$r_real" ] || return 0
  reg_dir="$r_real/$OWNED_REG_NAME"
  [ ! -L "$reg_dir" ] \
    || fail "ownership registry '$reg_dir' must not be a symbolic link"
  [ -e "$reg_dir" ] || return 0
  if [ ! -d "$reg_dir" ]; then
    rm -f -- "$reg_dir"
    return 0
  fi

  local entries=() rec_file base cand_dir rec_owner rec_real rec_dev_ino rec_state line actual_real actual_dev_ino
  local old_nullglob old_dotglob
  old_nullglob="$(shopt -p nullglob || true)"
  old_dotglob="$(shopt -p dotglob || true)"
  shopt -s nullglob dotglob
  entries=("$reg_dir"/*)
  eval "$old_nullglob"
  eval "$old_dotglob"

  for rec_file in "${entries[@]}"; do
    base="$(basename -- "$rec_file")"
    if [ -z "$base" ] || [ "$base" = "." ] || [ "$base" = ".." ] || [ "$base" = "$OWNED_REG_NAME" ]; then
      continue
    fi
    cand_dir="$r_real/$base"
    if [ ! -L "$rec_file" ] && [ -f "$rec_file" ] && [ ! -L "$cand_dir" ] && [ -d "$cand_dir" ]; then
      rec_owner=""
      rec_real=""
      rec_dev_ino=""
      rec_state=""
      while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
          generated-by=*) rec_owner="${line#generated-by=}" ;;
          realpath=*)     rec_real="${line#realpath=}" ;;
          dev_ino=*)      rec_dev_ino="${line#dev_ino=}" ;;
          state=*)        rec_state="${line#state=}" ;;
        esac
      done < "$rec_file"
      actual_real="$(realpath -- "$cand_dir" 2>/dev/null || true)"
      actual_dev_ino="$(stat -c '%d:%i' -- "$cand_dir" 2>/dev/null || true)"
      if [ -n "$rec_owner" ] && [ "$actual_real" = "$cand_dir" ] && [ "$rec_real" = "$cand_dir" ]; then
        if { [ -n "$rec_dev_ino" ] && [ "$rec_dev_ino" = "$actual_dev_ino" ]; } \
          || { [ "$rec_state" = "creating" ] && [ -z "$rec_dev_ino" ] && [ -z "$(find -P "$cand_dir" -mindepth 1 -print -quit 2>/dev/null || echo nonempty)" ]; }; then
          "$safe_rm_tree" --root "$r_real" "$cand_dir"
        fi
      fi
    fi
    if [ -f "$rec_file" ] || [ -L "$rec_file" ]; then
      rm -f -- "$rec_file"
    fi
  done

  "$safe_rm_tree" --root "$r_real" "$reg_dir"
}

case "$subcmd" in
  check)
    root=""
    label="output path"
    allow_legacy=no
    skip_git=no
    owners=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --root) [ $# -ge 2 ] || usage; root="$2"; shift 2 ;;
        --label) [ $# -ge 2 ] || usage; label="$2"; shift 2 ;;
        --allow-legacy-diff-output) allow_legacy=yes; shift ;;
        --skip-git-tree-check) skip_git=yes; shift ;;
        --owner) [ $# -ge 2 ] || usage; owners+=("$2"); shift 2 ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
      esac
    done
    [ $# -eq 1 ] && [ -n "$root" ] && [ "${#owners[@]}" -ge 1 ] || usage
    verify_dir_clearable "$root" "$label" "$allow_legacy" "$skip_git" "${owners[0]}" "$1" "${owners[@]}"
    ;;

  create)
    root=""
    label="output path"
    write_owner=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --root) [ $# -ge 2 ] || usage; root="$2"; shift 2 ;;
        --label) [ $# -ge 2 ] || usage; label="$2"; shift 2 ;;
        --write-owner) [ $# -ge 2 ] || usage; write_owner="$2"; shift 2 ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
      esac
    done
    [ $# -eq 1 ] && [ -n "$root" ] && [ -n "$write_owner" ] || usage
    create_owned_dir "$root" "$label" "$write_owner" "$1"
    ;;

  # Unchecked clear for scripts/Makefile's fixed HTML folders (issue #532); never use in comparison paths.
  remove-unchecked)
    root=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --root) [ $# -ge 2 ] || usage; root="$2"; shift 2 ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
      esac
    done
    [ $# -eq 1 ] && [ -n "$root" ] || usage
    remove_dir_and_record_unchecked "$root" "$1"
    ;;

  clean-root)
    if [ "${1:-}" = "--" ]; then
      shift
    fi
    [ $# -eq 1 ] || usage
    clean_owned_root "$1"
    ;;

  clear-if-exists)
    root=""
    label="output path"
    allow_legacy=no
    skip_git=no
    owners=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --root) [ $# -ge 2 ] || usage; root="$2"; shift 2 ;;
        --label) [ $# -ge 2 ] || usage; label="$2"; shift 2 ;;
        --allow-legacy-diff-output) allow_legacy=yes; shift ;;
        --skip-git-tree-check) skip_git=yes; shift ;;
        --owner) [ $# -ge 2 ] || usage; owners+=("$2"); shift 2 ;;
        --) shift; break ;;
        -*) usage ;;
        *) break ;;
      esac
    done
    [ $# -eq 1 ] && [ -n "$root" ] && [ "${#owners[@]}" -ge 1 ] || usage
    verify_dir_clearable "$root" "$label" "$allow_legacy" "$skip_git" "${owners[0]}" "$1" "${owners[@]}"
    if [ -e "$1" ]; then
      remove_dir_and_record_unchecked "$root" "$1"
    fi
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
    verify_dir_clearable "$root" "$label" "$allow_legacy" no "$write_owner" "$dir" "${owners[@]}"
    if [ -e "$dir" ]; then
      remove_dir_and_record_unchecked "$root" "$dir"
    fi
    create_owned_dir "$root" "$label" "$write_owner" "$dir"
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
