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

```sh
for engine in chromium firefox webkit; do
  node tests/browser-word-cards.cjs "$engine" \
    http://127.0.0.1:18906/xhtml_no_chunks/index.html \
    http://127.0.0.1:18906/xhtml_section_chunks/ "build/browser-word-cards/$engine" || exit
done
```

Check the listen buttons of examples, glossary entries, and word cards in the same served build. The test needs the fixture build of the `word-cards-browser` CI job below, which has recorded examples. The last argument saves screenshots of the focus rings.

```sh
for engine in chromium firefox webkit; do
  node tests/browser-listen.cjs "$engine" http://127.0.0.1:18906/xhtml_section_chunks/ \
    http://127.0.0.1:18906/xhtml_no_chunks/index.html "build/browser-listen" || exit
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

### Interlinear examples

Set the Playwright variables shown above. `tests/browser-interlinear-reflow.cjs` tests the layout of the examples with word-by-word glosses that wrap. Each example is one or more boxes of word rows. The rows are paired: they share one place, with each gloss under its word. Where the text column is too narrow for the box, the rows stand below each other. The test takes a mode, an engine (`chromium`, `webkit`, or `firefox`), and one or more built pages. It serves each EPUB page as XHTML, as a reader parses it. The comment at the top of the script lists the options of each mode, and `MODE_OPTIONS` in the script lists the options that each mode reads.

- `layout`: every box is in the state that its rules give. The cells, texts, borders, and copy order are right, the copy holds no generated empty line, and each cell is an inline block with its text on the baseline. A pointer at each text hits that text.
- `pagebreak`: the page in columns of a fixed height. No page edge cuts a cell, and in paired rows, each gloss stays on the same page as its word. No box of the picture captions page is split, unless the box is taller than a page.
- `switch`: the four tests of the size switch, on an EPUB page.
- `font`: adds letter spacing based on 8% of each cell text's width in the browser, and checks that paired columns stay aligned.
- `narrow`: text columns from 0 to 9.6em.
- `noclamp`: a browser without `clamp()`, where the rows are always paired.
- `moves`: the cells that extra rules move. With `--against=nolh`, the cells of the full stylesheet against the stylesheet without its `lh` units.
- `find`: the phrase search of the browser inside the examples. Each engine must find each phrase without a space. The test takes a phrase with a space as a phrase across cells: WebKit must find it in both editions, and Firefox online. With `--every`, each engine must find each phrase in both editions. Use it for a phrase inside one cell, such as a phrase across a forced break of a long cell text.
- `captions`: the page of picture captions. In the EPUB, each label stands above its caption. Online, the layout table keeps its columns.
- `fallback`: an EPUB page as Kindle, KOReader, Google Play Books, and Google Play Books on iOS read it.
- `htmlparse`: each EPUB page parsed as XHTML and as HTML gives the same layout.
- `overlay`: each word card that opens from a cell paints above every cell, on an online page.
- `krwidth`: on an EPUB page in the Kindle emulation, each table shows at least as much cell text in its first view as with the base form of the cell `td.kr` (one no-break space, no padding class).
- `ruby`: on a page of the ruby ePub, each ruby paragraph stays inside the text column, and each gloss stands over its word. Each part of a word must have its gloss over it, and a gloss must stand on one line. Chromium breaks a pair at a space or hyphen inside it unless the word (`span.b`) and the gloss (`span.g`) cannot break, and the ruby rules make both `nowrap`. Chromium reads the stylesheet as Kindle does, with the Kindle emulation of the `fallback` mode, and WebKit reads it as Apple Books does. A ruby pair does not break, so the build keeps an example a table if a word or gloss of a pair has more than 26 characters, and the default text sizes are 100% and 125%. At a larger size, a long word or gloss can run past a narrow column. Two neighbouring glosses on one line must be at least 2 px apart (`--gap`), measured without the no-break space at each end of a ruby text. Run this mode in Chromium or WebKit. In Firefox, the box of a ruby word is as tall as its line, so the test cannot see the gloss over it.

The test exits with status 1 and lists the faults if a check fails. The `word-cards-browser` CI job builds the fixture chapter `tests/fixtures/interlinear-reflow-chapter.xml` and runs these commands in Chromium and WebKit. It also runs the `ruby` mode on `tests/fixtures/ruby-breaks-chapter.xml`, which holds three pairs of real pages that Chromium broke inside before each word and gloss stayed on one line: 16.71, 2.95 and the BY entry of chapter 20. `build/epub` is the main ePub, which joins split examples as the online HTML does. `build/epub-tables` is the table ePub, which keeps each printed line of an example a table of its own. `build/epub-ruby` is the ruby ePub, which turns most examples into Lojban words with ruby, each gloss over its word. Its other examples stay tables, and the layout test checks them. With `--a11y`, the layout test checks that the joined example of the fixture lists the whole Lojban row first, on each page outside an `epub-tables` folder.


```sh
./cll_build -n -s -T 'xhtml_sections xhtml_nochunks epub epub_tables epub_ruby' tests/fixtures/interlinear-reflow-chapter.xml \
  tests/fixtures/ruby-breaks-chapter.xml
