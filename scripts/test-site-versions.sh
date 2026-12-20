#!/bin/bash
#
# Tests of the site scripts that need Nokogiri and no GitHub access:
# the formats and versions helpers (site-versions.sh), the version order,
# the previous-final-release choice, the release files of
# build-versions.sh (with stub gh, git and build-site.sh), and the landing
# page of gen-site-index.sh.
#
#   scripts/test-site-versions.sh
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/site-versions.sh"
t="$(mktemp -d)"
trap '"$here/safe-rm-tree.sh" --root "$(dirname "$t")" "$t"' EXIT
fails=0
eq() { # <what> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else
    echo "FAIL $1"; echo "  expected: $2"; echo "  actual:   $3"; fails=$((fails + 1)); fi
}
fails_with() { # <what> <command...>
  local what="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "FAIL $what: no error"; fails=$((fails + 1)); else echo "ok   $what"; fi
}

expect_preview() { # <page> <expected-title> <expected-description>
  if ruby -rnokogiri - "$1" "$2" "$3" <<'RUBY'
page, title, description = ARGV
document = Nokogiri::HTML5(File.read(page))
expected = {
  ['name', 'description'] => description,
  ['property', 'og:title'] => title,
  ['property', 'og:description'] => description,
  ['property', 'og:site_name'] => 'The Contemporary Lojban Language',
  ['property', 'og:type'] => 'website',
  ['name', 'twitter:card'] => 'summary',
  ['name', 'theme-color'] => '#1f5f5b'
}

tags = document.css('meta').flat_map do |meta|
  %w[name property].filter_map do |attribute|
    key = meta[attribute]
    next unless key&.match?(/\A(?:description|og:.*|twitter:.*|theme-color)\z/)

    abort "Preview tag outside the parsed head: #{key}" unless meta.parent == document.at_css('head')
    [[attribute, key], meta['content']]
  end
end
abort "Incorrect preview tags: #{tags.inspect}" unless tags.length == expected.size && tags.to_h == expected
abort 'Description must contain 1 to 300 characters' unless description.length.between?(1, 300)
RUBY
  then
    echo "ok   $1 has the expected preview tags in its head"
  else
    echo "FAIL $1 preview tags"
    fails=$((fails + 1))
  fi
}

# --- formats
eq "default formats" "html,epub,pdf" "$(site_formats "")"
eq "canonical order and duplicates" "html,pdf,pdf-weasyprint" "$(site_formats "pdf-weasyprint,html,pdf,html")"
eq "spaces ignored" "epub,pdf-typst" "$(site_formats " pdf-typst , epub")"
eq "pdf-only" "pdf-weasyprint" "$(site_formats "pdf-weasyprint")"
fails_with "unknown format" site_formats "html,docx"
fails_with "only commas" site_formats ","
eq "release files" "cll-1.3.6-html.tar.gz cll.epub cll.pdf cll-weasyprint.pdf" \
  "$(site_release_files "html,epub,pdf,pdf-weasyprint" 1.3.6 | paste -sd' ')"
eq "download files" "cll-typst.pdf cll-context.pdf" \
  "$(site_download_files "html,pdf-typst,pdf-context" 1.3.6 | paste -sd' ')"

# markdown is accepted, sorted after the registry formats, and ignored by
# the Pages deploy (issue #569).
eq "markdown sorts after the registry formats" "html,pdf,markdown" "$(site_formats "markdown,pdf,html")"
eq "the Pages formats leave out markdown" "html,pdf" "$(site_pages_formats "html,pdf,markdown")"
eq "markdown has no release file" "cll-1.5.0-html.tar.gz cll.pdf" \
  "$(site_release_files "$(site_pages_formats "html,pdf,markdown")" 1.5.0 | paste -sd' ')"
eq "markdown needs no Pages toolchain" "base prince" "$(site_toolchains "html,pdf,markdown" | paste -sd' ')"
eq "no markdown file is a release format file" no "$(site_is_format_file markdown && echo yes || echo no)"
printf '1.5.0\tedition/1.5.0\thtml,epub,markdown\n1.4.0\tedition/1.4.0\n' > "$t/md.tsv"
eq "site rows keep markdown" "1.4.0 edition/1.4.0 html,epub,pdf|1.5.0 edition/1.5.0 html,epub,markdown" \
  "$(site_rows "$t/md.tsv" | tr '\t' ' ' | paste -sd'|')"
eq "Pages rows leave out markdown" "1.4.0 edition/1.4.0 html,epub,pdf|1.5.0 edition/1.5.0 html,epub" \
  "$(site_pages_rows "$t/md.tsv" | tr '\t' ' ' | paste -sd'|')"
printf '1.5.0\tedition/1.5.0\tmarkdown\n' > "$t/md-only.tsv"
fails_with "a row with markdown alone" site_rows "$t/md-only.tsv"

# Cleanup recognizes exact registry files and archives of any valid version.
for file in cll.pdf cll.epub cll-typst.pdf cll-1.0-html.tar.gz cll-1.4-rc2-html.tar.gz; do
  eq "registered format file $file" yes "$(site_is_format_file "$file" && echo yes || echo no)"
done
for file in notes.txt sample.pdf cll-notes-html.tar.gz cll-unregistered.pdf cll-1.4-html.tar.gz.backup; do
  eq "manual asset $file stays outside cleanup" no "$(site_is_format_file "$file" && echo yes || echo no)"
done

# --- versions
eq "prerelease detection" "yes no" \
  "$(site_is_prerelease 1.3.6-rc1 && echo yes || echo no) $(site_is_prerelease 1.3.6 && echo yes || echo no)"
eq "version syntax" "1.3.6 1.3.6-rc1 1.10" \
  "$(for v in 1.3.6 1.3.6-rc1 1.10 1.3.6rc1 v1.3 1.3.6-; do site_is_version "$v" && printf '%s ' "$v"; done | sed 's/ $//')"
eq "version order" "1.3.5 1.3.6-rc1 1.3.6-rc2 1.3.6-rc10 1.3.6 1.3.10-rc1 1.3.10" \
  "$(printf '%s\n' 1.3.10 1.3.6 1.3.6-rc10 1.3.5 1.3.6-rc2 1.3.10-rc1 1.3.6-rc1 | site_sort_versions | paste -sd' ')"

printf '# comment\n1.3.6\tedition/1.3.6\thtml,epub,pdf,pdf-weasyprint\n1.3.6-rc1\tedition/1.3.6-rc1\tpdf-weasyprint\n\n1.3.5\tedition/1.3.5\n' > "$t/v.tsv"
eq "rows oldest first, default formats filled in" \
  "1.3.5 edition/1.3.5 html,epub,pdf|1.3.6-rc1 edition/1.3.6-rc1 pdf-weasyprint|1.3.6 edition/1.3.6 html,epub,pdf,pdf-weasyprint" \
  "$(site_rows "$t/v.tsv" | tr '\t' ' ' | paste -sd'|')"
printf '1.3.5\tedition/1.3.5\n1.3.5\tedition/x\n' > "$t/dup.tsv"
fails_with "duplicate version" site_rows "$t/dup.tsv"
printf '1.3.5\tedition/1.3.5\thtml,odt\n' > "$t/bad.tsv"
fails_with "unknown format in a row" site_rows "$t/bad.tsv"
printf 'v1.3.5\tedition/1.3.5\n' > "$t/bad2.tsv"
fails_with "bad version in a row" site_rows "$t/bad2.tsv"
printf '1.3.5\n' > "$t/bad3.tsv"
fails_with "row without a ref" site_rows "$t/bad3.tsv"
eq "the real versions.tsv parses" "0" "$(site_rows "$here/../pages/versions.tsv" >/dev/null; echo $?)"

eq "dotted prerelease identifiers" "1.3.6-alpha.1 1.3.6-rc.2 1.3.6-rc.10 1.3.6" \
  "$(printf '%s\n' 1.3.6 1.3.6-rc.10 1.3.6-alpha.1 1.3.6-rc.2 | site_sort_versions | paste -sd' ')"
