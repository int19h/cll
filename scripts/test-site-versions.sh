#!/bin/bash
#
# Tests of the site scripts that need Nokogiri and no GitHub access:
# the formats and versions helpers (site-versions.sh), the version order,
# the previous-final-release choice, the release files of
# build-versions.sh (with stub gh, git and build-site.sh), the pages of
# gen-site-index.sh, and the archive page of gen-version-page.sh.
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

expect_preview() { # <page> <expected-title> <expected-description> [expected-og-image]
  if ruby -rnokogiri - "$1" "$2" "$3" "${4-https://someone.github.io/fork/social.png}" <<'RUBY'
page, title, description, image = ARGV
document = Nokogiri::HTML5(File.read(page))
expected = {
  ['name', 'description'] => description,
  ['property', 'og:title'] => title,
  ['property', 'og:description'] => description,
  ['property', 'og:site_name'] => 'The Contemporary Lojban Language',
  ['property', 'og:type'] => 'website',
  ['name', 'twitter:card'] => 'summary',
  ['name', 'theme-color', '(prefers-color-scheme: light)'] => '#ffffff',
  ['name', 'theme-color', '(prefers-color-scheme: dark)'] => '#2b2a27'
}
expected[['property', 'og:image']] = image unless image.empty?

tags = document.css('meta').flat_map do |meta|
  %w[name property].filter_map do |attribute|
    key = meta[attribute]
    next unless key&.match?(/\A(?:description|og:.*|twitter:.*|theme-color)\z/)

    abort "Preview tag outside the parsed head: #{key}" unless meta.parent == document.at_css('head')
    [[attribute, key, meta['media']].compact, meta['content']]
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

expect_landing_preview() { # <page> <expected-title> <expected-description> [expected-og-image]
  if ruby -rnokogiri - "$1" "$2" "$3" "${4-https://someone.github.io/fork/social.png}" <<'RUBY'
page, title, description, image = ARGV
document = Nokogiri::HTML5(File.read(page))
expected = [
  [['name', 'description', nil], description],
  [['property', 'og:title', nil], title],
  [['property', 'og:description', nil], description],
  [['property', 'og:site_name', nil], 'The Contemporary Lojban Language'],
  [['property', 'og:type', nil], 'website']
]
expected << [['property', 'og:image', nil], image] unless image.empty?
expected += [
  [['name', 'twitter:card', nil], 'summary'],
  [['name', 'theme-color', '(prefers-color-scheme: light)'], '#ffffff'],
  [['name', 'theme-color', '(prefers-color-scheme: dark)'], '#2b2a27']
]

tags = document.css('meta').flat_map do |meta|
  %w[name property].filter_map do |attribute|
    key = meta[attribute]
    next unless key&.match?(/\A(?:description|og:.*|twitter:.*|theme-color)\z/)

    abort "Preview tag outside the parsed head: #{key}" unless meta.parent == document.at_css('head')
    [[attribute, key, meta['media']], meta['content']]
  end
end
abort "Incorrect landing preview tags: #{tags.inspect}" unless tags == expected
abort 'Description must contain 1 to 300 characters' unless description.length.between?(1, 300)
RUBY
  then
    echo "ok   $1 has the expected landing preview tags in its head"
  else
    echo "FAIL $1 landing preview tags"
    fails=$((fails + 1))
  fi
}

version_desc() { # <version> <offer>
  echo "Version $1 of a new edition of The Complete Lojban Language, the reference grammar of Lojban. $2"
}

html_check_files=()
check_html() { # <what> <file...>
  local what="$1"; shift
  if ruby -rnokogiri - "$@" <<'RUBY'
ARGV.each do |path|
  doc = Nokogiri::HTML5(File.read(path), max_errors: 100)
  unless doc.errors.empty?
    abort "#{path}: HTML5 parse errors:\n#{doc.errors.map(&:to_s).join("\n")}"
  end
  doc.css('b, strong, h1, h2, h3, .name, .what a, .v a').each do |bold|
    unless bold.css('i, em, .lojban, .credits').empty?
      abort "#{path}: bold element contains italic child: #{bold.to_html}"
    end
  end
  doc.css('i, em, .lojban, .credits').each do |italic|
    unless italic.css('b, strong').empty?
      abort "#{path}: italic element contains bold child: #{italic.to_html}"
    end
  end
end
RUBY
  then
    echo "ok   $what (HTML5 parse and typography check)"
  else
    echo "FAIL $what (HTML5 parse and typography check)"
    fails=$((fails + 1))
  fi
  local p copy
  for p in "$@"; do
    copy="$t/vnu-check-$(( ${#html_check_files[@]} + 1 )).html"
    cp "$p" "$copy"
    html_check_files+=("$copy")
  done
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
# The two extra ePubs (issue #443) follow epub, and only a row that lists
# them selects their files.
eq "extra ePubs sort after epub" "html,epub,epub-ruby,epub-tables,pdf" \
  "$(site_formats "pdf,epub-tables,epub-ruby,epub,html")"
eq "extra ePub release files" "cll.epub cll-ruby.epub cll-tables.epub" \
  "$(site_release_files "$(site_formats "epub,epub-tables,epub-ruby")" 1.5.0 | paste -sd' ')"
eq "epub alone selects only cll.epub" "cll-1.5.0-html.tar.gz cll.epub cll.pdf" \
  "$(site_release_files "html,epub,pdf" 1.5.0 | paste -sd' ')"
eq "each extra ePub selects only its file" "cll-tables.epub|cll-ruby.epub" \
  "$(site_release_files epub-tables 1.5.0)|$(site_release_files epub-ruby 1.5.0)"
eq "extra ePubs need the java toolchain" "java" "$(site_toolchains "epub-ruby,epub-tables" | paste -sd' ')"
eq "extra ePub files are release format files" "yes yes" \
  "$(site_is_format_file cll-ruby.epub && echo yes || echo no) $(site_is_format_file cll-tables.epub && echo yes || echo no)"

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
# A copy of the pages tooling, where build-site.sh and gen-version-page.sh
# are stubs that record their calls and make the files of a version, and
# gh and git are stubs that work on a directory of fake releases.
w="$t/bv"; mkdir -p "$w/scripts" "$w/bin" "$w/rel" "$w/log"
cp "$here/build-versions.sh" "$here/safe-rm-tree.sh" "$here/site-versions.sh" "$w/scripts/"
cat > "$w/scripts/build-site.sh" <<'EOF'
#!/bin/bash
# Like the real script, it reuses a step whose entry in CLL_SITE_CACHE has
# the same key. log/build-site gets each call, and log/built each step
# that runs. FAIL_STEP stops a step halfway.
set -euo pipefail
. scripts/site-versions.sh
src="$1" ver="$2" out="$4" prev="${5-}" label="${6-}"
formats="$(site_formats "${FORMATS:-}")"
echo "$ver ${BOOK_ONLY:+book}${DIFFS_ONLY:+diffs} formats=$formats prev=$prev label=$label" >> "$LOG/build-site"
echo "$ver=${CLL_BUILD_VERSION:-}" >> "$LOG/build-version"
d="$out/$ver"
needed() { # <entry> <key>
  entry="$CLL_SITE_CACHE/$1"
  if [ -f "$entry/key" ] && [ "$(cat "$entry/key")" = "$2" ]; then return 1; fi
  echo "$ver $1" >> "$LOG/built"
  [ "${FAIL_STEP:-}" != "$ver $1" ] || exit 1
  rm -f "$entry/key"; mkdir -p "$entry"
}
if [ -n "${BOOK_ONLY:-}" ]; then
  scripts/safe-rm-tree.sh --root "$out" "$d"; mkdir -p "$d"
  key="book $formats $CLL_TOOLCHAIN $CLL_BOOK_TOOLCHAIN"
  if needed book "$key"; then
    mkdir -p "$entry/files"
    if site_has_format "$formats" html; then
      mkdir -p "$entry/files/xhtml_no_chunks" "$entry/files/xhtml_section_chunks"
      printf 'built %s\n' "$CLL_BUILD_VERSION" | tee "$entry/files/"xhtml_{no,section}_chunks/index.html >/dev/null
    fi
    for f in $(site_download_files "$formats" "$ver"); do echo "built $ver $CLL_BUILD_VERSION" > "$entry/files/$f"; done
    echo "$key" > "$entry/key"
  fi
  cp -pr "$entry/files/." "$d/"
else
  test -s "$d/xhtml_no_chunks/index.html"
  for comparison in diff_from_uncll diff_from_official ${prev:+diff_from_previous}; do
    # The tree of a version is the same from its branch and from its tag.
    key="$comparison $CLL_TOOLCHAIN"
    if [ "$comparison" = diff_from_previous ]; then key="$key ${prev##*/}"; fi
    if needed "$comparison" "$key"; then echo "built page ${RENDERER:-old}" > "$entry/index.html"; echo "$key" > "$entry/key"; fi
    mkdir -p "$d/$comparison"
    printf '<html><head><title>Comparison</title></head><body>%s</body></html>\n' "$(cat "$entry/index.html")" \
      | tee "$d/$comparison/"difference{,_prefixed}.html >/dev/null
  done
  [ -n "$prev" ] || cp -pr "$d/diff_from_uncll" "$d/diff_from_previous"
fi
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
cat > "$w/scripts/gen-version-page.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
echo "$2 $3 $4 previous=${5-}" >> "$LOG/version-page"
echo "Page of $2" > "$1/index.html"
echo cover > "$1/cover.png"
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
# $REL/open lists assets whose upload stopped halfway.
set -euo pipefail
case "$1 $2" in
  "api --paginate")
    for j in "$REL"/*.json; do
      tag="$(basename "$j" .json)"
      assets="$(cd "$REL/$tag" 2>/dev/null && for a in *; do [ -e "$a" ] && printf '{"name":"%s","state":"%s","size":%s},' "$a" "$(grep -qxF "$a" "$REL/open" 2>/dev/null && echo open || echo uploaded)" "$(stat -c %s "$a")"; done || true)"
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
    echo "$tag $pat" >> "$LOG/downloads"
    if grep -qxF "$pat" "$REL/open" 2>/dev/null; then echo "$pat is not complete" >&2; exit 1; fi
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
chmod +x "$w/bin/"* "$w/scripts/"*.sh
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
echo 'released page' > "$t/arch/1.3.5/index.html"
tar -C "$t/arch" -czf "$w/rel/v1.3.5/cll-1.3.5-html.tar.gz" 1.3.5
rel v1.3.6-rc1 false true cll-weasyprint.pdf
rel v1.3.6-rc2 true true
rel v1.3.6 true false cll-typst.pdf cll-1.0-html.tar.gz notes.txt
printf '1.3.7\tedition/1.3.7\thtml\n1.3.6\tedition/1.3.6\thtml,epub,pdf,pdf-weasyprint\n1.3.6-rc2\tedition/1.3.6-rc2\thtml,pdf-weasyprint\n1.3.6-rc1\tedition/1.3.6-rc1\tpdf-weasyprint\n1.3.5\tedition/1.3.5\n' > "$w/versions.tsv"
prepare_width() {
  ( cd "$w" && PATH="$w/bin:$PATH" REL="$w/rel" LOG="$w/log" GITHUB_REPOSITORY=o/r \
    SITE_RELEASES_JSON="$w/releases.json" bash scripts/build-versions.sh --prepare-width-check "$1" )
}
run_bv() { # [force]
  local log
  for log in build-site built build-version version-page events gh downloads git; do : > "$w/log/$log"; done
  ( cd "$w" && PATH="$w/bin:$PATH" REL="$w/rel" LOG="$w/log" GITHUB_REPOSITORY=o/r BASELINE_COMMIT=b \
      CLL_WIDTH_CHECKER=stub.cjs FORCE_REBUILD="${1:-false}" bash scripts/build-versions.sh versions.tsv origin/baseline "$w/out" ) > "$w/log/run" 2>&1
}
must_run() { # <what> [force]
  if run_bv "${2:-}"; then echo "ok   $1"; else echo "FAIL $1"; cat "$w/log/run"; fails=$((fails + 1)); fi
}
must_stop() { # <what>
  if run_bv; then echo "FAIL $1"; fails=$((fails + 1)); else echo "ok   $1"; fi
}
cache_uploads() { sed -n 's/^upload site-build-cache //p' "$w/log/gh" | paste -sd' '; }
built() { paste -sd'|' "$w/log/built"; }
publish() { jq '.draft = false' "$w/rel/$1.json" > "$w/next.json"; mv "$w/next.json" "$w/rel/$1.json"; }
printf '1.3.6-rc1\tedition/1.3.6-rc1\tpdf-weasyprint\n1.3.7\tedition/1.3.7\tpdf\n' > "$w/no-width.tsv"
eq "published and source-built PDF-only versions skip browser setup" false "$(prepare_width no-width.tsv)"
printf '1.3.5\tedition/1.3.5\thtml\n1.3.7\tedition/1.3.7\tpdf\n' > "$w/published-width.tsv"
eq "published HTML needs browser setup for its comparison pages" true "$(prepare_width published-width.tsv)"
eq "source-built HTML needs browser setup" true "$(prepare_width versions.tsv)"
SITE_RELEASES_JSON="$w/releases.json" must_run "build-versions.sh runs with the prepared snapshot"
checked_versions=$'width 1.3.6-rc2\nwidth 1.3.6\nwidth 1.3.7'
eq "checks source-built HTML versions in full" \
  "$checked_versions" "$(grep '^width ' "$w/log/events" || true)"
eq "checks only the comparison pages of published HTML versions" \
  "width-comparisons 1.3.5" "$(grep '^width-comparisons ' "$w/log/events" || true)"
eq "order, formats and previous final release" \
"1.3.5 diffs formats=html,epub,pdf prev= label=|1.3.6-rc2 book formats=html,pdf-weasyprint prev=commit-of-edition/1.3.5 label=v1.3.5|1.3.6-rc2 diffs formats=html,pdf-weasyprint prev=commit-of-edition/1.3.5 label=v1.3.5|1.3.6 book formats=html,epub,pdf,pdf-weasyprint prev=commit-of-edition/1.3.5 label=v1.3.5|1.3.6 diffs formats=html,epub,pdf,pdf-weasyprint prev=commit-of-edition/1.3.5 label=v1.3.5|1.3.7 book formats=html prev=origin/edition/1.3.6 label=v1.3.6|1.3.7 diffs formats=html prev=origin/edition/1.3.6 label=v1.3.6" \
  "$(paste -sd'|' "$w/log/build-site")"
eq "published 1.3.5 records the same commit as its branch" "commit=commit-of-edition/1.3.5" \
  "$(grep '^commit=' "$w/out/1.3.5/BUILD-INFO")"
eq "published 1.3.5 serves its released PDF" "released cll.pdf" "$(cat "$w/out/1.3.5/cll.pdf")"
eq "published 1.3.5 serves its released HTML" "released" "$(cat "$w/out/1.3.5/xhtml_no_chunks/index.html")"
eq "published PDF-only prerelease has only its PDF" "BUILD-INFO cll-weasyprint.pdf" "$(ls "$w/out/1.3.6-rc1" | paste -sd' ')"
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
eq "edition rows pass their exact versions to every build" \
  '1.3.5=colojban-1.3.5|1.3.6-rc2=colojban-1.3.6-rc2|1.3.6=colojban-1.3.6|1.3.7=colojban-1.3.7' "$(uniq "$w/log/build-version" | paste -sd'|')"
# The page for the archive: each version without a published release, with
# its whole format list and the previous final release.
eq "the archive page gets its version, formats, repository and previous release" \
  "1.3.6-rc2 html,pdf-weasyprint https://github.com/o/r previous=1.3.5|1.3.6 html,epub,pdf,pdf-weasyprint https://github.com/o/r previous=1.3.5|1.3.7 html https://github.com/o/r previous=1.3.6" \
  "$(paste -sd'|' "$w/log/version-page")"
eq "a published version keeps the page of its release for the assembly" 'released page' "$(cat "$w/out/1.3.5/index.html")"
archive_size_is_recorded() { # <what>
  eq "$1" "archive_bytes=$(stat -c %s "$w/rel/v1.3.6/cll-1.3.6-html.tar.gz")" "$(grep '^archive_bytes=' "$w/out/1.3.6/BUILD-INFO")"
}
archive_size_is_recorded "BUILD-INFO has the size of a new draft archive"
eq "BUILD-INFO has the size of a published archive" "archive_bytes=$(stat -c %s "$w/rel/v1.3.5/cll-1.3.5-html.tar.gz")" \
  "$(grep '^archive_bytes=' "$w/out/1.3.5/BUILD-INFO")"

# The cache has one entry for the book files of each version without a
# published release, and one for each comparison.
eq "the cache has an entry for each expensive step" \
  "$(for v in 1.3.5 1.3.6-rc2 1.3.6 1.3.7; do
       [ "$v" = 1.3.5 ] || echo "cache-$v-book.tar.gz"
       echo "cache-$v-diff_from_uncll.tar.gz"; echo "cache-$v-diff_from_official.tar.gz"
       [ "$v" = 1.3.5 ] || echo "cache-$v-diff_from_previous.tar.gz"
     done | sort)" "$(ls "$w/rel/site-build-cache" | sort)"
eq "a cache entry has its key and its output" "diff_from_uncll/index.html diff_from_uncll/key" \
  "$(tar -tzf "$w/rel/site-build-cache/cache-1.3.5-diff_from_uncll.tar.gz" | grep -v '/$' | sort | paste -sd' ')"

# A second run builds nothing. It writes the page and the archive of a
# draft again, and leaves the cache and the published releases alone. A
# mark in one entry shows that the pages come from the cache.
mark="$t/mark"; mkdir -p "$mark"
tar -xzf "$w/rel/site-build-cache/cache-1.3.5-diff_from_official.tar.gz" -C "$mark"
echo 'cached on 2001-02-03' > "$mark/diff_from_official/index.html"
tar -C "$mark" -czf "$w/rel/site-build-cache/cache-1.3.5-diff_from_official.tar.gz" diff_from_official
must_run "second run"
eq "second run builds nothing" "" "$(built)"
eq "second run uploads nothing to the cache" "" "$(cache_uploads)"
eq "second run takes the built page from the cache" 1 "$(grep -c 'cached on 2001-02-03' "$w/out/1.3.5/diff_from_official/difference.html")"
eq "second run takes the published book files from the release" "cll-1.3.5-html.tar.gz cll.epub cll.pdf" \
  "$(sed -n 's/^v1.3.5 //p' "$w/log/downloads" | sort | paste -sd' ')"
eq "second run does not change a published release" "" "$(grep -E ' v1\.3\.(5|6-rc1) ' "$w/log/gh" || true)"
eq "second run attaches all files to the draft again" "cll-1.3.6-html.tar.gz cll.epub cll.pdf cll-weasyprint.pdf" \
  "$(sed -n 's/^upload v1.3.6 //p' "$w/log/gh" | paste -sd' ')"
eq "checks the same source-built HTML on cache hits" \
  "$checked_versions" "$(grep '^width ' "$w/log/events" || true)"
eq "checks the published comparison pages on cache hits" \
  "width-comparisons 1.3.5" "$(grep '^width-comparisons ' "$w/log/events" || true)"
# A new page of the version reaches the archive without a build.
sed -i 's/Page of/A longer new page, with other words, of/' "$w/scripts/gen-version-page.sh"
must_run "run with a new page"
eq "a new page builds nothing and stores nothing" "|" "$(built)|$(cache_uploads)"
eq "a new page reaches the draft archive" "A longer new page, with other words, of 1.3.6" \
  "$(tar -xOzf "$w/rel/v1.3.6/cll-1.3.6-html.tar.gz" 1.3.6/index.html)"
archive_size_is_recorded "BUILD-INFO has the size of the archive of this run, not of the one before it"

warm="$t/warm-cache"
comparison=diff_from_official/difference.html
cp -pr "$w/out" "$warm"
assembled="$t/assembled"
mkdir -p "$assembled"
cp -pr "$w/out/." "$assembled/"
GITHUB_REPOSITORY=o/r bash "$here/gen-site-index.sh" "$assembled" >/dev/null
expect_landing_preview "$assembled/1.3.5/index.html" 'The Contemporary Lojban Language, version 1.3.5' \
  "$(version_desc 1.3.5 'Read it online, or download it as a PDF or an ePub.')" 'https://o.github.io/r/social.png'
expect_landing_preview "$assembled/1.3.6-rc1/index.html" 'The Contemporary Lojban Language, version 1.3.6-rc1' \
  "$(version_desc 1.3.6-rc1 'Download it as a PDF.')" 'https://o.github.io/r/social.png'
# Assembly adds only the link-preview tag to a served comparison page
# (issue #576); the release archive keeps the cached bytes.
eq "assembly adds only the preview tag to the cached comparison" yes \
  "$(python3 -c 'import sys; a=open(sys.argv[1],"rb").read(); w=open(sys.argv[2],"rb").read(); t=b"\n<meta property=\"og:image\" content=\"https://o.github.io/r/social.png\">\n"; print("yes" if a.count(b"og:image")==1 and a.replace(t,b"",1)==w else "no")' "$assembled/1.3.5/$comparison" "$warm/1.3.5/$comparison")"
eq "assembly preserves the unassembled version page" yes \
  "$(cmp -s "$warm/1.3.5/index.html" "$w/out/1.3.5/index.html" && echo yes || echo no)"
served_page="$(sha256sum < "$assembled/1.3.5/index.html")"
GITHUB_REPOSITORY=o/r bash "$here/gen-site-index.sh" "$assembled" >/dev/null
eq "a second assembly writes the same version page" "$served_page" "$(sha256sum < "$assembled/1.3.5/index.html")"
# Edition labels do not depend on publication tags. Reject bad metadata
# even when a cache entry exists, before any release or cache write.
BAD_EDITION_VERSION=colojban-9.9 must_stop "mismatched edition VERSION stops the run"
eq "mismatched edition VERSION names the expected version" 1 "$(grep -c 'expected colojban-1.3.5' "$w/log/run")"
eq "mismatched edition VERSION writes no release or cache" "" "$(cat "$w/log/gh")"
BAD_EDITION_VERSION=colojban-1.3.5+dev must_stop "development VERSION on an edition stops the run"
cp "$w/versions.tsv" "$w/versions.saved"
sed -i 's|edition/1.3.5|edition/9.9|' "$w/versions.tsv"
must_stop "edition ref must match its row version"
eq "mismatched edition ref names the expected ref" 1 "$(grep -c 'expected edition/1.3.5' "$w/log/run")"
mv "$w/versions.saved" "$w/versions.tsv"
# The versions of the tools are in the keys: those of the book files only
# in the key of the book.
cp "$w/scripts/build-versions.sh" "$w/build-versions.saved"
sed -i 's/^book_pins="/&newer-/' "$w/scripts/build-versions.sh"
must_run "run with another book tool"
eq "another version of a book tool builds only book files" "1.3.6-rc2 book|1.3.6 book|1.3.7 book" "$(built)"
sed -i 's/^toolchain_pins="/&newer:1 /' "$w/scripts/build-versions.sh"
must_run "run with another HTML tool"
eq "another version of an HTML tool builds every step" 14 "$(wc -l < "$w/log/built")"
mv "$w/build-versions.saved" "$w/scripts/build-versions.sh"
# A development row receives no release override.
cp "$w/versions.tsv" "$w/versions.saved"
sed -i 's|edition/1.3.7|main|' "$w/versions.tsv"
CLL_BUILD_VERSION=ambient-override must_run "run with a main row"
eq "a main row keeps source version resolution" '1.3.7=' "$(grep '^1.3.7=' "$w/log/build-version" | uniq)"
mv "$w/versions.saved" "$w/versions.tsv"
must_run "run with the edition row again"
# A changed format list builds the book files of that version only.
sed -i 's/^1.3.7\tedition\/1.3.7\thtml$/1.3.7\tedition\/1.3.7\thtml,pdf-typst/' "$w/versions.tsv"
must_run "run with a changed format list"
eq "a changed format list builds only the book files of that version" "1.3.7 book" "$(built)"
# markdown in a row changes nothing in the per-version build and assets
# that this test checks: no rebuild, and no file is expected on the
# published release (issue #569). The page of the version lists it. The
# start-page links are checked by the landing tests below.
cp "$w/versions.tsv" "$w/versions.saved"
sed -i -e 's/^1.3.5\tedition\/1.3.5$/1.3.5\tedition\/1.3.5\thtml,epub,pdf,markdown/' \
  -e 's/^1.3.7\tedition\/1.3.7\thtml,pdf-typst$/1.3.7\tedition\/1.3.7\thtml,pdf-typst,markdown/' "$w/versions.tsv"
eq "the markdown fixture lists markdown twice" 2 "$(grep -c ',markdown$' "$w/versions.tsv")"
must_run "run with markdown in two rows"
eq "markdown in a row rebuilds nothing" "" "$(built)"
eq "a published release with markdown keeps its files" "cll-1.3.5-html.tar.gz cll.epub cll.pdf" "$(ls "$w/rel/v1.3.5" | paste -sd' ')"
eq "the archive page gets markdown in its formats" "1.3.7 html,pdf-typst,markdown https://github.com/o/r previous=1.3.6" "$(grep '^1.3.7 ' "$w/log/version-page")"
mv "$w/versions.saved" "$w/versions.tsv"
# The page links the display repository when the deploy names one.
DISPLAY_REPO_URL=https://git.example.org/Other/Edition must_run "run with a display repository"
eq "the archive page gets the display repository" "https://git.example.org/Other/Edition" "$(cut -d' ' -f3 "$w/log/version-page" | uniq)"

# A stopped job keeps the book files that were complete, and the next run
# continues from them.
cp -r "$w/rel" "$w/rel.saved"
rm "$w/rel/site-build-cache/"cache-1.3.6-{book,diff_from_uncll,diff_from_official,diff_from_previous}.tar.gz
FAIL_STEP="1.3.6 diff_from_official" must_stop "a comparison that fails stops the run"
eq "the book files were stored before the comparison failed" "cache-1.3.6-book.tar.gz" "$(cache_uploads)"
must_run "the run after a stopped one"
eq "the run after a stopped one builds only the comparisons" "1.3.6 diff_from_uncll|1.3.6 diff_from_official|1.3.6 diff_from_previous" "$(built)"

# A damaged entry, and one whose upload stopped halfway, count as missing.
echo damaged > "$w/rel/site-build-cache/cache-1.3.6-diff_from_uncll.tar.gz"
echo cache-1.3.6-book.tar.gz > "$w/rel/open"
must_run "run with a damaged and an incomplete entry"
eq "a damaged and an incomplete entry are built again" "1.3.6 book|1.3.6 diff_from_uncll" "$(built)"
eq "a damaged and an incomplete entry are replaced" "cache-1.3.6-book.tar.gz cache-1.3.6-diff_from_uncll.tar.gz" "$(cache_uploads)"
eq "a damaged entry gets a warning" 1 "$(grep -c '::warning::cache-1.3.6-diff_from_uncll.tar.gz is damaged' "$w/log/run")"
rm "$w/rel/open"
must_run "the run after the repair"
eq "the replaced entries match again" "" "$(built)"

# FORCE_REBUILD empties the cache once, before the first build, and then
# runs as usual. Other assets of the cache release stay. RENDERER stands for
# a change that no key can see, such as a package of the Ubuntu release.
entries_with() { # <text>: count the built pages in the cache that have it
  local f n=0
  for f in "$w/rel/site-build-cache/"cache-*-diff_from_*.tar.gz; do
    if tar -xOzf "$f" --wildcards '*/index.html' | grep -q "$1"; then n=$((n + 1)); fi
  done
  echo "$n"
}
echo note > "$w/rel/site-build-cache/note.txt"
prepare_width versions.tsv >/dev/null
cp "$w/rel/site-build-cache.json" "$w/cache.saved"; publish site-build-cache
SITE_RELEASES_JSON="$w/releases.json" run_bv true && forced=yes || forced=no
eq "a forced run deletes nothing if the cache is not a draft any more" "no|" "$forced|$(cat "$w/log/gh")"
mv "$w/cache.saved" "$w/rel/site-build-cache.json"
RENDERER=new must_run "forced run" true
eq "a forced run deletes every entry after one fresh read, before it stores one" "view 14 upload" \
  "$(awk '$2 == "site-build-cache" { if ($1 == "delete") n++; else if (n == 0) first = $1; else { print first, n, "upload"; exit } }' "$w/log/events")"
