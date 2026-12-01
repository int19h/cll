// Playwright regression checks against a served HTML book.
// Pass the single-page and section-edition roots after the engine name.
// PLAYWRIGHT_CORE can point to a local playwright-core installation.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const dialog = page => page.getByRole('dialog');
const closed = page => dialog(page).waitFor({state: 'detached'});
const focused = element => element.evaluate(node => document.activeElement === node);

async function fixture(page, id, slug, style, word = slug) {
  await page.evaluate(({id, slug, style, word}) => {
    const original = [...document.querySelectorAll('a.glossterm')].find(a => a.hash === '#valsi-klama');
    const href = new URL(original.href);
    href.hash = '#valsi-' + slug;
    const link = document.createElement('a');
    link.className = 'glossterm';
    link.href = href;
    link.textContent = word;
    link.id = id;
    link.style.cssText = 'position:fixed;z-index:4;' + style;
    // Real book links live inside a Lojban phrase.
    const phrase = document.createElement('em');
    phrase.lang = 'jbo';
    phrase.append(link);
    document.body.append(phrase);
  }, {id, slug, style, word});
  return page.locator('#' + id);
}

async function keyboardFocus(page, trigger) {
  await page.keyboard.press('Shift');
  await trigger.evaluate(link => {
    link.blur();
    link.focus({preventScroll: true});
  });
}

async function atKeyboard(page, trigger) {
  await keyboardFocus(page, trigger);
  await dialog(page).waitFor();
}

async function placement(page, save) {
  for (const width of [390, 1440]) {
    for (const height of [300, 900]) {
      await page.setViewportSize({width, height});
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      for (const [vertical, horizontal] of [['top', 'left'], ['top', 'right'], ['bottom', 'left'], ['bottom', 'right']]) {
        const id = 'corner';
        const inset = height === 300 ? 45 : 1;
        const trigger = await fixture(page, id, 'klama', `${vertical}:${inset}px;${horizontal}:1px`);
        if (width === 390) await trigger.tap();
        else {
          await page.mouse.move(width / 2, height / 2);
          await trigger.hover();
        }
        await dialog(page).waitFor().catch(cause => {
          throw new Error(`Card did not open at ${width} × ${height}, ${vertical} ${horizontal}`, {cause});
        });
        const card = await dialog(page).boundingBox();
        const link = await trigger.boundingBox();
        const viewport = await page.evaluate(() => document.documentElement.clientWidth);
        const margin = width === 390 ? 16 : 8;
        assert(card.x >= margin - 0.5 && card.x + card.width <= viewport - margin + 0.5, JSON.stringify(card));
        assert(card.y >= 7.5 && card.y + card.height <= height - 7.5, JSON.stringify(card));
        const room = vertical === 'top' ? height - 8 - (link.y + link.height + 6) : link.y - 6 - 8;
        const gap = vertical === 'top' ? card.y - link.y - link.height : link.y - card.y - card.height;
        assert(Math.abs(gap - 6) < 0.51 && card.height <= room + 0.5, JSON.stringify({link, card, gap, room}));
        if (height === 300) {
          const innerScroll = await dialog(page).evaluate(card => {
            card.scrollTop = card.scrollHeight;
            return card.scrollTop;
          });
          assert(innerScroll > 0, 'short card must scroll internally');
          assert(await dialog(page).isVisible());
          await dialog(page).evaluate(card => { card.scrollTop = 0; });
          if (horizontal === 'right') await save(page, `short-${width}-${vertical}`);
        }
        await page.keyboard.press('Escape');
        await closed(page);
        await trigger.evaluate(link => link.parentElement.remove());
      }
    }
  }
}

async function keyboardAndLanguage(page, save, snapshots) {
  const trigger = await fixture(page, 'card-first', 'klama', 'top:25px;left:8px');
  const other = await fixture(page, 'card-other', 'kihu', 'top:25px;right:8px', "ki'u");
  const gloss = await fixture(page, 'card-gloss', 'zihevla', 'top:55px;right:8px', "zi'evla");
  const dialect = await fixture(page, 'card-dialect', 'tcekitaujau', 'top:85px;right:8px');
  const homograph = await fixture(page, 'card-homograph', 'gasnu', 'top:115px;right:8px');
  const cardsData = '**/words-data.js';
  let resume;
  const delayed = new Promise(resolve => { resume = resolve; });
  await page.route(cardsData, async route => {
    await delayed;
    await route.continue();
  });
  const pending = page.waitForRequest(cardsData);
  await other.hover();
  await pending;
  await keyboardFocus(page, trigger);
  await page.mouse.move(2, 2);
  await other.hover();
  await page.waitForTimeout(360);
  assert.equal(await dialog(page).count(), 0, 'data request was not held');
  resume();
  await dialog(page).waitFor();
  await page.unroute(cardsData);

  const card = dialog(page);
  assert.equal(await card.getAttribute('aria-label'), 'klama: glossary entry');
  await page.mouse.move(2, 2);
  await other.hover();
  await page.waitForTimeout(360);
  assert(await focused(trigger));
  assert.equal(await card.getAttribute('aria-label'), 'klama: glossary entry');
  const toggle = card.getByRole('button', {name: 'Show all notes'});
  const footer = card.getByRole('link', {name: 'Open in the glossary'});
  await page.keyboard.press('Tab');
  assert(await focused(toggle));
  const original = await card.ariaSnapshot();
  assert.equal(await toggle.getAttribute('aria-expanded'), 'false');
  let cursor = -1;
  for (const text of ['cadzu', 'marce', 'pluta', 'bevri', 'farlu', 'limna', 'vitke']) {
    cursor = original.indexOf(text, cursor + 1);
    assert(cursor !== -1, `collapsed notes lost ${text}:\n${original}`);
  }
  const available = await card.locator('.word-card-note-text a[href]').count();
  const references = await card.locator('.word-card-note-text a').count();
  assert(available > 0 && references > available);
  assert.equal(await card.locator('[aria-hidden]').count(), 0);
  await page.keyboard.press('Space');
  const expanded = await card.ariaSnapshot();
  assert.equal(await card.locator('.word-card-note-text a[href]').count(), references);
  assert(expanded.includes('Show fewer notes') && expanded.includes('vitke'));
  snapshots(original, expanded);
  const languages = await card.evaluate(root => [...root.querySelectorAll('*')].map(node => ({
    own: node.getAttribute('lang'), effective: node.closest('[lang]')?.lang,
    isLojban: Boolean(node.closest(`.word-card-headword, .word-card-definition .foreignphrase,
      .word-card-meta em, .word-card-note-text a, .word-card-note-text em`)) ||
      (!node.childElementCount && node.textContent.trim() === 'rafsi'),
    tag: node.nodeName,
  })));
  const lang = await page.locator('html').getAttribute('lang');
  assert.equal(await card.getAttribute('lang'), lang);
  assert(languages.some(node => node.own === 'jbo'));
  for (const node of languages) assert.equal(node.effective, node.isLojban ? 'jbo' : lang, JSON.stringify(node));
  await save(page, 'language-and-focus');
  await other.hover();
  await page.waitForTimeout(360);
  assert(await focused(card.getByRole('button', {name: 'Show fewer notes'})));
  assert.equal(await card.getAttribute('aria-label'), 'klama: glossary entry');
  await footer.focus();
  await page.keyboard.press('Escape');
  await closed(page);
  assert(await focused(trigger));

  for (const [name, action] of Object.entries({
    scroll: () => page.evaluate(() => window.scrollBy(0, 50)),
    'outside tap': () => page.touchscreen.tap(2, 2),
    'outside click': () => page.mouse.click(2, 2),
    'tap without click': () => page.evaluate(() => {
      const target = document.elementFromPoint(2, 2);
      const options = {bubbles: true, pointerId: 10, pointerType: 'touch'};
      target.dispatchEvent(new PointerEvent('pointerdown', options));
      target.dispatchEvent(new PointerEvent('pointerup', options));
    }),
  })) {
    await atKeyboard(page, trigger);
    await footer.focus();
    assert(await focused(footer));
    await action();
    await closed(page).catch(cause => { throw new Error(`Card stayed open after ${name}`, {cause}); });
    assert(await focused(trigger), `Closing after ${name} did not return focus`);
  }

  await atKeyboard(page, trigger);
  await footer.focus();
  await page.keyboard.press('Tab');
  await page.getByRole('dialog', {name: 'klama: glossary entry'}).waitFor({state: 'detached'});
  assert(await focused(other), 'Tab did not keep the reader on the next word');
  await dialog(page).waitFor();
  assert.equal(await card.getAttribute('aria-label'), "ki'u: glossary entry");
  for (const selector of ['.word-card-definition', '.word-card-glosses', '.word-card-footer']) {
    assert.equal(await card.locator(selector).evaluate(node => node.closest('[lang]').lang), lang);
  }
  assert.equal(await card.locator('.word-card-notes').count(), 0);
  assert.deepEqual((await card.locator('.word-card-meta [lang=jbo]').allTextContents()).map(text => text.trim()),
                   ["selma'o", 'BAI']);
  await page.keyboard.press('Escape');
  for (const [word, text] of [
    [gloss, "free word; fu'ivla; morphologically fu'ivla"],
    [dialect, 'ce ki tau jau'],
    [homograph, 'bring about; do'],
  ]) {
    await atKeyboard(page, word);
    const glossText = card.locator('.word-card-glosses > span:last-child');
    assert.equal(await glossText.textContent(), text);
    assert.equal(await glossText.locator('*').count(), 0, 'gloss must be plain text');
    assert.equal(await glossText.evaluate(node => node.closest('[lang]').lang), lang);
    if (word === dialect) {
      assert.equal(await card.locator('.word-card-meta [lang]').count(), 0);
      const noteLanguages = await card.locator('.word-card-note-text [lang=jbo]').allTextContents();
      assert(noteLanguages.includes("jo'au") && !noteLanguages.includes('tcekitaujau'));
    }
    await page.keyboard.press('Escape');
    await closed(page);
  }

  const activationUrl = page.url();
  const tapHandled = await trigger.evaluate(async link => {
    link.dispatchEvent(new PointerEvent('pointerover', {bubbles: true, pointerType: 'mouse'}));
    const touch = {bubbles: true, pointerId: 20, pointerType: 'touch'};
    const target = link.parentElement;
    target.dispatchEvent(new PointerEvent('pointerdown', touch));
    target.dispatchEvent(new PointerEvent('pointerup', touch));
    // WebKit can send a mouse-typed click after the touch has ended.
    await new Promise(resolve => setTimeout(resolve, 100));
    return !link.dispatchEvent(new PointerEvent('click', {
      bubbles: true, pointerType: 'mouse', cancelable: true, detail: 1,
    }));
  });
  assert(tapHandled, 'a delayed click retargeted from outside the link did not open the first tap');
  await card.waitFor();
  assert.equal(page.url(), activationUrl);
  await other.hover();
  await page.waitForTimeout(360);
  assert.equal(await card.getAttribute('aria-label'), 'klama: glossary entry');
  await page.keyboard.press('Escape');
  await closed(page);

  await page.mouse.move(2, 2);
  await trigger.hover();
  await card.waitFor();
  await trigger.tap();
  await card.waitFor();
  assert.equal(page.url(), activationUrl);
  assert((await footer.boundingBox()).height >= 43.5, 'the visible hover card did not switch to touch');
  await page.mouse.click(2, 2);
  await closed(page);
  await trigger.hover();
  await card.waitFor();
  await keyboardFocus(page, trigger);
  await other.hover();
  await page.waitForTimeout(360);
  assert(await focused(trigger));
  assert.equal(await card.getAttribute('aria-label'), 'klama: glossary entry');
  await page.keyboard.press('Escape');
  await closed(page);
  for (const link of [trigger, other, gloss, dialect, homograph]) await link.evaluate(node => node.parentElement.remove());
}