for candidate in 1.3.6-alpha.1 1.3.6-rc.2 1.3.6-1; do
  eq "prerelease syntax $candidate" yes "$(site_is_version "$candidate" && echo yes || echo no)"
done

# --- build-versions.sh with stubs
# A copy of the pages tooling, where build-site.sh records its arguments
# and makes the files of its formats, and gh and git are stubs that work
# on a directory of fake releases.
w="$t/bv"; mkdir -p "$w/scripts" "$w/bin" "$w/rel" "$w/log"
cp "$here/build-versions.sh" "$here/safe-rm-tree.sh" "$here/site-versions.sh" "$here/docbook-diff.py" "$here/docbook-diff-gloss.rb" "$here/docbook-diff.xsl" "$here/docbook-diff-html5.xsl" "$here/docbook-diff-style.xsl" "$w/scripts/"
cat > "$w/scripts/build-site.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
. scripts/site-versions.sh
src="$1" ver="$2" out="$4" prev="${5-}" label="${6-}"
formats="$(site_formats "${FORMATS:-}")"
echo "$ver formats=$formats prev=$prev label=$label diffs_only=${DIFFS_ONLY:-}" >> "$LOG/build-site"
echo "$ver=${CLL_BUILD_VERSION:-}" >> "$LOG/build-version"
d="$out/$ver"; mkdir -p "$d"
if [ -z "${DIFFS_ONLY:-}" ]; then
  if site_has_format "$formats" html; then mkdir -p "$d/xhtml_no_chunks" "$d/xhtml_section_chunks"; echo "built $CLL_BUILD_VERSION" > "$d/xhtml_no_chunks/index.html"; echo "built $CLL_BUILD_VERSION" > "$d/xhtml_section_chunks/index.html"; fi
  for f in $(site_download_files "$formats" "$ver"); do echo "built $ver $CLL_BUILD_VERSION" > "$d/$f"; done
fi
if site_has_format "$formats" html; then
  for comparison in diff_from_official diff_from_uncll diff_from_previous; do
    mkdir -p "$d/$comparison"
    printf '<p>Comparison</p>\n' | tee "$d/$comparison/"difference{,_prefixed}.html >/dev/null
  done
fi
cat > "$d/index.html" <<HTML
<!doctype html><html lang="en"><head><title>Version $ver</title>
</head><body>Version $ver</body></html>
HTML
# Simulate another actor publishing a release while the build runs.
if [ -n "${PUBLISH_DURING_BUILD:-}" ]; then
  jq '.draft = false' "$REL/$PUBLISH_DURING_BUILD.json" > "$REL/next.json"
  mv "$REL/next.json" "$REL/$PUBLISH_DURING_BUILD.json"
fi
if [ -n "${ADD_DURING_BUILD:-}" ]; then
  echo added > "$REL/$ADD_DURING_BUILD/cll-0.9-rc1-html.tar.gz"
  echo added > "$REL/$ADD_DURING_BUILD/late-asset.txt"
fi
EOF
cat > "$w/scripts/check-site-width.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
kind=width
if [ "$1" = --comparisons ]; then kind=width-comparisons; shift; fi
echo "$kind $3" >> "$LOG/events"
book="$2/$3"
if [ "$kind" = width ]; then
  test -s "$book/xhtml_section_chunks/index.html"
  test -s "$book/xhtml_no_chunks/index.html"
fi
for comparison in diff_from_official diff_from_uncll diff_from_previous; do
  for page in "$book/$comparison/"difference{,_prefixed}.html; do
    test -s "$page"
  done
done
[ "${FAIL_WIDTH:-}" != "$3" ]
EOF
cat > "$w/bin/git" <<'EOF'
#!/bin/bash
# Tag files under $REL/tags/ let a test move a published tag off its branch.
# <tag>.missing fails the fetch. <tag>.object is the tag object. <tag>.peeled
# is the commit, and it is returned only for a ^{commit} revision.
case "$1 $2" in
  "rev-parse HEAD") echo pagescommit ;;
  "rev-parse refs/tags/"*)
    spec="$2"
    peeled=no
    case "$spec" in
      *'^{commit}') peeled=yes; spec="${spec%'^{commit}'}" ;;
    esac
    tag="${spec#refs/tags/}"
    if [ -f "$REL/tags/$tag.missing" ]; then
      echo "missing tag $tag" >&2
      exit 1
    fi
    if [ "$peeled" = yes ] && [ -f "$REL/tags/$tag.peeled" ]; then
      cat "$REL/tags/$tag.peeled"
    elif [ -f "$REL/tags/$tag.object" ]; then
      cat "$REL/tags/$tag.object"
    else
      ver="${tag#v}"
      echo "commit-of-edition/$ver"
    fi
    ;;
  "rev-parse "*) echo "commit-of-${2#origin/}" ;;
  "show commit-of-edition/"*)
    ver="${2#commit-of-edition/}"; ver="${ver%:.env}"
    printf 'VERSION="%s"\n' "${BAD_EDITION_VERSION:-colojban-$ver}" ;;
  "show "*)
    if [ -f "$REL/show/$2" ]; then cat "$REL/show/$2"; else echo "unexpected git show $2" >&2; exit 1; fi ;;
  "fetch --no-tags")
    echo "git $*" >> "$LOG/git"
    refspec="$4"
    tag="${refspec%%:*}"
    tag="${tag#refs/tags/}"
    if [ -f "$REL/tags/$tag.missing" ]; then
      echo "fatal: couldn't find remote ref refs/tags/$tag" >&2
      exit 1
    fi
    ;;
  "worktree add") echo "git $*" >> "$LOG/git" ;;
  *) echo "unexpected git $*" >&2; exit 1 ;;
