#!/usr/bin/env python3
"""Write the start page, the page of past versions and the version pages.

  site_pages.py site <site-dir> <latest> <versions.tsv> [releases.json]
      Write index.html, versions/index.html and <version>/index.html of
      every version. <latest> is the version on the start page, or empty.
      A line of <versions.tsv> holds a version, its formats, the date of
      its tag (or nothing), and "listed" for a published final release or
      nothing. The newest version comes first.

  site_pages.py archive <version-dir> <version> <formats> [previous]
      Write <version-dir>/index.html, the copy for the HTML archive, and
      <version-dir>/theme.js, its theme script.
      <previous> is the version that diff_from_previous compares with.

The start page and the version page are one page with one template
(pages/index.html). VersionParts writes everything that they share, so a
change reaches both.

gen-site-index.sh and gen-version-page.sh call this script. They set
REPO_URL, OG_IMAGE_URL (site only) and the values of site-pages-lib.sh
in the environment.
"""

from dataclasses import dataclass
from pathlib import Path
import html
import json
import os
import re
import sys

TEMPLATES = Path(__file__).resolve().parent.parent / "pages"
REPO_URL = os.environ["REPO_URL"]
OG_IMAGE_URL = os.environ.get("OG_IMAGE_URL", "")
TITLE = os.environ["TITLE"]
AUTHOR = os.environ["AUTHOR"]
REVISER = os.environ["REVISER"]
PUBLISHER = os.environ["PUBLISHER"]
FORMAT_FILES = dict(
    line.split("\t") for line in os.environ["SITE_FORMAT_FILES"].splitlines())

MONTHS = [
    "", "January", "February", "March", "April", "May", "June",
    "July", "August", "September", "October", "November", "December",
]
FACES = ("LinLibertine_R.otf", "LinLibertine_RI.otf", "LinLibertine_RB.otf")

ARROW_RIGHT = '<svg class="sign" viewBox="0 0 24 24" aria-hidden="true"><path d="M4 12h15M13 6l6 6-6 6"/></svg>'
ARROW_OUT = '<svg class="sign" viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6h9v9M18 6 6 18"/></svg>'
ARROW_DOWN = '<svg class="sign" viewBox="0 0 24 24" aria-hidden="true"><path d="M12 4v11M7 11l5 5 5-5M5 20h14"/></svg>'


def esc(text: str) -> str:
    return html.escape(text, quote=True)


def non_empty(path: Path) -> bool:
    return path.is_file() and path.stat().st_size > 0


def format_date(iso_date: str) -> str:
    if not iso_date:
        return ""
    year, month, day = iso_date.split("-")
    return f"{MONTHS[int(month)]} {int(day)}, {year}"


def format_size(num_bytes: int) -> str:
    if num_bytes < 1000:
        return f"{num_bytes}&nbsp;B"
    for unit, label in ((1_000, "KB"), (1_000_000, "MB"), (1_000_000_000, "GB")):
        val = num_bytes / unit
        if round(val, 1) < 10:
            return f"{val:.1f}&nbsp;{label}"
        if round(val) < 1000:
            return f"{round(val)}&nbsp;{label}"
    return f"{num_bytes / 1_000_000_000:.1f}&nbsp;GB"


def fill(template: str, values: dict) -> str:
    """Fill in {{NAME}}. A value of None removes the line of its name."""
    text = (TEMPLATES / template).read_text(encoding="utf-8")
    for name, value in values.items():
        if value is None:
            text = text.replace("{{" + name + "}}\n", "")
    return re.sub(r"\{\{([A-Z_]+)\}\}", lambda match: values[match[1]], text)


def preview_tags(title: str, description: str) -> str:
    """The link preview of a served page. An empty OG_IMAGE_URL leaves out
    the picture; twitter:card stays summary either way."""
    image = f'<meta property="og:image" content="{esc(OG_IMAGE_URL)}">\n' if OG_IMAGE_URL else ""
    return (
        f'<meta property="og:title" content="{esc(title)}">\n'
        f'<meta property="og:description" content="{esc(description)}">\n'
        f'<meta property="og:site_name" content="{esc(TITLE)}">\n'
        '<meta property="og:type" content="website">\n'
        f"{image}"
        '<meta name="twitter:card" content="summary">'
    )