async function cardTextBounds(content, phrase) {
  return content.evaluate((root, phrase) => {
    const textNodes = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    while (textNodes.nextNode()) {
      const text = textNodes.currentNode;
      const offset = text.data.indexOf(phrase);
      if (offset !== -1) {
        const range = document.createRange();
        range.setStart(text, offset);
        range.setEnd(text, offset + phrase.length);
        const {left, right, top, height} = range.getBoundingClientRect();
        return {left, right, y: top + height / 2};
      }
    }
    throw new Error('No card text matching ' + phrase);
  }, phrase);
}

async function insideInteractions(page, layout) {
  const paragraph = page.locator('p').filter({hasText: 'Some BAI cmavo make sense with as well as without a SE cmavo.'}).first();
  const trigger = paragraph.locator('a.glossterm[href$="#valsi-klama"]').first();
  await trigger.evaluate(link => {
    link.scrollIntoView({block: 'center'});
    const outside = document.createElement('button');
    outside.id = 'card-interaction-outside';
    outside.textContent = 'Next control';
    outside.style.cssText = 'position:fixed;left:2px;bottom:2px';
    link.after(outside);
  });
  const outsideControl = page.locator('#card-interaction-outside');
  await page.evaluate(() => {
    // Observe an actual link click without leaving the fixture page.
    const fixture = new AbortController();
    window.cardInteractionFixture = fixture;
    window.cardContextMenu = 0;
    document.addEventListener('click', event => {
      if (event.target.closest('.word-card a')) event.preventDefault();
    }, {capture: true, signal: fixture.signal});
    document.addEventListener('contextmenu', event => {
      if (event.target.closest('.word-card')) {
        window.cardContextMenu++;
        event.preventDefault();
      }
    }, {signal: fixture.signal});
  });

  const card = dialog(page);
  const definition = card.locator('.word-card-definition');
  const open = async () => {
    await atKeyboard(page, trigger);
    assert(await focused(trigger));
  };
  const check = async label => {
    assert(await card.isVisible(), 'the card closed during ' + label);
    assert.equal(await trigger.getAttribute('aria-expanded'), 'true');
  };
  const escape = async () => {
    await page.keyboard.press('Escape');
    await closed(page);
    assert(await focused(trigger));
  };
  const clickText = async (content, phrase) => {
    const {left, right, y} = await cardTextBounds(content, phrase);
    await page.mouse.click((left + right) / 2, y);
  };

  try {
    const clicks = {
      headword: () => card.locator('.word-card-headword').click(),
      metadata: () => card.locator('.word-card-meta').click(),
      definition: () => clickText(definition, 'comes/goes'),
      MathML: () => definition.locator('math').first().click(),
      glosses: () => clickText(card.locator('.word-card-glosses'), 'come'),
      note: () => clickText(card.locator('.word-card-note-text'), 'Also travels'),
      'note reference': () => card.locator('.word-card-note-text a[href]').first().click(),
      'notes button': () => card.getByRole('button', {name: 'Show all notes'}).click(),
      'footer link': () => card.getByRole('link', {name: 'Open in the glossary'}).click(),
      'example count': () => card.locator('.word-card-footer > span').click(),
      padding: async () => {
        const box = await card.boundingBox();
        await page.mouse.click(box.x + 4, box.y + 5);
      },
    };
    for (const [part, click] of Object.entries(clicks)) {
      await open();
      await click();
      await check(part);
      if (part === 'notes button') {
        assert.equal(await card.getByRole('button', {name: 'Show fewer notes'}).getAttribute('aria-expanded'), 'true');
      }
      await escape();
    }

    await open();
    const {left, right, y} = await cardTextBounds(definition, 'comes/goes to');
    await page.mouse.move(left + 0.1, y);
    await page.mouse.down();
    await check('drag start');
    await page.mouse.move(right - 0.1, y, {steps: 12});
    await page.mouse.up();
    await check('selection');
    const selection = await definition.evaluate(node => {
      const selection = document.getSelection();
      return {
        text: selection.toString(),
        inside: node.contains(selection.anchorNode) && node.contains(selection.focusNode),
      };
    });
    assert(selection.inside && selection.text.includes('comes/goes'), JSON.stringify(selection));
    await page.mouse.move(2, 2);
    await page.waitForTimeout(300);
    await check('moving the pointer after selection');
    await definition.evaluate(() => document.getSelection().removeAllRanges());
    await closed(page);

    await open();
    const start = await cardTextBounds(definition, 'comes/goes');
    const box = await card.boundingBox();
    const viewport = await page.evaluate(() => document.documentElement.clientWidth);
    const outside = box.x + box.width + 12 < viewport ? box.x + box.width + 12 : box.x - 12;
    await page.mouse.move(start.left + 0.1, start.y);
    await page.mouse.down();
    await page.mouse.move(outside, start.y, {steps: 12});
    await page.waitForTimeout(300);
    await check('drag beyond the card');
    await page.mouse.up();
    await check('release outside after dragging from the card');
    await escape();

    await open();
    const menu = await cardTextBounds(definition, 'comes/goes');
    await page.mouse.click((menu.left + menu.right) / 2, menu.y, {button: 'right'});
    await page.waitForFunction(() => window.cardContextMenu === 1);
    await check('context menu');
    await card.getByRole('link', {name: 'Open in the glossary'}).focus();
    await page.keyboard.press('Tab');
    await closed(page);
    assert(await focused(outsideControl), 'outside Tab should keep its new focus');

    await open();
    await trigger.evaluate(link => {
      const definition = document.querySelector('.word-card-definition');
      definition.dispatchEvent(new MouseEvent('mousedown', {bubbles: true}));
      link.blur();
    });
    await check('compatibility mousedown and neutral blur');
    await escape();

    await open();
    await trigger.evaluate(link => {
      const definition = document.querySelector('.word-card-definition');
      const touch = {bubbles: true, pointerId: 20, pointerType: 'touch'};
      definition.dispatchEvent(new PointerEvent('pointerdown', touch));
      link.blur();
      definition.dispatchEvent(new PointerEvent('pointercancel', touch));
    });
    await check('canceled touch inside the card');
    await escape();
    console.log(layout, 'inside-card interaction passed', Object.keys(clicks), 'selection', selection.text);
  } finally {
    await outsideControl.evaluate(control => {
      window.cardInteractionFixture.abort();
      control.remove();
    });
  }
}

