#!/usr/bin/env bash
set -euo pipefail
destination=${1:?Usage: install-epub-font-tools.sh DESTINATION}
scriptdir="$(dirname "$(readlink -f "$0")")"
requirements="$scriptdir/epub-font-requirements.txt"
build_root="$(dirname -- "$destination")"
mkdir -p -- "$build_root"
build_root="$(realpath -- "$build_root")"
destination="$build_root/$(basename -- "$destination")"
font_python="$destination/bin/python"
stamp="$destination/.installed"
pin=$(cat "$requirements" "$0" | sha256sum | cut -d ' ' -f 1)

# The two ePub targets can start together and share this environment.
exec 9>>"$destination.lock"
flock 9
if [ "$(realpath -m -- "$destination")" != "$destination" ]; then
  echo "EPUB font tools must stay in $build_root. Refusing to install through $destination." >&2
  exit 1
fi
if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$pin" ] &&
   "$font_python" -B -E -s "$scriptdir/epub_fonts.py" --check-tools 2>/dev/null; then
  exit 0
fi
# The lock must stay outside the venv while venv clears and rebuilds it.
python3 -m venv --clear --without-pip "$destination"
bootstrap=$(mktemp "$destination/pip.XXXXXXXX.whl")
trap 'unlink "$bootstrap"' EXIT
curl --fail --silent --show-error --location \
  https://files.pythonhosted.org/packages/44/3c/d717024885424591d5376220b5e836c2d5293ce2011523c9de23ff7bf068/pip-25.3-py3-none-any.whl \
  -o "$bootstrap"
printf '%s  %s\n' 9655943313a94722b7774661c21049070f6bbb0a1516bf02f7c8d5d9201514cd "$bootstrap" | sha256sum -c -
(
  for variable in "${!PIP_@}"; do
    unset "$variable"
  done
  PIP_CONFIG_FILE=/dev/null PYTHONPATH="$bootstrap" "$font_python" -s -m pip --isolated install \
    --require-hashes --only-binary=:all: -r "$requirements"
)
"$font_python" -B -E -s "$scriptdir/epub_fonts.py" --check-tools
printf '%s\n' "$pin" > "$stamp"