esac
EOF
cat > "$w/bin/gh" <<'EOF'
#!/bin/bash
# Fake releases: $REL/<tag>/ holds the assets, $REL/<tag>.json the fields.
set -euo pipefail
case "$1 $2" in
  "api --paginate")
    for j in "$REL"/*.json; do
      tag="$(basename "$j" .json)"
      assets="$(cd "$REL/$tag" 2>/dev/null && for a in *; do [ -e "$a" ] && printf '{"name":"%s","digest":"sha256:%s"},' "$a" "$(sha256sum "$a" | cut -c1-8)"; done || true)"
      jq -c --arg t "$tag" --argjson a "[${assets%,}]" '. + {tag_name: $t, assets: $a}' "$j"
    done ;;
  "api -X") echo "create site-build-cache" >> "$LOG/events"; echo "gh $*" >> "$LOG/gh"; t="$(printf '%s\n' "$@" | sed -n 's/^tag_name=//p')"; mkdir -p "$REL/$t"; echo '{"id":9,"draft":true,"prerelease":false}' > "$REL/$t.json" ;;
  "release view") tag="$3"
    echo "view $tag" >> "$LOG/events"
    if [ "${FAIL_VIEW_TAG:-}" = "$tag" ]; then exit 7; fi
    assets="$(cd "$REL/$tag" && for a in *; do [ ! -e "$a" ] || printf '{"name":"%s"},' "$a"; done)"
    jq -c --argjson a "[${assets%,}]" '{isDraft:.draft,assets:$a}' "$REL/$tag.json" ;;
  "release download") tag="$3"; shift 3; pat="" dir=""
    while [ $# -gt 0 ]; do case "$1" in -p) pat="$2"; shift 2 ;; -D) dir="$2"; shift 2 ;; *) shift ;; esac; done
    cp "$REL/$tag/$pat" "$dir/"
    if [ "$tag" = site-build-cache ] && [ -n "${PUBLISH_DURING_DOWNLOAD:-}" ]; then
      jq '.draft = false' "$REL/$PUBLISH_DURING_DOWNLOAD.json" > "$REL/next.json"
      mv "$REL/next.json" "$REL/$PUBLISH_DURING_DOWNLOAD.json"
    fi ;;
  "release upload") tag="$3"; echo "upload $tag" >> "$LOG/events"; shift 3
    while [ $# -gt 0 ]; do case "$1" in -R) shift 2 ;; --clobber) shift ;;
      *) cp "$1" "$REL/$tag/"; echo "upload $tag $(basename "$1")" >> "$LOG/gh"; shift ;; esac; done ;;
  "release delete-asset") echo "delete $3" >> "$LOG/events"; rm -f "$REL/$3/$4"; echo "delete $3 $4" >> "$LOG/gh" ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$w/bin/"* "$w/scripts/build-site.sh"
rel() { # <tag> <draft> <prerelease> <assets...>
  local tag="$1"; mkdir -p "$w/rel/$tag"
  printf '{"id":1,"draft":%s,"prerelease":%s}\n' "$2" "$3" > "$w/rel/$tag.json"
  shift 3; local a; for a in "$@"; do echo "released $a" > "$w/rel/$tag/$a"; done
}
# 1.3.5: published, default formats. 1.3.6-rc1: published prerelease,
# PDF only. 1.3.6-rc2: draft prerelease, html and WeasyPrint. 1.3.6:
# draft final with a stale cll-typst.pdf. 1.3.7: no release.
rel v1.3.5 false false cll-1.3.5-html.tar.gz cll.pdf cll.epub
mkdir -p "$t/arch/1.3.5/xhtml_no_chunks"; echo released > "$t/arch/1.3.5/xhtml_no_chunks/index.html"
mkdir -p "$t/arch/1.3.5/xhtml_section_chunks"; echo released > "$t/arch/1.3.5/xhtml_section_chunks/index.html"
tar -C "$t/arch" -czf "$w/rel/v1.3.5/cll-1.3.5-html.tar.gz" 1.3.5
rel v1.3.6-rc1 false true cll-weasyprint.pdf
rel v1.3.6-rc2 true true
rel v1.3.6 true false cll-typst.pdf cll-1.0-html.tar.gz notes.txt
printf '1.3.7\tedition/1.3.7\thtml\n1.3.6\tedition/1.3.6\thtml,epub,pdf,pdf-weasyprint\n1.3.6-rc2\tedition/1.3.6-rc2\thtml,pdf-weasyprint\n1.3.6-rc1\tedition/1.3.6-rc1\tpdf-weasyprint\n1.3.5\tedition/1.3.5\n' > "$w/versions.tsv"
prepare_width() {
  ( cd "$w" && PATH="$w/bin:$PATH" REL="$w/rel" LOG="$w/log" GITHUB_REPOSITORY=o/r \
    SITE_RELEASES_JSON="$w/releases.json" bash scripts/build-versions.sh --prepare-width-check "$1" )
}
run_bv() {
  ( cd "$w" && PATH="$w/bin:$PATH" REL="$w/rel" LOG="$w/log" GITHUB_REPOSITORY=o/r BASELINE_COMMIT=b \
      CLL_WIDTH_CHECKER=stub.cjs FORCE_REBUILD="${1:-false}" bash scripts/build-versions.sh versions.tsv origin/baseline "$w/out" ) > "$w/log/run" 2>&1
}
printf '1.3.6-rc1\tedition/1.3.6-rc1\tpdf-weasyprint\n1.3.7\tedition/1.3.7\tpdf\n' > "$w/no-width.tsv"
eq "published and source-built PDF-only versions skip browser setup" false "$(prepare_width no-width.tsv)"
printf '1.3.5\tedition/1.3.5\thtml\n1.3.7\tedition/1.3.7\tpdf\n' > "$w/published-width.tsv"
eq "published HTML needs browser setup for its comparison pages" true "$(prepare_width published-width.tsv)"
eq "source-built HTML needs browser setup" true "$(prepare_width versions.tsv)"
if SITE_RELEASES_JSON="$w/releases.json" run_bv; then
  echo "ok   build-versions.sh runs with the prepared snapshot"
else
  echo "FAIL build-versions.sh with the prepared snapshot"
  cat "$w/log/run"
  fails=$((fails + 1))
fi
checked_versions=$'width 1.3.6-rc2\nwidth 1.3.6\nwidth 1.3.7'
eq "checks source-built HTML versions in full" \
  "$checked_versions" "$(grep '^width ' "$w/log/events" || true)"
eq "checks only the comparison pages of published HTML versions" \
  "width-comparisons 1.3.5" "$(grep '^width-comparisons ' "$w/log/events" || true)"
eq "order, formats and previous final release" \
"1.3.5 formats=html,epub,pdf prev= label= diffs_only=1|1.3.6-rc1 formats=pdf-weasyprint prev=commit-of-edition/1.3.5 label=v1.3.5 diffs_only=1|1.3.6-rc2 formats=html,pdf-weasyprint prev=commit-of-edition/1.3.5 label=v1.3.5 diffs_only=|1.3.6 formats=html,epub,pdf,pdf-weasyprint prev=commit-of-edition/1.3.5 label=v1.3.5 diffs_only=|1.3.7 formats=html prev=origin/edition/1.3.6 label=v1.3.6 diffs_only=" \
  "$(paste -sd'|' "$w/log/build-site")"
eq "published 1.3.5 records the same commit as its branch" "commit=commit-of-edition/1.3.5" \
  "$(grep '^commit=' "$w/out/1.3.5/BUILD-INFO")"
eq "published 1.3.5 serves its released PDF" "released cll.pdf" "$(cat "$w/out/1.3.5/cll.pdf")"
eq "published 1.3.5 serves its released HTML" "released" "$(cat "$w/out/1.3.5/xhtml_no_chunks/index.html")"
eq "published PDF-only prerelease has only its PDF" "BUILD-INFO cll-weasyprint.pdf index.html" "$(ls "$w/out/1.3.6-rc1" | paste -sd' ')"
eq "draft rc2 gets exactly its files" "cll-1.3.6-rc2-html.tar.gz cll-weasyprint.pdf" "$(ls "$w/rel/v1.3.6-rc2" | paste -sd' ')"
eq "draft 1.3.6 removes known stale files and preserves manual assets" "cll-1.3.6-html.tar.gz cll-weasyprint.pdf cll.epub cll.pdf notes.txt" "$(ls "$w/rel/v1.3.6" | paste -sd' ')"
eq "manual asset content stays unchanged" "released notes.txt" "$(cat "$w/rel/v1.3.6/notes.txt")"
eq "manual asset gets a warning" 1 "$(grep -c "::warning::draft release v1.3.6 has unlisted asset 'notes.txt'" "$w/log/run")"
eq "another version's archive is removed" 1 "$(grep -c '^delete v1.3.6 cll-1.0-html.tar.gz$' "$w/log/gh")"
eq "published releases did not change" "" "$(grep -E ' v1\.3\.(5|6-rc1) ' "$w/log/gh" || true)"
eq "a release without a draft gets a warning" "1" "$(grep -c 'release v1.3.7 does not exist' "$w/log/run")"
eq "BUILD-INFO records the formats" "formats=pdf-weasyprint" "$(grep '^formats=' "$w/out/1.3.6-rc1/BUILD-INFO")"
eq "published 1.3.5 serves its released ePub" 'released cll.epub' "$(cat "$w/out/1.3.5/cll.epub")"
for file in xhtml_no_chunks/index.html xhtml_section_chunks/index.html cll.pdf cll-weasyprint.pdf cll.epub; do
  eq "draft final uses its declared version in $file" 1 "$(grep -c 'colojban-1.3.6$' "$w/out/1.3.6/$file")"
done
eq "HTML archive carries the declared version" 'built colojban-1.3.6' \
  "$(tar -xOzf "$w/rel/v1.3.6/cll-1.3.6-html.tar.gz" 1.3.6/xhtml_no_chunks/index.html)"
# Seed the published version's cache before assembly. A fresh build
# cannot recreate this comparison body.
warm="$t/warm-cache"
archive="$w/rel/site-build-cache/cll-1.3.5-html.tar.gz"
comparison=diff_from_official/difference.html
mkdir -p "$warm"
tar -xzf "$archive" -C "$warm"
mkdir -p "$warm/1.3.5/diff_from_official"
printf '<html><head><title>Comparison</title></head><body>Cached on 2001-02-03.</body></html>\n' \
  > "$warm/1.3.5/$comparison"
tar -C "$warm" -czf "$archive" 1.3.5
# A second run restores every version from the cache.
: > "$w/log/build-site"; : > "$w/log/events"
run_bv
eq "second run restores everything from the cache" "" "$(cat "$w/log/build-site")"
eq "checks the same source-built HTML on cache hits" \
  "$checked_versions" "$(grep '^width ' "$w/log/events" || true)"
eq "checks the published comparison pages on cache hits" \
  "width-comparisons 1.3.5" "$(grep '^width-comparisons ' "$w/log/events" || true)"
assembled="$t/assembled"
mkdir -p "$assembled"
cp -pr "$w/out/." "$assembled/"
bash "$here/gen-site-index.sh" "$assembled" >/dev/null
expect_preview "$assembled/1.3.5/index.html" 'The Contemporary Lojban Language, version 1.3.5' \
  'Read or download version 1.3.5.'
expect_preview "$assembled/1.3.6-rc1/index.html" 'The Contemporary Lojban Language, version 1.3.6-rc1' \
  'Read or download version 1.3.6-rc1.'
eq "assembly preserves the cached comparison bytes" yes \
  "$(cmp -s "$warm/1.3.5/$comparison" "$assembled/1.3.5/$comparison" && echo yes || echo no)"
eq "assembly preserves the unassembled version page" yes \
  "$(cmp -s "$warm/1.3.5/index.html" "$w/out/1.3.5/index.html" && echo yes || echo no)"
eq "assembly changes only the version page head" yes \
  "$(sed '/^<meta /d' "$assembled/1.3.5/index.html" | cmp -s "$warm/1.3.5/index.html" - && echo yes || echo no)"
bash "$here/gen-site-index.sh" "$assembled" >/dev/null
expect_preview "$assembled/1.3.5/index.html" 'The Contemporary Lojban Language, version 1.3.5' \
  'Read or download version 1.3.5.'
# Edition labels do not depend on publication tags. Reject bad metadata
# even when a cache entry exists, before any release or cache write.
eq "edition rows pass their exact versions to every build" \
  $'1.3.5=colojban-1.3.5\n1.3.6-rc1=colojban-1.3.6-rc1\n1.3.6-rc2=colojban-1.3.6-rc2\n1.3.6=colojban-1.3.6\n1.3.7=colojban-1.3.7' "$(cat "$w/log/build-version")"
: > "$w/log/gh"
if BAD_EDITION_VERSION=colojban-9.9 run_bv; then
  echo "FAIL mismatched edition VERSION must stop the run"; fails=$((fails + 1))
else
  eq "mismatched edition VERSION names the expected version" 1 "$(grep -c 'expected colojban-1.3.5' "$w/log/run")"
fi
eq "mismatched edition VERSION writes no release or cache" "" "$(cat "$w/log/gh")"
if BAD_EDITION_VERSION=colojban-1.3.5+dev run_bv; then
  echo "FAIL development VERSION on an edition must stop the run"; fails=$((fails + 1))
else
  echo "ok   development VERSION on an edition stops the run"
fi
cp "$w/versions.tsv" "$w/versions.saved"
sed -i 's|edition/1.3.5|edition/9.9|' "$w/versions.tsv"
if run_bv; then
  echo "FAIL edition ref must match its row version"; fails=$((fails + 1))
else
  eq "mismatched edition ref names the expected ref" 1 "$(grep -c 'expected edition/1.3.5' "$w/log/run")"
fi
mv "$w/versions.saved" "$w/versions.tsv"
# Old tooling cannot supply a cache hit after the version policy changes.
mkdir -p "$t/stale-cache"
tar -xzf "$w/rel/site-build-cache/cll-1.3.6-rc2-html.tar.gz" -C "$t/stale-cache"
sed -i 's/^tools_sha256=.*/tools_sha256=before-release-version-fix/' "$t/stale-cache/1.3.6-rc2/BUILD-INFO"
tar -C "$t/stale-cache" -czf "$w/rel/site-build-cache/cll-1.3.6-rc2-html.tar.gz" 1.3.6-rc2
: > "$w/log/build-site"; : > "$w/log/build-version"
run_bv
eq "old tooling rebuilds the draft without FORCE_REBUILD" \
  "1.3.6-rc2 formats=html,pdf-weasyprint prev=commit-of-edition/1.3.5 label=v1.3.5 diffs_only=" "$(cat "$w/log/build-site")"