@dataclass(frozen=True)
class Version:
    name: str
    folder: Path
    formats: frozenset
    previous: str = ""       # the version that diff_from_previous compares with
    iso_date: str = ""       # the date of the release tag
    archive_bytes: int = 0   # the size of the HTML archive, 0 if not known

    def file(self, fmt: str) -> str:
        return FORMAT_FILES[fmt].replace("{version}", self.name)

    def has_file(self, fmt: str) -> bool:
        return fmt in self.formats and non_empty(self.folder / self.file(fmt))

    def file_size(self, fmt: str) -> str:
        return format_size((self.folder / self.file(fmt)).stat().st_size)

    def has_form(self, form: str) -> bool:
        return "html" in self.formats and non_empty(self.folder / form / "index.html")

    @property
    def has_sections(self) -> bool:
        return self.has_form("xhtml_section_chunks")

    @property
    def has_single(self) -> bool:
        return self.has_form("xhtml_no_chunks")

    @property
    def online(self) -> str:
        """The start of the online book, relative to the version folder."""
        return (
            "xhtml_section_chunks/index.html" if self.has_sections else
            "xhtml_no_chunks/index.html" if self.has_single else
            ""
        )

    def since(self, *number: int) -> bool:
        """True from a version on. A prerelease counts as its final release."""
        return tuple(int(part) for part in self.name.split("-")[0].split(".")) >= number

    @property
    def release_url(self) -> str:
        return f"{REPO_URL}/releases/tag/v{esc(self.name)}"


def cover(image: str, href: str, label: str) -> str:
    img = (
        f'      <img src="{image}" width="800" height="1250" alt="The cover of the book: '
        'the title in Zbalermorna and in English on green, and the Lojban logo on black">'
    )
    if not href:
        return f'    <div class="cover">\n{img}\n    </div>'
    return f'    <a class="cover" href="{href}" aria-label="{label}" title="{label}">\n{img}\n    </a>'


def tile(href: str, name: str, sign: str, purpose: str, size: str = "", first: bool = False) -> str:
    lines = [
        f'        <a class="tile{" first" if first else ""}" href="{href}">',
        f'          <span class="name">{name}</span>',
        f"          {sign}",
    ]
    if purpose:
        lines.append(f'          <span class="for">{purpose}</span>')
    if size:
        lines.append(f'          <span class="size">{size}</span>')
    return "\n".join(lines + ["        </a>"])


def file_item(href: str, label: str, note: str, size: str = "") -> str:
    size_html = f' <span class="size">{size}</span>' if size else ""
    return (
        f'          <li><span class="what"><a href="{href}">{label}</a> '
        f'<span class="note">{note}</span></span>{size_html}</li>'
    )


def format_section(kind: str, name: str, lead: str, items: list) -> str:
    return (
        '    <section class="format">\n'
        f'      <h3><span class="kind">{kind}</span> {name}</h3>\n'
        '      <div class="body">\n'
        f"        <p>{lead}</p>\n"
        '        <ul class="files">\n'
        + "\n".join(items) + "\n"
        "        </ul>\n"
        "      </div>\n"
        "    </section>"
    )


