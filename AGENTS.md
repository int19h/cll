# CLL project guidance

This repository updates the Complete Lojban Language (CLL) to describe current Lojban. It covers documented developments since the first edition. It preserves the authority of each rule and the status of each proposal. Many readers use CLL as their first book on Lojban. This edition aims to serve as the default reference, including for jbotci.

This edition is an independent project of its maintainer. It is not an LLG publication, although it may later serve as the basis for an official edition. Write about the LLG as an outside body, cite its decisions as external sources, and do not speak for it.

Use the role and scope assigned for the current task. State uncertainty explicitly. Support claims with evidence. Do not reopen resolved decisions without new evidence or an instruction to reconsider them.

## Repository

The book uses DocBook 5 XML, with one file per chapter. DocBook provides markup for books and their content. The source files are in `chapters/`. Appendix `a01.xml` contains the chrestomathy, a collection of reading passages. Appendix `a03.xml` describes changes from the first edition.

Chapter 21 contains the formal grammar for word forms and syntax. PEG means parsing expression grammar. EBNF means extended Backus–Naur form. The chapter prints the PEG grammar for word forms beside the EBNF grammar for syntax. The PEG grammars for syntax stay online.

Target pull requests at `main`, the fork's development branch. Keep each issue's changes in a separate branch and pull request. Link the issue in the pull request description. Use the issue to establish the task's scope.

Do not commit to `geklojban-development`, which tracks upstream `lojban/cll`. Preserve `baseline/uncll-1.2.16`, the fixed baseline for comparisons with unCLL. That baseline contains upstream content and build fixes. Upstream's default branch, `docbook-prince`, contains the CLL 1.1 line.

## Sources and authority

Use resolved editorial decisions to determine how this edition treats a subject. Use primary sources to establish historical facts. A primary source directly records a decision, proposal, or event. Use the relevant issue to determine the scope of a change.

Prefer final decisions over older drafts and intermediate notes. Use frozen historical snapshots for rules fixed at a particular date. Do not substitute a live wiki page for an adopted snapshot. Treat parser output as evidence of implementation. Do not use it to override a rule's authority or meaning.

The Logical Language Group (LLG) is Lojban's official organization. The BPFK is the language-definition committee. The status labels below record where each rule comes from, not a claim that the language is frozen, and not a ranking of a rule's standing. A vote changes a rule's label, not its standing. Community use and dictionary entries do not by themselves give a rule a voted label.

The LLG did not stop existing after its 2022 meeting. Its annual members' meetings lapsed and resumed on December 28, 2025. The 2025 minutes record no decision about the language. The 2026 annual meeting took place by video conference on November 1, 2026. Its minutes are published at https://mw.lojban.org/papri/LLG_2026_Annual_Meeting_Minutes (revision 126633). They are a summary in indirect speech. At that meeting, President Karen Stein was absent, and Vice President Robert LeChevalier (lojbab), an LLG founder, called the meeting to order. The LLG roster at revision 126586 (November 2, 2026) lists LeChevalier as president from 2026. According to the minutes, LeChevalier stated in his Vice President's report that the 2002 baseline should remain available as historical documentation, that the idea of freezing the language specification had outlived its usefulness, and that further documentation should record how people actually use the language. He invited further discussion. Under the LFK item of the committee reports, he suggested that there may be less need for such a committee if the LLG moves to describing rather than prescribing the language. These are his views, stated in an officer's report and under a committee item. The members adopted no descriptive policy and no other policy about the language. Their only related motion formed a standing Publications Committee, whose remit is the LLG's publications, not the rules of the language. No motion at that meeting changed a rule of the language or adopted anything from chapter 22, and no official decision has changed a rule since the 2020 ratification.

When the book uses these records, follow these rules:

- Cite the 2026 minutes at the first place where a chapter reports what happened at the meeting. Link the page URL and name the place in the text. Anonymous readers cannot open old-revision (`oldid`) URLs on mw.lojban.org, so do not link one.
- Quote the minutes' wording as the minutes' wording, not as a speaker's own words.
- Tie each officer's title to a date or an event.
- Present the baseline as a historical record, and do not describe the language as frozen or final.

A checkpoint fixes a committee definition at a date.

Existential import requires the relevant class to have members.

Preserve these distinctions:

