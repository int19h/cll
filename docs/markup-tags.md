# Markup reference

The chapters in `chapters/` use DocBook 5 together with a set of custom elements for Lojban material.
This file lists the custom elements and the attributes that the chapters use.

The custom elements are not in the DTD (`dtd/docbook-5.0.dtd`).
The CI check (see [checks.md](checks.md)) tests only that the assembled book is well formed. It does not test the book against the DTD.
During a build, `scripts/xml_preprocess.rb` converts the custom elements to standard DocBook.
Most become `foreignphrase`, `para`, `phrase`, or table rows, and keep their old name in `role` (or `class` for table rows and cells).
The HTML, ePub, and PDF stylesheets in `xml/`, and the Typst and ConTeXt converters, read that converted XML.
The Typst and ConTeXt converters reject elements they do not know.
If you add a custom element, add its conversion to `scripts/xml_preprocess.rb` and check the other backends.

Status notes (`role="status-note"` with a `condition` attribute) have their own guide, [status-markup.md](status-markup.md).
The rules for anchors and example IDs are in [anchors.md](anchors.md).

## Inline Lojban

| Element | Use it for | Build result |
| --- | --- | --- |
| `valsi` | One Lojban word that the text talks about | A link to the glossary, an index term of type `lojban-word` (the Lojban words index), and `foreignphrase xml:lang="jbo"` |
| `cmevla` | A name (cmevla) that the text talks about | `foreignphrase xml:lang="jbo"`, with no glossary link |
| `jbophrase` | A run of Lojban words inside normal text | `foreignphrase xml:lang="jbo"` and an index term of type `lojban-phrase` |
| `letteral` | A Lojban letter, as a letter | `foreignphrase xml:lang="jbo"` |
| `diphthong` | A diphthong in a discussion of sounds | `foreignphrase xml:lang="jbo"` |
| `rafsi` | A rafsi (a combining form of a word) | `foreignphrase xml:lang="jbo"` |
| `morphology` | Other word-form material, such as a forbidden consonant pair | `foreignphrase xml:lang="jbo"` |

```xml
It is also possible to put the tense somewhere else in the bridi by adding <valsi>ku</valsi> after it.
<jbophrase>mi vasxu</jbophrase> (I breathe) is something which is true during the whole of my life.
As a result, <morphology>bf</morphology> is forbidden.
```