eq "rebuilt draft gets its plain edition version" "1.3.6-rc2=colojban-1.3.6-rc2" "$(cat "$w/log/build-version")"
: > "$w/log/build-site"
# A development row receives no release override.
cp "$w/versions.tsv" "$w/versions.saved"
sed -i 's|edition/1.3.7|main|' "$w/versions.tsv"
: > "$w/log/build-site"; : > "$w/log/build-version"
CLL_BUILD_VERSION=ambient-override run_bv
eq "a main row keeps source version resolution" '1.3.7=' "$(cat "$w/log/build-version")"
mv "$w/versions.saved" "$w/versions.tsv"
run_bv
: > "$w/log/build-site"
# A changed format list misses the cache for that version only.
sed -i 's/^1.3.7\tedition\/1.3.7\thtml$/1.3.7\tedition\/1.3.7\thtml,pdf-typst/' "$w/versions.tsv"
run_bv
eq "a changed format list rebuilds that version" "1.3.7 formats=html,pdf-typst prev=origin/edition/1.3.6 label=v1.3.6 diffs_only=" "$(cat "$w/log/build-site")"
# markdown in a row changes nothing in the Pages deploy: no rebuild, and
# no file is expected on the published release (issue #569).
cp "$w/versions.tsv" "$w/versions.saved"
sed -i -e 's/^1.3.5\tedition\/1.3.5$/1.3.5\tedition\/1.3.5\thtml,epub,pdf,markdown/' \
  -e 's/^1.3.7\tedition\/1.3.7\thtml,pdf-typst$/1.3.7\tedition\/1.3.7\thtml,pdf-typst,markdown/' "$w/versions.tsv"
eq "the markdown fixture lists markdown twice" 2 "$(grep -c ',markdown$' "$w/versions.tsv")"
: > "$w/log/build-site"
if run_bv; then
  eq "markdown in a row rebuilds nothing" "" "$(cat "$w/log/build-site")"
  eq "a published release with markdown keeps its files" "cll-1.3.5-html.tar.gz cll.epub cll.pdf" "$(ls "$w/rel/v1.3.5" | paste -sd' ')"
else
  echo "FAIL markdown in a row stops the Pages run"; cat "$w/log/run"; fails=$((fails + 1))
fi
mv "$w/versions.saved" "$w/versions.tsv"
# A published release that lacks a file of its formats stops the run.
rm "$w/rel/v1.3.6-rc1/cll-weasyprint.pdf"
if run_bv; then echo "FAIL a published release without its file must stop the run"; fails=$((fails + 1)); else
  eq "a published release without its file stops the run" "1" "$(grep -c 'published release v1.3.6-rc1 has a different asset set' "$w/log/run")"; fi
rel v1.3.6-rc1 false false cll-weasyprint.pdf
run_bv
eq "a prerelease release not marked as prerelease gets a warning" "1" "$(grep -c 'release v1.3.6-rc1 is for a prerelease version but is not marked' "$w/log/run")"

# Each release's fresh read and mutations form one uninterrupted group.
# The cache gets a separate live read after that version's asset changes.
for target in v1.3.6-rc2 v1.3.6; do
  eq "fresh view directly precedes upload for $target" "view $target" \
    "$(awk -v target="$target" '$0 == "upload " target {print previous; exit} {previous=$0}' "$w/log/events")"
done