- Ratified by the LLG (`status:llg-ratified`) means adoption through an LLG vote. Only xorlo has this status among the post-CLL changes covered here. Xorlo is the reform of Lojban articles. Its history includes the 2004 checkpoint, 2007 interim adoption, and 2020 ratification.

  The ratified text is wiki revision 123823 plus two corrections. The corrections concern a `moklu` typo and the unicorn example. See issue #7 for the exact adopted text.
- Approved by the BPFK (`status:bpfk-approved`) means approval through a recorded BPFK vote. Dotside received approval on August 8, 2015. Dotside is the pause rule for Lojban name words. Tight binding of a tag to its following predicate received approval on March 15, 2016. Both decisions used the reauthorization charter.

  CGV means a consonant, glide, and vowel sequence. The CGV ban received approval on December 27, 2014, during the charter transition. That vote predates the reauthorization charter. That ban also has evidence of implementation.
- BPFK checkpoint (`status:checkpointed`) means fixed in an early BPFK checkpoint text. The authoritative texts are frozen snapshots from 2004–2005. Gadri are Lojban articles. BAI contains modal tags. The snapshots cover Letterals, Aspect, gadri, Magic Words, and six BAI sections.

  The Aspect checkpoint includes the reversal of ZAhO meanings when used as modal tags. The committee explicitly deferred `si`, `sa`, and `su`. Distance markers were outside the BAI checkpoint.
- Established usage (`status:de-facto`) means the language as speakers and the parsers use it, with no vote: supported by a working document of the definition effort, practice, or implementation. State the kind of evidence. This edition's non-importing `ro` follows the BPFK Inexact Numbers draft. That section is not a BPFK checkpoint. Morphology describes how word forms are built. PEG morphology has both a working document and implementation. This includes combining forms from borrowed words.

  The open-size readings of `za` and `ze'a` are established usage too, attested in written Lojban. The book teaches `za` as "some time away" and `ze'a` as "for some time", as in the BPFK Distance draft. Text that follows the first edition's "medium" stays correct. With `ZI` and `VA`, a tagged sumti that states the measure of the gap is established usage, beside the first edition's reference-point reading. In written Lojban, this measure reading is common with `ZI` and occasional with `VA`. With `VA`, a reference place stays the usual reading. A measure sumti counts from the speaker's here-and-now unless another reference point is in force.

  A `ki'o` at the start of the whole-number part has an understood `pa` before it. This reading is established usage too, attested in written Lojban. Under it, `ki'o` alone is 1,000 and `ki'o pa` is 1,001.

  The tested parsers implement `si` and `su` erasure. Camxes is the principal compatibility target across the surveyed tools.
- Proposal (`status:proposed`) means a written proposal that usage has not taken up. The e-series attitude markers belong here. Dictionary entries reflect the proposed senses, but they do not change the label. This edition selects the directive account on editorial grounds. The BPFK drafted and discussed that account but never completed or adopted it. Three parts of the BPFK tense drafts also belong here. The first part, in the Distance draft, is an open size for spatial `va` and `ve'a`. The book keeps the first edition's "medium" for them. The second part, also in the Distance draft, restricts `ZI` and `VA` to the measure reading alone. It excludes reference points. The third part, in the BPFK Tense draft, lets `ki` tag a sumti by itself, with no tense before it. That use sets a reference point. None of those proposed definitions has a recorded checkpoint text or approving vote.
- Open question (`status:unsettled`) means that sources, parsers, or speakers disagree without a final resolution. Subjects include `sa`, `na` scope, `lo'e`, `le'e`, `jei`, and `lo'i` of nothing. An editorial choice does not settle a dispute for the language as a whole. This edition teaches non-importing `ro` as Established usage, following the BPFK Inexact Numbers draft.

Do not teach an open question as settled. Label established-usage material and proposals. Preserve the 2007 promise that pre-xorlo CLL usage is "not incorrect." Describe changes without branding that older usage as an error.

## Editorial decisions

Issue #1 records the resolved editorial decisions. Apply those decisions unless the current task explicitly changes them. Keep the edition's teaching choices separate from official language decisions.

Apply the following decisions:

1. Describe mainstream current Lojban with explicit status labels.
2. Teach CLL's `na` rule with a status note. A prenex is a clause prefix containing terms or operators. `na` equals `naku` at the head of the prenex. Distinguish `na pu` from `pu na`.
3. Teach `ro` without existential import. `ro da poi broda cu brode` is true when nothing brodas. Mark this reading as Established usage, from the BPFK Inexact Numbers draft, which is not a BPFK checkpoint. Give a short status note in the main text. Record the first edition's importing rule and this change in the changes appendix. Preserve any separate reference requirement of explicit descriptions such as `ro lo broda`. Do not claim community usage or preference without evidence for that claim. See issue #230 and the November 11, 2026 decision on #1.
4. Treat the comma as a writing convention with no sound value.
5. Describe the intent of `sa` erasure. Mark its semantics as an Open question. State relevant differences between parsers. Do not prescribe unusual, unsupported behavior.
6. Favor modern examples when choosing between `le` and `lo`. Use fully modern examples in chapters 2 and 6. Elsewhere, retain `le` when the example specifically teaches it. Do not replace every `le` mechanically.
7. Keep the PEG grammar for word forms in chapter 21 beside the EBNF grammar. Keep the PEG grammars for syntax online. See issue #118 for this placement decision.
8. Teach classical hyphen placement as the norm. Note the broader forms that parsers accept. Acknowledge the 2019 veto.
9. Preserve the chrestomathy. Update its texts to modern rules or label them as pre-BPFK. Include at least one substantial, fully modern text.
10. Preserve chapter 21's cross-references to the EBNF grammar. Generate them from the grammar anchors during the build.
11. Represent rule status through semantic DocBook markup. Semantic markup records meaning rather than appearance. Let renderers produce margin marks or other presentation. See issue #47 for the design. Keep the sources usable by jbotci's direct DocBook renderer.
12. Put experimental features in the dialects chapter. These include the `zo'oi` family, `su'oi`/`ro'oi`, and the variants called CBM and ce-ki-tau. Keep them out of the main reference chapters. Introduce `zi'evla` in chapter 4 as this edition's term for free-form borrowings. The term means "free words."

## Book prose and examples

Assume that the reader knows no Lojban. Define each technical term at first use. Explain the relevant committee history before referring to it. Remove wording that requires knowledge of an earlier CLL edition.

Match CLL's voice: instructional, driven by examples, and lightly wry. Preserve meaning during stylistic rewrites. Do not add claims. Preserve every qualification and distinction. Keep unclear or ambiguous wording out of the book.

Use "group (traditionally called mass)" for `gunma`. Use `cmevla` for the word class of names. Choose example articles according to the editorial decisions above.

Give each changed rule a status marker. Include the change in the "Changes from the first edition" appendix. Do not claim community preferences or usage frequency without evidence that supports the exact claim. State a researched usage claim plainly in the book, and keep the corpus, counts, and method in the issue or pull request.

Make sure that every Lojban example agrees with the relevant grammar and meaning. Use parser, morphology, semantics, and dictionary tools as appropriate. Investigate suspicious examples with a parser. Make sure that each gloss matches the example's meaning. Label intentionally invalid examples.

An interlinear gloss translates words beneath the example. Use that structure in DocBook examples. Preserve the IDs of examples whose content survives.

## Review and validation

Read the changed files at the exact commit under review. Do not trust your remembered picture of the tree. If the source changes, review the new commit before relying on the previous verdict.

Make sure that earlier fixes address the reported problems. Do not repeat settled review points without new evidence. Explain findings with concrete evidence and a file location or example identifier. Write explanations that readers can understand without access to the conversation.

Make sure that the change addresses every item in the issue's scope. Record evidence for items that require examination. Explain any deferred item. Flag unrelated changes.

Make sure that XML is valid. Preserve surviving example IDs, anchors, and index entries. Use the established ID forms, including `cNsM` and `cNeXdY`. Keep presentation out of semantic markup.

Review tooling changes for correctness and reproducibility. Read existing test results before repeating expensive builds. Run focused tests when they resolve a concern. Use a full build when the final change can affect the book as a whole.

State unresolved disagreements and blockers. Do not treat a launched, interrupted, or empty review as approval. Make sure that a review finishes before relying on its result. Merge only when the current task authorizes it.

## Facts that need care

Preserve the following distinctions:

- Magic Words received a checkpoint in 2005. The frozen quotation definitions include the left-to-right conflict rule. `si`, `sa`, and `su` did not receive that checkpoint. Later unified magic-word rules are a community synthesis.

  BU forms letterals, symbols used as Lojban letters. The later synthesis conflicts with the frozen BU definition in some cases. The frozen text forbids `ba'e bu`, while the later synthesis and camxes allow it. Trace each rule to its source. Do not call the later synthesis a BPFK checkpoint.