A `valsi` gets its glossary definition from the dictionary export in `dictionary/all_words.xml`.
Use `valsi` only for a word that you expect to find there, or mark it with `valid` as described below.
Link a word only when its dictionary entry agrees with the meaning and place structure that the surrounding text gives.
If the text builds or defines a different sense, or gives places that the dictionary entry omits or swaps, mark it `valid="maybe"` so the link does not contradict the passage (leave the link when the dictionary entry agrees or merely adds places).
In running prose, a name stays `<cmevla>` even if the dictionary lists it (such as `.djordj.`, or `.jan.` whose dictionary entry means "Jean/Zhang" rather than "John", or an unchosen spelling variant such as `.meiris.`), unless it is Lojban vocabulary with its own dictionary entry whose meaning agrees, in which case it takes `<valsi>` (such as `.lojban.` and `.lojbangirz.` in chapter 4).
In a hidden glossary word list (Appendix A's `role="display-none"` lists), every word is a `<valsi>`, names included: a name there links when it has a matching dictionary entry whose meaning agrees (as `teris.` does) and takes `valid="maybe"` when it has no entry (such as `.alis.`, `.dinas.`, `.elis.`, `.maikl.turni'anskis.`, `mulis.`, and `zo,is.`).
Hidden glossary lists feed the glossary, not the index: `scripts/xml_preprocess.rb` keeps glossary links for linked `<valsi>` inside `role="display-none"` containers and suppresses `<indexterm>` generation for hidden elements, so every output format agrees at the source.
In Appendix A (`chapters/a01.xml`), each section that directly owns a `role="parallel-text"` table carries its own `<para role="display-none">` list directly after `<title>`, sorted alphabetically and holding every word used in that section's Lojban column (`<thead>` and `<tbody>`; words shared by two passages appear in both lists).
Compound cmavo follow the same rule stated below for single-token compounds (such as `.uinai`, `naku`, and `doinai`): a compound cmavo with its own entry in `dictionary/all_words.xml` stays one `<valsi>` in its dictionary spelling, while a compound cmavo with no dictionary entry is split morphologically into its component cmavo.
Names keep their dots (preserving dotted forms used in the text, or dotside `.name.` when written bare).
When a syllable comma is the only difference from a dictionary entry (such as `kla,ma` for `klama`), the list uses the dictionary spelling.
The `valid="maybe"` mark is derived rather than carried forward: a word takes `valid="maybe"` if and only if it has no entry in `dictionary/all_words.xml` or is listed for that section in the reviewed agreement-rule exceptions file `scripts/a01-word-list-exceptions.json` (for a word whose dictionary entry contradicts the passage).
Run `ruby scripts/lint-a01-word-lists.rb chapters/a01.xml` to check the lists against the passages, and `ruby scripts/lint-a01-word-lists.rb --write chapters/a01.xml` to regenerate them after editing a text or updating `dictionary/all_words.xml`.
A `valsi` inside `title`, `term`, `primary`, or `secondary` gets no glossary link and no index entry.
A `jbophrase` in those elements gets no index entry.
`scripts/merge.sh` defines only the `lojban-word` and `general` indexes, and neither of them collects `lojban-phrase` terms.

A single-token compound with its own dictionary entry takes one `<valsi>` and links to that entry, whether or not its meaning follows from its parts: `<valsi>.uinai</valsi>`, `<valsi>naku</valsi>`. A `valid` mark from the next section still suppresses the link.
In running text, a compound with no entry of its own stays `<jbophrase>`: `<jbophrase>texete</jbophrase>` (issue #323).
Splitting a compound into one `<valsi>` per part with no space between is for `<cmavo>` list cells whose compound has no entry: `<cmavo><valsi>roi</valsi><valsi>nai</valsi></cmavo>` in chapter 10.

A `jbophrase` that names a frame, such as `ke ... ke'e` or `lu ... li'u`, links each of its words to the glossary.
The words must be separated by `...` or `…`.
A `jbophrase` placed directly inside `example` becomes a paragraph of its own.

## The `valid` attribute

The `valid` attribute marks Lojban that is wrong or questionable on purpose.
[AGENTS.md](../AGENTS.md) requires a label on every intentionally invalid example.

| Element | Values in use | Meaning |
| --- | --- | --- |
| `valsi` | `false`, `maybe` | `false`: a form that the text presents as failing: an ill-formed shape, a legal shape that is not a word, a form that breaks apart into other words (such as `tosmabru`) or parses as another kind of word (a proposed lujvo such as `djarspageti` that parses as a fu'ivla), or a combination that standard grammar does not allow (such as `doinai`). `maybe`: a well-formed word that is not the form to look up, such as a word made up for an example, a non-canonical form (an alternative lujvo spelling such as `brivalsi`, or an unchosen candidate such as `lojbaugri` or `lojbangir`, even if the dictionary happens to list it), or a word whose dictionary entry contradicts the meaning or place structure that the text gives (such as `klamau` or `risnyjelca`). |
| `cmevla` | `false`, `iffy` | `false`: the name is ill formed. `iffy`: the form is surprising or doubtful. |
| `jbophrase` | `false`, `iffy` | `false`: the phrase is ungrammatical. `iffy`: the phrase is doubtful. |
| `jbo` (inside an example) | `false`, `iffy` | The same meanings for a line of an example. |

```xml
<valsi valid="false">ro'irre'o</valsi>
<valsi valid="maybe">nunctikezgau</valsi>
<jbo valid="iffy">barda - xunre - gerku</jbo>
```

Mark an ungrammatical use of real words on the phrase or the line, not on the word.
Chapter 13 writes `<jbophrase valid="false">le li'o</jbophrase>` and leaves `<valsi>li'o</valsi>` plain, so the word keeps its glossary link.
A single-token compound with its own entry, such as `doinai`, is one `valsi`, so the mark goes on it.

The attribute has these effects:

- A `valsi` with `false` or `maybe` gets no glossary link, no index entry, and no glossary entry. For `maybe`, the glossary step prints a note with the word.
- A `jbophrase` with `false` or `maybe` does not link the words of a frame. It still gets its index entry.
- `scripts/lint-word-spellings.rb` skips all text inside any element marked `false` or `maybe`. It still checks text marked `iffy`.
- The build removes the attribute, so the output does not mark such text.
- `scripts/extract-examples.py` ignores the attribute. The report-only example parse can therefore list marked lines as failures.

Some markup in the chapters has no effect on the output.
Do not add more of it:

- Some `sumti` and `gismu` elements carry `glossary="false"`. The build removes the attribute.
- `chapters/02.xml` has one `elidable delineated="false"`. The build removes the attribute, and the word still appears in brackets.
- `chapters/06.xml` has two `jbophrase role="ungrammatical"`. The build replaces the role with `jbophrase`, so the output does not mark them. To mark an ungrammatical phrase, use `valid="false"`.

## Place names

Use `<place>x1</place>` for a predicate place. Put the full name inside the element.
The book displays it as a single inline unit with a subscript, including in titles and glosses.
The index uses the full name as its sort key.

## Examples

Most of the book's numbered examples use one of these patterns.
Each example has a permanent `xml:id` and an `anchor` in its title.
Never change or remove either while the example exists.
See [anchors.md](anchors.md) for the anchor forms.

The `role` attribute on `example` names the pattern.
The values in use are `interlinear-gloss-example`, `pronunciation-example`, `lojbanization-example`, `lujvo-example`, `lujvo-making-example`, and `compound-cmavo-example`.

### Interlinear gloss

An interlinear gloss shows a Lojban line with a word-by-word translation under it.

```xml
<example role="interlinear-gloss-example" xml:id="example-do-mamta-mi">
  <title><anchor xml:id="c5e1d1"/></title>
  <interlinear-gloss>
    <jbo>do mamta mi</jbo>
    <gloss>You are-a-mother-of me</gloss>
    <natlang>You are my mother</natlang>
  </interlinear-gloss>
</example>
```

`interlinear-gloss` accepts these children:

| Child | Content |
| --- | --- |
| `jbo` or `jbophrase` | The Lojban line. At least one is required. |
| `gloss` | The word-by-word English line |
| `natlang` | A free translation |
| `mmlmath` | A formula (see [Mathematics](#mathematics)) |
| `para` | A full-width line of other text |

The element needs at least one `gloss`, `natlang`, or `mmlmath`.
Any other child stops the build.
An `interlinear-gloss` can also stand outside an `example`, directly in a `section` or a table cell.

The build splits each `jbo` and `gloss` line at spaces, and each word goes into its own column.
These rules control the columns:

- Join the words of one gloss column with hyphens: `are-a-mother-of`.
- `--` joins two words into one column and prints a space between them.
- A lone `-` makes an empty column. `[-]` makes a column that shows `-`.
- Text directly before `<place>` stays in the same column, as in `[<place>x1</place>=]`.
- A word directly before `<subscript>` stays in the same column as the subscript.
- A word that ends in `-` directly before `<quote>` stays in the same column as the quote.
- Directly after any inline element, text starting with `=`, `-`, `/`, or `]` (as in `[<place>x1</place>=]` or `<quote>gallop</quote>-er.`) or a token made only of `.`, `,`, `;`, `:`, `?`, or `!` (as in `<quote>John</quote>.`) stays in that element's column; a space or `)` starts a new column.
- The build hides a lone `…`.

`natlang` and `para` lines go into a second table under the columns.
Put `split="false"` on `interlinear-gloss` to keep them in one table.

`scripts/lint-gloss-columns.rb` checks that each `gloss` line has the same number of columns as every `jbo` line in the stack directly above it, rejecting both missing and extra gloss columns.
It also checks the glosses of `cu`, `.i`, and terminators such as `ku` and `vau`.
The gloss of `cu` must be empty or punctuation.
The gloss of `.i` can also be `And`.
The gloss of a terminator can also be a label in square brackets.
To gloss a terminator in plain words, such as `unquote.` for `li'u`, put `role="gloss-lint-labeled-terminators"` on the `gloss`.
The script accepts only the plain-word labels in its `LABELS` table.
Put an XML comment directly before that `gloss`, with `gloss-lint:` and the reason.

