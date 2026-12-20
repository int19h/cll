#!/usr/bin/env python3
"""Check a rendered GFM edition folder (issue #560).

Usage: check-gfm.py OUTDIR MANIFEST.json

The cmarkgfm parser is required. Each file is parsed once with raw HTML
enabled (CMARK_OPT_UNSAFE), and the parsed document drives the anchor,
link, image, heading, and line-discipline checks, so markup inside a
code span never counts as a rendered anchor or link. Raw checks cover
UTF-8/LF/final newline, trailing whitespace, bare dollar signs outside
code and recorded inline math, pipe-table widths, the converter's
recorded gloss-table widths with pipes at the same display columns,
label counts from the manifest, and the generated cross-reference
table's order and link targets. A newline or hard break inside a
rendered paragraph, list item, or block quotation fails: the edition
never hard-wraps prose. Exit 1 with one line per failure.
"""
import json
import re
import sys
import unicodedata
from html.parser import HTMLParser
from pathlib import Path

try:
    import cmarkgfm
    from cmarkgfm import Options

    PARSE_OPTIONS = int(Options.CMARK_OPT_UNSAFE)
except ImportError:
    cmarkgfm = None

FAILURES = []
VOID_TAGS = {"br", "img", "hr", "meta", "link", "input"}
BLOCK_TAGS = {"p", "ul", "ol", "table", "pre", "blockquote", "div",
              "h1", "h2", "h3", "h4", "h5", "h6", "section"}
INLINE_MATH_RE = re.compile(r"\$`([^`\n]+)`\$")
# Exhaustive set of TeX control sequences emitted by docbook_to_gfm.rb and
# verified against GitHub's client math renderer. Any other macro (such as
# \operatorname, which GitHub blocks) fails the local build.
ALLOWED_TEX_COMMANDS = frozenset({
    r"\%",
    r"\aleph",
    r"\ast",
    r"\char",
    r"\frac",
    r"\infty",
    r"\mathbin",
    r"\mathrm",
    r"\neq",
    r"\pi",
    r"\pm",
    r"\quad",
    r"\sqrt",
    r"\tan",
    r"\text",
    r"\times",
    r"\varphi",
    r"\vert",
})
TEXT_BOX_FORBIDDEN_RE = re.compile(r"\\(?:text|mathrm)\{([^{}]*)\}")
TEXT_BOX_BAD_CHARS = set("^_$&#~%\\")


def fail(message):
    FAILURES.append(message)


def display_width(text):
    width = 0
    for ch in text:
        if unicodedata.combining(ch):
            continue
        width += 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1
    return width


def slugify(text, seen):
    slug = text.strip().lower()
    slug = "".join(ch for ch in slug if ch.isalnum() or ch in "_- " or unicodedata.category(ch).startswith("L"))
    slug = slug.replace(" ", "-")
    base, suffix = slug, 1
    while slug in seen:
        slug = f"{base}-{suffix}"
        suffix += 1
    seen.add(slug)
    return slug


class Node:
    __slots__ = ("tag", "attrs", "children")

    def __init__(self, tag, attrs):
        self.tag = tag
        self.attrs = attrs
        self.children = []


class TreeParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.root = Node("[document]", {})
        self.stack = [self.root]

    def handle_starttag(self, tag, attrs):
        node = Node(tag, dict(attrs))
        self.stack[-1].children.append(node)
        if tag not in VOID_TAGS:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        self.stack[-1].children.append(Node(tag, dict(attrs)))

    def handle_endtag(self, tag):
        for i in range(len(self.stack) - 1, 0, -1):
            if self.stack[i].tag == tag:
                del self.stack[i:]
                break

    def handle_data(self, data):
        self.stack[-1].children.append(data)


def parse_html(html):
    parser = TreeParser()
    parser.feed(html)
    return parser.root


def find_all(node, tag):
    found = []

    def walk(current):
        for child in current.children:
            if isinstance(child, Node):
                if child.tag == tag:
                    found.append(child)
                walk(child)

    walk(node)
    return found


def text_of(node):
    parts = []

    def walk(current):
        for child in current.children:
            if isinstance(child, str):
                parts.append(child)
            else:
                walk(child)

    walk(node)
    return "".join(parts)


def split_fences(lines):
    state = None
    for index, line in enumerate(lines):
        match = re.match(r"^(`{3,})", line)
        if match:
            marker = match.group(1)
            if state is None:
                state = marker
                yield index, line, True
                continue
            if len(marker) >= len(state):
                state = None
                yield index, line, True
                continue
        yield index, line, state is not None


