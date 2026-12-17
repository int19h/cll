#!/bin/bash
# Validate build output roots and destination subdirectories/file slots under a
# build directory before creating, deleting, unpacking, copying, or patching
# files (issue #541).
#
# Subcommands:
#   check-builddir <checkout-root> <builddir> [--allow-outside]
#     Ensures <checkout-root>/build (if a link, only to a safe external folder)
#     and <builddir> never resolve to /, $HOME, the checkout, an ancestor of
#     the checkout, a Git repository, or a source folder inside the checkout.
#     Whenever <builddir> is lexically under <checkout-root>/build/<subpath>
#     (such as build/coverage or build/preview), every component below build/
#     must be a non-symlink directory and the resolved path must equal
#     realpath(<checkout-root>/build)/<subpath>, even with --allow-outside.
#
#   check-tree <base-builddir> <rel-subpath> [--no-inner-symlinks]
#     Ensures <base-builddir> is an existing directory and every component of
#     <rel-subpath> below it is a real directory (not a symlink, not escaping
#     <base-builddir>). With --no-inner-symlinks, also fails if any symlink
#     exists anywhere inside the target directory.
#
#   check-file-slot <base-builddir> <rel-filepath>
#     Ensures every parent component of <rel-filepath> below <base-builddir>
#     is a real directory (not a symlink) and the leaf path itself is not a
#     symlink or directory.

set -euo pipefail

fail() {
  echo "check-build-subdir: $*" >&2
  exit 2
}

no_control_or_glob() { # <value> <label>
  case "$1" in
    *[[:cntrl:]]*) fail "$2 contains a control character" ;;
    *'*'*|*'?'*|*'['*) fail "$2 contains a glob character: $1" ;;
  esac
}

