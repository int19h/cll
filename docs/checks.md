# Checks and tests

The `checks` workflow (`.github/workflows/checks.yml`) runs on every pull request to `main` and on every push to `main`.
This page lists each check that it runs, what the check tests, and the command that runs it locally.
Run the commands from the repository root.
None of them builds the book, except [whole-book-validation](#whole-book-validation), which merges and preprocesses the whole book, validates it, and renders the GFM edition from the validated pair.

## Tools

The workflow uses these tools.
Install the tools for the checks that you want to run.

- Python 3 and Pillow. On Debian and Ubuntu, Pillow is `python3-pil`.
- Python 3, `curl`, and `flock` for the ePub packaging test. On Debian and Ubuntu, `flock` comes from `util-linux`.
- `xmllint` and `zip`. On Debian and Ubuntu, `xmllint` is in `libxml2-utils`.
- Ruby 3.3 with Nokogiri 1.18.8: `gem install --no-document nokogiri:1.18.8`.
- `xsltproc`, for the ePub navigation check. On Debian and Ubuntu, it is in the `xsltproc` package.
- Node.js 24.
- For the parser checks, a checkout of [ilmentufa](https://github.com/lojban/ilmentufa) at the commit that the workflow pins (see [Parser probes](#parser-probes)).

The WeasyPrint and Typst checks install their own pinned tools, as described in their sections.

## Quick run

These commands cover the checks that need Python with the packages above, Ruby with Nokogiri, `xmllint`, `xsltproc`, `zip`, `unzip`, and Node.js.
The first two lines join the book into one file and check it with `xmllint`.
In CI, a problem makes the workflow print the `xmllint` output.
Locally, read the output for warnings that contain `not defined`, `parser error`, or `already defined`.

```sh
mkdir -p build
scripts/sync-build-xml.sh xml build/xml
cp -pr dtd build/
{ cat scripts/header.xml chapters/*.xml; echo '</book>'; } > build/book-assembled.xml
xmllint --loaddtd --noent --noout build/book-assembled.xml; rm build/book-assembled.xml
python3 scripts/test-single-output-folder.py
python3 scripts/test-build-actions.py
ruby scripts/test-build-workflow.rb
python3 scripts/test-makefile.py
python3 scripts/test-safe-rm-tree.py
python3 scripts/test-safe-rmtree.py
python3 scripts/test-chapter-pictures.py
ruby scripts/test-lint-mathml-tokens.rb
ruby scripts/lint-mathml-tokens.rb chapters/*.xml
ruby scripts/test-inline-math.rb
ruby scripts/test-lint-place-names.rb
ruby scripts/lint-place-names.rb chapters/*.xml
ruby scripts/test-lint-selmaho-markup.rb
ruby scripts/lint-selmaho-markup.rb chapters/*.xml
ruby scripts/test-lint-punctuation-spacing.rb
ruby scripts/lint-punctuation-spacing.rb chapters/*.xml
python3 scripts/test-lint-undotted-cmevla.py
python3 scripts/lint-undotted-cmevla.py chapters/*.xml
python3 scripts/test-extract-examples.py
python3 scripts/check-cross-reference.py chapters/21.xml
python3 scripts/test-check-cross-reference.py
python3 scripts/lint-status-markup.py chapters/*.xml
python3 scripts/test-lint-status-markup.py
python3 scripts/test-status-rendering.py
python3 scripts/test-role-matching.py
python3 scripts/test-lint-parallel-text.py
python3 scripts/lint-parallel-text.py chapters/*.xml
python3 scripts/test-html-head.py
python3 scripts/check-peg-grammar.py
python3 scripts/test-check-peg-grammar.py
python3 scripts/test-build-pins.py
scripts/check-edition-branding.sh
scripts/install-epub-font-tools.sh build/epub-font-tools
python3 scripts/test-build-epub.py CoverRendering FontToolInstaller
build/epub-font-tools/bin/python scripts/test-build-epub.py FontSubsets EpubAssets
build/epub-font-tools/bin/python scripts/check-interlinear-reflow.py self-test
python3 scripts/test-epubcheck.py
python3 scripts/test-epub-nav.py
python3 scripts/test-xml-prince-postprocess.py
python3 scripts/test-offline-list.py
python3 scripts/test-nokogiri-spaces.py
ruby scripts/test-html-format.rb
ruby scripts/test-html-table-spans.rb
ruby scripts/test-html-link-previews.rb
ruby scripts/test-html-example-audio.rb
ruby scripts/test-interlinear-reflow.rb
ruby scripts/test-html-large-text-breaks.rb
ruby scripts/test-lint-gloss-columns.rb
ruby scripts/lint-gloss-columns.rb chapters/*.xml
ruby scripts/test-lint-index-types.rb
ruby scripts/lint-index-types.rb chapters/*.xml
ruby scripts/test-merge-branding.rb
ruby scripts/test-partial-references.rb
ruby scripts/test-generate-glossary.rb
ruby scripts/test-lint-word-spellings.rb
ruby scripts/lint-word-spellings.rb chapters/*.xml
ruby scripts/test-jbophrase-frames.rb
ruby scripts/test-cmavo-list-links.rb
ruby scripts/test-lint-a01-word-lists.rb
ruby scripts/lint-a01-word-lists.rb chapters/a01.xml
ruby scripts/test-docbook-to-context.rb
python3 scripts/test-context-assets.py
python3 scripts/test-build-version.py
node tests/test-run-probes.js
node tests/test-listen-buttons.js
node tests/test-offline-worker.js
node tests/test-offline-register.js
node tests/test-prince-index-guard.js
node tests/test-prince-index-prep.js
node tests/test-prince-index.js
```

## xml-wellformed

| Check | What it tests | Command |
| --- | --- | --- |
| Build workflow | The format selection, preview guard, and helper scripts of the "Build selected formats" workflow, and its action pins, permissions, and timeouts | `python3 scripts/test-build-actions.py` and `ruby scripts/test-build-workflow.rb` |
| Build helpers | The XHTML post-processors stop after a tool fails. They keep the original page. `cll_build` reports a failed comparison and exits with that status. `cll_build -j` refreshes `dictionary/all_words.xml`. `Gemfile.lock` matches the Docker gem pins. | `python3 scripts/test-build-helpers.py` |
| Container names | Each container run uses a name unique to the run, only its own container is stopped and removed (found by name, verified by its `cll.run` label), each run asks the engine for its image ID instead of reading engine-written files, and each build carries a run-unique extra tag that the run removes at exit. | `python3 scripts/test-container-names.py` |
| Makefile | The archive recipes and incremental inputs, and the parse-time guard that stops `make` when `builddir` is empty, `/`, or outside the checkout build folder | `python3 scripts/test-makefile.py` |
| Recursive deletes | `scripts/safe-rm-tree.sh` refuses an empty or glob path, `/`, the home folder, a repository root, and any path outside its `--root`; a symbolic link path is unlinked and its target kept | `python3 scripts/test-safe-rm-tree.py` |
| Chapter artwork | Chapters 1 to 21 each use one chapter picture. Each picture is a large RGBA PNG in `assets/media/`. No unreferenced chapter picture is shipped. The chapter 2 diagram keeps its size and padding. `sources/art/` holds the diagram source `chapter-2-diagram.svg` and no other `chapter-*.svg`. | `python3 scripts/test-chapter-pictures.py` |
| MathML glyphs | Chapter math uses explicit glyphs for minus signs, primes, and multiplication stars. | `ruby scripts/lint-mathml-tokens.rb chapters/*.xml` |
| Built MathML | Inline MathML is inside a math-only box and shares a keep group with the adjacent unspaced text, including marks generated by DocBook. EPUB formulas protect compound fraction rows and give invisible operators zero-width boxes. A block formula stays one MathML object across visual line breaks. The EPUB check compares its tokens and fraction boundaries with the source XHTML. Multi-child roots have one outer row. Full HTML, EPUB, Prince, and WeasyPrint builds run this check. The fixture checks EPUB display math and checks inline math separately in pages, HTML card data (`--expect-cards`) and EPUB glossary pop-up targets (`--expect-glossary`). | `python3 scripts/test-check-mathml-output.py` and `python3 scripts/check-mathml-output.py [--expect-cards] [--expect-glossary] [--epub-source XHTML_DIR] OUTPUT ...` |
| Glossary pop-ups | The EPUB glossary stays in reading order. Its definitions and examples match the HTML card table. Each word link points to a glossary definition marked as a footnote. | `python3 scripts/check-glossary-popups.py build/cll.epub build/words-data.js` |
| Place names | Chapter place names use `<place>x1</place>`. | `ruby scripts/lint-place-names.rb chapters/*.xml` |
| selma'o and cmavo markup | Every `<selmaho>` holds a selma'o name (or `+`/`/` combination, or the chapter 19 terminator placeholders `various` and `(none)`), and no Lojban `<cmavo>` holds a selma'o name. | `ruby scripts/test-lint-selmaho-markup.rb` and `ruby scripts/lint-selmaho-markup.rb chapters/*.xml` |
| Punctuation spacing | No whitespace (newline or spaces) separates an inline element end (`/>` or `</…>`) from following prose punctuation (`,`, `.`, `;`, `:`, `)`, `]`, `!`, `?`, `”`, `’`), or opening punctuation (`(`, `[`, `“`, `‘`) from a following inline element; no line break precedes prose closing punctuation inside a text node; and no whitespace sits at the inner leading/trailing edges where the renderer supplies punctuation or separators (`<quote>`, `<citetitle pubwork="article">`, inline `<simplelist>/<member>` next to a comma or outer boundary, bracketed `<elidable>`, `<indexterm>` fields `primary`/`secondary`/`tertiary`/`see`/`seealso`, and non-empty `<title>`), skipping Lojban/interlinear, verbatim/literal, and math elements, quoted Lojban (`xml:lang="jbo"`), ellipses (`...`), and Lojban pause-dot words. `--fix` joins matching punctuation in place. | `ruby scripts/test-lint-punctuation-spacing.rb` and `ruby scripts/lint-punctuation-spacing.rb chapters/*.xml` |
| Guarded recursive delete | `scripts/safe_rmtree.py` refuses an empty root or path, a root or path with a control character, `/`, the home folder, a repository root, a glob, a path outside the root, and a path that escapes through `..` or a symbolic link. A symbolic-link path is unlinked without touching its target. | `python3 scripts/test-safe-rmtree.py` |
| Well-formed book | The book header and all chapters together are well-formed XML, with no undefined entity and no duplicate ID | See [Quick run](#quick-run) |

The book check joins `scripts/header.xml`, every `chapters/*.xml` file, and a closing `</book>` into one file.
`xmllint` reports undefined entities and duplicate IDs only as warnings, so the workflow searches its output for them and fails on a match.

## word-cards-browser

This job builds small fixture chapters in both HTML forms and the ePub, and runs browser tests on them.
This section lists its checks of the examples with word-by-word glosses.
[tests/README.md](../tests/README.md#interlinear-examples) describes the browser test, its modes, and the commands that the job runs.

| Check | What it tests | Command |
| --- | --- | --- |
| Interlinear markup | The examples of the fixture build have the form of the layout, and the word columns of the section pages equal those of the main and table ePub files. The main ePub joins split examples, so its pages have the same boxes as the section pages. The ruby ePub has no `rb`, `rtc`, nested ruby, MathML in ruby or `br` in a ruby text, keeps a box only where it cannot use ruby, and has the words and glosses of the section pages in order. The cell `td.kr` of each ePub box has the content and the top padding class that its rows and their lines give. The line count classes of each cell agree with its forced breaks, the room, width, and group classes agree with the line counts and the widths of the cells, and the stylesheet of each output folder has exactly one rule for each class or class pair that an example uses, and no rule of those families that no example uses. The classes are those of the cells, the rows, and the boxes | `build/epub-font-tools/bin/python scripts/check-interlinear-reflow.py markup build` |
| Interlinear layout rules | The guard of the layout rules, on the stylesheet of the HTML and of the ePub. The rules of a column width, a row room, a width group, and a size group have the exact values that their class names give, also as members of a selector list. A rule of empty lines (a selector that ends in `.bN::after`, with no `content`) must have a single selector, and the exact margins and priority of its classes. Each other layout rule, in each block, has the exact declarations, in order and with their priority, of `scripts/interlinear-reflow-fixed-epub.css` or `scripts/interlinear-reflow-fixed-online.css`, and the fixed rules stand in the order of that file. The guard fails on a layout rule that it cannot classify. Each fault of a fixed rule names the file of its edition and the command that rewrites it. A selector list that mixes numbered and other selectors also fails, and its fault says to split the rule. The size groups stand in the order of the generator: ordinary screen, upright, upright phone. In any block, no rule other than the rule of the forced break (`.ix .k > .c .fb::before`) may set `content`, `white-space`, or `display` if its subject has the element `span`, `*`, or none, no ID or attribute, and no class other than `fb`. Outside the layout rules, a rule fails if it sets `display`, `position`, `float`, or `white-space` and its selector names an example, for example with `.ix`. Apart from that check, the guard does not see a rule of another shape outside the layout rules, such as `div.fb`, `span.fb.other`, or an attribute selector on `class`. The reader-model layout step on section 5.10 finds a lost forced break from any rule. The rules of the ruby paragraphs (`.exr`, `.exx`) stand only in the ePub stylesheet, at the top level, with the exact text of `RUBY_RULES` in the script | `build/epub-font-tools/bin/python scripts/check-interlinear-reflow.py css build/xhtml_no_chunks/final.css online`, and the same command with `css build/epub/final.css epub`, `css build/epub-tables/final.css epub` and `css build/epub-ruby/final.css epub` |
| Interlinear browser tests | The layout, page breaks, word cards, phrase search, picture captions, reader emulations, HTML parse, and `lh` units of the fixture examples, in Chromium and WebKit. In the Kindle emulation, each table of the table ePub shows at least as much cell text in its first view as with the base form of `td.kr` | `node tests/browser-interlinear-reflow.cjs MODE ENGINE PAGE...` (see [tests/README.md](../tests/README.md#interlinear-examples)) |
| No vertical scrollbar on sideways-scrolling boxes | Every sideways-scrolling box of the scrollbar fixture (an example ending with its word rows, one ending with a display fraction with a square root, one ending with a translation, display equations, preformatted lines, and a standalone table) has no vertical overflow and clips no descendant at 1280, 768 and 390 px and at 100% and 125% text, in Chromium and WebKit, in the online book and the three ePubs; a too-wide equation still scrolls sideways, and the distance from the last content of an example or equation to what follows it equals its distance on main (issue #591) | `node tests/browser-scrollbars.cjs ENGINE build/xhtml_section_chunks/chapter-scrollbar-test.html build/epub/chapter-scrollbar-test.html build/epub-tables/chapter-scrollbar-test.html build/epub-ruby/chapter-scrollbar-test.html` |

### A change of the fixed layout rules

If you change a fixed rule in `scripts/interlinear_reflow_css.rb`, or add one, the layout rule check fails until the files of the fixed rules agree. Then do these steps:

1. Build both HTML forms and the ePub, for example with `./cll_build -n -s -T 'xhtml_sections xhtml_nochunks epub'` and the fixture chapters of the CI job.
2. Run the `css` checks of the table above. The next command does not run them, so it would copy a faulty rule into the files.
3. Run `"${CLL_EPUB_FONT_PYTHON:-build/epub-font-tools/bin/python}" scripts/check-interlinear-reflow.py golden build`. The command writes the fixed rules of `build/epub/final.css` and `build/xhtml_no_chunks/final.css` to `scripts/interlinear-reflow-fixed-epub.css` and `scripts/interlinear-reflow-fixed-online.css`, in the form that the check compares.
4. Read the diff of the two files. It must show only the change that you intended.
5. Commit the diff together with the generator change, so that the reviewer sees each changed rule.

The command writes each layout rule whose values the guard does not derive, also a rule with a numbered class. Such a rule does not belong in these files: derive its values in `class_declarations` in the guard instead, and run the command again.

## interlinear-reader-model

This job builds chapters 1 and 5 with the interlinear fixture chapter, in both HTML forms and the ePub. [tests/README.md](../tests/README.md#reader-models-e1-and-e2) describes the reader models and the commands.

| Check | What it tests | Command |
| --- | --- | --- |
| Interlinear cells as Apple Books places them | The layout test under the reader model E2 (each cell and each empty mark on the baseline), on the fixture, the picture captions page, section 5.5 (empty cells), and section 5.10 (forced breaks), in Chromium and WebKit | `node tests/browser-interlinear-reflow.cjs layout ENGINE PAGE... --reader=E2 --fonts=book,wide --sizes=100,125 --widths=320,390 --pointer=none` |
| Size groups as Google Play Books reads them | The fallback test with the Google Play Books emulation (no `@supports` block and no `@media not amzn-kf8` block) on the picture captions page, section 5.5, and section 5.10, at 320 and 390 px and 125%, in Chromium and WebKit: each box is in the state that the size groups give, which depends on the order of their blocks | `node tests/browser-interlinear-reflow.cjs fallback ENGINE PAGE... --emulations=playbooks --widths=320,390 --sizes=125` |
| Phrase search across a forced break | Each engine finds "The-previous-sentence" and "cusku be do" in both editions, across the forced break of a long cell text, in Chromium, WebKit, and Firefox | `node tests/browser-interlinear-reflow.cjs find ENGINE PAGE... --phrases=PHRASE --every` |

## cmevla-dot-lint

| Check | What it tests | Command |
| --- | --- | --- |
| Dotside lint self-test | The lint below, on small fixtures | `python3 scripts/test-lint-undotted-cmevla.py` |
| Dotside lint | A name after `la`, `lai`, `la'i`, or `doi` has a dot on both sides, as the dotside rule requires | `python3 scripts/lint-undotted-cmevla.py chapters/*.xml` |
| Example extraction | `scripts/extract-examples.py`, which the example parse below uses | `python3 scripts/test-extract-examples.py` |
| EBNF cross-reference | Chapter 21's EBNF rules, their anchors, and the printed cross-reference agree | `python3 scripts/check-cross-reference.py chapters/21.xml` |
| EBNF cross-reference self-test | The check above fails on planted defects | `python3 scripts/test-check-cross-reference.py` |
| Status markup | The `role="status-note"` and `condition` markup follows [status-markup.md](status-markup.md) | `python3 scripts/lint-status-markup.py chapters/*.xml` |
| Status markup self-test | The lint above, on fixtures | `python3 scripts/test-lint-status-markup.py` |
| Status rendering | The XSL turns each `condition` into per-status classes, data attributes and the text label for every status; the CSS gives each status its own glyph; no stylesheet or build script sets a DocBook `profile.*` parameter, which would put status notes at risk of being profiled out | `python3 scripts/test-status-rendering.py` |
| Role token matching | `xml/docbook2html_config_common.xsl` matches `@role` by whitespace-separated token membership and preserves extra role tokens as HTML classes | `python3 scripts/test-role-matching.py` |
| Parallel-text lint self-test | The lint below, on fixtures | `python3 scripts/test-lint-parallel-text.py` |
| Parallel-text roles | Every `<informaltable>` outside `<example>` in Appendix A carries `role="parallel-text"`, and `role="parallel-text"` is not used elsewhere | `python3 scripts/lint-parallel-text.py chapters/*.xml` |
| HTML head | The HTML links the offline script and uses native math | `python3 scripts/test-html-head.py` |
| PEG grammar | The word-form grammar printed in chapter 21 matches `tests/fixtures/peg-morphology.peg` rule for rule | `python3 scripts/check-peg-grammar.py` |
| PEG grammar self-test | The check above detects corrupted copies | `python3 scripts/test-check-peg-grammar.py` |
| Container pins | The Dockerfiles keep their fixed image digest, package snapshot, and ConTeXt inputs (see [build-pins.md](build-pins.md)) | `python3 scripts/test-build-pins.py` |

The dotside lint is a heuristic.
It treats a word that ends in a consonant after one of those cmavo as a name.
`scripts/lint-undotted-cmevla.allow` lists known cases, with a maximum count for each.
If a file has more cases than the list allows, the lint fails.
Do not add entries for new text.

The status lint reports a `status-note` without `condition` as a warning, and the warnings do not fail the job.

## edition-branding

| Check | What it tests | Command |
| --- | --- | --- |
| Edition branding | The PDF running head, the ePub, the outlined README cover, and the square and 2:1 social previews name this edition from `.env`, and never the first edition. The check asserts the `<title>` element of the cover and of each preview, and compares the whole SVG tree of the cover and of each preview, in document order, with the committed snapshot `scripts/branding-paint-snapshot.txt`, by the one rule in `scripts/branding_paint.py`: one entry per element, with its tag and every attribute, except the short list of geometry, text, and structural attributes in that module (positions, sizes, path data, transforms, font properties, text content, IDs, and references), which carry no paint. An attribute in neither group fails the check and asks for it to be classified in that module. Text and span elements get no entry and must carry no attribute outside that list, except the author credit (the second credits text on the cover), which must keep its white fill exactly there; and the stroke width is left out only of a title group that carries a stroke (the English title outline, whose width follows the title scale). Text content, positions, and transforms are never recorded anywhere, so a change of `TITLE` or `SUBTITL` needs no snapshot change, and any paint change fails, however thin. After a deliberate design change, refresh the snapshot with `CLL_UPDATE_PAINT_SNAPSHOTS=1 python3 scripts/test-build-epub.py CoverRendering.test_generated_paint_snapshots`, regenerate the README cover with the command below, and commit both results with the design change; no code change is needed | `scripts/check-edition-branding.sh` |
| ePub packaging | The cover and the social previews render their diphthongs and space their blocks and lines by the layout rules, sample their backdrop colors (the green field and the black part under or beside it, with no cover green inside the logo box), and `assets/media/readme-cover.svg` matches a fresh render from `.env`, compared element by element in document order with the same attribute rule and also by rendered pixels (`python3 scripts/test-build-epub.py CoverRendering`). In that comparison only the outlined English title paths are normalized: they are found by structure (unfilled stroked root children whose transform no filled root child shares), their count, path data, positions, transform, and stroke width may follow the branding, every other attribute of theirs is compared, and every one of their strokes must be black. The packager keeps referenced fonts and checks glyph coverage against the final content | See the ePub test commands above |
| Interlinear layout guard self-test | The markup check and the guard of the interlinear layout rules reject each planted defect, in a sample page and in sample stylesheets of both editions from the real generator. The guard rejects, among others, a grid cell and a cell text off the baseline | `build/epub-font-tools/bin/python scripts/check-interlinear-reflow.py self-test` |
| EPUBCheck pin and status | The installer rejects a bad archive before extraction. A warning is printed and the build continues. An error stops the build. CI installs the pinned checker first. If `CI` is set and the jar is missing, the live check fails. A missing spine page fails the real checker | `./scripts/install-epubcheck.sh build/tools/epubcheck` and `python3 scripts/test-epubcheck.py` |

To refresh `assets/media/readme-cover.svg` after a cover or `.env` branding change, run:

```bash
read_var() { grep "^$1=" .env | head -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'; }
TITLE="$(read_var TITLE)" ZBALERMORNA_TITLE="$(read_var ZBALERMORNA_TITLE)" REVISER="$(read_var REVISER)" AUTHOR="John Woldemar Cowan" ruby scripts/epub_branding.rb readme-cover > assets/media/readme-cover.svg
```

`scripts/check-edition-branding.sh` checks that `assets/media/readme-cover.svg` is well-formed `432x600` SVG with all text converted to outlines, and compares it with a fresh render element by element as described above. `python3 scripts/test-build-epub.py CoverRendering` (`test_readme_cover_matches_fresh_render`) makes the same comparison and also compares the rendered pixels. The paint comparison catches the three thin logo borders (the red and blue ring outlines and the arrow outline), which are thinner than the `432x600` pixel comparison can see; `test_readme_cover_rejects_thin_border_recolor` and `test_readme_cover_rejects_stroke_width_change` show a recolored and a narrowed ring border failing. `test_paint_snapshot_rejects_paint_changes` keeps the generated-image cases: the ring-outline swap (in the cover and only in the wide preview), the ring swap, the cover title outline recolor, a fill on one Zbalermorna title text (cover and square preview), a stroke on one English title text, the credits author/"by" fill swap, a fill on one wide-preview tspan, `blue + red` changed to `blue + blue` in one masked redraw region, a fill on one wide-logo circle, a `filter` on the wide logo and on one square title text, a `text-decoration` on that text, and a `stroke-width` on the square title group. `test_readme_cover_rejects_filter_and_outline_opacity` keeps a `filter` on one README ring border and an `opacity` on one outlined title path, and `test_design_change_needs_only_data_refresh` shows both ring outer widths changed from 20 to 21 passing after only the snapshot refresh and the README regeneration above. `test_shell_check_accepts_other_branding` runs the shell check after a README refresh under two other titles with an empty `SUBTITL`, and it passes with no snapshot change.

## epub-nav

| Check | What it tests | Command |
| --- | --- | --- |
| ePub navigation document | The stylesheets write `toc.xhtml` from the DocBook source. The entries match the visible table of contents. `scripts/check_epub_nav.rb` rejects a broken navigation document or spine | `python3 scripts/test-epub-nav.py` |

The check needs `xsltproc` as well as Ruby and Nokogiri.

## prince-postprocess-smoke

| Check | What it tests | Command |
| --- | --- | --- |
| Prince postprocessor | `scripts/xml_prince_postprocess.rb`, the last step before Prince, on `tests/fixtures/xml-prince-postprocess.xhtml` | `python3 scripts/test-xml-prince-postprocess.py` |
| Offline file list | `scripts/xhtml_postprocess_offline.rb` writes `sw.js` for one HTML folder. It stops for a missing file or an unsafe name. It stops for a path that starts with `/`. It stops for a reference in a form it does not read, or for a precache above 20 MiB | `python3 scripts/test-offline-list.py` |
| Nokogiri spaces | The Ruby build scripts keep the spaces between inline elements | `python3 scripts/test-nokogiri-spaces.py` |
| Large-text break points | The HTML build adds an empty span after a heading label such as "Chapter 10." and after a slash between two words, outside tables, examples, code and Lojban text. Only with a large text size does the stylesheet give the span a zero-width space, as generated content, so copied text never contains it. A second span around the run, between two points where a line can already break, keeps the hyphenation of the plain text. The browser page-width test checks the layout with a `WIDTH@SIZE` pass, such as `325@32`: no page is wider than the screen, no word that fits its line breaks between two letters, and no word of the book title or of a status badge breaks. That promise holds only where the large-text rules apply, on a screen narrower than 20 times the text size (WIDTH < 20 × SIZE). At `340@17`, `360@18` or `390@19` the page keeps its default layout, the glossary keeps two columns, and the test can report words that also break on main | `ruby scripts/test-html-large-text-breaks.rb` and `node tests/browser-page-width.cjs WIDTH[@SIZE],... HTML-DIRECTORY` |
| HTML formatter | The formatter indents only between visible blocks. The guard rejects every other change. The stylesheet test recomputes the exclusion set and the whitespace-freeze set. If `origin/pages` is missing, that test fails and names `git fetch origin pages` | `ruby scripts/test-html-format.rb` |
| HTML table spans | The cleanup step drops an empty `colgroup` and replaces the placeholder colspan with the real column count of the table | `ruby scripts/test-html-table-spans.rb` |
| HTML link previews | The cleanup step makes text-only tags from page prose and adds them to the HTML head | `ruby scripts/test-html-link-previews.rb` |
| Recorded examples | In the chapter and section forms, the cleanup step marks each numbered example whose `xml:id` appears in `scripts/example-recordings.tsv`, and whose Lojban text still matches the recording's source text, with `data-audio`, so that the script can add its listen button at load | `ruby scripts/test-html-example-audio.rb` |
| Interlinear layout | The step that turns each example with word-by-word glosses into one or more boxes of rows and cells, and the generator of its style rules | `ruby scripts/test-interlinear-reflow.rb` |
| Gloss columns self-test | The lint below, on fixtures | `ruby scripts/test-lint-gloss-columns.rb` |
| Gloss columns | Each gloss line has the same number of columns as every `jbo` line in the stack directly above it (no missing or extra gloss columns), and structural words such as `cu` and terminators have suitable glosses (see [markup-tags.md](markup-tags.md#interlinear-gloss)) | `ruby scripts/lint-gloss-columns.rb chapters/*.xml` |
| Index types self-test | The lint below, on fixtures | `ruby scripts/test-lint-index-types.rb` |
| Index types | Every hand-written `indexterm` has the type `general` or `lojban-word`, the only two indexes that the build makes | `ruby scripts/lint-index-types.rb chapters/*.xml` |
| Branding values | `.env` values with `&`, `'`, `=` and quotes reach the title page unchanged and as well-formed XML | `ruby scripts/test-merge-branding.rb` |
| Partial builds | With `-t` and `-s`, every cross-reference to an omitted target is replaced, so a single chapter passes validation | `ruby scripts/test-partial-references.rb` |
| Glossary | If the generator, `scripts/util.rb`, or the pronunciation recordings change, the glossary cache changes. Spellings with the same ID share one entry only when each of them matches that dictionary word exactly or differs from it only in outer pause dots (bare `y` and `.y.`); a spelling with no match of its own is reported missing and its group gets no entry, so it never links through a group mate to another word (`.i.ov` is not the name `.i,ov`, even beside `i,ov` or `.i,ov`) | `ruby scripts/test-generate-glossary.rb` |
| Word spellings self-test | The lint below, on fixtures | `ruby scripts/test-lint-word-spellings.rb` |
| Word spellings | Lojban text has no CGV sequence (a consonant, a glide, and a vowel). Every word with a comma between two vowels appears in `scripts/reviewed-comma-words.json`. It does not check commas next to consonants. It reads only Lojban elements such as `jbo`, `valsi`, and `jbophrase`. It skips text marked `valid="false"` or `valid="maybe"`. It also skips the quoted text of `zoi` and `la'o`. | `ruby scripts/lint-word-spellings.rb chapters/*.xml` |
| jbophrase frames | A frame such as `lu ... li'u` links each of its words to the glossary, and the glossary collects those words | `ruby scripts/test-jbophrase-frames.rb` |
| cmavo-list links | A `cmavo-list` `cmavo` or `gismu` cell holding one word, or exactly one bracketed word, links to the glossary with the `valsi` markup; a split cell of adjacent `valsi` parts links each part with no space between them; every other cell shape stays plain, and a word with no entry stays plain and is reported | `ruby scripts/test-cmavo-list-links.rb` |
| Appendix A word lists self-test | The lint and generator below, on fixtures, plus hidden-element index suppression across preprocessing, glossary generation, Typst, and ConTeXt | `ruby scripts/test-lint-a01-word-lists.rb` |
| Appendix A word lists | Every section owning a `parallel-text` table in Appendix A has one sorted `<para role="display-none">` word list matching its Lojban column, keeping compound cmavo with dictionary entries whole, splitting un-entered compound cmavo into their parts, and deriving `valid="maybe"` from `dictionary/all_words.xml` and `scripts/a01-word-list-exceptions.json` (`--write` regenerates the lists) | `ruby scripts/lint-a01-word-lists.rb chapters/a01.xml` |

This job checks that Nokogiri is version 1.18.8, the version that the Dockerfile installs.
Check your version with `ruby -rnokogiri -e 'puts Nokogiri::VERSION'`.

Set `offline` to `no` to skip `sw.js`.
Any other value of `offline` writes `sw.js`.
`cll_build` passes its environment through to `make`.
It does not accept make variables as arguments.
Comparison builds set `offline=no` with this command:

```sh
offline=no ./cll_build -n -T xhtml_nochunks
```

## whole-book-validation

| Check | What it tests | Command |
| --- | --- | --- |
| Whole-book validation | The whole book, merged with the real glossary and preprocessed, passes the validation that `xmlto` runs before it transforms anything (`xmllint --noout --nonet --xinclude --postvalid --noent`). A `<valsi>` word with no entry in `dictionary/all_words.xml` links to a glossary ID that nothing defines, and only this check sees it: single-chapter `-t` builds use a placeholder glossary that defines every ID (issue #292). A well-formed example word with no dictionary entry belongs in `<valsi valid="maybe">`, which prints it without a glossary link. | `scripts/check-whole-book-validation.sh` |

The check takes about two minutes, most of it generating the glossary.
It needs Ruby with Nokogiri, Optimist, and HTMLEntities, and `xmllint`.
The glossary generator uses Node.js and npm to install the pinned MathJax packages in the selected build directory.
Its output stays in `build/whole-book-validation` (name another build folder as the argument).

The same job then tests and builds the GitHub Flavored Markdown edition from the validated pair, and uploads it as the short-lived `cll-gfm` artifact:

| Check | What it tests | Command |
| --- | --- | --- |
| GFM converter fixtures | Small DocBook inputs convert to the exact expected Markdown bytes | `ruby scripts/test_docbook_to_gfm.rb` |
| GFM edition build | The whole book renders to `build/gfm/`, a repeat render is byte-identical, and `scripts/check-gfm.py` passes on links, anchors, counts, tables, gloss alignment, and the chapter 21 cross-reference | `bash scripts/build-gfm.sh --validated build/whole-book-validation` |
| Zbalermorna fixtures | Three specimen strings render unclipped with the book font | `python3 scripts/test-gfm-zbalermorna.py` |

See [gfm-edition.md](gfm-edition.md).

## typst-smoke

This job installs the pinned Typst compiler and runs the converter tests with it:

```sh
bash scripts/install_typst.sh build/tools
TYPST="$PWD/build/tools/typst" ruby scripts/test_docbook_to_typst.rb
```

Without `TYPST`, the tests skip the compilation step.
The rendered-text check also needs `pdftotext` (CI installs poppler-utils);
without it, only that check skips.
See [typst-pdf.md](typst-pdf.md#tests).

## weasyprint-smoke

This job installs WeasyPrint under `build/weasyprint-tools` and uses the shared MathJax packages.
It then tests the version label and the renderer.

```sh
./scripts/install-weasyprint.sh
python3 scripts/test-build-version.py
python3 scripts/test-check-pdf-page-numbers.py
PYTHONDONTWRITEBYTECODE=1 build/weasyprint-tools/venv/bin/python scripts/test-weasyprint.py
PYTHONDONTWRITEBYTECODE=1 build/weasyprint-tools/venv/bin/python scripts/test-pdf-bookmarks.py
PYTHONDONTWRITEBYTECODE=1 build/weasyprint-tools/venv/bin/python scripts/test-status-pagination.py
PYTHONDONTWRITEBYTECODE=1 build/weasyprint-tools/venv/bin/python scripts/test-print-pagination.py
```

The page-number checker self-test (`scripts/test-check-pdf-page-numbers.py`) needs PyMuPDF (`python3-pymupdf`) and tests exact heading, caption, and BNF line matching and annotation-independent ToC discovery on synthetic PDFs.

The bookmark test renders a small title page with the print stylesheets and checks outline levels and parents.
When `prince` and `pymupdf` are installed, the same test checks Prince.
The status pagination test sweeps a status note across a page boundary and checks that its label and also-line stay on the page where its prose begins; it reads per-page text with `pdftotext` (poppler-utils), and checks Prince the same way when `prince` is installed.
The print pagination test sweeps section headings with table lead-ins (`h2` + lead-in paragraph + `div.informaltable`), formal table lead-ins (`p + div.table`), marker-paragraph headings (`p.twocolumn` / `p.allowbreaks`), paragraph- or list-introduced examples (`p + div.example`, `div.itemizedlist + div.example`), and Appendix A gloss vs. parallel-text tables across a page boundary to check that headings and lead-ins stay with their content, gloss tables and examples do not split, and parallel-text passages still flow across pages.

The installer needs Python 3 with `venv` and Node.js 22 or later.
The renderer also needs Pango, HarfBuzz, and the fonts listed in [build-weasyprint.md](build-weasyprint.md#local-build).
`scripts/test-build-version.py` tests the version label that `scripts/build-version.sh` makes from `.env` and Git tags.

## context-converter

| Check | What it tests | Command |
| --- | --- | --- |
| Script syntax | Each build script parses as Bash, checked by its own `bash -n` command (one per file, so a failure names the file) | `bash -n cll_build`, `bash -n run_container.sh`, `bash -n run_weasyprint_container.sh`, `bash -n run_typst_container.sh`, `bash -n run_context_container.sh`, `bash -n scripts/build_context.sh`, `bash -n scripts/check-no-git-tree.sh`, `bash -n scripts/cll-owned-dir.sh`, `bash -n scripts/container-names.sh`, `bash -n scripts/diff_official`, `bash -n scripts/diff_upstream` |
| ConTeXt converter | `scripts/docbook_to_context.rb` on small books | `ruby scripts/test-docbook-to-context.rb` |
| ConTeXt assets | `scripts/context_assets.py`, which prepares images for the ConTeXt PDF | `python3 scripts/test-context-assets.py` |

See [build-context.md](build-context.md#diagnostics-and-tests).

## Parser probes

The `parser-probes` job fetches ilmentufa, the JavaScript camxes parser, at a pinned commit.
To get the same checkout:

```sh
mkdir ../ilmentufa && cd ../ilmentufa
git init -q
git remote add origin https://github.com/lojban/ilmentufa
git fetch -q --depth 1 origin 778ea138f7d150121ca722db7536ce3b123943ac
git checkout -q FETCH_HEAD
cd -
```

If the workflow changes the pin, use the commit in `.github/workflows/checks.yml`.

| Check | What it tests | Command |
| --- | --- | --- |
| Comma syllables | camxes splits each word in `scripts/reviewed-comma-words.json` into syllables at its commas | `ILMENTUFA_DIR=../ilmentufa node scripts/check-comma-syllables.js` |
| Probe runner | `tests/run-probes.js` reports parser failures correctly | `node tests/test-run-probes.js` |
| Listen buttons | `assets/scripts/sance-next.js` adds the listen buttons of the HTML book at load, requests a recording only on a press, plays one recording at a time, and disables a button whose recording does not load | `node tests/test-listen-buttons.js` |
| Offline worker | The service worker stores the listed files, ignores audio and other unknown requests, and drops only its own old caches. It stores the lazy files that a page reports it used, and replies when it has finished. The test checks the filled worker script with `node --check` | `node tests/test-offline-worker.js` |
| Offline registration | `assets/scripts/offline.js` registers `sw.js` for a page in the book folder, and skips comparison pages, `file:` URLs, and data saver. It tells the worker which files of the book folder the page used, including fonts that the browser reused without a request, and sets `data-offline` after the worker replies | `node tests/test-offline-register.js` |
| Prince index | The Prince scripts that check and format the index | `node tests/test-prince-index-guard.js`, `node tests/test-prince-index-prep.js`, and `node tests/test-prince-index.js` |
| Magic-word probes | The parser accepts or rejects each probe in `tests/fixtures/magic-word-probes.tsv` as expected | `ILMENTUFA_DIR=../ilmentufa node tests/run-probes.js` |

[tests/README.md](../tests/README.md) describes the probe table and its exit codes.

## Example validation

The `example-validation` job is report-only.
Its failures do not fail the workflow.
It extracts every Lojban example line and parses it with camxes:

```sh
mkdir -p build
python3 scripts/extract-examples.py chapters/*.xml > build/examples.tsv
ILMENTUFA_DIR=../ilmentufa node scripts/validate-examples.js build/examples.tsv
```

The workflow saves the report as the `example-report` artifact.
The report also lists lines that are invalid on purpose.
Check the result for any example that you changed.

## Other tests

`word-cards-browser` also runs `python3 scripts/test-local-diff.py --fixture-builddir build --outname width-comparison` and `node tests/browser-local-comparison.cjs` in Chromium and WebKit.
Those checks build a local DocBook comparison of a small change, make sure that `difference.html` and `difference_prefixed.html` match the site's structure and resolve their assets from `../xhtml_no_chunks/`, and open both files from disk to make sure that stylesheets, pictures, the reading bar, and word cards load.
You can also run `python3 scripts/test-local-diff.py` on its own when the HTML build tools are installed.

These tests do not run in the `checks` workflow:

- `python3 scripts/check-pdf-page-numbers.py build/cll-weasyprint.pdf build/cll.pdf` checks every Table of Contents page number and inline `(p. N)` cross-reference against actual destination pages and headings in a finished WeasyPrint or Prince PDF. It needs PyMuPDF. (Its unit test, `scripts/test-check-pdf-page-numbers.py`, runs in `weasyprint-smoke`.)
- `python3 scripts/check-pdf-page-breaks.py build/cll-weasyprint.pdf` audits stranded section headings, split example lead-ins, and page fill ratios in a finished WeasyPrint or Prince PDF (with optional `--html` and `--compare`). It needs PyMuPDF.
- `python3 scripts/test-context-indexes.py build/cll-context.pdf` checks the printed indexes of a finished ConTeXt PDF. It needs PyMuPDF.
- `python3 scripts/test-context-references.py build/cll-context.pdf` checks the printed cross-references of a finished ConTeXt PDF. It needs PyMuPDF.
- `python3 scripts/test-context-link-fonts.py build/cll-context.pdf` checks that linked Lojban words print italic in a finished ConTeXt PDF. It needs PyMuPDF.
- `build/epub-font-tools/bin/python scripts/check-interlinear-reflow.py markup build BASE` compares the interlinear examples of a build with a build of `main` in the folder `BASE`, which holds `xhtml_no_chunks`, `xhtml_section_chunks`, and `epub`. If `BASE` has no `epub-tables`, the command compares `epub-tables` of the build with `epub` of `BASE`, table by table. The main ePub joins split examples, so the command compares it with `BASE` by its word columns, and it fails if the build has `epub` but no `epub-tables`. The script needs tinycss2. `scripts/install-epub-font-tools.sh build/epub-font-tools` installs it in that environment, and the build and CI use the same interpreter. If you set `CLL_EPUB_FONT_PYTHON`, use that interpreter. The comparison finds a changed or lost cell text, two words joined at a forced break, a gloss row with the wrong kind, and a lost, new, or duplicated ID. It also finds an internal link (a link with a `#`) with another destination, text, or count. The command fails if `build` has none of the five folders (`epub-tables` and `epub-ruby` are the fourth and fifth), if `BASE` lacks a folder that `build` has, if a page is in only one of the two builds, or if a page does not parse. The `checks` workflow runs the same command without `BASE`. Without `BASE`, the command still compares the word columns of `xhtml_section_chunks` with those of `epub` and `epub-tables`, and the boxes of `xhtml_section_chunks` with those of `epub`, but it does not compare the build with a base. For `epub-ruby`, the ruby ePub, the command checks the ruby markup: no `rb`, no `rtc`, no ruby inside a ruby, no MathML inside a ruby and no `br` inside a ruby text, because Kindle turns the book into fixed pages or drops the break. It also fails on an example with both ruby and boxes, on a ruby text without one no-break space at each end, and on a ruby word outside one `span.b`, which keeps the word from breaking across lines. An example in which a box of `xhtml_section_chunks` has a reason to stay a table must have exactly the boxes of `epub-tables` for that example, one for each printed line. Any other example must be ruby, with the words and glosses of `xhtml_section_chunks` in order and each gloss over its word. If `BASE` has no `epub-ruby`, the command compares the IDs and links of `epub-ruby` with `epub` of `BASE`. Run this comparison by hand for each change to `scripts/interlinear_reflow.rb`.

### Offline reading in a browser

`tests/browser-offline.mjs` is a manual test.
It needs a build of both HTML forms.
It also needs the `playwright-core` package and the Chromium and Firefox browsers.
Install them outside the repository:

```sh
npm install --prefix /tmp/cll-playwright playwright-core@1.64.1
node /tmp/cll-playwright/node_modules/playwright-core/cli.js install chromium firefox
```

Run the test from the repository root.
When `playwright-core` is on the normal module path, Node loads it.
When Node cannot find the package, set `PLAYWRIGHT_CORE` to its directory.

```sh
./cll_build -n -T xhtml_sections
./cll_build -n -T xhtml_nochunks
PLAYWRIGHT_CORE=/tmp/cll-playwright/node_modules/playwright-core node tests/browser-offline.mjs chromium
PLAYWRIGHT_CORE=/tmp/cll-playwright/node_modules/playwright-core node tests/browser-offline.mjs firefox
```

The default folders are `build/xhtml_section_chunks` and `build/xhtml_no_chunks`.
Set `CLL_SECTION` and `CLL_SINGLE` to use other folders.
`CLL_PORT` selects the local port.
The default port is 18905.
The script keeps its temporary files in the system temporary directory.
Set `CLL_SCRATCH` to use another directory.
The script creates that directory.
The second argument can be a browser executable.

The script serves the build on the local port. It checks all of the following:

1. A comparison page loads `offline.js`, registers no worker, and requests no `sw.js`.
2. One visit to a section page registers one worker. Its scope is that book folder.
3. The cache entry count equals the precache list in `sw.js`.
4. The installation requests no audio file, no Noto font, no `dtd/` file, and no PDF-only file.
5. With the network off, a page that was never opened loads, with its fonts and a chapter picture.
6. With the network off, the folder URL, a query string, and a fragment load.
7. With the network off, a link opens the next page.
8. With the network off, the largest page loads.
9. With the network off, the other HTML form and the version landing page do not load.
10. During the offline steps, the server log has no request, apart from a Firefox update request for `sw.js`.
11. On a controlled page, the server log has no `GET` for the page or for `final.css`. A `HEAD` request returns 200. A `Range` request returns 206.
12. A visit to the one-page form creates a second cache, with the precache files and the Chinese and Korean fonts that the page uses. The first cache stays.
13. After a visit to a page with Chinese text, the Noto font is in the cache and loads offline.
14. After one page changes and the generator runs, a reload installs a new cache. The new cache also holds the fonts of the open page. The next reload shows the new page.
15. A `sw.js` whose build hash does not match the page fails to install. The old worker still serves the book offline. After the generator runs, the next visit completes the installation.
16. No page reports a script error.
17. In a new browser profile, one visit to the one-page form, and to a section page with Chinese text, stores the fonts that the page uses. The server gets one request for each font. With the network off, a reload loads those fonts from the saved copy.

### Offline reading of a draft release

The first release that contains the service worker needs this test on its draft, after the Pages deployment finishes and before publication.
Use current Chrome, Firefox, and Safari. Include one phone.

1. Open one section page of the draft. Wait until the `html` element has `data-offline="ready"`, or wait one minute.
2. Turn the network off. Open five pages that you did not open before, through links and through the table of contents. Each page loads with its fonts and pictures.
3. Reload one of those pages. It loads.
4. Open a page of version 1.3.7 with the network off. It fails to load.
5. Turn the network on. Press the listen button of one example. The recording plays.
6. Open a comparison page. The developer tools show no service worker for that page.
7. Repeat steps 1 to 3 for the one-page form.
8. The origin holds one cache for each form that you opened. Each cache name contains that version's path.

Every step must succeed in each browser. The same steps are part of the release review in [releasing.md](releasing.md#review-and-publish).

To check one chapter in a real build, run `./cll_build -t chapters/NN.xml`, or use the container as described in the [README](../README.md#build-on-your-computer).