async function tapAtWordEdge(page, engine, layout) {
  await page.setViewportSize({width: 1365, height: 900});
  const paragraph = page.locator('p').filter({hasText: 'Some BAI cmavo make sense with as well as without a SE cmavo.'}).first();
  const word = paragraph.locator('a.glossterm[href$="#valsi-klama"]').first();
  await word.evaluate(link => link.scrollIntoView({block: 'center'}));
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const bounds = await word.boundingBox();
  const edge = {x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height + 1};
  const url = page.url();
  const hit = await page.evaluate(({x, y}) => {
    window.cardTapTrace = [];
    for (const type of ['pointerdown', 'pointerup', 'click']) {
      document.addEventListener(type, event => {
        window.cardTapTrace.push({
          type, word: event.target.closest?.('a.glossterm')?.hash,
          hit: document.elementFromPoint(event.clientX, event.clientY)?.closest('a.glossterm')?.hash,
          pointer: event.pointerType, prevented: event.defaultPrevented,
        });
      }, {once: true});
    }
    return document.elementFromPoint(x, y)?.closest('a.glossterm')?.hash;
  }, edge);
  assert.equal(hit, undefined, 'the edge probe started inside a glossary word');
  await page.touchscreen.tap(edge.x, edge.y);
  await page.waitForTimeout(400);
  assert.equal(page.url(), url, 'the first edge tap navigated');
  const trace = await page.evaluate(() => window.cardTapTrace);
  console.log(layout, 'native word-edge tap', edge, JSON.stringify(trace));
  assert.equal(trace[0]?.pointer, 'touch');
  const click = trace.find(event => event.type === 'click');
  if (click?.word) {
    assert(click.prevented, JSON.stringify(trace));
    assert.equal(await dialog(page).getAttribute('aria-label'), 'klama: glossary entry');
    await page.keyboard.press('Escape');
    await closed(page);
  } else {
    assert.equal(await dialog(page).count(), 0);
  }
  if (engine === 'webkit' && layout === 'sections') {
    assert.equal(trace[0].word, undefined, 'WebKit initially hit the link');
    assert.equal(click?.word, '#valsi-klama', 'WebKit did not retarget the test tap');
  }
}

async function retargetedTaps(browser, url) {
  const contextOptions = {
    viewport: {width: 1365, height: 900}, hasTouch: true, serviceWorkers: 'block',
  };
  const context = await browser.newContext(contextOptions);
  const page = await context.newPage();
  page.setDefaultTimeout(10000);
  const address = new URL('section-BAI.html', url).href;
  // Keep native navigation enabled while isolating it from glossary audio.
  const glossaryPage = route => route.fulfill({
    contentType: 'text/html', body: '<title>Glossary navigation</title>',
  });
  await page.route('**/go01.html', glossaryPage);
  await page.addInitScript(() => {
    window.tapTrace = [];
    for (const type of ['pointerdown', 'pointerup', 'click']) {
      window.addEventListener(type, event => {
        const action = event.target.closest?.('a[href], button');
        const hit = document.elementFromPoint(event.clientX, event.clientY);
        window.tapTrace.push({
          type, pointer: event.pointerType, x: event.clientX, y: event.clientY,
          control: action?.textContent.trim(),
          get prevented() { return event.defaultPrevented; },
          card: Boolean(event.target.closest?.('.word-card')),
          physicalControl: hit?.closest('a[href], button')?.textContent.trim(),
          physicalCard: Boolean(hit?.closest('.word-card')),
        });
      }, {capture: true});
    }
  });

  const word = page.locator('a.glossterm[href$="#valsi-klama"]').first();
  const card = dialog(page);
  const toggle = card.locator('button');
  const placeWord = async y => {
    await word.evaluate((link, y) => {
      link.scrollIntoView({block: 'center'});
      window.scrollBy(0, link.getBoundingClientRect().top - y);
    }, y);
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  };
  const resetTrace = () => page.evaluate(() => { window.tapTrace = []; });
  const safeTap = async ({x, y, label}) => {
    await resetTrace();
    await page.touchscreen.tap(x, y);
    assert.equal(page.url(), address, `navigation by ${label}`);
    const trace = await page.evaluate(() => window.tapTrace);
    for (const type of ['pointerdown', 'pointerup']) {
      const hit = trace.find(e => e.type === type);
      assert(hit?.physicalCard && !hit.physicalControl, `${label}: ${JSON.stringify(trace)}`);
    }
    const click = trace.find(e => e.type === 'click');
    if (click?.control) assert(click.prevented, `${label}: ${JSON.stringify(trace)}`);
    return click?.control;
  };

  try {
    await page.goto(address);
    await page.evaluate(() => document.fonts.ready);
    for (const [side, y] of [['above', 715], ['below', 165]]) {
      await placeWord(y);
      await atKeyboard(page, word);
      assert.equal(await card.evaluate(node => node.getBoundingClientRect().bottom <
        node.previousElementSibling.getBoundingClientRect().top), side === 'above');

      const edgePoints = async (includeControls) => card.evaluate((root, includeControls) => {
        const box = root.getBoundingClientRect();
        const trigger = root.previousElementSibling;
        const controls = includeControls ? [...root.querySelectorAll('a[href], button')] : [];
        return [trigger, ...controls].flatMap(control => {
          const target = control.getBoundingClientRect();
          const limit = (middle, min, max) => Math.max(min + 4, Math.min(max - 4, middle));
          const cx = limit((target.left + target.right) / 2, box.left, box.right);
          const cy = limit((target.top + target.bottom) / 2, box.top, box.bottom);
          return [1, 2].flatMap(inset => {
            const points = [
              ['top', cx, box.top + inset],
              ['bottom', cx, box.bottom - inset],
              ['left', box.left + inset, cy],
              ['right', box.right - inset, cy],
            ];
            if (control !== trigger) {
              const mx = (target.left + target.right) / 2;
              const my = (target.top + target.bottom) / 2;
              points.push(
                ['control top', mx, target.top - inset],
                ['control bottom', mx, target.bottom + inset],
                ['control left', target.left - inset, my],
                ['control right', target.right + inset, my],
              );
            }
            // The touchscreen drivers send whole-pixel coordinates. Hit-test
            // the same position so a neighboring link is not a padding probe.
            return points.map(([edge, x, y]) => [edge, Math.round(x), Math.round(y)]).filter(([, x, y]) => {
              const hit = document.elementFromPoint(x, y);
              return root.contains(hit) && !hit.closest('a[href], button');
            }).map(([edge, x, y]) => ({x, y, label: `${edge} ${inset}px by ${control.textContent.trim()}`}));
          });
        });
      }, includeControls);

      const adjusted = [];
      const collapsed = await edgePoints(false);
      assert.equal(collapsed.length, 8, 'expected both insets at each outer edge');
      for (const point of collapsed) {
        const hit = await safeTap(point);
        if (hit) adjusted.push([point.label, hit]);
      }
      console.log('native collapsed card edges', side, JSON.stringify(adjusted));
      assert.equal(await toggle.getAttribute('aria-expanded'), 'false');
      // Boundary taps are also harmless after a deliberate first tap has
      // made the trigger eligible for second-tap navigation.
      await word.tap();
      assert.equal(page.url(), address);
      assert(await card.evaluate(node => node.classList.contains('word-card-touch')));
      // Also verify that a valid tap on the same button performs its action.
      await toggle.tap();
      assert.equal(await toggle.getAttribute('aria-expanded'), 'true');
      const expanded = await edgePoints(true);
      for (const name of await card.locator('a[href], button').allTextContents()) {
        for (const inset of [1, 2]) {
          assert(expanded.some(point => point.label.startsWith('control ') &&
            point.label.endsWith(` ${inset}px by ${name.trim()}`)), `missing adjacent tap by ${name}`);
        }
      }
      // Several controls project to the same outer-edge pixel.
      const unique = new Map(expanded.map(point => [`${point.x},${point.y}`, point]));
      for (const point of unique.values()) {
        const hit = await safeTap(point);
        if (hit) adjusted.push([point.label, hit]);
      }
      assert.equal(await toggle.getAttribute('aria-expanded'), 'true');
      assert(await card.isVisible());
      console.log('native card edge taps', side, collapsed.length + unique.size, 'adjusted', JSON.stringify(adjusted));
      await page.keyboard.press('Escape');
      await closed(page);
    }

    await word.tap();
    await card.waitFor();
    // The click may look like a mouse click even after a touch sequence.
    // Force the same retargeting for every kind of activation in every engine.
    const decisions = await card.evaluate(root => {
      const trigger = root.previousElementSibling;
      const controls = [...root.querySelectorAll('a[href], button')];
      const gesture = (start, end, click) => {
        const touch = {bubbles: true, pointerId: 20, pointerType: 'touch'};
        start.dispatchEvent(new PointerEvent('pointerdown', touch));
        end.dispatchEvent(new PointerEvent('pointerup', touch));
        return click.dispatchEvent(new PointerEvent('click', {
          bubbles: true, cancelable: true, detail: 1, pointerType: 'mouse',
        }));
      };
      return [trigger, ...controls].map(control => ({
        control: control.textContent.trim(),
        fromPadding: gesture(root, root, control),
        endsOnPadding: gesture(control, root, control),
        startsOnPadding: gesture(root, control, control),
        fromAnotherControl: gesture(control === trigger ? controls[0] : trigger,
                                   control === trigger ? controls[0] : trigger, control),
      }));
    });
    for (const {control, ...result} of decisions) {
      assert(Object.values(result).every(value => value === false), JSON.stringify({control, result}));
    }
    assert.equal(await toggle.getAttribute('aria-expanded'), 'false');
    assert.equal(page.url(), address);

    // The earlier edge adjustment can open a card, but can never act as the
    // second tap that navigates. Each authentic control tap still works.
    const outside = await word.evaluate(link => {
      const touch = {bubbles: true, pointerId: 23, pointerType: 'touch'};
      const tap = (start, end, target) => {
        start.dispatchEvent(new PointerEvent('pointerdown', touch));
        end.dispatchEvent(new PointerEvent('pointerup', touch));
        return target.dispatchEvent(new PointerEvent('click', {
          bubbles: true, cancelable: true, detail: 1, pointerType: 'mouse',
        }));
      };
      const card = link.nextElementSibling;
      const bookButton = document.createElement('button');
      document.body.append(bookButton);
      let activated = false;
      bookButton.addEventListener('click', () => { activated = true; });
      const buttonClick = tap(card, card, bookButton);
      bookButton.remove();
      return {
        outsideBoth: tap(document.body, document.body, link),
        outsideStart: tap(document.body, link, link),
        outsideEnd: tap(link, document.body, link),
        buttonClick, activated,
      };
    });
    assert(Object.values(outside).every(value => value === false), JSON.stringify(outside));
    assert(await card.isVisible());
    assert.equal(page.url(), address);
    await Promise.all([page.waitForURL('**/go01.html#valsi-klama'), word.tap()]);
    for (const [selector, input] of [
      ['.word-card-note-text a[href]', 'touch'],
      ['.word-card-footer a', 'touch'],
      [null, 'keyboard'],
      ['.word-card-note-text a[href]', 'keyboard'],
      ['.word-card-footer a', 'keyboard'],
    ]) {
      // A glossary navigation ends a case. Start the next one with its own
      // page and data load, as with the held-response tests.
      const fresh = await browser.newContext(contextOptions);
      try {
        const chapter = await fresh.newPage();
        await chapter.route('**/go01.html', glossaryPage);
        await chapter.goto(address);
        await chapter.evaluate(() => document.fonts.ready);
        const trigger = chapter.locator('a.glossterm[href$="#valsi-klama"]').first();
        await trigger.scrollIntoViewIfNeeded();
        await atKeyboard(chapter, trigger);
        const target = selector ? dialog(chapter).locator(selector).first() : trigger;
        const hash = await target.evaluate(link => link.hash.slice(1));
        await Promise.all([
          chapter.waitForURL(`**/go01.html#${hash}`, {waitUntil: 'commit'}),
          input === 'touch' ? target.tap() : target.press('Enter'),
        ]);
      } finally {
        await fresh.close();
      }
    }
    console.log('retargeted pointer sequences passed', decisions.map(({control}) => control));
  } finally {
    await context.close();
  }
}

