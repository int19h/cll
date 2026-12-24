#!/usr/bin/env python3
"""Trim fonts in the finished EPUB staging directory before it is zipped."""

import argparse
from collections import defaultdict
from importlib.metadata import PackageNotFoundError, distribution
from pathlib import Path
import sys
import unicodedata
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET

INSTALL_HINT = "Run scripts/install-epub-font-tools.sh build/epub-font-tools."


def require_pinned_tools():
    lock = Path(__file__).with_name("epub-font-requirements.txt")
    prefix = Path(sys.prefix).resolve()
    pins = {}
    problems = []
    for line in lock.read_text(encoding="utf-8").splitlines():
        name, expected = line.split()[0].split("==")
        try:
            package = distribution(name)
            installed = package.version
            if not Path(package.locate_file("")).resolve().is_relative_to(prefix):
                problems.append(f"{name} metadata is outside {prefix}.")
        except PackageNotFoundError:
            installed = "missing"
        if installed != expected:
            problems.append(f"{name} {expected} is required (found {installed}).")
        pins[name] = expected
    if problems:
        raise ValueError(" ".join(problems))
    if sys.prefix == sys.base_prefix:
        raise ValueError("Use a virtual environment for the pinned EPUB font tools.")
    return pins


try:
    pins = require_pinned_tools()
    import fontTools
    from fontTools import subset
    from fontTools.ttLib import TTFont, TTLibError, getTableClass
    from fontTools.ttLib.tables.DefaultTable import DefaultTable
    from fontTools.unicodedata import script
    import tinycss2
    import webencodings

    for module in (fontTools, tinycss2, webencodings):
        if not Path(module.__file__).resolve().is_relative_to(Path(sys.prefix).resolve()):
            raise ValueError(f"{module.__name__} loads outside {sys.prefix}: {module.__file__}")
        expected = pins[module.__name__.lower()]
        if getattr(module, "__version__", expected) != expected:
            raise ValueError(f"{module.__name__} {expected} is required (imported {module.__version__}).")

    # FontTools loads table readers lazily. Check the ones the Noto subsets use.
    for tag in ("BASE", "CFF ", "GPOS", "GSUB", "VORG"):
        if getTableClass(tag) is DefaultTable:
            raise ImportError(f"FontTools cannot load the {tag.strip()} table.")
except (ImportError, OSError, ValueError) as error:
    raise SystemExit(f"EPUB fonts: {error} {INSTALL_HINT}") from None


FONT_EXTENSIONS = {".otf", ".ttf", ".woff", ".woff2"}
CJK_FONTS = {
    "ko": Path("assets/fonts/noto-cjk-korean-serif.otf"),
    "zh": Path("assets/fonts/noto-cjk-simplified-chinese-serif.otf"),
}
CRISA = Path("assets/fonts/crisa-cll.otf")
XML_LANG = "{http://www.w3.org/XML/1998/namespace}lang"


def css_declarations(rules, context=""):
    for rule in rules:
        if rule.type == "declaration":
            yield context, rule
        elif rule.type in {"at-rule", "qualified-rule"} and rule.content is not None:
            child_context = rule.lower_at_keyword if rule.type == "at-rule" else ""
            yield from css_declarations(tinycss2.parse_blocks_contents(rule.content), child_context)


def font_urls(tokens):
    for token in tokens:
        if token.type == "url":
            yield token.value
        elif token.type == "function" and token.lower_name == "url":
            arguments = [arg for arg in token.arguments if arg.type not in {"whitespace", "comment"}]
            if len(arguments) == 1 and arguments[0].type == "string":
                yield arguments[0].value


COUNTER_STRINGS = {"symbols", "additive-symbols", "prefix", "suffix", "negative", "pad"}
LIST_MARKS = {"disc": "•", "circle": "◦", "square": "▪", "decimal": "0123456789."}


