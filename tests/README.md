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

Run these commands from the repository root. See the [native build guide](../docs/build-native.md) for the HTML build tools.

```sh
npm install --prefix /tmp/cll-playwright playwright-core@1.64.1
node /tmp/cll-playwright/node_modules/playwright-core/cli.js install chromium firefox webkit
export PLAYWRIGHT_CORE=/tmp/cll-playwright/node_modules/playwright-core
./cll_build -n -T xhtml_sections
./cll_build -n -T xhtml_nochunks
```

For the word-card tests, start a local HTTP server in a separate terminal.

```sh
python3 -m http.server 18906 --bind 127.0.0.1 --directory build
```

Run the word-card suite with the URL of the single-page edition and the URL of the section directory. The optional last argument saves screenshots and accessibility snapshots.

```sh
for engine in chromium firefox webkit; do
  node tests/browser-word-cards.cjs "$engine" \
    http://127.0.0.1:18906/xhtml_no_chunks/index.html \
    http://127.0.0.1:18906/xhtml_section_chunks/ "build/browser-word-cards/$engine"
done
```

The `word-cards-browser` CI job builds a small chapter with the book’s glossary generator and section HTML stylesheet. It runs the notes and hover tests in Chromium. You can run the same tests against the full section edition.

```sh
node tests/browser-word-cards.cjs chromium --layout-only http://127.0.0.1:18906/xhtml_section_chunks/section-BAI.html
```

The offline suite starts its own server. It checks the service worker, which keeps pages and assets available offline. It uses port 18905 by default.

```sh
node tests/browser-offline.mjs chromium
node tests/browser-offline.mjs firefox
```

If the build folders or port differ, set `CLL_SECTION`, `CLL_SINGLE`, or `CLL_PORT`. See [Offline reading in a browser](../docs/checks.md#offline-reading-in-a-browser) for the checks and other options.
