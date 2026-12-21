#!/bin/bash
#
# Build or restore every published version of the site (issue #128).
#
#   scripts/build-versions.sh <versions.tsv> <baseline-ref> <out-dir>
#   scripts/build-versions.sh --prepare-width-check <versions.tsv>
#
# The preparation command saves the release snapshot to SITE_RELEASES_JSON
# and prints whether the build needs the browser tools.
#
# The site output of a version, <out-dir>/<version>/, is kept as the
# archive cll-<version>-html.tar.gz. It unpacks to <version>/ and holds a
# BUILD-INFO file.
#
# Each row of <versions.tsv> names a version, its git ref, and optionally
# its formats (scripts/site-versions.sh). A row without formats has
# html,epub,pdf. This script ignores the format markdown, which the
# markdown-edition workflow publishes (scripts/markdown-edition.sh).
# The release files of a version are exactly the files of
# its formats: cll-<version>-html.tar.gz for html, and cll.pdf, cll.epub,
# cll-ruby.epub, cll-tables.epub, cll-weasyprint.pdf, cll-typst.pdf,
# cll-context.pdf for the others.
#
# The policy (maintainer decision, issue #128):
#
# - A published version serves the book files of its release, unchanged:
#   the HTML (xhtml_section_chunks, xhtml_no_chunks) from the release's
#   archive, and the other files from the release's own assets. A
#   published release that lacks a file of its formats stops the run.
#   Only its comparison pages (diff_from_*) and its landing page are made again,
#   with the current tooling (build-site.sh with DIFFS_ONLY=1).
#   Those pages are computed from the commit of the release tag v<version>,
#   not from the edition branch. The workflow fetches branches with
#   --no-tags, so this script fetches that one tag. An annotated tag is
#   followed to its commit. A published version with no such tag fails
#   the run. A draft, and a version with no release, still use the branch.
# - A version without a published release is built from source. A draft
#   release gets the files of its formats from each run, and loses the
#   files of registered formats that its row no longer lists. Other draft
#   assets stay in place with warnings. So create the release
#   as a draft with its notes before adding the version to
#   pages/versions.tsv, then check the draft and publish it.
# - While a Pages deploy runs, do not publish a release. Wait for the whole
#   deploy to finish. A fresh read does not lock the release. Publication
#   can still race with the following asset requests.
# - Build and check files before changing releases. At each version's end, read
#   the live draft state and keep that release's uploads and deletions
#   together. Guard cache uploads with their own fresh draft read too.
#
# Versions are built oldest first, prereleases (such as 1.3.6-rc1) before
# their final release. diff_from_previous of every version compares with
# the latest final release before it: prereleases are never the previous
# release. The release of a prerelease must be marked as a prerelease.
#
# The build cache is a draft release named site-build-cache. Its entry for
# a version is the archive of the whole <out-dir>/<version>/, named
# cll-<version>-html.tar.gz whatever the formats. Drafts are
# not public, and the deploy replaces its assets freely: a failed upload
# there costs at most one rebuild. A cache entry is used when its
# BUILD-INFO matches this run in all of these fields:
#
#   commit             the version's content commit. A published version
#                      uses the commit of its release tag. Any other
#                      version uses its git ref.
#   formats            the version's formats, in canonical order
#   tools_sha256       sha256 of the site tooling: build-site.sh,
#                      site-versions.sh, docbook-diff.py, docbook-diff.xsl,
#                      docbook-diff-html5.xsl, docbook-diff-style.xsl
#   toolchain          the build OS (ubuntu-26.04). A toolchain change must
#                      rebuild every cache entry, so this field is part of
#                      the key. It must match runs-on in
#                      .github/workflows/pages.yml; test-pages-workflow.rb
#                      checks that (issue #312).
#   previous_commit    the content commit of the version before it
#                      (diff_from_previous)
#   source_url         the reading-bar source address of a source build
#   baseline_commit    the UnCLL baseline commit (diff_from_uncll)
#   release_files      for a published version, the names and sha256
#                      digests of the release files it serves; empty
#                      otherwise
#
# Any error of the GitHub API fails the run.
#
# Environment:
#   GH_TOKEN            token for gh (contents: write)
#   GITHUB_REPOSITORY   owner/repo
#   FORCE_REBUILD       "true" ignores the cache: every version without a
#                       published release is built again, and every
#                       published version rebuilds its diffs. Published
#                       releases stay as they are.
#   BASELINE_COMMIT     the baseline commit, recorded in BUILD-INFO
#   SITE_RELEASES_JSON  optional saved snapshot from --prepare-width-check
#   CLL_WIDTH_CHECKER   path to the browser checker for the HTML versions
set -euo pipefail