def collect_css_text(tokens, text, attrs, counter_symbols=False):
    for token in tokens:
        if token.type == "string" or (counter_symbols and token.type == "ident"):
            add_text(text, token.value)
        elif token.type == "ident" and token.lower_value in {"open-quote", "close-quote"}:
            text.update("\"'«»‹›‘’‚‛“”„‟「」『』《》〈〉")
        elif token.type == "function":
            name = token.lower_name
            if name == "attr":
                attr = next((arg for arg in token.arguments if arg.type not in {"whitespace", "comment"}), None)
                if attr is not None and attr.type == "ident":
                    attrs.add(attr.value)
            if name in {"counter", "counters", "target-counter", "target-counters"}:
                text.update("0123456789")
            # Target URLs do not render. Separators and fallback symbols can.
            if name not in {"url", "target-counter", "target-counters", "target-text"}:
                collect_css_text(token.arguments, text, attrs, name == "symbols")
            elif name == "target-counters":
                for arg in token.arguments:
                    if arg.type == "string":
                        add_text(text, arg.value)


def add_text(text, value):
    text.update(value)
    text.update(unicodedata.normalize("NFC", value))
    text.update(unicodedata.normalize("NFD", value))


def collect_text(element, by_language, language=""):
    tag = element.tag.rsplit("}", 1)[-1]
    if tag in ("style", "script"):
        return
    language = element.get(XML_LANG, element.get("lang", language)).lower().split("-")[0]
    text = by_language[language]
    values = [element.text, element.get("alt"), element.get("title")]
    for child in element:
        collect_text(child, by_language, language)
        values.append(child.tail)
    for value in filter(None, values):
        add_text(text, value)


def package_inputs(root):
    references = set()
    by_language = defaultdict(set)
    generated = by_language[""]
    attrs = set()
    documents = []

    def read_css(css, location):
        for context, declaration in css_declarations(tinycss2.parse_blocks_contents(css)):
            name = declaration.lower_name
            if context == "font-face" and name == "src":
                for url in font_urls(declaration.value):
                    parts = urlsplit(url)
                    if not parts.path or parts.scheme or parts.netloc:
                        continue
                    path = (location.parent / unquote(parts.path)).resolve()
                    if path.is_relative_to(root):
                        references.add(path.relative_to(root))
            elif name in {"content", "quotes", "string-set"} or name.startswith("--"):
                collect_css_text(declaration.value, generated, attrs)
            elif name in {"list-style", "list-style-type"}:
                collect_css_text(declaration.value, generated, attrs)
                for token in declaration.value:
                    if token.type == "ident":
                        generated.update(LIST_MARKS.get(token.lower_value, ""))
            elif context == "counter-style" and name in COUNTER_STRINGS:
                collect_css_text(declaration.value, generated, attrs, counter_symbols=True)

    for path in sorted(root.rglob("*")):
        if path.suffix == ".css":
            read_css(path.read_text(encoding="utf-8"), path)
        elif path.suffix in (".html", ".xhtml"):
            document = ET.parse(path).getroot()
            documents.append(document)
            collect_text(document, by_language)
            for element in document.iter():
                if element.tag.rsplit("}", 1)[-1] == "style":
                    read_css(element.text or "", path)
                if css := element.get("style"):
                    read_css(css, path)
    if attrs:
        for document in documents:
            for element in document.iter():
                for name in attrs & element.attrib.keys():
                    add_text(generated, element.attrib[name])
    return references, by_language


def baseline_coordinates(font):
    if "BASE" not in font:
        return ()
    table = font["BASE"].table
    return tuple(
        (axis_name, tuple(axis.BaseTagList.BaselineTag), tuple(
            (row.BaseScriptTag, row.BaseScript.BaseValues.DefaultIndex,
             tuple(coord.Coordinate for coord in row.BaseScript.BaseValues.BaseCoord))
            for row in axis.BaseScriptList.BaseScriptRecord if row.BaseScript.BaseValues
        ))
        for axis_name in ("HorizAxis", "VertAxis")
        if (axis := getattr(table, axis_name)) is not None and axis.BaseTagList is not None
    )


def variation_mappings(font, points):
    return {
        (base, selector): glyph
        for table in font["cmap"].tables if table.format == 14
        for selector, mappings in table.uvsDict.items() if selector in points
        for base, glyph in mappings if base in points
    }