class VersionParts:
    """The parts of a page about one version: the cover, the buttons, "The
    formats in detail" and "What changed".

    base: the version folder relative to the page, such as "1.5.0/".
    archive: write the parts for the copy in the HTML archive. The reader
    of that copy already has the archive on disk, so it says nothing about
    the network and does not offer the archive.
    """

    def __init__(self, version: Version, base: str, archive: bool = False):
        self.version = version
        self.base = base
        self.archive = archive
        # The theme selector, word cards and offline reading of the online
        # book, and the pop-up glossary and wrapping examples of the ePub,
        # arrived in 1.5.0. Earlier versions do not promise them.
        self.modern = version.since(1, 5, 0)

    def file_href(self, fmt: str) -> str:
        return self.base + esc(self.version.file(fmt))

    def cover(self, image: str, fallback: str = "") -> str:
        """The cover, linked to the online book, or else to <fallback>."""
        v = self.version
        if v.online:
            label = f"Read version {esc(v.name)}" + ("" if self.archive else " online")
            return cover(image, self.base + v.online, label)
        return cover(image, fallback, f"Version {esc(v.name)}")

    def buttons(self) -> list:
        v = self.version
        parts = []

        read_tiles = []
        if v.online:
            features = "with a night mode and word pop-ups" if self.modern else ""
            if self.archive:
                name, purpose = "Read in the browser", features
            else:
                name = "Read online"
                purpose = "in your browser" + (f", {features}" if features else "")
            read_tiles.append(tile(self.base + v.online, name, ARROW_RIGHT, purpose, first=True))
        if "markdown" in v.formats:
            read_tiles.append(tile(
                f"{REPO_URL}/tree/markdown/v{esc(v.name)}", "Markdown", ARROW_OUT, "read it on GitHub"))
        if read_tiles:
            parts.append('      <h2 class="kicker" id="read">Read</h2>')
            parts.append(self.tiles("tiles" if len(read_tiles) >= 2 else "tiles one", read_tiles))

        download_tiles = [
            tile(self.file_href(fmt), name, ARROW_DOWN, purpose, v.file_size(fmt))
            for fmt, name, purpose in (
                ("pdf", "PDF", "for print and for PDF viewers"),
                ("epub", "ePub", "for Apple Books, Google Play Books and most other apps"),
                ("epub-ruby", "ePub",
                 "glosses over words in most examples, preferred on Kindle and in KOReader"),
            )
            if v.has_file(fmt)
        ]
        if download_tiles:
            heading = "Other formats" if self.archive else "Download"
            parts.append(f'      <h2 class="kicker" id="download">{heading}</h2>')
            parts.append(self.tiles(
                ("tiles one", "tiles two", "tiles")[len(download_tiles) - 1], download_tiles))
        return parts

    @staticmethod
    def tiles(class_name: str, tiles: list) -> str:
        inner = "\n".join(tiles)
        return f'      <div class="{class_name}">\n{inner}\n      </div>'

    def main_body(self) -> str:
        parts = [
            '  <h2 id="formats">The formats in detail</h2>\n'
            '  <p class="lead">Every format holds the whole book. Each release keeps the files that it had on the day of its publication.</p>'
        ]
        sections = [
            section for section in
            (self.online_section(), self.epub_section(), self.pdf_section(), self.markdown_section())
            if section
        ]
        if sections:
            parts.append('  <div class="formats">\n' + "\n\n".join(sections) + "\n  </div>")
        parts.append(
            '  <p class="lead" style="margin-top:1rem">Each format has known limits. '
            f'The <a href="{REPO_URL}#reading-formats">Reading formats</a> section of the README lists them, '
            "with the apps and devices that were tested.</p>"
        )
        parts.append(self.changes())
        return "\n\n".join(parts) + "\n"

    def online_section(self) -> str:
        v = self.version
        if not v.online:
            return ""
        lead = "The book as web pages."
        if self.modern:
            lead += (
                " A bar at the top opens the contents and sets the theme: "
                "Automatic, Light or Dark. A linked Lojban word shows a card with its glossary definition."
            )
            if not self.archive:
                lead += (
                    " After the first visit, with data saver off, the browser keeps a copy of the form that you opened, "
                    "so that form also opens with no network."
                )
        items = []
        if v.has_sections:
            items.append(file_item(
                f"{self.base}xhtml_section_chunks/index.html", "Section by section",
                "One page for each section. Recorded examples have a listen button."))
        if v.has_single:
            note = "The whole book on one page."
            if not self.archive:
                megabytes = 21 if v.since(1, 3, 6) else 18
                note += f" The first visit downloads about {megabytes}&nbsp;MB."
            items.append(file_item(f"{self.base}xhtml_no_chunks/index.html", "Single page", note))
        if not self.archive:
            name = esc(v.file("html"))
            items.append(file_item(
                f"{REPO_URL}/releases/download/v{esc(v.name)}/{name}", f"<code>{name}</code>",
                "Both forms to read from disk, with the recordings and the comparison pages.",
                format_size(v.archive_bytes) if v.archive_bytes else ""))
        return format_section("In the browser", "Online book", lead, items)

    def download_item(self, fmt: str, note: str) -> str:
        return file_item(
            self.file_href(fmt), f"<code>{esc(self.version.file(fmt))}</code>", note,
            self.version.file_size(fmt))

    def epub_section(self) -> str:
        v = self.version
        present = [fmt for fmt in ("epub", "epub-ruby", "epub-tables") if v.has_file(fmt)]
        if not present:
            return ""
        lead = (
            "An EPUB 3 book for e-book apps and e-readers. The settings of the app control the "
            "text size and the theme. "
        )
        note = "For Apple Books, Google Play Books and most other apps. "
        if self.modern:
            lead += (
                "A linked Lojban word opens its glossary definition, in a pop-up in "
                "Apple Books, Google Play Books and Kindle."
            )
            note += "A long example wraps onto more lines, and most examples keep each gloss under its word."
        else:
            lead += "A linked Lojban word is an ordinary link to its glossary definition."
            note += (
                "Most examples keep each gloss under its word in tables that do not wrap, "
                "so a long example can be wider than the page."
            )
        if len(present) > 1:
            lead += " The files differ only in the examples with word-by-word glosses."
        # With no other ePub in the release, there is nothing to compare.
        try_it = {
            3: " Try it if the other two files do not show the examples well in your app.",
            2: " Try it if the other file does not show the examples well in your app.",
        }.get(len(present), "")
        notes = {
            "epub": note,
            "epub-ruby":
                "In most examples, each gloss stands over its word, and the words wrap like text. "
                "Some examples keep one table for each printed line. "
                "Preferred on Kindle and in KOReader.",
            "epub-tables":
                "Each printed line of an example is a plain table of its own. "
                f"Preferred on Kindle, which shrinks a wide table and can show it at full size.{try_it}",
        }
        return format_section(
            "E-book", "ePub", lead, [self.download_item(fmt, notes[fmt]) for fmt in present])

    def pdf_section(self) -> str:
        notes = {
            "pdf": "The main PDF, made by Prince.",
            "pdf-weasyprint":
                "A second rendering of the same text, made by WeasyPrint. "
                "Its lines and pages break in other places, so its page numbers differ.",
        }
        items = [
            self.download_item(fmt, note) for fmt, note in notes.items() if self.version.has_file(fmt)]
        if not items:
            return ""
        return format_section(
            "Print", "PDF",
            "For print and for PDF viewers, on a page of 159 × 240&nbsp;mm. "
            "The contents, the indexes and the cross-references give page numbers, "
            "and a bookmark outline follows the chapters and sections.",
            items)

    def markdown_section(self) -> str:
        v = self.version
        if "markdown" not in v.formats:
            return ""
        return format_section(
            "On GitHub", "Markdown",
            "The book as GitHub Flavored Markdown: one file for each chapter and appendix, "
            "with the glossary, both indexes and the pictures. GitHub shows the files as formatted pages, "
            "and the plain files also read well in a terminal.",
            [
                file_item(f"{REPO_URL}/tree/markdown/v{esc(v.name)}", "Browse on GitHub",
                          f"The Markdown edition of version {esc(v.name)}."),
                file_item(f"{REPO_URL}/archive/refs/tags/markdown/v{esc(v.name)}.zip", "Download as a zip file",
                          "The same files, packed by GitHub."),
            ])

    def changes(self) -> str:
        v = self.version
        items = []
        for folder, label, what in (
            ("diff_from_previous", f"Compared with version {esc(v.previous)}", "the previous release"),
            ("diff_from_official", "Compared with CLL 1.1", "the official book"),
            ("diff_from_uncll", "Compared with unCLL 1.2.16", "an earlier community version"),
        ):
            # The oldest version has a copy of diff_from_uncll in place of a
            # comparison with a previous version.
            if folder == "diff_from_previous" and not v.previous:
                continue
            if "html" not in v.formats or not non_empty(v.folder / folder / "difference.html"):
                continue
            markers = (
                f' <span class="note">(<a href="{self.base}{folder}/difference_prefixed.html">with text markers</a>)</span>'
                if non_empty(v.folder / folder / "difference_prefixed.html") else ""
            )
            items.append(
                f'    <li><a href="{self.base}{folder}/difference.html">{label}</a>, {what}{markers}</li>')
        lead = (
            '  <p class="lead">The comparison pages show the whole book with the changes marked in place.</p>\n'
            if items else ""
        )
        items.append(
            f'    <li><a href="{v.release_url}">Release notes for version {esc(v.name)}</a> on GitHub</li>')
        return (
            '  <h2 id="changes">What changed</h2>\n'
            + lead
            + '  <ul class="plain">\n'
            + "\n".join(items)
            + "\n  </ul>"
        )

    def license_line(self) -> str:
        return license_line(
            f"{self.base}xhtml_section_chunks/section-copyright.html" if self.version.has_sections else "")


