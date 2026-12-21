// Browser checks of the listen buttons (issue #483) against a served build.
//
// Usage: node tests/browser-listen.cjs ENGINE SECTIONS_ROOT_URL SINGLE_INDEX_URL [OUTPUT]
//
// SECTIONS_ROOT_URL is the folder of the section-by-section form. It must
// hold chapter-word-card-test.html, a page with recorded examples, and
// go01.html, as in the fixture build of the word-cards-browser CI job.
// OUTPUT, if given, receives screenshots of the focus rings.
// PLAYWRIGHT_CORE can point to a local playwright-core installation.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const media = /\/assets\/media\/(examples|vreji)\//;
const dialog = page => page.getByRole('dialog');

function watchMedia(page) {
  const requests = [];
  page.on('request', request => {
    if (media.test(new URL(request.url()).pathname)) requests.push(new URL(request.url()).pathname);
  });
  return requests;
}

// The browser requests a recording a little after the press, so wait for it.
async function requested(page, requests, suffix, message) {
  for (let i = 0; i < 100 && !requests.some(request => request.endsWith(suffix)); i++) await page.waitForTimeout(100);
  assert(requests.some(request => request.endsWith(suffix)), message);
}

async function frames(page) {
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
}

async function keyboardFocus(page, element) {
  await page.keyboard.press('Shift');
  await element.evaluate(node => {
    node.blur();
    node.focus({preventScroll: true});
  });
}

const focused = element => element.evaluate(node => document.activeElement === node);

const buttonLook = button => button.evaluate(node => {
  const style = getComputedStyle(node);
  return {
    color: style.color,
    background: style.backgroundColor,
    hover: node.matches(':hover'),
    pressed: node.getAttribute('aria-pressed'),
  };
});

// Record HTMLMediaElement.prototype.play() calls so the real-playback checks
// fail if the browser refuses to play (for example with NotAllowedError).
async function watchPlayback(page) {
  await page.addInitScript(() => {
    const plays = [];
    window.__cllPlays = plays;
    const nativePlay = HTMLMediaElement.prototype.play;
    HTMLMediaElement.prototype.play = function () {
      const record = {src: this.currentSrc || this.src, playing: false, ended: false, error: null};
      plays.push(record);
      this.addEventListener('playing', () => { record.playing = true; }, {once: true});
      this.addEventListener('ended', () => { record.ended = true; }, {once: true});
      const promise = nativePlay.call(this);
      if (promise && typeof promise.then === 'function') {
        promise.then(null, error => { record.error = error?.name || String(error); });
      }
      return promise;
    };
  });
}

async function playedToEnd(page, index, label) {
  const record = await page.evaluate(i => window.__cllPlays[i], index);
  assert(record, `${label}: play() was not called`);
  assert.equal(record.error, null, `${label}: play() rejected with ${record.error}`);
  assert(record.playing, `${label}: the audio never fired playing`);
  assert(record.ended, `${label}: the audio never fired ended`);
}

// On a mouse device, hover still gives the button its link colour and tint.
async function checkHover(page, button, label) {
  assert.equal(await page.evaluate(() => matchMedia('(hover: hover)').matches), true,
    `${label}: desktop context does not match (hover: hover)`);
  const rest = await buttonLook(button);
  assert.equal(rest.hover, false, `${label}: button started hovered`);
  assert.equal(rest.pressed, 'false', `${label}: button did not start at rest`);
  await button.hover();
  await frames(page);
  const hovered = await buttonLook(button);
  assert.equal(hovered.hover, true, `${label}: hover did not match :hover`);
  assert.equal(hovered.pressed, 'false', `${label}: hover pressed the button`);
  assert.notEqual(hovered.color, rest.color, `${label}: mouse hover did not change colour`);
  assert.notEqual(hovered.background, rest.background, `${label}: mouse hover did not show tint`);
}

// On a touch screen, sticky :hover must not leave a button in its playing
// colour or tint after the recording ends or after a tap that stops it.
async function touchRestAfterPlay(page, button, label, untouched) {
  assert.equal(await page.evaluate(() => matchMedia('(hover: hover)').matches), false,
    `${label}: touch context unexpectedly matches (hover: hover)`);
  await button.scrollIntoViewIfNeeded();
  const rest = untouched || await buttonLook(button);
  assert.equal(rest.hover, false, `${label}: rest look was read while hovered`);
  assert.equal(rest.pressed, 'false', `${label}: button did not start at rest`);

  const firstPlay = await page.evaluate(() => window.__cllPlays.length);
  await button.tap();
  assert.equal(await button.getAttribute('aria-pressed'), 'true', `${label}: tap did not press the button`);
  const playing = await buttonLook(button);
  assert.notEqual(playing.color, rest.color, `${label}: playing colour matches rest colour`);
  assert.notEqual(playing.background, rest.background, `${label}: playing tint matches rest background`);
  await page.waitForFunction(node => node.getAttribute('aria-pressed') === 'false' || node.getAttribute('aria-disabled') === 'true',
    await button.elementHandle(), {timeout: 60000});
  assert.equal(await button.getAttribute('aria-disabled'), null, `${label}: the recording did not play`);
  await playedToEnd(page, firstPlay, `${label} (touch end)`);
  await frames(page);
  const afterEnd = await buttonLook(button);
  assert.equal(afterEnd.color, rest.color, `${label}: after end, colour is ${afterEnd.color}, not rest ${rest.color}`);
  assert.equal(afterEnd.background, rest.background, `${label}: after end, background is ${afterEnd.background}, not rest ${rest.background}`);

  const stopPlay = await page.evaluate(() => window.__cllPlays.length);
  await button.tap();
  assert.equal(await button.getAttribute('aria-pressed'), 'true', `${label}: second tap did not press the button`);
  await button.tap();
  assert.equal(await button.getAttribute('aria-pressed'), 'false', `${label}: stop tap did not clear aria-pressed`);
  const stopRecord = await page.evaluate(i => window.__cllPlays[i], stopPlay);
  assert.equal(stopRecord.ended, false, `${label}: recording ended before the stop tap`);
  await frames(page);
  const afterStop = await buttonLook(button);
  assert.equal(afterStop.color, rest.color, `${label}: after stop tap, colour is ${afterStop.color}, not rest ${rest.color}`);
  assert.equal(afterStop.background, rest.background, `${label}: after stop tap, background is ${afterStop.background}, not rest ${rest.background}`);
}

