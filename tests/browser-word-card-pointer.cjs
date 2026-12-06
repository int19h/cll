const assert = require('node:assert/strict');
const {mkdirSync} = require('node:fs');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

async function open(page, x, side, mode = '') {
  const word = page.locator('#pointer-word');
  await page.evaluate(({x, side, mode}) => {
    const host = document.createElement(mode === 'column' ? 'p' : 'span');
    if (mode === 'column') {
      host.style.textAlign = x;
      host.style.textIndent = '0';
      document.querySelector('section.section').prepend(host);
    } else {
      host.style.position = 'fixed';
      host.style[x] = '8px';
      host.style[side === 'top' ? 'top' : 'bottom'] = '35px';
      document.body.append(host);
    }
    if (mode === 'wrap') {
      host.style[x] = '35px';
    }
    if (mode === 'outside-card') {
      host.style.left = '0';
      host.style.width = '10px';
    }
    const link = document.createElement('a');
    link.id = 'pointer-word';
    link.className = 'glossterm';
    link.href = '#valsi-bridi';
    link.textContent = mode === 'outside-card' ? 'a' : 'bridi';
    host.append(link);
    if (mode === 'wrap') {
      host.style.width = `${Math.ceil(link.getBoundingClientRect().width)}px`;
      link.append(' i');
    }
  }, {x, side, mode});
  const original = await word.evaluate(link => getComputedStyle(link).backgroundColor);
  if (mode === 'touch') {
    await word.tap();
  } else {
    await page.keyboard.press('Shift');
    await word.evaluate((link, mode) => {
      link.focus({preventScroll: true});
      // Move the trigger after the focus request but before the next paint.
      if (mode === 'offscreen') link.parentElement.style.top = '-60px';
    }, mode);
  }
  const card = page.getByRole('dialog', {name: 'bridi: glossary entry'});
  await card.waitFor();
  assert(await word.evaluate((link, original) => link.classList.contains('word-card-active') &&
    getComputedStyle(link).backgroundColor !== original, original), 'Opening must highlight the word');
  return {word, card, original};
}

async function checkPointer({word, card}, side, mode, palette) {
  const box = await card.boundingBox();
  const result = await word.evaluate(link => {
    const pseudo = getComputedStyle(link, '::after');
    const sample = (backgroundColor, color) => {
      const chip = document.createElement('span');
      Object.assign(chip.style, {backgroundColor, color, forcedColorAdjust: 'none'});
      document.body.append(chip);
      const style = getComputedStyle(chip);
      const result = [style.backgroundColor, style.color];
      chip.remove();
      return result;
    };
    return {
      lines: Array.from(link.getClientRects()).filter(rect => rect.width && rect.height).map(rect => rect.toJSON()),
      side: link.dataset.wordCardPointer,
      x: parseFloat(pseudo.left), y: parseFloat(pseudo.top), content: pseudo.content, position: pseudo.position,
      edges: [pseudo.borderTopWidth, pseudo.borderRightWidth, pseudo.borderBottomWidth, pseudo.borderLeftWidth],
      arrowPaper: pseudo.backgroundColor, arrowEdge: pseudo.borderTopColor,
      cardPaper: getComputedStyle(document.querySelector('.word-card')).backgroundColor,
      highlight: [getComputedStyle(link).backgroundColor, getComputedStyle(link).color],
      systemHighlight: sample('Highlight', 'HighlightText'), systemArrow: sample('Canvas', 'CanvasText'),
      column: document.querySelector('section.section').getBoundingClientRect().toJSON(),
      forced: matchMedia('(forced-colors: active)').matches,
    };
  });
  if (mode === 'offscreen' || mode === 'outside-card') {
    assert.equal(result.side, undefined, JSON.stringify(result));
    assert.equal(result.content, 'none');
    if (mode === 'offscreen') assert(result.lines.every(line => line.bottom < 0));
    else assert(result.lines[0].left >= 0 && result.lines[0].right < box.x);
    return;
  }
  assert.equal(result.side, side, JSON.stringify(result));
  assert.equal(result.position, 'fixed');
  assert.equal(result.content, '""');
  assert.deepEqual(result.edges, side === 'top' ? ['1px', '0px', '0px', '1px'] :
    ['0px', '1px', '1px', '0px']);
  assert.equal(result.lines.length, mode === 'wrap' ? 2 : 1);
  const line = side === 'top' ? result.lines.at(-1) : result.lines[0];
  const midpoint = (line.left + line.right) / 2;
  if (mode === 'column') {
    assert(Math.min(Math.abs(line.left - result.column.left), Math.abs(line.right - result.column.right)) < 1);
  }
  assert(Math.abs(result.x - midpoint) <= (mode === 'wrap' ? 1 : 7), JSON.stringify({box, midpoint, result}));
  assert(result.x >= box.x + 9 && result.x <= box.x + box.width - 9, JSON.stringify({box, result}));
  assert(Math.abs(result.y - (side === 'top' ? box.y : box.y + box.height)) < 1);
  assert(side === 'top' ? result.y > line.bottom : result.y < line.top);
  if (palette === 'forced') {
    assert(result.forced);
    assert.deepEqual(result.highlight, result.systemHighlight);
    assert.deepEqual([result.arrowPaper, result.arrowEdge], result.systemArrow);
  } else {
    assert.equal(result.arrowPaper, result.cardPaper);
    if (palette === 'dark') assert.notEqual(result.arrowPaper, 'rgb(255, 255, 255)');
  }
}

