#!/usr/bin/env python3
"""Paint comparison for the generated cover, the previews, and the README
cover. This is the one implementation: scripts/check-edition-branding.sh
and scripts/test-build-epub.py both call it.

The rule is inverted. Every attribute of every element is compared,
except the short NON_PAINT list below (geometry, text, and structure,
which carry no paint). An attribute in neither list raises an error that
asks for it to be classified here, so a future presentation attribute
cannot slip through unexamined.
"""
import re
import xml.etree.ElementTree as ET

XML_LANG = '{http://www.w3.org/XML/1998/namespace}lang'
XLINK_HREF = '{http://www.w3.org/1999/xlink}href'

# Geometry, text, and structural attributes: they carry no paint.
NON_PAINT = frozenset({
    'width', 'height', 'viewBox', 'version', 'x', 'y', 'x1', 'y1', 'x2',
    'y2', 'cx', 'cy', 'r', 'rx', 'ry', 'points', 'd', 'dx', 'dy',
    'transform', 'pathLength', 'textLength', 'lengthAdjust',
    'font-family', 'font-size', 'font-style', 'font-weight', 'font-stretch',
    'font-variant', 'letter-spacing', 'word-spacing', 'text-anchor',
    'id', 'maskUnits', 'maskContentUnits', 'clipPathUnits', XLINK_HREF,
    'href', XML_LANG, 'lang', 'class', 'tabindex',
})

# Every other attribute name this module knows (the SVG attribute index).
# Compared attributes need no entry here to be compared in bulk, but a
# name outside both lists is unclassified and fails (see _compared).
KNOWN = frozenset({
    'fill', 'fill-opacity', 'fill-rule', 'stroke', 'stroke-opacity',
    'stroke-width', 'stroke-linecap', 'stroke-linejoin',
    'stroke-miterlimit', 'stroke-dasharray', 'stroke-dashoffset',
    'paint-order', 'opacity', 'display', 'visibility', 'color',
    'clip-path', 'clip-rule', 'mask', 'filter', 'style', 'flood-color',
    'flood-opacity', 'stop-color', 'stop-opacity', 'lighting-color',
    'color-interpolation', 'color-interpolation-filters',
    'color-profile', 'color-rendering', 'shape-rendering',
    'text-rendering', 'image-rendering', 'marker', 'marker-start',
    'marker-mid', 'marker-end', 'marker-height', 'marker-width',
    'markerUnits', 'text-decoration', 'text-decoration-color',
    'text-decoration-line', 'text-decoration-style', 'baseline-shift',
    'dominant-baseline', 'alignment-baseline', 'enable-background',
    'glyph-orientation-horizontal', 'glyph-orientation-vertical',
    'kerning', 'writing-mode', 'direction', 'unicode-bidi',
    'overflow', 'cursor', 'pointer-events', 'buffered-rendering',
    'vector-effect', 'mask-type', 'isolation', 'mix-blend-mode',
    'values', 'type', 'in', 'in2', 'result', 'mode', 'stdDeviation',
    'surfaceScale', 'diffuseConstant', 'specularConstant',
    'specularExponent', 'kernelMatrix', 'kernelUnitLength', 'edgeMode',
    'radius', 'scale', 'xChannelSelector', 'yChannelSelector',
    'tableValues', 'slope', 'intercept', 'amplitude', 'exponent',
    'offset', 'order', 'divisor', 'bias', 'targetX', 'targetY',
    'preserveAlpha', 'baseFrequency', 'numOctaves', 'seed', 'stitchTiles',
    'azimuth', 'elevation', 'limitingConeAngle', 'operator', 'k1', 'k2',
    'k3', 'k4', 'viewTarget', 'viewBox', 'refX', 'refY', 'orient',
    'gradientTransform', 'gradientUnits', 'spreadMethod', 'fx', 'fy',
    'fr', 'stop-opacity', 'externalResourcesRequired',
    'preserveAspectRatio', 'zoomAndPan', 'contentScriptType',
    'contentStyleType',
})


def _local(tag):
    return tag.rsplit('}', 1)[-1]


COLOR_ATTRS = frozenset({
    'fill', 'stroke', 'flood-color', 'stop-color', 'lighting-color',
    'color', 'text-decoration-color',
})


def normalize_paint(name, value):
    """Normalize a color value (rgb() percentages to hex, case folded).
    Only color values are touched: references such as url(#mask-0) and
    every other attribute value keep their case."""
    if value is None or name not in COLOR_ATTRS:
        return value
    match = re.fullmatch(
        r'rgb\(\s*([\d.]+)%,\s*([\d.]+)%,\s*([\d.]+)%\s*\)', value.strip())
    if match:
        return '#%02x%02x%02x' % tuple(
            round(float(part) * 255 / 100) for part in match.groups())
    return value.lower()


def _compared(node, drop=()):
    """The compared attributes of one element, as sorted name=value pairs.

    Every attribute not in NON_PAINT is compared. A name in neither list
    is unclassified and must fail, so it gets classified deliberately."""
    pairs = []
    for name, value in node.attrib.items():
        if name in NON_PAINT or name in drop:
            continue
        if name not in KNOWN:
            raise AssertionError(
                f'unclassified attribute {name!r} on <{_local(node.tag)}>: '
                'classify it in scripts/branding_paint.py (NON_PAINT if it '
                'carries no paint, KNOWN if it does)')
        pairs.append((name, value))
    return sorted(pairs)


def _entry(node, drop=()):
    return ' '.join(
        [_local(node.tag),
         *(f'{name}={value}' for name, value in _compared(node, drop))])