async function withHeldData(browser, address, check, delay = true) {
  // Give each case an empty document, input state and HTTP cache.
  const page = await browser.newPage({
    viewport: {width: 1440, height: 900}, hasTouch: true, serviceWorkers: 'block',
  });
  const dataUrl = '**/words-data.js';
  let release;
  let complete;
  const held = new Promise(resolve => { release = resolve; });
  const continued = new Promise(resolve => { complete = resolve; });
  if (!delay) release();
  await page.route(dataUrl, async route => {
    await held;
    try {
      await route.continue();
      complete(null);
    } catch (error) {
      complete(error);
    }
  });
  try {
    await page.goto(address);
    await page.evaluate(() => document.fonts.ready);
    assert.equal(await page.evaluate(() => typeof window.CLL_WORDS), 'undefined');
    await check(page, {
      requested: () => page.waitForRequest(dataUrl),
      receive: async () => {
        release();
        assert.ifError(await continued);
        await page.waitForFunction(() => Boolean(window.CLL_WORDS));
      },
    });
  } finally {
    release();
    await page.close();
  }
}

async function expectCard(page, word) {
  const card = dialog(page);
  await card.waitFor();
  assert.equal(await card.getAttribute('aria-label'), word + ': glossary entry');
}

async function pendingTransitions(browser, url) {
  const address = new URL('section-BAI.html', url).href;
  const finishes = {
    show: async () => {},
    focus: (_page, _trigger, other) => other.locator('xpath=following-sibling::button[1]').focus(),
    // Exercise the pending Escape handler without the browser's own
    // Escape behavior interfering with the held network request.
    Escape: async page => {
      const unhandled = await page.evaluate(() => document.activeElement.dispatchEvent(
        new KeyboardEvent('keydown', {key: 'Escape', bubbles: true, cancelable: true})
      ));
      assert.equal(unhandled, false, 'Escape did not dismiss the pending request');
    },
    scroll: page => page.evaluate(() => new Promise(resolve => {
      window.addEventListener('scroll', resolve, {once: true});
      window.scrollBy(0, 60);
    })),
    resize: async page => {
      // Wait for the browser event before releasing the held response.
      await page.evaluate(() => {
        window.cardResize = new Promise(resolve =>
          window.addEventListener('resize', () => resolve(), {once: true}));
      });
      await page.setViewportSize({width: 1400, height: 880});
      await page.evaluate(() => window.cardResize);
    },
    outside: async page => {
      await page.touchscreen.tap(2, 2);
      // The outside release fallback needs time for compatibility click dispatch.
      await page.waitForTimeout(400);
    },
    replace: (page, _trigger, other) => keyboardFocus(page, other),
    touchReplace: (_page, _trigger, other) => other.tap(),
  };
  const starts = {
    keyboard: keyboardFocus,
    pointer: (_page, trigger) => trigger.hover(),
    touch: (_page, trigger) => trigger.tap(),
  };
  for (const [owner, start] of Object.entries(starts)) {
    const actions = {...finishes};
    if (owner === 'pointer') {
      actions.leave = page => page.mouse.move(2, 2);
      actions.pointerReplace = (_page, _trigger, other) => other.hover();
    }
    if (owner === 'touch') {
      actions.cancelGesture = (_page, trigger) => trigger.evaluate(link => {
        link.focus({preventScroll: true});
        const touch = {bubbles: true, pointerId: 20, pointerType: 'touch'};
        document.body.dispatchEvent(new PointerEvent('pointerdown', touch));
        link.blur();
        document.body.dispatchEvent(new PointerEvent('pointercancel', touch));
      });
    }
    for (const [action, finish] of Object.entries(actions)) {
      try {
        await withHeldData(browser, address, async (page, data) => {
          const trigger = await fixture(page, 'pending-first', 'klama', 'top:25px;left:8px');
          const other = await fixture(page, 'pending-other', 'kihu', 'top:25px;right:8px', "ki'u");
          await other.evaluate(node =>
            node.after(Object.assign(document.createElement('button'), {textContent: 'Outside card'})));
          const requested = data.requested();
          await start(page, trigger);
          await requested;
          await finish(page, trigger, other);
          assert.equal(await dialog(page).count(), 0, 'dialog opened while data was held');
          await data.receive();
          if (action === 'show') await expectCard(page, 'klama');
          else if (/replace/i.test(action)) await expectCard(page, "ki'u");
          else {
            // Allow the hover delay to complete on a stale request.
            await page.waitForTimeout(330);
            assert.equal(await dialog(page).count(), 0, 'a canceled request opened a dialog');
            if (action === 'Escape') assert(await focused(trigger));
            if (action === 'focus') {
              await other.hover();
              await page.waitForTimeout(330);
              assert.equal(await dialog(page).count(), 0, 'hover opened a card while focus was elsewhere');
            }
          }
          console.log('pending transition', owner, action, 'passed');
        });
      } catch (cause) {
        throw new Error(`Pending transition failed for ${owner} and ${action}`, {cause});
      }
    }
  }

  // Native focus can scroll a previously offscreen word into view.
  // That reveal should not cancel the new keyboard selection.
  await withHeldData(browser, address, async (page, data) => {
    await page.setViewportSize({width: 1440, height: 300});
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    const deepWord = page.locator('a.glossterm[href$="#valsi-klama"]').last();
    const before = await page.evaluate(() => scrollY);
    const requested = data.requested();
    await deepWord.focus();
    await requested;
    await data.receive();
    await expectCard(page, 'klama');
    assert(await focused(deepWord));
    assert((await page.evaluate(() => scrollY)) > before, 'the native focus probe did not scroll');
    console.log('keyboard focus reveal passed');
  });

  // Astra's actual section 9.6 case, with the data held or already loaded.
  for (const delayed of [true, false]) {
    await withHeldData(browser, address, async (page, data) => {
      const trigger = page.locator('a.glossterm[href$="#valsi-klama"]').first();
      const audio = trigger.locator('xpath=following-sibling::button[1]');
      await audio.waitFor({state: 'attached'});
      await trigger.evaluate(node => node.scrollIntoView({block: 'center'}));
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      const requested = data.requested();
      await trigger.tap();
      await requested;
      if (delayed) {
        if (!await focused(trigger)) await trigger.focus();
      } else {
        await expectCard(page, 'klama');
        await dialog(page).getByRole('link', {name: 'Open in the glossary'}).focus();
      }
      await page.keyboard.press('Tab');
      assert(await focused(audio), 'Tab should reach the pronunciation button');
      await data.receive();
      await page.waitForTimeout(330);
      await closed(page);
      assert(await focused(audio), 'the canceled card changed focus');
      console.log('section 9.6 touch then Tab', delayed ? 'pending' : 'open', 'passed');
    }, delayed);
  }
}