LAYOUT_TABLES = {"BASE", "GDEF", "GPOS", "GSUB", "VORG", "hhea", "hmtx", "vhea", "vmtx"}


def require_glyphs(path, expected, cmap):
    missing = sorted(expected - cmap.keys())
    if missing:
        points = " ".join(f"U+{point:04X}" for point in missing)
        raise ValueError(f"{path}: missing glyphs for {points}")


def process(package, source, check=False):
    references, by_language = package_inputs(package)
    files = {
        path.relative_to(package) for path in package.rglob("*")
        if path.is_file() and path.suffix.lower() in FONT_EXTENSIONS
    }
    if missing := references - files:
        raise ValueError("Missing fonts referenced by CSS: " + ", ".join(map(str, sorted(missing))))
    unused = files - references
    if check and unused:
        raise ValueError("Fonts without a CSS reference: " + ", ".join(map(str, sorted(unused))))
    for path in unused:
        (package / path).unlink()

    # Use a conservative union for fallback, punctuation, and Latin text inside
    # CJK examples. Language and script identify mandatory glyphs independently
    # of the CSS selectors used to style those examples.
    text = set().union(*by_language.values())
    for char in tuple(text):
        text.update(char.upper())
        text.update(char.lower())
    points = set(map(ord, text))
    required = defaultdict(set)
    for language, path in CJK_FONTS.items():
        scripts = {"Hani", "Hang"} if language == "ko" else {"Hani", "Bopo"}
        required[path].update(ord(char) for char in by_language[language] if script(char) in scripts)
    required[CRISA].update(point for point in points if 0xED80 <= point <= 0xEDBF)
    # The dotted circle for bare Zbalermorna marks must come from Crisa CLL
    # itself, never from a fallback font (issue #617).
    required[CRISA].update(point for point in points if point == 0x25CC)

    for path in sorted(references | {path for path, chars in required.items() if chars}):
        if path not in references:
            raise ValueError(f"{path}: text needs this font, but CSS does not reference it")
        output = package / path
        with TTFont(source / path, recalcTimestamp=False) as original:
            cmap = original.getBestCmap()
            expected = (points & cmap.keys()) | required[path]
            require_glyphs(path, expected, cmap)
            cjk = path in CJK_FONTS.values()
            if cjk:
                tables = LAYOUT_TABLES.intersection(original.keys())
                baselines = baseline_coordinates(original)
                variations = variation_mappings(original, points)
            if cjk and not check:
                options = subset.Options()
                options.layout_features = ["*"]
                options.name_IDs = ["*"]
                options.name_languages = ["*"]
                options.name_legacy = True
                cutter = subset.Subsetter(options=options)
                # FontTools keeps format 14 mappings when it receives both
                # the base characters and the requested selectors.
                variation_points = {point for pair in variations for point in pair}
                cutter.populate(unicodes=expected | variation_points)
                cutter.subset(original)
                original.save(output)
        with TTFont(output) as packaged:
            require_glyphs(path, expected, packaged.getBestCmap())
            if cjk:
                if missing := tables.difference(packaged.keys()):
                    raise ValueError(f"{path}: missing layout tables: {', '.join(sorted(missing))}")
                if baseline_coordinates(packaged) != baselines:
                    raise ValueError(f"{path}: changed baseline coordinates")
                if variation_mappings(packaged, points) != variations:
                    raise ValueError(f"{path}: changed Unicode variation mappings")


def main():
    if sys.argv[1:] == ["--check-tools"]:
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path)
    parser.add_argument("source", type=Path, help="source tree with the full fonts")
    parser.add_argument("--check", action="store_true", help="check an existing package without changes")
    args = parser.parse_args()
    try:
        process(args.package.resolve(), args.source.resolve(), args.check)
    except (OSError, ValueError, ET.ParseError, TTLibError) as error:
        parser.exit(1, f"EPUB fonts: {error}\n")


if __name__ == "__main__":
    main()