eq "a forced run reads nothing from the cache" "" "$(grep '^site-build-cache ' "$w/log/downloads" || true)"
eq "a forced run builds every step" 14 "$(wc -l < "$w/log/built")"
eq "a forced run replaces every built page" "0 11" "$(entries_with old) $(entries_with new)"
eq "a forced run keeps another asset of the cache release" note "$(cat "$w/rel/site-build-cache/note.txt")"
# An ordinary run finishes the work of a forced run that was stopped. No
# old page comes back, and nothing that was stored is built again.
RENDERER=newer FAIL_STEP="1.3.7 diff_from_official" run_bv true && forced=yes || forced=no
eq "a forced run that stops in the last version keeps no old entry" "no 0 8" "$forced $(entries_with 'page new$') $(entries_with newer)"
RENDERER=newer must_run "an ordinary run after a stopped forced run"
eq "an ordinary run builds only what the forced run did not store" \
  "1.3.7 diff_from_uncll|1.3.7 diff_from_official|1.3.7 diff_from_previous" "$(built)"
eq "every built page is new after the ordinary run" "0 11" "$(entries_with 'page new$') $(entries_with newer)"
eq "every finished comparison is new after the ordinary run" 0 "$(grep -L 'page newer' "$w/out/"*/diff_from_*/*.html | wc -l)"

# The publication of a draft builds nothing: its comparisons keep their
# entries, and its book files now come from the release.
publish v1.3.6-rc2
rm "$w/rel/v1.3.6/notes.txt"; publish v1.3.6
must_run "the run after a publication"
eq "a publication builds nothing" "" "$(built)"
eq "a new release is not changed" "" "$(grep ' v1\.3\.' "$w/log/gh" || true)"
eq "a new release supplies the book files" "cll-1.3.6-html.tar.gz cll.epub cll.pdf cll-weasyprint.pdf" \
  "$(sed -n 's/^v1.3.6 //p' "$w/log/downloads" | paste -sd' ')"
"$here/safe-rm-tree.sh" --root "$w" "$w/rel"
mv "$w/rel.saved" "$w/rel"

# A published release that lacks a file of its formats stops the run.
rm "$w/rel/v1.3.6-rc1/cll-weasyprint.pdf"
must_stop "a published release without its file stops the run"
eq "a published release without its file is named" "1" "$(grep -c 'published release v1.3.6-rc1 has a different asset set' "$w/log/run")"
rel v1.3.6-rc1 false false cll-weasyprint.pdf
must_run "run with an unmarked prerelease"
eq "a prerelease release not marked as prerelease gets a warning" "1" "$(grep -c 'release v1.3.6-rc1 is for a prerelease version but is not marked' "$w/log/run")"