async function scrollers(browser, url) {
  const samples = {
    example: 'section-anomalous-lujvo.html',
    table: 'section-asymmetric-tanru.html',
    informaltable: 'section-all-BAI.html',
  };
  const page = await browser.newPage({viewport: {width: 320, height: 568}, serviceWorkers: 'block'});
  page.setDefaultNavigationTimeout(120000);
  try {
    for (const [kind, file] of Object.entries(samples)) {
      const address = new URL(url);
      if (!address.pathname.endsWith('/index.html')) address.pathname += file;
      if (page.url() !== address.href) {
        await page.goto(address.href);
        await page.evaluate(() => document.fonts.ready);
      }
      const anchor = await page.evaluate(kind => {
        const containers = [...document.querySelectorAll('div.' + kind)]
          .filter(node => getComputedStyle(node).overflowX === 'auto');
        function sample(container) {
          if (container.scrollWidth <= container.clientWidth) return null;
          const bounds = container.getBoundingClientRect();
          const max = container.scrollWidth - container.clientWidth;
          for (const link of container.querySelectorAll('a.glossterm[href]')) {
            const word = link.getBoundingClientRect();
            const start = word.left - bounds.left + container.scrollLeft;
            if (word.width && (start + word.width < max - 1 || start > container.clientWidth + 1)) {
              container.dataset.cardScrollProbe = '';
              link.dataset.cardScrollWord = '';
              return link.href;
            }
          }
          return null;
        }
        const natural = containers.find(container => sample(container));
        if (natural) return {href: natural.querySelector('[data-card-scroll-word]').href, spacer: false};
        // Some printed examples wrap on this engine. Give a real example
        // or table extra scroll range without changing its trigger or CSS.
        const container = containers.find(node =>
          [...node.querySelectorAll('a.glossterm[href]')].some(link => link.getBoundingClientRect().width));
        if (!container) return null;
        const spacer = document.createElement('span');
        spacer.style.cssText = 'display:block;width:800px;height:1px';
        spacer.dataset.cardScrollSpacer = '';
        container.append(spacer);
        return {href: sample(container), spacer: true};
      }, kind);
      assert(anchor?.href, `no scroll-and-clip sample for ${kind} on ${address}`);
      const trigger = page.locator('[data-card-scroll-word]');
      await trigger.evaluate(node => node.scrollIntoView({block: 'center', inline: 'center'}));
      await atKeyboard(page, trigger);
      // Start the scroll probe with stable fonts and no pending focus reveal.
      await dialog(page).getByRole('link', {name: 'Open in the glossary'}).evaluate(link => {
        link.focus({preventScroll: true});
      });
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      const movement = await page.locator('[data-card-scroll-probe]').evaluate(container => {
        const old = container.scrollLeft;
        const windowBefore = [scrollX, scrollY];
        const max = container.scrollWidth - container.clientWidth;
        const link = container.querySelector('[data-card-scroll-word]');
        const bounds = container.getBoundingClientRect();
        const word = link.getBoundingClientRect();
        const start = word.left - bounds.left + old;
        container.scrollLeft = start + word.width < max - 1 ? max : 0;
        const movedWord = link.getBoundingClientRect();
        return {
          previous: old, current: container.scrollLeft, windowBefore, windowAfter: [scrollX, scrollY],
          visible: Math.max(0, Math.min(bounds.right, movedWord.right) - Math.max(bounds.left, movedWord.left)),
        };
      });
      assert.notEqual(movement.previous, movement.current);
      assert.equal(movement.visible, 0);
      assert.deepEqual(movement.windowBefore, movement.windowAfter);
      await closed(page);
      assert(await focused(trigger));
      assert.equal(await page.locator('[data-card-scroll-probe]').evaluate(node => node.scrollLeft), movement.current,
        `${kind} changed scroll position while restoring focus on ${address.href}`);
      assert.deepEqual(await page.evaluate(() => [scrollX, scrollY]), movement.windowAfter);
      console.log(kind, anchor, 'scroll positions', movement);
      await page.locator('[data-card-scroll-probe]').evaluate(container => {
        delete container.querySelector('[data-card-scroll-word]').dataset.cardScrollWord;
        delete container.dataset.cardScrollProbe;
        container.querySelector('[data-card-scroll-spacer]')?.remove();
      });
    }
  } finally {
    await page.close();
  }
}

async function fallbackChecks(browser, url, layout) {
  const single = layout === 'single';
  const archive = url.startsWith('file:');
  const address = single ? url : new URL('section-BAI.html', url).href;
  const dataPath = '**/words-data.js';
  const activations = {
    touch: link => link.tap(),
    mouse: link => link.click(),
    keyboard: link => link.press('Enter'),
  };
  const validEntry = JSON.stringify({word: 'klama', definition: 'go', rafsi: []});
  const badScripts = {
    syntax: 'window.CLL_WORDS = {',
    execution: `window.CLL_WORDS = {"valsi-klama":${validEntry}}; throw new Error("data execution fixture");`,
    missing: 'window.CLL_WORDS = {};',
    malformed: 'window.CLL_WORDS = {"valsi-klama": {"word": "klama", "rafsi": []}};',
  };
  const cases = single
    ? [['offline', ['touch', 'mouse', 'keyboard', 'touch']]]
    : (archive ? ['offline'] :
        ['offline', ...Object.keys(badScripts), 'slow', 'layout-throws', 'setup-throws', 'unsupported', 'unstyled'])
        .flatMap(scenario => Object.keys(activations).map(activation => [scenario, [activation]]))
        .concat(archive ? [] : [['abandoned', ['touch']], ['adjusted', ['touch']]]);

  for (const [scenario, inputs] of cases) {
    const page = await browser.newPage({
      viewport: {width: 1365, height: 900}, hasTouch: true, serviceWorkers: 'block',
    });
    const context = page.context();
    page.setDefaultTimeout(15000);
    page.setDefaultNavigationTimeout(120000);
    let dataRequests = 0;
    page.on('console', message => { if (message.text() === 'word-card fixture: data request') dataRequests++; });
    let release;
    const held = new Promise(resolve => { release = resolve; });
    await page.addInitScript(scenario => {
      window.cardFailure = {settled: false, threw: false};
      if (scenario === 'unsupported') window.PointerEvent = undefined;
      const append = Element.prototype.append;
      Element.prototype.append = function (...nodes) {
        const script = this === document.head && nodes.find(node => node.src?.endsWith('/words-data.js'));
        if (script) {
          if (scenario === 'setup-throws') {
            window.cardFailure.threw = true;
            throw new Error('card setup fixture');
          }
          console.log('word-card fixture: data request');
          for (const type of ['load', 'error']) {
            script.addEventListener(type, () => { window.cardFailure.settled = true; });
          }
        }
        return append.apply(this, nodes);
      };
      window.addEventListener('error', event => {
        if (event.filename?.endsWith('/words-data.js')) window.cardFailure.settled = true;
      });
      if (scenario === 'layout-throws') {
        const bounds = Element.prototype.getBoundingClientRect;
        Element.prototype.getBoundingClientRect = function () {
          if (this.classList.contains('word-card')) {
            window.cardFailure.threw = true;
            throw new Error('card layout fixture');
          }
          return bounds.call(this);
        };
      }
    }, scenario);
    if (['slow', 'abandoned', 'adjusted'].includes(scenario)) {
      await page.route(dataPath, async route => {
        await held;
        await route.abort().catch(() => {});
      });
    } else if (Object.hasOwn(badScripts, scenario)) {
      await page.route(dataPath, route =>
        route.fulfill({contentType: 'text/javascript', body: badScripts[scenario]}));
    }
    if (!single && !archive && browser.browserType().name() === 'webkit') {
      // Linux WebKit can stall while initializing the glossary's audio.
      // Keep the real document and native navigation to its fragment.
      await page.route('**/assets/scripts/sance.js', route => {
        const referrer = route.request().headers().referer;
        if (referrer && new URL(referrer).pathname.endsWith('/go01.html')) {
          return route.fulfill({contentType: 'text/javascript', body: ''});
        }
        return route.continue();
      });
    }
    if (scenario === 'unstyled') await page.route('**/word-cards.css', route => route.abort());
    if (archive) await page.route(/^https?:/, route => route.abort());
    else if (!single && scenario === 'offline') {
      // Lose the data request while keeping the real glossary page reachable.
      await page.route(dataPath, route => route.abort('internetdisconnected'));
    }
    try {
      await page.goto(address);
      await page.evaluate(() => document.fonts.ready);
      const trigger = page.locator('a.glossterm[href$="#valsi-klama"]').first();
      const destination = await trigger.evaluate(link => link.href);
      if (scenario === 'offline') {
        assert.equal(await page.evaluate(() => Boolean(navigator.serviceWorker?.controller)), false);
        assert.equal(dataRequests, 0);
        if (single) await context.setOffline(true);
      }
      for (const [index, input] of inputs.entries()) {
        try {
          if (index) await page.evaluate(address => history.replaceState(null, '', address), address);
          await trigger.scrollIntoViewIfNeeded();
          if (scenario === 'slow') {
            const started = page.waitForRequest(dataPath);
            if (input === 'touch') await trigger.tap();
            else await keyboardFocus(page, trigger);
            await started;
            assert.equal(page.url(), address, 'first activation navigated while waiting');
            if (input === 'touch') {
              const other = await fixture(page, 'slow-other', 'kihu', 'top:25px;left:8px');
              await other.tap();
              assert.equal(page.url(), address, 'first tap on a different word navigated while waiting');
            }
          } else if (scenario === 'abandoned' || scenario === 'adjusted') {
            const started = page.waitForRequest(dataPath);
            if (scenario === 'abandoned') {
              await trigger.tap();
              await page.keyboard.press('Escape');
            } else {
              await trigger.evaluate(link => {
                const touch = {bubbles: true, pointerId: 23, pointerType: 'touch'};
                link.parentElement.dispatchEvent(new PointerEvent('pointerdown', touch));
                link.parentElement.dispatchEvent(new PointerEvent('pointerup', touch));
                link.dispatchEvent(new PointerEvent('click', {
                  bubbles: true, cancelable: true, detail: 1, pointerType: 'mouse',
                }));
              });
            }
            await started;
            release();
            await page.waitForFunction(() => window.cardFailure.settled);
            assert.equal(page.url(), address, 'a failed request replayed an obsolete or adjusted tap');
          } else if (input !== 'touch' && !index && scenario !== 'unsupported') {
            await keyboardFocus(page, trigger);
            await page.waitForFunction(() => window.cardFailure.settled || window.cardFailure.threw);
          }
          await Promise.all([
            page.waitForURL(destination, {waitUntil: 'commit'}),
            activations[input](trigger),
          ]);
          await page.locator('#valsi-klama').waitFor({state: 'attached'});
          assert.equal(page.url(), destination);
          assert.equal(await page.locator('.word-card').count(), 0);
          if (single) {
            assert.equal(await trigger.getAttribute('aria-expanded'), null);
            await page.waitForFunction(() => {
              const {top, bottom} = document.getElementById('valsi-klama').getBoundingClientRect();
              return top < innerHeight && bottom > 0;
            });
          }
          assert.equal(dataRequests, ['unsupported', 'setup-throws'].includes(scenario) ? 0 : 1);
          console.log(archive ? 'section archive' : layout, 'native glossary fallback',
            scenario, input, 'pass', dataRequests, 'data requests');
        } catch (cause) {
          throw new Error(`${layout} ${scenario} ${input} fallback did not reach ${destination}`, {cause});
        }
      }
    } finally {
      release();
      await context.close();
    }
  }
}