### Itemized gloss

`interlinear-gloss-itemized` puts each sumti and selbri of a sentence into its own column.

```xml
<interlinear-gloss-itemized>
  <jbo>
    <sumti>mi</sumti>
    <elidable>cu</elidable>
    <selbri>vecnu</selbri>
    <sumti>ti</sumti>
  </jbo>
  <gloss>
    <sumti>I</sumti>
    <elidable/>
    <selbri>sell</selbri>
    <sumti>this</sumti>
  </gloss>
  <natlang>I sell this.</natlang>
</interlinear-gloss-itemized>
```

`jbo` and `gloss` contain `sumti`, `selbri`, `elidable`, `cmavo`, and `comment` elements.
Each one becomes a column.
The build puts an `elidable` word in square brackets, and an empty `elidable` prints `-`.
`elidable="false"` prints the word without brackets.
The other children of `interlinear-gloss-itemized` are `natlang`, `comment`, and loose `sumti`, `selbri`, or `elidable` elements.
Each becomes a full-width row.
`natlang` and `comment` rows go into a second table, as in an interlinear gloss, and the other rows stay in the first table.

### Pronunciation

```xml
<example role="pronunciation-example" xml:id="example-random-id-k2B4">
  <title><anchor xml:id="c3e3d1"/></title>
  <pronunciation>
    <jbo>.i.ai.i.ai.o</jbo>
    <ipa><phrase role="IPA">[ʔi ʔaj ʔi ʔaj ʔo]</phrase></ipa>
    <natlang>Ee! Eye! Ee! Eye! Oh!</natlang>
  </pronunciation>
</example>
```