prepare_width_check=false
if [ "${1:-}" = --prepare-width-check ]; then
  prepare_width_check=true
  shift
  : "${SITE_RELEASES_JSON:?missing destination for release snapshot}"
fi
tsv="${1:?missing versions.tsv}"
repo="${GITHUB_REPOSITORY:?}"
# shellcheck source=site-versions.sh
. scripts/site-versions.sh
# The rows without formats that another workflow publishes (markdown).
rows="$(site_pages_rows "$tsv")"
dl="$(mktemp -d)"
safe_rm="$PWD/scripts/safe-rm-tree.sh"
trap '"$safe_rm" --root "$(dirname "$dl")" "$dl"' EXIT

# Use the same release snapshot to select browser tools and build inputs.
# The tag endpoint omits drafts, so list releases here. Before any asset
# change, read that draft's live state again.
releases="${SITE_RELEASES_JSON:-$dl/releases.json}"
if "$prepare_width_check" || [ -z "${SITE_RELEASES_JSON:-}" ]; then
  gh api --paginate "repos/$repo/releases" --jq '.[]' | jq -s . > "$releases"
fi
jq -e 'type == "array"' "$releases" >/dev/null

release_field() { # <tag> <jq-field>
  jq -r --arg t "$1" "map(select(.tag_name == \$t)) | if length > 0 then .[0].$2 else \"\" end" "$releases"
}
is_published() { # <tag>
  [ -n "$(release_field "$1" id)" ] && [ "$(release_field "$1" draft)" != true ]
}

# Every HTML version needs the browsers: a source-built one for its book
# and comparison pages, a published one for its comparison pages.
if "$prepare_width_check"; then
  while IFS=$'\t' read -r ver ref formats; do
    if site_has_format "$formats" html; then
      echo true
      exit 0
    fi
  done <<< "$rows"
  echo false
  exit 0
fi

baseline="${2:?missing baseline ref}"
outdir="$(mkdir -p "${3:?missing out-dir}" && cd "$3" && pwd)"
force="${FORCE_REBUILD:-false}"
baseline_commit="${BASELINE_COMMIT:?}"
bs_sha="$(cat scripts/build-site.sh scripts/site-versions.sh scripts/docbook-diff.py scripts/docbook-diff-gloss.rb scripts/docbook-diff.xsl scripts/docbook-diff-html5.xsl scripts/docbook-diff-style.xsl | sha256sum | cut -c1-64)"
# Must match runs-on in .github/workflows/pages.yml (issue #312).
toolchain="ubuntu-26.04"
# The reading-bar source address baked into a source-built edition is a
# build input: a cached copy built for another display repository must
# not be reused (issue #576). The value follows build-site.sh.
if [ -n "${CLL_BOOK_SOURCE_URL:-}" ]; then
  source_url="$CLL_BOOK_SOURCE_URL"
elif [ -n "${DISPLAY_REPO_URL:-}" ]; then
  source_url="$DISPLAY_REPO_URL"
elif [ -n "${GITHUB_REPOSITORY:-}" ]; then
  source_url="${GITHUB_SERVER_URL:-https://github.com}"
  source_url="${source_url%/}/$GITHUB_REPOSITORY"
else
  source_url=""
fi
cache_tag="site-build-cache"

has_asset() { # <tag> <name>
  jq -e --arg t "$1" --arg n "$2" \
    'map(select(.tag_name == $t)) | .[0].assets // [] | any(.name == $n)' "$releases" >/dev/null
}

# Refuse API failures and every state other than an explicit live draft.
# Return the live assets too, so cleanup does not use the old snapshot.
draft_release() { # <tag>
  local release
  release="$(gh release view "$1" -R "$repo" --json isDraft,assets)" || {
    echo "::error::cannot read live release $1; refusing asset changes" >&2
    return 1
  }
  if ! jq -e '.isDraft == true' <<< "$release" >/dev/null; then
    echo "::error::release $1 is not a draft; refusing asset changes" >&2
    return 1
  fi
  printf '%s\n' "$release"
}

