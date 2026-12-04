#!/bin/bash
# The PDF running head and the ePub must name this edition, from .env, and
# never the first edition (issue #121). This check runs without a book build:
# it reads the stylesheet and the ePub templates, and it fills the templates
# the way scripts/build_epub.sh does.

set -e
cd "$(dirname "$0")/.."

fail=0
bad() { echo "FAIL $*"; fail=1; }

# 1. No stylesheet or ePub template names a book. The book text itself can
#    still name the first edition, so chapters/ is out of scope.
if grep -n 'Complete Lojban Language' assets/css/*.css epub/*.s[0-9] epub/*.html; then
  bad "a stylesheet or an ePub template names the first edition"
fi

# 2. The left-hand running head takes the title from the title page.
grep -q 'content: string(booktitle, first);' assets/css/master.css ||
  bad "the left-hand running head of master.css does not use string(booktitle)"
grep -q 'booktitle content()' assets/css/master.css ||
  bad "master.css does not set the string booktitle from the title page"

# 3. The filled templates carry the title and the publisher from .env.
read_var() {
  grep "^$1=" .env | head -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'
}
export TITLE="$(read_var TITLE)"
export LOJBAN_TITLE="$(read_var LOJBAN_TITLE)"
export PUBLISHER="$(read_var PUBLISHER)"
export PUBLISHER_DISCLAIMER="$(read_var PUBLISHER_DISCLAIMER)"
export RELEASEINFO='colojban-test+1234567 | 2000-01-01'
export REVISER="$(read_var REVISER)"
export AUTHOR="John Woldemar Cowan"
[ -n "$TITLE" ] || bad ".env has no TITLE"
[ -n "$PUBLISHER" ] || bad ".env has no PUBLISHER"
[ -n "$REVISER" ] || bad ".env has no REVISER"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/cll-branding.XXXXXX")"
cleanup_tmp() {
  case $tmp in
    "${TMPDIR:-/tmp}"/cll-branding.*)
      scripts/safe-rm-tree.sh --root "$(dirname "$tmp")" "$tmp" ;;
    *) echo "refusing to delete unexpected scratch folder: $tmp" >&2 ;;
  esac
}
trap cleanup_tmp EXIT
# The navigation document is written by the stylesheets. Its title is
# checked by scripts/check_epub_nav.rb during the ePub build (issue #208).
for t in content.opf.s1 cover.html; do
  ruby scripts/epub_branding.rb fill <"epub/$t" >"$tmp/$t"
  if grep -n 'REPLACETITLE\|REPLACEFILEAS\|REPLACEPUBLISHER\|REPLACEREVISER\|REPLACEVERSION' "$tmp/$t"; then
    bad "epub/$t keeps a placeholder after filling"
  fi
  grep -qF "$TITLE" "$tmp/$t" || bad "epub/$t does not name the title from .env"
done
grep -qF "<dc:publisher>$PUBLISHER${PUBLISHER_DISCLAIMER:+ $PUBLISHER_DISCLAIMER}</dc:publisher>" "$tmp/content.opf.s1" ||
  bad "content.opf.s1 does not name the publisher from .env"
grep -qF "<dc:description>$RELEASEINFO</dc:description>" "$tmp/content.opf.s1" ||
  bad "content.opf.s1 does not contain the release information"
# Keep XML escaping independent of shell and sed replacement syntax.
python3 - <<'PY'
import os
import subprocess
import xml.etree.ElementTree as ET

for disclaimer in ('', '(not a Logical Language Group publication)'):
    publisher = 'An unofficial publication & community edition'
    release = r'colojban-test+branch/name&proof<1>\& | 2000-01-01'
    env = {**os.environ, 'PUBLISHER': publisher,
           'PUBLISHER_DISCLAIMER': disclaimer, 'RELEASEINFO': release}
    result = subprocess.run(['ruby', 'scripts/epub_branding.rb', 'fill'],
                            input='<metadata><publisher>REPLACEPUBLISHER</publisher>'
                                  '<description>REPLACEVERSION</description></metadata>',
                            text=True, capture_output=True, check=True, env=env)
    tree = ET.fromstring(result.stdout)
    assert tree.findtext('publisher') == ' '.join(filter(None, (publisher, disclaimer)))
    assert tree.findtext('description') == release
PY
grep -qF "<dc:contributor id=\"reviser\">$REVISER</dc:contributor>" "$tmp/content.opf.s1" ||
  bad "content.opf.s1 does not name the reviser from .env"
if grep -n 'urn:isbn:' "$tmp/content.opf.s1"; then
  bad "content.opf.s1 uses an ISBN, but this edition has none"
fi

# 4. The title page and the cover credit the reviser from .env.
grep -q '^revised by \$reviser$' scripts/merge.sh ||
  bad "scripts/merge.sh does not print \"revised by \$reviser\" on the title page"
grep -q 'reviser=\$(read_var REVISER .env)' scripts/merge.sh ||
  bad "scripts/merge.sh does not read REVISER from .env"

# 5. The generated cover is well-formed SVG and names the title.
ruby scripts/epub_branding.rb cover >"$tmp/cover.svg"
python3 -c 'import sys, xml.dom.minidom; xml.dom.minidom.parse(sys.argv[1])' "$tmp/cover.svg" ||
  bad "the generated cover is not well-formed XML"
grep -qF ">revised by $REVISER<" "$tmp/cover.svg" ||
  bad "the cover does not show \"revised by $REVISER\""
for word in $TITLE; do
  grep -qF ">$word<" "$tmp/cover.svg" || grep -qF " $word<" "$tmp/cover.svg" ||
    grep -qF ">$word " "$tmp/cover.svg" || bad "the cover does not show the word $word of the title"
done

# The private-use code points match the table in chapters/03.xml.
python3 - "$tmp/cover.svg" <<'PYTHON' || bad "the cover does not show the expected Zbalermorna title in Vrude"
import os
import subprocess
import sys
import xml.etree.ElementTree as ET

title, = ET.parse(sys.argv[1]).findall('.//{*}text[@font-family="Vrude"]')
expected = (
    0xED84, 0xEDA1, 0x0020,
    0xED86, 0xEDA0, 0xED90, 0xED97, 0xEDA0, 0x0020,
    0xED96, 0xED90, 0xEDA3, 0xED90, 0xEDA9,
)
assert title.get('{http://www.w3.org/XML/1998/namespace}lang') == 'jbo'
assert tuple(map(ord, title.text)) == expected

def cover(lojban_title):
    return subprocess.run(['ruby', 'scripts/epub_branding.rb', 'cover'],
                          env={**os.environ, 'LOJBAN_TITLE': lojban_title},
                          text=True, capture_output=True)

# Chapter 3 gives these pause and glide rules in its diphthong and
# Zbalermorna sections.
for spelling, encoded in (
    ('do .io .ui', '  '),
    (".i'i", ''),
    ('do io ui', '  '),
    ('ia', ''),
    ('i .i', ' '),
    ('a e u au', '   '),
    ('bau.', ''),
    ("ki'e .u'e", ' '),
):
    rendered = cover(spelling)
    assert rendered.returncode == 0, rendered.stderr
    line, = ET.fromstring(rendered.stdout).findall('.//{*}text[@font-family="Vrude"]')
    assert line.text == encoded, (spelling, line.text, encoded)

for spelling, reason in (
    ('katrinas', 'ending in a consonant'),
    ('.katrinas.', 'ending in a consonant'),
    ('.meiin.', 'ending in a consonant'),
    ('.akut. bu', 'ending in a consonant'),
    ('.akut.bu', 'space between words'),
    ("ki'e.u'e", 'space between words'),
    ("ki'e..u'e", 'space between words'),
    ("akut'", 'apostrophe must be between vowels'),
    (".akut'bu", 'apostrophe must be between vowels'),
    ("'iba", 'apostrophe must be between vowels'),
    ('bau\u200bdo', 'expected a radical'),
    ('kla,ma', 'written commas'),
    ('.ue,in.', 'written commas'),
    ('bio', 'a glide cannot follow'),
    ('buo', 'a glide cannot follow'),
    ("a'ia", 'a glide cannot follow'),
    ('bq', 'expected a radical'),
):
    rejected = cover(spelling)
    assert rejected.returncode != 0, spelling
    assert f'unsupported Zbalermorna cover word: {spelling.split()[0]}' in rejected.stderr
    assert reason in rejected.stderr
    assert 'supports only native words (cmavo, gismu and lujvo)' in rejected.stderr
    assert 'does not detect borrowings' in rejected.stderr
PYTHON

if [ "$fail" = 0 ]; then
  echo "check-edition-branding: the running head and the ePub name \"$TITLE\""
fi
exit $fail
