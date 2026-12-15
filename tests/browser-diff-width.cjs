// Comparison pages fit the window with a release's own CSS (issue #486).
// The pages come from tests/diff-width-fixtures.py. For each page, at 320
// and 1366 px, with and without script:
// 1. the document is no wider than the window;
// 2. without the page's own rules for wide content (the diff-layout-style
//    element and the simplelist-scroll boxes), every case-* block runs
//    past the window at 320 px, so each case tests a real overflow.
// Usage: node tests/browser-diff-width.cjs ENGINE PAGE...
const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [engine, ...pages] = process.argv.slice(2);
assert(['chromium', 'webkit'].includes(engine) && pages.length,
  'Usage: node tests/browser-diff-width.cjs chromium|webkit PAGE...');

// The right edge of the content of each case-* block outside any scroll box,
// and the document and window widths.
function measure() {
  const scrolls = (el, root) => {
    for (let e = el; e && e !== root; e = e.parentElement) {
      if (getComputedStyle(e).overflowX !== 'visible') return true;
    }
    return false;
  };
  const cases = {};
  const range = document.createRange();
  for (const root of document.querySelectorAll('[id^="case-"]')) {
    let right = 0;
    for (const el of root.querySelectorAll('*')) {
      if (!scrolls(el.parentElement, root)) right = Math.max(right, el.getBoundingClientRect().right);
    }
    const texts = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let t = texts.nextNode(); t; t = texts.nextNode()) {
      if (!t.data.trim() || scrolls(t.parentElement, root)) continue;
      range.selectNodeContents(t);
      for (const box of range.getClientRects()) right = Math.max(right, box.right);
    }
    cases[root.id] = Math.round(right + window.scrollX);
  }
  return {window: document.documentElement.clientWidth,
    document: document.scrollingElement.scrollWidth, cases};
}

function withoutFix() {
  document.getElementById('diff-layout-style')?.remove();
  for (const box of [...document.querySelectorAll('.simplelist-scroll')]) box.replaceWith(...box.childNodes);
}

async function main() {
  const browser = await playwright[engine].launch();
  const failures = [];
  let checks = 0;
  try {
    for (const file of pages) {
      for (const script of [true, false]) {
        for (const width of [320, 1366]) {
          const context = await browser.newContext({viewport: {width, height: 800}, javaScriptEnabled: script});
          const page = await context.newPage();
          await page.route(/^https?:/, route => route.abort());
          await page.goto(pathToFileURL(resolve(file)).href);
          await page.evaluate(() => document.fonts.ready);
          const label = `${file} at ${width}px, script ${script ? 'on' : 'off'}`;
          const fixed = await page.evaluate(measure);
          assert.equal(fixed.window, width, `${label}: window width`);
          assert(Object.keys(fixed.cases).length >= 7, `${label}: missing cases`);
          checks++;
          if (fixed.document > fixed.window) {
            const wide = Object.entries(fixed.cases).filter(([, right]) => right > fixed.window);
            failures.push(`${label}: document ${fixed.document}px; ${wide.map(([id, r]) => `${id} ${r}px`).join(', ') || 'no case'}`);
          }
          if (width === 320) {
            await page.evaluate(withoutFix);
            const plain = await page.evaluate(measure);
            const narrow = Object.entries(plain.cases).filter(([, right]) => right <= plain.window);
            if (narrow.length) {
              failures.push(`${label}: without the fix these cases fit, so they test nothing: ${narrow.map(([id, r]) => `${id} ${r}px`).join(', ')}`);
            }
          }
          await context.close();
        }
      }
    }
  } finally {
    await browser.close();
  }
  console.log(`${engine}: ${checks} page checks, ${failures.length} failed`);
  assert(!failures.length, failures.join('\n'));
}

main().catch(error => { console.error(error); process.exitCode = 1; });
