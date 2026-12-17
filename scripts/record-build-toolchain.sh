#!/usr/bin/env bash
# Keep the package and font inventory beside each book build.
set -euo pipefail
output=${1:?Usage: scripts/record-build-toolchain.sh OUTPUT_DIRECTORY}
while [[ "$output" == */ && "$output" != "/" ]]; do
  output="${output%/}"
done
root=$(cd "$(dirname "$0")/.." && pwd)
if [ -x "$root/scripts/check-build-subdir.sh" ]; then
  "$root/scripts/check-build-subdir.sh" check-builddir "$root" "$output" --allow-outside
else
  [ ! -L "$output" ] || { echo "record-build-toolchain.sh: refusing symbolic link output directory: $output" >&2; exit 1; }
fi
out_real=$(realpath -m -- "$output")
if [ -d "$out_real" ]; then
  bad_link=$(find -P "$out_real" -type l -print -quit)
  [ -z "$bad_link" ] || { echo "record-build-toolchain.sh: refusing symbolic link in $out_real: $bad_link" >&2; exit 1; }
fi
mkdir -p -- "$out_real"
output="$out_real"
rm -f "$output/system-packages.tsv" "$output/ubuntu.sources" "$output/context-sources.txt" \
  "$output/tools.txt" "$output/fonts.tsv" "$output/book-fonts.sha256" "$output/python-packages.txt"
if command -v dpkg-query >/dev/null; then
  dpkg-query -W -f='${binary:Package}\t${Version}\t${Architecture}\n' > "$output/system-packages.tsv"
fi
if [ -f /etc/apt/sources.list.d/ubuntu.sources ]; then
  cp /etc/apt/sources.list.d/ubuntu.sources "$output/ubuntu.sources"
fi
if [ -f /usr/local/share/cll/context-sources.txt ]; then
  cp /usr/local/share/cll/context-sources.txt "$output/context-sources.txt"
fi
{
  for tool in ruby node npm xsltproc xmllint prince context typst; do
    if command -v "$tool" >/dev/null; then
      "$tool" --version
    fi
  done
  # A broken java must not stop a build that does not validate an ePub.
  if command -v java >/dev/null; then
    java --version || true
  fi
  epubcheck_jar=${EPUBCHECK_JAR:-}
  # EPUBCHECK_SYSTEM_JAR is for tests. Production leaves it unset.
  system_jar=${EPUBCHECK_SYSTEM_JAR:-/usr/local/share/epubcheck/epubcheck.jar}
  if [ -z "$epubcheck_jar" ] && [ -f "$system_jar" ]; then
    epubcheck_jar=$system_jar
  fi
  if [ -z "$epubcheck_jar" ] && [ -f "$root/build/tools/epubcheck/epubcheck.jar" ]; then
    epubcheck_jar=$root/build/tools/epubcheck/epubcheck.jar
  fi
  if [ -n "$epubcheck_jar" ] && [ -f "$epubcheck_jar" ] && command -v java >/dev/null; then
    java -jar "$epubcheck_jar" --version || true
  fi
  if command -v gem >/dev/null; then
    gem list --local
  fi
} > "$output/tools.txt" 2>&1
if [ -n "${CLL_WEASYPRINT_PYTHON:-}" ]; then
  "$CLL_WEASYPRINT_PYTHON" -m pip freeze > "$output/python-packages.txt"
  "$CLL_WEASYPRINT_PYTHON" -m weasyprint --version >> "$output/tools.txt"
fi
if command -v fc-list >/dev/null; then
  fc-list --format '%{file}\t%{family}\t%{style}\t%{fontversion}\n' | LC_ALL=C sort > "$output/fonts.tsv"
fi
find assets/fonts -type f -exec sha256sum {} + | LC_ALL=C sort > "$output/book-fonts.sha256"