# Each release's fresh read and mutations form one uninterrupted group.
for target in v1.3.6-rc2 v1.3.6; do
  eq "fresh view directly precedes upload for $target" "view $target" \
    "$(awk -v target="$target" '$0 == "upload " target {print previous; exit} {previous=$0}' "$w/log/events")"
done

# Isolated race fixtures use the real orchestrator and fake API state.
sub_world() { # <folder>
  local original="$w"
  w="$t/$1"
  mkdir -p "$w/scripts" "$w/bin" "$w/rel" "$w/log"
  cp "$original/scripts/"* "$w/scripts/"
  cp "$original/bin/"* "$w/bin/"
}
main_w=$w
race_case() { # <case> <publication target> <failed-read target> <late-asset target>
  local name="$1" publish="$2" failed_read="$3" late="$4"
  local blocked="${publish:-$failed_read}"
  sub_world "race-$name"
  rel v1.4 true false cll-typst.pdf
  rel site-build-cache true false
  printf '1.4\tedition/1.4\tpdf-weasyprint\n' > "$w/versions.tsv"
  if PUBLISH_DURING_BUILD="$publish" FAIL_VIEW_TAG="$failed_read" ADD_DURING_BUILD="$late" run_bv; then
    eq "$name succeeds" "" "$blocked"
  else
    eq "$name refuses unsafe writes" yes "$([ -n "$blocked" ] && echo yes || echo no)"
  fi
  if [ -n "$blocked" ]; then
    eq "$name leaves $blocked assets unchanged" "" "$(grep -E "^(upload|delete) $blocked( |$)" "$w/log/gh" 2>/dev/null || true)"
    eq "$name reports the refusal" 1 "$(grep -c 'refusing asset changes' "$w/log/run")"
    eq "$name leaves v1.4 as it was" "cll-typst.pdf" "$(ls "$w/rel/v1.4" | paste -sd' ')"
  else
    eq "late known files are removed and manual assets stay" "cll-weasyprint.pdf late-asset.txt" "$(ls "$w/rel/v1.4" | paste -sd' ')"
    eq "late manual asset gets a warning" 1 "$(grep -c "::warning::draft release v1.4 has unlisted asset 'late-asset.txt'" "$w/log/run")"
    eq "late archive from another version is removed" 1 "$(grep -c '^delete v1.4 cll-0.9-rc1-html.tar.gz$' "$w/log/gh")"
    eq "all version writes stay together after one fresh read" \
      $'view site-build-cache\nupload site-build-cache\nview v1.4\nupload v1.4\ndelete v1.4\ndelete v1.4' \
      "$(cat "$w/log/events")"
  fi
  w=$main_w
}
race_case "publish version during build" v1.4 '' ''
race_case "publish cache during build" site-build-cache '' ''
race_case "version read failure" '' v1.4 ''
race_case "cache read failure" '' site-build-cache ''
race_case "fresh asset cleanup" '' '' v1.4

# A cache hit still needs a new decision before uploading to a draft.
w="$t/race-fresh asset cleanup"
PUBLISH_DURING_DOWNLOAD=v1.4 must_stop "publication during cache restore refuses writes"
eq "cached publication race runs no build" "" "$(built)"
eq "cached publication race changes no release" "" "$(cat "$w/log/gh")"
w=$main_w

# The entries of a version are stored before its width check, so a failed
# check does not lose them. The check stops the run before any change to
# the draft. A known stale format makes deletion observable.
sub_world width-order
rel v1.4 true false cll-typst.pdf
printf '1.4\tedition/1.4\thtml,epub\n' > "$w/versions.tsv"
FAIL_WIDTH=1.4 must_stop "a failed width check stops the run after a build"
eq "a build stores its entries before the width check, each after a fresh read" \
  $'create site-build-cache\nview site-build-cache\nupload site-build-cache\nview site-build-cache\nupload site-build-cache\nview site-build-cache\nupload site-build-cache\nwidth 1.4' \
  "$(cat "$w/log/events")"
eq "a failed check after a build does not change the draft" "cll-typst.pdf" "$(ls "$w/rel/v1.4" | paste -sd' ')"
FAIL_WIDTH=1.4 must_stop "a failed width check stops the run after a cache hit"
eq "a failed check after a cache hit changes nothing" "width 1.4|" "$(cat "$w/log/events")|$(cat "$w/log/gh")"
eq "a cache hit is checked without a build" "" "$(built)"
must_run "run with a passing width check"
eq "a passing width check precedes draft upload and removal" \
  $'width 1.4\nview v1.4\nupload v1.4\ndelete v1.4' "$(cat "$w/log/events")"
w=$main_w

# A published version's comparison pages pass the width check too, after a
# build and after a cache hit, and no run changes its release.
sub_world published-width-order
rel v1.5 false false
mkdir -p "$t/published-arch/1.5/xhtml_no_chunks" "$t/published-arch/1.5/xhtml_section_chunks"
echo released > "$t/published-arch/1.5/xhtml_no_chunks/index.html"
echo released > "$t/published-arch/1.5/xhtml_section_chunks/index.html"
tar -C "$t/published-arch" -czf "$w/rel/v1.5/cll-1.5-html.tar.gz" 1.5
printf '1.5\tedition/1.5\thtml\n' > "$w/versions.tsv"
FAIL_WIDTH=1.5 must_stop "a wide published comparison page stops the run after a build"
eq "a published version builds only its comparisons" "1.5 diff_from_uncll|1.5 diff_from_official" "$(built)"
eq "a failed published check names the version" 1 "$(grep -c '::error::\[1.5\] phone-width check failed' "$w/log/run")"
eq "a published version stores its comparisons" "cache-1.5-diff_from_uncll.tar.gz cache-1.5-diff_from_official.tar.gz" "$(cache_uploads)"
FAIL_WIDTH=1.5 must_stop "a wide published comparison page stops the run after a cache hit"
eq "the published cache hit needed no build and changed nothing" "|width-comparisons 1.5|" "$(built)|$(cat "$w/log/events")|$(cat "$w/log/gh")"
eq "the published release keeps its assets" "cll-1.5-html.tar.gz" "$(ls "$w/rel/v1.5" | paste -sd' ')"
w=$main_w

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
# An annotated tag is followed. A missing tag fails. A draft keeps the branch.
html_archive() { # <version>
  local arch="$w/arch/$1"
  mkdir -p "$arch/xhtml_no_chunks" "$arch/xhtml_section_chunks"
  echo released > "$arch/xhtml_no_chunks/index.html"
  echo released > "$arch/xhtml_section_chunks/index.html"
  tar -C "$w/arch" -czf "$w/rel/v$1/cll-$1-html.tar.gz" "$1"
}

sub_world tag-moved
mkdir -p "$w/rel/tags" "$w/rel/show"
peeled=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
tagobj=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
printf '%s\n' "$peeled" > "$w/rel/tags/v1.3.5.peeled"
printf '%s\n' "$tagobj" > "$w/rel/tags/v1.3.5.object"
printf 'VERSION="colojban-1.3.5"\n' > "$w/rel/show/${peeled}:.env"
rel v1.3.5 false false cll-1.3.5-html.tar.gz
html_archive 1.3.5
printf 'ccccddddccccddddccccddddccccddddccccdddd\n' > "$w/rel/tags/v1.3.6.peeled"
rel v1.3.6 true false
printf '1.3.5\tedition/1.3.5\thtml\n1.3.6\tedition/1.3.6\thtml\n' > "$w/versions.tsv"
must_run "moved tag builds"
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
  "1.3.6 diffs formats=html prev=$peeled label=v1.3.5" "$(grep '^1.3.6 diffs ' "$w/log/build-site")"
eq "published BUILD-INFO commit is the tag commit" "commit=$peeled" \
  "$(grep '^commit=' "$w/out/1.3.5/BUILD-INFO")"

w=$main_w; sub_world tag-missing
mkdir -p "$w/rel/tags"
rel v1.3.5 false false cll-1.3.5-html.tar.gz
html_archive 1.3.5
: > "$w/rel/tags/v1.3.5.missing"
printf '1.3.5\tedition/1.3.5\thtml\n' > "$w/versions.tsv"
must_stop "a published version with no tag stops the run"
eq "a missing tag is named" 1 "$(grep -c 'published version 1.3.5 has no git tag v1.3.5' "$w/log/run")"
eq "a missing tag writes no release" "" "$(cat "$w/log/gh" 2>/dev/null || true)"
w=$main_w

# --- gen-site-index.sh
eq "site page generators and templates contain no hardcoded int19h" "" \
  "$(grep -l 'int19h' "$here/gen-site-index.sh" "$here/gen-version-page.sh" "$here/site-pages-lib.sh" "$here/site_pages.py" \
    "$here/../pages/"{index.html,versions.html,site.css,version.css,theme.js,theme-head.js} || true)"

landing_desc='A new edition of The Complete Lojban Language, the reference grammar of Lojban, brought up to date with the language as people speak and write it today. Read it online, or download it as a PDF or an ePub.'
versions_desc='Every release of The Contemporary Lojban Language, with its files and its comparison pages.'

gen_index() {
  env -u GITHUB_SERVER_URL GITHUB_REPOSITORY=someone/fork bash "$here/gen-site-index.sh" "$@"
}

s="$t/site"; mkdir -p "$s"/{1.3.5,1.3.6-rc1,1.3.6-rc2,1.3.6,notaversion}
fails_with "gen-site-index.sh requires GITHUB_REPOSITORY" env -u GITHUB_REPOSITORY bash "$here/gen-site-index.sh" "$s"
GITHUB_SERVER_URL="https://git.example.test/" GITHUB_REPOSITORY=someone/fork bash "$here/gen-site-index.sh" "$s" >/dev/null
eq "custom GITHUB_SERVER_URL reaches both pages without double slash" "yes yes 0" \
  "$(grep -Fq 'href="https://git.example.test/someone/fork/issues"' "$s/index.html" && echo yes || echo no) $(grep -Fq 'href="https://git.example.test/someone/fork/releases"' "$s/versions/index.html" && echo yes || echo no) $(grep -c 'github\.com\|int19h' "$s/index.html" "$s/versions/index.html" | awk -F: '{sum+=$2} END{print sum+0}')"
gen_index "$s" >/dev/null
expect_landing_preview "$s/index.html" 'The Contemporary Lojban Language' "$landing_desc"
expect_landing_preview "$s/versions/index.html" 'Past versions of The Contemporary Lojban Language' "$versions_desc"
check_html "initial stub site pages" "$s/index.html" "$s/versions/index.html" "$s/latest/index.html"
eq "start page shows only the newest final release" "Version 1.3.6" \
  "$(ruby -rnokogiri -e 'puts Nokogiri::HTML5(File.read(ARGV[0])).at_css(".release b")&.text' "$s/index.html")"
eq "past-versions page lists only earlier final releases" "1.3.5" \
  "$(ruby -rnokogiri -e 'puts Nokogiri::HTML5(File.read(ARGV[0])).css("table.versions td.v a").map(&:text).join("|")' "$s/versions/index.html")"
expect_preview "$s/latest/index.html" 'The Contemporary Lojban Language, latest release' \
  'Read or download the latest release (1.3.6).'
eq "latest refresh points to the final release" 1 \
  "$(grep -Fxc '<meta http-equiv="refresh" content="0; url=../1.3.6/">' "$s/latest/index.html" || true)"
eq "latest canonical link points to the final release" 1 \
  "$(grep -Fxc '<link rel="canonical" href="../1.3.6/">' "$s/latest/index.html" || true)"
eq "latest fallback link points to the final release" 1 \
  "$(grep -Fc '<a href="../1.3.6/">version 1.3.6</a>' "$s/latest/index.html" || true)"
"$here/safe-rm-tree.sh" --root "$s" "$s/1.3.6"
gen_index "$s" >/dev/null
eq "latest skips prereleases" 'url=../1.3.5/' "$(grep -o 'url=[^"]*' "$s/latest/index.html")"
expect_preview "$s/latest/index.html" 'The Contemporary Lojban Language, latest release' \
  'Read or download the latest release (1.3.5).'
eq "single final release leaves no rows in past versions" 1 \
  "$(grep -Fc 'There are no earlier releases yet.' "$s/versions/index.html")"
check_html "single-final site pages" "$s/index.html" "$s/versions/index.html" "$s/latest/index.html"
"$here/safe-rm-tree.sh" --root "$s" "$s/1.3.5"
gen_index "$s" >/dev/null
eq "no latest redirect when no final exists" no "$([ -e "$s/latest" ] && echo yes || echo no)"
eq "only prereleases gives an empty final index" 1 "$(grep -c 'No final releases are available' "$s/index.html")"
eq "only prereleases gives an empty past-versions page" 1 "$(grep -c 'No final releases are available' "$s/versions/index.html")"
eq "unlinked cover keeps descriptive alt text without link wrapper" "div yes" \
  "$(ruby -rnokogiri -e 'd=Nokogiri::HTML5(File.read(ARGV[0])); c=d.at_css(".cover"); puts "#{c&.name} #{c&.at_css("img")&.[]("alt")&.start_with?("The cover of the book:") ? "yes" : "no"}"' "$s/index.html")"
check_html "prerelease-only site pages" "$s/index.html" "$s/versions/index.html"
fails_with "explicit latest rejects RC without a final" gen_index "$s" 1.3.6-rc2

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
fails_with "explicit latest cannot select RC when final exists" gen_index "$s" 1.3.6-rc2
fails_with "explicit latest must exist" gen_index "$s" 9.9

# A newest final release that is still a draft is not offered: the start
# page, the page of past versions and /latest/ use the previous published
# final release, while the draft keeps its own version path. After the
# release is published, all three move to it.
d="$t/draft-site"; mkdir -p "$d"/{1.3.5,1.3.6,1.3.7}
printf '<!doctype html><html><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
  > "$d/1.3.7/index.html"
printf '%s\n' '[{"tag_name":"v1.3.7","draft":true},{"tag_name":"v1.3.6","draft":false},{"tag_name":"v1.3.5","draft":false},{"tag_name":"site-build-cache","draft":true}]' \
  > "$t/releases-draft.json"
SITE_RELEASES_JSON="$t/releases-draft.json" gen_index "$d" >/dev/null
eq "draft newest: start page shows previous published final" "Version 1.3.6" \
  "$(ruby -rnokogiri -e 'puts Nokogiri::HTML5(File.read(ARGV[0])).at_css(".release b")&.text' "$d/index.html")"
eq "draft newest: past versions omit the draft" "1.3.5" \
  "$(ruby -rnokogiri -e 'puts Nokogiri::HTML5(File.read(ARGV[0])).css("table.versions td.v a").map(&:text).join("|")' "$d/versions/index.html")"
eq "draft newest: latest points at previous published final" 'url=../1.3.6/' \
  "$(grep -o 'url=[^"]*' "$d/latest/index.html")"
eq "draft newest: draft keeps its own version path" yes \
  "$([ -f "$d/1.3.7/index.html" ] && echo yes || echo no)"
# An explicit draft latest is rejected with its message, before any page
# changes: the redirect still points at the previous published release.
explicit_log="$t/explicit-draft.log"
if SITE_RELEASES_JSON="$t/releases-draft.json" gen_index "$d" 1.3.7 >"$explicit_log" 2>&1; then
  explicit_result=accepted
else
  explicit_result=rejected
