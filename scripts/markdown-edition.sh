#!/bin/bash
#
# Build the Markdown edition of each version that lists "markdown" in
# pages/versions.tsv, and publish it on the branch markdown-edition
# (issue #569).
#
#   scripts/markdown-edition.sh <versions.tsv> <work-dir>
#
# Run it from a checkout of pages. <work-dir> holds the source worktrees
# and scratch files.
#
# The branch markdown-edition has its own history. Each version is one
# commit, with the edition at the root of the tree, and the tag
# markdown/v<version> names that commit. The commits form one line in
# version order, oldest first, with prereleases before their final
# release. So the parent of a version's commit is the commit of the version
# before it, and the branch head is the commit of the newest version.
# GitHub can then compare any two versions, such as
# markdown/v1.5.0...markdown/v1.6.0.
#
# Each version is built from its branch edition/<version>, with that
# branch's own scripts/build-gfm.sh. A version without that script cannot
# list markdown. The build takes its date from the edition commit, so a
# rebuild of the same commit gives the same files.
#
# The rules:
#
# - The release state comes from the GitHub releases, read the same way
#   as in scripts/build-versions.sh. A release that exists and is not a
#   draft is published.
# - A published version never changes: its tag and its commit stay as
#   they are. Because the history is one line, every version before the
#   newest published version stays too. If the build of such a version
#   differs from its tag, or it has no tag, the run reports an error and
#   changes nothing for it.
# - A later version (a draft, or a version with no release yet) gets a
#   new commit when its build differs from its tag, or when the commit
#   below it changed. Its tag moves to the new commit. A version with the
#   same build on the same parent keeps its commit, so a rebuild makes no
#   new commit.
# - The branch head moves to the commit of the newest version. When a
#   draft at the top was rebuilt, the old draft commit leaves the branch.
#   This is a forced update, but it can drop only commits of versions
#   after the newest published version.
# - All checks and builds come first. The run then pushes the branch and
#   the moved tags in one atomic push. Each update names the value that
#   it expects on the remote.
#
# A version that leaves pages/versions.tsv, or stops listing markdown,
# leaves the history the next time that the run changes something. Its
# tag stays.
#
# Environment:
#   GH_TOKEN            token for gh (reads the releases)
#   GITHUB_REPOSITORY   owner/repo
#   SITE_RELEASES_JSON  optional: a saved list of the releases, as
#                       scripts/build-versions.sh reads it. Tests use it.
#   MARKDOWN_REMOTE     the remote to read and push, by default origin
#   GITHUB_SERVER_URL   with GITHUB_REPOSITORY, the address of the
#                       repository, for the links that the run prints. The
#                       Actions context sets both, so a fork prints its own
#                       links. Nothing in this script names a repository.
#   GITHUB_STEP_SUMMARY optional: a file that receives the same links
set -euo pipefail

tools="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=site-versions.sh
. "$tools/site-versions.sh"
tsv="${1:?usage: markdown-edition.sh <versions.tsv> <work-dir>}"
work="$(mkdir -p "${2:?missing work-dir}" && cd "$2" && pwd)"
remote="${MARKDOWN_REMOTE:-origin}"
branch=markdown-edition
# The remote state is copied under this local namespace.
ns=refs/markdown-edition

all_rows="$(site_rows "$tsv")"
rows="$(awk -F'\t' 'index("," $3 ",", ",markdown,")' <<< "$all_rows")"
if [ -z "$rows" ]; then
  echo "No version lists markdown. Nothing to do."
  exit 0
fi

releases="${SITE_RELEASES_JSON:-$work/releases.json}"
if [ -z "${SITE_RELEASES_JSON:-}" ]; then
  gh api --paginate "repos/${GITHUB_REPOSITORY:?}/releases" --jq '.[]' | jq -s . > "$releases"
fi
jq -e 'type == "array"' "$releases" >/dev/null
release_state() { # <version>: published, draft or none
  jq -r --arg t "v$1" \
    'map(select(.tag_name == $t)) | if length == 0 then "none" elif .[0].draft == true then "draft" else "published" end' \
    "$releases"
}

# The state of the branch and the tags on the remote. These values are
# also the expected values of the push.
remote_refs="$(git ls-remote "$remote" "refs/heads/$branch" 'refs/tags/markdown/*')"
remote_sha() { # <ref>
  awk -v r="$1" '$2 == r { print $1 }' <<< "$remote_refs"
}
old_head="$(remote_sha "refs/heads/$branch")"
if [ -n "$old_head" ]; then
  git fetch -q --no-tags "$remote" "+refs/heads/$branch:$ns/head"
fi
git fetch -q --no-tags "$remote" "+refs/tags/markdown/*:$ns/tags/*"

# Check every version before building any.
declare -A commit_of version_of state_of
fail() { echo "::error::$*" >&2; exit 1; }
while IFS=$'\t' read -r ver ref formats; do
  case "$ref" in
    "edition/$ver") ;;
    *) fail "[$ver] markdown builds from edition/$ver, but the row names $ref" ;;
  esac
  git fetch -q --no-tags "$remote" "+refs/heads/$ref:refs/remotes/$remote/$ref" ||
    fail "[$ver] cannot fetch $ref"
  commit="$(git rev-parse "refs/remotes/$remote/$ref^{commit}")"
  if ! git cat-file -e "$commit:scripts/build-gfm.sh" 2>/dev/null; then
    fail "[$ver] $ref has no scripts/build-gfm.sh, so $ver cannot list markdown. Remove markdown from its row."
  fi
  commit_of[$ver]="$commit"
  version_of[$ver]="$(site_edition_version "$ver" "$ref" "$commit")" || fail "[$ver] the edition version is wrong"
  state_of[$ver]="$(release_state "$ver")"