def tables_in(lines):
    tables, current = [], []
    for index, line, in_fence in split_fences(lines):
        if not in_fence and line.lstrip(" ").startswith("|") and len(line) - len(line.lstrip(" ")) <= 3:
            current.append((index + 1, line))
        else:
            if current:
                tables.append(current)
                current = []
    if current:
        tables.append(current)
    return [t for t in tables if len(t) >= 2 and re.match(r"^\|[\s:|-]+\|$", t[1][1].strip())]


def unescaped_pipes(line):
    return [m.start() for m in re.finditer(r"(?<!\\)\|", line)]


def strip_code_and_math(text, inline_math):
    text = re.sub(r"^(`{3,})[^\n]*\n.*?^\1\s*$", "", text, flags=re.M | re.S)
    valid_inline = [s for s in set(inline_math) if INLINE_MATH_RE.fullmatch(s)]
    for snippet in sorted(valid_inline, key=len, reverse=True):
        text = text.replace(snippet, "")
    out, pos = [], 0
    while True:
        opening = re.search(r"`+", text[pos:])
        if not opening:
            out.append(text[pos:])
            break
        start = pos + opening.start()
        run = opening.group(0)
        closing = text.find(run, start + len(run))
        if closing == -1:
            out.append(text[pos:])
            break
        out.append(text[pos:start])
        pos = closing + len(run)
    return "".join(out)


def check_tex_payload(location, tex):
    if not tex or not tex.strip():
        fail(f"{location}: empty TeX formula")
        return
    depth = 0
    for ch in tex:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth < 0:
                fail(f"{location}: unbalanced '}}' in TeX {tex!r}")
                return
    if depth != 0:
        fail(f"{location}: unbalanced '{{' in TeX {tex!r}")
    for cmd in re.findall(r"\\[A-Za-z]+|\\[^A-Za-z\s]", tex):
        if cmd not in ALLOWED_TEX_COMMANDS:
            fail(f"{location}: TeX command {cmd!r} is not in ALLOWED_TEX_COMMANDS ({tex!r})")
    for bad_char in re.finditer(r"\\char(?!94(?![0-9]))", tex):
        fail(f"{location}: unsupported \\char code at {tex[bad_char.start():bad_char.start() + 12]!r}")
    if re.search(r"(?<!\\)%", tex):
        fail(f"{location}: unescaped '%' comment in TeX ({tex!r})")
    for box in TEXT_BOX_FORBIDDEN_RE.finditer(tex):
        bad = sorted(set(box.group(1)) & TEXT_BOX_BAD_CHARS)
        if bad:
            fail(f"{location}: TeX text box {box.group(0)!r} contains math-only or special character {bad}")


def raw_inline_math_payloads(text):
    """Extract raw $`...`$ payloads outside fenced blocks and non-math code spans."""
    no_fenced = re.sub(r"^(`{3,})[^\n]*\n.*?^\1\s*$", "", text, flags=re.M | re.S)
    payloads = []
    pos = 0
    while pos < len(no_fenced):
        if no_fenced.startswith("$`", pos) and not no_fenced.startswith("$``", pos):
            end = no_fenced.find("`$", pos + 2)
            nl = no_fenced.find("\n", pos + 2)
            if end != -1 and (nl == -1 or end < nl) and "`" not in no_fenced[pos + 2:end]:
                payloads.append(no_fenced[pos + 2:end])
                pos = end + 2
                continue
        opening = re.match(r"`+", no_fenced[pos:])
        if opening:
            run = opening.group(0)
            closing = no_fenced.find(run, pos + len(run))
            if closing != -1:
                pos = closing + len(run)
                continue
        pos += 1
    return payloads


def html_inline_math_payloads(root):
    """Extract $<code>...</code>$ payloads from cmarkgfm's parsed HTML tree."""
    payloads = []

    def walk(node):
        children = node.children
        for idx, child in enumerate(children):
            if (isinstance(child, Node) and child.tag == "code"
                    and idx > 0 and isinstance(children[idx - 1], str) and children[idx - 1].endswith("$")
                    and idx + 1 < len(children) and isinstance(children[idx + 1], str) and children[idx + 1].startswith("$")):
                payloads.append(text_of(child))
            elif isinstance(child, Node) and child.tag != "pre":
                walk(child)

    walk(root)
    return payloads


