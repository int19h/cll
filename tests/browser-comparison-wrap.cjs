const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

async function main() {
  const [file, engine = 'chromium'] = process.argv.slice(2);
  assert(file && ['chromium', 'webkit'].includes(engine),
    'Usage: node tests/browser-comparison-wrap.cjs HTML-FILE [chromium|webkit]');
  const browser = await playwright[engine].launch();
  try {
    const page = await browser.newPage({
      viewport: {width: 1280, height: 800}, javaScriptEnabled: false,
    });
    await page.goto(pathToFileURL(resolve(file)).href);
    const result = await page.evaluate(() => {
      const fixture = document.createElement('div');
      // This comparison cell competes for column width with wrappable prose.
      // The edited word should have the same min-content width as the control.
      const table = word => `
        <table style="width: 360px; font: 16px/20px monospace">
          <tr><td class="measured">${word}</td>
          <td>Another column with several words that can wrap normally.</td></tr>
        </table>`;
      const word = 'Turkish,Korean,Hungarian';
      const edit = '<span class="added">comparison edit</span>';
      fixture.innerHTML = [
        table(word),
        table(`<span class="added">${word}</span>`),
        table(`<span class="deleted">${word}</span>`),
        `<p class="wrap-probe">${edit}</p>`,
        `<div class="table wrap-probe">${edit}</div>`,
        `<div class="informaltable wrap-probe">${edit}</div>`,
        `<div class="example wrap-probe">${edit}</div>`,
        `<div class="simplelist-scroll wrap-probe">${edit}</div>`,
        `<div class="literallayout"><p class="wrap-probe">${edit}</p></div>`,
        `<pre class="wrap-probe">${edit}</pre>`,
        // Give the card probe a known inherited value with or without word-cards.css.
        `<div class="word-card wrap-probe" style="overflow-wrap: normal">${edit}</div>`,
      ].join('');
      document.body.append(fixture);

      const lineCounts = Array.from(fixture.querySelectorAll('.measured'), cell => {
        const range = document.createRange();
        range.selectNodeContents(cell.firstElementChild || cell);
        return new Set(Array.from(range.getClientRects(), rect => rect.top)).size;
      });
      return {
        viewport: document.documentElement.clientWidth,
        css: [...document.styleSheets].some(sheet => sheet.href?.endsWith('/final.css')),
        lineCounts,
        wrap: Array.from(fixture.querySelectorAll('.wrap-probe span'),
          span => getComputedStyle(span).overflowWrap),
      };
    });
    assert(result.css && result.viewport === 1280, 'The published CSS and desktop viewport must be in use');
    console.log(`${engine}: control, added, deleted table cell lines: ${result.lineCounts.join(', ')}`);
    assert.deepEqual(result.lineCounts, [1, 1, 1], 'Edits must preserve the fitting table cell’s line count');
    assert.deepEqual(result.wrap, ['anywhere', ...Array(7).fill('normal')],
      'Emergency wrapping belongs outside local scroll boxes');
  } finally {
    await browser.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