fi
eq "explicit latest cannot be a draft" "rejected latest is not a published final release: 1.3.7 url=../1.3.6/" \
  "$explicit_result $(grep -F 'latest is not a published final release: 1.3.7' "$explicit_log" || echo missing) $(grep -o 'url=[^"]*' "$d/latest/index.html")"
SITE_RELEASES_JSON="$t/releases-draft.json" gen_index "$d" 1.3.6 >/dev/null
eq "explicit latest accepts the published version" 'url=../1.3.6/' \
  "$(grep -o 'url=[^"]*' "$d/latest/index.html")"

# Edition prefix: colojban- before 1.5.0, cabjbo- from 1.5.0 on, and a
# release candidate follows its base version. A wrong pairing fails and
# names the expected string.
eq "edition prefix by version" "colojban colojban cabjbo cabjbo cabjbo" \
  "$(site_edition_prefix 1.3.7) $(site_edition_prefix 1.4.9-rc1) $(site_edition_prefix 1.5.0) $(site_edition_prefix 1.5.0-rc1) $(site_edition_prefix 1.6.0)"
pfx="$t/prefix-repo"
git init -q -b main "$pfx"
prefix_case() { # <version> <value> <ok|fail>
  git -C "$pfx" checkout -q --orphan "edition/$1" 2>/dev/null || git -C "$pfx" checkout -q "edition/$1"
  git -C "$pfx" rm -q -r --cached --ignore-unmatch . >/dev/null 2>&1 || true
  printf 'VERSION="%s"\n' "$2" > "$pfx/.env"
  git -C "$pfx" add .env
  GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid \
  GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid \
    git -C "$pfx" commit -q -m "VERSION $2"
  if [ "$3" = ok ]; then
    ( cd "$pfx" && site_edition_version "$1" "edition/$1" HEAD )
  else
    ( cd "$pfx" && site_edition_version "$1" "edition/$1" HEAD ) >"$t/prefix.out" 2>&1
  fi
}
eq "1.3.7 passes with the old prefix" "colojban-1.3.7" "$(prefix_case 1.3.7 colojban-1.3.7 ok)"
eq "1.5.0 passes with the new prefix" "cabjbo-1.5.0" "$(prefix_case 1.5.0 cabjbo-1.5.0 ok)"
eq "1.5.0-rc1 passes with the new prefix" "cabjbo-1.5.0-rc1" "$(prefix_case 1.5.0-rc1 cabjbo-1.5.0-rc1 ok)"
if prefix_case 1.5.0 colojban-1.5.0 fail; then
  echo "FAIL old prefix on 1.5.0 must fail"; fails=$((fails + 1))
else
  eq "old prefix on 1.5.0 names the expected version" 1 \
    "$(grep -c 'expected cabjbo-1.5.0' "$t/prefix.out")"
fi
if prefix_case 1.3.7 cabjbo-1.3.7 fail; then
  echo "FAIL new prefix on 1.3.7 must fail"; fails=$((fails + 1))
else
  eq "new prefix on 1.3.7 names the expected version" 1 \
    "$(grep -c 'expected colojban-1.3.7' "$t/prefix.out")"
fi
jq '.[0].draft = false' "$t/releases-draft.json" > "$t/releases-published.json"
SITE_RELEASES_JSON="$t/releases-published.json" gen_index "$d" >/dev/null
eq "published newest: start page shows it" "Version 1.3.7" \
  "$(ruby -rnokogiri -e 'puts Nokogiri::HTML5(File.read(ARGV[0])).at_css(".release b")&.text' "$d/index.html")"
eq "published newest: past versions list the older finals" "1.3.6|1.3.5" \
  "$(ruby -rnokogiri -e 'puts Nokogiri::HTML5(File.read(ARGV[0])).css("table.versions td.v a").map(&:text).join("|")' "$d/versions/index.html")"
eq "published newest: latest points at it" 'url=../1.3.7/' \
  "$(grep -o 'url=[^"]*' "$d/latest/index.html")"
jq '.[1].draft = true | .[2].draft = true' "$t/releases-draft.json" > "$t/releases-none.json"
SITE_RELEASES_JSON="$t/releases-none.json" gen_index "$d" >/dev/null
eq "no published final: no latest redirect" no "$([ -e "$d/latest" ] && echo yes || echo no)"
eq "no published final: start page offers none" 1 \
  "$(grep -c 'No final releases are available' "$d/index.html")"

# --- Full fixture tests for gen-site-index.sh:
# 1. Partial-format newest release (1.3.7: html,epub,pdf,pdf-weasyprint;
#    no Markdown and no extra ePubs, because its row lists neither).
# 2. All-formats newest release (1.5.0: html,epub,epub-ruby,epub-tables,
#    pdf,pdf-weasyprint,markdown) with prereleases (1.5.0-rc1) excluded
#    and past versions (1.3.7, 1.3.6, 1.3.5) in versions/index.html.
fx="$t/landing-fx"
bash "$here/../tests/site-index-fixtures.sh" "$fx"
partial="$fx/partial/site"
full="$fx/full/site"

check_html "partial-formats fixture pages" \
  "$partial/index.html" "$partial/versions/index.html" "$partial/latest/index.html" \
  "$partial/1.3.7/index.html" "$partial/1.3.6-rc1/index.html" "$partial/1.3.5/index.html"
check_html "all-formats fixture pages" \
  "$full/index.html" "$full/versions/index.html" "$full/latest/index.html" \
  "$full/1.5.0/index.html" "$full/1.5.0-rc1/index.html" "$full/1.3.7/index.html" "$full/1.3.2/index.html"

# Cover PNG dimensions (800 x 1250) and shared theme assets.
eq "cover.png is 800x1250 PNG" "800x1250" \
  "$(python3 -c 'import struct,sys; d=open(sys.argv[1],"rb").read(24); assert d[:8]==b"\x89PNG\r\n\x1a\n"; w,h=struct.unpack(">II",d[16:24]); print(f"{w}x{h}")' "$full/cover.png")"
eq "site.css reuses the newest version book fonts without copying fonts/" "yes no" \
  "$(grep -Fq '1.5.0/xhtml_section_chunks/assets/fonts/linux-libertine/LinLibertine_R.otf' "$full/site.css" && echo yes || echo no) $([ -e "$full/fonts" ] && echo yes || echo no)"
eq "theme.js uses the book cll-theme key" 1 "$(grep -Fc "'cll-theme'" "$full/theme.js")"
# The online-book and ePub features arrived in 1.5.0. Check every promise
# on the start page for each version: the read tile, the online-book
# paragraph (theme selector, glossary card, offline copy) and the ePub
# file note and format paragraph (pop-ups, wrapping examples).
eq "1.3.7 start page promises no 1.5.0 features" "0 0 0 0 0 0" \
  "$(grep -Fc 'night mode and word pop-ups' "$partial/index.html" || true) $(grep -Fc 'sets the theme' "$partial/index.html" || true) $(grep -Fc 'shows a card with its glossary definition' "$partial/index.html" || true) $(grep -Fc 'opens with no network' "$partial/index.html" || true) $(grep -Fc 'opens its glossary definition, in a pop-up' "$partial/index.html" || true) $(grep -Fc 'A long example wraps onto more lines' "$partial/index.html" || true)"
eq "1.3.7 start page describes its own features" "1 1 1" \
  "$(grep -Fc 'The book as web pages.' "$partial/index.html" || true) $(grep -Fc 'ordinary link to its glossary definition' "$partial/index.html" || true) $(grep -Fc 'tables that do not wrap' "$partial/index.html" || true)"
eq "1.5.0 start page promises its features" "1 1 1 1 1 1" \
  "$(grep -Fc 'night mode and word pop-ups' "$full/index.html" || true) $(grep -Fc 'sets the theme' "$full/index.html" || true) $(grep -Fc 'shows a card with its glossary definition' "$full/index.html" || true) $(grep -Fc 'with data saver off' "$full/index.html" || true) $(grep -Fc 'opens its glossary definition, in a pop-up' "$full/index.html" || true) $(grep -Fc 'A long example wraps onto more lines' "$full/index.html" || true)"
eq "1.5.0 start page has no 1.3.7 ePub description" "0 0" \
  "$(grep -Fc 'ordinary link to its glossary definition' "$full/index.html" || true) $(grep -Fc 'tables that do not wrap' "$full/index.html" || true)"

# Partial-formats fixture checks (1.3.7 newest, no markdown, no extra ePubs, fork repo someone/fork).
ruby -rnokogiri - "$partial" <<'RUBY'
site = ARGV[0]
idx_raw = File.read("#{site}/index.html")
ver_raw = File.read("#{site}/versions/index.html")
raise "int19h leaked into partial fixture pages" if idx_raw.include?('int19h') || ver_raw.include?('int19h')
idx = Nokogiri::HTML5(idx_raw)
ver = Nokogiri::HTML5(ver_raw)

[idx, ver].each do |doc|
  ext = doc.css('a[href^="http"]').map { |a| a['href'] }
  raise "expected external links on partial page" if ext.empty?
  bad = ext.reject { |h| h.start_with?('https://github.com/someone/fork') }
  raise "unexpected external links on partial page: #{bad.inspect}" unless bad.empty?
end

raise "wrong version heading" unless idx.at_css('.release b')&.text == 'Version 1.3.7'
read_tiles = idx.css('#read + .tiles a.tile')
raise "expected 1 read tile, got #{read_tiles.length}" unless read_tiles.length == 1
raise "single read row should have class 'tiles one'" unless idx.at_css('#read + .tiles')['class'] == 'tiles one'
raise "unexpected markdown link" unless idx.css('a[href*="markdown"]').empty?

dl_tiles = idx.css('#download + .tiles a.tile')
raise "expected 2 download tiles, got #{dl_tiles.length}" unless dl_tiles.length == 2
raise "two-button download row should have class 'tiles two'" unless idx.at_css('#download + .tiles')['class'] == 'tiles two'
raise "expected PDF and ePub download tiles" unless dl_tiles.map { |a| a['href'] } == ['1.3.7/cll.pdf', '1.3.7/cll.epub']
raise "unexpected extra epub link" unless idx.css('a[href*="cll-ruby.epub"], a[href*="cll-tables.epub"]').empty?

epub_lead = idx.css('section.format').find { |s| s.at_css('h3')&.text&.include?('ePub') }.at_css('.body > p').text
raise "single-epub lead must not say 'The files differ'" if epub_lead.include?('The files differ')

headings = idx.css('section.format h3').map { |h| h.text.gsub(/\s+/, ' ').strip }
raise "unexpected format sections: #{headings.inspect}" unless headings == ['In the browser Online book', 'E-book ePub', 'Print PDF']

rows = ver.css('table.versions tbody tr')
listed = rows.map { |r| r.at_css('td.v a').text }
raise "unexpected past versions in partial fixture: #{listed.inspect}" unless listed == ['1.3.6', '1.3.5']
raise "prerelease leaked into start or versions page" if File.read("#{site}/index.html").include?('1.3.6-rc1') || File.read("#{site}/versions/index.html").include?('1.3.6-rc1')

# 1.3.5 has an unlisted cll-weasyprint.pdf file on disk and a mirrored
# diff_from_previous on disk, neither of which may appear in its row.
oldest_row = rows.last
oldest_hrefs = oldest_row.css('a').map { |a| a['href'] }
raise "unlisted WeasyPrint leaked into 1.3.5 row" if oldest_hrefs.any? { |h| h.include?('weasyprint') }
raise "oldest version must not show diff_from_previous" if oldest_hrefs.any? { |h| h.include?('diff_from_previous') }
RUBY
echo "ok   partial-formats fixture omits absent and unlisted formats"

# All-formats fixture checks (1.5.0 newest with markdown, epub-ruby, epub-tables, fork repo someone/fork).
ruby -rnokogiri - "$full" <<'RUBY'
site = ARGV[0]
idx_raw = File.read("#{site}/index.html")
ver_raw = File.read("#{site}/versions/index.html")
raise "int19h leaked into full fixture pages" if idx_raw.include?('int19h') || ver_raw.include?('int19h')
idx = Nokogiri::HTML5(idx_raw)
ver = Nokogiri::HTML5(ver_raw)

[idx, ver].each do |doc|
  ext = doc.css('a[href^="http"]').map { |a| a['href'] }
  raise "expected external links on full page" if ext.empty?
  bad = ext.reject { |h| h.start_with?('https://github.com/someone/fork') }
  raise "unexpected external links on full page: #{bad.inspect}" unless bad.empty?
end

raise "wrong version heading" unless idx.at_css('.release b')&.text == 'Version 1.5.0'
cover_link = idx.at_css('a.cover')
raise "linked cover needs short aria-label" unless cover_link&.[]('aria-label') == 'Read version 1.5.0 online'
raise "linked cover img must keep cover description" unless cover_link.at_css('img')&.[]('alt')&.start_with?('The cover of the book:')
raise "wrong credits" unless idx.at_css('.credits')&.text == 'by John Woldemar Cowan, revised by the Lojban community'
raise "wrong notice" unless idx.at_css('.notice')&.text == '(not a Logical Language Group publication)'
raise "wrong release notes link" unless idx.at_css('.release a')&.[]('href') == 'https://github.com/someone/fork/releases/tag/v1.5.0'
raise "wrong top-bar repo link" unless idx.at_css('nav.bar a[title="Source on GitHub"]')&.[]('href') == 'https://github.com/someone/fork'
raise "wrong footer links" unless idx.css('footer.foot nav a').map { |a| a['href'] } == [
  'versions/',
  'https://github.com/someone/fork',
  'https://github.com/someone/fork/issues'
]
raise "wrong versions top-bar repo link" unless ver.at_css('nav.bar a[title="Source on GitHub"]')&.[]('href') == 'https://github.com/someone/fork'
raise "wrong versions footer links" unless ver.css('footer.foot nav a').map { |a| a['href'] } == [
  '../',
  'https://github.com/someone/fork/releases',
  'https://github.com/someone/fork',
  'https://github.com/someone/fork/issues'
]

read_tiles = idx.css('#read + .tiles a.tile')
raise "expected 2 read tiles" unless read_tiles.map { |a| a['href'] } == [
  '1.5.0/xhtml_section_chunks/index.html',
  'https://github.com/someone/fork/tree/markdown/v1.5.0'
]
raise "two-button read row must keep 4+2 'tiles' class" unless idx.at_css('#read + .tiles')['class'] == 'tiles'
raise "first read tile must have class 'tile first'" unless read_tiles.first['class'] == 'tile first'

dl_tiles = idx.css('#download + .tiles a.tile')
raise "expected 3 download tiles" unless dl_tiles.map { |a| [a['href'], a.at_css('.size')&.text] } == [
  ['1.5.0/cll.pdf', "6.3\u00a0MB"],
  ['1.5.0/cll.epub', "6.2\u00a0MB"],
  ['1.5.0/cll-ruby.epub', "6.2\u00a0MB"]
]
raise "three-button download row must have class 'tiles'" unless idx.at_css('#download + .tiles')['class'] == 'tiles'
# The page describes each ePub by its form, not by one reader (issue #443).
raise "ruby tile must describe its form" unless dl_tiles[2].at_css('.for')&.text == 'glosses over words in most examples, preferred on Kindle and in KOReader'
epub_notes = idx.css('section.format ul.files li').select { |li| li.at_css('code')&.text&.end_with?('.epub') }.map { |li| li.at_css('.note').text }
raise "expected three ePub notes, got #{epub_notes.length}" unless epub_notes.length == 3
raise "ruby note must describe its form" unless epub_notes[1].start_with?('In most examples, each gloss stands over its word') && epub_notes[1].include?('Some examples keep one table for each printed line.')
raise "tables note must describe its form" unless epub_notes[2].start_with?('Each printed line of an example is a plain table')
raise "tables note must compare with the other two files" unless epub_notes[2].end_with?('Try it if the other two files do not show the examples well in your app.')
raise "an ePub note names a file for one reader: #{epub_notes.inspect}" if epub_notes.any? { |n| n.start_with?('For Kindle') }