// In forced colours, a button whose recording failed is drawn in GrayText.
async function failedInk(page, button, label) {
  await page.emulateMedia({forcedColors: 'active'});
  await frames(page);
  const ink = await button.evaluate(node => {
    const probe = document.createElement('span');
    probe.style.color = 'GrayText';
    probe.style.forcedColorAdjust = 'none';
    document.body.append(probe);
    const want = getComputedStyle(probe).color;
    probe.remove();
    return {color: getComputedStyle(node).color, want};
  });
  await page.emulateMedia({forcedColors: 'none'});
  assert.equal(ink.color, ink.want, `${label}: a failed button in forced colours is ${ink.color}, not GrayText (${ink.want})`);
}

// A button whose recording failed: aria-disabled, the tooltip, not pressed,
// and still focused, since the disabled property would move focus away.
async function unavailable(page, button) {
  const node = await button.elementHandle();
  await page.waitForFunction(node => node.getAttribute('aria-disabled') === 'true', node, {timeout: 10000});
  // Read the same node: a card that closed would take the button with it.
  const state = await node.evaluate(node => ({
    focused: document.activeElement === node, connected: node.isConnected, disabled: node.disabled,
    title: node.title, pressed: node.getAttribute('aria-pressed'), active: document.activeElement.localName,
  }));
  assert(state.connected, 'the button left the page, so its card closed');
  assert(state.focused, `the button lost focus to ${state.active}`);
  assert.equal(state.disabled, false, 'the button has the disabled property');
  assert.equal(state.title, 'Recording not available');
  assert.equal(state.pressed, 'false');
}

// Bring a button into focus with the Tab key, from a hidden button just before
// it. WebKit and Firefox show :focus-visible on a button that script focuses
// after a mouse press, but they do show it after Tab.
async function tabTo(page, button) {
  await button.evaluate(node => {
    const start = document.createElement('button');
    start.className = 'test-tab-start';
    start.style.cssText = 'position: absolute; width: 1px; height: 1px; opacity: 0';
    node.before(start);
    start.focus({preventScroll: true});
  });
  await page.keyboard.press('Tab');
  await page.evaluate(() => document.querySelectorAll('.test-tab-start').forEach(node => node.remove()));
  assert(await focused(button), 'Tab did not reach the button');
}

