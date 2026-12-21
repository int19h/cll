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
export ZBALERMORNA_TITLE="$(read_var ZBALERMORNA_TITLE)"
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

# Pin the code points of the fixed Zbalermorna cover title (Untitled1 is Drakono),
# and check the baselines and font sizes of the multi-line cover blocks.
python3 - "$tmp/cover.svg" "$TITLE" <<'PYTHON' || bad "the cover does not match the Zbalermorna title or multi-line spacing contract"
import sys
import xml.etree.ElementTree as ET
from collections import Counter

root = ET.parse(sys.argv[1]).getroot()
# The cover names this edition from .env in its <title> element.
title_element = root.find('{*}title')
assert title_element is not None and title_element.text == sys.argv[2], (
    None if title_element is None else title_element.text)
# Pin the cover paints: the green field, the black lower part and logo
# backdrop, and the logo ring and arrow paints. Any paint change in the
# cover drawing fails here, however thin the changed stroke is.
children = list(root)
assert children[1].get('fill') == '#2b6907', children[1].get('fill')
assert children[2].get('fill') == '#000000', children[2].get('fill')
backdrop = [rect.get('fill') for group in root.iter()
            if group.tag.endswith('}g') and group.get('mask')
            for rect in group.findall('{*}rect')]
assert backdrop == ['#000000'] * 4, backdrop
fills = Counter(node.get('fill') for node in root.iter() if node.get('fill') is not None)
assert fills == Counter({'#2b6907': 1, '#000000': 5, '#fff382': 2,
                         '#ffffff': 12, 'none': 16}), fills
ring_paints = Counter((node.get('stroke'), node.get('stroke-width'))
                      for node in root.iter()
                      if node.tag.endswith(('}circle', '}polygon')))
assert ring_paints == Counter({('#0939ca', '20'): 4, ('#3b84fd', '13'): 4,
                                ('#971134', '20'): 4, ('#fc6c92', '13'): 4,
                                ('#4c4c4c', '4'): 6}), ring_paints
groups = [child for child in root if child.tag.endswith('}g')]
assert len(groups) == 4, len(groups)
title, = root.findall('.//{*}text[@font-family="Untitled1"]')
expected = (
    0xED84, 0xEDA1, 0x0020,
    0xED86, 0xEDA0, 0xED90, 0xED97, 0xEDA0, 0x0020,
    0xED96, 0xED90, 0xEDA3, 0xED90, 0xEDA9,
)
assert title.get('{http://www.w3.org/XML/1998/namespace}lang') == 'jbo'
assert tuple(map(ord, title.text)) == expected
english_lines = groups[1].findall('.//{*}text')
assert len(english_lines) >= 1
assert [float(node.get('font-size')) for node in english_lines] == [150.0] * len(english_lines)
assert [float(node.get('y')) for node in english_lines] == [180.0 * i for i in range(len(english_lines))]
credit_lines = groups[2].findall('.//{*}text')
assert [(float(node.get('y')), float(node.get('font-size'))) for node in credit_lines] == [
    (0.0, 80.0), (110.0, 90.0), (230.0, 70.0),
]
PYTHON

# 6. Each social preview is well-formed SVG of the expected size and shows the Zbalermorna title.
for spec in "social:1200:1200:1" "social-640:640:640:1" "social-wide:1280:640:2"; do
  IFS=: read -r mode width height lines <<<"$spec"
  svg="$tmp/$mode.svg"
  ruby scripts/epub_branding.rb "$mode" >"$svg"
  python3 -c 'import sys, xml.dom.minidom; xml.dom.minidom.parse(sys.argv[1])' "$svg" ||
    bad "the generated $mode preview is not well-formed XML"
  python3 - "$svg" "$mode" "$width" "$height" "$lines" "$TITLE" <<'PYTHON' || bad "the $mode preview does not match its SVG contract"
import sys
import xml.etree.ElementTree as ET
from collections import Counter

path, mode, expected_w, expected_h, expected_lines, expected_title = sys.argv[1:]
root = ET.parse(path).getroot()
assert root.tag == '{http://www.w3.org/2000/svg}svg'
assert root.get('width') == expected_w and root.get('height') == expected_h
assert root.get('viewBox') == f'0 0 {expected_w} {expected_h}'
# The preview names this edition from .env in its <title> element.
title_element = root.find('{*}title')
assert title_element is not None and title_element.text == expected_title, (
    None if title_element is None else title_element.text)
