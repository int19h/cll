const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { test } = require('node:test');
const { chromium } = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const root = path.resolve(__dirname, '..');

test('legacy titles wrap within their heading at phone and desktop widths', async t => {
  const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'cll-legacy-wrap-'));
  t.after(() => fs.rmSync(folder, { recursive: true }));
  for (const [side, word] of [['old', 'Incomplete'], ['new', 'Contemporary']]) {
    const book = path.join(folder, `diff_${side}_xhtml_no_chunks`);
    fs.mkdirSync(book);
    fs.copyFileSync(path.join(root, 'assets/css/master.css'), path.join(book, 'final.css'));
    fs.cpSync(path.join(root, 'assets/fonts/linux-libertine'),
      path.join(book, 'assets/fonts/linux-libertine'), { recursive: true });
    fs.writeFileSync(path.join(book, 'index.html'), `<!doctype html>
<html><head><title>Book</title><link rel="stylesheet" href="final.css"></head>
<body><div class="book"><div class="titlepage">
<h1 class="title">The ${word} Lojban Language</h1></div></div></body></html>\n`);
  }
  execFileSync(process.execPath, [path.join(root, 'scripts/diff.js'), path.relative(root, folder)]);
  const browser = await chromium.launch({ executablePath: process.env.CLL_CHROMIUM });
  t.after(() => browser.close());

  for (const width of [390, 1140]) {
    const page = await browser.newPage({ viewport: { width, height: 900 } });
    for (const file of ['difference.html', 'difference_prefixed.html']) {
      await page.goto(pathToFileURL(path.join(folder, file)).href);
      const result = await page.locator('h1.title').evaluate(async title => {
        await document.fonts.ready;
        const box = title.getBoundingClientRect();
        const range = document.createRange();
        range.selectNodeContents(title);
        const text = range.getBoundingClientRect();
        const markers = [...title.querySelectorAll('.diff_pre')];
        const joined = markers.every(marker => {
          const edit = marker.nextElementSibling;
          const first = document.createRange();
          first.setStart(edit.firstChild, 0);
          first.setEnd(edit.firstChild, 1);
          const bounds = first.getBoundingClientRect();
          const label = marker.getBoundingClientRect();
          return label.top < bounds.bottom && bounds.top < label.bottom && label.right <= bounds.left + 1;
        });
        return {
          fontSize: parseFloat(getComputedStyle(title).fontSize),
          fits: title.scrollWidth <= title.clientWidth + 1 &&
            text.left >= box.left - 1 && text.right <= box.right + 1,
          joined,
          markers: markers.length,
          breaks: title.querySelectorAll('wbr').length,
          bounds: [title.clientWidth, title.scrollWidth, text.left, text.right],
          markup: title.innerHTML,
        };
      });
      assert.ok(Math.abs(result.fontSize - (width === 390 ? 32 : 52) * 4 / 3) < 0.1, 'book stylesheet loaded');
      assert.ok(result.fits, `${file} at ${width}px: ${JSON.stringify(result)}`);
      assert.equal(result.markers, file === 'difference_prefixed.html' ? 2 : 0, `${file} at ${width}px`);
      assert.ok(result.joined, `${file} labels at ${width}px`);
      assert.equal(result.breaks, 1, `${file} at ${width}px`);
    }
    await page.close();
  }
});
