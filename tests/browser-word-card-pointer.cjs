const assert = require('node:assert/strict');
const {mkdirSync, mkdtempSync, rmdirSync, unlinkSync, writeFileSync} = require('node:fs');
const {tmpdir} = require('node:os');
const {join, resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

async function open(page, x, side, mode = '', input = 'keyboard') {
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
    if (mode === 'short-word') {
      host.style[x] = innerWidth <= 512 ? '16px' : '48px';
    }
    if (mode === 'outside-card') {
      host.style.left = '0';
      host.style.width = '10px';
    }
    if (mode === 'late-layout') {
      const earlierWord = document.createElement('span');
      earlierWord.id = 'earlier-word';
      earlierWord.textContent = 'Earlier word';
      host.append(earlierWord, ' ');
    }
    const link = document.createElement('a');
    link.id = 'pointer-word';
    link.className = 'glossterm';
    const name = mode === 'scroll-refresh' ? 'klama' : 'bridi';
    link.href = `#valsi-${name}`;
    link.textContent = { 'outside-card': 'a', 'short-word': 'y' }[mode] ?? name;
    if (mode === 'edited') {
      link.innerHTML = `<em lang="jbo"><del>kla</del><ins>ma</ins><span class="deleted">nu</span><span class="added"><span lang="jbo" style="color: red; background: orange">cu</span><math mathcolor="red" mathbackground="orange"><mrow><msub><mi>x</mi><mn>1</mn></msub><mo>+</mo><mi>y</mi></mrow></math></span></em>`;
    }
    host.append(link);
    if (mode === 'wrap') {
      host.style.width = `${Math.ceil(link.getBoundingClientRect().width)}px`;
      link.append(' i');
    }
    if (mode === 'late-layout') host.style.width = `${Math.ceil(host.getBoundingClientRect().width)}px`;
  }, {x, side, mode});
  const original = await word.evaluate(link => getComputedStyle(link).backgroundColor);
  if (input === 'touch') {
    await word.tap();
  } else if (input === 'mouse') {
    await word.hover();
  } else {
    await page.keyboard.press('Shift');
    await word.evaluate((link, mode) => {
      link.focus({preventScroll: true});
      // Move the trigger after the focus request but before the next paint.
      if (mode === 'offscreen') link.parentElement.style.top = '-60px';
    }, mode);
  }
  const card = page.getByRole('dialog', {name: `${mode === 'scroll-refresh' ? 'klama' : 'bridi'}: glossary entry`});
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
    const cardStyle = getComputedStyle(document.querySelector('.word-card'));
    return {
      lines: Array.from(link.getClientRects()).filter(rect => rect.width && rect.height).map(rect => rect.toJSON()),
      side: link.dataset.wordCardPointer,
      x: parseFloat(pseudo.left), y: parseFloat(pseudo.top), content: pseudo.content, position: pseudo.position,
      edges: [pseudo.borderTopWidth, pseudo.borderRightWidth, pseudo.borderBottomWidth, pseudo.borderLeftWidth],
      arrowPaper: pseudo.backgroundColor, arrowEdge: pseudo.borderTopColor,
      cardPaper: cardStyle.backgroundColor, cardInk: cardStyle.color,
      highlight: [getComputedStyle(link).backgroundColor, getComputedStyle(link).color],
      systemHighlight: sample('Highlight', 'HighlightText'), systemArrow: sample('Canvas', 'CanvasText'),
      column: document.querySelector('section.section')?.getBoundingClientRect().toJSON(),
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
  const tolerance = ['wrap', 'short-word'].includes(mode) ? 1 : 7;
  if (mode === 'short-word') console.log('short word geometry', {midpoint, tip: result.x, cardLeft: box.x});
  assert(Math.abs(result.x - midpoint) <= tolerance, `Pointer misses word center: ${JSON.stringify({box, midpoint, result})}`);
  assert(result.x >= box.x + 9 && result.x <= box.x + box.width - 9, JSON.stringify({box, result}));
  assert(Math.abs(result.y - (side === 'top' ? box.y : box.y + box.height)) < 1);
  assert(side === 'top' ? result.y > line.bottom : result.y < line.top);
  if (palette === 'forced') {
    assert(result.forced);
    assert.deepEqual(result.highlight, result.systemHighlight, 'Expected the system highlight on the active word');
    assert.deepEqual([result.arrowPaper, result.arrowEdge], result.systemArrow);
  } else {
    const dark = palette === 'dark';
    assert.equal(result.arrowPaper, result.cardPaper);
    assert.equal(result.cardPaper, dark ? 'rgb(38, 38, 36)' : 'rgb(255, 255, 255)', 'Expected the page scheme for the card');
    assert.equal(result.cardInk, dark ? 'rgb(228, 225, 218)' : 'rgb(0, 0, 0)');
    assert.equal(result.highlight[0], dark ? 'rgba(136, 189, 220, 0.24)' : 'rgba(11, 72, 107, 0.16)');
  }
}