async function regressionChecks(browser, url, layout, output) {
  const context = await browser.newContext({
    viewport: {width: 1440, height: 900}, hasTouch: true, serviceWorkers: 'block',
  });
  const page = await context.newPage();
  page.setDefaultTimeout(10000);
  page.setDefaultNavigationTimeout(120000);
  const save = (page, sample) => output && page.screenshot({path: path.join(output, `${layout}-${sample}.png`)});
  const snapshots = (collapsed, expanded) => {
    if (output) fs.writeFileSync(path.join(output, `${layout}-aria.txt`), `Collapsed\n${collapsed}\nExpanded\n${expanded}\n`);
  };
  try {
    await page.goto(layout === 'single' ? url : new URL('section-BAI.html', url).href);
    await page.evaluate(() => document.fonts.ready);
    await keyboardAndLanguage(page, save, snapshots);
    await insideInteractions(page, layout);
    await tapAtWordEdge(page, browser.browserType().name(), layout);
    await placement(page, save);
    console.log(layout, 'viewport edges, focus and language tree, complete collapsed and expanded accessibility snapshots');
  } finally {
    await context.close();
  }
  await scrollers(browser, url);
  if (layout === 'sections') {
    await layoutChecks(browser, new URL('section-BAI.html', url).href);
    await retargetedTaps(browser, url);
    await pendingTransitions(browser, url);
  }
}

async function notesLayout(page) {
  const card = dialog(page);
  const word = await fixture(page, 'notes-layout-word', 'klama', 'top:25px;left:16px');
  const samples = ['bapli', 'gismu', 'gunma', 'lerfu', 'cmevla', 'xampo', 'smela',
    'gadri', 'klama', 'lijda', 'vecnu', 'kihu'];
  for (const width of [1440, 390]) {
    await page.setViewportSize({width, height: 900});
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    const overflow = [];
    for (const slug of samples) {
      await word.evaluate((link, slug) => { link.hash = '#valsi-' + slug; }, slug);
      await atKeyboard(page, word);
      const result = await card.evaluate(root => {
        const notes = root.querySelector('.word-card-note-text');
        const button = root.querySelector('.word-card-more');
        if (!notes) return {button: Boolean(button), clamped: false, hidden: false};
        const clamped = notes.classList.contains('word-card-clamped');
        notes.classList.add('word-card-clamped');
        const {scrollHeight, clientHeight} = notes;
        // Integer scroll metrics can report one extra pixel on an unclipped line.
        const hidden = scrollHeight > clientHeight + 1;
        notes.classList.toggle('word-card-clamped', clamped);
        return {button: Boolean(button), clamped, hidden, scrollHeight, clientHeight};
      });
      assert.equal(result.button, result.hidden, `${width}px ${slug} ${JSON.stringify(result)}`);
      assert.equal(result.clamped, result.hidden, `${width}px ${slug} ${JSON.stringify(result)}`);
      if (result.hidden) overflow.push(slug);
      await page.keyboard.press('Escape');
      await closed(page);
    }
    assert(overflow.includes('gadri') && !overflow.includes('gismu'));
    console.log('measured notes at', width, 'px:', overflow.join(', '), 'overflow among', samples.length, 'cards');
  }
  await word.evaluate(node => node.parentElement.remove());
}

async function hoverExpiry(page) {
  await page.setViewportSize({width: 1440, height: 900});
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const word = await fixture(page, 'hover-expiry-first', 'klama', 'top:25px;left:16px');
  const other = await fixture(page, 'hover-expiry-other', 'kaha', 'top:25px;right:16px', "ka'a");
  const card = dialog(page);
  const expand = async () => {
    await word.hover();
    await expectCard(page, 'klama');
    await card.getByRole('button', {name: 'Show all notes'}).click();
    assert.equal(await card.getByRole('button', {name: 'Show fewer notes'}).getAttribute('aria-expanded'), 'true');
  };
  await page.mouse.move(2, 2);
  await expand();
  await card.evaluate(node => {
    const timing = window.cardHoverExpiry = {};
    node.addEventListener('pointerout', event => {
      if (!node.contains(event.relatedTarget)) timing.left ??= performance.now();
    });
    const observer = new MutationObserver(() => {
      if (node.isConnected) return;
      timing.closed = performance.now();
      observer.disconnect();
    });
    observer.observe(node.parentNode, {childList: true});
  });
  await page.mouse.move(2, 2);
  await closed(page);
  const times = await page.evaluate(() => window.cardHoverExpiry);
  assert(times.closed - times.left >= 235, JSON.stringify(times));
  await expand();
  await other.hover();
  await page.getByRole('dialog', {name: "ka'a: glossary entry"}).waitFor();
  await page.mouse.move(2, 2);
  await closed(page);
  console.log('mouse expansion leaves after', Math.round(times.closed - times.left), 'ms and allows hover replacement');
}

