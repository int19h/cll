#!/bin/bash
#
# Tests of scripts/markdown-edition.sh (issue #569). The remote is a local
# bare repository, never origin. The edition branches carry a stub
# scripts/build-gfm.sh that writes a small edition, and a saved list of
# releases replaces the GitHub API.
#
#   scripts/test-markdown-edition.sh
#
# VERBOSE=1 prints the output of each run.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
t="$(mktemp -d)"
trap '"$here/safe-rm-tree.sh" --root "$(dirname "$t")" "$t"' EXIT
fails=0
eq() { # <what> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else
    echo "FAIL $1"; echo "  expected: $2"; echo "  actual:   $3"; fails=$((fails + 1)); fi
}

# Keep the user's Git settings, such as commit signing, out of the test.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid

origin="$t/origin.git"
git init -q --bare "$origin"
git init -q -b seed "$t/seed"
git -C "$t/seed" commit -q --allow-empty -m seed
git init -q -b pages "$t/pages"
git -C "$t/pages" commit -q --allow-empty -m pages
git -C "$t/pages" remote add origin "$origin"

# The stub build writes the version, the date of the edition commit, and
# the book text, as the real build does. It logs each build.
cat > "$t/build-gfm.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
echo "$CLL_BUILD_VERSION" >> "$MD_LOG"
mkdir -p build/gfm/assets
{ echo "# Book $CLL_BUILD_VERSION"; git log -1 --format=%cs HEAD; } > build/gfm/README.md
cp book.txt build/gfm/01.md
printf 'picture' > build/gfm/assets/x.png
EOF

# Commit a new state of edition/<version> and push it to the remote.
edition() { # <version> <book text> [no-build]
  local ver="$1" dir="$t/seed"
  if git -C "$dir" rev-parse -q --verify "refs/heads/edition/$ver" >/dev/null; then
    git -C "$dir" checkout -q "edition/$ver"
  else
    git -C "$dir" checkout -q --orphan "edition/$ver"
    git -C "$dir" rm -q -r --cached --ignore-unmatch . >/dev/null
  fi
  local prefix=colojban
  if [ "$(printf '%s\n1.5.0\n' "${ver%%-*}" | sort -V | head -n 1)" = "1.5.0" ]; then prefix=cabjbo; fi
  printf 'VERSION="%s-%s"\n' "$prefix" "$ver" > "$dir/.env"
  printf '%s\n' "$2" > "$dir/book.txt"
  mkdir -p "$dir/scripts"
  if [ "${3:-}" = no-build ]; then
    git -C "$dir" rm -q --cached --ignore-unmatch scripts/build-gfm.sh >/dev/null
    [ ! -e "$dir/scripts/build-gfm.sh" ] || unlink "$dir/scripts/build-gfm.sh"
  else
    cp "$t/build-gfm.sh" "$dir/scripts/build-gfm.sh"
  fi
  git -C "$dir" add -A .
  git -C "$dir" commit -q --allow-empty -m "edition $ver"
  git -C "$dir" push -q -f "$origin" "edition/$ver"
}