// Find a page of the section form with recorded examples.
async function examplePage(page, root) {
  for (const name of ['chapter-listen-test.html', 'section-listen-test.html',
    'chapter-language-boundaries.html', 'section-language-boundaries.html']) {
    const response = await page.goto(new URL(name, root).href).catch(() => null);
    if (response?.ok() && await page.locator('div.example[data-audio]').count()) return page.url();
  }
  const index = await (await fetch(new URL('index.html', root))).text();
  for (const [, href] of index.matchAll(/href="((?:chapter|section)-[^"#]+\.html)/g)) {
    await page.goto(new URL(href, root).href);
    if (await page.locator('div.example[data-audio]').count()) return page.url();
  }
  throw new Error('No page of the section form has a recorded example');
}

// The ring that the button shows on keyboard focus, and the colour it must have.
async function focusRing(page, button, expected) {
  await tabTo(page, button);
  return button.evaluate((node, expected) => {
    const style = getComputedStyle(node);
    const probe = document.createElement('span');
    probe.style.color = expected;
    probe.style.forcedColorAdjust = 'none';
    node.parentNode.append(probe);
    const want = getComputedStyle(probe).color;
    probe.remove();
    return {
      matches: node.matches(':focus-visible'), style: style.outlineStyle, width: style.outlineWidth,
      color: style.outlineColor, want,
    };
  }, expected);
}

async function checkRing(page, button, label, expected, output, shot) {
  const ring = await focusRing(page, button, expected);
  assert(ring.matches, `${label}: the button does not match :focus-visible`);
  assert.equal(ring.style, 'solid', `${label}: no focus ring`);
  assert.equal(ring.width, '2px', `${label}: the focus ring is not 2px`);
  assert.equal(ring.color, ring.want, `${label}: the focus ring is ${ring.color}, not ${expected} (${ring.want})`);
  if (output) {
    const box = await button.boundingBox();
    await page.screenshot({
      path: path.join(output, `${shot}.png`),
      clip: {x: Math.max(0, box.x - 120), y: Math.max(0, box.y - 24), width: box.width + 180, height: box.height + 48},
    });
  }
  console.log(`${label}: focus ring ${ring.width} ${ring.style} ${ring.color}`);
}

// Light, dark and forced colours. The expected colour is the link colour of
// the page or of the card, or Highlight in forced colours.
async function checkRings(page, locate, label, linkColor, output, prefix) {
  for (const scheme of ['light', 'dark']) {
    await page.emulateMedia({colorScheme: scheme, forcedColors: 'none'});
    await frames(page);
    await checkRing(page, await locate(), `${label}, ${scheme}`, linkColor, output, `${prefix}-${scheme}`);
  }
  await page.emulateMedia({colorScheme: 'light', forcedColors: 'active'});
  await frames(page);
  await checkRing(page, await locate(), `${label}, forced colours`, 'Highlight', output, `${prefix}-forced`);
  await page.emulateMedia({colorScheme: 'light', forcedColors: 'none'});
}

async function runningText(page, label) {
  const stray = await page.evaluate(() => [...document.querySelectorAll('button')].filter(button =>
    !button.closest('#reading-bar, .reading-popover, .example-tools, .word-card') &&
    !(button.closest('.glossary') && button.parentElement.matches('.glossterm'))
  ).map(button => button.outerHTML.slice(0, 120)));
  assert.deepEqual(stray, [], `${label}: running text has buttons`);
  assert.equal(await page.locator('button.tutci, .glossterm + button, em.glossterm button').count(), 0,
    `${label}: an old word button remains`);
}

async function examples(browser, root, output) {
  let url;
  let first;
  const page = await browser.newPage({serviceWorkers: 'block'});
  try {
    await watchPlayback(page);
    url = await examplePage(page, root);
    const requests = watchMedia(page);
    await page.goto(url, {waitUntil: 'load'});
    await frames(page);
    assert.deepEqual(requests, [], 'the page load requested a recording');
    const opus = await page.evaluate(() => Boolean(document.createElement('audio').canPlayType('audio/ogg; codecs="opus"')));
    const marked = await page.locator('div.example[data-audio]').evaluateAll(nodes => nodes.map(node => {
      const titleText = (node.querySelector(':scope > .example-title')?.textContent || '').trim();
      const numberMatch = /^Example\s+([0-9A-Z]+\.[0-9]+)\.(?:\s|$)/.exec(titleText);
      return {
        id: node.id,
        name: node.dataset.audio,
        number: numberMatch && numberMatch[1],
        buttons: [...node.querySelectorAll(':scope > .example-title > .example-tools > button')].map(button => ({
          label: button.getAttribute('aria-label'), title: button.title, lang: button.lang,
          type: button.type, pressed: button.getAttribute('aria-pressed'),
        })),
      };
    }));
    assert(marked.length > 0);
    if (!opus) {
      assert(marked.every(example => example.buttons.length === 0), 'a browser without Ogg Opus shows example buttons');
      console.log(`${browser.browserType().name()} cannot play Ogg Opus: no example buttons on ${marked.length} marked examples`);
      return;
    }
    for (const example of marked) {
      assert(example.number, `no printed example number for ${example.id || example.name}`);
      assert.deepEqual(example.buttons, [{
        label: `Listen to Example ${example.number}`, title: `Listen to Example ${example.number}`, lang: 'en', type: 'button', pressed: 'false',
      }], `Example ${example.number}`);
    }
    // On the listen fixture chapter, verify identity keying and text matching:
    // moved examples play their xml:id's recording under their printed number,
    // while changed-text and unrecorded examples get no button.
    if (url.endsWith('chapter-listen-test.html') || url.endsWith('section-listen-test.html')) {
      assert.deepEqual(marked.map(example => [example.id, example.name]), [
        ['example-random-id-ULHn', '6.65.ogg'],
        ['example-random-id-qLeB', '6.63.ogg'],
      ], 'recorded examples on the listen fixture must be keyed by xml:id and text match');
      assert.equal(await page.locator('#example-random-id-PutX[data-audio], #example-random-id-PutX button').count(), 0,
        'an example whose text changed still got a listen button');
      assert.equal(await page.locator('#listen-unrecorded[data-audio], #listen-unrecorded button').count(), 0,
        'an unrecorded example got a listen button from its printed number');
    }
    const unmarked = await page.locator('div.example:not([data-audio]) .example-tools, div.example:not([data-audio]) button').count();
    assert.equal(unmarked, 0, 'an example without a recording has a button');
    await runningText(page, url);
    console.log(`${marked.length} recorded examples have one listen button each, and running text has none`);

    // The accessible name comes from the printed example number, while the
    // recording file comes from data-audio.
    first = marked[0].number;
    const button = page.getByRole('button', {name: `Listen to Example ${first}`, exact: true});
    assert.equal(await button.count(), 1);

    // The button follows the label on the title line.
    const line = await button.evaluate(node => {
      const title = node.closest('.example-title').getBoundingClientRect();
      const box = node.getBoundingClientRect();
      return {inside: box.top >= title.top - 0.5 && box.bottom <= title.bottom + 0.5, height: box.height};
    });
    assert(line.inside, 'the button is not on the title line');

    // The visible gap runs from the title's last visible glyph to the
    // first drawn stroke of the frame's first icon, so it covers the
    // whitespace after the title's period, the frame's margin and
    // the insets inside the button and the SVG. Measuring the whole
    // text range instead would start the count after that whitespace,
    // and the SVG box instead of its drawing would keep the SVG's
    // inset. Drawn bounds come from the SVG path box run through its
    // screen transform, less half the stroke width. The title must
    // leave no width after its last glyph: the stock label's
    // no-break space and the whitespace around the title's empty
    // index anchors both used to sit there, and an expectation that
    // added the measured trailing width back would accept either
    // one's return. So the trailing width is asserted near zero on
    // its own, and the glyph-to-stroke blank is asserted against a
    // fixed 1.22 times the root size: the 0.84375rem margin, the
    // button's 0.3125rem around the icon, and the drawing's inset in
    // its box. On main's 1.5rem margin the same sum was 1.88 times,
    // and counting blank pixels in screenshots of the book halves
    // with this margin (38-40px to 20-21px, and 49px to 24-25px at
    // 125%). The icon's centre also sits on the middle of the
    // title's capitals and digits, within 1px, at the default text
    // size and at 125%. The old vertical-align: middle centred it on
    // the lowercase letters instead, about 2.2px low. The middle is
    // the baseline less half the cap height, from the canvas glyphs
    // E, 4 and H in the title's font, with the baseline from a
    // height-0 probe on it.
    const measureButton = btn => btn.evaluate(node => {
      const title = node.closest('.example-title');
      const tools = node.parentElement;
      const icon = node.querySelector('svg').getBoundingClientRect();
      // The last visible glyph of the title, ignoring the whitespace
      // (including its no-break space) that follows it.
      let lastNode = null;
      let lastIndex = -1;
      const walker = document.createTreeWalker(title, NodeFilter.SHOW_TEXT);
      for (let textNode = walker.nextNode(); textNode; textNode = walker.nextNode()) {
        if (tools.contains(textNode)) continue;
        for (let i = textNode.data.length - 1; i >= 0; i--) {
          if (/\S/.test(textNode.data[i])) { lastNode = textNode; lastIndex = i; break; }
        }
      }
      const glyph = document.createRange();
      glyph.setStart(lastNode, lastIndex);
      glyph.setEnd(lastNode, lastIndex + 1);
      const glyphRight = glyph.getBoundingClientRect().right;
      // The whitespace run after that glyph, up to the frame.
      const range = document.createRange();
      range.setStart(title, 0);
      range.setEndBefore(tools);
      const trailing = range.getBoundingClientRect().right - glyphRight;
      const firstSvg = tools.querySelector('button svg');
      const box = firstSvg.getBBox();
      const matrix = firstSvg.getScreenCTM();
      const stroke = parseFloat(getComputedStyle(firstSvg).strokeWidth) || 0;
      const drawnLeft = matrix.a * (box.x - stroke / 2) + matrix.e;
      const probe = document.createElement('span');
      probe.style.cssText = 'display:inline-block;width:0;height:0;vertical-align:baseline';
      title.insertBefore(probe, tools);
      const baseline = probe.getBoundingClientRect().top;
      probe.remove();
      const style = getComputedStyle(title);
      const ctx = document.createElement('canvas').getContext('2d');
      ctx.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
      const cap = ['E', '4', 'H'].reduce((sum, ch) => sum + ctx.measureText(ch).actualBoundingBoxAscent, 0) / 3;
      return {
        gap: drawnLeft - glyphRight,
        trailing,
        root: parseFloat(getComputedStyle(document.documentElement).fontSize),
        offset: (icon.top + icon.height / 2) - (baseline - cap / 2),
      };
    });
    const checkButtonPlace = (place, label) => {
      assert(place.trailing <= 1,
        `${label}: the title leaves ${place.trailing}px after its last glyph`);
      assert(Math.abs(place.gap - 1.22 * place.root) <= 2,
        `${label}: the visible gap is ${place.gap}px, not half the old gap (${1.22 * place.root}px)`);
      assert(Math.abs(place.offset) <= 1,
        `${label}: the icon centre is ${place.offset}px from the middle of the capitals and digits`);
    };
    const checkPlaceAtBothSizes = async (pg, btn, label) => {
      checkButtonPlace(await measureButton(btn), label);
      await pg.evaluate(() => { document.documentElement.style.fontSize = '125%'; });
      await pg.evaluate(() => document.fonts.ready);
      try {
        checkButtonPlace(await measureButton(btn), `${label} at 125%`);
      } finally {
        await pg.evaluate(() => { document.documentElement.style.fontSize = ''; });
        await pg.evaluate(() => document.fonts.ready);
      }
    };
    await checkPlaceAtBothSizes(page, button, `Example ${first} button`);
    console.log(`Example ${first}: the visible gap halves, and the icon centres on the capitals and digits`);

    // Both title shapes get the same checks: the bare label above, and
    // a recorded example whose title carries empty index anchors, as
    // the book's titles do. The whitespace that used to surround the
    // anchors must be gone as well. Search the section form, starting
    // on this page, for the first example of each shape with a button.
    const shapePage = await browser.newPage({serviceWorkers: 'block'});
    try {
      const findShape = async (pg, anchored) => pg.evaluate(wantAnchors => {
        for (const example of document.querySelectorAll('div.example[data-audio]')) {
          const title = example.querySelector(':scope > .example-title');
          const btn = title?.querySelector(':scope > .example-tools > button');
          if (btn && Boolean(title.querySelector('a.indexterm')) === wantAnchors) {
            return btn.getAttribute('aria-label');
          }
        }
        return null;
      }, anchored);
      // Walk the section form's own links from this page (the root
      // index page, when a build has one, only seeds the walk: some
      // builds have none). Fetch each page's HTML first and render
      // only pages that can hold a shape still missing.
      const found = {};
      const seen = new Set();
      const queue = [url];
      const seed = await (await fetch(new URL('index.html', root)).catch(() => null))?.text().catch(() => '');
      for (const [, href] of (seed || '').matchAll(/href="((?:chapter|section)-[^"#]+\.html)/g)) {
        queue.push(new URL(href, root).href);
      }
      queue.push(new URL('go01.html', root).href, new URL('chapter-word-card-test.html', root).href);
      while (queue.length && Object.keys(found).length < 2 && seen.size < 400) {
        const href = queue.shift();
        if (seen.has(href)) continue;
        seen.add(href);
        const html = await (await fetch(href)).text().catch(() => '');
        for (const [, link] of html.matchAll(/href="((?:chapter|section)-[^"#]+\.html)/g)) {
          const abs = new URL(link, href).href;
          if (!seen.has(abs)) queue.push(abs);
        }
        const wantsBare = !found['bare label'] && html.includes('data-audio');
        const wantsAnchored = !found['index anchors'] && html.includes('data-audio') && html.includes('indexterm');
        if (!wantsBare && !wantsAnchored) continue;
        await shapePage.goto(href, {waitUntil: 'load'});
        await frames(shapePage);
        if (wantsBare) {
          const label = await findShape(shapePage, false);
          if (label) found['bare label'] = {label, href};
        }
        if (wantsAnchored) {
          const label = await findShape(shapePage, true);
          if (label) found['index anchors'] = {label, href};
        }
      }
      assert(found['bare label'], 'no recorded example has a bare title label');
      assert(found['index anchors'], 'no recorded example has empty index anchors in its title');
      for (const [shape, {label, href}] of Object.entries(found)) {
        await shapePage.goto(href, {waitUntil: 'load'});
        const shapeButton = shapePage.getByRole('button', {name: label, exact: true});
        assert.equal(await shapeButton.count(), 1, `${label}: not found for the ${shape} check`);
        await checkPlaceAtBothSizes(shapePage, shapeButton, label);
        console.log(`${label} (${shape}): no trailing width, and the visible gap halves`);
      }
    } finally {
      await shapePage.close();
    }

    // Mouse hover still gives the button its link colour and tint.
    await page.mouse.move(2, 2);
    await checkHover(page, button, `Example ${first} button`);

    // A press requests the recording and sets aria-pressed until the end.
    const playIndex = await page.evaluate(() => window.__cllPlays.length);
    await button.click();
    assert.equal(await button.getAttribute('aria-pressed'), 'true');
    await page.waitForFunction(node => node.getAttribute('aria-pressed') === 'false' || node.getAttribute('aria-disabled') === 'true',
      await button.elementHandle(), {timeout: 60000});
    assert.equal(await button.getAttribute('aria-disabled'), null, 'the recording did not play');
    await playedToEnd(page, playIndex, `Example ${first}`);
    await requested(page, requests, '/examples/' + marked[0].name, 'the press did not request the recording');
    console.log(`Example ${first}: aria-pressed was true while the recording played and false after its end`);

    // A second press stops it. A press on another button stops the first.
    await button.click();
    assert.equal(await button.getAttribute('aria-pressed'), 'true');
    await button.click();
    assert.equal(await button.getAttribute('aria-pressed'), 'false');
    if (marked.length > 1) {
      const second = page.getByRole('button', {name: `Listen to Example ${marked[1].number}`, exact: true});
      await button.click();
      await second.click();
      assert.equal(await button.getAttribute('aria-pressed'), 'false', 'the first recording did not stop');
      assert.equal(await second.getAttribute('aria-pressed'), 'true');
      await second.click();
    }
    console.log('A second press stops a recording, and a press on another button stops the first');

    await checkRings(page, () => button, `Example ${first} button`, 'var(--cll-link, #0b486b)', output, 'example');

    // A hidden button leaves the accessibility tree, so find it by its class.
    const tools = page.locator('div.example[data-audio] > .example-title > .example-tools').first();
    await page.emulateMedia({media: 'print'});
    assert.equal(await tools.evaluate(node => getComputedStyle(node).display), 'none', 'the button prints');
    await page.emulateMedia({media: 'screen'});
    console.log('The print style hides the buttons');
  } finally {
    await page.close();
  }

  // Touch: after the recording ends and after a stop tap, the button returns to its rest colour.
  const touchContext = await browser.newContext({serviceWorkers: 'block', hasTouch: true,
    isMobile: browser.browserType().name() !== 'firefox', viewport: {width: 390, height: 844}});
  try {
    const touchPage = await touchContext.newPage();
    await watchPlayback(touchPage);
    await touchPage.goto(url, {waitUntil: 'load'});
    const touchButton = touchPage.getByRole('button', {name: `Listen to Example ${first}`, exact: true});
    await touchRestAfterPlay(touchPage, touchButton, `Example ${first} button`);
    console.log(`Example ${first} (touch): returns to rest colour after the recording ends and after a stop tap`);
  } finally {
    await touchContext.close();
  }

  // The copy button of issue #484 comes first in the same frame.
  const shared = await browser.newPage({serviceWorkers: 'block'});
  try {
    await shared.addInitScript(() => document.addEventListener('DOMContentLoaded', () => {
      for (const title of document.querySelectorAll('div.example[data-audio] > .example-title')) {
        const tools = document.createElement('span');
        tools.className = 'example-tools';
        const copy = document.createElement('button');
        copy.type = 'button';
        copy.className = 'cll-tool cll-copy';
        copy.setAttribute('aria-label', 'Copy');
        tools.append(copy);
        title.append(tools);
      }
    }));
    const url = await examplePage(shared, root);
    await shared.goto(url, {waitUntil: 'load'});
    const opus = await shared.evaluate(() => Boolean(document.createElement('audio').canPlayType('audio/ogg; codecs="opus"')));
    const order = await shared.locator('div.example[data-audio] > .example-title').evaluateAll(titles => titles.map(title =>
      [...title.querySelectorAll('.example-tools')].map(tools => [...tools.children].map(child => child.className))));
    for (const tools of order) {
      assert.deepEqual(tools, [opus ? ['cll-tool cll-copy', 'cll-tool cll-listen'] : ['cll-tool cll-copy']]);
    }
    console.log('The listen button follows the copy button in one frame');
  } finally {
    await shared.close();
  }
}

// The title line of a recorded example keeps the button height before the
// button comes, so the text below does not move. A browser without Ogg Opus
// gets no button and no reserved height.
async function titleLines(browser, root) {
  const url = await (async () => {
    const page = await browser.newPage({serviceWorkers: 'block'});
    try {
      return await examplePage(page, root);
    } finally {
      await page.close();
    }
  })();
  const measure = async ({coarse, script, opus}) => {
    const context = await browser.newContext({serviceWorkers: 'block',
      // The book's titles are a bare label, such as "Example 12.56.". The
      // fixture's titles are longer and would wrap beside the button at
      // phone width, so the touch case uses a wider viewport.
      ...(coarse ? {viewport: {width: 600, height: 844}, hasTouch: true, isMobile: browser.browserType().name() !== 'firefox'}
        : {viewport: {width: 1100, height: 800}})});
    try {
      if (!script) await context.route('**/assets/scripts/sance.js', route => route.fulfill({contentType: 'text/javascript', body: ''}));
      if (!opus) {
        await context.addInitScript(() => {
          const canPlayType = HTMLMediaElement.prototype.canPlayType;
          HTMLMediaElement.prototype.canPlayType = function (type) {
            return /opus/i.test(type) ? '' : canPlayType.call(this, type);
          };
        });
      }
      const page = await context.newPage();
      await page.goto(url, {waitUntil: 'load'});
      await page.evaluate(() => document.fonts.ready);
      assert.equal(await page.evaluate(() => matchMedia('(pointer: coarse)').matches), coarse, 'the pointer type');
      return await page.evaluate(() => {
        const titles = [...document.querySelectorAll('div.example[data-audio] > .example-title')];
        const plain = document.createElement('div');
        plain.className = 'example-title';
        plain.textContent = 'Example 1.1.';
        titles[0].parentNode.parentNode.insertBefore(plain, titles[0].parentNode);
        const line = plain.getBoundingClientRect().height;
        plain.remove();
        return {
          heights: titles.map(title => Math.round(title.getBoundingClientRect().height * 100) / 100),
          buttons: titles.reduce((count, title) => count + title.querySelectorAll('button').length, 0),
          line: Math.round(line * 100) / 100,
        };
      });
    } finally {
      await context.close();
    }
  };
  const name = browser.browserType().name();
  for (const coarse of [false, true]) {
    const label = coarse ? 'phone' : 'desktop';
    const loaded = await measure({coarse, script: true, opus: true});
    const blocked = await measure({coarse, script: false, opus: true});
    const without = await measure({coarse, script: true, opus: false});
    // Each title has the same height before and after its button comes.
    // Long titles can wrap on a phone, so compare title by title.
    assert(loaded.buttons > 0, `${label}: no example buttons`);
    assert.equal(blocked.buttons, 0);
    assert.deepEqual(blocked.heights, loaded.heights, `${label}: the button changes the title height`);
    // The first title is one short line. Without Ogg Opus it has the
    // height of a plain title line, and no title is taller than before.
    assert.equal(without.buttons, 0, `${label}: a browser without Ogg Opus got example buttons`);
    assert.equal(without.heights[0], without.line, `${label}: a title without a button keeps room for one`);
    assert(loaded.heights[0] > without.line, `${label}: the title does not keep room for the button`);
    assert(without.heights.every((height, index) => height <= loaded.heights[index]), `${label}: a title grew without Ogg Opus`);
    console.log(`${name} ${label}: ${loaded.heights.length} recorded titles keep their height when the button comes ` +
      `(first ${loaded.heights[0]}px); without Ogg Opus the first is ${without.heights[0]}px, a plain line`);
  }
}

async function wordCards(browser, root, output) {
  const url = new URL('chapter-word-card-test.html', root).href;
  const page = await browser.newPage({serviceWorkers: 'block', viewport: {width: 1100, height: 800}});
  try {
    await watchPlayback(page);
    const requests = watchMedia(page);
    await page.goto(url, {waitUntil: 'load'});
    await runningText(page, url);
    const klama = page.locator('a.glossterm[href$="#valsi-klama"]').first();
    await keyboardFocus(page, klama);
    const card = dialog(page);
    await card.waitFor();
    assert.equal(await card.getAttribute('aria-label'), 'klama: glossary entry');
    const head = await card.evaluate(node => {
      const head = node.firstElementChild;
      return {
        className: head.className, word: head.firstElementChild.outerHTML,
        buttons: [...head.querySelectorAll('button')].map(button => [button.getAttribute('aria-label'), button.title, button.lang]),
        bold: getComputedStyle(head.firstElementChild).fontWeight,
        next: head.nextElementSibling?.localName,
      };
    });
    assert.equal(head.className, 'word-card-head');
    assert.equal(head.word, '<b lang="jbo">klama</b>');
    assert(Number(head.bold) >= 600, 'the headword is not bold');
    assert.deepEqual(head.buttons, [['Listen to klama', 'Listen to klama', 'en']]);
    assert.equal(head.next, 'p', 'the definition does not follow the head line');
    const listen = card.getByRole('button', {name: 'Listen to klama', exact: true});
    assert.equal(await listen.count(), 1);
    await frames(page);
    assert.deepEqual(requests, [], 'opening a card requested a recording');
    console.log('The klama card has a head line with the headword and "Listen to klama", and requested no recording');

    // One Tab from the word reaches the button. The card stays open.
    await page.keyboard.press('Tab');
    assert(await focused(listen), 'Tab from the word did not reach the card button');
    await page.waitForTimeout(400);
    assert.equal(await card.count(), 1, 'the card closed after Tab');
    const playIndex = await page.evaluate(() => window.__cllPlays.length);
    await page.keyboard.press('Enter');
    assert.equal(await listen.getAttribute('aria-pressed'), 'true');
    await requested(page, requests, '/vreji/klama.mp3', 'the press did not request klama.mp3');
    await page.waitForFunction(node => node.getAttribute('aria-pressed') === 'false' || node.getAttribute('aria-disabled') === 'true',
      await listen.elementHandle(), {timeout: 30000});
    assert.equal(await listen.getAttribute('aria-disabled'), null, 'the word recording did not play');
    await playedToEnd(page, playIndex, 'Word card klama');
    assert.equal(await card.count(), 1, 'the card closed while its recording played');
    console.log('One Tab reaches the card button, Enter plays the word, and the card stays open');
    await page.keyboard.press('Escape');
    await card.waitFor({state: 'detached'});
    assert(await focused(klama), 'Escape did not return focus to the word');

    await checkRings(page, async () => {
      await keyboardFocus(page, klama);
      await card.waitFor();
      return listen;
    }, 'Card button', 'var(--word-card-link)', output, 'card');
    await page.keyboard.press('Escape');

    // A word without a recording gets the head line alone.
    const cmevla = page.locator('a.glossterm[href$="#valsi-cmevla"]').first();
    await keyboardFocus(page, cmevla);
    await card.waitFor();
    assert.equal(await card.getAttribute('aria-label'), 'cmevla: glossary entry');
    assert.deepEqual(await card.evaluate(node => [node.firstElementChild.className, node.firstElementChild.textContent,
      node.querySelectorAll('button').length]), ['word-card-head', 'cmevla', 0]);
    console.log('The cmevla card has the head line without a button');
    await page.keyboard.press('Escape');

    // The mouse can reach the button, and a click keeps the card open. A word
    // that has keyboard focus keeps hover cards closed, so clear the focus.
    await page.evaluate(() => document.activeElement.blur());
    await page.mouse.move(2, 2);
    await klama.hover();
    await card.waitFor();
    await checkHover(page, listen, 'Word card button');
    await listen.click();
    assert.equal(await listen.getAttribute('aria-pressed'), 'true');
    await page.waitForTimeout(400);
    assert.equal(await card.count(), 1, 'the card closed after a click on its button');
    await listen.click();
    console.log('A mouse click on the card button plays the word and keeps the card open');
  } finally {
    await page.close();
  }

  // A failed load in a card keeps the focus on the button and the card open.
  const offline = await browser.newPage({serviceWorkers: 'block', viewport: {width: 1100, height: 800}});
  try {
    const requests = watchMedia(offline);
    await offline.route('**/assets/media/vreji/klama.mp3', route => route.abort('internetdisconnected'));
    await offline.goto(url, {waitUntil: 'load'});
    const klama = offline.locator('a.glossterm[href$="#valsi-klama"]').first();
    await keyboardFocus(offline, klama);
    const card = dialog(offline);
    await card.waitFor();
    const listen = card.getByRole('button', {name: 'Listen to klama', exact: true});
    await offline.keyboard.press('Tab');
    assert(await focused(listen), 'Tab from the word did not reach the card button');
    await offline.keyboard.press('Enter');
    await unavailable(offline, listen);
    await failedInk(offline, listen, 'Card button');
    await offline.waitForTimeout(400);
    assert.equal(await card.count(), 1, 'the card closed after the failed load');
    assert(await focused(listen), 'the card button lost focus after the failed load');
    const tries = requests.length;
    await offline.keyboard.press('Enter');
    await offline.waitForTimeout(400);
    assert.equal(requests.length, tries, 'a press on an unavailable button requested the recording');
    assert(await focused(listen), 'a press on an unavailable button moved focus');
    assert.equal(await card.count(), 1, 'a press on an unavailable button closed the card');
    console.log('A failed load in a card leaves the card open and the focus on its button, and a press does nothing');
  } finally {
    await offline.close();
  }

  // Touch: a tap on the word opens the card, a tap on the button plays it.
  const context = await browser.newContext({serviceWorkers: 'block', hasTouch: true, isMobile: browser.browserType().name() !== 'firefox',
    viewport: {width: 390, height: 844}});
  try {
    const page = await context.newPage();
    await watchPlayback(page);
    const requests = watchMedia(page);
    await page.goto(url, {waitUntil: 'load'});
    const klama = page.locator('a.glossterm[href$="#valsi-klama"]').first();
    await klama.scrollIntoViewIfNeeded();
    await klama.tap();
    const card = dialog(page);
    await card.waitFor();
    const listen = card.getByRole('button', {name: 'Listen to klama', exact: true});
    const rest = await buttonLook(listen);
    const size = await listen.boundingBox();
    assert(size.width >= 35 && size.height >= 35, `the touch target is ${size.width} × ${size.height}`);

    // A tap on the definition just below the button. A mobile browser can
    // move the click onto the button. The card cancels that click, and the
    // button must respect the cancel: no recording and no pressed state.
    const below = {x: size.x + size.width / 2, y: size.y + size.height + 9};
    const hit = await page.evaluate(({x, y}) => {
      const node = document.elementFromPoint(x, y);
      return {name: node?.localName, card: Boolean(node?.closest('#cll-word-card')), paragraph: Boolean(node?.closest('#cll-word-card p'))};
    }, below);
    assert(hit.paragraph, `the point below the button hits ${hit.name}, not the definition`);
    await listen.evaluate(node => {
      window.listenClicks = [];
      node.addEventListener('click', event => window.listenClicks.push(event.defaultPrevented), true);
    });
    await page.touchscreen.tap(below.x, below.y);
    await page.waitForTimeout(500);
    const moved = await page.evaluate(() => window.listenClicks);
    assert.deepEqual(requests, [], 'a tap on the definition requested a recording');
    assert.equal(await listen.getAttribute('aria-pressed'), 'false', 'a tap on the definition pressed the button');
    assert.equal(await card.count(), 1, 'a tap on the definition closed the card');
    console.log(`A tap on the definition below the card button plays nothing (${moved.length ?
      `the browser moved the click onto the button, and the card canceled it: ${moved}` : 'the browser kept the click on the definition'})`);

    await touchRestAfterPlay(page, listen, 'Word card button', rest);
    assert.equal(await card.count(), 1, 'the card closed after a tap on its button');
    assert.equal(new URL(page.url()).hash, '', 'the tap followed the word link');
    if (output) await page.screenshot({path: path.join(output, 'card-touch.png')});
    console.log('A tap on the card button plays the word, keeps the card open, and returns to rest colour after end and stop');
  } finally {
    await context.close();
  }
}

async function glossary(browser, root) {
  const page = await browser.newPage({serviceWorkers: 'block'});
  try {
    const requests = watchMedia(page);
    await page.goto(new URL('go01.html#valsi-klama', root).href, {waitUntil: 'load'});
    assert.deepEqual(requests, [], 'the glossary requested a recording at load');
    const button = page.locator('#valsi-klama').getByRole('button', {name: 'Listen to klama', exact: true});
    assert.equal(await button.count(), 1);
    assert.equal(await button.getAttribute('lang'), 'en');
    assert.equal(await button.getAttribute('title'), 'Listen to klama');
    const line = await button.evaluate(node => {
      const word = node.parentElement.firstChild;
      const range = document.createRange();
      range.selectNodeContents(word);
      const text = range.getBoundingClientRect();
      const box = node.getBoundingClientRect();
      return {sameLine: box.top < text.bottom && box.bottom > text.top, after: box.left >= text.right - 0.5};
    });
    assert(line.sameLine && line.after, 'the glossary button is not after the headword on its line');
    assert.equal(await page.locator('#valsi-cmevla button').count(), 0, 'a word without a recording has a button');
    assert.equal(await page.locator('.guibutton').count(), 0, 'a marker remains');
    await page.mouse.move(2, 2);
    await checkHover(page, button, 'Glossary button');
    await button.click();
    assert.equal(await button.getAttribute('aria-pressed'), 'true');
    await requested(page, requests, '/vreji/klama.mp3', 'the glossary press did not request klama.mp3');
    await checkRings(page, () => button, 'Glossary button', 'var(--cll-link, #0b486b)', null, 'glossary');
    console.log('The glossary entry of klama has "Listen to klama" after its headword, and cmevla has no button');

    // A recording that does not load disables its button.
    await page.route('**/assets/media/vreji/bapli.mp3', route => route.abort('internetdisconnected'));
    const lost = page.locator('#valsi-bapli').getByRole('button', {name: 'Listen to bapli', exact: true});
    // WebKit reports an empty box for the first entry of a glossary column,
    // which Playwright treats as hidden, so press the button from the keyboard.
    await tabTo(page, lost);
    await page.keyboard.press('Enter');
    await unavailable(page, lost);
    await failedInk(page, lost, 'Glossary button');
    console.log('A recording that does not load disables its button with the tooltip "Recording not available", and the button keeps focus');
  } finally {
    await page.close();
  }

  // Touch: after the recording ends and after a stop tap, the glossary button returns to its rest colour.
  const touchContext = await browser.newContext({serviceWorkers: 'block', hasTouch: true,
    isMobile: browser.browserType().name() !== 'firefox', viewport: {width: 390, height: 844}});
  try {
    const touchPage = await touchContext.newPage();
    await watchPlayback(touchPage);
    await touchPage.goto(new URL('go01.html#valsi-klama', root).href, {waitUntil: 'load'});
    const touchButton = touchPage.locator('#valsi-klama').getByRole('button', {name: 'Listen to klama', exact: true});
    await touchRestAfterPlay(touchPage, touchButton, 'Glossary button');
    console.log('Glossary button (touch): returns to rest colour after the recording ends and after a stop tap');
  } finally {
    await touchContext.close();
  }
}

async function singlePage(browser, single) {
  const page = await browser.newPage({serviceWorkers: 'block'});
  try {
    const requests = watchMedia(page);
    await page.goto(single, {waitUntil: 'load'});
    assert.equal(await page.locator('button.cll-tool, button.tutci').count(), 0, 'the one-page form has listen buttons');
    assert.equal(await page.locator('[data-audio]').count(), 0, 'the one-page form has recording marks');
    const klama = page.locator('a.glossterm[href$="#valsi-klama"]').first();
    // Scroll first: a scroll after the focus would close the pending card.
    await klama.scrollIntoViewIfNeeded();
    await frames(page);
    await keyboardFocus(page, klama);
    const card = dialog(page);
    await card.waitFor();
    assert.deepEqual(await card.evaluate(node => [node.firstElementChild.className, node.firstElementChild.textContent,
      node.querySelectorAll('button').length]), ['word-card-head', 'klama', 0]);
    assert.deepEqual(requests, []);
    console.log('The one-page form has no listen buttons, and its cards have the head line alone');
  } finally {
    await page.close();
  }
}

if (require.main === module) {
  const [engine, sections, single, output] = process.argv.slice(2);
  (async () => {
    assert(['chromium', 'firefox', 'webkit'].includes(engine) && sections && single,
      'Usage: browser-listen.cjs ENGINE SECTIONS_ROOT_URL SINGLE_INDEX_URL [OUTPUT]');
    const root = sections.endsWith('/') ? sections : sections + '/';
    if (output) fs.mkdirSync(path.join(output, engine), {recursive: true});
    const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
    // Headless browsers block sound without a press, but these presses are real.
    const browser = await playwright[engine].launch();
    console.log(engine, browser.version());
    try {
      await examples(browser, root, output && path.join(output, engine));
      await titleLines(browser, root);
      await wordCards(browser, root, output && path.join(output, engine));
      await glossary(browser, root);
      await singlePage(browser, single);
    } finally {
      await browser.close();
    }
  })().catch(error => {
    console.error(error);
    process.exitCode = 1;
  });
}