check_not_forbidden() { # <resolved-path> <checkout-real> <home-real> <label>
  local cand="$1" co="$2" hm="$3" lbl="$4"
  [ "$cand" != "/" ] || fail "$lbl resolves to /: $cand"
  if [ -n "$hm" ] && [ "$cand" = "$hm" ]; then
    fail "$lbl resolves to the home folder: $cand"
  fi
  [ "$cand" != "$co" ] || fail "$lbl resolves to the checkout itself: $cand"
  case "$co" in
    "$cand"/*) fail "$lbl resolves to a folder above the checkout: $cand" ;;
  esac
  [ ! -e "$cand/.git" ] && [ ! -L "$cand/.git" ] \
    || fail "$lbl resolves to a Git repository: $cand"
}

subcmd="${1:-}"
[ -n "$subcmd" ] || fail "usage: check-build-subdir.sh <check-builddir|check-tree|check-file-slot> ..."
shift

case "$subcmd" in
  check-builddir)
    [ $# -ge 2 ] && [ $# -le 3 ] \
      || fail "usage: check-build-subdir.sh check-builddir <checkout-root> <builddir> [--allow-outside]"
    checkout_arg="$1"
    builddir_arg="$2"
    allow_outside="no"
    if [ $# -eq 3 ]; then
      [ "$3" = "--allow-outside" ] || fail "unknown option: $3"
      allow_outside="yes"
    fi

    [ -n "$checkout_arg" ] || fail "checkout root is empty"
    [ -n "$builddir_arg" ] || fail "builddir is empty"
    no_control_or_glob "$checkout_arg" "checkout root"
    no_control_or_glob "$builddir_arg" "builddir"

    checkout_real="$(realpath -m -- "$checkout_arg")" || fail "cannot resolve checkout root: $checkout_arg"
    no_control_or_glob "$checkout_real" "checkout root"
    [ -d "$checkout_real" ] || fail "checkout root is not a directory: $checkout_arg"

    home_real=""
    if [ -n "${HOME:-}" ]; then
      no_control_or_glob "$HOME" "HOME"
      home_real="$(realpath -m -- "$HOME")" || fail "cannot resolve HOME"
    fi

    defbuild_real="$(realpath -m -- "$checkout_real/build")" || fail "cannot resolve $checkout_real/build"
    no_control_or_glob "$defbuild_real" "the build folder ($checkout_real/build)"
    check_not_forbidden "$defbuild_real" "$checkout_real" "$home_real" "the build folder ($checkout_real/build)"
    case "$defbuild_real" in
      "$checkout_real"/*)
        [ "$defbuild_real" = "$checkout_real/build" ] \
          || fail "the build folder link points into the source tree: $defbuild_real"
        ;;
    esac
    if [ -e "$defbuild_real" ] && [ ! -d "$defbuild_real" ]; then
      fail "the build folder exists and is not a directory: $checkout_real/build -> $defbuild_real"
    fi
    if [ ! -L "$checkout_real/build" ] && [ -e "$checkout_real/build" ] && [ ! -d "$checkout_real/build" ]; then
      fail "the build folder exists and is not a directory: $checkout_real/build"
    fi

    case "$builddir_arg" in
      /*) builddir_input="$builddir_arg" ;;
      *) builddir_input="$checkout_real/$builddir_arg" ;;
    esac
    build_lex="$(realpath -m -s -- "$builddir_input")" || fail "cannot normalize builddir: $builddir_arg"
    build_real="$(realpath -m -- "$builddir_input")" || fail "cannot resolve builddir: $builddir_arg"
    no_control_or_glob "$build_real" "builddir"
    check_not_forbidden "$build_real" "$checkout_real" "$home_real" "builddir ($builddir_arg)"

    # Resolve the top-level build root once ($defbuild_real) and locate the
    # shortest prefix of $build_lex that resolves to $defbuild_real, so only
    # components strictly below the build root are checked for symbolic links
    # (even when $checkout_real/build is a link or an ancestor above the
    # checkout is a link).
    matched_root_prefix=""
    IFS=/ read -ra lex_parts <<< "$build_lex"
    cand_prefix=""
    for lpart in "${lex_parts[@]}"; do
      [ -n "$lpart" ] || continue
      cand_prefix="$cand_prefix/$lpart"
      cand_real="$(realpath -m -- "$cand_prefix" 2>/dev/null || true)"
      if [ "$cand_real" = "$defbuild_real" ]; then
        matched_root_prefix="$cand_prefix"
        break
      fi
    done

    if [ -n "$matched_root_prefix" ]; then
      if [ "$build_lex" = "$matched_root_prefix" ]; then
        [ "$build_real" = "$defbuild_real" ] \
          || fail "builddir '$builddir_arg' resolves to '$build_real' instead of '$defbuild_real'"
      else
        rel="${build_lex#"$matched_root_prefix/"}"
        cur_lex="$matched_root_prefix"
        cur_real="$defbuild_real"
        IFS=/ read -ra rel_parts <<< "$rel"
        for part in "${rel_parts[@]}"; do
          [ -n "$part" ] && [ "$part" != "." ] && [ "$part" != ".." ] \
            || fail "invalid builddir component in '$builddir_arg'"
          cur_lex="$cur_lex/$part"
          cur_real="$cur_real/$part"
          if [ -L "$cur_lex" ] || [ -L "$cur_real" ]; then
            fail "builddir subpath must not be a symbolic link: $cur_lex"
          fi
          if [ -e "$cur_real" ] && [ ! -d "$cur_real" ]; then
            fail "builddir subpath exists and is not a directory: $cur_lex"
          fi
        done
        [ "$build_real" = "$defbuild_real/$rel" ] \
          || fail "builddir '$builddir_arg' under build/ resolves outside '$defbuild_real/$rel': $build_real"
      fi
    else
      case "$build_real" in
        "$defbuild_real"|"$defbuild_real"/*) ;;
        "$checkout_real"/*)
          fail "builddir '$builddir_arg' points into the source tree: $build_real"
          ;;
        *)
          if [ "$allow_outside" != "yes" ]; then
            fail "builddir '$builddir_arg' is outside the resolved build folder: $build_real"
          fi
          ;;
      esac
      if [ -e "$build_real" ] && [ ! -d "$build_real" ]; then
        fail "builddir exists and is not a directory: $builddir_arg"
      fi
    fi
    ;;

  check-tree)
    [ $# -ge 2 ] && [ $# -le 3 ] \
      || fail "usage: check-build-subdir.sh check-tree <base-builddir> <rel-subpath> [--no-inner-symlinks]"
    base_arg="$1"
    rel_arg="$2"
    no_inner="no"
    if [ $# -eq 3 ]; then
      [ "$3" = "--no-inner-symlinks" ] || fail "unknown option: $3"
      no_inner="yes"
    fi

    [ -n "$base_arg" ] || fail "base builddir is empty"
    [ -n "$rel_arg" ] || fail "relative subpath is empty"
    no_control_or_glob "$base_arg" "base builddir"
    no_control_or_glob "$rel_arg" "relative subpath"
    case "$rel_arg" in
      /*) fail "relative subpath must not start with /: $rel_arg" ;;
    esac

    base_real="$(realpath -- "$base_arg" 2>/dev/null)" || fail "base builddir does not exist: $base_arg"
    no_control_or_glob "$base_real" "base builddir"
    [ -d "$base_real" ] || fail "base builddir is not a directory: $base_arg"
    [ "$base_real" != "/" ] || fail "base builddir is /"
    if [ -n "${HOME:-}" ]; then
      [ "$base_real" != "$(realpath -m -- "$HOME")" ] || fail "base builddir is HOME: $base_real"
    fi
    [ ! -e "$base_real/.git" ] && [ ! -L "$base_real/.git" ] \
      || fail "base builddir is a Git repository: $base_real"

    cur="$base_real"
    IFS=/ read -ra parts <<< "$rel_arg"
    for part in "${parts[@]}"; do
      [ -n "$part" ] || continue
      [ "$part" != "." ] && [ "$part" != ".." ] \
        || fail "relative subpath contains '$part': $rel_arg"
      cur="$cur/$part"
      [ ! -L "$cur" ] || fail "refusing symbolic link inside build directory: $cur"
      if [ -e "$cur" ]; then
        [ -d "$cur" ] || fail "expected directory inside build directory, found non-directory: $cur"
        [ "$(realpath -- "$cur")" = "$cur" ] \
          || fail "resolved path mismatch inside build directory: $cur"
      fi
    done

    if [ "$no_inner" = "yes" ] && [ -d "$cur" ]; then
      bad_link="$(find -P "$cur" -type l -print -quit)" || fail "failed to scan $cur for symbolic links"
      [ -z "$bad_link" ] \
        || fail "refusing symbolic link inside build subdirectory '$cur': $bad_link"
    fi
    ;;

  check-file-slot)
    [ $# -eq 2 ] || fail "usage: check-build-subdir.sh check-file-slot <base-builddir> <rel-filepath>"
    base_arg="$1"
    rel_arg="$2"
    [ -n "$base_arg" ] || fail "base builddir is empty"
    [ -n "$rel_arg" ] || fail "relative filepath is empty"
    no_control_or_glob "$base_arg" "base builddir"
    no_control_or_glob "$rel_arg" "relative filepath"
    case "$rel_arg" in
      /*|*/) fail "relative filepath must be a relative non-directory path: $rel_arg" ;;
    esac

    base_real="$(realpath -- "$base_arg" 2>/dev/null)" || fail "base builddir does not exist: $base_arg"
    [ -d "$base_real" ] || fail "base builddir is not a directory: $base_arg"
    [ "$base_real" != "/" ] || fail "base builddir is /"
    if [ -n "${HOME:-}" ]; then
      [ "$base_real" != "$(realpath -m -- "$HOME")" ] || fail "base builddir is HOME: $base_real"
    fi
    [ ! -e "$base_real/.git" ] && [ ! -L "$base_real/.git" ] \
      || fail "base builddir is a Git repository: $base_real"

    parent_rel="$(dirname -- "$rel_arg")"
    leaf="$(basename -- "$rel_arg")"
    [ -n "$leaf" ] && [ "$leaf" != "." ] && [ "$leaf" != ".." ] \
      || fail "invalid leaf name in relative filepath: $rel_arg"
    if [ "$parent_rel" != "." ]; then
      "$0" check-tree "$base_real" "$parent_rel"
      target="$base_real/$parent_rel/$leaf"
    else
      target="$base_real/$leaf"
    fi
    [ ! -L "$target" ] || fail "refusing symbolic link at build file slot: $target"
    if [ -e "$target" ]; then
      [ -f "$target" ] || fail "build file slot exists and is not a regular file: $target"
    fi
    ;;

  *)
    fail "unknown subcommand '$subcmd'"
    ;;
esac