headings = idx.css('section.format h3').map { |h| h.text.gsub(/\s+/, ' ').strip }
raise "unexpected format sections: #{headings.inspect}" unless headings == [
  'In the browser Online book', 'E-book ePub', 'Print PDF', 'On GitHub Markdown'
]
file_hrefs = idx.css('section.format ul.files a').map { |a| a['href'] }
expected_hrefs = [
  '1.5.0/xhtml_section_chunks/index.html',
  '1.5.0/xhtml_no_chunks/index.html',
  'https://github.com/someone/fork/releases/download/v1.5.0/cll-1.5.0-html.tar.gz',
  '1.5.0/cll.epub',
  '1.5.0/cll-ruby.epub',
  '1.5.0/cll-tables.epub',
  '1.5.0/cll.pdf',
  '1.5.0/cll-weasyprint.pdf',
  'https://github.com/someone/fork/tree/markdown/v1.5.0',
  'https://github.com/someone/fork/archive/refs/tags/markdown/v1.5.0.zip'
]
raise "unexpected detail links: #{file_hrefs.inspect}" unless file_hrefs == expected_hrefs

arch_li = idx.css('section.format ul.files li').find { |li| li.text.include?('cll-1.5.0-html.tar.gz') }
raise "expected 170 MB archive size, got #{arch_li.at_css('.size')&.text.inspect}" unless arch_li.at_css('.size')&.text == "170\u00a0MB"

changes = idx.css('#changes ~ ul.plain li').map { |li| li.text.gsub(/\s+/, ' ').strip }
raise "unexpected changes list: #{changes.inspect}" unless changes == [
  'Compared with version 1.3.7, the previous release (with text markers)',
  'Compared with CLL 1.1, the official book (with text markers)',
  'Compared with unCLL 1.2.16, an earlier community version (with text markers)',
  'Release notes for version 1.5.0 on GitHub'
]

# Past versions page: lists 1.3.7..1.3.2 with tag dates, excludes 1.5.0 and 1.5.0-rc1.
rows = ver.css('table.versions tbody tr')
listed = rows.map { |r| [r.at_css('td.v a').text, r.at_css('td.v .date')&.text] }
expected_rows = [
  ['1.3.7', 'November 8, 2026'],
  ['1.3.6', 'October 30, 2026'],
  ['1.3.5', 'September 26, 2026'],
  ['1.3.4', 'August 31, 2026'],
  ['1.3.3', 'August 30, 2026'],
  ['1.3.2', 'July 17, 2026']
]
raise "unexpected past version rows: #{listed.inspect}" unless listed == expected_rows
raise "newest link missing on versions page" unless ver.at_css('.band .about a')&.text == '1.5.0'
raise "prerelease 1.5.0-rc1 leaked" if File.read("#{site}/index.html").include?('1.5.0-rc1') || File.read("#{site}/versions/index.html").include?('1.5.0-rc1')
raise "oldest 1.3.2 row must omit diff_from_previous" if rows.last.css('a').any? { |a| a['href'].include?('diff_from_previous') }
RUBY
echo "ok   all-formats fixture renders every button, detail file, size, comparison and past version"

# Two variants of the all-formats fixture (issue #443): 1.5.0 with
# epub-tables as its only ePub, and a newer 1.5.1 that moves 1.5.0, with
# all three ePubs, onto the page of past versions.
for variant in tables past; do
  vx="$fx/$variant"
  mkdir -p "$vx"
  cp -a "$full" "$vx/site"
  case "$variant" in
    tables) sed '1s/^\(1\.5\.0\t[^\t]*\t\).*/\1html,epub-tables,pdf/' "$fx/full/versions.tsv" > "$vx/versions.tsv" ;;
    past) cp -a "$vx/site/1.5.0" "$vx/site/1.5.1"
          { printf '1.5.1\tedition/1.5.1\thtml,epub,pdf\n'; cat "$fx/full/versions.tsv"; } > "$vx/versions.tsv" ;;
  esac
  env -u GITHUB_SERVER_URL GITHUB_REPOSITORY=someone/fork SITE_VERSIONS_TSV="$vx/versions.tsv" \
    SITE_GIT_DIR="$fx/tags.git" bash "$fx/full/repo/scripts/gen-site-index.sh" "$vx/site" >/dev/null
done
ruby -rnokogiri - "$fx/tables/site" "$fx/past/site" <<'RUBY'
tables, past = ARGV
idx = Nokogiri::HTML5(File.read("#{tables}/index.html"))
notes = idx.css('section.format ul.files li').select { |li| li.at_css('code')&.text&.end_with?('.epub') }.map { |li| li.at_css('.note').text }
raise "expected only the tables ePub, got #{notes.length} notes" unless notes.length == 1
raise "a lone tables ePub must not compare with other files: #{notes[0]}" if notes[0].include?('Try it')
raise "the lone tables note lost its form" unless notes[0].start_with?('Each printed line of an example is a plain table')
ver = Nokogiri::HTML5(File.read("#{past}/versions/index.html"))
row = ver.css('table.versions tbody tr').find { |r| r.at_css('td.v a')&.text == '1.5.0' }
raise "1.5.0 is not on the page of past versions" unless row
links = row.css('a').map { |a| [a.text, a['href']] }
raise "past 1.5.0 lacks the ruby ePub link: #{links.inspect}" unless links.include?(['ePub with glosses over words', '../1.5.0/cll-ruby.epub'])
raise "past 1.5.0 lacks the tables ePub link: #{links.inspect}" unless links.include?(['ePub with plain tables', '../1.5.0/cll-tables.epub'])
RUBY
echo "ok   a lone tables ePub has no comparison, and past versions link the extra ePubs"
expect_preview "$full/latest/index.html" 'The Contemporary Lojban Language, latest release' \
  'Read or download the latest release (1.5.0).'

# --- The page of one version (issue #611)
# A site with every row of pages/versions.tsv, so that each format list in
# use is checked, and four drafts: one with no online book, one with ePub
# files alone, a prerelease, and one with the online book alone. The
# oldest folders hold an old page, as from an archive, and the others none.
vp="$t/version-pages"
mkdir -p "$vp/site"
{ printf '9.0.3\tedition/9.0.3\thtml\n9.0.2-rc1\tedition/9.0.2-rc1\thtml,pdf\n'
  printf '9.0.1\tedition/9.0.1\tepub-ruby,epub-tables\n9.0.0\tedition/9.0.0\tpdf-weasyprint\n'
  grep -v '^#' "$here/../pages/versions.tsv"; } > "$vp/versions.tsv"
make_version() { # <folder> <version> <formats>
  local form comparison f
  mkdir -p "$1"
  if site_has_format "$3" html; then
    for form in xhtml_section_chunks xhtml_no_chunks; do
      mkdir -p "$1/$form/assets/fonts/linux-libertine"
      cp "$here/../assets/fonts/linux-libertine/"LinLibertine_{R,RI,RB}.otf "$1/$form/assets/fonts/linux-libertine/"
      printf '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
        | tee "$1/$form/index.html" > "$1/$form/section-copyright.html"
    done
    for comparison in diff_from_official diff_from_uncll diff_from_previous; do
      mkdir -p "$1/$comparison"
      printf '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
        | tee "$1/$comparison/difference.html" > "$1/$comparison/difference_prefixed.html"
    done
  fi
  for f in $(site_download_files "$(site_pages_formats "$3")" "$2"); do truncate -s 2500000 "$1/$f"; done
}
while IFS=$'\t' read -r v _ f; do
  make_version "$vp/site/$v" "$v" "$f"
  case "$v" in 1.3.*) echo '<html><head></head><body>OLD PAGE</body></html>' > "$vp/site/$v/index.html" ;; esac
done < <(site_rows "$vp/versions.tsv")
printf 'archive_bytes=170000000\n' > "$vp/site/1.5.0/BUILD-INFO"
ruby -rjson -e 'puts JSON.generate(ARGF.map { |l| v = l.split("\t").first; { tag_name: "v#{v}", draft: v.start_with?("9.") } })' \
  "$vp/versions.tsv" > "$vp/releases.json"
vp_index() { # <site>: generate with the fixture's rows, releases and tags
  SITE_VERSIONS_TSV="$vp/versions.tsv" SITE_RELEASES_JSON="$vp/releases.json" SITE_GIT_DIR="$fx/tags.git" gen_index "$1" >/dev/null
}
vp_index "$vp/site"
check_html "the page of every version" "$vp/site/"*/index.html

# The links under "What changed", label and address together and in order:
# each comparison, its page with text markers, and the release notes. The
# oldest version has no previous version. Run with ruby -r.
cat > "$vp/changes.rb" <<'RUBY'
def expected_changes(repo, version, html, previous)
  comparisons = []
  if html
    comparisons << ["Compared with version #{previous}", 'diff_from_previous'] if previous
    comparisons << ['Compared with CLL 1.1', 'diff_from_official'] << ['Compared with unCLL 1.2.16', 'diff_from_uncll']
  end
  comparisons.flat_map do |label, folder|
    [[label, "#{folder}/difference.html"], ['with text markers', "#{folder}/difference_prefixed.html"]]
  end << ["Release notes for version #{version}", "#{repo}/releases/tag/v#{version}"]
end

def shown_changes(document)
  document.css('.plain a').map { |a| [a.text, a['href']] }
end
RUBY