async function checkScrollRefresh(page, engine, output) {
  await page.setViewportSize({width: 390, height: 260});
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const {word, card} = await open(page, 'left', 'top', 'scroll-refresh');
  const before = await card.evaluate(element => {
    element.scrollTop = 40;
    return {offset: element.scrollTop, top: element.getBoundingClientRect().top};
  });
  assert.equal(before.offset, 40, 'The fixture card must be tall enough to scroll');
  if (output) await page.screenshot({path: resolve(output, `${engine}-scroll-refresh-before.png`)});
  await word.evaluate(link => { link.parentElement.style.top = '60px'; });
  await page.waitForFunction(top => {
    const card = document.querySelector('.word-card');
    return card && card.getBoundingClientRect().top !== top;
  }, before.top);
  const after = await card.evaluate(element => ({
    offset: element.scrollTop, top: element.getBoundingClientRect().top,
  }));
  if (output) await page.screenshot({path: resolve(output, `${engine}-scroll-refresh-after.png`)});
  console.log(engine, 'scroll on placement refresh', {before, after});
  assert.equal(after.offset, before.offset, 'Repositioning must preserve the scroll position');
}

// Content that a late script adds before the word moves it without a
// scroll or resize event. The card must follow the word or close.
async function checkLateLayout(page, engine, output) {
  const opened = await open(page, 'left', 'top', 'late-layout');
  await checkPointer(opened, 'top', '', 'light');
  const {word, card} = opened;
  const before = await word.boundingBox();
  if (output) await page.screenshot({path: resolve(output, `${engine}-late-layout-before.png`)});
  await page.evaluate(() => {
    const late = document.createElement('span');
    late.id = 'late-content';
    late.style.display = 'inline-block';
    late.style.width = '2em';
    late.style.height = '1em';
    document.getElementById('earlier-word').append(late);
  });
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const after = await word.boundingBox();
  assert(after.y > before.y + 5, 'The late content must wrap the trigger onto the next line');
  if (output) await page.screenshot({path: resolve(output, `${engine}-late-layout-after.png`)});
  const pointerX = await word.evaluate(link => getComputedStyle(link, '::after').left);
  console.log(engine, 'late layout moved the word', before, after, 'tip x:', pointerX, 'open cards:', await card.count());
  if (await card.count()) await checkPointer(opened, 'top', '', 'light');
  else assert.equal(await word.getAttribute('data-word-card-pointer'), null);
}

async function addHighlightSwatch(page) {
  await page.evaluate(() => {
    const swatch = document.createElement('div');
    Object.assign(swatch.style, {
      position: 'fixed', top: '0', left: '0', display: 'flex', height: '8px', zIndex: '10',
      backgroundColor: 'Canvas', forcedColorAdjust: 'none', pointerEvents: 'none',
    });
    for (const color of ['Highlight', 'HighlightText']) {
      const fill = swatch.appendChild(document.createElement('div'));
      Object.assign(fill.style, {width: '8px', backgroundColor: color});
    }
    document.body.append(swatch);
  });
}