def license_line(href: str) -> str:
    name = f'<a href="{href}">Boring legalities</a>' if href else "Boring legalities"
    return f"    <p>Section 1.8 of the book, {name}, gives the license of the text.</p>"


def template_text(name: str) -> str:
    return (TEMPLATES / name).read_text(encoding="utf-8")


def inline_script(code: str) -> str:
    return f"<script>\n{code}</script>"


def archive_theme_script() -> str:
    """The theme code of the archive copy, for one file in the head: the
    stored choice applies before the first paint, and the menu starts when
    the page is parsed."""
    return (
        template_text("theme-head.js")
        + "\ndocument.addEventListener('DOMContentLoaded', () => {\n"
        + template_text("theme.js")
        + "});\n"
    )


def shared_values() -> dict:
    return {
        "THEME_HEAD": inline_script(template_text("theme-head.js")),
        "TITLE": esc(TITLE),
        "PUBLISHER": esc(PUBLISHER),
        "REPO_URL": esc(REPO_URL),
    }


def start_page(latest) -> str:
    description = (
        "A new edition of The Complete Lojban Language, the reference grammar of Lojban, "
        "brought up to date with the language as people speak and write it today. "
        "Read it online, or download it as a PDF or an ePub."
    )
    actions = [
        '      <p class="about">A new edition of <i>The Complete Lojban Language</i>, '
        "the reference grammar of Lojban, brought up to date with the language as people speak and write it today.</p>"
    ]
    if latest:
        parts = VersionParts(latest, f"{esc(latest.name)}/")
        cover_html = parts.cover("cover.png", fallback=parts.base)
        actions.append(
            f'      <p class="release"><b>Version {esc(latest.name)}</b> '
            f'<a href="{latest.release_url}">What is new in this version</a></p>')
        actions += parts.buttons()
        main_body = parts.main_body()
        license_html = parts.license_line()
    else:
        cover_html = cover("cover.png", "", "")
        actions.append('      <p class="release">No final releases are available.</p>')
        main_body = ""
        license_html = license_line("")
    return fill("index.html", shared_values() | {
        "PAGE_TITLE": esc(TITLE),
        "DESCRIPTION": esc(description),
        "PREVIEW_TAGS": preview_tags(TITLE, description),
        "STYLE": '<link rel="stylesheet" href="site.css">',
        "SCRIPT": '<script src="theme.js"></script>',
        "BAR_LINKS": '    <a href="versions/">Past versions</a>',
        "FOOT_LINKS": '      <a href="versions/">Past versions</a>',
        "SOURCE_URL": esc(REPO_URL),
        "SOURCE_LABEL": "Source on GitHub",
        "COVER": cover_html,
        "TITLES":
            '      <p class="lojban" lang="jbo">le cabna jbobau</p>\n'
            f"      <h1>{esc(TITLE)}</h1>\n"
            f'      <p class="credits">by {esc(AUTHOR)}, revised by {esc(REVISER)}</p>',
        "ACTIONS": "\n\n".join(actions),
        "MAIN_BODY": main_body,
        "LICENSE_LINE": license_html,
    })