async function notesRelayout(browser, url) {
  const page = await browser.newPage({viewport: {width: 390, height: 900}, serviceWorkers: 'block'});
  let releaseFonts;
  const heldFonts = new Promise(resolve => { releaseFonts = resolve; });
  let requests = 0;
  await page.route(/LinLibertine_\w+\.otf\?word-card-test$/, async route => {
    requests++;
    await heldFonts;
    await route.continue().catch(() => {});
  });
  const notes = dialog(page).locator('.word-card-note-text');
  const stateOfNotes = () => notes.evaluate(node => ({
    clamped: node.classList.contains('word-card-clamped'),
    links: [...node.querySelectorAll('a')].map(link => ({
      word: link.textContent.trim(),
      href: link.getAttribute('href'),
      tabindex: link.getAttribute('tabindex'),
      hidden: link.getAttribute('aria-hidden'),
    })),
  }));
  const toggle = dialog(page).locator('.word-card-more');
  try {
    await page.goto(new URL('section-dialects-connectives.html', url).href);
    await page.evaluate(() => document.fonts.ready);
    const trigger = page.locator('a.glossterm[href$="#valsi-cehoi"]').first();
    // Keep the real link in view while the chapter table reflows.
    await trigger.evaluate(link => { link.style.cssText = 'position:fixed;top:25px;left:16px'; });
    // Start a fresh load of the shipped fonts after first paint. WebKit can
    // hold the first animation frame while the initial book fonts load.
    const fonts = [
      ['R', 'font-weight: normal'],
      ['RI', 'font-style: italic'],
      ['RB', 'font-weight: bold'],
    ].map(([file, style]) => `
      @font-face {
        font-family: "Delayed Libertine";
        src: url("assets/fonts/linux-libertine/LinLibertine_${file}.otf?word-card-test");
        font-display: swap;
        ${style};
      }
    `);
    await page.addStyleTag({content: fonts.join('') +
      'body { font-family: "Delayed Libertine", monospace !important; }'});
    await keyboardFocus(page, trigger);
    await dialog(page).waitFor({timeout: 8000}).catch(async cause => {
      const layout = await trigger.evaluate(link => ({
        fontStatus: document.fonts.status,
        wordsLoaded: Boolean(window.CLL_WORDS),
        active: document.activeElement === link,
        card: document.getElementById('cll-word-card')?.outerHTML.slice(0, 600),
        viewport: [visualViewport.width, visualViewport.height],
      }));
      throw new Error(`The delayed-font card did not open. ${JSON.stringify(layout)}`, {cause});
    });
    const sameCard = await dialog(page).elementHandle();
    await toggle.waitFor({timeout: 8000}).catch(async cause => {
      throw new Error(`The held fonts did not clip the note. ${JSON.stringify(await stateOfNotes())}`, {cause});
    });
    const fallback = await stateOfNotes();
    const hidden = fallback.links.filter(link => !link.href).map(link => link.word);
    assert(fallback.clamped && hidden.includes("me'au") && requests > 0, JSON.stringify(fallback));
    await toggle.focus();
    releaseFonts();
    await page.evaluate(() => document.fonts.ready);
    await toggle.waitFor({state: 'detached'});
    const settled = await stateOfNotes();
    assert(!settled.clamped && settled.links.every(link => link.href && link.tabindex === null && link.hidden === null),
      JSON.stringify(settled));
    assert(await sameCard.evaluate(node => node.isConnected));
    assert(await focused(trigger), 'focus returns to the trigger when the toggle disappears');
    await page.keyboard.press('Tab');
    assert(await focused(notes.locator('a').first()), 'restored notes have normal keyboard order');

    await page.setViewportSize({width: 310, height: 900});
    await toggle.waitFor();
    const narrow = await stateOfNotes();
    assert(narrow.clamped && narrow.links.some(link => !link.href), JSON.stringify(narrow));
    await page.setViewportSize({width: 390, height: 900});
    await toggle.waitFor({state: 'detached'});
    assert.deepEqual(await stateOfNotes(), settled);
    assert(await sameCard.evaluate(node => node.isConnected));

    const style = await page.addStyleTag({content: '.word-card { max-width: 278px !important; }'});
    await toggle.waitFor();
    assert((await stateOfNotes()).links.some(link => !link.href));
    await style.evaluate(node => node.remove());
    await toggle.waitFor({state: 'detached'});
    assert.deepEqual(await stateOfNotes(), settled);
    assert(await sameCard.evaluate(node => node.isConnected));

    await page.keyboard.press('Escape');
    await closed(page);
    await atKeyboard(page, trigger);
    assert.deepEqual(await stateOfNotes(), settled);
    console.log("ce'oi notes restored after fonts, viewport resize and card resize.", requests, 'font requests.', hidden);
  } finally {
    releaseFonts();
    await page.close();
  }
}

async function dragRelease(browser, url) {
  const page = await browser.newPage({viewport: {width: 1440, height: 900}, serviceWorkers: 'block'});
  try {
    await page.goto(url);
    await page.evaluate(() => document.fonts.ready);
    const trigger = await fixture(page, 'drag-source', 'klama', 'top:25px;left:16px');
    const other = await fixture(page, 'drag-next', 'kaha', 'top:25px;right:16px', "ka'a");
    const card = dialog(page);
    const definition = card.locator('.word-card-definition');
    await page.evaluate(() => {
      window.cardDragEvents = [];
      for (const type of ['dragstart', 'dragend', 'pointerup', 'pointercancel']) {
        document.addEventListener(type, () => window.cardDragEvents.push(type), true);
      }
      document.addEventListener('contextmenu', event => event.preventDefault());
    });
    const open = async () => {
      await trigger.hover();
      await expectCard(page, 'klama');
    };
    const dragOut = async (x, y, source) => {
      await page.mouse.move(x, y);
      await page.evaluate(() => { window.cardDragEvents.length = 0; });
      await page.mouse.down();
      await page.mouse.move(720, 260, {steps: 15});
      await page.mouse.up();
      // Firefox can continue a selection with an ordinary pointer release.
      await page.waitForFunction(() => window.cardDragEvents.includes('dragend') ||
        (!window.cardDragEvents.includes('dragstart') && window.cardDragEvents.includes('pointerup')));
      console.log(source, 'drag release events', await page.evaluate(() => window.cardDragEvents));
    };
    const replace = async () => {
      await other.hover();
      await expectCard(page, "ka'a");
      await page.mouse.move(2, 2);
      await closed(page);
    };
    await open();
    await card.getByRole('button', {name: 'Show all notes'}).click();
    const reference = await card.locator('.word-card-note-text a[href]').first().boundingBox();
    await dragOut(reference.x + reference.width / 2, reference.y + reference.height / 2, 'note link');
    await replace();

    await open();
    const {left, right, y} = await cardTextBounds(definition, 'destination');
    await page.mouse.move(left + 0.5, y);
    await page.mouse.down();
    await page.mouse.move(right - 0.5, y, {steps: 12});
    await page.mouse.up();
    assert.equal(await page.evaluate(() => getSelection().toString()), 'destination');
    await dragOut((left + right) / 2, y, 'selected text');
    if (await page.evaluate(() => !getSelection().isCollapsed)) {
      assert(await card.isVisible(), 'a live selection keeps the card open after a native drag ends');
      await page.evaluate(() => getSelection().removeAllRanges());
    }
    await replace();

    for (const event of ['dragend', 'lostpointercapture', 'contextmenu', 'blur']) {
      await open();
      await definition.evaluate((node, event) => {
        const press = {bubbles: true, pointerId: 5, pointerType: 'mouse', buttons: 1};
        node.dispatchEvent(new PointerEvent('pointerdown', press));
        if (event === 'blur') window.dispatchEvent(new Event('blur'));
        else node.dispatchEvent(new PointerEvent(event, {...press, buttons: 0}));
      }, event);
      await replace();
    }
    console.log('Native note-link and selected-text drags release press protection. Lost capture, context menu and blur also pass.');
  } finally {
    await page.close();
  }
}

async function anchorSnapshot(trigger) {
  return trigger.evaluate(link => {
    const rect = node => {
      const {x, y, width, height} = node.getBoundingClientRect();
      return {x, y, width, height};
    };
    return {
      word: rect(link),
      card: rect(document.getElementById('cll-word-card')),
      scroll: [scrollX, scrollY],
    };
  });
}

async function alignedCard(page, trigger, card) {
  await page.waitForFunction(({link, card}) => {
    if (!link.isConnected || !card.isConnected) return false;
    const word = link.getBoundingClientRect();
    const panel = card.getBoundingClientRect();
    const left = Math.max(8, Math.min(word.left, document.documentElement.clientWidth - 8 - panel.width));
    const gap = word.top >= panel.bottom ? word.top - panel.bottom : panel.top - word.bottom;
    return Math.abs(panel.left - left) < 0.6 && Math.abs(gap - 6) < 0.6;
  }, {link: await trigger.elementHandle(), card});
}