def inline_chunks(node):
    """Rendered prose of a node, split at block children."""
    chunks = [""]

    def walk(current):
        for child in current.children:
            if isinstance(child, str):
                chunks[-1] += child
            elif child.tag in BLOCK_TAGS or child.tag == "li":
                chunks.append("")
            elif child.tag == "br":
                chunks[-1] += "\x01"
            else:
                walk(child)

    walk(node)
    return chunks


def check_line_discipline(name, root):
    reported = set()
    for para in find_all(root, "p"):
        if find_all(para, "br"):
            fail(f"{name}: hard break (<br>) inside a paragraph")
            reported.add("p-br")
        if "\n" in text_of(para):
            fail(f"{name}: newline inside a rendered paragraph")
            reported.add("p-nl")
    for item in find_all(root, "li"):
        for chunk in inline_chunks(item):
            if "\x01" in chunk:
                fail(f"{name}: hard break (<br>) inside a list item")
                reported.add("li-br")
            stripped = chunk.strip()
            if "\n" in stripped:
                fail(f"{name}: newline inside a rendered list item")
                reported.add("li-nl")
    for quote in find_all(root, "blockquote"):
        if quote in reported:
            continue
        for chunk in inline_chunks(quote):
            stripped = chunk.strip()
            if "\n" in stripped:
                fail(f"{name}: newline inside a rendered block quotation")
                break