# Every local link, picture and font of every page has its target. A link
# to a folder needs an index.html there.
check_local_links() { # <what> <root> <page...>
  local what="$1" result; shift
  if result="$(ruby -rnokogiri - "$@" <<'RUBY'
root, *pages = ARGV
bad = pages.flat_map do |page|
  raw = File.read(page)
  doc = Nokogiri::HTML5(raw)
  refs = doc.css('[href], [src]').map { |node| node['href'] || node['src'] }
  refs += raw.scan(/url\(["']?([^"')]+)/).flatten
  refs.reject { |ref| ref.match?(/\A(?:[a-z][a-z0-9+.-]*:|#)/i) }.filter_map do |ref|
    target = File.expand_path(ref.sub(/[?#].*\z/m, ''), File.dirname(page))
    target = File.join(target, 'index.html') if ref.end_with?('/')
    next if target.start_with?("#{File.expand_path(root)}/") && File.file?(target)
    "#{page}: #{ref}"
  end
end
puts bad
exit bad.empty?
RUBY
  )"; then echo "ok   $what"; else
    echo "FAIL $what"; echo "$result"; fails=$((fails + 1)); fi
}
check_local_links "every local link of the site pages has its target" "$vp/site" \
  "$vp/site/index.html" "$vp/site/versions/index.html" "$vp/site/latest/index.html" "$vp/site/"*/index.html

if ruby -rnokogiri -r"$vp/changes.rb" - "$vp" <<'RUBY'
vp = ARGV[0]
repo = 'https://github.com/someone/fork'
files = {
  'epub' => 'cll.epub', 'epub-ruby' => 'cll-ruby.epub', 'epub-tables' => 'cll-tables.epub',
  'pdf' => 'cll.pdf', 'pdf-weasyprint' => 'cll-weasyprint.pdf'
}
dates = {
  '1.5.0' => 'December 20, 2026', '1.3.7' => 'November 8, 2026', '1.3.6' => 'October 30, 2026',
  '1.3.5' => 'September 26, 2026', '1.3.4' => 'August 31, 2026', '1.3.3' => 'August 30, 2026',
  '1.3.2' => 'July 17, 2026'
}
previous = {
  '9.0.3' => '9.0.1', '9.0.2-rc1' => '9.0.1', '9.0.1' => '9.0.0', '9.0.0' => '1.5.0', '1.5.0' => '1.3.7',
  '1.3.7' => '1.3.6', '1.3.6' => '1.3.5', '1.3.5' => '1.3.4', '1.3.4' => '1.3.3', '1.3.3' => '1.3.2'
}
rows = File.readlines("#{vp}/versions.tsv", chomp: true).map { |line| line.split("\t") }
raise 'the fixture lost its rows' if rows.length < 11
rows.each do |version, _ref, list|
  formats = (list || 'html,epub,pdf').split(',')
  html = formats.include?('html')
  number = version[/\A[\d.]+/].split('.').map(&:to_i)
  raw = File.read("#{vp}/site/#{version}/index.html")
  doc = Nokogiri::HTML5(raw)
  check = lambda do |what, expected, actual|
    raise "#{version}: #{what}: expected #{expected.inspect}, got #{actual.inspect}" unless expected == actual
  end
  check.call('old page', false, raw.include?('OLD PAGE'))
  check.call('title', "The Contemporary Lojban Language, version #{version}", doc.at_css('title').text)
  check.call('heading', "Version #{version}#{' (release candidate)' if version.include?('-rc')}", doc.at_css('h1').text)
  check.call('book link', ['The Contemporary Lojban Language', '../'], doc.at_css('.titles .back a').then { |a| [a.text, a['href']] })
  check.call('notice', '(not a Logical Language Group publication)', doc.at_css('.notice').text)
  check.call('bar', [*(['Newest version', '../'] unless version == '1.5.0'), 'Past versions', '../versions/', '', "#{repo}/tree/v#{version}"],
             doc.css('nav.bar a').flat_map { |a| [a.text, a['href']] })
  check.call('GitHub mark', ["Source of version #{version} on GitHub"] * 2, doc.css('nav.bar a').last.then { |a| [a['title'], a['aria-label']] })
  check.call('foot', ['../versions/', "#{repo}/tree/v#{version}", "#{repo}/issues"], doc.css('footer nav a').map { |a| a['href'] })
  check.call('release line', [dates[version], 'What is new in this version'].compact.join(' '), doc.at_css('.release').text)
  check.call('release link', "#{repo}/releases/tag/v#{version}", doc.at_css('.release a')['href'])
  check.call('cover', [html ? 'a' : 'div', html ? 'xhtml_section_chunks/index.html' : nil, '../cover.png'],
             doc.at_css('.cover').then { |c| [c.name, c['href'], c.at_css('img')['src']] })

  # Exactly the formats of the version, in the buttons and in the details.
  details = []
  if html
    details += ['xhtml_section_chunks/index.html', 'xhtml_no_chunks/index.html',
                "#{repo}/releases/download/v#{version}/cll-#{version}-html.tar.gz"]
  end
  details += files.filter_map { |format, file| file if formats.include?(format) }
  if formats.include?('markdown')
    details += ["#{repo}/tree/markdown/v#{version}", "#{repo}/archive/refs/tags/markdown/v#{version}.zip"]
  end
  check.call('detail links', details, doc.css('.files a').map { |a| a['href'] })
  buttons = []
  buttons << 'xhtml_section_chunks/index.html' if html
  buttons << "#{repo}/tree/markdown/v#{version}" if formats.include?('markdown')
  buttons += %w[pdf epub epub-ruby].filter_map { |format| files[format] if formats.include?(format) }
  check.call('buttons', buttons, doc.css('.tile').map { |a| a['href'] })
  check.call('changes', expected_changes(repo, version, html, previous[version]), shown_changes(doc))

  # Promises that depend on the version.
  modern = html && (number <=> [1, 5, 0]) >= 0
  check.call('night mode', modern, raw.include?('with a night mode and word pop-ups'))
  check.call('theme bar', modern, raw.include?('sets the theme'))
  check.call('offline copy', modern, raw.include?('opens with no network'))
  size = ((number <=> [1, 3, 6]) >= 0 ? '21' : '18') if html
  check.call('first visit', size, raw[/first visit downloads about (\d+)&nbsp;MB/, 1])
  check.call('fonts', html ? 3 : 0, raw.scan('@font-face').length)

  # Each preview tag once, in front of the inline stylesheet, for the
  # services that read only the start of a page.
  %w[description og:title og:description og:site_name og:type og:image twitter:card].each do |name|
    tags = raw.enum_for(:scan, /<meta (?:name|property)="#{name}"/).map { Regexp.last_match.begin(0) }
    check.call("#{name} count", 1, tags.length)
    check.call("#{name} before the stylesheet", true, tags.first < raw.index('<style>'))
  end
end
RUBY
then echo "ok   each version page shows its own formats, links and promises"; else
  echo "FAIL each version page shows its own formats, links and promises"; fails=$((fails + 1)); fi

vp_title='The Contemporary Lojban Language, version'
for case in '1.5.0|Read it online, or download it as a PDF or an ePub.' '1.3.2|Read it online, or download it as a PDF or an ePub.' \
  '9.0.3|Read it online.' '9.0.2-rc1|Read it online, or download it as a PDF.' '9.0.1|Download it as an ePub.' '9.0.0|Download it as a PDF.'; do
  expect_landing_preview "$vp/site/${case%%|*}/index.html" "$vp_title ${case%%|*}" "$(version_desc "${case%%|*}" "${case#*|}")"
done
eq "the served pages do not depend on an earlier copy" "" \
  "$(cp -a "$vp/site" "$vp/other"
    for v in "$vp/other/"*/; do [ ! -d "$v/xhtml_no_chunks" ] || echo '<html><head><meta property="og:image" content="x"></head></html>' > "$v/index.html"; done
    vp_index "$vp/other"; diff -r "$vp/site" "$vp/other")"
OG_IMAGE_URL=https://img.example.org/p.png vp_index "$vp/other"
expect_landing_preview "$vp/other/1.3.7/index.html" "$vp_title 1.3.7" \
  "$(version_desc 1.3.7 'Read it online, or download it as a PDF or an ePub.')" https://img.example.org/p.png
OG_IMAGE_URL= vp_index "$vp/other"
expect_landing_preview "$vp/other/1.3.7/index.html" "$vp_title 1.3.7" \
  "$(version_desc 1.3.7 'Read it online, or download it as a PDF or an ePub.')" ''

# The copy for the HTML archive opens from disk: every local link stays in
# the version folder, and nothing names the deployed site.
file_sums() { # <folder>: the files and their checksums
  ( cd "$1" && find . -type f | sort | xargs sha256sum )
}
archive_page() { # <version> <formats> [previous]
  mkdir -p "$vp/archive"
  make_version "$vp/archive/$1" "$1" "$2"
  file_sums "$vp/archive/$1" > "$vp/archive/$1.before"
  env -u GITHUB_REPOSITORY -u GITHUB_SERVER_URL bash "$here/gen-version-page.sh" \
    "$vp/archive/$1" "$1" "$2" https://git.example.org/Some/Book "${3-}" >/dev/null
}
archive_page 1.5.0 html,epub,epub-ruby,epub-tables,pdf,pdf-weasyprint,markdown 1.3.7
archive_page 1.6.0-rc1 html,epub,pdf 1.5.0
archive_page 1.6.0 pdf-weasyprint 1.5.0
check_html "archive pages" "$vp/archive/"*/index.html
for v in 1.5.0 1.6.0-rc1 1.6.0; do
  check_local_links "every local link of the $v archive page stays in its folder" "$vp/archive/$v" "$vp/archive/$v/index.html"
  eq "the $v archive page has no link out, preview tag, site address or network statement" "" \
    "$(grep -E -o '\.\./|og:[a-z_]*|twitter:[a-z]*|github\.io|someone|social\.png|first visit|no network|html\.tar\.gz' "$vp/archive/$v/index.html" || true)"
  eq "the $v archive command leaves every other file as it was" "$(cat "$vp/archive/$v.before")" \
    "$(file_sums "$vp/archive/$v" | grep -v -E '  \./(index\.html|cover\.png|theme\.js)$')"
  for f in index.html cover.png theme.js; do
    eq "the $v archive command writes $f" yes "$([ -s "$vp/archive/$v/$f" ] && echo yes || echo no)"
  done
  eq "the $v archive page has no inline script and loads its theme code in the head" "theme.js head" \
    "$(ruby -rnokogiri -e 'puts Nokogiri::HTML5(File.read(ARGV[0])).css("script").map { |s| "#{s["src"] || "inline"} #{s.parent.name}" }' "$vp/archive/$v/index.html")"
  eq "the $v archive cover is the site cover" yes "$(cmp -s "$vp/archive/$v/cover.png" "$vp/site/cover.png" && echo yes || echo no)"
done
if ruby -rnokogiri -r"$vp/changes.rb" - "$vp/archive" <<'RUBY'
pages = %w[1.5.0 1.6.0-rc1 1.6.0].to_h { |v| [v, Nokogiri::HTML5(File.read("#{ARGV[0]}/#{v}/index.html"))] }
check = ->(what, expected, actual) { raise "#{what}: expected #{expected.inspect}, got #{actual.inspect}" unless expected == actual }
repo = 'https://git.example.org/Some/Book'
page = pages['1.5.0']
check.call('bar', ["#{repo}/tree/v1.5.0"], page.css('nav.bar a').map { |a| a['href'] })
check.call('foot', ["#{repo}/tree/v1.5.0", "#{repo}/issues"], page.css('footer nav a').map { |a| a['href'] })
check.call('book title', ['The Contemporary Lojban Language', nil], page.at_css('.back').then { |b| [b.text, b.at_css('a')] })
check.call('release line without a date', 'What is new in this version', page.at_css('.release').text)
check.call('cover', ['Read version 1.5.0', 'cover.png'], page.at_css('a.cover').then { |c| [c['title'], c.at_css('img')['src']] })
check.call('main button', ['Read in the browser', 'with a night mode and word pop-ups'],
           page.at_css('.tile.first').then { |a| [a.at_css('.name').text, a.at_css('.for').text] })
check.call('headings of the buttons', ['Read', 'Other formats'], page.css('.kicker').map(&:text))
check.call('changes of 1.5.0', expected_changes(repo, '1.5.0', true, '1.3.7'), shown_changes(page))
check.call('changes of 1.6.0-rc1', expected_changes(repo, '1.6.0-rc1', true, '1.5.0'), shown_changes(pages['1.6.0-rc1']))
check.call('changes of 1.6.0', expected_changes(repo, '1.6.0', false, '1.5.0'), shown_changes(pages['1.6.0']))
%w[1.5.0 1.6.0-rc1].each do |version|
  check.call("reading links of #{version}", %w[xhtml_section_chunks/index.html xhtml_no_chunks/index.html],
             pages[version].css('.files a').map { |a| a['href'] }.first(2))
end
check.call('prerelease heading', 'Version 1.6.0-rc1 (release candidate)', pages['1.6.0-rc1'].at_css('h1').text)
check.call('files of a version with one PDF', ['cll-weasyprint.pdf'], pages['1.6.0'].css('.files a').map { |a| a['href'] })
RUBY
then echo "ok   the archive page has its own texts"; else
  echo "FAIL the archive page has its own texts"; fails=$((fails + 1)); fi
archive_sums="$(cat "$vp/archive/1.5.0/"{index.html,cover.png,theme.js} | sha256sum)"
SITE_URL=https://cdn.example.org/ GITHUB_REPOSITORY=else/where OG_IMAGE_URL=https://img.example.org/p.png TZ=Asia/Tokyo \
  bash "$here/gen-version-page.sh" "$vp/archive/1.5.0" 1.5.0 \
    html,epub,epub-ruby,epub-tables,pdf,pdf-weasyprint,markdown https://git.example.org/Some/Book 1.3.7 >/dev/null
eq "the archive command gives the same bytes in another environment" "$archive_sums" \
  "$(cat "$vp/archive/1.5.0/"{index.html,cover.png,theme.js} | sha256sum)"
fails_with "the archive command needs a repository address" bash "$here/gen-version-page.sh" "$vp/archive/1.5.0" 1.5.0 html

# --- Square link preview (issue #576)
# Every online book page of every version in the fixture has exactly one
# og:image with the fork's own address, the PNG exists at that address,
# and no page names another repository or site.
for og_site in "$partial" "$full"; do
  if ruby -rnokogiri - "$og_site" 'https://someone.github.io/fork/social.png' <<'RUBY'
site, expected = ARGV
require 'find'
pages = []
Find.find(site) do |path|
  next unless File.file?(path) && path.end_with?('.html')
  rel = path.delete_prefix("#{site}/")
  next if rel == 'index.html' || rel == 'versions/index.html' || rel.start_with?('latest/')
  pages << path
end
raise 'no book pages in fixture' if pages.empty?
pages.each do |path|
  doc = Nokogiri::HTML5(File.read(path))
  images = doc.css('meta[property="og:image"]')
  raise "#{path}: expected exactly one og:image, got #{images.length}" unless images.length == 1
  raise "#{path}: og:image is not in the head" unless images.first.parent == doc.at_css('head')
  raise "#{path}: wrong og:image #{images.first['content'].inspect}" unless images.first['content'] == expected
end
raise 'int19h leaked into a fixture book page' if pages.any? { |f| File.read(f).include?('int19h') }
RUBY
  then echo "ok   every book page in $og_site has exactly one fork og:image"; else
    echo "FAIL every book page in $og_site has exactly one fork og:image"; fails=$((fails + 1)); fi
done
eq "social.png is a 1200x1200 PNG at the site root" "1200x1200" \
  "$(python3 -c 'import struct,sys; d=open(sys.argv[1],"rb").read(24); assert d[:8]==b"\x89PNG\r\n\x1a\n"; w,h=struct.unpack(">II",d[16:24]); print(f"{w}x{h}")' "$full/social.png")"
eq "start and past-versions pages use the same picture" "yes yes" \
  "$(grep -Fq 'content="https://someone.github.io/fork/social.png"' "$full/index.html" && echo yes || echo no) $(grep -Fq 'content="https://someone.github.io/fork/social.png"' "$full/versions/index.html" && echo yes || echo no)"
eq "twitter:card stays summary on the start page" 1 \
  "$(grep -Fc 'name="twitter:card" content="summary"' "$full/index.html" || true)"

# Check every served sw.js under a site at once: both expected forms
# must be present, and every listed entry must match its file (issue
# #607). Run it right after each generation, before another run can
# repair a mismatch. Prints "<forms> <mismatches>".
sw_state() { # <site-dir>
  python3 - "$1" <<'PY'
import base64
import hashlib
import json
import re
import sys
from pathlib import Path

site = Path(sys.argv[1])
workers = sorted(site.rglob("sw.js"))
forms = sorted({sw.parent.name for sw in workers})
bad = 0
for sw in workers:
    text = sw.read_text(encoding="utf-8")
    match = re.search(r"^const PRECACHE = (\[\n.*?\n\]);$", text, re.M | re.S)
    entries = [json.loads(line.rstrip(",")) for line in match.group(1)[2:-2].split("\n")]
    for rel, old in entries:
        sri = "sha256-" + base64.b64encode(
            hashlib.sha256((sw.parent / rel).read_bytes()).digest()).decode("ascii")
        if sri != old:
            bad += 1
print(",".join(forms), bad)
PY
}
sw_builds() { # <site-dir>: the BUILD values of both forms, in path order
  grep -h "^const BUILD" "$1/1.5.0/xhtml_no_chunks/sw.js" "$1/1.5.0/xhtml_section_chunks/sw.js" \
    | sed "s/.*'\(.*\)'.*/\1/" | paste -sd' ' -
}
eq "served sw.js entries match the served files (full fixture)" \
  "xhtml_no_chunks,xhtml_section_chunks 0" "$(sw_state "$full")"

# With the preview off, gen leaves a valid sw.js byte for byte; with it
# on, the entries are refreshed and the build name changes.
swstub="$t/swstub"
mkdir -p "$swstub/1.5.0/xhtml_section_chunks" "$swstub/1.5.0/xhtml_no_chunks"
for form in xhtml_section_chunks xhtml_no_chunks; do
  printf '<!doctype html><html><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
    > "$swstub/1.5.0/$form/index.html"
done
python3 - "$swstub/1.5.0" <<'PY'
import base64
import hashlib
import json
import sys
from pathlib import Path

vdir = Path(sys.argv[1])
TEMPLATE = (
    "/* Generated by scripts/xhtml_postprocess_offline.rb. Do not edit. */\n"
    "'use strict';\nconst BUILD = '@BUILD@';\n"
    "const PRECACHE = @PRECACHE@;\nconst LAZY = new Set(@LAZY@);\n"
)
for form in ("xhtml_section_chunks", "xhtml_no_chunks"):
    folder = vdir / form
    digest = hashlib.sha256((folder / "index.html").read_bytes()).digest()
    entries = [["index.html", "sha256-" + base64.b64encode(digest).decode("ascii")]]
    payload = json.dumps([entries, [], TEMPLATE], separators=(",", ":"), ensure_ascii=False)
    build = hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]
    out = TEMPLATE.replace("@BUILD@", build).replace(
        "@PRECACHE@", "[\n" + json.dumps(entries[0], separators=(",", ":")) + "\n]").replace(
        "@LAZY@", "[]")
    (folder / "sw.js").write_text(out, encoding="utf-8")
PY
sw_before="$(sha256sum "$swstub/1.5.0/xhtml_section_chunks/sw.js" "$swstub/1.5.0/xhtml_no_chunks/sw.js")"
builds_before="$(sw_builds "$swstub")"
OG_IMAGE_URL= gen_index "$swstub" >/dev/null
eq "sw.js is unchanged when the preview is off" "$sw_before" \
  "$(sha256sum "$swstub/1.5.0/xhtml_section_chunks/sw.js" "$swstub/1.5.0/xhtml_no_chunks/sw.js")"
eq "served sw.js entries match with the preview off" \
  "xhtml_no_chunks,xhtml_section_chunks 0" "$(sw_state "$swstub")"
printf '<!-- late edit -->\n' >> "$swstub/1.5.0/xhtml_no_chunks/index.html"
eq "a late edit of a page with the preview off fails the sw.js check" \
  "xhtml_no_chunks,xhtml_section_chunks 1" "$(sw_state "$swstub")"
gen_index "$swstub" >/dev/null
eq "served sw.js entries match after the preview step" \
  "xhtml_no_chunks,xhtml_section_chunks 0" "$(sw_state "$swstub")"
builds_default="$(sw_builds "$swstub")"
eq "both BUILD values change when the pages change" "changed changed" \
  "$(for i in 1 2; do
      if [ "$(printf '%s' "$builds_before" | cut -d' ' -f"$i")" != "$(printf '%s' "$builds_default" | cut -d' ' -f"$i")" ]; then
        printf 'changed '
      else
        printf 'same '
      fi
    done | sed 's/ $//')"
OG_IMAGE_URL="https://example.invalid/social.png" gen_index "$swstub" >/dev/null
eq "served sw.js entries match after a changed preview address" \
  "xhtml_no_chunks,xhtml_section_chunks 0" "$(sw_state "$swstub")"
eq "both BUILD values change with the preview address" "changed changed" \
  "$(for i in 1 2; do
      if [ "$(printf '%s' "$builds_default" | cut -d' ' -f"$i")" != "$(sw_builds "$swstub" | cut -d' ' -f"$i")" ]; then
        printf 'changed '
      else
        printf 'same '
      fi
    done | sed 's/ $//')"

# With a fork's own Pages address, the generated site names only that fork.
bash "$here/../tests/site-index-fixtures.sh" "$t/fork-fx" >/dev/null
# The fixture script derives the address from someone/fork; run the
# generator once more with an explicit fork site address instead.
fork_full="$t/fork-fx/full/site"
SITE_URL="https://fork.example.invalid/book/" GITHUB_REPOSITORY=someone/fork \
  SITE_VERSIONS_TSV="$t/fork-fx/full/versions.tsv" SITE_GIT_DIR="$t/fork-fx/tags.git" \
  bash "$here/gen-site-index.sh" "$fork_full" >/dev/null
if ruby -rnokogiri - "$fork_full" 'https://fork.example.invalid/book/social.png' <<'RUBY'
site, expected = ARGV
require 'find'
count = 0
Find.find(site) do |path|
  next unless File.file?(path) && path.end_with?('.html')
  rel = path.delete_prefix("#{site}/")
  next if rel == 'index.html' || rel == 'versions/index.html' || rel.start_with?('latest/')
  count += 1
  doc = Nokogiri::HTML5(File.read(path))
  images = doc.css('meta[property="og:image"]')
  raise "#{path}: expected exactly one og:image, got #{images.length}" unless images.length == 1
  raise "#{path}: og:image is not in the head" unless images.first.parent == doc.at_css('head')
  raise "#{path}: wrong og:image #{images.first['content'].inspect}" unless images.first['content'] == expected
end
raise 'no book pages checked' if count.zero?
RUBY
then echo "ok   fork site address reaches every book page head"; else
  echo "FAIL fork site address reaches every book page head"; fails=$((fails + 1)); fi
eq "fork site names no other site" 0 \
  "$(grep -r -l 'someone.github.io\|int19h' "$fork_full" --include='*.html' | wc -l)"
eq "fork preview PNG exists at its address" yes "$([ -s "$fork_full/social.png" ] && echo yes || echo no)"

# An empty preview URL turns the tag off everywhere.
empty_site="$t/empty-fx"
OG_IMAGE_URL="" bash "$here/../tests/site-index-fixtures.sh" "$empty_site" >/dev/null
# The fixture forwards OG_IMAGE_URL only through run_gen_index for its
# own runs; regenerate the full site explicitly with the empty value.
OG_IMAGE_URL="" GITHUB_REPOSITORY=someone/fork \
  SITE_VERSIONS_TSV="$empty_site/full/versions.tsv" SITE_GIT_DIR="$empty_site/tags.git" \
  bash "$here/gen-site-index.sh" "$empty_site/full/site" >/dev/null
if ruby -rnokogiri - "$empty_site/full/site" <<'RUBY'
site = ARGV[0]
require 'find'
count = 0
Find.find(site) do |path|
  next unless File.file?(path) && path.end_with?('.html')
  count += 1
  doc = Nokogiri::HTML5(File.read(path))
  raise "#{path}: empty preview must write no og:image" unless doc.css('meta[property="og:image"]').empty?
end
raise 'no pages checked' if count.zero?
RUBY
then echo "ok   empty preview URL writes no og:image in any head"; else
  echo "FAIL empty preview URL writes no og:image in any head"; fails=$((fails + 1)); fi
expect_landing_preview "$empty_site/full/site/index.html" 'The Contemporary Lojban Language' "$landing_desc" ''

# --- Workflow address derivation (issue #576, round 2)
# The derive step and its consumer together: the workflow repository
# stays in charge of the Pages lookup, the display repository only
# names links, and "none" passes an explicitly empty OG_IMAGE_URL.
derive_bin="$t/derive-bin"; mkdir -p "$derive_bin"
cat > "$derive_bin/gh" <<'EOF'
#!/bin/bash
# Stub Pages API: repos/<workflow-repo>/pages -> its html_url.
case "$2" in
  repos/Wf/Book/pages) printf 'https://wf.example.org/book/\n' ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$derive_bin/gh"
derive() { # <name> <site-var> <repo-var> <og-var>
  local env_file="$t/derive-$1.env"
  : > "$env_file"
  PATH="$derive_bin:$PATH" GITHUB_REPOSITORY=Wf/Book GITHUB_SERVER_URL=https://github.example \
    SITE_URL_VAR="$2" SITE_REPOSITORY_VAR="$3" OG_IMAGE_URL_VAR="$4" GITHUB_ENV="$env_file" \
    bash "$here/derive-site-addresses.sh" >/dev/null
  cat "$env_file"
}
eq "derive default uses the workflow Pages and repository" \
  $'SITE_URL=https://wf.example.org/book/\nDISPLAY_REPO_URL=https://github.example/Wf/Book' \
  "$(derive default '' '' '')"
eq "derive display override alone keeps the workflow Pages address" \
  $'SITE_URL=https://wf.example.org/book/\nDISPLAY_REPO_URL=https://github.example/Other/Edition' \
  "$(derive display '' 'Other/Edition' '')"
eq "derive site override alone keeps the workflow display repository" \
  $'SITE_URL=https://cdn.example.org/reader/\nDISPLAY_REPO_URL=https://github.example/Wf/Book' \
  "$(derive site 'https://cdn.example.org/reader' '' '')"
eq "derive both overrides together" \
  $'SITE_URL=https://cdn.example.org/reader/\nDISPLAY_REPO_URL=https://github.example/Other/Edition' \
  "$(derive both 'https://cdn.example.org/reader' 'Other/Edition' '')"
eq "derive og none writes an explicitly empty preview address" \
  $'SITE_URL=https://wf.example.org/book/\nDISPLAY_REPO_URL=https://github.example/Wf/Book\nOG_IMAGE_URL=' \
  "$(derive ognone '' '' 'none')"
eq "derive og override writes its address" \
  $'SITE_URL=https://wf.example.org/book/\nDISPLAY_REPO_URL=https://github.example/Wf/Book\nOG_IMAGE_URL=https://img.example.org/p.png' \
  "$(derive ogcustom '' '' 'https://img.example.org/p.png')"
mkdir -p "$t/derive-fail-bin"
cat > "$t/derive-fail-bin/gh" <<'GHSTUB'
#!/bin/bash
printf '%s\n' '{"message":"Not Found","status":"404"}'
exit 1
GHSTUB
chmod +x "$t/derive-fail-bin/gh"
: > "$t/derive-fail.env"
if PATH="$t/derive-fail-bin:$PATH" GITHUB_REPOSITORY=Wf/Book SITE_URL_VAR= SITE_REPOSITORY_VAR= OG_IMAGE_URL_VAR= GITHUB_ENV="$t/derive-fail.env" \
    bash "$here/derive-site-addresses.sh" >/dev/null 2>"$t/derive-fail.log"; then
  echo "FAIL derive failure is an error"; fails=$((fails + 1))
else
  echo "ok   derive failure is an error"
fi
grep -q 'could not read the Pages configuration' "$t/derive-fail.log" \
  && echo "ok   derive failure names the Pages configuration" \
  || { echo "FAIL derive failure names the Pages configuration"; fails=$((fails + 1)); }
eq "derive failure exports no address" "" "$(cat "$t/derive-fail.env")"
# The consumer reads the derived environment: display links and the
# preview address come from it, never from GITHUB_REPOSITORY alone.
consumer_site="$t/consumer-site"
mkdir -p "$consumer_site/1.0/xhtml_section_chunks" "$consumer_site/1.0/xhtml_no_chunks"
for f in index.html xhtml_section_chunks/index.html xhtml_no_chunks/index.html; do
  printf '<!doctype html><html><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
    > "$consumer_site/1.0/$f"
done
derive both 'https://cdn.example.org/reader' 'Other/Edition' '' > "$t/consumer.env"
( set -a; . "$t/consumer.env"; set +a; GITHUB_REPOSITORY=Wf/Book GITHUB_SERVER_URL=https://github.example \
  SITE_VERSIONS_TSV="$fx/full/versions.tsv" SITE_GIT_DIR="$fx/tags.git" \
  bash "$here/gen-site-index.sh" "$consumer_site" 1.0 >/dev/null )
eq "consumer names only the display repository" "yes 0" \
  "$(grep -Fq 'https://github.example/Other/Edition' "$consumer_site/index.html" && echo yes || echo no) $(grep -c 'Wf/Book' "$consumer_site/index.html" || true)"
if ruby -rnokogiri - "$consumer_site/1.0" 'https://cdn.example.org/reader/social.png' <<'RUBY'
dir, expected = ARGV
%w[index.html xhtml_section_chunks/index.html xhtml_no_chunks/index.html].each do |rel|
  path = File.join(dir, rel)
  doc = Nokogiri::HTML5(File.read(path))
  images = doc.css('meta[property="og:image"]')
  raise "#{path}: expected exactly one og:image, got #{images.length}" unless images.length == 1
  raise "#{path}: og:image is not in the head" unless images.first.parent == doc.at_css('head')
  raise "#{path}: wrong og:image" unless images.first['content'] == expected
end
RUBY
then echo "ok   consumer preview is in every head in both forms"; else
  echo "FAIL consumer preview is in every head in both forms"; fails=$((fails + 1)); fi
# An explicit image URL takes the override branch of site_preview_url:
# feed that derivation through generation on a fresh fixture too.
derive ogcustom '' '' 'https://img.example.org/p.png' > "$t/consumer-img.env"
consumer_img="$t/consumer-img-site"
mkdir -p "$consumer_img/1.0/xhtml_section_chunks" "$consumer_img/1.0/xhtml_no_chunks"
for f in index.html xhtml_section_chunks/index.html xhtml_no_chunks/index.html; do
  printf '<!doctype html><html><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
    > "$consumer_img/1.0/$f"
done
( set -a; . "$t/consumer-img.env"; set +a; GITHUB_REPOSITORY=Wf/Book GITHUB_SERVER_URL=https://github.example \
  SITE_VERSIONS_TSV="$fx/full/versions.tsv" SITE_GIT_DIR="$fx/tags.git" \
  bash "$here/gen-site-index.sh" "$consumer_img" 1.0 >/dev/null )
if ruby -rnokogiri - "$consumer_img/1.0" 'https://img.example.org/p.png' <<'RUBY'
dir, expected = ARGV
%w[index.html xhtml_section_chunks/index.html xhtml_no_chunks/index.html].each do |rel|
  path = File.join(dir, rel)
  doc = Nokogiri::HTML5(File.read(path))
  images = doc.css('meta[property="og:image"]')
  raise "#{path}: expected exactly one og:image, got #{images.length}" unless images.length == 1
  raise "#{path}: og:image is not in the head" unless images.first.parent == doc.at_css('head')
  raise "#{path}: wrong og:image" unless images.first['content'] == expected
end
RUBY
then echo "ok   consumer explicit image is in every head in both forms"; else
  echo "FAIL consumer explicit image is in every head in both forms"; fails=$((fails + 1)); fi
derive ognone '' '' 'none' > "$t/consumer-off.env"
consumer_off="$t/consumer-off-site"
mkdir -p "$consumer_off/1.0/xhtml_no_chunks" "$consumer_off/1.0/xhtml_section_chunks"
printf '<!doctype html><html><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
  > "$consumer_off/1.0/xhtml_no_chunks/index.html"
printf '<!doctype html><html><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
  > "$consumer_off/1.0/xhtml_section_chunks/index.html"
printf '<!doctype html><html><head><meta charset="utf-8"><title>t</title></head><body>x</body></html>\n' \
  > "$consumer_off/1.0/index.html"
( set -a; . "$t/consumer-off.env"; set +a; GITHUB_REPOSITORY=Wf/Book GITHUB_SERVER_URL=https://github.example \
  SITE_VERSIONS_TSV="$fx/full/versions.tsv" SITE_GIT_DIR="$fx/tags.git" \
  bash "$here/gen-site-index.sh" "$consumer_off" 1.0 >/dev/null )
eq "consumer with og none writes no preview tag" 0 \
  "$(grep -r -c 'og:image' "$consumer_off" | awk -F: '{sum+=$2} END{print sum+0}')"

# Run the real build-site script with stub renderers. This tests dispatch,
# removal of old output, native installers, fresh Prince markers, and the
# cache. The source tree is a small Git repository, and the comparisons
# use the real annotator and finish step.
b="$t/bs"; mkdir -p "$b/src/scripts" "$b/src/xml" "$b/src/chapters" "$b/bin" "$b/tools"
cp "$here/"build-{site,book}.sh "$here/safe-rm-tree.sh" "$here/site-versions.sh" \
  "$here/docbook-diff.py" "$here/docbook-diff-gloss.rb" "$here/"docbook-diff{,-html5,-style}.xsl "$b/tools/"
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
page() {
  mkdir -p "build/$1"
  printf '<html><head></head><body>\nog=%s src=%s\nhtml %s\n</body></html>\n' \
    "${CLL_OG_IMAGE_URL-unset}" "${CLL_BOOK_SOURCE_URL-unset}" "$CLL_BUILD_VERSION" > "build/$1/index.html"
}
case "$3" in
  xhtml_sections) page xhtml_section_chunks ;;
  xhtml_nochunks) page xhtml_no_chunks ;;
  pdf) [ ! -e build/pdf.done ]; echo "prince $CLL_BUILD_VERSION" > build/cll.pdf; touch build/pdf.done ;;
  epub|other_epub) echo "epub $CLL_BUILD_VERSION" > build/cll.epub ;;
  epub_ruby) echo "epub-ruby $CLL_BUILD_VERSION" > build/cll-ruby.epub ;;
  epub_tables) echo "epub-tables $CLL_BUILD_VERSION" > build/cll-tables.epub ;;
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
echo 'xhtml_nochunks: xsl_file = original' > "$b/src/scripts/Makefile"
chmod +x "$b/bin/"* "$b/src/cll_build" "$b/src/scripts/"*.sh "$b/src/run_context_container.sh"
printf 'build/\n' > "$b/src/.gitignore"
echo base > "$b/src/xml/base.xsl"
chapter() { # <folder> <text>
  printf '<chapter xmlns="http://docbook.org/ns/docbook" version="5.0" xml:id="c1"><title>One</title><section xml:id="c1s1"><title>First</title><para>%s</para></section></chapter>\n' \
    "$2" > "$1/chapters/01.xml"
}
src_git() { git -C "$b/src" -c user.name=test -c user.email=test@example.org "$@"; }
src_commit() { src_git add -A; src_git commit -q -m "$1"; src_git rev-parse HEAD; }
git init -q "$b/src"
chapter "$b/src" "An older text."
older="$(src_commit older)"
chapter "$b/src" "The old text."
old="$(src_commit old)"
chapter "$b/src" "The new text."
src_commit new >/dev/null
export CLL11_SOURCE="$old"
# Explicit repository inputs: the runner's Actions variables are set
# here, never inherited, so the expectations below name their source.
bs() {
  PATH="$b/bin:$PATH" BS_LOG="$b/log" FORMATS="$1" GITHUB_REPOSITORY=someone/fork GITHUB_SERVER_URL=https://github.com bash "$b/tools/build-site.sh" "$b/src" "${2:-1.4-rc1}" '' "$b/out" > "$b/run.log" 2>&1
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
    "$(grep -Fq "build-book.sh: epub needs $tool, which is missing" "$b/run.log" && echo yes || echo no)"
  eq "missing $tool stops before the edition build" "" "$(cat "$b/log")"
done
for selection in html epub epub-ruby epub-tables pdf pdf-weasyprint pdf-typst pdf-context "$SITE_ALL_FORMATS" ''; do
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
  eq "no version page for '$selection'" no "$([ -e "$b/out/1.4-rc1/index.html" ] && echo yes || echo no)"
done
bs html main
eq "direct build with the main label writes the official comparison" 1 \
  "$(grep -c '<strong>Changes from CLL 1.1 (the official book) to main.</strong>' "$b/out/main/diff_from_official/difference.html")"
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
for file in xhtml_section_chunks/index.html xhtml_no_chunks/index.html cll.pdf cll-weasyprint.pdf cll.epub cll-ruby.epub cll-tables.epub cll-typst.pdf cll-context.pdf; do
  eq "plain release version reaches $file" 1 "$(grep -c 'colojban-1.4-rc1$' "$b/out/1.4-rc1/$file")"
done
# Inspect the unpacked archive itself: both book forms record the real
# build settings, with an empty preview address and no deployment URL.
arch_x="$(mktemp -d "$t/archx.XXXXXX")"
mkdir "$arch_x/unpacked"
tar -C "$b/out" -czf "$arch_x/a.tar.gz" 1.4-rc1
tar -xzf "$arch_x/a.tar.gz" -C "$arch_x/unpacked"
eq "unpacked archive book forms record an empty preview setting" "og= src=https://github.com/someone/fork/og= src=https://github.com/someone/fork" \
  "$(sed -n '2p' "$arch_x/unpacked/1.4-rc1/xhtml_section_chunks/index.html")/$(sed -n '2p' "$arch_x/unpacked/1.4-rc1/xhtml_no_chunks/index.html")"
eq "unpacked HTML archive has no og:image" 0 "$(grep -r -c 'og:image' "$arch_x/unpacked" | awk -F: '{sum+=$2} END{print sum+0}')"
eq "unpacked HTML archive has no deployment address" 0 "$(grep -r -c 'someone.github.io' "$arch_x/unpacked" | awk -F: '{sum+=$2} END{print sum+0}')"
# The same build with the Actions variables removed selects the local
# default (no derived source), and a display override wins over the
# workflow repository. Both forms record the result.
env -u GITHUB_REPOSITORY -u GITHUB_SERVER_URL -u DISPLAY_REPO_URL -u CLL_BOOK_SOURCE_URL \
  PATH="$b/bin:$PATH" BS_LOG="$b/log" FORMATS=html bash "$b/tools/build-site.sh" "$b/src" 1.4-rc1 '' "$b/out" > "$b/run.log" 2>&1
eq "local default records no derived source in either form" "og= src=unset/og= src=unset" \
  "$(sed -n '2p' "$b/out/1.4-rc1/xhtml_section_chunks/index.html")/$(sed -n '2p' "$b/out/1.4-rc1/xhtml_no_chunks/index.html")"
DISPLAY_REPO_URL=https://git.example.org/Other/Edition \
  PATH="$b/bin:$PATH" BS_LOG="$b/log" FORMATS=html GITHUB_REPOSITORY=someone/fork GITHUB_SERVER_URL=https://github.com bash "$b/tools/build-site.sh" "$b/src" 1.4-rc1 '' "$b/out" > "$b/run.log" 2>&1
eq "display override records its source in either form" "og= src=https://git.example.org/Other/Edition/og= src=https://git.example.org/Other/Edition" \
  "$(sed -n '2p' "$b/out/1.4-rc1/xhtml_section_chunks/index.html")/$(sed -n '2p' "$b/out/1.4-rc1/xhtml_no_chunks/index.html")"
bs html
# Without an override, the source resolver still controls development builds.
bs pdf
eq "source resolver still controls builds without an override" 'prince source-version' "$(cat "$b/out/1.4-rc1/cll.pdf")"
bs pdf-weasyprint
eq "PDF-only runs no HTML targets or other installers" $'install-weasyprint\npdf_weasyprint' "$(tail -n2 "$b/log")"

# The cache of the comparisons (issue #612). Each case starts from the same
# entries and prints how many trees it built, of two.
cp -r "$b/tools" "$b/tools.saved"
cache_run() { # [VAR=value]...
  : > "$b/log"; : > "$b/log.offline"
  env PATH="$b/bin:$PATH" BS_LOG="$b/log" GITHUB_REPOSITORY=someone/fork GITHUB_SERVER_URL=https://github.com \
    CLL_SITE_CACHE="$b/cache" CLL_TOOLCHAIN=tools CLL_BOOK_TOOLCHAIN=book-tools CLL_BUILD_VERSION=colojban-1.4 BS_EXPECT_VERSION=colojban-1.4 \
    "$@" bash "$b/tools/build-site.sh" "$from" 1.4 '' "$b/out" "$old" "$label" > "$b/run.log" 2>&1 || { echo "failed: $(tail -n 3 "$b/run.log")"; return; }
}
trees() { # [VAR=value]...
  cache_run DIFFS_ONLY=1 FORMATS=html "$@"; grep -c 'offline=no' "$b/log.offline" || true
}
reset_cache() { # Put the entries and the tools of the first run back.
  "$b/tools.saved/safe-rm-tree.sh" --root "$b" "$b/cache" "$b/tools"
  cp -r "$b/cache.saved" "$b/cache"; cp -r "$b/tools.saved" "$b/tools"
  label=v1.3
}
pages_sum() { cat "$b/out/1.4/"diff_from_{official,previous}/difference{,_prefixed}.html | sha256sum; }
from="$b/src"; label=v1.3
cache_run BOOK_ONLY=1 FORMATS=html
eq "the first run builds each tree" 2 "$(trees PYTHONHASHSEED=1)"
cp -r "$b/cache" "$b/cache.saved"
first_pages="$(pages_sum)"
eq "the log names each built page" 2 "$(grep -c '^==> \[1.4\] diff_from_[a-z]*: built the page (tree [0-9a-f]\{12\})$' "$b/run.log")"
eq "the same inputs build no tree" 0 "$(trees PYTHONHASHSEED=7)"
eq "the log names each reused page" 2 "$(grep -c '^==> \[1.4\] diff_from_[a-z]*: reused the built page (tree [0-9a-f]\{12\})$' "$b/run.log")"
eq "a reused page gives the same finished pages" "$first_pages" "$(pages_sum)"
eq "an entry has only the built page and its key" "index.html key" "$(ls "$b/cache/diff_from_previous" | paste -sd' ')"
eq "the key lists its inputs" "comparison-build|toolchain=tools|command=env offline=no ./cll_build -n -T xhtml_nochunks|CLL_BUILD_VERSION=colojban-1.4|CLL_BOOK_SOURCE_URL=https://github.com/someone/fork|CLL_OG_IMAGE_URL=" \
  "$(grep -v '^tree=' "$b/cache/diff_from_previous/key" | paste -sd'|')"
git clone -q "$b/src" "$b/src2"
from="$b/src2"
eq "another checkout of the same commit builds no tree" 0 "$(trees)"

# Each real input builds again.
chapter "$b/src2" "The newer text."
eq "a changed chapter builds each tree" 2 "$(trees)"
git -C "$b/src2" checkout -q -- .
from="$b/src"
reset_cache
eq "a changed old side builds its tree" 1 "$(trees CLL11_SOURCE="$older")"
for file in docbook-diff.xsl docbook-diff-style.xsl; do
  reset_cache; echo '<!-- changed -->' >> "$b/tools/$file"
  eq "a changed $file builds each tree" 2 "$(trees)"
done
for change in CLL_TOOLCHAIN=other CLL_BOOK_SOURCE_URL=https://example.org/book; do
  reset_cache
  eq "a changed ${change%%=*} builds each tree" 2 "$(trees "$change")"
done
reset_cache
eq "a changed CLL_BUILD_VERSION builds each tree" 2 "$(trees CLL_BUILD_VERSION=other BS_EXPECT_VERSION=other)"
reset_cache
sed -i "s/^def serialize(root):/&\n    root.set('role', 'probe')/" "$b/tools/docbook-diff.py"
eq "a changed annotation builds each tree" 2 "$(trees)"

# The finish step runs each time, so its changes need no build.
reset_cache; label=v1.2
sed -i 's/<strong>Changes from/<strong>All changes from/' "$b/tools/docbook-diff.py"
eq "a changed label and banner build no tree" 0 "$(trees)"
eq "a changed label and banner reach the pages" "1 1" \
  "$(grep -c '<strong>All changes from v1.2 to 1.4.</strong>' "$b/out/1.4/diff_from_previous/difference.html") $(grep -c '<strong>All changes from CLL 1.1 (the official book) to 1.4.</strong>' "$b/out/1.4/diff_from_official/difference_prefixed.html")"
# A build of the book leaves files in the tree that are not tracked.
reset_cache
mkdir -p "$b/src/fontconfig"; echo left > "$b/src/fontconfig/left"; echo left > "$b/src/scripts/chapter-list"
sed 's/c1/c9/g' "$b/src/chapters/01.xml" > "$b/src/chapters/99.xml"
eq "untracked files in the source tree build no tree" 0 "$(trees)"
src_git clean -qfd
# A stopped copy or build leaves no key.
reset_cache; rm "$b/cache/diff_from_official/key"
eq "an entry without a key is built again" 1 "$(trees)"

# The cache of the book files. Each case prints the targets that it built.
"$here/safe-rm-tree.sh" --root "$b" "$b/cache" "$b/cache.saved"
book() { # <formats> [VAR=value]...
  local formats="$1"; shift
  cache_run BOOK_ONLY=1 FORMATS="$formats" "$@"; paste -sd' ' "$b/log"
}
from="$b/src2"; label=v1.3
eq "the first run builds the book files" "xhtml_sections xhtml_nochunks epub pdf" "$(book html,epub,pdf)"
cp -r "$b/cache" "$b/cache.saved"
book_sum() { ( cd "$b/out/1.4" && find . -type f | sort | xargs sha256sum | sha256sum ); }
first_book="$(book_sum)"
eq "the same inputs build no book file" "" "$(book html,epub,pdf)"
eq "reused book files are the built ones" "$first_book" "$(book_sum)"
eq "BOOK_ONLY makes no comparison" "" "$(cd "$b/out/1.4" && find . -name 'diff_from_*')"
reset_cache
eq "another format list builds the book files" "xhtml_sections xhtml_nochunks epub" "$(book html,epub)"
reset_cache
sed -i 's/|epub|java/|other_epub|java/' "$b/tools/site-versions.sh"
eq "another registry target builds the book files" "xhtml_sections xhtml_nochunks other_epub pdf" "$(book html,epub,pdf)"
reset_cache; echo '# changed' >> "$b/tools/build-book.sh"
eq "a changed build-book.sh builds the book files" "xhtml_sections xhtml_nochunks epub pdf" "$(book html,epub,pdf)"
for change in CLL_TOOLCHAIN=other CLL_BOOK_TOOLCHAIN=other CLL_BOOK_SOURCE_URL=https://example.org/book; do
  reset_cache
  eq "a changed ${change%%=*} builds the book files" "xhtml_sections xhtml_nochunks epub pdf" "$(book html,epub,pdf "$change")"
done
reset_cache; rm "$b/cache/book/files/cll.epub"
eq "an entry without one of its files is built again" "xhtml_sections xhtml_nochunks epub pdf" "$(book html,epub,pdf)"
reset_cache
chapter "$b/src2" "A new commit."
git -C "$b/src2" -c user.name=test -c user.email=test@example.org commit -qam newer
eq "a new commit builds the book files" "xhtml_sections xhtml_nochunks epub pdf" "$(book html,epub,pdf)"
git -C "$b/src2" reset -q --hard HEAD~1
# A change to the comparison code or to the version policy builds nothing.
reset_cache
trees >/dev/null
sed -i 's/^make_diff() {/&\n  : changed/' "$b/tools/build-site.sh"
sed -i "s/printf 'cabjbo/printf 'changed/" "$b/tools/site-versions.sh"
echo '# changed' >> "$b/tools/docbook-diff.py"
eq "three tools changed" 3 "$(diff -rq "$b/tools" "$b/tools.saved" | wc -l)"
eq "changes to make_diff, the version prefix and docbook-diff.py build no book file" "" "$(book html,epub,pdf)"
eq "changes to make_diff, the version prefix and docbook-diff.py build no tree" 0 "$(trees)"
"$here/safe-rm-tree.sh" --root "$b" "$b/tools"; cp -r "$b/tools.saved" "$b/tools"

# The key of the book files covers build-book.sh and these inputs of it.
# The script changes into the source tree first, so a script without
# $tools/ in its name is part of the version's commit.
# Quotes and braces do not count: "$tools"/x and "${tools}/x" are $tools/x.
scripts_used() { tr -d "\"'{}" | grep -oE '\$tools/[^ ;|)]+' | sed 's|.*/||' | sort -u | paste -sd' '; }
book_code="$(grep -v '^ *#' "$here/build-book.sh")"
key_hint="add the input to book_key in build-site.sh, then extend this list"
eq "build-book.sh uses only helpers that the key covers ($key_hint)" \
  "site_format_field site_format_file site_formats site_has_format site_toolchains" \
  "$(grep -oiE '\bsite_[a-z_]+' <<< "$book_code" | sort -u | paste -sd' ')"
eq "build-book.sh runs only scripts that the key covers ($key_hint)" "safe-rm-tree.sh site-versions.sh" \
  "$(scripts_used <<< "$book_code")"
eq "the check of the scripts sees each form of quotes" "a.sh b.sh c.sh" \
  "$(printf '%s\n' '. "$tools"/a.sh' '"${tools}/b.sh" x' '"$tools/c.sh"' | scripts_used)"

# A future non-PDF format needs one registry entry, with no new dispatch
# or asset-name cases.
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
eq "new non-PDF registry entry also controls cleanup" yes \
  "$(bash -c '. "$1"; site_is_format_file cll.txt && echo yes || echo no' _ "$b/tools/site-versions.sh")"
# A PDF-only version needs no comparison commits.
: > "$b/log"
CLL11_SOURCE=0000000000000000000000000000000000000000 bs pdf-weasyprint
eq "PDF-only needs no git comparison commits" $'install-weasyprint\npdf_weasyprint' "$(cat "$b/log")"
CLL11_SOURCE=0000000000000000000000000000000000000000 fails_with "HTML requires its comparison commit" bs html

# A version whose Makefile names the xhtml5 base selects the other driver.
echo 'xhtml_nochunks: xsl_file = $(xsl_base)/xhtml5/docbook.xsl' > "$b/src/scripts/Makefile"
: > "$b/log"
bs html
eq "an xhtml5 comparison uses the xhtml5 driver" yes \
  "$(grep -F -q 'comparison driver for diff_from_official: docbook-diff-html5.xsl' "$b/run.log" && echo yes || echo no)"
eq "an xhtml5 comparison does not use the xhtml driver" no \
  "$(grep -F -q 'comparison driver for diff_from_official: docbook-diff.xsl' "$b/run.log" && echo yes || echo no)"
echo 'xhtml_nochunks: xsl_file = original' > "$b/src/scripts/Makefile"

if [ -n "${VNU_JAR:-}" ]; then
  if java -jar "$VNU_JAR" --errors-only "${html_check_files[@]}"; then
    echo "ok   Nu Html Checker accepted ${#html_check_files[@]} generated HTML pages"
  else
    echo "FAIL Nu Html Checker rejected generated HTML pages"
    fails=$((fails + 1))
  fi
fi

if [ "$fails" -gt 0 ]; then echo "test-site-versions: $fails failures"; exit 1; fi
echo "test-site-versions: all tests pass"