- Distance markers `VA`, `ZI`, `VEhA`, and `ZEhA` were outside the 2005 BAI checkpoint.
- The ratified article definitions equate `PA broda` with `PA da poi broda`. Do not substitute `PA lo broda`. They also equate `PA sumti` with `PA da poi ke'a me sumti`. This preserves the description's own reference requirement.
- The 2020 article ratification covers wiki revision 123823 and the two named corrections. A live wiki page is not the ratified text.
- The first edition's CLL 16.8 gives `ro` existential import. This edition teaches non-importing `ro`, following the BPFK Inexact Numbers draft, labelled Established usage. Record the first edition's rule in the changes appendix. Non-importing `ro` preserves ordinary quantifier duality and contradictory `na` negation.
- Dotside requires a pause on both sides of a cmevla, but the written dots are only reminders of it. Where spaces already show the word breaks, a reader can always infer the pauses, so undotted text is not wrong. The book writes the dots consistently because it is partly a textbook.
- The comma is transparent to the morphology in established usage. It never makes an invalid vowel pair valid, and it never changes how a valid pair is pronounced. A brivla or cmavo has one syllabification under the morphology rules, so a comma there only shows a syllable boundary that already exists and is always redundant. A cmevla need not be syllabifiable at all (`.t.` is a valid name), and a comma there can show the intended syllable boundaries, but it still does not affect which letter sequences are valid. Camxes and jbotci ignore commas everywhere, which is compatible with this usage and more permissive. Gencmu's grammar that follows CLL 1.1 lets a comma separate vowels that otherwise cannot be adjacent, as in the first edition's `bang,r,kore,a`. That is an intentional design for the old rules and does not reflect current usage.
- Jbovlaste is read-only. Lensisku is its de facto successor. Neither dictionary's content has official status merely because it appears there.
- The 2025 minutes are at https://mw.lojban.org/papri/LLG_2025_Annual_Meeting_Minutes, the 2026 minutes are at https://mw.lojban.org/papri/LLG_2026_Annual_Meeting_Minutes (revision 126633), and the roster of members and directors is at https://mw.lojban.org/papri/LLG_members. At revision 126586 (November 2, 2026), the roster lists nine members who joined in 2026 and two directors whose terms began in 2026. None of these pages records a decision that changes a rule of the language.

## Builds

The full book build uses `Dockerfile` and `run_container.sh`. Prince produces the PDF. Use `./cll_build -t chapters/NN.xml` for a single chapter. Make sure that XML agrees with the definitions in `dtd/` through `xmllint`.

## Releases

The `.env` file defines the edition's branding. `TITLE` gives the title, and `VERSION` gives the version. Optional `SUBTITL` gives the subtitle. `scripts/merge.sh` puts these values on the title page. An empty `SUBTITL` produces no subtitle element.

Keep `main` at `<prefix>-<last release>+dev`, where the prefix (without a hyphen) is `colojban` for versions before 1.5.0 and `cabjbo` from 1.5.0 on. The last release includes prereleases. Keep `main` at `cabjbo-1.5.0+dev` until the next release. Published versions before 1.5.0 keep `colojban-<version>`. Before creating an `edition/X.Y.Z` branch, make sure that all branding values describe the intended release. Set that branch's `VERSION` to `<prefix>-X.Y.Z`, or to `<prefix>-X.Y.Z-rcN` for a release candidate (for example `cabjbo-1.6.0-rc1`); a bare number is not valid. Do not retain an upstream title or a stale subtitle.

A release uses tag `vX.Y.Z` at the exact published commit on `edition/X.Y.Z`. The `pages` branch lists it in `pages/versions.tsv`. Its optional third column lists formats, separated by commas. An empty or missing column means `html,epub,pdf`.

The formats select these release files:

- `html` selects the online book, comparison pages, and `cll-<version>-html.tar.gz`.
- `epub` selects `cll.epub`. Word pop-ups use definitions from its glossary.
- `epub-ruby` selects `cll-ruby.epub`. Most of its examples are lines of Lojban words, with each gloss over its word as ruby.
- `epub-tables` selects `cll-tables.epub`. Each printed line of its examples is a table of its own.
- `pdf` selects Prince's `cll.pdf`.
- `pdf-weasyprint` selects `cll-weasyprint.pdf`.
- `pdf-typst` selects `cll-typst.pdf`.
- `pdf-context` selects `cll-context.pdf`.
- `markdown` selects the Markdown edition. It adds no release file. The site's start page links the edition for the newest final release, and the page of past versions links it for earlier final releases. Nothing else on the site changes.

