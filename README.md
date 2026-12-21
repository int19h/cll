# The Contemporary Lojban Language

<a href="assets/media/readme-cover.svg"><img align="right" height="150" alt="Contemporary Lojban Language book cover" src="assets/media/readme-cover.svg" /></a>

This repository holds the source of *The Contemporary Lojban Language*, an updated edition of *The Complete Lojban Language* (CLL) by John Woldemar Cowan.
The edition describes Lojban as it is used today, and it marks the authority of each rule that changed after the first edition.
The repository is a fork of [lojban/cll](https://github.com/lojban/cll), which holds CLL 1.1.

Read the book at <https://int19h.github.io/cll/>.
Report errors and suggest changes in the [issues](https://github.com/int19h/cll/issues).

## Reading formats

The book comes as an HTML book for browsers, ePub files for e-book readers, two PDFs for print and for PDF viewers, and a Markdown edition.
Each release on the [releases page](https://github.com/int19h/cll/releases) has these files and links:

| Format | File or link | Releases |
| --- | --- | --- |
| HTML book | Online at <https://int19h.github.io/cll/>, and `cll-<version>-html.tar.gz` to read from disk | All |
| ePub | `cll.epub` | All |
| ePub with plain tables | `cll-tables.epub` | 1.5.0 and later |
| ePub with glosses over words | `cll-ruby.epub` | 1.5.0 and later |
| PDF made by Prince | `cll.pdf` | All |
| PDF made by WeasyPrint | `cll-weasyprint.pdf` | 1.3.6 and later |
| Markdown edition | Tag `markdown/v<version>` on the branch [`markdown-edition`](https://github.com/int19h/cll/tree/markdown-edition), and its zip | 1.5.0 and later |

A release keeps the files that it had when it was published, so an older release can lack some of the features below.

### Markdown (GFM) edition

`bash scripts/build-gfm.sh` builds a GitHub Flavored Markdown edition into `build/gfm/`: one Markdown file per chapter and appendix, a `README.md` with the title page, a reading key, and the full contents, plus the glossary, both indexes, and the pictures they reference.
Copying that folder's contents into any GitHub repository makes the book readable there directly, and the raw files also read well in a terminal.
From version 1.5.0, each release has it on the branch `markdown-edition`, tagged `markdown/v<version>`.
GitHub shows it there, and the zip of a version is `https://github.com/int19h/cll/archive/refs/tags/markdown/v<version>.zip`.
The head of the branch can hold a newer draft or prerelease.
For one version, use the tag `markdown/v<version>` or the link in the notes of that release.
See [docs/gfm-edition.md](docs/gfm-edition.md) for the build, its prerequisites, and its tests.

### In every format

- Many Lojban words in the text link to their entries in the glossary, but not all of them.
  Longer Lojban phrases mostly have no links, and the Lojban lines of the examples and the reading passages in Appendix A have none.
- Each rule that changed after the first edition has a status label, which gives the authority of the rule, and a mark in the margin.
  The label links to the list of statuses in the appendix on changes from the first edition.
  The shape of the mark differs for each status, so a black-and-white print keeps the statuses apart.
  In the HTML book, the label is also a colored badge.
- The book brings its own fonts, including fonts for mathematics, Chinese, Korean, and Zbalermorna, a writing system for Lojban.

### HTML book

Each release has two forms on the site: section by section (one page for each section) and single page (the whole book on one page).
The HTML book is tested in Chromium (the engine of Chrome and Edge) and WebKit (the engine of Safari), at desktop widths and at phone widths of 320 and 390 pixels.
The word cards, the contents panel, the text size, the saved offline copy, and the browser's phrase search in the examples with word-by-word glosses are also tested in Firefox.
Safari itself and real phones are not tested.

What the HTML book offers and lacks:

- A bar at the top of the page opens the contents panel and the theme choice: Automatic (follows the system), Light, or Dark. In the dark theme, the black ink of the diagrams turns light.
- The bar names the current page. In the section-by-section form, it also links to the previous and next pages. In the single-page form, it names the section that you are reading as you scroll.
- In windows wider than 640 pixels at the default text size, the bar also lets you set the width of the text column.
- The text follows the default text size of your browser.
- When you hover over a linked Lojban word, focus it with the keyboard, or tap it, a card shows its glossary definition and any examples. On a touch screen, a second tap on the word opens the glossary.
- In the section-by-section form, a listen button after the label of a recorded example plays the example. A glossary entry and the word card of a recorded word have a listen button after the headword. The single-page form has no listen buttons.
- Each release on the site also has comparison pages, which show the whole book with the changes marked in place. They compare it with CLL 1.1 and with unCLL 1.2.16, an earlier community version. Releases after the first also compare it with the previous release.
- Without JavaScript, the links and the contents panel still work, and the theme follows the system.
  The word cards, the listen buttons, the theme choice, the text width setting, the section name in the single-page bar, and saving the online book for offline reading need JavaScript.

Offline reading:

- After you open the online book once, the browser saves a copy of the form that you opened and can show it with no network.
  The first visit downloads about 7 MB for the section-by-section form, or about 21 MB for the single-page form, which includes the Chinese and Korean fonts. The copy then takes about 24 MB or 36 MB of storage.
- The copy saves the Chinese and Korean fonts when a page that you open online uses them. The single-page form uses both, so its first visit saves them. In the section-by-section form, each page with Chinese or Korean text saves its font, and the copy can reach about 42 MB.
- If the browser's data saver is on, it saves no copy.
- The saved copy holds only that form. The site's start page, the page of each release, the other form, and the comparison pages do not open without a network. To read offline, open a page of the form itself, for example from a bookmark.
- The saved copy has no audio. Without a network, a listen button is disabled after you press it.
- The saved copy is tested in Chromium and Firefox, not in Safari or on a phone.
- To read from disk instead, with or without JavaScript, download `cll-<version>-html.tar.gz` from the release and unpack it.
  The archive is about 170 MB. It holds both forms, the recordings, the comparison pages, the ePub, and the PDFs.
  In the `<version>` folder, open `xhtml_section_chunks/index.html` for the section-by-section form, or `xhtml_no_chunks/index.html` for the single-page form.
  The word cards and the bar work from disk.

Known problems:

- With a large default text size on a phone, the HTML book uses a narrow layout. This happens when the screen is narrower than 20 times the default text size, for example a 390 px screen with text of 20 px or more.
  In the narrow layout, a heading can put its number on a line of its own, and words joined by a slash can wrap after the slash.
  A word that is wider than its line breaks between two letters.
  The glossary uses one column instead of two. On a wider screen it keeps two columns.
  Tables keep their words whole and scroll sideways.
- Section headings and the entries of the full contents are justified. On a phone, a heading that wraps can show wide gaps between words.
- In the single-page form without JavaScript, the contents panel stays open after you follow a link in it. Close it with its close button or the Escape key.
- A browser that cannot play Ogg Opus audio shows no listen buttons on examples.
- If you change the theme, other open tabs show the change only after you reload them.
- The comparison pages and browser printing always use the light theme.
- Some comparison pages are much wider than the window, on phones and on desktops.

### ePub

The ePub is an EPUB 3 book.
From version 1.5.0, each release has three ePub files with the same title.
They differ only in the examples with word-by-word glosses:

- `cll.epub` is the default.
  Use it in Apple Books, Google Play Books, and most other apps.
  Most examples are one table each, and a long example wraps onto more lines.
- In `cll-tables.epub`, each printed line of an example is a table of its own.
  Use it or `cll-ruby.epub` on Kindle.
- In `cll-ruby.epub`, most examples are lines of Lojban words, and each gloss stands over its word as ruby (a line of text set over a word).
  The lines wrap like text.
  Some examples keep the tables of `cll-tables.epub`, one for each printed line.
  An example keeps them if a formula stands among its words or glosses, if one printed line has two Lojban rows, or if a word or gloss is very long.
  Use it on Kindle or in KOReader.
  KOReader cannot wrap the tables of `cll.epub`: it squeezes a wide table until words break between letters.

The ePub is tested by hand in Apple Books and Kindle on macOS, an iPhone 15 Pro, and a previous-generation iPad mini.
Kindle is also tested on a Kindle Oasis, and Google Play Books is tested on Android.
The example forms of `cll-tables.epub` and `cll-ruby.epub` were tested on Kindle with small test books, not yet with the whole book.
KOReader was run on a computer with some pages of the three files.
Send to Kindle converts the ePub before Kindle shows it, so the book can look different there.
Browser tests check the layout in Chromium and WebKit, and imitate some behavior of Thorium and Calibre.
For the examples with word-by-word glosses, they also imitate some behavior of Apple Books, Google Play Books, Kindle, and KOReader.
Nook, Kobo and BooxReader on Android ran only some early test books of the examples.
No other reader is tested.

What the ePub offers and lacks:

- The reader's settings control the text size and the theme.
- In dark themes, the diagrams keep a white backing, so their black ink stays readable. For the built-in dark themes of Thorium, a style rule turns the ink light instead. Only the browser tests check this rule.
- A linked Lojban word opens its glossary definition. Readers that show footnotes as pop-ups show the definition in a pop-up instead of leaving the page. Apple Books, Google Play Books, and Kindle do this. A reader without footnote pop-ups opens the glossary entry instead.
- The ePub has no audio.

Known problems:

- On a phone, the examples with word-by-word glosses are made for the full screen and a text size of up to 125% of the reader's default (Google Play Books shows this percentage) ([#443](https://github.com/int19h/cll/issues/443)).
  A split screen is not supported.
  In `cll.epub`, long examples wrap onto more lines, and most keep each gloss under its word.
  Some long examples show all of their Lojban words first and all of their glosses below them.
  At a larger text size, more examples do this.
  On a phone, this layout is tested in Apple Books and Google Play Books.
- Kindle does not wrap the table of an example.
  It shows a wide table small, and each table has a zoom button that shows it at full size.
- In `cll-ruby.epub`, Kindle search and read-aloud skip the glosses that stand over the words.
- In KOReader, search for one Lojban word of an example at a time.
  A phrase can be hard to find when its words have separate glosses.
  This is the same in all three files.
  A phrase from the English translation of an example is found.
- Kindle shows only the first paragraph of a pop-up. Its pop-ups therefore show the definition without any examples. The glossary entry has them.
- Google Play Books shows its own font unless you set the font to "Original".
  With its own font, the Zbalermorna text does not appear, because that text uses character codes that only the book's font has.
- Google Play Books can end a page with a glossary headword and put its definition on the next page.
- Section headings and contents entries are justified, as in the HTML book. On a phone, a heading that wraps can show wide gaps between words, as it does in Google Play Books.
- In Chromium-based readers such as Thorium, a dark high-contrast system theme turns the backing of the diagrams black, and their black ink disappears. Turn the contrast theme off to read the diagrams.
- At 200% text, in windows a little wider than 512 pixels, the title on the title page runs past the edge of the screen. A smaller text size avoids it.

### PDFs

`cll.pdf`, made by Prince, is the main PDF. `cll-weasyprint.pdf` is a second rendering of the same text by WeasyPrint.
Both use the same print stylesheet on a page of 159 × 240 mm.
No PDF viewer app is tested. Scripts check the page numbers, the bookmarks, and the page breaks of the finished PDFs.

What the PDFs offer and lack:

- The contents, the indexes, and the cross-references give page numbers for reading on paper.
- The contents entries, the cross-references, the status labels, and linked Lojban words are links, but they look like ordinary text. In the WeasyPrint PDF, the page numbers in the indexes are links too.
- A bookmark outline follows the chapters and sections.
- The PDFs have no audio and no pop-ups.

Known problems:

- The two PDFs break lines and pages in different places, so their page numbers differ. A page number from one PDF does not fit the other.
- Mathematics uses a different font in the WeasyPrint PDF.

## Repository layout

| Path | Contents |
| --- | --- |
| `chapters/` | The book in DocBook 5 XML, one file per chapter. `a01.xml` is the chrestomathy (reading passages), and `a03.xml` lists the changes from the first edition. |
| `assets/` | Stylesheets, fonts, pictures, and the scripts of the HTML book |
| `xml/` | DocBook XSL settings for HTML, ePub, and the print HTML that Prince and WeasyPrint render |
| `dtd/` | The DocBook, MathML, and XHTML DTDs |
| `scripts/` | The build, the converters, the lints, and their tests |
| `tests/` | Parser probes and test fixtures |
| `typst/` | The Typst page layout, `book.typ` |
| `epub/` | ePub templates. EPUBCheck is installed by `scripts/install-epubcheck.sh` |
| `dictionary/` | `all_words.xml`, the jbovlaste dictionary export that the glossary uses. If this file is missing or empty, the build downloads a new export. `cll_build -j` fetches a fresh export into that file. |
| `sources/` | `sources/gadri/` keeps the ratified text of the article reform, and `sources/art/` holds the SVG source of the chapter 2 diagram |
| `coverage/` | Small test books for the coverage mode of `cll_build` (`-c`), which builds into `build/coverage/`. They predate the current asset layout, and no check runs them. |
| `docs/` | Contributor guides |

The `pages` branch holds the DocBook comparison builder and the workflow that publishes the book site.

## Build on your computer

### Get the source

Fork the repository on GitHub with the **Fork** button, then clone your fork:

```sh
git clone https://github.com/YOUR-NAME/cll.git
cd cll
```

### Container build

The main build runs in a container.
You need Bash 3.2 or later and either Podman (rootless) or Docker (rootful or rootless).
All four launchers use `--userns=keep-id` with Podman.
With rootful Docker, they run containers as your user and group.
With rootless Docker, they run as root inside the container, which maps to the daemon's host user.
The launchers ask `docker info` whether the daemon is rootless.
If that query fails, they print a warning and use your user and group.
Build output stays owned by your user.
With rootless Docker, keep the checkout files in your primary group: the build copies files with their group, and other groups map to unrelated group IDs on the host.

Podman needs an init binary on the host for `--init`.
On Debian and Ubuntu, install the `catatonit` package.

Each launcher runs the command in `CONTAINER_BIN`.
The value can include arguments, such as `CONTAINER_BIN="env podman"` or `CONTAINER_BIN="sudo docker"`.
The launcher splits it on whitespace. Shell quotes and operators are not interpreted.
If that variable is not set, each launcher uses `podman`, or `docker` if Podman is not installed.
If `info` fails for the selected command, the launcher stops.

To build all formats, run:

```sh
./run_container.sh
```

The script builds the image `lojban/cll_build` from `Dockerfile`.
It then runs `./cll_build` inside a container with your checkout mounted, and passes its own arguments to `cll_build`.
The container name is unique to the run (from the checkout path and the process ID), so builds from different checkouts run at the same time without stopping each other.
Set `CLL_CONTAINER_NAME` to choose the name yourself; sharing one name between runs reintroduces the collision, and the second run's container fails to start.
Each run starts the container by the immutable image ID its own build returns. The build also attaches a second tag that is unique to the run (`lojban/cll_build:run-<process ID>-<random>` for Prince, `<checkout tag>-run-<process ID>-<random>` for the WeasyPrint and Typst launchers), which keeps the image referenced until the run's container exists even if another checkout rebuilds the shared tag in between; the run removes only that tag at exit, never any other tag. The ConTeXt launcher attaches no tag. The random part comes from the run's private directory name, so PIDs reused across namespaces cannot collide. This matters because Docker's containerd store drops an image as soon as its last tag moves.
A signal (`INT`, `TERM`, or `HUP`) to the launcher stops the build at once and exits with the signal status; the script stops and removes only that run's own container, found by its unique name and verified by its `cll.run` label. The launcher never reads a file the engine wrote, so root-owned files under `sudo docker` cannot break it: it asks the engine for the image ID (`image inspect`) and for the label (`inspect`).
A second Prince build in the same checkout fails fast instead of sharing its `build/` folder; concurrent builds need one checkout each. (This lock belongs to `run_container.sh` and needs the `flock` command from util-linux; without it the launcher warns and runs unguarded. The WeasyPrint launcher guards its own build paths with its own lock, and the Typst launcher takes no lock, so give each Typst build its own checkout too.)
The WeasyPrint and Typst launchers run named containers that are removed after the build: `run_weasyprint_container.sh` and `run_typst_container.sh` use one tag per checkout plus a run-unique tag of the same form, and run the returned image ID. `run_context_container.sh` runs its freshly built image by ID in a disposable container (`--rm`) without setting a container name, so the engine assigns one.
The launchers pass `-i` when standard input is a terminal.
They pass `-t` only when standard input and standard output are both terminals.
Each container uses `--init` to forward signals and clean up exited child processes.
Signals also reach the build's child processes during non-terminal runs.
The launchers also run from scripts and CI.
Each launcher mounts the checkout at its absolute host path and uses it as the working directory.
The build directory is mounted at its absolute host path too.
Both absolute and relative `build/` symlinks can point outside the checkout.
By default, every build target, coverage run (`build/coverage/`), unpacked DocBook XSL tree (`build/xml/docbook-xsl-1.78.1/`), tool cache, and local comparison writes inside `build/` and nowhere else in the checkout.
If you upgrade an older checkout that still has `xml/docbook-xsl-1.78.1/` or `coverage/build/` on disk, the build ignores those folders and keeps working; delete them once by hand (`rm -rf xml/docbook-xsl-1.78.1 coverage/build`) so `git status` stays clean.
The resolved checkout and build directory paths must not contain whitespace.
The launchers reject paths with whitespace before building an image because `scripts/Makefile` cannot use them.

### Build options

| Option | Effect |
| --- | --- |
| `-t` | Fast test build. The build changes cross-references so that the selected files build on their own, and it skips most of the glossary work. |
| `-s` | Like `-t`, but with the full glossary |
| `-T TARGET` | Build one target instead of `all` |
| `-a DIRECTORY` | Copy the results to `DIRECTORY` as well. The launcher creates the directory if needed and resolves it to an absolute path before mounting it. Relative paths start from the current directory. |
| `-n` | Skip the visual comparisons |
| `-d` | Build the visual comparisons, even when chapter files are listed |
| `-j` | Fetch a fresh Jbovlaste export into `dictionary/all_words.xml`. Review that file before committing it. |
| `-h` | Print the usage, including the list of targets. `./cll_build -h` prints it without a container. |

To build one or more chapters, give their files after `-t` or `-s`:

```sh
./run_container.sh -t -n chapters/05.xml
./run_container.sh -t -n chapters/05.xml chapters/06.xml
```

Single-chapter builds skip the visual comparisons unless you pass `-d`. `-n` also skips them on full builds.

`-t` without chapter files builds the whole book faster than a full build:

```sh
./run_container.sh -t
```

To build only one format, choose a target:

```sh
./run_container.sh -t -n -T pdf
```

The default target, `all`, builds the three HTML versions, the Prince PDF, and the ePub.

| Target | Output |
| --- | --- |
| `xhtml_chapters` | `build/xhtml_chapter_chunks/`, one HTML page per chapter |
| `xhtml_sections` | `build/xhtml_section_chunks/`, one HTML page per section |
| `xhtml_nochunks` | `build/xhtml_no_chunks/`, the whole book on one page |
| `pdf` | `build/cll.pdf`, made by Prince |
| `epub` | `build/cll.epub` |
| `epub_tables` | `build/cll-tables.epub`, the table ePub: each printed line of an example is a table of its own. It is not in `all`. |
| `epub_ruby` | `build/cll-ruby.epub`, the ruby ePub: each gloss stands over its word as ruby, where ruby can hold the example. It is not in `all`. |
| `clean`, `realclean` | Remove build output |

Open `index.html` in an HTML folder to read that version.
Each HTML folder also contains `sw.js`, a service worker.
The build writes into it the list of pages and the files those pages use.
After one online visit, the browser can open that copy of the book with no network.
With `-a`, the HTML folders are copied as `cll-xhtml_chapter_chunks/`, `cll-xhtml_section_chunks/`, and `cll-xhtml_no_chunks/`, beside `cll.pdf` and `cll.epub`.
A copy made with `-a` leaves `sw.js` out, so the copy loads each page from the files on disk.
The copy runs even when the build output is already up to date.
To build all default formats and copy them to `output`, run:

```sh
./run_container.sh -a output
```

After a full build that includes single-page HTML (`all`, `xhtml_nochunks`, or `html_check`), `cll_build` runs `scripts/diff_official`.
That script reads the DocBook comparison builder from the `pages` branch and writes three visual comparisons:

- `build/diff_from_official/` compares with official CLL 1.1 (tag `v1.1-2016-08-26-html`, commit `6c0556c7`).
- `build/diff_from_uncll/` compares with the unCLL 1.2.16 baseline (`baseline/uncll-1.2.16`).
- `build/diff_from_previous/` compares with this edition's previous final release from `pages/versions.tsv`.

Each comparison folder contains `difference.html` and `difference_prefixed.html`.
Both pages load `final.css` and `assets/` from `../xhtml_no_chunks/`, so their layout, pictures, reading bar, and word cards work when you open them from disk.
Ownership of managed output folders is recorded outside the folders in `build/.cll-owned/<name>` (binding canonical path and inode, so no marker file ever sits inside published HTML or comparison folders).
Later runs clear an existing comparison folder only when `build/.cll-owned/<name>` matches it (or when it is an empty real directory, or, when upgrading from the old comparison writer, when its top level contains only `.html` and `.pdf` regular files plus zero, one, or both real subdirectories `diff_old_xhtml_no_chunks` and `diff_new_xhtml_no_chunks`); any other unrecorded or user-replaced folder is refused so you can move or delete it by hand.
`scripts/diff_upstream` writes `build/diff_from_upstream/` in the same format (upgrading an old `build/diff_from_upstream/` folder under the same rule) and caches its shallow upstream checkout in `build/upstream-tree/` under `build/.cll-owned/upstream-tree`, reusing that cache only when the external record matches, its `origin` remote matches `-u`, and `git status --porcelain --ignored` is clean; an old unrecorded `build/upstream-tree/` or an old unrecorded `build/xhtml_no_chunks/` met by `scripts/diff_upstream` before any new build is refused and must be deleted once by hand.
The build prints the `pages` ref, commit hash, and commit date that supplied the builder.
Set `CLL_PAGES_REF` to choose another Git ref (such as `pages` to test local `pages` commits before pushing), or set `CLL_DIFF_TOOLS_DIR` to load the `docbook-diff*` files from a directory on disk.
For automatic previous-release selection with `CLL_DIFF_TOOLS_DIR`, place `site-versions.sh` and `versions.tsv` in that directory beside the `docbook-diff*` files, or choose the previous side explicitly (for example `CLL_PREVIOUS_SOURCE=v1.3.7 CLL_PREVIOUS_LABEL=v1.3.7`).
`run_container.sh` forwards these variables into the container and mounts `CLL_DIFF_TOOLS_DIR` read-only.
If you cloned a fork that copied `main` only, add `-n` to skip the comparisons, or fetch the `pages` branch and release tags from `https://github.com/int19h/cll.git` first.

### Other PDF engines

Prince makes the default PDF.
Three other engines each have their own launcher, image, and guide:

| Engine | Command | Output | Guide |
| --- | --- | --- | --- |
| WeasyPrint | `./run_weasyprint_container.sh` | `build/cll-weasyprint.pdf` | [docs/build-weasyprint.md](docs/build-weasyprint.md) |
| Typst | `./run_typst_container.sh` | `build/cll-typst.pdf` | [docs/typst-pdf.md](docs/typst-pdf.md) |
| ConTeXt | `./run_context_container.sh` | `build/cll-context.pdf` | [docs/build-context.md](docs/build-context.md) |

Each launcher accepts `-t` and `-s` with chapter files, as `run_container.sh` does.
All four launchers accept `-a DIRECTORY`.
They create the directory if needed and resolve it to an absolute path before mounting it.
Relative paths start from the caller's current directory.
The "Build selected formats" workflow runs the ConTeXt launcher with Docker.
The Typst and ConTeXt PDFs are still experimental.

### Native build and pins

To run `./cll_build` without a container, install its tools yourself.
[docs/build-native.md](docs/build-native.md) lists them.
The container images use fixed versions of their inputs, described in [docs/build-pins.md](docs/build-pins.md).

## Build on GitHub

You can build the book on GitHub Actions without a local checkout.
For example, you can edit chapters in GitHub's web editor in your fork and then build them there.

1. Fork the repository. Leave **Copy the main branch only** selected.
2. In your fork, open a file in `chapters/`, select **Edit**, and commit your change to a new branch.
3. Open **Actions** and enable workflows for the fork.
4. Select **Build selected formats**, then **Run workflow**.
5. Choose your branch and the formats that you need, then select **Run workflow**.
6. When the run ends, download the results under **Artifacts** on the run page.

You can select any combination of `html`, `epub`, `pdf` (Prince), `pdf-weasyprint`, `pdf-typst`, and `pdf-context`.
`html` is selected by default.
Each format becomes a separate artifact named `cll-<format>`, which GitHub serves as a ZIP file and keeps for 14 days.
The `html` artifact contains the section-per-page and single-page versions, with an `index.html` that links to both.
If one format fails, the workflow still uploads the others, and the run fails at the end.

The `preview` option is also selected by default.
It publishes the HTML build to your fork's GitHub Pages site, so you can read it online.
It needs the `html` format and some one-time settings in your fork.
If Pages is not set up in your fork, the workflow skips the preview and still uploads the artifacts.
To get only the artifacts, clear `preview`.

The branch must contain the workflow, so update an older branch from `main` first.
[docs/build-actions.md](docs/build-actions.md) gives the fork settings for previews, including the Pages environment rule that lets your branch deploy.
It also describes the contents of each artifact and the checks that keep a preview from replacing a published book site.

## Before you open a pull request

Open pull requests against `main`, with one branch and one pull request for each issue.
The `checks` workflow runs on every pull request.
[docs/checks.md](docs/checks.md) lists every check, what it tests, and how to run it locally.
Most checks need only Python 3, Ruby with Nokogiri, and Node.js, and none of them builds the book.

These guides describe the rules for the book's content and markup:

- [AGENTS.md](AGENTS.md) gives the editorial rules: sources, authority levels, the edition's decisions, and the style of the book's prose.
- [docs/status-markup.md](docs/status-markup.md) describes the markup that records the status of a rule.
- [docs/docbook-basics.md](docs/docbook-basics.md) explains the DocBook markup of a chapter for contributors who have not used DocBook.
- [docs/markup-tags.md](docs/markup-tags.md) describes the custom DocBook elements for Lojban material.
- [docs/anchors.md](docs/anchors.md) explains the anchors that keep old links working.

## Mathematics in the HTML book

MathML is an XML format for mathematics.
Browsers render the book's MathML directly, even when offline.
During the build, MathJax turns the glossary's TeX into MathML.
WeasyPrint also uses MathJax during its PDF build.

## Releases

[docs/releasing.md](docs/releasing.md) describes how to release an edition.
Each release is on the [releases page](https://github.com/int19h/cll/releases).
[CHANGELOG.md](CHANGELOG.md) records the upstream history up to CLL 1.1.

## Acknowledgements

The book gives its credits in section 1.5, "Acknowledgements and credits".
Read that section in the [published book](https://int19h.github.io/cll/), or in `chapters/01.xml` at the anchor `c1s5`.
AI models wrote this edition's new and changed text under the direction of its editor, and other AI models reviewed it.

## License

Section 1.8 of the book, "Boring legalities" (`chapters/01.xml`), gives the license of the book's text.
That license is the Logical Language Group's 1997 notice.
It permits verbatim copies, and it permits modified versions and translations under the conditions that it states.
Chapter 21 is in the public domain, except its PEG grammar section, which reproduces rules from the camxes parser under the MIT license.
The [LICENSE](LICENSE) file puts the rest of this repository under the same license as the book.
Material copied from elsewhere, such as the DocBook DTD files, keeps its own license.