# Isolated race fixtures use the real orchestrator and fake API state.
race_case() { # <case> <publication target> <failed-read target> <late-asset target>
  local name="$1" publish="$2" failed_read="$3" late="$4"
  local original="$w" w="$t/race-$1"
  mkdir -p "$w/scripts" "$w/bin" "$w/rel" "$w/log"
  cp "$original/scripts/"* "$w/scripts/"
  cp "$original/bin/"* "$w/bin/"
  rel v1.4 true false cll-typst.pdf
  rel site-build-cache true false
  printf '1.4\tedition/1.4\tpdf-weasyprint\n' > "$w/versions.tsv"
  if PUBLISH_DURING_BUILD="$publish" FAIL_VIEW_TAG="$failed_read" ADD_DURING_BUILD="$late" run_bv true; then
    eq "$name succeeds" yes "$([ -z "$publish$failed_read" ] && echo yes || echo no)"
  else
    eq "$name refuses unsafe writes" yes "$([ -n "$publish$failed_read" ] && echo yes || echo no)"
  fi
  if [ -n "$publish$failed_read" ]; then
    local blocked="${publish:-$failed_read}"
    eq "$name leaves $blocked assets unchanged" "" "$(grep -E "^(upload|delete) $blocked( |$)" "$w/log/gh" 2>/dev/null || true)"
    eq "$name reports the refusal" 1 "$(grep -c 'refusing asset changes' "$w/log/run")"
    if [ "$blocked" = v1.4 ]; then
      eq "$name writes no cache before refusal" "" "$(cat "$w/log/gh" 2>/dev/null || true)"
    fi
  else
    eq "late known files are removed and manual assets stay" "cll-weasyprint.pdf late-asset.txt" "$(ls "$w/rel/v1.4" | paste -sd' ')"
    eq "late manual asset gets a warning" 1 "$(grep -c "::warning::draft release v1.4 has unlisted asset 'late-asset.txt'" "$w/log/run")"
    eq "late archive from another version is removed" 1 "$(grep -c '^delete v1.4 cll-0.9-rc1-html.tar.gz$' "$w/log/gh")"
    eq "all version writes stay together after one fresh read" \
      $'view v1.4\nupload v1.4\ndelete v1.4\ndelete v1.4\nview site-build-cache\nupload site-build-cache' \
      "$(cat "$w/log/events")"
  fi
}
race_case "publish version during build" v1.4 '' ''
race_case "publish cache during build" site-build-cache '' ''
race_case "version read failure" '' v1.4 ''
race_case "cache read failure" '' site-build-cache ''
race_case "fresh asset cleanup" '' '' v1.4

# A cache hit still needs a new decision before uploading to a draft.
cached_race() {
  local w="$t/race-fresh asset cleanup"
  : > "$w/log/gh"; : > "$w/log/build-site"
  if PUBLISH_DURING_DOWNLOAD=v1.4 run_bv; then
    echo "FAIL publication during cache restore must refuse writes"; fails=$((fails + 1))
  else
    echo "ok   publication during cache restore refuses writes"
  fi
  eq "cached publication race runs no build" "" "$(cat "$w/log/build-site")"
  eq "cached publication race changes no release" "" "$(cat "$w/log/gh")"
}
cached_race

# A failed width check must stop both a fresh build and a cache hit before
# any draft or cache mutation. A known stale format makes deletion observable.
width_write_order() {
  local original="$w" w="$t/width-order"
  mkdir -p "$w/scripts" "$w/bin" "$w/rel" "$w/log"
  cp "$original/scripts/"* "$w/scripts/"
  cp "$original/bin/"* "$w/bin/"
  rel v1.4 true false cll-typst.pdf
  printf '1.4\tedition/1.4\thtml,epub\n' > "$w/versions.tsv"

  local source
  for source in build cache; do
    if [ "$source" = cache ]; then
      : > "$w/log/events"
      run_bv
      eq "passing width check precedes draft upload, removal and cache writes" \
        $'width 1.4\nview v1.4\nupload v1.4\ndelete v1.4\ncreate site-build-cache\nview site-build-cache\nupload site-build-cache' \
        "$(cat "$w/log/events")"
      printf 'stale format\n' > "$w/rel/v1.4/cll-typst.pdf"
    fi
    : > "$w/log/events"; : > "$w/log/gh"; : > "$w/log/build-site"
    if FAIL_WIDTH=1.4 run_bv; then
      echo "FAIL width rejection stops the $source path"; fails=$((fails + 1))
    else
      echo "ok   width rejection stops the $source path"
    fi
    eq "failed $source gate runs before any release write" "width 1.4" "$(cat "$w/log/events")"
    eq "failed $source gate writes no draft or cache assets" "" "$(cat "$w/log/gh")"
    eq "failed $source gate preserves the stale draft asset" yes \
      "$([ -f "$w/rel/v1.4/cll-typst.pdf" ] && echo yes || echo no)"
    if [ "$source" = build ]; then
      eq "failed width check creates no cache release" no \
        "$([ -e "$w/rel/site-build-cache.json" ] && echo yes || echo no)"
    else
      eq "rejected cache hit is checked without a rebuild" "" "$(cat "$w/log/build-site")"
      eq "rejected cache hit was restored" 1 "$(grep -c 'restored from site-build-cache' "$w/log/run" || true)"
    fi
  done
}
width_write_order

# A published version's comparison pages pass the width check too. The
# check precedes the cache writes on a fresh build of its comparisons, and
# a failure stops both a fresh build and a cache hit before any write.
published_width_write_order() {
  local original="$w" w="$t/published-width-order"
  mkdir -p "$w/scripts" "$w/bin" "$w/rel" "$w/log" "$t/published-arch/1.5/xhtml_no_chunks" "$t/published-arch/1.5/xhtml_section_chunks"
  cp "$original/scripts/"* "$w/scripts/"
  cp "$original/bin/"* "$w/bin/"
  rel v1.5 false false
  echo released > "$t/published-arch/1.5/xhtml_no_chunks/index.html"
  echo released > "$t/published-arch/1.5/xhtml_section_chunks/index.html"
  tar -C "$t/published-arch" -czf "$w/rel/v1.5/cll-1.5-html.tar.gz" 1.5
  printf '1.5\tedition/1.5\thtml\n' > "$w/versions.tsv"

  : > "$w/log/events"; : > "$w/log/build-site"
  run_bv true
  eq "published fresh build rebuilds only the comparisons" "1.5 formats=html prev= label= diffs_only=1" \
    "$(cat "$w/log/build-site")"
  eq "passing published comparison check precedes the cache writes" \
    $'width-comparisons 1.5\ncreate site-build-cache\nview site-build-cache\nupload site-build-cache' \
    "$(cat "$w/log/events")"

  local source force
  for source in build cache; do
    force=false; [ "$source" = build ] && force=true
    : > "$w/log/events"; : > "$w/log/gh"; : > "$w/log/build-site"
    if FAIL_WIDTH=1.5 run_bv "$force"; then
      echo "FAIL a wide published comparison page stops the $source path"; fails=$((fails + 1))
    else
      echo "ok   a wide published comparison page stops the $source path"
    fi
    eq "failed published $source check runs before any write" "width-comparisons 1.5" "$(cat "$w/log/events")"
    eq "failed published $source check writes no release or cache asset" "" "$(cat "$w/log/gh")"
    eq "failed published $source check names the version" 1 \
      "$(grep -c '::error::\[1.5\] phone-width check failed' "$w/log/run")"
    if [ "$source" = build ]; then
      eq "failed published build check followed a fresh build" "1.5 formats=html prev= label= diffs_only=1" \
        "$(cat "$w/log/build-site")"
    else
      eq "failed published cache check needed no rebuild" "" "$(cat "$w/log/build-site")"
    fi
  done
  eq "the published release keeps its assets" "cll-1.5-html.tar.gz" "$(ls "$w/rel/v1.5" | paste -sd' ')"
}
published_width_write_order