async function main() {
  const [engine, file, output] = process.argv.slice(2);
  assert(['chromium', 'webkit'].includes(engine) && file,
    'Usage: node tests/browser-word-card-pointer.cjs chromium|webkit HTML-FILE [SCREENSHOTS]');
  const browser = await require(process.env.PLAYWRIGHT_CORE || 'playwright-core')[engine].launch();
  const url = pathToFileURL(resolve(file)).href;
  if (output) mkdirSync(output, {recursive: true});
  async function visit(width, palette, run) {
    const page = await browser.newPage({
      viewport: {width, height: 620}, hasTouch: true,
      colorScheme: palette === 'dark' ? 'dark' : 'light',
      forcedColors: palette === 'forced' ? 'active' : 'none',
      serviceWorkers: 'block',
    });
    try {
      await page.goto(url);
      await page.evaluate(() => document.fonts.ready);
      await run(page);
    } finally {
      await page.close();
    }
  }
  async function position(width, x, side, mode = '', palette = 'light') {
    await visit(width, palette, async page => {
      const card = await open(page, x, side, mode);
      await checkPointer(card, side, mode, palette);
      const label = [engine, width, x, side, mode || 'single-line', palette].join('-');
      if (output && ([320, 1280].includes(width) || mode || palette !== 'light')) {
        await page.screenshot({path: resolve(output, `${label}.png`)});
      }
      console.log(label, 'passed');
    });
  }
  try {
    for (const width of [320, 390, 768, 1280]) {
      for (const x of ['left', 'right']) {
        for (const side of ['top', 'bottom']) await position(width, x, side);
      }
    }
    await position(390, 'left', 'top', 'wrap');
    await position(390, 'right', 'bottom', 'wrap');
    await position(320, 'left', 'top', 'offscreen');
    await position(320, 'left', 'top', 'outside-card');
    for (const width of [320, 1280]) {
      await position(width, 'left', 'top', 'column');
      await position(width, 'right', 'top', 'column');
      await position(width, 'right', 'top', '', 'dark');
      await position(width, 'left', 'bottom', '', 'forced');
    }
    for (const [action, close] of Object.entries({
      Escape: page => page.keyboard.press('Escape'),
      scroll: page => page.evaluate(() => window.scrollBy(0, 50)),
      resize: page => page.setViewportSize({width: 769, height: 620}),
      'outside tap': page => page.touchscreen.tap(2, 2),
      'outside click': page => page.mouse.click(2, 2),
      'second tap': (page, word) => word.tap(),
    })) {
      await visit(768, 'light', async page => {
        await page.evaluate(() => { document.body.style.minHeight = '1800px'; });
        const {word, card, original} = await open(page, 'left', 'top', action === 'second tap' ? 'touch' : '');
        await close(page, word);
        await card.waitFor({state: 'detached'});
        assert(await word.evaluate((link, original) => !link.classList.contains('word-card-active') &&
          getComputedStyle(link).backgroundColor === original && getComputedStyle(link, '::after').content === 'none' &&
          !link.style.getPropertyValue('--word-card-pointer-x') &&
          !link.style.getPropertyValue('--word-card-pointer-y') &&
          !link.hasAttribute('data-word-card-pointer'), original), `${action} must clear the pointer and highlight`);
        if (action === 'second tap') assert(new URL(page.url()).hash === '#valsi-bridi');
        console.log(engine, action, 'cleared the pointer and highlight');
      });
    }
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
