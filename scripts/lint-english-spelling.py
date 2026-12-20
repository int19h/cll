#!/usr/bin/env python3
"""Check English spelling in DocBook prose and index text (issue #518).

Scope:
  - Checks English prose and English index text across chapter XML files.
  - Skips Lojban text, examples (<example>, <interlinear-gloss>, etc., while
    still checking any <indexterm> anchored inside an example), code/verbatim
    elements, mathematical markup, phonetic/orthographic notation roles,
    Chapter 21 formal grammar rule lists, and non-English xml:lang subtrees.
  - Uses GNU Aspell (en_US) plus a sorted allow list
    (scripts/english-spelling-allowlist.txt) for Lojban terms, grammatical
    categories, linguistic coinage, and proper names in English prose.
  - Also flags word-splitting markup errors that turn apostrophes into curly
    quotes or detach plural/contraction suffixes across whitespace.

Usage:
    python3 scripts/lint-english-spelling.py [--allowlist PATH] [--check-unused] chapters/*.xml
"""
import argparse
import html.entities
from pathlib import Path
import re
import subprocess
import sys
from xml.parsers import expat

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_ALLOWLIST = Path(__file__).resolve().parent / 'english-spelling-allowlist.txt'

ENTITY_FILES = sorted(ROOT.glob('dtd/*.ent')) + sorted(ROOT.glob('xml/*.ent'))
ENTITIES = '\n'.join(
    match.group(0)
    for path in ENTITY_FILES
    for match in re.finditer(
        r'<!ENTITY\s+([A-Za-z][\w.-]*)\s+"([^"]*)"\s*>',
        path.read_text(encoding='utf-8'),
    )
)
DOCTYPE_PREFIX = '<!DOCTYPE chapter [\n' + ENTITIES + '\n]>\n'
DOCTYPE_PREFIX_LINES = DOCTYPE_PREFIX.count('\n')

ENTITY_DECL_RE = re.compile(r'<!ENTITY\s+([A-Za-z_:][-.:\w]*)\s')
UNDECLARED_ENTITY_RE = re.compile(r'&(?!amp;|lt;|gt;|quot;|apos;|#)([A-Za-z_:][-.:\w]*);')
DECLARED_ENTITIES = set(ENTITY_DECL_RE.findall(ENTITIES))

# Example containers whose body text is excluded, while descendant <indexterm>
# elements remain checked.
SKIP_EXAMPLE_CONTAINERS = {
    'example',
    'interlinear-gloss',
    'interlinear-gloss-itemized',
    'lojbanization',
    'lujvo-making',
    'pronunciation',
}

# Elements whose text is never English prose (Lojban, code, math, metadata).
SKIP_ALWAYS_ELEMENTS = {
    # Lojban and linguistic notation
    'jbo',
    'jbophrase',
    'valsi',
    'cmevla',
    'rafsi',
    'rafsi-group',
    'cmavo',
    'gismu',
    'lujvo',
    'veljvo',
    'selmaho',
    'letteral',
    'diphthong',
    'morphology',
    'pseudo-cmavo',
    'compound-cmavo',
    'elidable',
    'sumti',
    'selbri',
    'ipa',
    'place',
    'modal-place',
    'score',
    # Code, verbatim, and formal grammar templates
    'code',
    'literal',
    'programlisting',
    'screen',
    'synopsis',
    'computeroutput',
    'userinput',
    'command',
    'markup',
    'filename',
    'literallayout',
    'grammar-template',
    # Math and non-text elements
    'dbmath',
    'dbinlinemath',
    'mmlmath',
    'mmlinlinemath',
    'math',
    'mfrac',
    'mi',
    'mn',
    'mo',
    'mrow',
    'msqrt',
    'msup',
    'equation',
    'informalequation',
    'inlineequation',
    'mathphrase',
    'superscript',
    'subscript',
    'anchor',
    'imagedata',
    'imageobject',
    'colgroup',
}

SKIP_ROLES = {
    'IPA',
    'X-SAMPA',
    'cited-form',
    'zbalermorna',
    'hangul',
    'logical-vowel',
    'display-none',
    'text-diagram',
}

# Chapter 21 formal grammar rule lists (PEG, EBNF, cross-reference table).
GRAMMAR_RULE_SECTIONS = {
    'section-peg-grammar',
    'section-EBNF',
    'section-cross-reference',
}

