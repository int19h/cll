# tests/ — research fixtures and probes

Reproducible artifacts backing the CLL-update research claims (issue #11).

- `fixtures/magic-word-probes.tsv` — parser probe table for magic-word,
  erasure, and tag-binding behavior, with expected accept/reject per parser
  and provenance notes. Divergences between the community spec and parsers,
  and between parsers, are marked in-line — they are findings, not bugs in
  this table. Note: the two tag-binding rows assert *acceptance only*; they
  do not prove parse shape (tree-level assertions are future work under the
  example-validation CI, issue #8).
- `fixtures/xml-prince-postprocess.xhtml` — input for the Prince
  postprocessor smoke test (`scripts/test-xml-prince-postprocess.py`), which
  runs `scripts/xml_prince_postprocess.rb` and checks all four of its
  transformations. The XHTML root matches real Prince input. The test also
  checks that output does not depend on the working directory (issue #112).
  The literal U+00A0 between "Chapter" and "21" is required — the script's
  regex contains that character.
- `fixtures/peg-morphology-diff.md` — rule-level diff between the BPFK wiki
  PEG morphology page and ilmentufa's camxes.peg. Generated file; regenerate
  with `python3 tests/gen-peg-diff.py > tests/fixtures/peg-morphology-diff.md`
  (inputs pinned inside the file header).
- `run-probes.js` — runs the probe table against ilmentufa (required; the
  checkout must be at the pinned commit or the runner exits 2 — set
  `ALLOW_UNPINNED_ILMENTUFA=1` to override with a warning) and optionally a
  jbotci binary (invoked as `$JBOTCI_BIN gentufa <text>`). Usage:

      ILMENTUFA_DIR=~/git/ilmentufa node tests/run-probes.js
      # optional: JBOTCI_BIN=~/git/jbotci/target/release/jbotci

  Exit codes: 0 = all ilmentufa expectations match; 1 = at least one
  ilmentufa mismatch; 2 = configuration/invocation failure (bad paths, wrong
  pin, empty parser output, malformed fixture). jbotci columns: `-` rows are
  skipped entirely; rows with `A`/`R` are checked when `JBOTCI_BIN` is set,
  and mismatches are printed as INFO lines without affecting the exit code.
  A CI workflow running the ilmentufa half is tracked as issue #8.

## Browser tests

Run the commands from the repository root. Install the HTML build tools first. [Native build guide](../docs/build-native.md)

Install Playwright and its pinned browsers. Use an operating system that Playwright supports. On supported Linux releases, you can add `--with-deps` to install the browser system packages.

```sh
npm install --prefix build/tools/playwright playwright-core@1.64.1
export PLAYWRIGHT_CORE="$PWD/build/tools/playwright/node_modules/playwright-core"
export PLAYWRIGHT_BROWSERS_PATH="$PWD/build/tools/playwright-browsers"
node "$PLAYWRIGHT_CORE/cli.js" install chromium firefox webkit
./cll_build -n -T xhtml_sections
./cll_build -n -T xhtml_nochunks
```

For the word-card suite, start this HTTP server in a separate terminal. Port 18906 must be free.

```sh
python3 -m http.server 18906 --bind 127.0.0.1 --directory build
```

Run the suite in the terminal where you set the Playwright variables. The last argument saves screenshots and accessibility snapshots.

The glossary can stall while it starts its audio controls. In the fallback tests, the suite replaces that one glossary script with an empty response. The tests still load the real glossary page and follow the original link to the entry.

```sh
for engine in chromium firefox webkit; do
  node tests/browser-word-cards.cjs "$engine" \
    http://127.0.0.1:18906/xhtml_no_chunks/index.html \
    http://127.0.0.1:18906/xhtml_section_chunks/ "build/browser-word-cards/$engine" || exit
done
```

The `word-cards-browser` CI job builds a small chapter and runs the notes and hover checks in Chromium. Run this command to make the same checks against the full section edition.

```sh
node tests/browser-word-cards.cjs chromium --layout-only http://127.0.0.1:18906/xhtml_section_chunks/section-BAI.html
```

The offline suite starts its own server on port 18905. The service worker stores pages and assets so the book opens offline. Use the terminal where you set the Playwright variables, and make sure that this port is free.

```sh
export CLL_SCRATCH="$PWD/build/browser-offline"
node tests/browser-offline.mjs chromium
node tests/browser-offline.mjs firefox
```

If the build folders or port differ, set `CLL_SECTION`, `CLL_SINGLE`, or `CLL_PORT`. [Offline reading checks](../docs/checks.md#offline-reading-in-a-browser)

### EPUB word-note contrast

Set the Playwright variables shown above. Run these commands from the repository root. Use an empty directory for the unpacked book.

```sh
./cll_build -n -T epub_rich
unzip -q build/cll-rich.epub -d build/epub-word-notes-test
node tests/browser-epub-word-notes.cjs build/epub-word-notes-test build/epub-word-notes-screenshots
```

`browser-epub-word-notes.cjs` opens the packaged pages in WebKit with JavaScript disabled. It varies the page colors and the Thorium and Calibre footnote themes separately from the system preference. To compare with round 4 of PR #388, add the path to an unpacked rich EPUB from commit `f0e50135` as the third argument.

Test notes copied without the publication stylesheet with a full rich ePub or
with the same small fixture CI builds. Install Liberation Serif and DejaVu
Sans (packages `fonts-liberation` and `fonts-dejavu-core` on Ubuntu):

```sh
node tests/browser-epub-stripped-notes.cjs chromium build/epub-word-notes-test

./cll_build -n -s -T epub_rich tests/fixtures/word-card-chapter.xml
node tests/browser-epub-stripped-notes.cjs chromium build/epub-rich chapter-word-card-test.html
```

Use `webkit` in place of `chromium` to run the same checks in WebKit.

### EPUB diagrams and raster cover

Set the Playwright variables shown above. Run these commands from the repository root. Use a new directory for each unpacked book.

```sh
./cll_build -n -T 'epub epub_rich'
unzip -q build/cll-rich.epub -d build/epub-diagrams-test
node tests/browser-epub-diagrams.cjs build/epub-diagrams-test build/epub-diagrams-screenshots
```

WebKit opens the packaged pages with JavaScript disabled. The test varies the reader palette and the system preference independently. It measures contrast from screenshot pixels and checks that the cover page loads the packaged PNG.


To check the fixture chapter in Chromium, run this command after building the
rich EPUB fixture above:

```sh
node tests/browser-epub-diagrams.cjs build/epub-rich build/epub-diagrams-screenshots chapter-word-card-test.html chromium
```

### EPUB title page

Set the Playwright variables shown above. Run the test on a packaged EPUB
directory. Install Fontconfig and DejaVu Serif (`fontconfig` and
`fonts-dejavu-core` on Ubuntu). The test checks wrapping in bundled Libertine
and DejaVu Serif at 320px, 360px, and 390px, with both the book's padding
and Readium's zero gutter. It tests 100%, 150%, and 200% through reader root
and body settings. Pass `chromium` to use the CI browser.

```sh
node tests/browser-epub-titlepage.cjs build/epub-rich webkit build/epub-titlepage-screenshots
```