def main(argv):
    if len(argv) != 3:
        raise SystemExit("Usage: check-gfm.py OUTDIR MANIFEST.json")
    if cmarkgfm is None:
        print("FAIL check-gfm: the cmarkgfm package is required")
        return 1
    outdir = Path(argv[1])
    manifest = json.loads(Path(argv[2]).read_text(encoding="utf-8"))
    expected_files = [entry["name"] for entry in manifest["files"]]
    texts = {}
    for name in expected_files:
        path = outdir / name
        if not path.is_file():
            fail(f"{name}: missing output file")
            continue
        raw = path.read_bytes()
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError as exc:
            fail(f"{name}: not valid UTF-8 ({exc})")
            continue
        texts[name] = text
        if "\r" in text:
            fail(f"{name}: contains CR")
        if not text.endswith("\n") or text.endswith("\n\n"):
            fail(f"{name}: does not end with exactly one newline")
        for number, line in enumerate(text.split("\n"), 1):
            if line != line.rstrip(" \t"):
                fail(f"{name}:{number}: trailing whitespace")
                break

    # One parse per file, raw HTML enabled.
    documents = {}
    anchors = {}
    parsed_links = {}
    parsed_images = {}
    for name, text in texts.items():
        html = cmarkgfm.github_flavored_markdown_to_html(text, options=PARSE_OPTIONS)
        root = parse_html(html)
        documents[name] = (root, html)
        names = [n.attrs["name"] for n in find_all(root, "a") if n.attrs.get("name")]
        anchors[name] = names
        raw_names = re.findall(r'<a name="([^"]+)"></a>', text)
        if sorted(raw_names) != sorted(names):
            fail(f"{name}: raw anchors do not all render as anchors "
                 f"(raw {len(raw_names)}, parsed {len(names)})")
        for anchor in names:
            if anchor != anchor.lower() or anchor.startswith("user-content-"):
                fail(f"{name}: anchor {anchor!r} is not a bare lowercase name")
        dupes = sorted({a for a in names if names.count(a) > 1})
        if dupes:
            fail(f"{name}: duplicate anchors {dupes}")
        parsed_links[name] = [n.attrs["href"] for n in find_all(root, "a") if n.attrs.get("href")]
        parsed_images[name] = find_all(root, "img")
        headings = [n for tag in ("h1", "h2", "h3", "h4", "h5", "h6") for n in find_all(root, tag)]
        if len(find_all(root, "h1")) != 1:
            fail(f"{name}: has {len(find_all(root, 'h1'))} H1 headings, expected 1")
        # Heading order matters for slug suffixes: walk in document order.
        ordered = []

        def collect(current):
            for child in current.children:
                if isinstance(child, Node):
                    if child.tag in ("h1", "h2", "h3", "h4", "h5", "h6"):
                        ordered.append(child)
                    collect(child)

        collect(root)
        seen = set()
        for heading in ordered:
            slug = slugify(text_of(heading), seen)
            if slug in names:
                fail(f"{name}: heading slug {slug!r} collides with an explicit anchor")
        check_line_discipline(name, root)

    if "reading-key" not in anchors.get("README.md", []):
        fail("README.md: missing the reading-key anchor")
    for name in texts:
        if name == "README.md":
            continue
        if "README.md#reading-key" not in parsed_links.get(name, []):
            fail(f"{name}: header does not link to the reading key")

    # Links and images from the parsed documents.
    for name in texts:
        for href in parsed_links[name]:
            if href.startswith(("http://", "https://", "mailto:")):
                continue
            file_part, _, fragment = href.partition("#")
            dest_file = file_part or name
            if not (outdir / dest_file).is_file():
                fail(f"{name}: link target file {dest_file!r} does not exist")
                continue
            if fragment:
                if fragment != fragment.lower() or fragment.startswith("user-content-"):
                    fail(f"{name}: fragment {fragment!r} is not a bare lowercase name")
                if dest_file.endswith(".md") and anchors.get(dest_file, []).count(fragment) != 1:
                    fail(f"{name}: fragment #{fragment} has no matching anchor in {dest_file}")
        for image in parsed_images[name]:
            src = image.attrs.get("src", "")
            alt = image.attrs.get("alt", "")
            if not alt.strip():
                fail(f"{name}: image {src} has empty alternative text")
            if src.startswith(("http://", "https://")):
                continue
            if not (outdir / src).is_file():
                fail(f"{name}: image target {src!r} does not exist")
                continue
            if src.endswith(".png"):
                from PIL import Image
                try:
                    with Image.open(outdir / src) as handle:
                        handle.verify()
                except Exception as exc:  # a broken PNG is a check failure
                    fail(f"{name}: image {src} does not decode ({exc})")

    # Counts from the manifest.
    for stem, counts in manifest["counts"].items():
        text = texts.get(f"{stem}.md")
        if text is None:
            continue
        examples = [int(m.group(1)) for m in re.finditer(r"^\*\*Example [0-9A-Z]+\.(\d+)\*\*", text, re.M)]
        if len(examples) != counts["examples"]:
            fail(f"{stem}.md: {len(examples)} example labels, expected {counts['examples']}")
        elif examples != list(range(1, len(examples) + 1)):
            fail(f"{stem}.md: example numbers are not 1..{len(examples)} in order")
        tables = [int(m.group(1)) for m in re.finditer(r"^\s*(?:- )?\*\*Table [0-9A-Z]+\.(\d+)\.\*\*", text, re.M)]
        if len(tables) != counts["tables"]:
            fail(f"{stem}.md: {len(tables)} table labels, expected {counts['tables']}")
        elif tables != list(range(1, len(tables) + 1)):
            fail(f"{stem}.md: table numbers are not 1..{len(tables)} in order")
        headings = len(re.findall(r"^#{2,6} ", text, re.M))
        expected = counts["sections"] + counts["bridgeheads"]
        if headings != expected:
            fail(f"{stem}.md: {headings} sub-headings, expected {expected} sections and bridgeheads")

    # Inline/display math delimiters, TeX command allowlist, bare dollars, and stray <br>.
    recorded_inline = manifest.get("inline_math", [])
    bad_recorded = sorted({s for s in recorded_inline if not INLINE_MATH_RE.fullmatch(s)})
    for snippet in bad_recorded[:10]:
        fail(f"manifest.json: inline math {snippet!r} does not use GitHub $`...`$ delimiters")
    raw_inline_total = 0
    for name, text in texts.items():
        for match in re.finditer(r"^```math\n(.*?)\n```\s*$", text, flags=re.M | re.S):
            line_no = text.count("\n", 0, match.start()) + 1
            check_tex_payload(f"{name}:{line_no} (display math)", match.group(1).strip())
        # Detect legacy plain $...$ math before bare-$ stripping so failure messages name the formula.
        no_fenced = re.sub(r"^(`{3,})[^\n]*\n.*?^\1\s*$", "", text, flags=re.M | re.S)
        no_backticks = re.sub(r"\$`[^`\n]+`\$|`+[^`]*`+", "", no_fenced)
        for plain_match in re.finditer(r"\$([^$\n]+)\$", no_backticks):
            check_tex_payload(f"{name} (plain $...$ math)", plain_match.group(1))
        raw_math = raw_inline_math_payloads(text)
        raw_inline_total += len(raw_math)
        for idx, tex in enumerate(raw_math, 1):
            check_tex_payload(f"{name} (inline math #{idx})", tex)
        parsed_math = html_inline_math_payloads(documents[name][0])
        if raw_math != parsed_math:
            fail(f"{name}: parsed $<code>...</code>$ inline math ({len(parsed_math)}) "
                 f"disagrees with raw $`...`$ inline math ({len(raw_math)})")
        stripped = strip_code_and_math(text, recorded_inline)
        if "$" in stripped:
            line = next(l for l in stripped.split("\n") if "$" in l)
            fail(f"{name}: bare '$' outside code or $`...`$ math: {line.strip()[:80]!r}")
        lines = text.split("\n")
        table_lines = {n for table in tables_in(lines) for n, _ in table}
        for index, line in enumerate(lines, 1):
            if "<br>" in line and index not in table_lines:
                fail(f"{name}:{index}: <br> outside a table cell")
                break
    if not bad_recorded and raw_inline_total != len(recorded_inline):
        fail(f"manifest.json: recorded {len(recorded_inline)} inline math spans, "
             f"but raw files contain {raw_inline_total}")

    # Pipe tables: raw widths, and gloss alignment positions.
    file_tables = {name: tables_in(text.split("\n")) for name, text in texts.items()}
    for name, tables in file_tables.items():
        for table in tables:
            widths = {len(unescaped_pipes(line.strip())) - 1 for _, line in table}
            if len(widths) != 1:
                fail(f"{name}:{table[0][0]}: pipe table rows disagree on width {sorted(widths)}")
    alignment_cursor = {}
    for alignment in manifest.get("alignments", []):
        name, width = alignment["file"], alignment["width"]
        lines = texts.get(name, "").split("\n")
        start_at = alignment_cursor.get(name, 0)
        index = next((i for i in range(start_at, len(lines))
                      if lines[i].strip() == alignment["first_row"]), None)
        if index is None:
            fail(f"{name}: recorded gloss table first row not found: {alignment['first_row'][:60]!r}")
            continue
        alignment_cursor[name] = index + 1
        rows = []
        while index < len(lines) and lines[index].lstrip(" ").startswith("|"):
            rows.append(lines[index].strip())
            index += 1
        if len(unescaped_pipes(rows[0])) - 1 != width:
            fail(f"{name}: gloss table width is not {width}: {rows[0][:60]!r}")
            continue
        positions = [[display_width(row[:p]) for p in unescaped_pipes(row)] for row in rows]
        if any(pos != positions[0] for pos in positions):
            fail(f"{name}: gloss table pipes do not line up: {rows[0][:60]!r}")

    # Cross-reference generated table.
    text21 = texts.get("21.md", "")
    rows21 = re.findall(r"^\| `([^`]+)` \| (.+) \|$", text21, re.M)
    if rows21:
        keys = [key for key, _ in rows21]
        if keys != sorted(keys):
            fail("21.md: cross-reference keys are not in ASCII order")
        for key, cell in rows21:
            for shown, fragment in re.findall(r"\[(\d+)\]\(#cll_bnf-(\d+)\)", cell):
                if shown != fragment:
                    fail(f"21.md: cross-reference {key!r} shows {shown} but links rule {fragment}")
    else:
        fail("21.md: generated cross-reference table not found")

    # Parsed tables keep their rows and widths (GFM can silently drop
    # or add cells, so the raw count alone is not enough).
    for name, text in texts.items():
        html = documents[name][1]
        parsed = re.findall(r"<table>(.*?)</table>", html, re.S)
        if len(parsed) != len(file_tables[name]):
            fail(f"{name}: parsed {len(parsed)} tables but the raw file has {len(file_tables[name])}")
            continue
        for raw_table, parsed_table in zip(file_tables[name], parsed):
            parsed_rows = re.findall(r"<tr>(.*?)</tr>", parsed_table, re.S)
            if len(parsed_rows) != len(raw_table) - 1:
                fail(f"{name}:{raw_table[0][0]}: parsed table has {len(parsed_rows)} rows, "
                     f"raw table has {len(raw_table) - 1}")
                continue
            width = len(unescaped_pipes(raw_table[0][1].strip())) - 1
            for row in parsed_rows:
                cells = len(re.findall(r"<t[hd][ />]", row))
                if cells != width:
                    fail(f"{name}:{raw_table[0][0]}: parsed row has {cells} cells, raw width is {width}")
                    break

    for message in FAILURES:
        print(f"FAIL {message}")
    if FAILURES:
        return 1
    print(f"check-gfm: {len(texts)} files OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
