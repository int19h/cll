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
When the system Python lacks the two packages, the build creates `build/gfm-tools/venv` and installs them there.
No browser, GitHub API, or network check of external sites is involved.

## How it works

`scripts/docbook_to_gfm.rb` converts the merged source (`cll.xml`), which still carries validity flags and the original example children, and reads index terms from the preprocessed DocBook, which carries the generated word terms.
It resolves every source ID to one lowercase anchor per structural object before case folding, because some mixed-case example IDs differ only in case.
Interlinear glosses become pipe tables padded so their columns line up in the raw file, with Lojban in asterisks and the literal gloss in plain text; other italics use underscores, so the raw text keeps the two apart.
An example made only of natural-language paragraphs renders them as block quotes, like the translation of a Lojban example; place-structure lines stay plain.
The §2.1 diagram prints its source text alternative (Unicode box drawing) in a `text` fence instead of the picture.
Each chapter picture is a centered HTML `img` whose `width` the converter computes from the PNG size, so it fits the HTML edition's limits (60% of GitHub's column, at most 350 pixels tall) without CSS.
`scripts/gfm-zbalermorna.py` renders each distinct Zbalermorna string to a white-backed PNG with the book's Crisa font, and `scripts/gfm-assets.py` copies the chapter pictures, giving transparent ones a white backing.
Status notes use `scripts/status_labels.rb`, and gloss cells come from `table_row_by_words` in `scripts/gloss-cells.rb`, the same helpers the other formats use.

GitHub presents the result with its own limits: wide tables can scroll or wrap on screen, `$...$` math renders through GitHub's math support, and custom anchors work through the lowercase `<a name>` targets the build emits.
The files themselves never hard-wrap a paragraph.

## Tests

```sh
ruby scripts/test_docbook_to_gfm.rb
python3 scripts/test-gfm-zbalermorna.py
bash scripts/build-gfm.sh
```

The Ruby fixtures compare small inputs byte for byte.
`scripts/check-gfm.py` runs as part of the build and checks links, fragments, anchor names, heading slugs, label counts, bare dollar signs, table widths, gloss alignment, and the generated chapter 21 cross-reference, parsing each file with `cmarkgfm` (required).
The whole-book-validation CI job runs all of this and uploads `build/gfm/` as the short-lived `cll-gfm` artifact.
