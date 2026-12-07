const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");

const root = path.resolve(__dirname, "..");
const variants = ["difference.html", "difference_prefixed.html"];

const previewTags = [
  '<meta content="Book description" name="description" />',
  '<meta property="og:title" content="Book title" />',
  '<meta content="Book description" property="og:description" />',
  '<meta property="og:site_name" content="Book" />',
  '<meta content="website" property="og:type" />',
  '<meta name="twitter:card" content="summary" />',
  '<meta content="#1f5f5b" name="theme-color" />',
];

const themeTags = [
  '<meta name="color-scheme" content="light dark" />',
  '<style>:root { color-scheme: light; }</style>',
  '<script src="assets/scripts/theme.js"></script>',
  '<link rel="stylesheet" href="assets/css/theme.css" media="screen" />',
  '<link rel="stylesheet" href="assets/css/forced-colors.css" media="screen" />',
];
const themeSwitch = [
  '<div class="theme-switch" role="group" aria-label="Colour theme" hidden="hidden">',
  '  <span class="theme-switch-label">Theme</span>',
  '  <button type="button" data-theme-choice="automatic" aria-pressed="true"><span>Automatic</span></button>',
  '</div>',
];

function page({ body = "The old wording.", generator = "Original", assets = [], previews = [], theme = false } = {}) {
  return [
    "<!DOCTYPE html>",
    "<html>",
    "  <head>",
    "    <title>Book</title>",
    `    <meta name="generator" content="${generator}" />`,
    ...[...assets, ...previews, ...(theme ? themeTags : [])].map((tag) => `    ${tag}`),
    "  </head>",
    "  <body>",
    ...(theme ? themeSwitch : []),
    `    <p>${body}</p>`,
    "  </body>",
    "</html>",
  ].join("\n");
}

function compare(folder, oldPage, newPage) {
  for (const [side, html] of [["old", oldPage], ["new", newPage]]) {
    const directory = path.join(folder, `diff_${side}_xhtml_no_chunks`);
    fs.mkdirSync(directory, { recursive: true });
    // Match the line normalization used by diff_official and diff_upstream.
    const normalized = html.replaceAll("<", "\n<").split("\n")
      .filter((line) => line.trim() !== "").join("\n") + "\n";
    fs.writeFileSync(path.join(directory, "index.html"), normalized);
  }
  execFileSync(process.execPath, [path.join(root, "scripts/diff.js"), path.relative(root, folder)]);
  return variants.map((file) => fs.readFileSync(path.join(folder, file), "utf8"));
}

test("ignored preview tags leave both legacy comparison outputs unchanged", (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "cll-legacy-diff-"));
  t.after(() => fs.rmSync(folder, { recursive: true }));
  const untagged = page();
  const tagged = page({ previews: previewTags });
  const control = compare(path.join(folder, "control"), untagged, untagged);
  const taggedNew = compare(path.join(folder, "tagged-new"), untagged, tagged);
  const taggedOld = compare(path.join(folder, "tagged-old"), tagged, untagged);

  for (const [i, file] of variants.entries()) {
    assert.equal(taggedNew[i], control[i], `${file}, preview tags on the new page`);
    assert.equal(taggedOld[i], control[i], `${file}, preview tags on the old page`);
  }
});

test("the new head supplies rendering assets while the comparison marks body edits", (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "cll-legacy-diff-"));
  t.after(() => fs.rmSync(folder, { recursive: true }));
  const assets = [
    '<script src="assets/scripts/word-cards.js"></script>',
    '<link rel="stylesheet" href="final.css" />',
    '<style media="print">p { widows: 2; }</style>',
  ];
  const outputs = compare(folder, page(), page({ body: "The new wording.", generator: "Updated", assets }));
  for (const [i, output] of outputs.entries()) {
    const [head, body] = output.split("</head>");
    assert.ok(head.includes('content="Updated"'));
    for (const asset of assets) assert.ok(head.replace(/\n(?=<)/g, "").includes(asset));
    assert.doesNotMatch(head, /<(del|ins|span class="diff_pre")\b/);
    assert.match(body, /<del[^>]*>old<\/del>/);
    assert.match(body, /<ins[^>]*>new<\/ins>/);
    if (i === 1) {
      assert.match(body, /<span class="diff_pre">del`<\/span><del[^>]*>old<\/del>/);
      assert.match(body, /<span class="diff_pre">ins`<\/span><ins[^>]*>new<\/ins>/);
    }
  }
});

test("book theme markup stays out of both inputs to the legacy comparison", (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "cll-legacy-diff-"));
  t.after(() => fs.rmSync(folder, { recursive: true }));
  const oldPage = page();
  const newPage = { body: "The new wording.", generator: "Updated" };
  const control = compare(path.join(folder, "control"), oldPage, page(newPage));

  for (const [label, oldHtml, newHtml] of [
    ["old only", page({ theme: true }), page(newPage)],
    ["new only", oldPage, page({ ...newPage, theme: true })],
    ["both", page({ theme: true }), page({ ...newPage, theme: true })],
    ["older markup", oldPage, page({ ...newPage, theme: true })
      .replace("<style>", '<style media="print">')],
  ]) {
    const outputs = compare(path.join(folder, label), oldHtml, newHtml);
    for (const [i, file] of variants.entries()) {
      assert.equal(outputs[i], control[i], `${file}, theme on ${label}`);
    }
  }
});

test("reading controls stay out of the comparison and the book text stays in", (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "cll-legacy-diff-"));
  t.after(() => fs.rmSync(folder, { recursive: true }));
  const oldPage = page();
  const newPage = page({body: "The new wording."});
  const readingPage = newPage
    .replace("</head>", '<link rel="stylesheet" href="assets/css/reading-bar.css" /><style id="reading-print">hide controls</style></head>')
    .replace("<body>", '<body><a id="reading-skip">Skip to text</a><header id="reading-bar"><nav>Book navigation</nav></header><main id="text" tabindex="-1"><h1 class="reading-running-head">Running head</h1>')
    .replace("</body>", '</main><nav id="reading-end">End links</nav><nav id="reading-contents"><ol><li><details><summary>Contents</summary></details></li></ol></nav><section id="reading-theme" class="reading-popover reading-menu reading-theme-menu" popover="auto">Theme</section><section id="reading-width" class="reading-popover reading-menu reading-width-menu" popover="auto"><div class="reading-width-head"><label>Text width</label><output>100%</output><button>Reset</button></div><div class="reading-width-row"><input type="range"/></div></section><section id="reading-more" class="reading-popover reading-menu reading-more-menu" popover="auto"><div>More links</div></section></body>');
  const oldInfo = '<div class="back-to-info-link"><a href="http://www.lojban.org/cll">Book Info Page</a></div>';
  const previousEdition = oldPage.replace("<body>", "<body>" + oldInfo + "<hr />")
    .replace("</body>", "<hr />" + oldInfo + "</body>");
  assert.deepEqual(compare(path.join(folder, "reading"), previousEdition, readingPage),
    compare(path.join(folder, "control"), oldPage, newPage));
});
