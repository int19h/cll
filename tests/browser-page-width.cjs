const assert = require('node:assert/strict');
const {readdirSync, statSync} = require('node:fs');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

// The browser's default text size. WIDTH@SIZE checks a page at WIDTH px with
// a default text size of SIZE px, as on a phone with a larger text size
// (issue #479). Chromium sets that size through the DevTools protocol.
// Playwright cannot set it in WebKit, so WebKit skips those passes.
const DEFAULT_FONT_SIZE = 16;
const USAGE = 'Usage: node tests/browser-page-width.cjs WIDTH[@SIZE][,WIDTH[@SIZE]...] HTML-DIRECTORY|HTML-FILE [...]';

async function main() {
  const [widthArg = '', ...paths] = process.argv.slice(2);
  const engine = process.env.CLL_WIDTH_BROWSER || 'chromium';
  assert(['chromium', 'webkit'].includes(engine), 'CLL_WIDTH_BROWSER must be chromium or webkit');
  const requested = widthArg.split(',').map(item => {
    const match = /^([1-9][0-9]*)(?:@([1-9][0-9]*))?$/.exec(item);
    assert(match, USAGE);
    const width = Number(match[1]);
    const fontSize = match[2] ? Number(match[2]) : DEFAULT_FONT_SIZE;
    const label = fontSize === DEFAULT_FONT_SIZE ? `${width}px`
      : `${width}px with ${fontSize}px text (${Math.round(fontSize / DEFAULT_FONT_SIZE * 100)}%)`;
    return {width, fontSize, label};
  });
  assert(paths.length, USAGE);
  const skipped = engine === 'chromium' ? [] : requested.filter(pass => pass.fontSize !== DEFAULT_FONT_SIZE);
  const passes = requested.filter(pass => !skipped.includes(pass));
  assert(passes.length, `${engine} cannot run any of the requested passes`);
  // Passes at one text size share a page load.
  const sizes = [...new Set(passes.map(pass => pass.fontSize))];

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
      viewport: viewport(passes[0].width), hasTouch: true, isMobile: true, javaScriptEnabled: false,
    });
    const failures = new Map(passes.map(pass => [pass.label, []]));
    // Use a few reusable tabs so the section edition can be checked in full.
    const pending = files.values();
    await Promise.all(Array.from({length: 4}, async () => {
      const page = await context.newPage();
      const cdp = sizes.some(size => size !== DEFAULT_FONT_SIZE) ? await context.newCDPSession(page) : null;
      for (const file of pending) {
        for (const size of sizes) {
          const group = passes.filter(pass => pass.fontSize === size);
          if (cdp) await cdp.send('Page.setFontSizes', {fontSizes: {standard: size}});
          await page.setViewportSize(viewport(group[0].width));
          await page.goto(pathToFileURL(file).href);
          for (const [index, pass] of group.entries()) {
            if (index > 0) await page.setViewportSize(viewport(pass.width));
            const dimensions = await page.evaluate(async () => {
              await document.fonts.ready;
              // The default text size, whatever the page sets on its root.
              const sample = document.createElement('span');
              sample.style.fontSize = 'medium';
              document.body.append(sample);
              const font = getComputedStyle(sample).fontSize;
              sample.remove();
              return {
                viewport: document.documentElement.clientWidth,
                document: document.scrollingElement.scrollWidth,
                css: [...document.styleSheets].some(sheet => sheet.href?.endsWith('/final.css')),
                font,
              };
            });
            if (!dimensions.css || dimensions.viewport !== pass.width || dimensions.document > pass.width
                || dimensions.font !== `${pass.fontSize}px`) {
              failures.get(pass.label).push(`${file}: ${JSON.stringify(dimensions)}`);
            }
          }
        }
      }
    }));
    const messages = [];
    for (const [label, pages] of failures) {
      console.log(`${engine}: checked ${files.length} HTML pages at ${label}, ${pages.length} failed`);
      if (pages.length) messages.push(`${label}:\n${pages.sort().join('\n')}`);
    }
    for (const pass of skipped) {
      console.log(`${engine}: skipped ${pass.label}, which needs Chromium`);
    }
    assert(!messages.length, `Pages wider than the requested viewport, or missing the expected viewport, text size or stylesheet:\n${messages.join('\n')}`);
  } finally {
    await browser.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
