#!/bin/bash
# Pack the probe ePub. Usage: build.sh OUT.epub [EPUBCHECK_JAR]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
rm -f -- "$out"
cd "$here"
zip -X0q "$out" mimetype
zip -Xrq "$out" META-INF content.opf nav.xhtml probe.html probe.css
if [ -n "${2:-}" ]; then java -jar "$2" "$out"; fi