reflow=chapter-interlinear-reflow-test.html
for browser in chromium webkit; do
  node tests/browser-interlinear-reflow.cjs layout "$browser" build/xhtml_no_chunks/index.html --fonts=book --sizes=100,200 --a11y
  node tests/browser-interlinear-reflow.cjs layout "$browser" build/xhtml_no_chunks/index.html --fonts=book --sizes=100 --widths=600,1000 --media=print
  node tests/browser-interlinear-reflow.cjs layout "$browser" "build/epub/$reflow" --fonts=book --sizes=100,200 --a11y
  node tests/browser-interlinear-reflow.cjs layout "$browser" "build/epub-tables/$reflow" --fonts=book --sizes=100,200 --a11y
  node tests/browser-interlinear-reflow.cjs layout "$browser" "build/epub-ruby/$reflow" --fonts=book --sizes=100,200 --a11y
  node tests/browser-interlinear-reflow.cjs ruby "$browser" "build/epub-ruby/$reflow"
  node tests/browser-interlinear-reflow.cjs ruby "$browser" build/epub-ruby/chapter-ruby-breaks-test.html
  node tests/browser-interlinear-reflow.cjs pagebreak "$browser" "build/epub/$reflow" --variant=full
  node tests/browser-interlinear-reflow.cjs pagebreak "$browser" "build/epub/$reflow" --variant=playbooks
  node tests/browser-interlinear-reflow.cjs overlay "$browser" "build/xhtml_section_chunks/$reflow"
  node tests/browser-interlinear-reflow.cjs find "$browser" "build/xhtml_section_chunks/$reflow" "build/epub/$reflow" '--phrases=ckule|cmalu nixli ckule'
  node tests/browser-interlinear-reflow.cjs captions "$browser" "build/xhtml_section_chunks/$reflow" "build/epub/$reflow"
  node tests/browser-interlinear-reflow.cjs fallback "$browser" "build/epub/$reflow" "build/epub-tables/$reflow" "build/epub-ruby/$reflow"
  node tests/browser-interlinear-reflow.cjs krwidth "$browser" "build/epub-tables/$reflow" "build/epub-ruby/$reflow"
  node tests/browser-interlinear-reflow.cjs htmlparse "$browser" "build/epub/$reflow" "build/epub-tables/$reflow" "build/epub-ruby/$reflow"
  node tests/browser-interlinear-reflow.cjs moves "$browser" "build/epub/$reflow" --against=nolh
done
```

The CI job builds other fixture chapters in the same command. The `switch`, `font`, `narrow`, and `noclamp` modes do not run in CI. Run them, and the other modes, on the pages of a full build when you change the layout.

#### Reader models E1 and E2

The modes that add `--css` to every page they open also take `--reader=E1` or `--reader=E2`: `layout`, `pagebreak`, `switch`, `font`, `narrow`, `find`, `captions`, `htmlparse`, and `fallback`. Each model adds rules before `--css` that make a desktop engine place the cells as Apple Books does. The `moves` mode adds the model to both sides of its comparison, so the model is not part of the change under test. The `noclamp` and `overlay` modes open their pages without the added rules, so they stop with an error at `--reader`. Each mode also stops with an error at an option that it does not read. A run that makes no check fails, for example a run with an empty list of pages, widths, sizes, or shifts, or `--steps=0`. A `layout` or `moves` run that finds no example on its pages also fails.

- E1 forces each cell (`.ix .k`) to be an inline block on the baseline. A browser places a cell by its `vertical-align`. Apple Books places an inline-block cell by the baseline of its last line box, whatever `vertical-align` says. In a row whose cells have different line counts, a cell with fewer lines then sits lower than its neighbors, unless the build gives it empty lines (the `bN` classes of the EPUB).
- E2 is E1, and it also forces the empty mark of an empty cell (`.ix .k > .z`) onto the baseline. An empty inline block has its baseline at its bottom edge, so without its generated line the mark raises its line.

The models cover the placement of a cell only. They do not model the line spacing or the fonts of a reader. The reader probe below cannot show this class of faults, because Apple Books lays out a document that runs a script differently.

The `interlinear-reader-model` CI job builds chapters 1 and 5 with the fixture chapter and runs these commands:

```sh
./cll_build -n -s -T 'xhtml_sections xhtml_nochunks epub' chapters/01.xml chapters/05.xml tests/fixtures/interlinear-reflow-chapter.xml
reflow=chapter-interlinear-reflow-test.html
for browser in chromium webkit; do
  node tests/browser-interlinear-reflow.cjs layout "$browser" "build/epub/$reflow" \
    build/epub/section-captions.html build/epub/section-ke-grouping.html build/epub/section-me-selbri.html \
    --reader=E2 --fonts=book,wide --sizes=100,125 --widths=320,390 --pointer=none
  node tests/browser-interlinear-reflow.cjs fallback "$browser" \
    build/epub/section-captions.html build/epub/section-ke-grouping.html build/epub/section-me-selbri.html \
    --emulations=playbooks --widths=320,390 --sizes=125