def version_description(version: Version) -> str:
    """The description names only what the version has."""
    files = []
    if any(version.has_file(fmt) for fmt in ("pdf", "pdf-weasyprint")):
        files.append("a PDF")
    if any(version.has_file(fmt) for fmt in ("epub", "epub-ruby", "epub-tables")):
        files.append("an ePub")
    ways = []
    if version.online:
        ways.append("read it online")
    if files:
        ways.append(f"download it as {' or '.join(files)}")
    offer = ", or ".join(ways)
    return (
        f"Version {version.name} of a new edition of The Complete Lojban Language, "
        "the reference grammar of Lojban."
        + (f" {offer[0].upper()}{offer[1:]}." if offer else "")
    )


def inline_style(folder: Path) -> str:
    """The stylesheet of the site with the fonts of the version's own online
    book. Without those files, the text uses the next serif font."""
    css = (TEMPLATES / "site.css").read_text(encoding="utf-8")
    fonts = "xhtml_section_chunks/assets/fonts/linux-libertine"
    if all(non_empty(folder / fonts / face) for face in FACES):
        css = css.replace("{{FONT_DIR}}", fonts)
    else:
        css = re.sub(r"@font-face \{.*?\n\}\n", "", css, flags=re.DOTALL)
    return css + (TEMPLATES / "version.css").read_text(encoding="utf-8")


