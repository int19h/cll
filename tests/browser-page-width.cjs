const assert = require('node:assert/strict');
const {readdirSync, statSync} = require('node:fs');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

const {chromium} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

async function main() {
  const [widthArg, ...paths] = process.argv.slice(2);
  const width = Number(widthArg);
  assert(Number.isInteger(width) && width > 0 && paths.length,
    'Usage: node tests/browser-page-width.cjs WIDTH HTML-DIRECTORY|HTML-FILE [...]');

  const files = paths.flatMap(path => {
    if (statSync(path).isFile()) return [resolve(path)];
    const pages = readdirSync(path, {withFileTypes: true})
      .filter(entry => entry.isFile() && entry.name.endsWith('.html'));
    assert(pages.length, `No HTML pages in ${path}`);
    return pages.map(entry => resolve(path, entry.name));
  });
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({
      viewport: {width, height: 800}, hasTouch: true, isMobile: true, serviceWorkers: 'block',
    });
    const failures = [];
    // Use a few reusable tabs so the section edition can be checked in full.
    const pending = files.values();
    await Promise.all(Array.from({length: 4}, async () => {
      const page = await context.newPage();
      for (const file of pending) {
        await page.goto(pathToFileURL(file).href);
        const dimensions = await page.evaluate(async () => {
          await document.fonts.ready;
          return {
            viewport: document.documentElement.clientWidth,
            document: document.scrollingElement.scrollWidth,
            css: [...document.styleSheets].some(sheet => sheet.href?.endsWith('/final.css')),
          };
        });
        if (!dimensions.css || dimensions.viewport !== width || dimensions.document > width) {
          failures.push(`${file}: ${JSON.stringify(dimensions)}`);
        }
      }
    }));
    console.log(`Checked ${files.length} HTML pages at ${width}px, ${failures.length} failed`);
    assert.equal(failures.length, 0, `Pages wider than ${width}px, or missing the expected viewport or stylesheet:\n${failures.sort().join('\n')}`);
  } finally {
    await browser.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
