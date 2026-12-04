#!/usr/bin/env bash
set -euo pipefail
destination=${1:?Usage: install-epub-font-tools.sh DESTINATION}
requirements="$(dirname "$(readlink -f "$0")")/epub-font-requirements.txt"
# Allow the packaging tests to use the system Pillow. Always install the
# locked tools into the venv even if the system already supplies them.
python3 -m venv --system-site-packages "$destination"
"$destination/bin/python" -I -m pip install --ignore-installed --require-hashes --only-binary=:all: -r "$requirements"