# Inline elements that can carry an attached English inflection (such as
# <valsi>zei</valsi>s or <msup>b</msup>th) in surrounding prose.
INLINE_PLACEHOLDER_ELEMENTS = {
    'jbo',
    'jbophrase',
    'valsi',
    'cmevla',
    'rafsi',
    'rafsi-group',
    'cmavo',
    'gismu',
    'lujvo',
    'veljvo',
    'selmaho',
    'letteral',
    'diphthong',
    'morphology',
    'pseudo-cmavo',
    'compound-cmavo',
    'place',
    'modal-place',
    'xref',
    'dbinlinemath',
    'mmlinlinemath',
    'math',
    'msup',
    'superscript',
    'subscript',
    'code',
    'literal',
    'phrase',
}

BLOCK_BOUNDARY_ELEMENTS = {
    'para',
    'simpara',
    'title',
    'bridgehead',
    'td',
    'th',
    'entry',
    'row',
    'tr',
    'listitem',
    'member',
    'term',
    'primary',
    'secondary',
    'tertiary',
    'see',
    'seealso',
    'description',
    'attitudinal-scale',
    'footnote',
    'blockquote',
    'textobject',
}

LINE_BREAK_ELEMENTS = {'sbr', 'br'}

PLACEHOLDER = '\uFFFC'
QUOTE_OPEN = '\uFFFD'
QUOTE_CLOSE = '\uFFFE'

WORD_RE = re.compile(r"[^\W\d_]+(?:['\u2019][^\W\d_]+)*", re.UNICODE)

# Skip URLs, email addresses, bare domain/file names, tokens containing digits
# (such as 4th, 1980s, or place labels c1/xa1), and underscore code identifiers.
NON_PROSE_TOKEN_RE = re.compile(
    r'https?://\S+'
    r'|\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b'
    r'|\b(?:[A-Za-z0-9-]+\.)+(?:org|com|net|edu|gov|io|app|js|peg|xml|html|pdf|epub)\b'
    r'|\b[^\W_]*\d[^\W_]*\b'
    r'|\b\w+_\w+\b',
    re.IGNORECASE | re.UNICODE,
)

# Fixed Latin phrase and productive English affixes when explicitly hyphenated
# or cited as quoted affixes (so bare 'de', 'th', 'un', 'im', etc. stay checked).
FIXED_PHRASE_RE = re.compile(
    r'\bde\s+facto\b'
    r'|' + QUOTE_OPEN + r'(?:-(?:dom|ity|ly|ness|ng|th|thly)|(?:il|im|in|un)-|ng|th)' + QUOTE_CLOSE +
    r'|\b(?:mis|pre|tri|un)-(?=[^\W\d_]{2,})'
    r'|-(?:dom|ity|ly|ness|ng|th|thly)\b'
    r'|\((?:ly|s)\)'
    r'|(?<=[\]\)])(?:th|thly)\b',
    re.UNICODE,
)

ATTACHED_PLACEHOLDER_RE = re.compile(
    r'[' + PLACEHOLDER + QUOTE_CLOSE + r'](?:[\'\u2019]?s|th|thly)?\b'
    r'|[' + PLACEHOLDER + QUOTE_OPEN + QUOTE_CLOSE + r']',
    re.UNICODE,
)

MIDWORD_QUOTE_OPEN_RE = re.compile(r'[^\W\d_]' + QUOTE_OPEN, re.UNICODE)
MIDWORD_QUOTE_CLOSE_RE = re.compile(QUOTE_CLOSE + r'(?!s\b)[^\W\d_]', re.UNICODE)
MIDWORD_LITERAL_QUOTE_RE = re.compile(r'"[^\W\d_]+"(?!s\b)[^\W\d_]', re.UNICODE)
DETACHED_SUFFIX_RE = re.compile(
    r'[' + PLACEHOLDER + QUOTE_CLOSE + r'](?:[ \t]+|[ \t]*\r?\n[ \t]+)'
    r"(s|['\u2019](?:s|t|d|ll|m|re|ve))\b(?!['\u2019\w-])",
    re.UNICODE,
)


def is_english_lang(lang):
    return lang == 'en' or lang.startswith('en-')