def _is_text(node):
    return _local(node.tag) in ('text', 'tspan')


def _title_groups(root):
    return [node for node in root.iter()
            if _local(node.tag) == 'g'
            and any(_is_text(child) for child in node)]


def generated_entries(svg_bytes, mode):
    """Ordered paint entries for a generated cover or preview.

    Text and tspan elements get no entry. Inside the title groups, what
    follows the branding is unrecorded by construction: text content is
    never an attribute here, positions and transforms are NON_PAINT, the
    number of lines and spans changes only how many text elements exist,
    and the stroke width is dropped only from a title group that carries
    a stroke (the English title outline, whose width follows the title
    scale). A title group with no stroke keeps its stroke width compared.
    """
    cover = mode == 'cover'
    root = ET.fromstring(svg_bytes)
    author = None
    if cover:
        groups = [child for child in root if _local(child.tag) == 'g']
        credits = groups[2].findall('.//{*}text')
        if len(credits) != 3:
            raise AssertionError(f'cover credits: {len(credits)} texts')
        author = credits[1]
    outlined = {id(group) for group in _title_groups(root)
                if group.get('stroke') is not None}
    entries = []
    for node in root.iter():
        if _is_text(node):
            extra = {name: value for name, value in node.attrib.items()
                     if name not in NON_PAINT}
            for name in extra:
                if name not in KNOWN:
                    raise AssertionError(
                        f'unclassified attribute {name!r} on '
                        f'<{_local(node.tag)}>: classify it in '
                        'scripts/branding_paint.py')
            expected = {'fill': '#ffffff'} if node is author else {}
            if extra != expected:
                raise AssertionError(
                    f'{mode}: title element carries paint {extra!r}, '
                    f'expected {expected!r}')
            continue
        drop = ('stroke-width',) if id(node) in outlined else ()
        entries.append(_entry(node, drop))
    return entries


def load_snapshot(path):
    sections, current = {}, None
    with open(path, encoding='utf-8') as handle:
        for line in handle.read().splitlines():
            if line.startswith('# ') and not line.startswith('##'):
                current = line[2:].strip()
                sections[current] = []
            elif current is not None and line and not line.startswith('#'):
                sections[current].append(line)
    return sections


def check_generated(svg_bytes, mode, expected_entries):
    actual = generated_entries(svg_bytes, mode)
    if actual != expected_entries:
        for index, (got, want) in enumerate(zip(actual, expected_entries)):
            if got != want:
                raise AssertionError(
                    f'{mode}: paint entry {index} differs:\n'
                    f'  got  {got}\n  want {want}')
        raise AssertionError(
            f'{mode}: paint entries differ in length '
            f'({len(actual)} against {len(expected_entries)})')


def _readme_outline_paths(root):
    """The outlined English title paths, identified by structure: among
    the unfilled stroked paths that are direct children of the root, the
    ones whose transform is shared with no filled root child. (The logo
    paths share their transform with the filled arrow and backdrop
    paths; the title outlines share theirs with nothing filled.) Their
    logo widths play no part in this identification."""
    children = [node for node in root if _local(node.tag) == 'path']
    filled_transforms = {node.get('transform') for node in children
                         if node.get('fill') not in (None, 'none')}
    return [node for node in children
            if node.get('fill') == 'none' and node.get('stroke') is not None
            and node.get('transform') not in filled_transforms]


def readme_entries(svg_bytes):
    """Ordered paint entries for the outlined README cover, plus the
    normalized attributes of its English title outline paths.

    For an outline path, count, path data, positions, transform, and
    stroke width follow the branding and are unrecorded; every other
    attribute is compared, and the stroke must be black."""
    root = ET.fromstring(svg_bytes)
    outlines = {id(node) for node in _readme_outline_paths(root)}
    entries, outline_attrs = [], []
    for node in root.iter():
        if id(node) in outlines:
            pairs = _compared(node, drop=('stroke-width',))
            normalized = tuple(
                (name, normalize_paint(name, value)) for name, value in pairs)
            outline_attrs.append(normalized)
            continue
        pairs = [(name, normalize_paint(name, value))
                 for name, value in _compared(node)]
        entries.append(' '.join(
            [_local(node.tag),
             *(f'{name}={value}' for name, value in pairs)]))
    return entries, outline_attrs


def check_readme(committed_bytes, fresh_bytes):
    committed, committed_outlines = readme_entries(committed_bytes)
    fresh, fresh_outlines = readme_entries(fresh_bytes)
    if committed != fresh:
        for index, (got, want) in enumerate(zip(committed, fresh)):
            if got != want:
                raise AssertionError(
                    f'README cover paint entry {index} differs from a '
                    f'fresh render:\n  committed {got}\n  fresh     {want}')
        raise AssertionError(
            'README cover paint entries differ in length from a fresh '
            f'render ({len(committed)} against {len(fresh)})')
    for label, outlines in (('committed', committed_outlines),
                            ('fresh', fresh_outlines)):
        if not outlines:
            raise AssertionError(f'{label} README cover has no title outline')
        for pairs in outlines:
            stroke = dict(pairs).get('stroke')
            if stroke != '#000000':
                raise AssertionError(
                    f'{label} README title outline stroke is {stroke!r}, '
                    'not black')
    if ({frozenset(pairs) for pairs in committed_outlines}
            != {frozenset(pairs) for pairs in fresh_outlines}):
        raise AssertionError(
            'README title outline attributes differ from a fresh render: '
            f'{committed_outlines!r} against {fresh_outlines!r}')