# The real check-site-width.sh, with a recording checker in place of the
# browser tool. The tests above replace the wrapper, so this one checks
# which files, widths and engines it passes on, and its exit status.
real_width_wrapper() {
  local s="$t/real-width" rec="$t/real-width/checker.cjs" log="$t/real-width/calls" out status
  mkdir -p "$s"
  cat > "$rec" <<'EOF'
const fs = require('fs');
const [widths, ...paths] = process.argv.slice(2);
const browser = process.env.CLL_WIDTH_BROWSER;
fs.appendFileSync(process.env.RECORD, [browser, widths, ...paths].join(' ') + '\n');
process.exit(browser === process.env.FAIL_ENGINE ? 1 : 0);
EOF
  expected_paths() { # [--comparisons] <version>...
    local books=true v c
    if [ "$1" = --comparisons ]; then books=false; shift; fi
    for v in "$@"; do
      if "$books"; then printf ' %s' "$s/$v/xhtml_section_chunks" "$s/$v/xhtml_no_chunks"; fi
      for c in diff_from_official diff_from_uncll diff_from_previous; do
        printf ' %s' "$s/$v/$c/difference.html" "$s/$v/$c/difference_prefixed.html"
      done
    done
  }
  wrapper() { : > "$log"; RECORD="$log" bash "$here/check-site-width.sh" "$@" 2>/dev/null; }

  status=0; wrapper "$rec" "$s" 1.4 1.5 || status=$?
  out="$(expected_paths 1.4 1.5)"
  eq "real width wrapper checks both books and six comparison pages per version" \
    "chromium 320,390$out"$'\n'"webkit 320,390$out" "$(cat "$log")"
  eq "real width wrapper passes when both engines pass" 0 "$status"

  status=0; wrapper --comparisons "$rec" "$s" 1.4 1.5 || status=$?
  out="$(expected_paths --comparisons 1.4 1.5)"
  eq "real width wrapper with --comparisons checks only the comparison pages" \
    "chromium 320,390$out"$'\n'"webkit 320,390$out" "$(cat "$log")"
  eq "real width wrapper with --comparisons names no book directory" 0 \
    "$(grep -c 'xhtml_' "$log" || true)"
  eq "real width wrapper with --comparisons passes when both engines pass" 0 "$status"

  local mode engine
  for mode in full --comparisons; do
    for engine in chromium webkit; do
      if [ "$mode" = full ]; then
        status=0; FAIL_ENGINE=$engine wrapper "$rec" "$s" 1.4 || status=$?
      else
        status=0; FAIL_ENGINE=$engine wrapper --comparisons "$rec" "$s" 1.4 || status=$?
      fi
      eq "real width wrapper ($mode) fails when only $engine fails" 1 "$status"
      eq "real width wrapper ($mode) still runs both engines when $engine fails" \
        "chromium webkit" "$(cut -d' ' -f1 "$log" | paste -sd' ')"
    done
  done

  fails_with "real width wrapper needs a version" bash "$here/check-site-width.sh" "$rec" "$s"
}
real_width_wrapper

# A published version's comparison tree is the release tag's commit.
main_w=$w
# An annotated tag is followed. A missing tag fails. A draft keeps the branch.
tag_world() { # <name>
  local original="$w"
  w="$t/tag-$1"
  mkdir -p "$w/scripts" "$w/bin" "$w/rel/tags" "$w/rel/show" "$w/log"
  cp "$original/scripts/"* "$w/scripts/"
  cp "$original/bin/"* "$w/bin/"
}
html_archive() { # <version>
  local arch="$w/arch/$1"
  mkdir -p "$arch/xhtml_no_chunks" "$arch/xhtml_section_chunks"
  echo released > "$arch/xhtml_no_chunks/index.html"
  echo released > "$arch/xhtml_section_chunks/index.html"
  tar -C "$w/arch" -czf "$w/rel/v$1/cll-$1-html.tar.gz" "$1"
}

tag_world moved
peeled=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
tagobj=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
printf '%s\n' "$peeled" > "$w/rel/tags/v1.3.5.peeled"
printf '%s\n' "$tagobj" > "$w/rel/tags/v1.3.5.object"
mkdir -p "$w/rel/show"
printf 'VERSION="colojban-1.3.5"\n' > "$w/rel/show/${peeled}:.env"
rel v1.3.5 false false cll-1.3.5-html.tar.gz
html_archive 1.3.5
printf 'ccccddddccccddddccccddddccccddddccccdddd\n' > "$w/rel/tags/v1.3.6.peeled"
rel v1.3.6 true false
printf '1.3.5\tedition/1.3.5\thtml\n1.3.6\tedition/1.3.6\thtml\n' > "$w/versions.tsv"
if run_bv; then echo "ok   moved tag builds"; else echo "FAIL moved tag builds"; cat "$w/log/run"; fails=$((fails + 1)); fi
eq "published worktree uses the peeled tag commit" \
  "git worktree add --detach _v_1.3.5 $peeled" "$(grep '_v_1.3.5' "$w/log/git" | grep worktree)"
eq "published worktree does not use the tag object" 0 \
  "$(grep -c "$tagobj" "$w/log/git" || true)"
eq "published worktree does not use the branch" 0 \
  "$(grep '_v_1.3.5' "$w/log/git" | grep -c 'origin/edition/1.3.5' || true)"
eq "draft worktree keeps the branch" \
  "git worktree add --detach _v_1.3.6 origin/edition/1.3.6" "$(grep '_v_1.3.6' "$w/log/git" | grep worktree)"
eq "draft does not fetch its tag" 0 "$(grep -c 'refs/tags/v1.3.6' "$w/log/git" || true)"
eq "later diff uses the published tag commit" \
  "1.3.6 formats=html prev=$peeled label=v1.3.5 diffs_only=" "$(grep '^1.3.6 ' "$w/log/build-site")"
eq "published BUILD-INFO commit is the tag commit" "commit=$peeled" \
  "$(grep '^commit=' "$w/out/1.3.5/BUILD-INFO")"

tag_world missing
rel v1.3.5 false false cll-1.3.5-html.tar.gz
html_archive 1.3.5
: > "$w/rel/tags/v1.3.5.missing"
printf '1.3.5\tedition/1.3.5\thtml\n' > "$w/versions.tsv"
if run_bv; then echo "FAIL a published version with no tag must stop"; fails=$((fails + 1)); else
  eq "a published version with no tag stops the run" 1 "$(grep -c 'published version 1.3.5 has no git tag v1.3.5' "$w/log/run")"; fi
eq "a missing tag writes no release" "" "$(cat "$w/log/gh" 2>/dev/null || true)"
w=$main_w

# --- gen-site-index.sh
s="$t/site"; mkdir -p "$s"/{1.3.5,1.3.6-rc1,1.3.6-rc2,1.3.6,notaversion}
bash "$here/gen-site-index.sh" "$s" >/dev/null
expect_preview "$s/index.html" 'The Contemporary Lojban Language' \
  'Browse editions of The Contemporary Lojban Language, a community reference for current Lojban. Read online or find downloads.'
eq "landing page lists only final releases" \
  '1.3.6</a> <span class="muted">(latest)</span>|1.3.5</a>' \
  "$(grep -o '[0-9][0-9.rc-]*</a>.*'  "$s/index.html" | sed 's|<div>$||' | paste -sd'|')"
expect_preview "$s/latest/index.html" 'The Contemporary Lojban Language, latest release' \
  'Read or download the latest release (1.3.6).'
eq "latest refresh points to the final release" 1 \
  "$(grep -Fxc '<meta http-equiv="refresh" content="0; url=../1.3.6/">' "$s/latest/index.html" || true)"
eq "latest canonical link points to the final release" 1 \
  "$(grep -Fxc '<link rel="canonical" href="../1.3.6/">' "$s/latest/index.html" || true)"
eq "latest fallback link points to the final release" 1 \
  "$(grep -Fc '<a href="../1.3.6/">version 1.3.6</a>' "$s/latest/index.html" || true)"
"$here/safe-rm-tree.sh" --root "$s" "$s/1.3.6"
bash "$here/gen-site-index.sh" "$s" >/dev/null
eq "latest skips prereleases" 'url=../1.3.5/' "$(grep -o 'url=[^"]*' "$s/latest/index.html")"
expect_preview "$s/latest/index.html" 'The Contemporary Lojban Language, latest release' \
  'Read or download the latest release (1.3.5).'