def load_allowlist(path):
    """Load and validate a strictly sorted, duplicate-free allow list."""
    errors = []
    entries = []
    seen = set()
    prev_word = None
    prev_line = 0

    for lineno, raw_line in enumerate(Path(path).read_text(encoding='utf-8').splitlines(), 1):
        if not raw_line or raw_line.startswith('#'):
            continue
        stripped = raw_line.strip()
        if not stripped or stripped != raw_line:
            errors.append(f'{path}:{lineno}: allowlist line has leading or trailing whitespace')
            continue
        if any(ch.isspace() for ch in stripped):
            errors.append(f'{path}:{lineno}: allowlist entry {stripped!r} contains whitespace')
            continue
        if stripped in seen:
            errors.append(f'{path}:{lineno}: duplicate allowlist entry {stripped!r}')
            continue
        if prev_word is not None and stripped < prev_word:
            errors.append(
                f'{path}:{lineno}: allowlist out of sorted order '
                f'({stripped!r} appears after {prev_word!r} at line {prev_line})'
            )
        seen.add(stripped)
        entries.append(stripped)
        prev_word = stripped
        prev_line = lineno

    exact = set(entries)
    lower = {entry for entry in entries if entry == entry.lower()}
    return exact, lower, errors


def match_allowlist(word, allow_exact, allow_lower):
    """Return the matched allowlist entry if word is permitted, else None."""
    candidates = [word]
    if len(word) > 3 and (word.endswith("'s") or word.endswith('\u2019s')):
        candidates.append(word[:-2])

    for cand in candidates:
        if cand in allow_exact:
            return cand
        low = cand.lower()
        if low in allow_lower and (
            cand.isupper() or (cand[0].isupper() and cand[1:] == cand[1:].lower())
        ):
            return low
    return None


def resolve_extra_entities(raw):
    local_declared = DECLARED_ENTITIES | set(ENTITY_DECL_RE.findall(raw))

    def repl(match):
        name = match.group(1)
        if name in local_declared:
            return match.group(0)
        cp = html.entities.name2codepoint.get(name)
        if cp is not None:
            ch = chr(cp)
            if ch not in ('<', '>', '&'):
                return ch
        return '_'

    return UNDECLARED_ENTITY_RE.sub(repl, raw)


def parse_xml_tree(raw, path):
    """Parse an XML chapter string with Expat, recording 1-based source lines."""
    removed_lines = 0
    decl_match = re.match(r'\A<\?xml.*?\?>', raw, re.DOTALL)
    if decl_match:
        removed_lines = decl_match.group(0).count('\n')
        raw = raw[decl_match.end():]

    has_doctype = bool(re.match(r'\A\s*<!DOCTYPE\b', raw))
    prefix = '' if has_doctype else DOCTYPE_PREFIX
    line_offset = (0 if has_doctype else DOCTYPE_PREFIX_LINES) - removed_lines

    prepared = resolve_extra_entities(raw)
    root_children = []
    stack = [{'tag': '__root__', 'attrs': {}, 'line': 1, 'children': root_children}]

    parser = expat.ParserCreate()
    parser.UseForeignDTD(False)

    def start(name, attrs):
        local = name.split(':')[-1]
        line = parser.CurrentLineNumber - line_offset
        node = {'tag': local, 'attrs': dict(attrs), 'line': line, 'children': []}
        stack[-1]['children'].append(node)
        stack.append(node)

    def end(_name):
        stack.pop()

    def data(value):
        line = parser.CurrentLineNumber - line_offset
        stack[-1]['children'].append((line, value))

    parser.StartElementHandler = start
    parser.EndElementHandler = end
    parser.CharacterDataHandler = data
    parser.Parse(prefix + prepared, True)
    return root_children


def has_descendant_lang(node):
    for child in node['children']:
        if isinstance(child, dict):
            if 'xml:lang' in child['attrs'] or 'lang' in child['attrs'] or has_descendant_lang(child):
                return True
    return False