def prerelease_label(name: str) -> str:
    """" (release candidate)" for 1.3.6-rc1, and nothing for a final version."""
    _, dash, suffix = name.partition("-")
    if not dash:
        return ""
    return " (release candidate)" if suffix.startswith("rc") else " (prerelease)"


def version_page(version: Version, archive: bool, newest: bool = False) -> str:
    """The page of one version. The archive copy opens from disk, so it has
    no link out of the version folder and nothing about the deployed site."""
    parts = VersionParts(version, "", archive)
    name = esc(version.name)
    page_title = f"{TITLE}, version {version.name}"
    description = version_description(version)
    # The tag can be missing when the archive is built, so only the served
    # page gives the date.
    date = "" if archive else format_date(version.iso_date)
    release = (
        '      <p class="release">'
        + (f"<span>{date}</span> " if date else "")
        + f'<a href="{version.release_url}">What is new in this version</a></p>'
    )
    bar_links = ['    <a href="../versions/">Past versions</a>']
    if not newest:
        bar_links.insert(0, '    <a href="../">Newest version</a>')
    book = esc(TITLE) if archive else f'<a href="../">{esc(TITLE)}</a>'
    values = shared_values()
    script = inline_script(template_text("theme.js"))
    if archive:
        # From disk, Chromium often gives an empty localStorage to a page
        # that first reads it in an inline script. A script file is reliable.
        values["THEME_HEAD"] = '<script src="theme.js"></script>'
        script = None
    return fill("index.html", values | {
        "PAGE_TITLE": esc(page_title),
        "DESCRIPTION": esc(description),
        "PREVIEW_TAGS": None if archive else preview_tags(page_title, description),
        "STYLE": f"<style>\n{inline_style(version.folder)}</style>",
        "SCRIPT": script,
        "BAR_LINKS": None if archive else "\n".join(bar_links),
        "FOOT_LINKS": None if archive else '      <a href="../versions/">Past versions</a>',
        "SOURCE_URL": f"{esc(REPO_URL)}/tree/v{name}",
        "SOURCE_LABEL": f"Source of version {name} on GitHub",
        "COVER": parts.cover("cover.png" if archive else "../cover.png"),
        "TITLES":
            f'      <p class="back">{book}</p>\n'
            f"      <h1>Version {name}{prerelease_label(version.name)}</h1>",
        "ACTIONS": "\n\n".join([release] + parts.buttons()),
        "MAIN_BODY": parts.main_body(),
        "LICENSE_LINE": parts.license_line(),
    })


def past_versions_row(v: Version) -> str:
    base = f"../{esc(v.name)}/"
    date = format_date(v.iso_date)
    date_span = f' <span class="date">{esc(date)}</span>' if date else ""

    def item(href: str, label: str) -> str:
        return f'          <li><a href="{href}">{label}</a></li>'

    read_items = []
    if v.has_sections:
        read_items.append(item(f"{base}xhtml_section_chunks/index.html", "Section by section"))
    if v.has_single:
        read_items.append(item(f"{base}xhtml_no_chunks/index.html", "Single page"))
    if "markdown" in v.formats:
        read_items.append(item(f"{REPO_URL}/tree/markdown/v{esc(v.name)}", "Markdown on GitHub"))

    dl_items = [
        item(base + esc(v.file(fmt)), label)
        for fmt, label in (
            ("pdf", "PDF"),
            ("pdf-weasyprint", "PDF by WeasyPrint"),
            ("epub", "ePub"),
            ("epub-ruby", "ePub with glosses over words"),
            ("epub-tables", "ePub with plain tables"),
        )
        if v.has_file(fmt)
    ]
    if v.online:
        dl_items.append(item(
            f"{REPO_URL}/releases/download/v{esc(v.name)}/{esc(v.file('html'))}", "Online book as an archive"))
    if "markdown" in v.formats:
        dl_items.append(item(
            f"{REPO_URL}/archive/refs/tags/markdown/v{esc(v.name)}.zip", "Markdown as a zip file"))

    change_items = []
    for folder, other in (
        ("diff_from_previous", esc(v.previous)),
        ("diff_from_official", "CLL 1.1"),
        ("diff_from_uncll", "unCLL 1.2.16"),
    ):
        if other and "html" in v.formats and non_empty(v.folder / folder / "difference.html"):
            change_items.append(item(f"{base}{folder}/difference.html", f"Compared with {other}"))
    change_items.append(item(v.release_url, "Release notes"))

    def cell(label: str, items: list) -> str:
        if not items:
            return "        <td></td>"
        body = "\n".join(items)
        return f'        <td data-label="{esc(label)}"><ul>\n{body}\n        </ul></td>'

    return (
        "      <tr>\n"
        f'        <td class="v"><a href="{base}">{esc(v.name)}</a>{date_span}</td>\n'
        + cell("Read online", read_items) + "\n"
        + cell("Download", dl_items) + "\n"
        + cell("What changed", change_items) + "\n"
        "      </tr>"
    )