done
for browser in chromium webkit firefox; do
  node tests/browser-interlinear-reflow.cjs find "$browser" \
    build/xhtml_section_chunks/section-captions.html build/epub/section-captions.html \
    '--phrases=The-previous-sentence' --every
  node tests/browser-interlinear-reflow.cjs find "$browser" \
    build/xhtml_section_chunks/section-me-selbri.html build/epub/section-me-selbri.html \
    '--phrases=cusku be do' --every
done
```

The fixture, the picture captions page (section 1.7), and section 5.10 hold rows whose cells have different line counts. Section 5.10 also holds forced breaks of long cell texts: without the generated line feed of its breaks, the layout step finds faults there. Section 5.5 holds Example 5.34, whose empty cells test the empty marks. The fallback step runs the Google Play Books emulation, with no `@supports` block and no `@media not amzn-kf8` block, on the three book pages at 320 and 390 px and 125%. A size group (the classes `gW-H`, `hW-H`, and `kW-H`) sets the state of a box from the text column and the text size. The generator writes the size groups in three blocks: for an ordinary screen, an upright screen, and an upright phone. Under this emulation, the order of these blocks decides whether a box keeps its rows paired. The find steps search phrases across a forced break. The build breaks such a text with an empty `span.fb` and a generated line feed, so the text stays one run for search, copy, and screen readers.

### Reader probe for interlinear examples

No desktop browser shows every fault of an EPUB reader. The probe tool
copies a built EPUB and adds the script `tests/interlinear-probe.js` to four
pages: `section-captions.html` (section 1.7),
`section-pretty-school-groupings.html` (section 5.16),
`section-logical-connection.html` (section 5.6), and
`section-sample-dialogue.html` (section 13.15). The copy has its own title
and identifier. The default title ends with the first eight hex digits of
the SHA-256 of the built EPUB. The identifier follows the built EPUB and the
script. Open the copy in a reader that runs scripts. At the top of each
probe page, a panel shows the count of boxes (tables) of interlinear
examples, the count of faulty boxes, and the first five faults.

The script finds the cells of a line by their horizontal order: a cell
continues the line if it starts at the border of the cell before it and
overlaps it vertically. So a line of one cell, a new page column,
and a new page are not faults. The script reports a fault in these cases,
each with a tolerance of 0.02em:

- A cell starts higher or lower than the first cell of its line.
- Where the rows are paired, a cell of a later row does not start at the
  top of the cell of the first row in its column.
- Where the rows are paired, the text of a row starts above the bottom of
  the text over it.

A reader can lay out a document that runs a script differently from one
without scripts. Apple Books does: it places the cells of a row whose cells
have different line counts, or of a row with an empty cell, differently in
the probe pages. So the probe's faults for such rows are not evidence about
the book itself. Compare those rows in the built EPUB, which runs no script.

The copy is a test tool. The release build does not make it.

```sh
python3 tests/make-interlinear-probe.py [--title=TEXT] build/cll.epub build/cll-probe.epub [PAGE ...]
```

`--title=TEXT` sets another title, and it must come before the built EPUB.
The tool stops if the output file exists. To probe other pages, name them
after the output file. A `PAGE` is a file name inside the EPUB, such as
`section-gismu.html`.
