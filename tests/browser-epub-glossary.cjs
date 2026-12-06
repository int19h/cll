const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

async function main() {
  const [publication, heightArg = '800', engine = 'webkit'] = process.argv.slice(2);
  const width = 400;
  const height = Number(heightArg);
  assert(publication && Number.isSafeInteger(height) && height > 0 && ['webkit', 'chromium'].includes(engine),
    'Usage: node tests/browser-epub-glossary.cjs EPUB-DIR [PAGE-HEIGHT [webkit|chromium]]');
  const browser = await playwright[engine].launch();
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
      const definitions = [...glossary.querySelectorAll('li.glossdef')];
      const last = definitions[definitions.length - 1];
      const term = last.previousElementSibling;
      const range = document.createRange();
      range.selectNodeContents(last);
      const fragments = Array.from(range.getClientRects()).filter(rect => rect.width && rect.height);
      const origin = root.getBoundingClientRect().left;
      const pageOf = rect => 1 + Math.floor((rect.left - origin + 1) / width);
      const stranded = [];
      for (const definition of definitions) {
        const headword = definition.previousElementSibling;
        const termRects = [...headword.getClientRects()].filter(rect => rect.width && rect.height);
        const range = document.createRange();
        range.selectNodeContents(definition.querySelector('p'));
        const first = [...range.getClientRects()].find(rect => rect.width && rect.height);
        if (!termRects.length || !first) throw new Error(`Missing glossary text for ${headword.id}`);
        if (pageOf(termRects.at(-1)) !== pageOf(first)) stranded.push(headword.id);
      }
      return {
        stylesheetLoaded: Array.from(document.styleSheets).some(sheet => sheet.href?.endsWith('/final.css')),
        entries: definitions.length,
        stranded,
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
    console.log(`${engine}: ${result.stranded.length} stranded headwords. ${result.stranded.slice(0, 8).join(', ')}`);
    if (engine === 'chromium') assert.equal(result.stranded.length, 0, 'Keep each headword with its definition');
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