async function measurePaint(page, png, regions) {
  return page.evaluate(async ({base64, regions}) => {
    const image = new Image();
    image.src = `data:image/png;base64,${base64}`;
    await image.decode();
    const canvas = document.createElement('canvas');
    canvas.width = image.naturalWidth;
    canvas.height = image.naturalHeight;
    const ctx = canvas.getContext('2d');
    ctx.drawImage(image, 0, 0);
    const background = [...ctx.getImageData(3, 3, 1, 1).data].slice(0, 3);
    const foreground = [...ctx.getImageData(11, 3, 1, 1).data].slice(0, 3);
    const distance = (from, to) => Math.max(...from.map((channel, i) => Math.abs(channel - to[i])));
    const inkLimit = distance(foreground, background) / 2;
    return regions.map(({x, y, width, height}) => {
      // Omit the edges, including the adjacent link border and focus outline.
      const left = Math.ceil(x) + 1;
      const top = Math.ceil(y) + 1;
      const w = Math.floor(x + width) - left - 1;
      const h = Math.floor(y + height) - top - 1;
      const pixels = ctx.getImageData(left, top, w, h).data;
      let backing = 0;
      let ink = 0;
      for (let i = 0; i < pixels.length; i += 4) {
        const rgb = [...pixels.subarray(i, i + 3)];
        if (distance(rgb, background) <= 5) backing++;
        if (distance(rgb, foreground) < inkLimit) ink++;
      }
      return {background, foreground, backing, ink, total: w * h};
    });
  }, {base64: png.toString('base64'), regions});
}

function checkPaint(label, results) {
  console.log(label, JSON.stringify(results));
  for (const {backing, ink, total} of results) {
    assert(backing >= total * 0.3, `${label} must paint the system Highlight behind the word`);
    assert(ink >= Math.max(3, total * 0.01), `${label} must paint readable glyphs on the highlight`);
  }
}

