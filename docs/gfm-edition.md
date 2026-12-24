# The GitHub Flavored Markdown edition

The GFM edition renders the whole book from its DocBook sources to a folder of Markdown files: `README.md` with the title page, a short reading key, and the full contents; one file per chapter and appendix (`01.md` to `22.md`, `a01.md`, `a03.md`); `glossary.md`; `index-words.md` and `index-general.md`; and an `assets/` tree with the chapter pictures and the rendered Zbalermorna specimens.
Copying the folder's contents into any directory in a GitHub repository makes the book readable there directly, because every link and image path is relative.
The raw files also read well in a terminal and give language models one file per lesson, with example labels, section numbers, status labels, and link destinations intact.

## Build

From the repository root:

```sh
bash scripts/build-gfm.sh
```

This merges and validates the whole book into `build/gfm-work` (the same first steps as `scripts/check-whole-book-validation.sh`), renders the edition into `build/gfm/`, renders it a second time from the same inputs to confirm that the Markdown bytes repeat, and checks the result before it replaces the previous `build/gfm/`.
In CI, `bash scripts/build-gfm.sh --validated build/whole-book-validation` consumes an already validated `cll.xml` and `cll_processed_xhtml.xml` pair instead.
`--out DIR` chooses a different output folder.

Prerequisites are Ruby 3.3 with Nokogiri (as for the other converters), `xmllint`, Node.js and npm for the glossary step of the merge, and Python 3 with Pillow (with RAQM shaping) and `cmarkgfm==2025.10.22`.
When the system Python lacks the two packages, the build creates `build/gfm-tools/venv` and installs `Pillow==13.0.0` and `cmarkgfm==2025.10.22` there.
No browser, GitHub API, or network check of external sites is involved.

The title page carries a date.
If `SOURCE_DATE_EPOCH` is set, `scripts/merge.sh` uses it.
Otherwise `scripts/build-gfm.sh` sets it from the date of the source commit.
So two builds of one commit give the same files.

## Releases

The release format `markdown` in `pages/versions.tsv` publishes this edition.
The `markdown-edition` workflow on the `pages` branch runs `scripts/build-gfm.sh` from `edition/<version>`.
It commits the result to the branch `markdown-edition`, one commit per version, with the edition at the root, and tags the commit `markdown/v<version>`.
GitHub serves the zip of each tag, such as `https://github.com/int19h/cll/archive/refs/tags/markdown/v1.5.0.zip` in this repository.
A fork that runs the workflow gets the same branch and tags in its own repository.
While the release is a draft, its tag can move to a new build.
After publication, the tag never moves.
See [Releasing this edition](releasing.md#the-markdown-edition) for the rules and the order of steps.

## How it works

`scripts/docbook_to_gfm.rb` converts the merged source (`cll.xml`), which still carries validity flags and the original example children, and reads index terms from the preprocessed DocBook, which carries the generated word terms.
It resolves every source ID to one lowercase anchor per structural object before case folding, because some mixed-case example IDs differ only in case.
Interlinear glosses become pipe tables padded so their columns line up in the raw file, with Lojban in code spans and the literal gloss in plain text; italics use underscores, so the raw text keeps code, italics and plain text apart.
Lojban is code everywhere the source marks it as Lojban: words and phrases in prose, headings and link text, example lines, and the Lojban rows of gloss and word-list tables.
An emphasized Lojban word is bold around its code span, and so is the predicate in chapter 2's itemized examples.
Glossary headwords are bold code at the start of a line.
In both indexes, each part of a term follows the same rule from its own markup: a part the source marks as Lojban is code, a part it marks as English stays plain (such as UI selma'o), and a marked Lojban word inside a plain part is code inside the plain text (such as `go'i`-series).
Contents entries stay plain text.
Words in other languages keep underscores.
An example made only of natural-language paragraphs renders them as block quotes, like the translation of a Lojban example; place-structure lines stay plain, and a paragraph with a literal place token such as `ka1` counts as a place-structure line.
The §2.1 diagram prints its source text alternative (Unicode box drawing) in a `text` fence instead of the picture.
Chapter pictures are centered. The converter rounds the display width to the nearest pixel, using the smaller of the natural width, 528 px (60% of an assumed 880 px column) and the width at 350 px tall. On narrower screens a picture can fill the column.
`scripts/gfm-zbalermorna.py` renders each distinct Zbalermorna string to a white-backed PNG with the book's Crisa CLL font, and `scripts/gfm-assets.py` copies the chapter pictures, giving transparent ones a white backing.
Status notes use `scripts/status_labels.rb`, and gloss cells come from `table_row_by_words` in `scripts/gloss-cells.rb`, the same helpers the other formats use.

GitHub presents the result with its own limits: wide tables can scroll or wrap on screen, inline `` $`...`$ `` and fenced ```` ```math ```` formulas render through GitHub's math support, and custom anchors work through the lowercase `<a name>` targets the build emits.
Every inline formula uses the backquote-delimited `` $`...`$ `` form rather than plain `$...$`: GitHub's Markdown pass leaves plain `$...$` unrendered when the opening `$` follows punctuation such as quotation marks (`“...$`), brackets (`[$...$]`), or `=` between adjacent glossary formulas, and CommonMark backslash unescaping turns `\%` inside plain `$...$` into a TeX `%` comment before the math renderer sees it.
Putting the TeX inside `` $`...`$ `` protects it as a code span during Markdown parsing while still handing it to GitHub's math renderer, and the converter emits only TeX commands that GitHub's renderer supports (such as `\mathrm{sum}` and `\mathbin{\char94}` rather than `\operatorname` or `\text{^}`).
The files themselves never hard-wrap a paragraph.

## Tests

```sh
ruby scripts/test_docbook_to_gfm.rb
python3 scripts/test-gfm-zbalermorna.py
python3 scripts/test-check-gfm.py
bash scripts/build-gfm.sh
```

The Ruby fixtures compare small inputs byte for byte.
`scripts/check-gfm.py` runs as part of the build and checks links, fragments, anchor names, heading slugs, label counts, bare dollar signs, table widths, gloss alignment, and the generated chapter 21 cross-reference, parsing each file with `cmarkgfm` (required).
The whole-book-validation CI job runs all of this and uploads `build/gfm/` as the short-lived `cll-gfm` artifact.
