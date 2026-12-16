#!/bin/bash
# Second-line-of-defence check before clearing an output or build path:
# refuse if PATH is a symbolic link or if, at any depth, it holds a .git entry,
# a Git directory recognized by `git rev-parse --resolve-git-dir` (bare clones
# including under safe.bareRepository=explicit, and --separate-git-dir stores),
# or an ambiguous repository-shaped folder (HEAD with sibling objects/ and
# refs/ or reftable/).
#
# Usage: scripts/check-no-git-tree.sh [--label LABEL] PATH...

set -euo pipefail
shopt -s inherit_errexit 2>/dev/null || true

unset GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_PARAMETERS \
      GIT_CONFIG_COUNT GIT_OBJECT_DIRECTORY GIT_DIR GIT_WORK_TREE \
      GIT_IMPLICIT_WORK_TREE GIT_GRAFT_FILE GIT_INDEX_FILE \
      GIT_NO_REPLACE_OBJECTS GIT_REPLACE_REF_BASE GIT_PREFIX \
      GIT_SHALLOW_FILE GIT_COMMON_DIR
while IFS= read -r _cll_git_var; do
  [ -n "$_cll_git_var" ] || continue
  case "$_cll_git_var" in
    [A-Za-z_][A-Za-z0-9_]*) unset "$_cll_git_var" ;;
  esac
done < <(git rev-parse --local-env-vars 2>/dev/null || true)
unset _cll_git_var

label="path"
if [ "${1:-}" = "--label" ]; then
  [ $# -ge 3 ] || {
    echo "check-no-git-tree: usage: check-no-git-tree.sh [--label LABEL] PATH..." >&2
    exit 2
  }
  label="$2"
  shift 2
fi
[ $# -ge 1 ] || {
  echo "check-no-git-tree: usage: check-no-git-tree.sh [--label LABEL] PATH..." >&2
  exit 2
}

fail() {
  echo "$*" >&2
  exit 1
}

check_one() {
  local target="$1"
  [ -n "$target" ] || fail "refusing to clear empty $label"
  [ ! -L "$target" ] \
    || fail "refusing to clear $label '$target': path is a symbolic link"
  [ -e "$target" ] || return 0

  local entry base cand_dir find_fd find_pid
  exec {find_fd}< <(
    find -P "$target" \( -name .git -o \( -name HEAD \( -type f -o -type l \) \) \) -print0
  )
  find_pid=$!
  while IFS= read -r -d '' -u "$find_fd" entry; do
    base="$(basename -- "$entry")"
    if [ "$base" = ".git" ]; then
      exec {find_fd}<&-
      wait "$find_pid" 2>/dev/null || true
      fail "refusing to clear $label '$target': it is or contains a Git repository or worktree ('$entry')"
    fi
    cand_dir="$(dirname -- "$entry")"
    if [ ! -L "$cand_dir" ] && [ -d "$cand_dir" ]; then
      if git rev-parse --resolve-git-dir "$cand_dir" >/dev/null 2>&1; then
        exec {find_fd}<&-
        wait "$find_pid" 2>/dev/null || true
        fail "refusing to clear $label '$target': it is or contains a Git directory ('$cand_dir')"
      fi
      if [ -d "$cand_dir/objects" ] && { [ -d "$cand_dir/refs" ] || [ -d "$cand_dir/reftable" ]; }; then
        exec {find_fd}<&-
        wait "$find_pid" 2>/dev/null || true
        fail "refusing to clear $label '$target': it is or contains a repository-shaped directory ('$cand_dir')"
      fi
    fi
  done
  exec {find_fd}<&-
  wait "$find_pid" || fail "cannot inspect $label '$target' before removal"
}

for _target in "$@"; do
  check_one "$_target"
done