async function checkTouchPaint(page, engine, output) {
  const word = page.locator('a.glossterm:is([href$="#valsi-cu"], [href$="#valsi-klama"]) em').first();
  const link = word.locator('..');
  const card = page.locator('.word-card');
  assert(await page.evaluate(() => matchMedia('(forced-colors: active)').matches));
  await word.scrollIntoViewIfNeeded();
  // Warm the data so the trusted tap opens a card before its first paint.
  await page.keyboard.press('Shift');
  await link.focus();
  await card.waitFor();
  await page.keyboard.press('Escape');
  await card.waitFor({state: 'detached'});
  await addHighlightSwatch(page);
  await link.evaluate(anchor => anchor.addEventListener('click', event => {
    window.trustedCardTap = event.isTrusted;
    window.cardTapTime = performance.now();
  }, {once: true}));
  const bounds = await word.boundingBox();
  await page.touchscreen.tap(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
  const photo = label => page.screenshot(output ? {path: resolve(output, `${engine}-touch-${label}.png`)} : {});
  // Capture immediately after the tap, before waiting for the feedback to fade.
  const first = await photo('first');
  const capture = await page.evaluate(() => ({
    elapsed: Math.round(performance.now() - window.cardTapTime),
    trusted: window.trustedCardTap,
    open: Boolean(document.querySelector('.word-card-active + .word-card')),
  }));
  assert(capture.trusted && capture.open, JSON.stringify(capture));
  console.log(engine, 'first open-card screenshot returned', capture.elapsed, 'ms after the click');
  await page.waitForTimeout(450);
  const settled = await photo('settled');
  assert(await card.isVisible());
  const firstPaint = await measurePaint(page, first, [bounds]);
  const settledPaint = await measurePaint(page, settled, [bounds]);
  checkPaint(`${engine} settled touch`, settledPaint);
  checkPaint(`${engine} first touch`, firstPaint);
}

async function checkEditedPaint(page, word, label, output) {
  await addHighlightSwatch(page);
  const parts = word.locator('del, ins, .deleted, .added > span, math');
  const bounds = await Promise.all((await parts.all()).map(part => part.boundingBox()));
  assert.equal(bounds.length, 5, 'Expected to sample both edit syntaxes, the language span and MathML');
  const png = await page.screenshot(output ? {path: resolve(output, `${label}-edit-paint.png`)} : {});
  checkPaint(label, await measurePaint(page, png, bounds));
  for (const [selector, cue] of [['ins, .added', 'underline'], ['del, .deleted', 'line-through']]) {
    const decorations = await word.locator(selector).evaluateAll(nodes =>
      nodes.map(node => getComputedStyle(node).textDecorationLine));
    assert.deepEqual(decorations, [cue, cue]);
  }
}

async function main() {
  const [engine, file, output] = process.argv.slice(2);
  assert(['chromium', 'webkit'].includes(engine) && file,
    'Usage: node tests/browser-word-card-pointer.cjs chromium|webkit HTML-FILE [SCREENSHOTS]');
  const browser = await require(process.env.PLAYWRIGHT_CORE || 'playwright-core')[engine].launch();
  const url = pathToFileURL(resolve(file)).href;
  if (output) mkdirSync(output, {recursive: true});
  async function visit(width, palette, run, pageUrl = url, isMobile = false) {
    const page = await browser.newPage({
      viewport: {width, height: 620}, deviceScaleFactor: 1, hasTouch: true, isMobile,
      colorScheme: palette === 'dark' ? 'dark' : 'light',
      forcedColors: palette === 'forced' ? 'active' : 'none',
      serviceWorkers: 'block',
    });
    try {
      await page.goto(pageUrl);
      await page.evaluate(() => document.fonts.ready);
      await run(page);
    } finally {
      await page.close();
    }
  }
  async function comparisons() {
    // Both comparison writers retain these assets and omit the book theme sheets.
    const directory = mkdtempSync(join(tmpdir(), 'cll-word-card-comparison-'));
    const file = join(directory, 'difference.html');
    writeFileSync(file, `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Comparison</title>
<style>
  ins, span.added { background: #97f295; }
  span.added { text-decoration: none; }
  del, span.deleted { background: #ffb6ba; text-decoration: line-through; }
</style>
<link rel="stylesheet" href="${new URL('final.css', url)}">
<link rel="stylesheet" href="${new URL('assets/css/word-cards.css', url)}">
<script defer src="${new URL('assets/scripts/offline.js', url)}"></script>
<script defer src="${new URL('assets/scripts/word-cards.js', url)}" data-words-src="words-data.js"></script>
</head><body></body></html>`);
    try {
      for (const palette of ['light', 'dark', 'forced']) {
        for (const input of ['mouse', 'touch', 'keyboard']) {
          await visit(390, palette, async page => {
            assert.deepEqual(await page.evaluate(() => [...document.styleSheets].filter(sheet => sheet.href)
              .map(sheet => new URL(sheet.href).pathname.split('/').at(-1))), ['final.css', 'word-cards.css']);
            const mode = palette === 'forced' ? 'edited' : '';
            const card = await open(page, 'left', 'top', mode, input);
            await checkPointer(card, 'top', '', palette === 'forced' ? palette : 'light');
            const label = `${engine}-comparison-${palette}-${input}`;
            if (mode === 'edited') await checkEditedPaint(page, card.word, label, output);
            if (output) await page.screenshot({path: resolve(output, `${label}.png`)});
            console.log(label, 'passed');
          }, pathToFileURL(file).href);
        }
      }
      for (const system of ['light', 'dark']) {
        for (const scheme of ['', 'light dark', 'light', 'dark']) {
          await visit(390, system, async page => {
            const dark = scheme === 'dark' || (scheme === 'light dark' && system === 'dark');
            const settings = await page.evaluate(({scheme, system}) => {
              document.documentElement.style.colorScheme = scheme;
              return [getComputedStyle(document.documentElement).colorScheme,
                matchMedia(`(prefers-color-scheme: ${system})`).matches];
            }, {scheme, system});
            assert.deepEqual(settings, [scheme || 'normal', true]);
            const label = `${engine}-root-${(scheme || 'none').replace(' ', '-')}-system-${system}`;
            const card = await open(page, 'left', 'top');
            if (output) await page.screenshot({path: resolve(output, `${label}.png`)});
            await checkPointer(card, 'top', '', dark ? 'dark' : 'light');
            console.log(label, 'passed');
          }, pathToFileURL(file).href);
        }
      }
    } finally {
      unlinkSync(file);
      rmdirSync(directory);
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
    await visit(390, 'light', page => checkScrollRefresh(page, engine, output));
    await position(390, 'left', 'top', 'short-word');
    await position(360, 'right', 'top', 'short-word');
    await position(412, 'right', 'bottom', 'short-word');
    await position(1280, 'left', 'top', 'short-word');
    await visit(390, 'forced', page => checkTouchPaint(page, engine, output), url, true);
    await visit(320, 'light', page => checkLateLayout(page, engine, output));
    await comparisons();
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
        const {word, card, original} = await open(page, 'left', 'top', '', action === 'second tap' ? 'touch' : 'keyboard');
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