def extract_english_stream(raw, path):
    """Extract a line-mapped character stream of English prose and index text."""
    root_children = parse_xml_tree(raw, path)
    chunks = []

    def walk(
        node,
        lang='en',
        in_example=False,
        index_type=None,
        in_grammar_21=False,
        in_textobject=False,
        skip=False,
    ):
        tag = node['tag']
        attrs = node['attrs']
        roles = set(attrs.get('role', '').split())
        xid = attrs.get('xml:id') or attrs.get('id') or ''
        node_lang = attrs.get('xml:lang') or attrs.get('lang')

        if xid in GRAMMAR_RULE_SECTIONS:
            in_grammar_21 = True
        if tag == 'textobject':
            in_textobject = True

        # Index terms are checked even when anchored inside <example>.
        if tag == 'indexterm':
            in_example = False
            index_type = attrs.get('type', 'general')
            if node_lang:
                lang = node_lang
        elif index_type == 'lojban-word' and tag in ('primary', 'see', 'seealso'):
            if node_lang:
                lang = node_lang
            elif has_descendant_lang(node):
                lang = 'en'
            else:
                lang = 'jbo'
        elif index_type == 'lojban-word' and tag in ('secondary', 'tertiary'):
            lang = node_lang or 'en'
        elif node_lang:
            lang = node_lang

        if tag in SKIP_EXAMPLE_CONTAINERS:
            in_example = True

        now_skip = (
            skip
            or (tag in SKIP_ALWAYS_ELEMENTS)
            or bool(roles & SKIP_ROLES)
            or (in_grammar_21 and tag == 'variablelist')
        )

        if now_skip:
            if (
                not skip
                and not in_example
                and is_english_lang(lang)
                and tag in INLINE_PLACEHOLDER_ELEMENTS
            ):
                chunks.append((node['line'], PLACEHOLDER))
            # Descend into skipped containers only if they could hold an <indexterm>;
            # example containers use in_example rather than now_skip, so returning is safe.
            return

        if tag == 'quote':
            if not in_example and is_english_lang(lang):
                chunks.append((node['line'], QUOTE_OPEN))
        elif tag in BLOCK_BOUNDARY_ELEMENTS:
            chunks.append((node['line'], '\n\n'))
        elif tag in LINE_BREAK_ELEMENTS:
            chunks.append((node['line'], '\n'))

        for child in node['children']:
            if isinstance(child, tuple):
                cline, ctext = child
                if not in_example and is_english_lang(lang):
                    if in_textobject and '"' in ctext:
                        # Plain-text <textobject> descriptions cannot carry inline
                        # Lojban markup; quoted captions transcribe verbatim image text.
                        ctext = re.sub(
                            r'"[^"\n]+"',
                            lambda m: QUOTE_OPEN + (' ' * (len(m.group(0)) - 2)) + QUOTE_CLOSE,
                            ctext,
                        )
                    chunks.append((cline, ctext))
            else:
                walk(
                    child,
                    lang=lang,
                    in_example=in_example,
                    index_type=index_type,
                    in_grammar_21=in_grammar_21,
                    in_textobject=in_textobject,
                    skip=now_skip,
                )

        if tag == 'quote':
            if not in_example and is_english_lang(lang):
                chunks.append((node['line'], QUOTE_CLOSE))
        elif tag in BLOCK_BOUNDARY_ELEMENTS:
            chunks.append((node['line'], '\n\n'))

    for top in root_children:
        if isinstance(top, dict):
            walk(top)

    chars = []
    lines = []
    for base_line, text in chunks:
        cur_line = base_line
        for ch in text:
            chars.append(ch)
            lines.append(cur_line)
            if ch == '\n':
                cur_line += 1
    # Note: synthetic '\n\n' chunks must not shift subsequent chunk base_lines,
    # because each chunk carries its own Expat base_line. Reset synthetic newlines:
    chars = []
    lines = []
    for base_line, text in chunks:
        is_synthetic = text in ('\n', '\n\n')
        cur_line = base_line
        for ch in text:
            chars.append(ch)
            lines.append(cur_line)
            if ch == '\n' and not is_synthetic:
                cur_line += 1

    return ''.join(chars), lines


def run_aspell(words):
    """Return the set of words rejected by GNU Aspell (en_US)."""
    if not words:
        return set()
    try:
        proc = subprocess.run(
            [
                'aspell',
                '--lang=en_US',
                '--encoding=utf-8',
                '--mode=none',
                '--dont-run-together',
                'list',
            ],
            input='\n'.join(sorted(words)) + '\n',
            text=True,
            capture_output=True,
            check=False,
        )
    except FileNotFoundError as exc:
        raise RuntimeError('aspell executable not found; install aspell and aspell-en') from exc
    if proc.returncode != 0:
        raise RuntimeError(f'aspell failed (exit {proc.returncode}): {proc.stderr.strip()}')
    return {line.strip() for line in proc.stdout.splitlines() if line.strip()}


