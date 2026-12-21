# Releasing this edition

This guide describes releases from the `int19h/cll` fork.
[AGENTS.md](../AGENTS.md#releases) defines the release rules.
A prerelease is a version before its final release.

A release needs separate authorization to publish.
Do not publish a release until the current task authorizes publication.
Use separate worktrees for the edition branch and the `pages` branch.

## Prepare the edition

Start from the reviewed commit on `main`.
Make sure that the relevant tests and a full local build pass.
Read the generated book in every format selected for the release.

Before creating an edition branch, make sure that `.env` describes the intended release.
`TITLE` names the book, and `VERSION` names the edition.
Optional `SUBTITL` supplies a subtitle.
An empty `SUBTITL` produces no subtitle element.
Make sure that the title and subtitle contain no stale upstream branding.

Create `edition/<version>` at the intended release commit.
Set its `.env` value for `VERSION` to the edition version for that release: `colojban-<version>` before 1.5.0, `cabjbo-<version>` from 1.5.0 on (a release candidate follows its base version, so a published 1.5.0 release candidate is `cabjbo-1.5.0-rcN`).
Commit that change on the edition branch.
Keep `main` at `<prefix>-<last release>+dev` with the same prefix rule (the prefix, without a hyphen, is `colojban` or `cabjbo`).
The last release includes prereleases.
After `1.3.7`, use `colojban-1.3.7+dev` on `main` until the final 1.5.0 is published, then `cabjbo-1.5.0+dev`; a published 1.5.0 release candidate does not move `main`.

For example, `1.3.6-rc1` uses branch `edition/1.3.6-rc1` and tag `v1.3.6-rc1`.
The final `1.3.6` release uses its own `edition/1.3.6` branch and `v1.3.6` tag.
Never reuse a prerelease branch for the final release.
Versions 1.3.6 and 1.3.7 were published directly, without a release candidate.

## Write the release notes

Compare the edition with this fork's previous final release.
Skip prereleases when choosing that release.
For the first fork release, 1.3.2, use `baseline/uncll-1.2.16` instead.
That branch freezes upstream `geklojban-1.2.16`.

Describe what readers gain from this release.
Do not claim changes that unCLL already contains, such as dotside or classical hyphen rules.
The changes appendix compares with the first edition and serves a different purpose.
Link the visual comparisons instead of repeating the appendix.

If the release lists `markdown`, link the zip of its Markdown edition:
`https://github.com/OWNER/REPO/archive/refs/tags/markdown/v<version>.zip`.
OWNER/REPO is the repository that you release; for this repository, `int19h/cll`.
A fork uses its own, and the `markdown-edition` workflow prints the links of the repository that runs it.
Say that this zip holds the book, not the source.
GitHub attaches "Source code" archives to every release, and those hold the source.
When the previous final release also has a Markdown edition, you can link the comparison of the two, such as `https://github.com/OWNER/REPO/compare/markdown/v1.5.0...markdown/v1.6.0`.

The site provides three comparisons:

- `diff_from_official/` compares with official CLL 1.1, tag `v1.1-2016-08-26-html`, commit `6c0556c7`.
- `diff_from_uncll/` compares with `baseline/uncll-1.2.16`.
- `diff_from_previous/` compares with the previous final release and skips prereleases.

The oldest release uses the unCLL comparison for `diff_from_previous/`.
The site computes these comparisons from DocBook sources at the edition commits.
Each comparison must agree with the exact published book.

## Create the draft

Push only the intended edition branch and its tag to `origin`.
Make sure that `v<version>` points to the exact edition commit.
Create a draft release at that tag with the reviewed notes.
For a release candidate, mark the GitHub release as a prerelease too.

In the separate `pages` worktree, add a row to `pages/versions.tsv`.
The first column contains the version, and the second contains `edition/<version>`.
The optional third column contains formats separated by commas.
An empty or missing third column selects `html,epub,pdf`.

The formats select these files:

- `html` selects `cll-<version>-html.tar.gz`, the online book, and its comparison pages.
- `epub` selects `cll.epub`.
- `epub-ruby` selects `cll-ruby.epub`.
  In that ePub, most examples are lines of Lojban words, with each gloss over its word as ruby.
- `epub-tables` selects `cll-tables.epub`.
  In that ePub, each printed line of an example is a table of its own.
- `pdf` selects Prince's `cll.pdf`.
- `pdf-weasyprint` selects `cll-weasyprint.pdf`.
- `pdf-typst` selects `cll-typst.pdf`.
- `pdf-context` selects `cll-context.pdf`.
- `markdown` selects the Markdown edition.
  It adds no file to the release.
  The site's start page links the edition for the newest final release, and the page of past versions links it for earlier final releases.
  Nothing else on the site changes.
  See [The Markdown edition](#the-markdown-edition).

Any combination works, but `markdown` needs at least one other format.
Only an edition branch whose `scripts/Makefile` has the targets `epub_ruby` and `epub_tables` can list `epub-ruby` and `epub-tables`.
Comparison pages require `html` because they use the online book's assets.
Versions `1.3.6` and `1.3.7` use `html,epub,pdf,pdf-weasyprint`.
Typst and ConTeXt need more work before publication.

These example rows contain tab characters between columns.
The row of 1.3.7, which has no Markdown edition:

```text
1.3.7	edition/1.3.7	html,epub,pdf,pdf-weasyprint
```

A row that keeps those four formats and adds the two other ePub files and the Markdown edition, as for 1.5.0.
The real row lists every format of that release, so it can list more:

```text
1.5.0	edition/1.5.0	html,epub,epub-ruby,epub-tables,pdf,pdf-weasyprint,markdown
```

Commit the version entry on `pages`.
Push that branch only when the current task authorizes a deployment.
The push starts the Pages deployment, which attaches the selected files to the draft.
If the row lists `markdown`, the push also starts the `markdown-edition` workflow.
Wait until the deployment and that workflow finish.

## The Markdown edition

The format `markdown` publishes the Markdown edition of a version.
The `markdown-edition` workflow on `pages` builds it with `scripts/build-gfm.sh` from `edition/<version>`.
Only an edition branch that has `scripts/build-gfm.sh` can list `markdown`.
The editions before 1.5.0 do not have it.
For such a version, the workflow fails with a message and changes nothing.

The workflow commits each version to the branch `markdown-edition`, with the edition at the root.
Each version is one commit, tagged `markdown/v<version>`.
For the repository that runs the workflow, the zip of a version is `https://github.com/OWNER/REPO/archive/refs/tags/markdown/v<version>.zip` and GitHub shows the edition at `https://github.com/OWNER/REPO/tree/markdown/v<version>`, where OWNER/REPO is that repository (for this repository, `int19h/cll`).
The workflow and its script name no repository.
They push to the repository that runs them, and take its address from the Actions context (`github.server_url` and `github.repository`).
So a fork that runs the workflow publishes its own Markdown edition.

The commits form one line in version order, oldest first.
A prerelease comes before its final release, as on the site.
The branch head is always the commit of the newest version.
So GitHub can compare two versions, such as `markdown/v1.5.0...markdown/v1.6.0`.

While a release is a draft, its tag can move to a new build.
The workflow then makes a new commit on the commit of the version before it, and moves the branch head to the newest version.
The old draft commit leaves the branch.
A published release never changes: its tag and its commit stay.
Every version before the newest published version stays too, because the history is one line.

A tool update on the machine that runs the workflow can change the build output of an older published version.
Every later run then logs `::error::[<version>] the build differs from markdown/v<version>` and `[<version>] differs, kept at <commit>`.
The run keeps that tag, pushes any new draft commits, and exits with status 1 at the end.
An error that names only older versions does not block a new release when [Check the draft](#check-the-draft) passes for the new version.
If `edition/<version>` moved away from `v<version>`, put that branch back on `v<version>`.
To compare them, run `git ls-remote origin refs/heads/edition/<version>` and `git rev-parse 'v<version>^{commit}'`.
Otherwise, leave `markdown/v<version>` and its row in `pages/versions.tsv` unchanged, because that tag is the published edition.

When you remove an unpublished draft or release candidate from `pages/versions.tsv`, or remove `markdown` from its row, the workflow does not delete `markdown/v<version>`.
GitHub continues to serve that tag and its zip archive.
If you abandon a draft or release candidate before publication, remove its row and delete that tag by hand:

```sh
git push origin --delete refs/tags/markdown/v<version>
```

If no remaining row in `pages/versions.tsv` lists `markdown`, the workflow logs `No version lists markdown.` and leaves `markdown-edition` as it is.
The branch then still shows the abandoned draft, and `README.md` links that branch.
In that case only, you can delete the branch: `git push origin --delete refs/heads/markdown-edition`.
The next Markdown run makes the branch again.

The build takes its date from the edition commit, so a rebuild of the same commit gives the same files.
A rebuild that gives the same files makes no new commit.

The workflow runs when `pages/versions.tsv` changes on `pages`.
After a change to a draft, start it by hand, as [Check the draft](#check-the-draft) says.
It does not stop or change the Pages deployment.

## Check the draft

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

## Review and publish

Make sure that the draft contains exactly the files selected by its format column.
If the row lists `markdown`, do every step of [Check the draft](#check-the-draft) for the final source commit.
Read the edition on GitHub, and make sure that its title page names the version.
Make sure that the HTML archive contains the complete site for that version.
Read the attached books and the release notes.
Make sure that the tag, edition branch, branding, and comparisons agree.

The first release that contains the service worker needs an offline test of the draft.
Do this after the deployment finishes and before publication.
Use current Chrome, Firefox, and Safari, and include one phone.
Follow the eight steps in [Offline reading of a draft release](checks.md#offline-reading-of-a-draft-release).
Do not publish the release until every step succeeds in each browser.

While a Pages deployment runs, do not publish a release.
The pipeline reads the draft state before each group of release changes.
That read does not lock the release.
After the deployment finishes, publish only with explicit authorization for publication.

After publication, if the published release is the newest final release, run the Pages deployment again and wait until it finishes:

```sh
gh workflow run pages.yml --ref pages -R OWNER/REPO
```

Publication itself starts no deployment. This deploy is what updates the site: the start page, the page of past versions and `/latest/` offer the newly published release only after it, so make sure that they show it. While the release was a draft, they offered the previous published final release, and the draft stayed reachable at its own `/X.Y.Z/` path for the checks above. A published release candidate is not the newest final release and stays off those pages, so this deploy is not needed for one.

After publication, set `VERSION="<prefix>-<version>+dev"` in `.env` on `main`, with prefix `colojban` before 1.5.0 and `cabjbo` from 1.5.0 on (prefix without a hyphen).
Update the guidance that names the last release, in this guide and in the "Releases" section of `AGENTS.md`.
After 1.3.7, for example, `main` moved to `colojban-1.3.7+dev`; after the final 1.5.0 it moves to `cabjbo-1.5.0+dev`, while a published 1.5.0 release candidate leaves it at `colojban-1.3.7+dev`. Published versions before 1.5.0 keep the `colojban` prefix.

The site builds prereleases but omits them from the top-level start page.
Readers reach prereleases through their GitHub release links.
`/latest/` selects the newest final release.
If no final release exists, the site provides no `/latest/` redirect.

## Preserve published releases

Do not replace or change a published release's book files.
The site serves those files directly from the release assets.
Only comparison pages, each version's index page, the start page, the page of past versions, and the link-preview tags that the deploy adds to the served pages use current tooling.
The deploy renders the square preview (`social` in `scripts/epub_branding.rb`) to one PNG at the site root and adds an `og:image` tag with that PNG's address to the `<head>` of every online book page of every version, including published versions.
A `twitter:card` that a page already has stays `summary`, so link cards stay small; older book pages without one do not gain one.
The release archive never changes: the HTML build setting for the preview image URL (`og_image_url`, or `CLL_OG_IMAGE_URL` in the environment) is empty by default, and the archive `cll-<version>-html.tar.gz` is built with the empty value, so it has no `og:image` and no deployment (Pages) address and stays fully relocatable.
The reading bar's link to the source repository is part of the book, not a deployment address, and stays in the archive.
At the script level, an explicitly empty preview URL turns the preview tag off; in the Pages workflow the off value is `none` (see [Set up a fork's own site](#set-up-a-forks-own-site)).
If a published release contains missing or extra files, stop the deployment.

Keep its format column unchanged after publication.
Do not move its edition branch or tag.
The Pages deployment computes the comparisons of a published version from the commit of its tag `v<version>`, and those of a draft from its edition branch.
The `markdown-edition` workflow rebuilds a published version from its edition branch only to check the frozen edition.
A moved branch makes that check report a difference.
Do not move its tag `markdown/v<version>` either.
Publish a new version for a correction.

Keep build caches in the draft release `site-build-cache`.
Do not publish that release.
The workflow input `force_rebuild` bypasses the cache.
It does not permit changes to published book files.

## Set up a fork's own site

A fork can serve its own copy of the book from its own GitHub Pages.
The site tooling names no repository and no Pages address of its own.
Two different repositories matter: the workflow repository (the fork itself, which hosts the deploy, the releases, the build cache and the Pages lookup) and the display repository (the one that links in pages name).
The deploy always uses the workflow repository for releases, cache and the Pages lookup.
It derives the site address from that repository's Pages configuration, and the display address from the workflow's own repository (`github.repository` and `github.server_url`).
A repository variable can override the site address and the display repository, each on its own.

To set up the site, in this order:

1. Enable Actions in the fork (Settings, Actions). Workflows in a fork do not run until the fork's owner enables them.
2. In the fork's Settings, open Pages and set the source to GitHub Actions. If the fork uses a deployment policy for the `github-pages` environment, allow the `pages` branch in it.
3. Copy the branches and tags that the site needs to the fork: `main`, `pages`, the `edition/<version>` branches and their tags `v<version>` that `pages/versions.tsv` lists, and `baseline/uncll-1.2.16`.
   Copying branches and tags brings no GitHub releases or assets, so at first the fork has no releases of its own (step 5).
4. Optional: set repository variables.
   `SITE_URL` overrides the site address; give the full address with its trailing slash, such as the address of a custom domain.
   `SITE_REPOSITORY` overrides the display repository as `owner/repo`; the deploy combines it with the workflow's server address, and uses the workflow repository for everything else.
   `OG_IMAGE_URL` overrides the preview image address; a custom external address must serve an image that you supply there, because the deploy renders only its own root PNG. Leave it unset for the default (the PNG at the site address). Set it to `none` to turn the preview off: no page then has `og:image`, and the deploy still serves the book. An empty value cannot mean off, because an unset variable reads as empty too.
   Leave `SITE_URL` and `SITE_REPOSITORY` unset to use the fork's own Pages address and repository.
5. Create the fork's own draft releases, but do not publish them yet. For each version in `pages/versions.tsv`, create a draft release at tag `v<version>` with your own notes in the fork, as [Create the draft](#create-the-draft) describes. Copied tags bring no notes, so write the fork's own. Until a version has a published release in the fork, its read-online pages still work from the Pages build, but its release-download and archive links have no file to point to.
6. Push a real change to the fork's `pages` branch, and make the change touch `pages/versions.tsv`. That push starts the Pages deploy, which attaches the files of each version's formats to its draft. When a listed version still needs its Markdown tag built, the same push starts the `markdown-edition` workflow only if `pages/versions.tsv` changed, so touch that file. Running a workflow by hand needs its file on the default branch, and both workflows live only on `pages`, so use a push here and for a corrected draft later (edit the draft, then push a change that touches `pages/versions.tsv` again) instead of the manual runs in [Check the draft](#check-the-draft).
7. Wait for both workflows to finish, then check each draft as [Check the draft](#check-the-draft) describes: it holds exactly the files that its row's format column selects. Only for a row that lists `markdown`, also check the fork's `markdown/v<version>` tag; rows without `markdown` produce no tag (the copied rows for 1.3.2–1.3.7 list none). Check the site's public links against the configured display repository, which can differ from the fork. Only then publish the drafts, as [Review and publish](#review-and-publish) describes.
8. Check the fork's Pages address for the preview setting that you chose.
   With the default or a custom preview address, every online book page has exactly one `og:image` in its `<head>` with that address, the PNG exists at that address, and no page names the repository that you forked from. With `none`, no page has `og:image`.

Without a display override, release-note, download and Markdown-edition links come from the repository that runs the workflow, so the fork's links name the fork once the fork publishes them. With a `SITE_REPOSITORY` display override, those public links point at that repository instead, so it must have matching releases and tags for the links to work; the workflow still writes releases, cache and tags only to its own repository. A custom external `OG_IMAGE_URL` must serve an image that you supply at that address; the deploy renders only its own root PNG.
To link the fork's own repository from a locally built online book, build the HTML with `book_source_url` (or `CLL_BOOK_SOURCE_URL`) set to the fork's repository address; the default names this edition's repository. In GitHub Actions, `scripts/build-selected-formats.sh` and the site build derive that address from the workflow repository on their own, and `run_container.sh` forwards `CLL_BOOK_SOURCE_URL` and `CLL_OG_IMAGE_URL` into the container.
The HTML archive always builds with an empty preview address, whichever repository builds it.