# Pin every paint of the preview: the green field, the black lower or left
# part, the black logo backdrop, and the title, ring and arrow paints. Any
# change of paint only inside the preview drawing fails here, even one
# thinner than a rendered pixel.
children = list(root)
assert children[1].get('fill') == '#2b6907', children[1].get('fill')
assert children[2].get('fill') == '#000000', children[2].get('fill')
backdrop = [rect.get('fill') for group in root.iter()
            if group.tag.endswith('}g') and group.get('mask')
            for rect in group.findall('{*}rect')]
assert backdrop == ['#000000'] * 4, backdrop
fills = Counter(node.get('fill') for node in root.iter() if node.get('fill') is not None)
assert fills == Counter({'#2b6907': 1, '#000000': 5, '#fff382': 1,
                         '#ffffff': 10, 'none': 16}), fills
strokes = Counter((node.get('stroke'), node.get('stroke-width'))
                  for node in root.iter() if node.get('stroke') is not None)
assert strokes == Counter({('#0939ca', '20'): 4, ('#3b84fd', '13'): 4,
                           ('#971134', '20'): 4, ('#fc6c92', '13'): 4,
                           ('#4c4c4c', '4'): 6}), strokes
ids = [node.get('id') for node in root.iter() if node.get('id') is not None]
assert len(ids) == len(set(ids)), ids
texts = root.findall('.//{*}text')
assert len(texts) == int(expected_lines), len(texts)
titles = root.findall('.//{*}text[@font-family="Untitled1"]')
assert len(titles) == int(expected_lines)
for node in titles:
    assert node.get('{http://www.w3.org/XML/1998/namespace}lang') == 'jbo'
assert [float(node.get('font-size')) for node in titles] == [147.0] * int(expected_lines)
assert [float(node.get('x')) for node in titles] == [float(expected_w) / 2.0] * int(expected_lines)
if mode == 'social-wide':
    assert [float(node.get('y')) for node in titles] == [0.0, 165.0]
    tspans = titles[0].findall('{*}tspan')
    assert len(tspans) == 1 and float(tspans[0].get('dx')) == -22.05
else:
    assert [float(node.get('y')) for node in titles] == [0.0]
expected = (
    0xED84, 0xEDA1, 0x0020,
    0xED86, 0xEDA0, 0xED90, 0xED97, 0xEDA0, 0x0020,
    0xED96, 0xED90, 0xEDA3, 0xED90, 0xEDA9,
)
joined = ' '.join(''.join(node.itertext()) for node in titles)
assert tuple(map(ord, joined)) == expected
PYTHON
done

# 7. The committed README cover is well-formed outlined SVG with its transparent right strip.
python3 -c 'import sys, xml.dom.minidom; xml.dom.minidom.parse(sys.argv[1])' assets/media/readme-cover.svg ||
  bad "assets/media/readme-cover.svg is not well-formed XML"
python3 - assets/media/readme-cover.svg <<'PYTHON' || bad "assets/media/readme-cover.svg is not an outlined 432x600 README cover"
import pathlib
import sys
import xml.etree.ElementTree as ET

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding='utf-8')
for forbidden in ('Linux Libertine', 'Untitled1', 'Drakono', 'font-family'):
    assert forbidden not in text, forbidden
root = ET.fromstring(text)
assert root.tag == '{http://www.w3.org/2000/svg}svg'
assert root.get('width') == '432' and root.get('height') == '600'
assert root.get('viewBox') == '0 0 1800 2500'
assert root.findall('.//{*}text') == []
# Pin the outlined paints, including the three thin logo borders (the red
# and blue ring outlines and the arrow outline). At 432x600 those borders
# are thinner than the pixel comparison can see, so compare the paint
# values themselves.
import re
from collections import Counter

def paint(value):
    if value is None:
        return None
    match = re.fullmatch(r'rgb\(\s*([\d.]+)%,\s*([\d.]+)%,\s*([\d.]+)%\s*\)', value.strip())
    if match:
        return '#%02x%02x%02x' % tuple(round(float(part) * 255 / 100) for part in match.groups())
    return value.lower()

paints = Counter((paint(node.get('fill')), paint(node.get('stroke')), node.get('stroke-width'))
                 for node in root.iter()
                 if node.get('fill') is not None or node.get('stroke') is not None)
assert paints == Counter({
    ('#000000', None, None): 5, ('#2b6907', None, None): 1,
    ('#fff382', None, None): 3, ('#ffffff', '#4c4c4c', '4'): 6,
    ('#ffffff', None, None): 5, ('none', '#000000', '6.236517'): 4,
    ('none', '#0939ca', '20'): 4, ('none', '#3b84fd', '13'): 4,
    ('none', '#971134', '20'): 4, ('none', '#fc6c92', '13'): 4,
}), paints
PYTHON

if [ "$fail" = 0 ]; then
  echo "check-edition-branding: the running head and the ePub name \"$TITLE\""
fi
exit $fail