done <<< "$rows"

# Build each version and store its files as a Git tree.
declare -A tree_of
git_dir="$(git rev-parse --absolute-git-dir)"
while IFS=$'\t' read -r ver ref formats; do
  echo "::group::[$ver] build from $ref at ${commit_of[$ver]}"
  src="$work/src-$ver"
  git worktree add -q --detach "$src" "${commit_of[$ver]}"
  ( cd "$src" && CLL_BUILD_VERSION="${version_of[$ver]}" bash scripts/build-gfm.sh )
  out="$src/build/gfm"
  [ -s "$out/README.md" ] || fail "[$ver] the build made no README.md in build/gfm"
  # A separate index, so that the checkout of pages does not change.
  index="$work/index-$ver"
  [ ! -e "$index" ] || unlink "$index"
  tree_of[$ver]="$(cd "$out" && export GIT_INDEX_FILE="$index" &&
    git --git-dir="$git_dir" --work-tree=. add --all --force . &&
    git --git-dir="$git_dir" write-tree)"
  unlink "$index"
  git worktree remove --force "$src"
  echo "::endgroup::"
done <<< "$rows"

# The newest published version. It and every version before it stay.
last_fixed=""
while IFS=$'\t' read -r ver ref formats; do
  [ "${state_of[$ver]}" != published ] || last_fixed="$ver"
done <<< "$rows"
fixed=yes
[ -n "$last_fixed" ] || fixed=""

parent=""
errors=0
leases=()
refspecs=()
summary=""
while IFS=$'\t' read -r ver ref formats; do
  tag="refs/tags/markdown/v$ver"
  old="$(remote_sha "$tag")"
  tree="${tree_of[$ver]}"
  old_tree=""; old_parent=""
  if [ -n "$old" ]; then
    old_tree="$(git rev-parse "$old^{tree}")"
    old_parent="$(git rev-parse "$old^@")"
  fi
  if [ -n "$fixed" ]; then
    if [ "${state_of[$ver]}" = published ]; then
      why="its release is published"
    else
      why="the later version $last_fixed is published"
    fi
    if [ -z "$old" ]; then
      echo "::error::[$ver] has no tag markdown/v$ver, and $why. The run cannot add it to the history." >&2
      errors=$((errors + 1))
      summary+="[$ver] missing, left out"$'\n'
    elif [ "$old_tree" != "$tree" ]; then
      echo "::error::[$ver] the build differs from markdown/v$ver, but $why. The tag stays at $old." >&2
      errors=$((errors + 1))
      parent="$old"
      summary+="[$ver] differs, kept at $old"$'\n'
    else
      parent="$old"
      summary+="[$ver] unchanged at $old ($why)"$'\n'
    fi
  elif [ -n "$old" ] && [ "$old_tree" = "$tree" ] && [ "$old_parent" = "$parent" ]; then
    parent="$old"
    summary+="[$ver] unchanged at $old"$'\n'
  else
    parent_args=()
    [ -z "$parent" ] || parent_args=(-p "$parent")
    new="$(git commit-tree "$tree" ${parent_args[@]+"${parent_args[@]}"} -m "Markdown edition $ver" \
      -m "Built by scripts/build-gfm.sh from $ref at ${commit_of[$ver]}.")"
    leases+=("--force-with-lease=$tag:$old")
    refspecs+=("$new:$tag")
    parent="$new"
    summary+="[$ver] ${old:+moved from $old }to $new (release: ${state_of[$ver]})"$'\n'
  fi
  [ "$ver" != "$last_fixed" ] || fixed=""
done <<< "$rows"

new_head="$parent"
if [ -n "$new_head" ] && [ "$new_head" != "$old_head" ]; then
  leases+=("--force-with-lease=refs/heads/$branch:$old_head")
  refspecs+=("$new_head:refs/heads/$branch")
fi

printf '%s' "$summary"
if [ "${#refspecs[@]}" -gt 0 ]; then
  git push --atomic "${leases[@]}" "$remote" "${refspecs[@]}"
  echo "Pushed: ${refspecs[*]}"
else
  echo "The branch $branch and its tags are up to date."
fi

# The links for the release notes, from the repository that runs this.
if [ -n "${GITHUB_REPOSITORY:-}" ]; then
  site="${GITHUB_SERVER_URL:-https://github.com}/$GITHUB_REPOSITORY"
  links=""
  while IFS=$'\t' read -r ver ref formats; do
    [ -n "$(remote_sha "refs/tags/markdown/v$ver")" ] || [[ " ${refspecs[*]-} " == *":refs/tags/markdown/v$ver "* ]] || continue
    links+="- $ver: $site/tree/markdown/v$ver, zip $site/archive/refs/tags/markdown/v$ver.zip"$'\n'
  done <<< "$rows"
  if [ -n "$links" ]; then
    printf 'The Markdown edition:\n%s' "$links"
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
      printf '## The Markdown edition\n\n%s' "$links" >> "$GITHUB_STEP_SUMMARY"
    fi
  fi
fi
if [ "$errors" -gt 0 ]; then
  echo "::error::$errors version(s) differ from their tags or have none, and a published release keeps them as they are. Nothing changed for them." >&2
  exit 1
fi