info() { # <file> <key>
  sed -n "s/^$2=//p" "$1" | head -n 1
}

asset_digest() { # <tag> <name>
  jq -r --arg t "$1" --arg n "$2" \
    'map(select(.tag_name == $t)) | .[0].assets // [] | map(select(.name == $n)) | if length > 0 then (.[0].digest // "") else "" end' "$releases"
}

asset_size() { # <tag> <name>
  jq -r --arg t "$1" --arg n "$2" \
    'map(select(.tag_name == $t)) | .[0].assets // [] | map(select(.name == $n)) | if length > 0 then (.[0].size // "" | tostring) else "" end' "$releases"
}

# Download one asset. A failure is an API error and ends the run. (The
# callers run inside if conditions, where set -e does not apply.)
fetch() { # <tag> <name> <dir>
  if ! gh release download "$1" -R "$repo" -p "$2" -D "$3" --clobber; then
    echo "download of $1/$2 failed" >&2
    exit 1
  fi
}

# Unpack an archive into <out-dir>. Returns 1, with nothing left behind,
# when the archive is damaged.
unpack() { # <file> <ver>
  scripts/safe-rm-tree.sh --root "$outdir" "$outdir/$2"
  if ! tar -tzf "$1" >/dev/null || ! tar -xzf "$1" -C "$outdir"; then
    echo "::warning::$(basename "$1") is damaged"
    scripts/safe-rm-tree.sh --root "$outdir" "$outdir/$2"
    return 1
  fi
}

# The fields that a cache entry must match. For a published version they
# include the digests of its release files, so the entry proves that its
# book files are the release's.
expect() { # <ver> <commit> <prev-commit> <released-digests> <formats>
  printf 'commit=%s\nformats=%s\ntools_sha256=%s\ntoolchain=%s\nprevious_commit=%s\nbaseline_commit=%s\nrelease_files=%s\nsource_url=%s\n' \
    "$2" "$5" "$bs_sha" "$toolchain" "$3" "$baseline_commit" "$4" "$source_url"
}
matches() { # <ver> <expected-fields> <formats>
  local bi="$outdir/$1/BUILD-INFO" key val f
  [ -f "$bi" ] || return 1
  [ -s "$outdir/$1/index.html" ] || return 1
  if site_has_format "$3" html; then
    [ -s "$outdir/$1/xhtml_no_chunks/index.html" ] || return 1
    [ -s "$outdir/$1/xhtml_section_chunks/index.html" ] || return 1
  fi
  for f in $(site_download_files "$3" "$1"); do
    [ -s "$outdir/$1/$f" ] || return 1
  done
  while IFS='=' read -r key val; do
    [ "$(info "$bi" "$key")" = "$val" ] || return 1
  done <<< "$2"
}

# Refuse every published asset mismatch before any upload or deletion,
# including cache writes. A published release cannot be repaired here.
while IFS=$'\t' read -r ver ref formats; do
  tag="v$ver"
  if is_published "$tag"; then
    expected="$(site_release_files "$formats" "$ver" | sort)"
    actual="$(jq -r --arg t "$tag" '.[] | select(.tag_name == $t) | .assets[].name' "$releases" | sort)"
    if [ "$actual" != "$expected" ]; then
      echo "::error::published release $tag has a different asset set; leave the release unchanged" >&2
      printf 'Expected:\n%s\nFound:\n%s\n' "$expected" "$actual" >&2
      exit 1
    fi
  fi
done <<< "$rows"

# The cache must stay a draft, or the uploads below would change a
# published release.
if is_published "$cache_tag"; then
  echo "the release $cache_tag is published; make it a draft again before deploying" >&2
  exit 1
fi

