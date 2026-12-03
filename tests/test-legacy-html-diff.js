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

function page({ body = "The old wording.", generator = "Original", assets = [], previews = [] } = {}) {
  return [
    "<!DOCTYPE html>",
    "<html>",
    "  <head>",
    "    <title>Book</title>",
    `    <meta name="generator" content="${generator}" />`,
    ...[...assets, ...previews].map((tag) => `    ${tag}`),
    "  </head>",
    "  <body>",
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
    '<meta name="color-scheme" content="light dark" />',
    '<script src="assets/scripts/theme.js"></script>',
    '<link rel="stylesheet" href="assets/css/theme.css" media="screen" />',
    '<style media="print">:root { color-scheme: light; }</style>',
  ];
  const outputs = compare(folder, page(), page({ body: "The new wording.", generator: "Updated", assets }));
  for (const [i, output] of outputs.entries()) {
    const [head, body] = output.split("</head>");
    assert.ok(head.includes('content="Updated"'));
    assert.ok(head.includes('src="diff_new_xhtml_no_chunks/assets/scripts/theme.js"'));
    assert.ok(head.includes('href="diff_new_xhtml_no_chunks/assets/css/theme.css"'));
    assert.ok(head.includes('color-scheme: light;'));
    assert.doesNotMatch(head, /<(del|ins|span class="diff_pre")\b/);
    assert.match(body, /<del[^>]*>old<\/del>/);
    assert.match(body, /<ins[^>]*>new<\/ins>/);
    if (i === 1) {
      assert.match(body, /<span class="diff_pre">del`<\/span><del[^>]*>old<\/del>/);
      assert.match(body, /<span class="diff_pre">ins`<\/span><ins[^>]*>new<\/ins>/);
    }
  }
});

test("legacy assets resolve against the book that supplied each tag", (t) => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "cll-legacy-diff-"));
  t.after(() => fs.rmSync(folder, { recursive: true }));
  const oldPage = page({ body: '<img src="media/old.gif" /> Old illustration.' });
  const newPage = page({
    assets: [
      '<link rel="stylesheet" href="final.css?build=2" />',
      '<link rel="preload" as="font" href="fonts/book.woff2" />',
      '<script src="assets/scripts/word-cards.js" data-words-src="words-data.js"></script>',
      '<script src="https://example.org/remote.js"></script>',
      '<style>@import "theme.css"; @font-face { src: url(\'fonts/book.woff2\'); }</style>',
      '<!-- <img src="comment.png"> -->',
    ],
    body: [
      '<a href="#glossary">Glossary</a>',
      '<img src="media/new.png#figure" srcset="data:image/png;base64,AAAA 1x, media/large.png 2x" />',
      '<img srcset="media/one.png, media/two.png" src="/site/root.png" />',
      '<video poster="media/poster.png"><source src="media/clip.mp4" /></video>',
      '<svg><image href="media/figure.svg" /><use href="#symbol" /></svg>',
      '<object data="media/diagram.svg"></object>',
      '<span style="background-image: url(&quot;media/paper.png&quot;)">New text.</span>',
    ].join(" "),
  }).replace('<html>', '<html manifest="cll.appcache">');

  const outputs = compare(folder, oldPage, newPage);
  for (const output of outputs) {
    for (const target of [
      'src="diff_old_xhtml_no_chunks/media/old.gif"',
      'manifest="diff_new_xhtml_no_chunks/cll.appcache"',
      'href="diff_new_xhtml_no_chunks/final.css?build=2"',
      'href="diff_new_xhtml_no_chunks/fonts/book.woff2"',
      'src="diff_new_xhtml_no_chunks/assets/scripts/word-cards.js" data-words-src="words-data.js"',
      'src="https://example.org/remote.js"',
      '@import "diff_new_xhtml_no_chunks/theme.css"',
      "url('diff_new_xhtml_no_chunks/fonts/book.woff2')",
      '<img src="comment.png">',
      'href="#glossary"',
      'src="diff_new_xhtml_no_chunks/media/new.png#figure"',
      'srcset="data:image/png;base64,AAAA 1x, diff_new_xhtml_no_chunks/media/large.png 2x"',
      'srcset="diff_new_xhtml_no_chunks/media/one.png, diff_new_xhtml_no_chunks/media/two.png"',
      'src="/site/root.png"',
      'poster="diff_new_xhtml_no_chunks/media/poster.png"',
      'src="diff_new_xhtml_no_chunks/media/clip.mp4"',
      'href="diff_new_xhtml_no_chunks/media/figure.svg"',
      'href="#symbol"',
      'data="diff_new_xhtml_no_chunks/media/diagram.svg"',
      'url(&quot;diff_new_xhtml_no_chunks/media/paper.png&quot;)',
    ]) assert.ok(output.includes(target), target);
  }
});
