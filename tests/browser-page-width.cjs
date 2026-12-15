// The phone-width checker of the Pages deploy (scripts/check-site-width.sh).
// A copy of tests/browser-page-width.cjs on main at 03220b23, kept on the
// pages branch so that a later change on main cannot stop the deploy of
// old releases, whose comparison pages it also checks (issue #486). Update
// it here on purpose, in a pages pull request.
const assert = require('node:assert/strict');
const {readdirSync, statSync} = require('node:fs');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

async function main() {
  const [widthArg = '', ...paths] = process.argv.slice(2);
  const widths = widthArg.split(',').map(Number);
  const engine = process.env.CLL_WIDTH_BROWSER || 'chromium';
  assert(['chromium', 'webkit'].includes(engine), 'CLL_WIDTH_BROWSER must be chromium or webkit');
  assert(widths.every(width => Number.isInteger(width) && width > 0) && paths.length,
    'Usage: node tests/browser-page-width.cjs WIDTH[,WIDTH...] HTML-DIRECTORY|HTML-FILE [...]');

  const files = paths.flatMap(path => {
    if (statSync(path).isFile()) return [resolve(path)];
    const pages = readdirSync(path, {withFileTypes: true})
      .filter(entry => entry.isFile() && entry.name.endsWith('.html'));
    assert(pages.length, `No HTML pages in ${path}`);
    return pages.map(entry => resolve(path, entry.name));
  });
  const browser = await playwright[engine].launch();
  try {
    const viewport = width => ({width, height: 800});
    const context = await browser.newContext({
      viewport: viewport(widths[0]), hasTouch: true, isMobile: true, javaScriptEnabled: false,
    });
    const failures = new Map(widths.map(width => [width, []]));
    // Use a few reusable tabs so the section edition can be checked in full.
    const pending = files.values();
    await Promise.all(Array.from({length: 4}, async () => {
      const page = await context.newPage();
      for (const file of pending) {
        await page.setViewportSize(viewport(widths[0]));
        await page.goto(pathToFileURL(file).href);
        for (const [index, width] of widths.entries()) {
          if (index > 0) await page.setViewportSize(viewport(width));
          const dimensions = await page.evaluate(async () => {
            await document.fonts.ready;
            return {
              viewport: document.documentElement.clientWidth,
              document: document.scrollingElement.scrollWidth,
              css: [...document.styleSheets].some(sheet => sheet.href?.endsWith('/final.css')),
            };
          });
          if (!dimensions.css || dimensions.viewport !== width || dimensions.document > width) {
            failures.get(width).push(`${file}: ${JSON.stringify(dimensions)}`);
          }
        }
      }
    }));
    const messages = [];
    for (const [width, pages] of failures) {
      console.log(`${engine}: checked ${files.length} HTML pages at ${width}px, ${pages.length} failed`);
      if (pages.length) messages.push(`${width}px:\n${pages.sort().join('\n')}`);
    }
    assert(!messages.length, `Pages wider than the requested viewport, or missing the expected viewport or stylesheet:\n${messages.join('\n')}`);
  } finally {
    await browser.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