cache_exists="$(release_field "$cache_tag" id)"
prev=""; prevlabel=""; prev_commit=""
# oldest first. The content commit of each final release is the previous
# side of diff_from_previous for the versions after it. A published
# release contributes its tag commit. Any other release contributes its
# branch.
while IFS=$'\t' read -r ver ref formats; do
  echo "::group::$ver from $ref ($formats)"
  tag="v$ver"
  archive="cll-$ver-html.tar.gz"
  mapfile -t want_files < <(site_release_files "$formats" "$ver")
  mapfile -t downloads < <(site_download_files "$formats" "$ver")
  if [ -n "$(release_field "$tag" id)" ]; then
    marked="$(release_field "$tag" prerelease)"
    if site_is_prerelease "$ver" && [ "$marked" != "true" ]; then
      echo "::warning::release $tag is for a prerelease version but is not marked as a prerelease"
    elif ! site_is_prerelease "$ver" && [ "$marked" = "true" ]; then
      echo "::warning::release $tag is marked as a prerelease but $ver is a final version"
    fi
  fi
  published=""
  released=""
  if is_published "$tag"; then
    # A published release must carry every file of its formats. The site
    # serves exactly these files, so a missing one is an error, not a
    # reason to build from source.
    published=yes
    for f in "${want_files[@]}"; do
      if ! has_asset "$tag" "$f"; then
        echo "::error::published release $tag has no $f; leave the release unchanged"
        exit 1
      fi
      released="${released:+$released,}$f:$(asset_digest "$tag" "$f")"
    done
  fi
  # Edition rows use their declared version. Validate even cache hits,
  # and pass one label to every format. A published version reads .env
  # from the tag commit. A draft still reads it from the branch.
  if [ -n "$published" ]; then
    if ! git fetch --no-tags origin "refs/tags/${tag}:refs/tags/${tag}"; then
      echo "::error::published version $ver has no git tag $tag" >&2
      exit 1
    fi
    if ! commit="$(git rev-parse "refs/tags/${tag}^{commit}")"; then
      echo "::error::published version $ver tag $tag does not resolve to a commit" >&2
      exit 1
    fi
    source_rev="$commit"
  else
    commit="$(git rev-parse "origin/$ref")"
    source_rev="origin/$ref"
  fi
  build_version="$(site_edition_version "$ver" "$ref" "$commit")"
  want="$(expect "$ver" "$commit" "$prev_commit" "$released" "$formats")"

  from=""
  store_cache=""
  if [ "$force" != "true" ] && has_asset "$cache_tag" "$archive"; then
    fetch "$cache_tag" "$archive" "$dl"
    if unpack "$dl/$archive" "$ver" && matches "$ver" "$want" "$formats"; then
      from=cache
      echo "==> [$ver] restored from $cache_tag/$archive"
    else
      scripts/safe-rm-tree.sh --root "$outdir" "$outdir/$ver"
    fi
  fi

  if [ -z "$from" ]; then
    git worktree add --detach "_v_$ver" "$source_rev"
    if [ -n "$published" ]; then
      # The book files of a published version come from its release: the
      # HTML from the archive, the other files from the release's own
      # assets. Only the diffs and the landing page are made again.
      if site_has_format "$formats" html; then
        fetch "$tag" "$archive" "$dl"
        unpack "$dl/$archive" "$ver" || { echo "the release archive $tag/$archive is damaged" >&2; exit 1; }
      else
        scripts/safe-rm-tree.sh --root "$outdir" "$outdir/$ver"; mkdir -p "$outdir/$ver"
      fi
      scripts/safe-rm-tree.sh --root "$outdir/$ver" "$outdir/$ver/diff_from_official" "$outdir/$ver/diff_from_uncll" "$outdir/$ver/diff_from_previous" "$outdir/$ver/BUILD-INFO"
      for f in $(site_download_files "$SITE_ALL_FORMATS" "$ver"); do
        rm -f "$outdir/$ver/$f"
      done
      for f in "${downloads[@]}"; do
        fetch "$tag" "$f" "$outdir/$ver"
      done
      CLL_BUILD_VERSION="$build_version" FORMATS="$formats" DIFFS_ONLY=1 bash scripts/build-site.sh "_v_$ver" "$ver" "$baseline" "$outdir" "$prev" "$prevlabel"
      echo "==> [$ver] served the book files of $tag, rebuilt its diffs"
    else
      CLL_BUILD_VERSION="$build_version" FORMATS="$formats" bash scripts/build-site.sh "_v_$ver" "$ver" "$baseline" "$outdir" "$prev" "$prevlabel"
    fi
    { echo "version=$ver"; echo "ref=$ref"; echo "$want";
      echo "pages_commit=$(git rev-parse HEAD)"; echo "workflow_run=${GITHUB_RUN_ID:-local}"; } > "$outdir/$ver/BUILD-INFO"
    store_cache=yes
  fi

  # A published version keeps the book files of its release, so only its
  # comparison pages are checked. They load the release's own CSS, but
  # they carry their own rules for wide content (docbook-diff.py
  # contain_wide_content, issue #486). Check cache hits again.
  if site_has_format "$formats" html; then
    scope=()
    [ -z "$published" ] || scope=(--comparisons)
    if ! bash scripts/check-site-width.sh ${scope[@]+"${scope[@]}"} "${CLL_WIDTH_CHECKER:?missing browser width checker}" "$outdir" "$ver"; then
      echo "::error::[$ver] phone-width check failed before release and cache writes" >&2
      exit 1
    fi
  fi

  if [ -n "$store_cache" ]; then
    tar -C "$outdir" -czf "$dl/$archive" "$ver"
  fi
  if site_has_format "$formats" html && [ -f "$outdir/$ver/BUILD-INFO" ]; then
    archive_bytes="$(asset_size "$tag" "$archive")"
    if [ -z "$archive_bytes" ] && [ -f "$dl/$archive" ]; then
      archive_bytes="$(stat -c %s "$dl/$archive")"
    fi
    if [ -n "$archive_bytes" ]; then
      sed -i '/^archive_bytes=/d' "$outdir/$ver/BUILD-INFO"
      echo "archive_bytes=$archive_bytes" >> "$outdir/$ver/BUILD-INFO"
    fi
  fi

  # Attach the requested files to a draft. Clean up only known format
  # files, and preserve other assets with warnings. Published releases
  # still require exactly the selected files.
  if [ "$(release_field "$tag" draft)" = "true" ]; then
    files=()
    for f in "${want_files[@]}"; do
      if [ "$f" = "$archive" ]; then
        [ -f "$dl/$archive" ] || tar -C "$outdir" -czf "$dl/$archive" "$ver"
        files+=("$dl/$archive")
      else
        files+=("$outdir/$ver/$f")
      fi
    done
    # All local preparation is complete. Keep the live read and this
    # release's changes together, without another build or cache upload.
    live_release="$(draft_release "$tag")"
    gh release upload "$tag" -R "$repo" --clobber "${files[@]}"
    echo "==> [$ver] attached ${want_files[*]} to the draft $tag"
    # Remove unlisted format files, including archives of other versions.
    while IFS= read -r f; do
      case " ${want_files[*]} " in *" $f "*) continue ;; esac
      if site_is_format_file "$f"; then
        gh release delete-asset "$tag" "$f" -R "$repo" --yes
        echo "==> [$ver] removed $f from the draft $tag: its format is not listed"
      else
        echo "::warning::draft release $tag has unlisted asset '$f'. The deploy leaves it unchanged." >&2
      fi
    done < <(jq -r '.assets[].name' <<< "$live_release")
  elif [ -z "$(release_field "$tag" id)" ]; then
    echo "::warning::release $tag does not exist; create it as a draft to receive the files of $ver"
  fi
  # Cache writes also wait until this version is ready. A new cache is
  # created as a draft here, then read again before its first upload.
  if [ -n "$store_cache" ]; then
    if [ -z "$cache_exists" ]; then
      gh api -X POST "repos/$repo/releases" -f tag_name="$cache_tag" \
        -f name="Site build cache (do not publish)" \
        -f body="The Pages deploy keeps the site output of each version here (scripts/build-versions.sh). Never publish this draft." \
        -F draft=true >/dev/null
      echo "==> created the draft release $cache_tag"
      cache_exists=yes
    fi
    draft_release "$cache_tag" >/dev/null
    gh release upload "$cache_tag" -R "$repo" --clobber "$dl/$archive"
    echo "==> [$ver] stored in $cache_tag"
  fi
  rm -f "$dl/$archive"

  # A prerelease is never the previous release of another version.
  if ! site_is_prerelease "$ver"; then
    prev="$source_rev"
    prevlabel="v$ver"
    prev_commit="$commit"
  fi
  echo "::endgroup::"
done <<< "$rows"