# Write the saved release list: <version>=draft or <version>=published.
releases() {
  local pair out=""
  for pair in "$@"; do
    out+="{\"tag_name\":\"v${pair%%=*}\",\"id\":1,\"draft\":$([ "${pair#*=}" = draft ] && echo true || echo false)},"
  done
  echo "[${out%,}]" > "$t/releases.json"
}

n=0
run_md() { # <versions.tsv lines...>; status in $status, output in $t/out
  n=$((n + 1))
  printf '%s\n' "$@" > "$t/versions.tsv"
  : > "$t/builds"
  status=0
  ( cd "$t/pages" && SITE_RELEASES_JSON="$t/releases.json" MD_LOG="$t/builds" \
      bash "$here/markdown-edition.sh" "$t/versions.tsv" "$t/work-$n" ) > "$t/out" 2>&1 || status=$?
  [ -z "${VERBOSE:-}" ] || sed 's/^/    | /' "$t/out"
}
ref() { git -C "$origin" rev-parse -q --verify "$1" || true; }
refs() { git -C "$origin" for-each-ref --format='%(refname) %(objectname)' refs/heads/markdown-edition refs/tags/markdown; }
history() { git -C "$origin" log --format=%s markdown-edition | paste -sd'|'; }
show() { git -C "$origin" show "$1"; }
row() { printf '%s\tedition/%s\t%s' "$1" "$1" "$2"; }

edition 1.3.7 "old book" no-build
edition 1.5.0-rc1 "candidate"
edition 1.5.0 "final"

# --- No version lists markdown.
releases
run_md "$(row 1.5.0 html)" "$(row 1.3.7 html)"
eq "no markdown row: success" 0 "$status"
eq "no markdown row: nothing to do" 1 "$(grep -c 'Nothing to do' "$t/out")"
eq "no markdown row: no branch and no tag" "" "$(refs)"

# --- A version without scripts/build-gfm.sh cannot list markdown.
releases 1.5.0=draft
run_md "$(row 1.5.0 html,markdown)" "$(row 1.3.7 html,markdown)"
eq "missing build script: the run fails" 1 "$status"
eq "missing build script: the message names the script" 1 \
  "$(grep -c 'edition/1.3.7 has no scripts/build-gfm.sh, so 1.3.7 cannot list markdown' "$t/out")"
eq "missing build script: nothing is built" "" "$(cat "$t/builds")"
eq "missing build script: no branch and no tag" "" "$(refs)"

# --- A row whose ref is not the edition branch of its version.
run_md "$(printf '1.5.0\tmain\thtml,markdown')"
eq "a row on main: the run fails" 1 "$status"
eq "a row on main: no branch and no tag" "" "$(refs)"

# --- First run: a draft prerelease and a draft final, oldest first.
releases 1.5.0-rc1=draft 1.5.0=draft
run_md "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)" "$(row 1.3.7 html)"
eq "first run: success" 0 "$status"
eq "first run: builds oldest first" "cabjbo-1.5.0-rc1|cabjbo-1.5.0" "$(paste -sd'|' "$t/builds")"
eq "first run: one commit per version, in order" "Markdown edition 1.5.0|Markdown edition 1.5.0-rc1" "$(history)"
rc1="$(ref refs/tags/markdown/v1.5.0-rc1)"
final="$(ref refs/tags/markdown/v1.5.0)"
eq "first run: the branch head is the newest version" "$final" "$(ref refs/heads/markdown-edition)"
eq "first run: the final commit sits on the prerelease" "$rc1" "$(ref "$final^")"
eq "first run: the prerelease commit is the root" "" "$(git -C "$origin" rev-parse "$rc1^@")"
eq "first run: the edition is at the root of the tree" "01.md README.md assets" \
  "$(git -C "$origin" ls-tree --name-only "$final" | paste -sd' ')"
eq "first run: the tree holds the build of its version" "final" "$(show "$final:01.md")"
eq "first run: the README carries the version" "# Book cabjbo-1.5.0" "$(show "$final:README.md" | head -n 1)"
eq "first run: the message names the edition commit" 1 \
  "$(git -C "$origin" log -1 --format=%b "$final" | grep -c "from edition/1.5.0 at $(ref refs/heads/edition/1.5.0)")"
eq "no tag for a version without markdown" "" "$(ref refs/tags/markdown/v1.3.7)"

# --- The links come from the Actions context, not from a fixed address.
( cd "$t/pages" && SITE_RELEASES_JSON="$t/releases.json" MD_LOG=/dev/null \
    GITHUB_SERVER_URL=https://git.example.invalid GITHUB_REPOSITORY=someone/fork GITHUB_STEP_SUMMARY="$t/summary" \
    bash "$here/markdown-edition.sh" "$t/versions.tsv" "$t/work-links" ) > "$t/out" 2>&1 || true
eq "links: the zip address is the running repository's" 1 \
  "$(grep -c '^- 1.5.0: https://git.example.invalid/someone/fork/tree/markdown/v1.5.0, zip https://git.example.invalid/someone/fork/archive/refs/tags/markdown/v1.5.0.zip$' "$t/summary")"
eq "links: one line per tagged version" 2 "$(grep -c '^- ' "$t/summary")"
eq "links: no fixed repository name in the scripts" "" \
  "$(grep -n -i -E 'int19h|github\.io' "$here/markdown-edition.sh" "$here/../.github/workflows/markdown-edition.yml" || true)"

# --- A rerun with the same edition commits makes no new commit.
before="$(refs)"
run_md "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)" "$(row 1.3.7 html)"
eq "rerun: success" 0 "$status"
eq "rerun: the branch and tags do not change" "$before" "$(refs)"
eq "rerun: nothing is pushed" 1 "$(grep -c 'are up to date' "$t/out")"

# --- An edition commit that does not change the build makes no new
# commit. The stub writes the commit date, so keep the date.
git -C "$t/seed" checkout -q edition/1.5.0
echo "unrelated" > "$t/seed/notes.txt"
git -C "$t/seed" add notes.txt
GIT_COMMITTER_DATE="$(git -C "$t/seed" log -1 --format=%cI)" git -C "$t/seed" commit -q -m notes
git -C "$t/seed" push -q "$origin" edition/1.5.0
run_md "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)"
eq "same build from a new edition commit: success" 0 "$status"
eq "same build from a new edition commit: no new commit" "$before" "$(refs)"

# --- A draft moves to a new build. The branch stays one line.
edition 1.5.0 "final, corrected"
run_md "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)"
eq "moved draft: success" 0 "$status"
moved="$(ref refs/tags/markdown/v1.5.0)"
eq "moved draft: the tag moves" yes "$([ "$moved" != "$final" ] && echo yes || echo no)"
eq "moved draft: the new commit holds the new build" "final, corrected" "$(show "$moved:01.md")"
eq "moved draft: the prerelease tag stays" "$rc1" "$(ref refs/tags/markdown/v1.5.0-rc1)"
eq "moved draft: the new commit sits on the prerelease" "$rc1" "$(ref "$moved^")"
eq "moved draft: the branch head follows the tag" "$moved" "$(ref refs/heads/markdown-edition)"
eq "moved draft: the old draft commit leaves the branch" "Markdown edition 1.5.0|Markdown edition 1.5.0-rc1" "$(history)"

# --- A draft prerelease below a draft final: both move, in order.
edition 1.5.0-rc1 "candidate, corrected"
run_md "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)"
eq "moved prerelease: success" 0 "$status"
rc1b="$(ref refs/tags/markdown/v1.5.0-rc1)"
finalb="$(ref refs/tags/markdown/v1.5.0)"
eq "moved prerelease: the prerelease tag moves" yes "$([ "$rc1b" != "$rc1" ] && echo yes || echo no)"
eq "moved prerelease: the final gets a new commit on it" "$rc1b" "$(ref "$finalb^")"
eq "moved prerelease: the final keeps its build" "final, corrected" "$(show "$finalb:01.md")"
eq "moved prerelease: the branch head is the final" "$finalb" "$(ref refs/heads/markdown-edition)"

# --- A published prerelease stays, and the draft after it still moves.
releases 1.5.0-rc1=published 1.5.0=draft
edition 1.5.0-rc1 "candidate, changed after publication"
edition 1.5.0 "final, third"
run_md "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)"
eq "published prerelease differs: the run fails" 1 "$status"
eq "published prerelease differs: the error names it" 1 \
  "$(grep -c '\[1.5.0-rc1\] the build differs from markdown/v1.5.0-rc1, but its release is published' "$t/out")"
eq "published prerelease differs: its tag stays" "$rc1b" "$(ref refs/tags/markdown/v1.5.0-rc1)"
finalc="$(ref refs/tags/markdown/v1.5.0)"
eq "published prerelease differs: the draft final still moves" "final, third" "$(show "$finalc:01.md")"
eq "published prerelease differs: the final sits on the published commit" "$rc1b" "$(ref "$finalc^")"
eq "published prerelease differs: the branch head is the final" "$finalc" "$(ref refs/heads/markdown-edition)"

# --- A published final whose build differs changes nothing.
releases 1.5.0-rc1=published 1.5.0=published
edition 1.5.0 "final, changed after publication"
before="$(refs)"
run_md "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)"
eq "published final differs: the run fails" 1 "$status"
eq "published final differs: the error names it" 1 \
  "$(grep -c '\[1.5.0\] the build differs from markdown/v1.5.0, but its release is published' "$t/out")"
eq "published final differs: nothing changes" "$before" "$(refs)"

# --- A draft before a published version cannot move.
releases 1.5.0-rc1=draft 1.5.0=published
edition 1.5.0 "final, third"
run_md "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)"
eq "draft below a published version: the run fails" 1 "$status"
eq "draft below a published version: the error names the later version" 1 \
  "$(grep -c '\[1.5.0-rc1\] the build differs from markdown/v1.5.0-rc1, but the later version 1.5.0 is published' "$t/out")"
eq "draft below a published version: nothing changes" "$before" "$(refs)"

# --- A new draft goes on top of the published versions.
releases 1.5.0-rc1=published 1.5.0=published 1.6.0=draft
edition 1.5.0-rc1 "candidate, corrected"
edition 1.6.0 "next"
run_md "$(row 1.6.0 html,markdown)" "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)"
eq "new version on top: success" 0 "$status"
next="$(ref refs/tags/markdown/v1.6.0)"
eq "new version on top: it sits on the published final" "$finalc" "$(ref "$next^")"
eq "new version on top: the branch moves forward" "$next" "$(ref refs/heads/markdown-edition)"
eq "new version on top: published tags stay" "$rc1b $finalc" \
  "$(ref refs/tags/markdown/v1.5.0-rc1) $(ref refs/tags/markdown/v1.5.0)"
eq "new version on top: the history is one line in version order" \
  "Markdown edition 1.6.0|Markdown edition 1.5.0|Markdown edition 1.5.0-rc1" "$(history)"

# --- A version older than a published one cannot join the history.
edition 1.4.1 "backport"
releases 1.5.0-rc1=published 1.5.0=published 1.6.0=draft 1.4.1=draft
before="$(refs)"
run_md "$(row 1.6.0 html,markdown)" "$(row 1.5.0 html,epub,markdown)" "$(row 1.5.0-rc1 html,markdown)" "$(row 1.4.1 html,markdown)"
eq "older new version: the run fails" 1 "$status"
eq "older new version: the error names it" 1 \
  "$(grep -c '\[1.4.1\] has no tag markdown/v1.4.1, and the later version 1.5.0 is published' "$t/out")"
eq "older new version: nothing changes" "$before" "$(refs)"

# --- A wrong edition prefix for the version fails, naming the expected one.
set_version_env() { # <version> <value>
  git -C "$t/seed" checkout -q "edition/$1"
  printf 'VERSION="%s"\n' "$2" > "$t/seed/.env"
  git -C "$t/seed" add .env
  git -C "$t/seed" commit -q -m "set VERSION $2"
  git -C "$t/seed" push -q -f "$origin" "edition/$1"
}
releases 1.5.0=draft
set_version_env 1.5.0 colojban-1.5.0
run_md "$(row 1.5.0 html,markdown)"
eq "old prefix on 1.5.0: the run fails" 1 "$status"
eq "old prefix on 1.5.0: the message names the expected version" 1 \
  "$(grep -c 'expected cabjbo-1.5.0' "$t/out")"
releases 1.4.1=draft
set_version_env 1.4.1 cabjbo-1.4.1
run_md "$(row 1.4.1 html,markdown)"
eq "new prefix before 1.5.0: the run fails" 1 "$status"
eq "new prefix before 1.5.0: the message names the expected version" 1 \
  "$(grep -c 'expected colojban-1.4.1' "$t/out")"

# --- The checkout of pages has no new files or index changes.
eq "the checkout of pages stays clean" "" "$(git -C "$t/pages" status --porcelain)"
eq "no source worktree is left" 1 "$(git -C "$t/pages" worktree list | wc -l)"

if [ "$fails" -gt 0 ]; then
  echo "$fails test(s) failed"
  exit 1
fi
echo "all Markdown edition tests passed"