"$here/safe-rm-tree.sh" --root "$s" "$s/1.3.5"
bash "$here/gen-site-index.sh" "$s" >/dev/null
eq "no latest redirect when no final exists" no "$([ -e "$s/latest" ] && echo yes || echo no)"
eq "only prereleases gives an empty final index" 1 "$(grep -c 'No final releases are available' "$s/index.html")"
fails_with "explicit latest rejects RC without a final" bash "$here/gen-site-index.sh" "$s" 1.3.6-rc2

# Empty fields must not shift later columns. The final row can omit LF.
printf '1.4\tedition/1.4\t\n1.5\tedition/1.5' > "$t/empty.tsv"
eq "empty and missing format columns" $'1.4\tedition/1.4\thtml,epub,pdf\n1.5\tedition/1.5\thtml,epub,pdf' "$(site_rows "$t/empty.tsv")"
printf '1.4\t\thtml\n' > "$t/empty-ref.tsv"
fails_with "empty ref does not consume formats" site_rows "$t/empty-ref.tsv"
printf '1.4\tedition/1.4\t\thtml\n' > "$t/extra.tsv"
fails_with "empty third field still rejects fourth column" site_rows "$t/extra.tsv"
eq "default toolchains omit optional engines" "base java prince" "$(site_toolchains "$(site_formats '')" | paste -sd' ')"
eq "one engine selects only its toolchain" weasyprint "$(site_toolchains pdf-weasyprint)"

# Both missing and extra assets on published releases fail before writes.
echo extra > "$w/rel/v1.3.6-rc1/extra.txt"
: > "$w/log/gh"
fails_with "extra published asset fails" run_bv
eq "published mismatch writes nothing, including cache" "" "$(cat "$w/log/gh")"
rm "$w/rel/v1.3.6-rc1/extra.txt"

mkdir -p "$s/1.3.5"
fails_with "explicit latest cannot select RC when final exists" bash "$here/gen-site-index.sh" "$s" 1.3.6-rc2
fails_with "explicit latest must exist" bash "$here/gen-site-index.sh" "$s" 9.9
mkdir -p "$s/1.3.5/xhtml_no_chunks"
echo html > "$s/1.3.5/xhtml_no_chunks/index.html"
echo pdf > "$s/1.3.6-rc1/cll-weasyprint.pdf"
echo pdf > "$s/1.3.5/cll-weasyprint.pdf"
bash "$here/gen-site-index.sh" "$s" >/dev/null
eq "top page links available HTML" 1 "$(grep -c 'href="1.3.5/xhtml_no_chunks/index.html"' "$s/index.html")"
eq "top page links available WeasyPrint" 1 "$(grep -c 'href="1.3.5/cll-weasyprint.pdf"' "$s/index.html")"
eq "top page omits prerelease links" 0 "$(grep -c 'href="1.3.6-rc' "$s/index.html" || true)"
eq "top page omits unavailable Prince" 0 "$(grep -c 'href="[^"]*/cll.pdf"' "$s/index.html" || true)"

# Run the real build-site script with stub renderers. This tests dispatch,
# removal of old output, native installers, fresh Prince markers, and links.
b="$t/bs"; mkdir -p "$b/src/scripts" "$b/src/xml" "$b/bin" "$b/tools"
cp "$here/build-site.sh" "$here/safe-rm-tree.sh" "$here/site-versions.sh" "$b/tools/"
cat > "$b/bin/git" <<'EOF'
#!/bin/bash
exit 0
EOF
cat > "$b/bin/prince" <<'EOF'
#!/bin/bash
exit 0
EOF
cp "$b/bin/prince" "$b/bin/java"
cp "$b/bin/prince" "$b/bin/rsvg-convert"
cp "$b/bin/prince" "$b/bin/fc-match"
cat > "$b/src/cll_build" <<'EOF'
#!/bin/bash
set -euo pipefail
[ "$1 $2" = '-n -T' ]
[ "${CLL_BUILD_VERSION:-}" = "${BS_EXPECT_VERSION:-source-version}" ]
echo "$3" >> "$BS_LOG"
echo "$3 offline=${offline-}" >> "$BS_LOG.offline"
mkdir -p build
case "$3" in
  xhtml_sections) mkdir -p build/xhtml_section_chunks; echo "html $CLL_BUILD_VERSION" > build/xhtml_section_chunks/index.html ;;
  xhtml_nochunks) mkdir -p build/xhtml_no_chunks; echo "html $CLL_BUILD_VERSION" > build/xhtml_no_chunks/index.html ;;
  pdf) [ ! -e build/pdf.done ]; echo "prince $CLL_BUILD_VERSION" > build/cll.pdf; touch build/pdf.done ;;
  epub) echo "epub $CLL_BUILD_VERSION" > build/cll.epub ;;
  pdf_weasyprint) echo "weasy $CLL_BUILD_VERSION" > build/cll-weasyprint.pdf ;;
  pdf_typst) echo "typst $CLL_BUILD_VERSION" > build/cll-typst.pdf ;;
  *) exit 1 ;;
esac
EOF
cat > "$b/src/scripts/install-weasyprint.sh" <<'EOF'
#!/bin/bash
echo install-weasyprint >> "$BS_LOG"
EOF
cat > "$b/src/scripts/install_typst.sh" <<'EOF'
#!/bin/bash
echo install-typst >> "$BS_LOG"
EOF
cat > "$b/src/run_context_container.sh" <<'EOF'
#!/bin/bash
echo context >> "$BS_LOG"
[ "${CLL_BUILD_VERSION:-}" = "${BS_EXPECT_VERSION:-source-version}" ]
echo "context $CLL_BUILD_VERSION" > build/cll-context.pdf
EOF
cat > "$b/src/scripts/build-version.sh" <<'EOF'
#!/bin/bash
echo "${CLL_BUILD_VERSION:-source-version}"
EOF
# The diff helper copies HTML for this orchestration test.
cat > "$b/tools/docbook-diff.py" <<'EOF'
import pathlib, sys
if sys.argv[1] == 'finish':
    out = pathlib.Path(sys.argv[3]); out.mkdir(parents=True)
    (out / 'difference.html').write_text('diff')
    (out / 'difference_prefixed.html').write_text('diff')
EOF
echo stylesheet > "$b/tools/docbook-diff.xsl"
echo html5 > "$b/tools/docbook-diff-html5.xsl"
echo style > "$b/tools/docbook-diff-style.xsl"
echo 'xhtml_nochunks: xsl_file = original' > "$b/src/scripts/Makefile"
chmod +x "$b/bin/"* "$b/src/cll_build" "$b/src/scripts/"*.sh "$b/src/run_context_container.sh"
bs() {
  PATH="$b/bin:$PATH" BS_LOG="$b/log" FORMATS="$1" bash "$b/tools/build-site.sh" "$b/src" "${2:-1.4-rc1}" '' "$b/out" > "$b/run.log" 2>&1
}
cat > "$b/hide-tool.sh" <<'EOF'
command() {
  if [ "${1-}" = -v ] && [ "${2-}" = "$BS_MISSING_TOOL" ]; then return 1; fi
  builtin command "$@"
}
EOF
for tool in java rsvg-convert fc-match; do
  : > "$b/log"
  BASH_ENV="$b/hide-tool.sh" BS_MISSING_TOOL="$tool" fails_with "EPUB needs $tool" bs epub
  eq "missing $tool names the preflight dependency" yes \
    "$(grep -Fq "build-site.sh: epub needs $tool, which is missing" "$b/run.log" && echo yes || echo no)"
  eq "missing $tool stops before the edition build" "" "$(cat "$b/log")"