`pronunciation` accepts `jbo`, `ipa`, `natlang`, and `comment`.
Each child becomes a line.
`ipa` matches the `jbo` line sound by sound.
A second `jbo` line with `role="pronunciation"` shows stress with capital letters, as in `.E'o ko ko KURji`.

### Compound cmavo

`compound-cmavo` shows a compound cmavo and its parts.
It accepts the same children as `pronunciation`.

```xml
<compound-cmavo>
  <jbo>.iseci'i</jbo>
  <jbo>.i se ci'i</jbo>
</compound-cmavo>
```

### Lojbanization

`lojbanization` shows how a word from another language becomes a Lojban word.
It accepts `jbo` and `natlang`, and each child becomes a full-width row.
Use `comment` inside a line to explain the step.

```xml
<lojbanization>
  <natlang>cobra</natlang>
  <jbo>kobra <comment>Lojbanize</comment></jbo>
  <jbo>sinc,r,kobra <comment>prefix rafsi</comment></jbo>
</lojbanization>
```

### Making lujvo

`lujvo-making` shows a lujvo (a compound word), the words that it comes from, and its meaning.

```xml
<lujvo-making>
  <jbo>vancysanmi</jbo>
  <veljvo>vanci sanmi</veljvo>
  <gloss><quote>evening meal</quote></gloss>
  <natlang>or <quote>supper</quote></natlang>
</lujvo-making>
```

Each child becomes a row.
`veljvo` prints as "from" followed by the source words, and gets an index term of type `lojban-phrase`.
For the scoring examples in chapter 4, use `rafsi` and `score`:

```xml
<lujvo-making>
  <jbo>zbasai</jbo>
  <rafsi>zba + sai</rafsi>
  <score><mmlinlinemath><mrow><mrow><mo>(</mo><mn>1000</mn><mo>∗</mo><mn>6</mn><mo>)</mo></mrow><mo>−</mo><mrow><mo>(</mo><mn>500</mn><mo>∗</mo><mn>0</mn><mo>)</mo></mrow><mo>+</mo><mrow><mo>(</mo><mn>100</mn><mo>∗</mo><mn>0</mn><mo>)</mo></mrow><mo>−</mo><mrow><mo>(</mo><mn>10</mn><mo>∗</mo><mn>15</mn><mo>)</mo></mrow><mo>−</mo><mn>3</mn><mo>=</mo><mn>5847</mn></mrow></mmlinlinemath></score>
</lujvo-making>
```

### Comments

`comment` adds a remark to an example, such as `(Lojbanize)`.
The build treats it according to where it stands:

- Inside a `natlang` line, or inside a `jbo` or `natlang` line of a `lojbanization`, it becomes inline `emphasis role="comment"`.
- Inside the `jbo` or `gloss` line of an `interlinear-gloss-itemized`, it becomes a column of its own.
- Directly inside `pronunciation`, it becomes a line of its own, with the role `pronunciation-comment`.
- Directly inside `interlinear-gloss-itemized`, it becomes a full-width row in the second table.

## cmavo lists

Many sections start with a list of the cmavo that they discuss.

```xml
<cmavo-list>
  <cmavo-entry>
    <cmavo>bo</cmavo>
    <selmaho>BO</selmaho>
    <description>closest scope grouping</description>
  </cmavo-entry>
</cmavo-list>
```

The build turns `cmavo-list` into a table, and each `cmavo-entry` becomes a row.
A `cmavo-list` accepts `cmavo-entry`, `title`, and `cmavo-list-head`.
With a `title`, the list becomes a `table` with that caption. Without one, it becomes an `informaltable`.
`cmavo-list-head` contains `td` elements and becomes the table head.

A `cmavo-entry` accepts these children, and each becomes a cell:

| Child | Content |
| --- | --- |
| `cmavo` | The cmavo |
| `pseudo-cmavo` | A pattern that stands for a family of cmavo, such as `[N]roi` |
| `selmaho` | Its selma'o |
| `series` | Its series, such as `mi-series` |
| `gismu` | The related gismu |
| `rafsi` | A rafsi of the cmavo |
| `rafsi-group` | Several rafsi in one cell |
| `compound` | A compound form (the chapters do not use it now) |
| `modal-place` | The meaning of a BAI tag. Without `se`, it gives the plain form. `se="se"`, `"te"`, `"ve"`, or `"xe"` gives a converted form. |
| `attitudinal-scale` | One point of an attitudinal scale. `point="sai"`, `"cu'i"`, or `"nai"` names the point. |
| `description` | The meaning. `role` sets the cell class: `long`, `place-structure`, `direction`, or `movement` are in use. |

Any other child stops the build.

```xml
<cmavo-entry>
  <cmavo>.u'i</cmavo>
  <attitudinal-scale point="sai">amusement</attitudinal-scale>
  <attitudinal-scale point="nai">weariness</attitudinal-scale>
</cmavo-entry>

<cmavo-entry>
  <cmavo>bai</cmavo>
  <gismu>bapli</gismu>
  <modal-place>compelled by</modal-place>
  <modal-place se="se">compelling</modal-place>
</cmavo-entry>
```

## Definitions and grammar templates

`definition` shows the place structure of a word outside a cmavo list.
Put the place structure in `content`.

```xml
<definition>
  <valsi>mu'e</valsi>
  :
  <content><place>x1</place> is a point event of (the bridi)</content>
</definition>
```

`grammar-template` shows a simplified grammar rule.

```xml
<grammar-template>.i [na] [se] JA [nai]</grammar-template>
```