Any combination works, but `markdown` needs at least one other format. Comparison pages require `html` because they use the online book's assets. Each release must contain exactly the files that its formats select. Versions 1.3.6 and 1.3.7 list `html,epub,pdf,pdf-weasyprint`. Version 1.5.0 lists `html,epub,epub-ruby,epub-tables,pdf,pdf-weasyprint,markdown`. Among the additional PDF engines, only WeasyPrint is ready for publication. Typst and ConTeXt need more work before publication.

A prerelease is a version before its final release. For example, version `1.3.6-rc1` uses tag `v1.3.6-rc1` and its own branch, `edition/1.3.6-rc1`. Mark its GitHub release as a prerelease. Keep its branding consistent with that version. Never reuse an edition branch for the final release.

Versions 1.3.6, 1.3.7 and 1.5.0 were published directly, without a release candidate. Versions 1.3.6 and 1.3.7 use `html,epub,pdf,pdf-weasyprint`. Version 1.5.0 uses `html,epub,epub-ruby,epub-tables,pdf,pdf-weasyprint,markdown`.

The site builds prereleases but omits them from the top-level start page. Readers reach each prerelease through its GitHub release links. `/latest/` selects the newest final release. If no final release exists, the site has no `/latest/` redirect.

Follow this release order:

1. Create the release as a draft with its notes.
2. Add the version entry to `pages/versions.tsv` on `pages`.
3. Wait for the deployment to attach the files that the format column selects. If the row lists `markdown`, wait for the `markdown-edition` run too.
4. Make sure that the draft contains the correct files and notes, and do the draft check below for the final source commit.
5. Publish the release when the current task authorizes publication.
6. If the published release is the newest final release, run the Pages workflow on `pages` (`gh workflow run pages.yml --ref pages -R OWNER/REPO`), wait for it to succeed, and make sure that the start page, the page of past versions and `/latest/` show the new release. Publication itself starts no deployment, and a published release candidate stays off those pages, so this step does not apply to one.
7. After publication, set `VERSION="<prefix>-<version>+dev"` in `.env` on `main`, where `<version>` is `X.Y.Z` or `X.Y.Z-rcN` for a release candidate (prefix `colojban` before 1.5.0, `cabjbo` from 1.5.0 on), and update the guidance that names the last release, here and in `docs/releasing.md`, as for 1.5.0.

Check the draft before publication, and check it again after any change to it.
A push to an edition branch starts no workflow.
So without these checks, a stale Markdown tag can reach publication, and publication freezes it.
Below, X.Y.Z is the version, and OWNER/REPO is the repository that you release.

1. Keep `vX.Y.Z` and `edition/X.Y.Z` on the intended commit.
   After a correction, move both to the corrected commit.
   That commit is the source commit: `git rev-parse 'vX.Y.Z^{commit}'`.
2. After a change to the draft, run both workflows on `pages` again:

   ```sh
   gh workflow run pages.yml --ref pages -R OWNER/REPO
   gh workflow run markdown-edition.yml --ref pages -R OWNER/REPO
   ```

   The push of the version row starts both runs the first time.
   Wait until both runs finish.
   `gh run list --workflow markdown-edition.yml -R OWNER/REPO` finds the run, and `gh run view RUN-ID --log -R OWNER/REPO` shows its log.
3. Make sure that the Pages run succeeded, and that the draft has the files of its format column again.
4. If the row lists `markdown`, check the Markdown run for this version:
   - The line `[X.Y.Z] build from edition/X.Y.Z at COMMIT` names the source commit.
   - The summary line for the version reads `[X.Y.Z] unchanged at TAG-COMMIT`, or contains `to TAG-COMMIT`.
   - No `::error::` line names `[X.Y.Z]`.
   - `git ls-remote https://github.com/OWNER/REPO refs/tags/markdown/vX.Y.Z` gives TAG-COMMIT.
   - A passage that the change corrected reads correctly in the tagged tree or in its zip.

   Use the run log, not the commit message on `markdown-edition`.
   A rebuild with the same files keeps the old commit, and its message can name an earlier source commit.
   If an older published version logs `the build differs from markdown/v<other>`, the run still pushes any update for `X.Y.Z` before it exits with status 1.
   When every point above holds for `X.Y.Z`, that error for another version does not block the release.
   If `edition/<other>` moved away from `v<other>`, put that branch back on `v<other>`.
   To compare them, run `git ls-remote origin refs/heads/edition/<other>` and `git rev-parse 'v<other>^{commit}'`.
   Otherwise, leave `markdown/v<other>` and its row in `pages/versions.tsv` unchanged.
