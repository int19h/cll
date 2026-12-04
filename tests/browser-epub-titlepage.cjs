// Measure the title page in the packaged EPUB with reader settings applied.
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const {mkdir, readFile} = require('node:fs/promises');
const {join, resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const {chromium, webkit} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [, , publication, engine = 'webkit', output] = process.argv;
const browserType = {chromium, webkit}[engine];
if (!publication || !browserType) {
  console.error('Usage: node tests/browser-epub-titlepage.cjs EPUB-DIR [webkit|chromium [SCREENSHOT-DIR]]');
  process.exit(2);
}

async function dejavuFaces() {
  return Promise.all([['Book', '400'], ['Bold', '700']].map(async ([style, weight]) => {
    const [family, installedStyle, file] = execFileSync('fc-match', ['-f', '%{family}\n%{style}\n%{file}', `DejaVu Serif:style=${style}`],
      {encoding: 'utf8'}).split('\n');
    assert.equal(family, 'DejaVu Serif', 'Install DejaVu Serif for the phone title test');
    assert.equal(installedStyle, style);
    return {weight, bytes: (await readFile(file)).toString('base64')};
  }));
}

async function measure(page, setting, size, faces, gutter) {
  return page.evaluate(async ({setting, size, faces, gutter}) => {
    const root = document.documentElement;
    const body = document.body;
    if (setting === 'root') root.style.fontSize = `${size}px`;
    if (setting === 'body') body.style.fontSize = `${size}px`;
    const style = document.createElement('style');
    style.textContent = 'h1, h2, p { -webkit-hyphens: auto; hyphens: auto; overflow-wrap: anywhere; }';
    if (gutter === 'readium') {
      // Model the horizontal padding override in ReadiumCSS pagination.
      style.textContent += ':root { --RS__pageGutter: 0; } body { padding-inline: var(--RS__pageGutter) !important; }';
    }
    if (faces) {
      for (const {weight, bytes} of faces) {
        const face = new FontFace('Reader DejaVu Serif', `url(data:font/ttf;base64,${bytes})`, {weight});
        document.fonts.add(await face.load());
      }
      style.textContent += '.book > .titlepage, .book > .titlepage * { font-family: "Reader DejaVu Serif"; }';
    }
    document.head.append(style);
    await document.fonts.ready;

    const titlepage = document.querySelector('.book > .titlepage');
    const title = titlepage.querySelector('.title');
    const release = titlepage.querySelector('.releaseinfo');
    const bounds = titlepage.getBoundingClientRect();
    const titleBounds = title.getBoundingClientRect();
    const releaseBounds = release.getBoundingClientRect();
    const titleStyle = getComputedStyle(title);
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
        const inTitle = title.contains(node);
        let line = bounds;
        if (inTitle) line = titleBounds;
        else if (release.contains(node)) line = releaseBounds;
        words.push({
          text: part[0],
          inTitle,
          width: rects.reduce((sum, rect) => sum + rect.width, 0),
          hyphens,
          split: rects.some(rect => rect.top >= first.bottom || rect.bottom <= first.top),
          overflow: Math.max(0, ...rects.map(rect => Math.max(line.left - rect.left, rect.right - line.right))),
          screenOverflow: Math.max(0, ...rects.map(rect => Math.max(-rect.left, rect.right - innerWidth))),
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
      titleFont: titleStyle.fontFamily.split(',')[0].replace(/["']/g, '').trim(),
      titleWeight: titleStyle.fontWeight,
      boldFontLoaded: [...document.fonts].some(face => face.family.replace(/["']/g, '') ===
        (faces ? 'Reader DejaVu Serif' : 'Linux Libertine') &&
        ['700', 'bold'].includes(face.weight) && face.style === 'normal' && face.status === 'loaded'),
      titleWidth: titleBounds.width,
      bodyPadding: [getComputedStyle(body).paddingLeft, getComputedStyle(body).paddingRight],
      boxesInside: [titleBounds, releaseBounds].every(rect => rect.left >= bounds.left && rect.right <= bounds.right),
      readerHyphens,
      titleSizes,
      probeSizes,
      words,
    };
  }, {setting, size, faces, gutter});
}

async function run() {
  if (output) await mkdir(output, {recursive: true});
  const widerFaces = await dejavuFaces();
  const browser = await browserType.launch();
  try {
    const page = await browser.newPage({javaScriptEnabled: false});
    const url = pathToFileURL(resolve(publication, 'index.html')).href;
    for (const gutter of ['readium', 'book']) {
      const widths = gutter === 'readium' ? [360, 320, 390] : [320, 360, 390, 2000, 3700];
      for (const width of widths) {
        await page.setViewportSize({width, height: 1400});
        const phone = width <= 390;
        const settings = [['default', 16], ['root', 24], ['body', 24]];
        const fonts = [['libertine', null]];
        if (phone) {
          settings.push(['root', 32], ['body', 32]);
          fonts.push(['dejavu', widerFaces]);
        }
        for (const [name, faces] of fonts) {
          let titleScale;
          for (const [setting, size] of settings) {
            await page.goto(url);
            const result = await measure(page, setting, size, faces, gutter);
            const label = `${engine}, ${gutter} gutter, ${name}, ${width}px, ${setting} ${size}px`;
            assert.equal(result.width, width, label);
            assert(result.stylesheetLoaded, `${label}: EPUB stylesheet did not load`);
            assert.equal(result.readerHyphens, 'auto', `${label}: reader hyphenation was not applied`);
            assert.equal(result.rootSize, setting === 'root' ? size : 16, `${label}: root size`);
            assert.equal(result.bodySize, size, `${label}: body size`);
            const padding = gutter === 'readium' ? '0px' : `${size}px`;
            assert.deepEqual(result.bodyPadding, [padding, padding], `${label}: horizontal padding`);
            assert.equal(result.titleFont, faces ? 'Reader DejaVu Serif' : 'Linux Libertine', `${label}: title font`);
            assert.equal(result.titleWeight, '700', `${label}: title weight`);
            assert(result.boldFontLoaded, `${label}: the title bold face did not load`);

            const longest = result.words.find(word => word.inTitle && word.text === 'Contemporary');
            assert(longest, `${label}: title text missing`);
            let limit = '';
            for (const word of result.words) {
              assert.equal(word.hyphens, 'none', `${label}: hyphenation enabled for ${word.text}`);
              assert(!word.split, `${label}: ${word.text} split across lines`);
              const extreme = width === 320 && size === 32 && faces && word === longest;
              if (extreme && word.overflow > 1 && word.overflow <= 60) {
                limit = `, limit: ${word.text} exceeds the line by ${word.overflow.toFixed(2)}px`;
                continue;
              }
              assert(word.screenOverflow <= 1,
                `${label}: ${word.text} crosses the screen edge by ${word.screenOverflow.toFixed(2)}px`);
              assert(word.overflow <= 1, `${label}: ${word.text} exceeds the line by ${word.overflow.toFixed(2)}px`);
            }
            assert(result.boxesInside, `${label}: title or release box extends into the gutter`);
            const [titleSize, ...credits] = result.titleSizes;
            titleScale ??= titleSize / size;
            const author = phone ? 1.075 : 1.2;
            const release = phone ? 0.825 : 0.875;
            const expected = [titleScale, author, 1.1, 1, release, release, release, 1.15, 1.5, 1.35, 0.75, 0.667];
            const sizes = [...result.titleSizes, ...result.probeSizes];
            sizes.forEach((computed, index) => {
              assert(Math.abs(computed - size * expected[index]) < 0.05,
                `${label}: text size ${index} was ${computed}px, expected ${size * expected[index]}px`);
            });
            assert(titleSize > Math.max(...credits), `${label}: the title must be the largest text`);
            if (output && phone && setting !== 'body') {
              const box = await page.locator('.book > .titlepage').boundingBox();
              await page.screenshot({
                path: join(output, `title-${gutter}-${name}-${width}-${size}.png`),
                clip: {x: 0, y: Math.floor(box.y), width, height: Math.ceil(box.height) + 1},
              });
            }
            console.log(`${label}: title ${titleSize.toFixed(2)}px, Contemporary ${longest.width.toFixed(2)}/${result.titleWidth.toFixed(2)}px${limit}`);
          }
        }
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