async function audioMovesAnchor(browser, url) {
  const page = await browser.newPage({viewport: {width: 720, height: 900}, serviceWorkers: 'block'});
  let release;
  const held = new Promise(resolve => { release = resolve; });
  await page.route(/\/assets\/media\/(?:vreji|examples)\//, async route => {
    await held;
    await route.continue().catch(() => {});
  });
  try {
    await page.goto(url, {waitUntil: 'domcontentloaded'});
    await page.evaluate(() => document.fonts.ready);
    const paragraph = page.locator('p').filter({hasText: /Some BAI cmavo make sense.*respectively/}).first();
    const trigger = paragraph.locator('a.glossterm[href$="#valsi-klama"]').nth(1);
    await atKeyboard(page, trigger);
    const card = await dialog(page).elementHandle();
    await alignedCard(page, trigger, card);
    const before = await anchorSnapshot(trigger);
    assert.equal(await page.locator('button.tutci').count(), 0);
    release();
    await paragraph.locator('button.tutci').first().waitFor();
    await page.waitForLoadState('networkidle');
    await page.waitForFunction(({link, before}) => {
      const {x, y} = link.getBoundingClientRect();
      return Math.abs(x - before.x) > 2 || Math.abs(y - before.y) > 2;
    }, {link: await trigger.elementHandle(), before: before.word});
    await alignedCard(page, trigger, card);
    const after = await anchorSnapshot(trigger);
    assert.deepEqual(after.scroll, before.scroll);
    assert.equal(after.word.width, before.word.width);
    assert.equal(after.word.height, before.word.height);
    await page.keyboard.press('Escape');
    await closed(page);
    await atKeyboard(page, trigger);
    await alignedCard(page, trigger, await dialog(page).elementHandle());
    const reopened = await anchorSnapshot(trigger);
    assert.deepEqual(reopened, after);
    console.log('Real BAI audio controls moved the word and open card', {before, after, reopened});
  } finally {
    release();
    await page.close();
  }
}

async function pageMovesAnchor(browser, url) {
  const page = await browser.newPage({viewport: {width: 900, height: 900}, serviceWorkers: 'block'});
  await page.addInitScript(() => {
    window.anchorWork = {frames: 0, reads: 0};
    const frame = window.requestAnimationFrame;
    const rect = Element.prototype.getBoundingClientRect;
    window.requestAnimationFrame = function (callback) {
      if (new Error().stack.includes('/word-cards.js:')) window.anchorWork.frames++;
      return frame.call(this, callback);
    };
    Element.prototype.getBoundingClientRect = function () {
      if (this.id === 'in-flow-card-word' && new Error().stack.includes('/word-cards.js:')) window.anchorWork.reads++;
      return rect.call(this);
    };
  });
  const duringFrames = () => page.evaluate(async () => {
    const before = {...window.anchorWork};
    for (let i = 0; i < 12; i++) await new Promise(resolve => requestAnimationFrame(resolve));
    return {frames: window.anchorWork.frames - before.frames, reads: window.anchorWork.reads - before.reads};
  });
  let releaseImage, releaseFont;
  const heldImage = new Promise(resolve => { releaseImage = resolve; });
  const heldFont = new Promise(resolve => { releaseFont = resolve; });
  const imagePath = '**/word-card-anchor-test.svg';
  const fontPath = /LinLibertine_R\.otf\?anchor-test$/;
  await page.route(imagePath, async route => {
    await heldImage;
    await route.fulfill({contentType: 'image/svg+xml',
      body: '<svg xmlns="http://www.w3.org/2000/svg" width="120" height="54"><rect width="120" height="54"/></svg>'});
  });
  await page.route(fontPath, async route => {
    await heldFont;
    await route.continue().catch(() => {});
  });
  const trigger = page.locator('#in-flow-card-word');
  const image = page.locator('#word-card-test-image');
  try {
    await page.goto(url);
    await page.evaluate(() => document.fonts.ready);
    await page.evaluate(() => {
      const original = document.querySelector('a.glossterm[href$="#valsi-klama"]');
      const probe = document.createElement('div');
      probe.style.cssText = 'padding:24px;overflow-anchor:none';
      const image = document.createElement('img');
      image.id = 'word-card-test-image';
      image.style.display = 'block';
      const prefix = document.createElement('div');
      prefix.id = 'word-card-font-prefix';
      prefix.style.cssText = 'width:190px;font-size:18px;line-height:22px';
      const link = document.createElement('a');
      link.id = 'in-flow-card-word';
      link.style.display = 'inline-block';
      link.className = 'glossterm';
      link.href = original.href;
      link.textContent = 'klama';
      probe.append(image, prefix, link);
      document.body.prepend(probe);
    });
    const idle = await duringFrames();
    assert.deepEqual(idle, {frames: 0, reads: 0});
    await atKeyboard(page, trigger);
    let card = await dialog(page).elementHandle();
    await alignedCard(page, trigger, card);
    const active = await duringFrames();
    assert(active.frames >= 10 && active.reads >= 10, JSON.stringify(active));
    assert(active.frames <= 14 && active.reads <= 14, JSON.stringify(active));

    const imageRequest = page.waitForRequest(imagePath);
    await image.evaluate(img => { img.src = 'word-card-anchor-test.svg'; });
    await imageRequest;
    const beforeImage = await anchorSnapshot(trigger);
    releaseImage();
    await page.waitForFunction(() => document.getElementById('word-card-test-image').naturalHeight === 54);
    await alignedCard(page, trigger, card);
    const afterImage = await anchorSnapshot(trigger);
    assert(afterImage.word.y - beforeImage.word.y > 30);
    assert.deepEqual(afterImage.scroll, beforeImage.scroll);

    await page.keyboard.press('Escape');
    await closed(page);
    await page.addStyleTag({content: `
      @font-face {
        font-family: "Delayed Anchor Libertine";
        src: url("assets/fonts/linux-libertine/LinLibertine_R.otf?anchor-test");
        font-display: swap;
      }
      #word-card-font-prefix { font-family: "Delayed Anchor Libertine", monospace; }
    `});
    const fontRequest = page.waitForRequest(fontPath);
    await page.locator('#word-card-font-prefix').evaluate(prefix => {
      prefix.textContent = ('The width of an ordinary line in a paragraph changes with the font. ').repeat(3);
    });
    await fontRequest;
    await atKeyboard(page, trigger);
    card = await dialog(page).elementHandle();
    await alignedCard(page, trigger, card);
    const beforeFont = await anchorSnapshot(trigger);
    releaseFont();
    await page.evaluate(() => document.fonts.ready);
    await alignedCard(page, trigger, card);
    const afterFont = await anchorSnapshot(trigger);
    assert(Math.abs(afterFont.word.y - beforeFont.word.y) > 15);
    assert.deepEqual(afterFont.scroll, beforeFont.scroll);
    assert.equal(afterFont.word.width, beforeFont.word.width);
    assert.equal(afterFont.word.height, beforeFont.word.height);

    // Transform the word through the animation API without changing the DOM.
    await trigger.evaluate(link => {
      const animation = link.animate([{transform: 'translateX(0)'}, {transform: 'translateX(1200px)'}],
        {duration: 1200, fill: 'both'});
      animation.pause();
      animation.currentTime = 24;
      window.cardAnchorAnimation = animation;
    });
    await alignedCard(page, trigger, card);
    const translated = await anchorSnapshot(trigger);
    assert(Math.abs(translated.word.x - afterFont.word.x - 24) < 0.6);
    await page.evaluate(() => { window.cardAnchorAnimation.currentTime = 1200; });
    await closed(page);
    await page.evaluate(() => window.cardAnchorAnimation.cancel());
    await atKeyboard(page, trigger);
    await trigger.evaluate(link => link.remove());
    await closed(page);
    const afterClose = await duringFrames();
    assert.deepEqual(afterClose, {frames: 0, reads: 0});
    console.log('Late image, font and animation moved the same open card', {
      image: afterImage.word.y - beforeImage.word.y,
      font: afterFont.word.y - beforeFont.word.y, animation: translated.word.x - afterFont.word.x,
    });
    console.log('Open card closed when its word left the viewport or DOM. Twelve-frame counts', {idle, active, afterClose});
  } finally {
    releaseImage();
    releaseFont();
    await page.close();
  }
}

async function layoutChecks(browser, chapterUrl) {
  const page = await browser.newPage({viewport: {width: 1440, height: 900}, serviceWorkers: 'block'});
  try {
    await page.goto(chapterUrl);
    await page.evaluate(() => document.fonts.ready);
    await notesLayout(page);
    await hoverExpiry(page);
  } finally {
    await page.close();
  }
}

if (require.main === module) {
  const [engine, single, sections, output] = process.argv.slice(2);
  (async () => {
    assert(engine && single && sections,
      'Usage: browser-word-cards.cjs ENGINE SINGLE_INDEX_URL SECTIONS_ROOT_URL [OUTPUT] or ENGINE --layout-only PAGE_URL');
    if (output) fs.mkdirSync(output, {recursive: true});
    const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
    const browser = await playwright[engine].launch();
    console.log(engine, browser.version());
    try {
      if (single === '--layout-only') {
        await layoutChecks(browser, sections);
        return;
      }
      await regressionChecks(browser, single, 'single', output);
      await regressionChecks(browser, sections, 'sections', output);
      await notesRelayout(browser, sections);
      const modals = new URL('section-BAI.html', sections).href;
      await audioMovesAnchor(browser, modals);
      await pageMovesAnchor(browser, modals);
      await dragRelease(browser, new URL('section-BAI.html', sections).href);
      await fallbackChecks(browser, single, 'single');
      await fallbackChecks(browser, sections, 'sections');
    } finally {
      await browser.close();
    }
  })().catch(error => {
    console.error(error);
    process.exitCode = 1;
  });
}
module.exports = {regressionChecks, pendingTransitions, insideInteractions, retargetedTaps, fallbackChecks, layoutChecks, notesRelayout, dragRelease, scrollers,
  audioMovesAnchor, pageMovesAnchor};