Inside `title`, `term`, `member`, `secondary`, or `td`, both elements make an inline phrase.
Elsewhere, each makes a block quotation.

## Index terms

To add an index entry by hand, put an `indexterm` in the paragraph that the entry points to.
The chapters usually put it at the start of the paragraph:

```xml
<para><indexterm type="general"><primary>indefinite descriptions</primary></indexterm>By a quirk of Lojban syntax, ...</para>
```

`primary` holds the entry, and the optional `secondary` and `tertiary` hold subentries.
The `type` attribute chooses the index.
`scripts/merge.sh` makes only two indexes: `general` (the General Index) and `lojban-word` (the Lojban Words Index).
An `indexterm` of any other type reaches no index.
The build adds a `lojban-word` term for each `valsi` by itself, so most hand-written terms use `general`.

## Mathematics

| Element | Content | Build result |
| --- | --- | --- |
| `mmlinlinemath` | MathML content inside a line | `inlineequation` with MathML `math` |
| `mmlmath` | MathML content as its own block | `informalequation` with MathML `math display="block"` |

```xml
<mmlinlinemath><mrow><mn>2</mn><mo>+</mo><mn>2</mn><mo>=</mo><mn>4</mn></mrow></mmlinlinemath>

<mmlmath>
  <mrow>
    <mn>3</mn>
    <mo>&InvisibleTimes;</mo>
    <mi>x</mi>
  </mrow>
</mmlmath>
```

Write the MathML children without a `math` wrapper, because the build adds it.
The Typst converter supports only part of MathML.
See [typst-pdf.md](typst-pdf.md) for its limits.

## Roles on standard DocBook elements

These `role` and `class` values on standard elements are in use.
DocBook XSL copies `role` into the HTML `class`, and `assets/css/master.css` styles the classes.
The Typst and ConTeXt converters handle some of them too.

| Markup | Effect |
| --- | --- |
| `para role="noindent"` | Removes the first-line indent. The chapters also use `role="indent"`, which no stylesheet or converter treats specially. |
| `para role="allowbreaks"` | Lets the paragraph, and a table or example right after it, break across pages |
| `para role="twocolumn"` | Sets the following block in two columns |
| `para role="display-none"` | Hides the paragraph. Used in Appendix A (`chapters/a01.xml`) for each parallel-text section's hidden glossary word list (glossary only, no index entries; kept in sync with `scripts/lint-a01-word-lists.rb`). |
| `phrase role="IPA"`, `phrase role="X-SAMPA"` | Marks a phonetic transcription |
| `phrase role="logical-vowel"` | One of the vowels A, E, O, U that stand for logical connectives |
| `itemizedlist role="bullets"` | Shows bullets, which other lists do not |
| `informaltable role="parallel-text"` | Lets a multi-page parallel-text passage in Appendix A (`chapters/a01.xml`) break across pages in print while keeping other Appendix A `informaltable` elements (such as gloss tables inside `<example>`) unbroken. Put it on every `<informaltable>` outside `<example>` in Appendix A (put any non-parallel-text table inside `<example>`, or use `<table>`); `scripts/lint-parallel-text.py` enforces this and rejects the role outside Appendix A or on other elements. |
| `informaltable class="vertsep"` | Separates rows with dotted lines |
| `informaltable class="noborder"` | Removes the vertical cell borders |
| `informaltable class="rotated"` | Removes the padding of nested tables, for a table laid out by rows, as in chapter 17 |
| `emphasis role="bold"` | Bold text |
| `textobject role="text-diagram"` | Marks a preformatted text drawing inside a `mediaobject` (such as the box-drawing diagram in chapter 2). Order matters: put a plain `textobject` with a prose `phrase` first, because the DocBook XSL and Typst take the first `textobject`. HTML, the ePub, the Prince and WeasyPrint PDFs, and the Typst PDF use that prose as `alt`; the ConTeXt PDF carries no text alternative; and the GFM converter renders the `text-diagram` `phrase` as a `text` code block instead of the image. |
