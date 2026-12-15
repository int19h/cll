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

Check that each page fits its viewport in both HTML editions. The test opens the files directly with page scripts disabled so it can measure the publication layout without waiting for audio controls. Pass a comparison page's HTML file to check it with its published assets. A width written as `WIDTH@SIZE`, such as `390@32`, checks the pages at that width with a default text size of SIZE px, as on a phone with a larger text size. In these passes, the test also turns hyphenation off and checks that no word breaks between two letters when the run that holds it would fit the text column. A run ends at a space or a hyphen, or where the build's break point after a slash ends the text. A no-break space does not end a run. No word of the book title or of a status badge may break. On a screen narrower than 20em, no element may use two columns. The large-text rules apply only when WIDTH is less than 20 times SIZE. At a pass such as `390@19`, the page keeps its default layout and two-column glossary, so the split-word check can report words that also break on main. At the default text size on a screen of 20em or wider, the test reads the lines of each block that holds a large-text run span, takes the spans out, and fails if a line changes. Only Chromium runs these passes: Playwright cannot set the default text size of WebKit, so WebKit skips them. The selected-format CI workflow checks both complete editions at 320 and 390 px in Chromium and WebKit, and at 325 and 390 px with 32 px text (200%) in Chromium, before uploading HTML. PR CI builds a local DocBook comparison of the fixtures with `scripts/test-local-diff.py`, checks the table and diagram fixture and both comparison variants at 320, 390, and 513 px in both engines and at 325 and 390 px with 32 px text in Chromium, and opens both comparison variants from disk with `tests/browser-local-comparison.cjs` to make sure that stylesheets, pictures, the reading bar, and word cards load from `../xhtml_no_chunks/`. At 325 px with 32 px text, the badge of a status note has the least room of these passes.

```sh
for engine in chromium webkit; do
  CLL_WIDTH_BROWSER="$engine" node tests/browser-page-width.cjs 320,360,412,512,513,568,640,768,390@32 \
    build/xhtml_no_chunks build/xhtml_section_chunks || exit
done
```

Check that comparison edits leave the line count of a fitting desktop table cell alone, using the built HTML stylesheet. PR CI runs this fixture in both engines.

```sh
for engine in chromium webkit; do
  node tests/browser-comparison-wrap.cjs build/xhtml_no_chunks/index.html "$engine" || exit
done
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

The `word-cards-browser` CI job builds a small chapter and runs the definition and hover checks in Chromium. Run this command to make the same checks against the full section edition.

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

### Glossary pop-ups

Set the Playwright variables shown above. Run the commands from the repository root. The browser test opens the HTML edition from disk and compares the card with a copy of the EPUB target.

```sh
./cll_build -n -s -T 'epub xhtml_nochunks' tests/fixtures/word-card-chapter.xml
python3 scripts/check-glossary-popups.py build/cll.epub build/words-data.js
for engine in chromium webkit; do
  node tests/browser-epub-stripped-notes.cjs "$engine" build/epub chapter-word-card-test.html \
    build/xhtml_no_chunks/index.html build/glossary-popup-screenshots
done
```

### EPUB diagrams and raster cover

Set the Playwright variables shown above. Run these commands from the repository root. Use a new directory for each unpacked book.

```sh
./cll_build -n -T epub
unzip -q build/cll.epub -d build/epub-diagrams-test
node tests/browser-epub-diagrams.cjs build/epub-diagrams-test build/epub-diagrams-screenshots
```

WebKit opens the packaged pages with JavaScript disabled. The test varies the reader palette and the system preference independently. It measures contrast from screenshot pixels and checks that the cover page loads the packaged PNG.


To check the fixture chapter in Chromium, run this command after building the
EPUB fixture above:

```sh
node tests/browser-epub-diagrams.cjs build/epub build/epub-diagrams-screenshots chapter-word-card-test.html chromium
```

### EPUB title page

Set the Playwright variables shown above. Run the test on a packaged EPUB
directory. Install Fontconfig and DejaVu Serif (`fontconfig` and
`fonts-dejavu-core` on Ubuntu). The test checks wrapping in bundled Libertine
and DejaVu Serif at 320px, 360px, and 390px, with both the book's padding
and Readium's zero gutter. It tests 100%, 150%, and 200% through reader root
and body settings. Pass `chromium` to use the CI browser.

```sh
node tests/browser-epub-titlepage.cjs build/epub webkit build/epub-titlepage-screenshots
```
