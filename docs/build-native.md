# Building natively (outside the container)

The supported build environment is the container (`Dockerfile` and `run_container.sh`).
When you can, use the container.
This note lists the native prerequisites for `./cll_build`.
Use a native build for a quick single-chapter test, or to debug one build step.
The list is the tools that `scripts/Makefile` and its helper scripts invoke.
The Dockerfile is the ground truth for the container toolset.

`cll_build` exits with a nonzero status after `make` reports a failure.
A missing tool in a recipe is one such failure. Examples are `regenerator` and `prince`.
`cll_build` prints `BUILD FAILED`. It then skips the visual comparisons.
`cll_build` also exits with a nonzero status after `scripts/diff_official` fails.
It prints a warning that names the comparison status.
Use `-n` to skip the comparisons.
Targets that do not build `xhtml_nochunks`, and single-chapter builds without `-d`, skip the comparisons automatically.
The XHTML post-processing scripts stop after a tool fails.
They keep the original page. They do not write an empty file in its place.

## Shared by every target

The merged `cll.xml` is a prerequisite of the XHTML, PDF, and EPUB targets.
The build uses these tools:

- `bash`, `make`, `wget`, and `unzip`. On the first run, `cll_build` unpacks the tracked `xml/docbook-xsl-1.78.1.zip` archive into `<builddir>/xml/docbook-xsl-1.78.1/` (`build/xml/docbook-xsl-1.78.1/` by default, or `build/coverage/xml/docbook-xsl-1.78.1/` for `cll_build -c`). Every default build and test write stays inside `build/`. If an older checkout still has `xml/docbook-xsl-1.78.1/` or `coverage/build/` on disk, the build leaves them alone and uses `build/`; delete those two legacy folders once by hand (`rm -rf xml/docbook-xsl-1.78.1 coverage/build`) so `git status` stays clean.
- `xmlto` and `xmllint`. `xmlto` pulls in `xsltproc`. On Debian and Ubuntu, `xmllint` is in `libxml2-utils`, and that package is installed with `xmlto`. The postprocessing scripts call `xmllint` directly.
- `regenerator` from npm (`npm install -g regenerator`). The build uses it for the ES5 transform of `assets/scripts/sance-next.js` while it assembles `cll.xml`.
- Node.js 22 or later and npm for MathJax.
  To choose a specific installation, set `CLL_MATHJAX_DIR` to its directory.
  If its required modules fail to load, the build stops with an error.
  With the variable unset, the build searches the selected output directory, then the checkout's default `build/`.
  Each directory can contain the shared `glossary-mathjax` cache or a matching older installation in `weasyprint-tools`.
  If neither directory has matching packages, the build installs them in the selected build directory.

- Ruby 3.2 or later and Bundler 4.
  `Gemfile.lock` pins Nokogiri 1.18.8, Optimist 3.2.0, and htmlentities 4.3.4.
  The Nokogiri gem is precompiled for x86_64 Linux and for aarch64 Linux.
  Run `gem install bundler && bundle install`.

## Per-target extras

Full-book builds of HTML, EPUB, Prince, and WeasyPrint need Python 3.
The build uses it to make sure that inline math stays with its attached text.
`scripts/diff_official` also uses Python 3 and `git` to run the DocBook comparison builder from the `pages` branch against the comparison baseline commits.
Each comparison output folder holds `difference.html` and `difference_prefixed.html`, with ownership recorded outside the folder in `build/.cll-owned/<name>` (empty real output folders and legacy comparison folders whose top level holds only `.html` and `.pdf` regular files plus optional real `diff_old_xhtml_no_chunks/` and `diff_new_xhtml_no_chunks/` subfolders upgrade automatically; any other non-empty unrecorded or user-replaced folder — including an old `build/upstream-tree/` or an old `build/xhtml_no_chunks/` met by `scripts/diff_upstream` before a new build — is refused and must be moved or deleted once by hand).
Set `CLL_PAGES_REF` to read the builder and `pages/versions.tsv` from another Git ref, or set `CLL_DIFF_TOOLS_DIR` to load the `docbook-diff*` files from a directory on disk.
Automatic previous-release selection with `CLL_DIFF_TOOLS_DIR` also needs `site-versions.sh` and `versions.tsv` in that directory; otherwise set `CLL_PREVIOUS_SOURCE` and `CLL_PREVIOUS_LABEL` (for example `CLL_PREVIOUS_SOURCE=v1.3.7 CLL_PREVIOUS_LABEL=v1.3.7`).
See `./scripts/diff_official --help` for the baseline and label overrides (when passing `--builddir`, prefer a subfolder under `build/`, such as `build/preview`).
It does not need Prince.

The optional ConTeXt PDF has a [separate build guide](build-context.md).
It runs beside the Prince pipeline and writes `build/cll-context.pdf`.

- **XHTML**: the Nu Html Checker (`scripts/install-vnu.sh`, Java).
- **PDF**: `prince` (PrinceXML). Download a package for your platform from princexml.com. For output parity with the container, also install the DejaVu and Linux Libertine packages (`fonts-dejavu` and `fonts-linuxlibertine`). The stylesheet loads its special-purpose faces from the repository's own `assets/`.
- **EPUB**: `zip` (the package is assembled by `scripts/build_epub.sh`).
  The installer needs `curl` and `unzip`.
  The cover needs `rsvg-convert` and `fc-match` (`librsvg2-bin` and `fontconfig` on Debian and Ubuntu).
  Font packaging needs Python 3 and `flock` (`util-linux` on Debian and Ubuntu).
  The first ePub build downloads the pinned wheels and installs them in `build/epub-font-tools`.
  If you install the tools elsewhere, set `CLL_EPUB_FONT_PYTHON` to that environment's `bin/python`.
  Fontconfig must resolve the four Linux Libertine faces from the checkout.
  The check needs a Java runtime (`default-jre-headless` or `default-jre`).
  The ePub target runs EPUBCheck 5.4.0.
  The container image includes that release.
  If the image jar is absent, a native build calls `scripts/install-epubcheck.sh`.
  `cll_build` asks `make -n` which recipes the requested goals run.
  When that plan includes the ePub checker, `cll_build` installs the checker before the toolchain record.
  When the dry run fails, `cll_build` installs the checker before the record.
  If the stamp matches the pin, the installer keeps the existing copy.
  See [build-pins.md](build-pins.md).

  `./cll_build -n -T epub` writes `build/cll.epub`.
  `./cll_build -n -T epub_tables` writes `build/cll-tables.epub`, the table ePub: each printed line of an example is a table of its own.
  In that file, each printed line of a split example stays a table of its own.
  `./cll_build -n -T epub_ruby` writes `build/cll-ruby.epub`, the ruby ePub for Kindle.
  In that file, most examples are lines of Lojban words, with each gloss over its word as ruby.
  Readers with pop-up support show the glossary definition and examples when you select a word link.
  Other readers follow the link to the definition in the glossary.

A single-chapter test build that exercises most of the toolchain:

```
./cll_build -t chapters/05.xml
```

Targets whose tools are present can be built individually via
`-T <target>` (see `./cll_build -h` for the list).
