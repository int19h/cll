#!/usr/bin/env python3
"""Trim fonts in the finished EPUB staging directory before it is zipped."""

import argparse
from collections import defaultdict
from pathlib import Path
import unicodedata
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET

from fontTools import subset
from fontTools.ttLib import TTFont, TTLibError
from fontTools.unicodedata import script
import tinycss2


FONT_EXTENSIONS = {".otf", ".ttf", ".woff", ".woff2"}
CJK_FONTS = {
    "ko": Path("assets/fonts/noto-cjk-korean-serif.otf"),
    "zh": Path("assets/fonts/noto-cjk-simplified-chinese-serif.otf"),
}
CRISA = Path("assets/fonts/crisa-regular.otf")
XML_LANG = "{http://www.w3.org/XML/1998/namespace}lang"


def font_urls(rules):
    for rule in rules:
        if rule.type != "at-rule" or rule.content is None:
            continue
        if rule.lower_at_keyword != "font-face":
            yield from font_urls(tinycss2.parse_rule_list(rule.content))
            continue
        for declaration in tinycss2.parse_declaration_list(rule.content):
            if declaration.type != "declaration" or declaration.lower_name != "src":
                continue
            for token in declaration.value:
                if token.type == "url":
                    yield token.value
                elif token.type == "function" and token.lower_name == "url":
                    arguments = [arg for arg in token.arguments if arg.type != "whitespace"]
                    if len(arguments) == 1 and arguments[0].type == "string":
                        yield arguments[0].value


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
        text.update(value)
        text.update(unicodedata.normalize("NFC", value))
        text.update(unicodedata.normalize("NFD", value))


def package_inputs(root):
    references = set()
    by_language = defaultdict(set)

    def read_stylesheet(css, location):
        for url in font_urls(tinycss2.parse_stylesheet(css)):
            parts = urlsplit(url)
            if not parts.path or parts.scheme or parts.netloc:
                continue
            path = (location.parent / unquote(parts.path)).resolve()
            if path.is_relative_to(root):
                references.add(path.relative_to(root))

    for path in sorted(root.rglob("*")):
        if path.suffix == ".css":
            read_stylesheet(path.read_text(encoding="utf-8"), path)
        elif path.suffix in (".html", ".xhtml"):
            document = ET.parse(path).getroot()
            collect_text(document, by_language)
            for style in document.findall(".//{*}style"):
                read_stylesheet(style.text or "", path)
    return references, by_language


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

    for path in sorted(references | {path for path, chars in required.items() if chars}):
        if path not in references:
            raise ValueError(f"{path}: text needs this font, but CSS does not reference it")
        output = package / path
        with TTFont(source / path, recalcTimestamp=False) as original:
            cmap = original.getBestCmap()
            expected = (points & cmap.keys()) | required[path]
            require_glyphs(path, expected, cmap)
            if not check and path in CJK_FONTS.values():
                options = subset.Options()
                options.layout_features = ["*"]
                options.name_IDs = ["*"]
                options.name_languages = ["*"]
                options.name_legacy = True
                cutter = subset.Subsetter(options=options)
                cutter.populate(unicodes=expected)
                cutter.subset(original)
                original.save(output)
        with TTFont(output) as packaged:
            require_glyphs(path, expected, packaged.getBestCmap())


def main():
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