def versions_page(latest, past: list) -> str:
    title = f"Past versions of {TITLE}"
    description = f"Every release of {TITLE}, with its files and its comparison pages."
    about = (
        "Every earlier release stays online, with the files that it had "
        "on the day of its publication and with its own comparison pages."
    )
    if latest:
        about += f' The newest version is <a href="../">{esc(latest.name)}</a>.'
    if not latest:
        body = '  <p class="lead">No final releases are available.</p>'
    elif not past:
        body = '  <p class="lead">There are no earlier releases yet.</p>'
    else:
        body = (
            '  <table class="versions">\n'
            "    <thead>\n"
            '      <tr><th scope="col">Version</th><th scope="col">Read online</th>'
            '<th scope="col">Download</th><th scope="col">What changed</th></tr>\n'
            "    </thead>\n"
            "    <tbody>\n"
            + "\n".join(past_versions_row(v) for v in past) + "\n"
            "    </tbody>\n"
            "  </table>"
        )
    return fill("versions.html", shared_values() | {
        "VERSIONS_DESCRIPTION": esc(description),
        "PREVIEW_TAGS": preview_tags(title, description),
        "VERSIONS_ABOUT": f'    <p class="about">{about}</p>',
        "VERSIONS_BODY": body,
    })


def archive_size(folder: Path, name: str, file: str, releases: list) -> int:
    """The size of the HTML archive, from BUILD-INFO or the releases."""
    build_info = folder / "BUILD-INFO"
    if build_info.is_file():
        found = re.search(r"^archive_bytes=\s*(\d+)\s*$",
                          build_info.read_text(encoding="utf-8", errors="replace"), re.MULTILINE)
        if found and int(found[1]) > 0:
            return int(found[1])
    for tag in (f"v{name}", "site-build-cache"):
        for release in releases:
            if release.get("tag_name") == tag:
                for asset in release.get("assets") or []:
                    if asset.get("name") == file and asset.get("size"):
                        return asset["size"]
    return 0


def write(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")


def write_site(site: Path, latest_name: str, versions_tsv: Path, releases_json: str) -> None:
    releases = []
    if releases_json and Path(releases_json).is_file():
        releases = json.loads(Path(releases_json).read_text(encoding="utf-8"))
    rows = [line.split("\t") for line in versions_tsv.read_text(encoding="utf-8").splitlines()]
    finals = [row[0] for row in rows if "-" not in row[0]]
    versions = {}
    listed = []
    for index, (name, formats, iso_date, is_listed) in enumerate(rows):
        folder = site / name
        # build-versions.sh compares each version, a prerelease too, with
        # the newest final version before it.
        older = [row[0] for row in rows[index + 1:] if row[0] in finals]
        archive = FORMAT_FILES["html"].replace("{version}", name)
        versions[name] = Version(
            name, folder, frozenset(formats.split(",")), older[0] if older else "", iso_date,
            archive_size(folder, name, archive, releases))
        if is_listed:
            listed.append(name)
    latest = versions[latest_name] if latest_name else None
    past = [versions[name] for name in listed[listed.index(latest_name) + 1:]] if latest else []
    for version in versions.values():
        write(version.folder / "index.html", version_page(version, archive=False, newest=version is latest))
    write(site / "index.html", start_page(latest))
    write(site / "versions" / "index.html", versions_page(latest, past))


def main() -> None:
    command, *args = sys.argv[1:] or [""]
    if command == "site" and len(args) in (3, 4):
        write_site(Path(args[0]), args[1], Path(args[2]), args[3] if len(args) == 4 else "")
    elif command == "archive" and len(args) in (3, 4):
        folder = Path(args[0])
        version = Version(
            args[1], folder, frozenset(args[2].split(",")), args[3] if len(args) == 4 else "")
        write(folder / "index.html", version_page(version, archive=True))
        write(folder / "theme.js", archive_theme_script())
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