5. If you cannot establish any of these points, stop, and do not publish.

While a Pages deploy runs, do not publish a release. Wait until that deploy finishes before publishing. The pipeline reads the draft state before each group of release changes. That read does not lock the release.

Do not change a published release's book files. The site serves those files directly from its release assets. Only comparison pages, each version's index page, the start page, the page of past versions, and the link-preview tags that the deploy adds to the served pages use current tooling. The deploy renders the square preview to one PNG at the site root and adds an `og:image` tag with that PNG's address to the `<head>` of every online book page of every version, including published versions; a `twitter:card` that a page already has stays `summary`, and older book pages without one do not gain one. The release archive `cll-<version>-html.tar.gz` never changes: the HTML build setting for the preview image URL (`og_image_url`, or `CLL_OG_IMAGE_URL`) is empty by default, and the archive is built with the empty value, so it has no `og:image` and no deployment (Pages) address. The reading bar's link to the source repository is part of the book, not a deployment address, and stays in the archive. If a published release has missing or extra files, stop the deployment. Keep its format column unchanged after publication.

Do not move an `edition/X.Y.Z` branch or its tag `vX.Y.Z` after publication. The Pages deployment computes the comparisons of a published version from the commit of its tag, and those of a draft from its branch. The `markdown-edition` workflow rebuilds a published version from its branch only to check the frozen edition, so a moved branch makes that check report a difference. Publish a new version for a correction.

The `markdown-edition` workflow on `pages` builds the Markdown edition with `scripts/build-gfm.sh` from `edition/X.Y.Z`. Only an edition branch that has that script can list `markdown`. The workflow commits each version to the branch `markdown-edition`, with the edition at the root, and tags the commit `markdown/vX.Y.Z`. The commits form one line in version order, and the branch head is the newest version. Release notes link the zip `https://github.com/OWNER/REPO/archive/refs/tags/markdown/vX.Y.Z.zip` (OWNER/REPO is the repository that you release; for this repository, `int19h/cll`), and say that it holds the book, not the source. The workflow names no repository: it pushes to the repository that runs it and prints links from the Actions context, so a fork publishes its own edition. While the release is a draft, its tag can move to a new build. After publication, the tag and its commit never change. Before publication, do the draft check above. The workflow never deletes a `markdown/vX.Y.Z` tag when a row leaves `pages/versions.tsv` or stops listing `markdown`. If you abandon a draft or release candidate before publication, remove its row, and then run `git push origin --delete refs/tags/markdown/vX.Y.Z`. If no remaining row lists `markdown`, the workflow logs `No version lists markdown.` and leaves `markdown-edition` as it is, so the branch still shows the abandoned draft. In that case only, you can run `git push origin --delete refs/heads/markdown-edition`. The next Markdown run makes the branch again. See `docs/releasing.md`.

Keep build caches in the draft release `site-build-cache`. Do not publish that release. The workflow input `force_rebuild` bypasses the cache.

Compare release notes with this fork's previous final release. Skip prereleases when choosing that release. The first release, 1.3.2, instead compares with upstream `geklojban-1.2.16`, frozen as `baseline/uncll-1.2.16`. Do not claim changes that unCLL already made. Dotside and classical hyphen rules are examples of that risk.

The changes appendix compares with the first edition. Release notes summarize what readers gain from the current release. Link the relevant visual comparisons instead of repeating the appendix.

The site provides these comparisons:

- `diff_from_official/` compares with official CLL 1.1. Its source is tag `v1.1-2016-08-26-html`, commit `6c0556c7`, which matches the build published by lojban.org.
- `diff_from_uncll/` compares with the unCLL 1.2.16 baseline.
- `diff_from_previous/` compares with this fork's previous final release. It skips prereleases for every version, including release candidates. The site builds versions from oldest to newest. The oldest release uses the unCLL comparison here.

The comparison pages show the whole book with changes marked in place. The deployment computes those changes from DocBook sources. Keep each comparison consistent with the exact published text.