def check_files(paths, allowlist_path=DEFAULT_ALLOWLIST, check_unused=False):
    """Check XML files and return (errors, used_allowlist_entries)."""
    allow_exact, allow_lower, errors = load_allowlist(allowlist_path)
    used_allow = set()
    occurrences = []  # (path, line, word)
    structural = []   # (path, line, message)

    for path in paths:
        raw = Path(path).read_text(encoding='utf-8')
        try:
            full, line_map = extract_english_stream(raw, path)
        except expat.ExpatError as exc:
            errors.append(f'{path}: XML parse failed: {exc}')
            continue

        for match in MIDWORD_QUOTE_OPEN_RE.finditer(full):
            structural.append((str(path), line_map[match.start()], 'mid-word <quote>'))
        for match in MIDWORD_QUOTE_CLOSE_RE.finditer(full):
            structural.append((str(path), line_map[match.start()], 'mid-word </quote>'))
        for match in MIDWORD_LITERAL_QUOTE_RE.finditer(full):
            structural.append(
                (str(path), line_map[match.start()], f'mid-word quote in {match.group(0)!r}')
            )
        for match in DETACHED_SUFFIX_RE.finditer(full):
            structural.append(
                (
                    str(path),
                    line_map[match.start(1)],
                    f'detached suffix {match.group(1)!r} after inline element',
                )
            )

        cleaned = NON_PROSE_TOKEN_RE.sub(lambda m: ' ' * len(m.group(0)), full)
        cleaned = FIXED_PHRASE_RE.sub(lambda m: ' ' * len(m.group(0)), cleaned)
        cleaned = ATTACHED_PLACEHOLDER_RE.sub(lambda m: ' ' * len(m.group(0)), cleaned)

        for match in WORD_RE.finditer(cleaned):
            word = match.group(0)
            occurrences.append((str(path), line_map[match.start()], word))

    # Filter out words already covered by the allow list before querying aspell,
    # while also querying aspell so we know which allowlist entries are actually needed.
    unique_words = {word for _, _, word in occurrences}
    aspell_queries = set(unique_words)
    possessive_stems = {}
    for word in unique_words:
        if len(word) > 3 and (word.endswith("'s") or word.endswith('\u2019s')):
            stem = word[:-2]
            possessive_stems[word] = stem
            aspell_queries.add(stem)

    aspell_rejected = run_aspell(aspell_queries)

    def known_to_aspell(word):
        if word not in aspell_rejected:
            return True
        stem = possessive_stems.get(word)
        return stem is not None and stem not in aspell_rejected

    unknown_by_file = []
    for path, line, word in occurrences:
        if known_to_aspell(word):
            continue
        matched = match_allowlist(word, allow_exact, allow_lower)
        if matched is not None:
            used_allow.add(matched)
            continue
        unknown_by_file.append((path, line, f'unknown word {word!r}'))

    combined = sorted(structural + unknown_by_file, key=lambda item: (item[0], item[1], item[2]))
    for path, line, msg in combined:
        errors.append(f'{path}:{line}: {msg}')

    if check_unused:
        unused = sorted(allow_exact - used_allow)
        for entry in unused:
            errors.append(f'{allowlist_path}: unused allowlist entry {entry!r}')

    return errors, used_allow


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        '--allowlist',
        type=Path,
        default=DEFAULT_ALLOWLIST,
        help='path to sorted allow list file',
    )
    parser.add_argument(
        '--check-unused',
        action='store_true',
        help='report allowlist entries not needed by the given files',
    )
    parser.add_argument('files', nargs='+', help='DocBook chapter XML files to check')
    args = parser.parse_args(argv)

    try:
        errors, _ = check_files(
            args.files, allowlist_path=args.allowlist, check_unused=args.check_unused
        )
    except RuntimeError as exc:
        print(f'error: {exc}', file=sys.stderr)
        return 1

    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        print(
            f'Found {len(errors)} English spelling issue(s) across {len(args.files)} file(s).',
            file=sys.stderr,
        )
        return 1

    print(f'English spelling passes in {len(args.files)} chapter file(s).')
    return 0


if __name__ == '__main__':
    sys.exit(main())
