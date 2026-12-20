#!/usr/bin/env python3
"""Check a rendered GFM edition folder (issue #560).

Usage: check-gfm.py OUTDIR MANIFEST.json

Checks links and fragments against explicit anchors, duplicate or
mixed-case anchor names, heading-slug collisions, one H1 per file,
example/table label counts from the manifest, UTF-8/LF/final newline,
no trailing whitespace, no bare dollar signs outside code and recorded
inline math, no <br> outside table cells, consistent raw pipe-table
widths, the converter's recorded gloss-table widths with pipes at the
same display columns, and the generated cross-reference table's order
and link targets. When the cmarkgfm package is importable it also
parses every file and checks that no pipe table loses or gains rows.
Exit 1 with one line per failure.
"""
import json
import re
import sys
import unicodedata
from pathlib import Path

try:
    import cmarkgfm
    from cmarkgfm import Options
except ImportError:
    cmarkgfm = None

FAILURES = []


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


def heading_text(line):
    text = re.sub(r"^#{1,6}\s+", "", line)
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"<[^>]+>", "", text)
    return text.replace("*", "").replace("_", "").replace("`", "").strip()


def split_fences(lines):
    """Yield (index, line, in_fence)."""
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
    """Raw pipe tables outside fences: lists of (lineno, line)."""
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
    # Fenced blocks first.
    text = re.sub(r"^(`{3,})[^\n]*\n.*?^\1\s*$", "", text, flags=re.M | re.S)
    for snippet in sorted(set(inline_math), key=len, reverse=True):
        text = text.replace(snippet, "")
    # Code spans: a run of backticks, content, the same run.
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


def main(argv):
    if len(argv) != 3:
        raise SystemExit("Usage: check-gfm.py OUTDIR MANIFEST.json")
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

    anchors = {}
    for name, text in texts.items():
        names = re.findall(r'<a name="([^"]+)"></a>', text)
        anchors[name] = names
        for anchor in names:
            if anchor != anchor.lower() or anchor.startswith("user-content-"):
                fail(f"{name}: anchor {anchor!r} is not a bare lowercase name")
        dupes = sorted({a for a in names if names.count(a) > 1})
        if dupes:
            fail(f"{name}: duplicate anchors {dupes}")
        lines = text.split("\n")
        prose = [(i + 1, l) for i, l, fenced in split_fences(lines) if not fenced]
        h1s = [l for _, l in prose if re.match(r"^# ", l)]
        if len(h1s) != 1:
            fail(f"{name}: has {len(h1s)} H1 headings, expected 1")
        seen = set()
        for _, line in prose:
            if re.match(r"^#{1,6} ", line):
                slug = slugify(heading_text(line), seen)
                if slug in names:
                    fail(f"{name}: heading slug {slug!r} collides with an explicit anchor")

    if "reading-key" not in anchors.get("README.md", []):
        fail("README.md: missing the reading-key anchor")
    for name, text in texts.items():
        if name == "README.md":
            continue
        if "[Reading key](README.md#reading-key)" not in "\n".join(text.split("\n")[:8]):
            fail(f"{name}: header does not link to the reading key")

    # Links and images.
    link_re = re.compile(r"!?\[([^\]]*)\]\(([^)\s]+)\)")
    img_re = re.compile(r'<img src="([^"]+)" height="28" alt="([^"]*)">')
    for name, text in texts.items():
        targets = [(m.group(2), m.group(1), m.group(0).startswith("!")) for m in link_re.finditer(text)]
        targets += [(m.group(1), m.group(2), True) for m in img_re.finditer(text)]
        for target, label, is_image in targets:
            if target.startswith(("http://", "https://", "mailto:")):
                continue
            if is_image and not label.strip():
                fail(f"{name}: image {target} has empty alternative text")
            file_part, _, fragment = target.partition("#")
            dest_file = file_part or name
            if not (outdir / dest_file).is_file():
                fail(f"{name}: link target file {dest_file!r} does not exist")
                continue
            if is_image and dest_file.endswith(".png"):
                from PIL import Image
                try:
                    with Image.open(outdir / dest_file) as image:
                        image.verify()
                except Exception as exc:  # a broken PNG is a check failure
                    fail(f"{name}: image {dest_file} does not decode ({exc})")
            if fragment:
                if fragment != fragment.lower() or fragment.startswith("user-content-"):
                    fail(f"{name}: fragment {fragment!r} is not a bare lowercase name")
                if dest_file.endswith(".md") and anchors.get(dest_file, []).count(fragment) != 1:
                    fail(f"{name}: fragment #{fragment} has no matching anchor in {dest_file}")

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

    # Bare dollars and stray <br>.
    for name, text in texts.items():
        stripped = strip_code_and_math(text, manifest.get("inline_math", []))
        if "$" in stripped:
            line = next(l for l in stripped.split("\n") if "$" in l)
            fail(f"{name}: bare '$' outside code or math: {line.strip()[:80]!r}")
        lines = text.split("\n")
        table_lines = {n for table in tables_in(lines) for n, _ in table}
        for index, line in enumerate(lines, 1):
            if "<br>" in line and index not in table_lines:
                fail(f"{name}:{index}: <br> outside a table cell")
                break

    # Pipe tables: raw widths, and gloss alignment positions.
    file_tables = {name: tables_in(text.split("\n")) for name, text in texts.items()}
    for name, tables in file_tables.items():
        for table in tables:
            widths = {len(unescaped_pipes(line)) - 1 for _, line in table}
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
    if cmarkgfm is not None:
        for name, text in texts.items():
            html = cmarkgfm.github_flavored_markdown_to_html(
                text, options=Options.UNSAFE.value if hasattr(Options, "UNSAFE") else 0)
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
    else:
        print("check-gfm: cmarkgfm is not importable; parsed-table checks skipped", file=sys.stderr)

    for message in FAILURES:
        print(f"FAIL {message}")
    if FAILURES:
        return 1
    print(f"check-gfm: {len(texts)} files OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
