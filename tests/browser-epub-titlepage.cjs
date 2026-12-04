// Measure the title page in the packaged EPUB with reader settings applied.
const assert = require('node:assert/strict');
const {mkdir} = require('node:fs/promises');
const {join, resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const {chromium, webkit} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [, , publication, engine = 'webkit', output] = process.argv;
const browserType = {chromium, webkit}[engine];
if (!publication || !browserType) {
  console.error('Usage: node tests/browser-epub-titlepage.cjs EPUB-DIR [webkit|chromium [SCREENSHOT-DIR]]');
  process.exit(2);
}

async function measure(page, setting, size) {
  return page.evaluate(async ({setting, size}) => {
    const root = document.documentElement;
    const body = document.body;
    if (setting === 'root') root.style.fontSize = `${size}px`;
    if (setting === 'body') body.style.fontSize = `${size}px`;
    const style = document.createElement('style');
    style.textContent = 'h1, h2, p { -webkit-hyphens: auto; hyphens: auto; overflow-wrap: anywhere; }';
    document.head.append(style);
    await document.fonts.ready;

    const titlepage = document.querySelector('.book > .titlepage');
    const bounds = titlepage.getBoundingClientRect();
    const nodes = document.createTreeWalker(titlepage, NodeFilter.SHOW_TEXT);
    const words = [];
    while (nodes.nextNode()) {
      const node = nodes.currentNode;
      for (const part of node.textContent.matchAll(/\S+/gu)) {
        const range = document.createRange();
        range.setStart(node, part.index);
        range.setEnd(node, part.index + part[0].length);
        const rects = [...range.getClientRects()];
        if (!rects.length) continue;
        const first = rects[0];
        const {hyphens} = getComputedStyle(node.parentElement);
        words.push({
          text: part[0],
          hyphens,
          split: rects.some(rect => rect.top >= first.bottom || rect.bottom <= first.top),
          overflow: Math.max(0, ...rects.map(rect => Math.max(bounds.left - rect.left, rect.right - bounds.right))),
        });
      }
    }

    const font = node => parseFloat(getComputedStyle(node).fontSize);
    const titleSizes = ['.title', 'h2.author', 'h2.reviser-credit', '.publication-notice', '.releaseinfo',
      '.release-version', '.release-date'].map(selector => font(titlepage.querySelector(selector)));
    let subtitle = titlepage.querySelector('.subtitle');
    if (!subtitle) {
      subtitle = document.createElement('h2');
      subtitle.className = 'subtitle';
      titlepage.append(subtitle);
    }
    titleSizes.push(font(subtitle));
    if (!subtitle.textContent) subtitle.remove();

    const probes = document.createElement('div');
    probes.innerHTML = '<h1>Heading</h1><h2>Subheading</h2><p><span class="comment">Comment</span> <span class="varname">Name</span></p>';
    body.append(probes);
    const probeSizes = [...probes.querySelectorAll('h1, h2, span')].map(font);
    const readerHyphens = getComputedStyle(probes.firstElementChild).hyphens;
    probes.remove();
    return {
      width: innerWidth,
      rootSize: font(root),
      bodySize: font(body),
      stylesheetLoaded: [...document.styleSheets].some(sheet => sheet.href?.endsWith('/final.css')),
      readerHyphens,
      titleSizes,
      probeSizes,
      words,
    };
  }, {setting, size});
}

async function run() {
  if (output) await mkdir(output, {recursive: true});
  const browser = await browserType.launch();
  try {
    const page = await browser.newPage({javaScriptEnabled: false});
    const url = pathToFileURL(resolve(publication, 'index.html')).href;
    for (const width of [320, 390, 2000, 3700]) {
      await page.setViewportSize({width, height: 920});
      for (const [setting, size] of [['default', 16], ['root', 24], ['body', 24]]) {
        await page.goto(url);
        const result = await measure(page, setting, size);
        const label = `${engine}, ${width}px, ${setting} ${size}px`;
        assert.equal(result.width, width, label);
        assert(result.stylesheetLoaded, `${label}: EPUB stylesheet did not load`);
        assert.equal(result.readerHyphens, 'auto', `${label}: reader hyphenation was not applied`);
        assert.equal(result.rootSize, setting === 'root' ? size : 16, `${label}: root size`);
        assert.equal(result.bodySize, size, `${label}: body size`);
        const expected = [width <= 512 ? 1.65 : 2.5, 1.2, 1.1, 1, 0.875, 0.875, 0.875, 1.15, 1.5, 1.35, 0.75, 0.667];
        const sizes = [...result.titleSizes, ...result.probeSizes];
        sizes.forEach((computed, index) => {
          assert(Math.abs(computed - size * expected[index]) < 0.05,
            `${label}: text size ${index} was ${computed}px, expected ${size * expected[index]}px`);
        });
        assert(result.words.some(word => word.text === 'Contemporary'), `${label}: title text missing`);
        for (const word of result.words) {
          assert.equal(word.hyphens, 'none', `${label}: hyphenation enabled for ${word.text}`);
          assert(!word.split, `${label}: ${word.text} split across lines`);
          assert(word.overflow <= 1, `${label}: ${word.text} overflows by ${word.overflow.toFixed(2)}px`);
        }
        if (output && width <= 390 && setting !== 'body') {
          await page.locator('.book > .titlepage').screenshot({path: join(output, `title-${width}-${size}.png`)});
        }
        console.log(`${label}: title ${result.titleSizes[0]}px, ${result.words.length} words fit without splitting`);
      }
    }
  } finally {
    await browser.close();
  }
}

run().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