done
for selection in html epub pdf pdf-weasyprint pdf-typst pdf-context "$SITE_ALL_FORMATS" ''; do
  : > "$b/log"
  if bs "$selection"; then echo "ok   build-site dispatch '$selection'"; else
    echo "FAIL build-site dispatch '$selection'"; cat "$b/run.log"; fails=$((fails + 1))
  fi
  canonical="$(site_formats "$selection")"
  for f in "${SITE_FORMATS[@]}"; do
    if [ "$f" = html ]; then file=xhtml_no_chunks/index.html; else file="$(site_format_file "$f" 1.4-rc1)"; fi
    if site_has_format "$canonical" "$f"; then
      eq "requested $f exists for '$selection'" yes "$([ -s "$b/out/1.4-rc1/$file" ] && echo yes || echo no)"
    else
      eq "unrequested $f absent for '$selection'" no "$([ -e "$b/out/1.4-rc1/$file" ] && echo yes || echo no)"
    fi
  done
  eq "RC label for '$selection'" 1 "$(grep -c 'version 1.4-rc1 (release candidate)' "$b/out/1.4-rc1/index.html")"
done
bs html main
eq "direct build accepts the main label" 1 "$(grep -c 'version main' "$b/out/main/index.html")"
eq "direct build with main writes the official comparison" 'diff' \
  "$(cat "$b/out/main/diff_from_official/difference.html")"
eq "direct build leaves preview generation to assembly" 0 \
  "$(grep -c 'property="og:title"' "$b/out/main/index.html" || true)"
# Comparison builds skip the offline worker; the version's own HTML keeps it.
: > "$b/log"; : > "$b/log.offline"
bs html
eq "an xhtml comparison uses the xhtml driver" yes \
  "$(grep -F -q 'comparison driver for diff_from_official: docbook-diff.xsl' "$b/run.log" && echo yes || echo no)"
eq "an xhtml comparison does not use the xhtml5 driver" no \
  "$(grep -F -q 'docbook-diff-html5.xsl' "$b/run.log" && echo yes || echo no)"
eq "comparison builds pass offline=no" yes "$(grep -qx 'xhtml_nochunks offline=no' "$b/log.offline" && echo yes || echo no)"
eq "the version's section HTML keeps its worker" 0 "$(grep -c '^xhtml_sections offline=no$' "$b/log.offline" || true)"
eq "the version's one-page HTML keeps its worker" yes "$(grep -qx 'xhtml_nochunks offline=' "$b/log.offline" && echo yes || echo no)"
# One override reaches every native target, the container launcher, and
# annotated source copies that lack Git metadata.
CLL_BUILD_VERSION=colojban-1.4-rc1 BS_EXPECT_VERSION=colojban-1.4-rc1 bs "$SITE_ALL_FORMATS"
for file in xhtml_section_chunks/index.html xhtml_no_chunks/index.html cll.pdf cll-weasyprint.pdf cll.epub cll-typst.pdf cll-context.pdf; do
  eq "plain release version reaches $file" 1 "$(grep -c 'colojban-1.4-rc1$' "$b/out/1.4-rc1/$file")"
done
# The start page of the release archive opens the book from disk (issue
# #489). Pack the version as build-versions.sh does, unpack it elsewhere,
# and resolve each local link of <version>/index.html there. A link must
# name a file, because a browser shows a folder from disk as a listing.
# The one link out of the archive is the site's list of all versions, by
# its absolute address.
archive_links() { # <out-dir> <version>
  local x
  x="$(mktemp -d "$t/archive.XXXXXX")"
  tar -C "$1" -czf "$x/archive.tar.gz" "$2"
  mkdir "$x/unpacked"
  tar -xzf "$x/archive.tar.gz" -C "$x/unpacked"
  ruby -rnokogiri - "$x/unpacked" "$2" <<'RUBY'
root, version = ARGV
top = File.join(root, version)
document = Nokogiri::HTML5(File.read(File.join(top, 'index.html')))
document.css('a[href], link[href], img[src], script[src]').each do |node|
  ref = node['href'] || node['src']
  next if ref.start_with?('#')
  if ref.match?(/\A[a-z][a-z0-9+.-]*:/i)
    puts "external #{ref}"
    next
  end
  target = File.expand_path(ref.sub(/[?#].*\z/m, ''), top)
  if target != top && !target.start_with?("#{top}/")
    puts "outside #{ref}"
  elsif File.file?(target)
    puts "file #{ref}"
  else
    puts "missing #{ref}"
  end
end
RUBY
}
links="$(archive_links "$b/out" 1.4-rc1)"
eq "archive start page links name files in the archive" \
  "$(printf '%s\n' 'file xhtml_section_chunks/index.html' 'file xhtml_no_chunks/index.html' \
    'file cll.epub' 'file cll.pdf' 'file cll-weasyprint.pdf' 'file cll-typst.pdf' 'file cll-context.pdf' \
    'file diff_from_official/difference.html' 'file diff_from_official/difference_prefixed.html' \
    "external $SITE_URL")" \
  "$links"
eq "the site address is absolute" yes "$([[ "$SITE_URL" == https://*/ ]] && echo yes || echo no)"
eq "archive start page has no folder or missing links" "" "$(grep -vFx "external $SITE_URL" <<< "$links" | grep -v '^file ' || true)"
# Without an override, the source resolver still controls development builds.
bs pdf
eq "source resolver still controls builds without an override" 'prince source-version' "$(cat "$b/out/1.4-rc1/cll.pdf")"
bs pdf-weasyprint
eq "PDF-only runs no HTML targets or other installers" $'install-weasyprint\npdf_weasyprint' "$(tail -n2 "$b/log")"
eq "PDF-only landing omits HTML links" 0 "$(grep -c 'href="xhtml_' "$b/out/1.4-rc1/index.html" || true)"
eq "PDF-only landing links its PDF" 1 "$(grep -c 'href="cll-weasyprint.pdf"' "$b/out/1.4-rc1/index.html")"

# A future non-PDF format needs one registry entry, with no new dispatch,
# asset-name, or landing-page cases.
python3 - "$b/tools/site-versions.sh" "$b/src/cll_build" <<'EOF'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text().replace('SITE_FORMATS=()', "SITE_FORMAT_REGISTRY+=('text|cll.txt|Download text|text|base')\nSITE_FORMATS=()")
p.write_text(s)
p = Path(sys.argv[2])
s = p.read_text().replace('  *) exit 1 ;;', '  text) echo text > build/cll.txt ;;\n  *) exit 1 ;;')
p.write_text(s)
EOF
: > "$b/log"
bs text
eq "new non-PDF format uses generic dispatch" text "$(cat "$b/log")"
eq "new non-PDF format gets a landing link" 1 "$(grep -c 'href="cll.txt">Download text' "$b/out/1.4-rc1/index.html")"
eq "new non-PDF registry entry also controls cleanup" yes \
  "$(bash -c '. "$1"; site_is_format_file cll.txt && echo yes || echo no' _ "$b/tools/site-versions.sh")"
# A PDF-only version needs no comparison commits.
echo -e '#!/bin/bash\nexit 1' > "$b/bin/git"
: > "$b/log"
bs pdf-weasyprint
eq "PDF-only needs no git comparison commits" $'install-weasyprint\npdf_weasyprint' "$(cat "$b/log")"
fails_with "HTML requires its comparison commit" bs html

# A version whose Makefile names the xhtml5 base selects the other driver.
# Restore the stub git first: the PDF-only case above replaced it with a failure.
echo -e '#!/bin/bash\nexit 0' > "$b/bin/git"
echo 'xhtml_nochunks: xsl_file = $(xsl_base)/xhtml5/docbook.xsl' > "$b/src/scripts/Makefile"
: > "$b/log"
bs html
eq "an xhtml5 comparison uses the xhtml5 driver" yes \
  "$(grep -F -q 'comparison driver for diff_from_official: docbook-diff-html5.xsl' "$b/run.log" && echo yes || echo no)"
eq "an xhtml5 comparison does not use the xhtml driver" no \
  "$(grep -F -q 'comparison driver for diff_from_official: docbook-diff.xsl' "$b/run.log" && echo yes || echo no)"
echo 'xhtml_nochunks: xsl_file = original' > "$b/src/scripts/Makefile"

if [ "$fails" -gt 0 ]; then echo "test-site-versions: $fails failures"; exit 1; fi
echo "test-site-versions: all tests pass"
