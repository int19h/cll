const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { test } = require("node:test");
const { addEditBreaks } = require("../scripts/legacy-diff-breaks");

test("opposite edits can wrap in either order and in any element", () => {
  const old = '<del class="diffmod">old</del>';
  const next = '<ins class="diffmod">new</ins>';
  const mark = '<span class="diff_pre">ins`</span>';
  assert.equal(addEditBreaks(`<h1>${old}${next}</h1><p>${next}${old}</p>`),
    `<h1>${old}<wbr />${next}</h1><p>${next}<wbr />${old}</p>`);
  assert.equal(addEditBreaks(`<td>${old}${mark}<ins> new</ins></td>`),
    `<td>${old}<wbr /> ${mark}<ins>new</ins></td>`);
  assert.equal(addEditBreaks(`<h2><span>${old}</span><!-- comment -->${mark}${next}</h2>`),
    `<h2><span>${old}</span><!-- comment --><wbr />${mark}${next}</h2>`);
  const unchanged = `<p>${old} ${next}${next} ${old}<ins-extra>text</ins-extra></p><p>${mark}<ins> \n</ins></p>` +
    `<!-- ${old}${next} --><script>"${old}${next}"</script>`;
  assert.equal(addEditBreaks(unchanged), unchanged);
});

test("the legacy differ keeps one shared image and both versions of a changed image", t => {
  const root = path.resolve(__dirname, "..");
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), "cll-legacy-image-"));
  t.after(() => fs.rmSync(folder, { recursive: true }));
  for (const side of ["old", "new"]) {
    const book = path.join(folder, `diff_${side}_xhtml_no_chunks`);
    fs.mkdirSync(path.join(book, "assets"), { recursive: true });
    fs.writeFileSync(path.join(book, "index.html"),
      `<html><head></head><body><p>Same illustration:</p><img src="assets/shared.png" />` +
      `<p>Changed illustration:</p><img src="assets/changed.png" /></body></html>`);
    fs.writeFileSync(path.join(book, "assets/shared.png"), "same image bytes");
    fs.writeFileSync(path.join(book, "assets/changed.png"), side);
  }
  execFileSync(process.execPath, [path.join(root, "scripts/diff.js"), path.relative(root, folder)]);
  for (const file of ["difference.html", "difference_prefixed.html"]) {
    const html = fs.readFileSync(path.join(folder, file), "utf8");
    assert.equal((html.match(/assets\/shared\.png/g) ?? []).length, 1, file);
    assert.match(html, /src="diff_new_xhtml_no_chunks\/assets\/shared\.png"/);
    assert.match(html, /src="diff_old_xhtml_no_chunks\/assets\/changed\.png"/);
    assert.match(html, /src="diff_new_xhtml_no_chunks\/assets\/changed\.png"/);
  }
});
