const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const {webkit} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

async function main() {
  const [publication, heightArg = '800'] = process.argv.slice(2);
  const width = 400;
  const height = Number(heightArg);
  assert(publication && Number.isSafeInteger(height) && height > 0,
    'Usage: node tests/browser-epub-glossary.cjs EPUB-DIR [PAGE-HEIGHT]');
  const browser = await webkit.launch();
  try {
    const page = await browser.newPage({viewport: {width, height}});
    await page.goto(pathToFileURL(resolve(publication, 'go01.html')).href);
    const result = await page.evaluate(async ({width, height}) => {
      const root = document.documentElement;
      // Model a paginated reader: each column on the root is one page.
      Object.assign(root.style, {
        width: `${width}px`, height: `${height}px`, columnWidth: `${width}px`,
        columnGap: '0px', columnFill: 'auto',
      });
      await document.fonts.ready;

      const glossary = document.querySelector('body.epub section.glossary');
      const definitions = glossary.querySelectorAll('li.glossdef');
      const last = definitions[definitions.length - 1];
      const term = last.previousElementSibling;
      const range = document.createRange();
      range.selectNodeContents(last);
      const fragments = Array.from(range.getClientRects()).filter(rect => rect.width && rect.height);
      const origin = root.getBoundingClientRect().left;
      const pageOf = rect => 1 + Math.floor((rect.left - origin) / width);
      return {
        stylesheetLoaded: Array.from(document.styleSheets).some(sheet => sheet.href?.endsWith('/final.css')),
        entries: definitions.length,
        lastEntry: term.textContent.trim(),
        // WebKit can report a late text fragment even when its enclosing
        // boxes stretch back to the first page and overlap earlier entries.
        termPage: pageOf(term.getBoundingClientRect()),
        definitionStartPage: pageOf(last.getBoundingClientRect()),
        definitionEndPage: Math.max(0, ...fragments.map(pageOf)),
        pages: Math.ceil(root.scrollWidth / width),
      };
    }, {width, height});

    const summary = `${result.entries} entries across ${result.pages} pages at ${width}×${height}. ` +
      `Last term (${result.lastEntry}) is on page ${result.termPage}, and its definition spans ` +
      `pages ${result.definitionStartPage}–${result.definitionEndPage}.`;
    assert(result.stylesheetLoaded, 'Expected the packaged EPUB stylesheet to load');
    assert(result.pages > 1, `Expected the packaged glossary to span multiple pages. ${summary}`);
    assert(result.termPage === result.pages && result.definitionStartPage === result.pages &&
      result.definitionEndPage === result.pages, summary);
    console.log(summary);
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
