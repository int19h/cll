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
        const inset = height === 300 ? 80 : 1;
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
  assert.equal(await card.getAttribute('aria-labelledby'), 'cll-word-card-label');
  const cardHeadword = card.locator('#cll-word-card-label > span');
  assert.equal(await cardHeadword.textContent(), 'klama');
  assert.equal(await cardHeadword.getAttribute('lang'), 'jbo');
  await page.mouse.move(2, 2);
  await other.hover();
  await page.waitForTimeout(360);
  assert(await focused(trigger));
  assert.equal(await card.getAttribute('aria-label'), 'klama: glossary entry');
  const paragraphs = card.locator('p');
  assert.equal(await paragraphs.count(), 6);
  assert(await paragraphs.first().locator('math').count() > 0);
  assert.equal(await card.locator('p em[lang=jbo]').count(), 5);
  assert.equal(await card.getAttribute('lang'), await page.locator('html').getAttribute('lang'));
  const snapshot = await card.ariaSnapshot();
  assert(snapshot.includes('destination') && !snapshot.includes('Show all notes'));
  snapshots(snapshot);
  await save(page, 'keyboard-definition');
  await page.keyboard.press('Escape');
  await closed(page);
  assert(await focused(trigger));

  await atKeyboard(page, trigger);
  await page.keyboard.press('Tab');
  await page.getByRole('dialog', {name: 'klama: glossary entry'}).waitFor({state: 'detached'});
  assert(await focused(other));
  await dialog(page).waitFor();
  assert.equal(await card.getAttribute('aria-label'), "ki'u: glossary entry");
  await page.keyboard.press('Escape');
  await closed(page);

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

  // Escape restored keyboard focus. Switch to pointer input for this case.
  await page.mouse.click(2, 2);
  await trigger.hover();
  await card.waitFor();
  await trigger.tap();
  await card.waitFor();
  assert.equal(page.url(), activationUrl);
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
  for (const link of [trigger, other]) await link.evaluate(node => node.parentElement.remove());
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
  const definition = card.locator('p').first();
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
      definition: () => clickText(definition, 'comes/goes'),
      MathML: () => definition.locator('math').first().click(),
      example: () => card.locator('p em[lang=jbo]').first().click(),
      padding: async () => {
        const box = await card.boundingBox();
        await page.mouse.click(box.x + 4, box.y + 5);
      },
    };
    for (const [part, click] of Object.entries(clicks)) {
      await open();
      await click();
      await check(part);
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
    await trigger.evaluate(link => link.focus({preventScroll: true}));
    await page.keyboard.press('Tab');
    await closed(page);
    assert(await focused(outsideControl), 'outside Tab should keep its new focus');

    await open();
    await trigger.evaluate(link => {
      const definition = document.querySelector('.word-card > p');
      definition.dispatchEvent(new MouseEvent('mousedown', {bubbles: true}));
      link.blur();
    });
    await check('compatibility mousedown and neutral blur');
    await escape();

    await open();
    await trigger.evaluate(link => {
      const definition = document.querySelector('.word-card > p');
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

      const edges = await card.evaluate(root => {
        const box = root.getBoundingClientRect();
        const word = root.previousElementSibling.getBoundingClientRect();
        const cx = Math.max(box.left + 4, Math.min(box.right - 4, (word.left + word.right) / 2));
        return [1, 2].flatMap(inset => [
          [cx, box.top + inset], [cx, box.bottom - inset],
          [box.left + inset, box.top + box.height / 2],
          [box.right - inset, box.top + box.height / 2],
        ].map(([x, y], edge) => ({x: Math.round(x), y: Math.round(y), label: `${edge} ${inset}px`})));
      });
      for (const point of edges) await safeTap(point);
      await word.tap();
      assert.equal(page.url(), address);
      for (const point of edges) await safeTap(point);
      assert(await card.isVisible());
      console.log('card edge taps', side, edges.length);
      await page.keyboard.press('Escape');
      await closed(page);
    }

    await word.tap();
    await card.waitFor();
    // The click may look like a mouse click even after a touch sequence.
    // Force the same retargeting for every kind of activation in every engine.
    const decisions = await card.evaluate(root => {
      const trigger = root.previousElementSibling;
      const gesture = (start, end, click) => {
        const touch = {bubbles: true, pointerId: 20, pointerType: 'touch'};
        start.dispatchEvent(new PointerEvent('pointerdown', touch));
        end.dispatchEvent(new PointerEvent('pointerup', touch));
        return click.dispatchEvent(new PointerEvent('click', {
          bubbles: true, cancelable: true, detail: 1, pointerType: 'mouse',
        }));
      };
      return [trigger].map(control => ({
        control: control.textContent.trim(),
        fromPadding: gesture(root, root, control),
        endsOnPadding: gesture(control, root, control),
        startsOnPadding: gesture(root, control, control),
      }));
    });
    for (const {control, ...result} of decisions) {
      assert(Object.values(result).every(value => value === false), JSON.stringify({control, result}));
    }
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
    await page.goto(address);
    await page.evaluate(() => document.fonts.ready);
    await word.scrollIntoViewIfNeeded();
    await atKeyboard(page, word);
    await Promise.all([page.waitForURL('**/go01.html#valsi-klama', {waitUntil: 'commit'}), word.press('Enter')]);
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

async function hoverAfterControl(browser, url) {
  const page = await browser.newPage({viewport: {width: 1440, height: 900}, serviceWorkers: 'block'});
  try {
    await page.goto(new URL('section-BAI.html', url).href);
    await page.evaluate(() => document.fonts.ready);
    const klama = page.locator('a.glossterm[href$="#valsi-klama"]').first();
    // Running text has no buttons of its own. Add one beside a word.
    await klama.evaluate(node => node.after(Object.assign(document.createElement('button'),
      {type: 'button', textContent: 'Control after klama'})));
    const control = klama.locator('xpath=following-sibling::button[1]');
    const word = page.locator('a.glossterm[href$="#valsi-kaha"]').first();
    await control.click();
    assert(await focused(control), 'the mouse click did not focus the control');
    await word.hover();
    await expectCard(page, "ka'a");
    assert(await focused(control), 'hover took focus from the control');
    await page.keyboard.press('Escape');
    await closed(page);

    await keyboardFocus(page, control);
    await page.mouse.move(2, 2);
    await word.hover();
    await page.waitForTimeout(360);
    assert.equal(await dialog(page).count(), 0, 'hover overrode keyboard focus on the control');
    assert(await focused(control));
    console.log('Hover works after clicking a control beside a word and respects keyboard focus on the same control');
  } finally {
    await page.close();
  }
}

async function pendingTransitions(browser, url) {
  const address = new URL('section-BAI.html', url).href;
  const finishes = {
    show: async () => {},
    focus: (page, _trigger, other) => keyboardFocus(page, other.locator('xpath=following-sibling::button[1]')),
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
  // The open card follows the word, so Tab reaches its listen button and
  // the card stays open. While the data is held, Tab leaves the word for
  // the next control, and the card does not open.
  for (const delayed of [true, false]) {
    await withHeldData(browser, address, async (page, data) => {
      const trigger = page.locator('a.glossterm[href$="#valsi-klama"]').first();
      await trigger.evaluate(node => node.after(Object.assign(document.createElement('button'),
        {type: 'button', textContent: 'Control after klama'})));
      const control = page.getByRole('button', {name: 'Control after klama'});
      await trigger.evaluate(node => node.scrollIntoView({block: 'center'}));
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      const requested = data.requested();
      await trigger.tap();
      await requested;
      if (!delayed) await expectCard(page, 'klama');
      if (!await focused(trigger)) await trigger.focus();
      await page.keyboard.press('Tab');
      if (delayed) {
        assert(await focused(control), 'Tab should reach the next control');
        await data.receive();
        await page.waitForTimeout(330);
        await closed(page);
        assert(await focused(control), 'the canceled card changed focus');
      } else {
        const listen = dialog(page).getByRole('button', {name: 'Listen to klama'});
        assert(await focused(listen), 'Tab should reach the listen button of the card');
        await data.receive();
        await page.waitForTimeout(330);
        await expectCard(page, 'klama');
      }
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
  const validEntry = JSON.stringify({word: 'klama', definition: '<p>go</p>'});
  const badScripts = {
    syntax: 'window.CLL_WORDS = {',
    execution: `window.CLL_WORDS = {"valsi-klama":${validEntry}}; throw new Error("data execution fixture");`,
    missing: 'window.CLL_WORDS = {};',
    malformed: 'window.CLL_WORDS = {"valsi-klama": {"word": "klama"}};',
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
  const snapshots = snapshot => {
    if (output) fs.writeFileSync(path.join(output, `${layout}-aria.txt`), snapshot);
  };
  try {
    await page.goto(layout === 'single' ? url : new URL('section-BAI.html', url).href);
    await page.evaluate(() => document.fonts.ready);
    await keyboardAndLanguage(page, save, snapshots);
    await insideInteractions(page, layout);
    await tapAtWordEdge(page, browser.browserType().name(), layout);
    await placement(page, save);
    console.log(layout, 'viewport edges, keyboard focus and accessible definition');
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

async function hoverExpiry(page) {
  await page.setViewportSize({width: 1440, height: 900});
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const word = await fixture(page, 'hover-expiry-first', 'klama', 'top:25px;left:16px');
  const other = await fixture(page, 'hover-expiry-other', 'kaha', 'top:25px;right:16px', "ka'a");
  const card = dialog(page);
  const press = async () => {
    await word.hover();
    await expectCard(page, 'klama');
    await card.locator('p').first().click();
  };
  await page.mouse.move(2, 2);
  await press();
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
  await press();
  await other.hover();
  await page.getByRole('dialog', {name: "ka'a: glossary entry"}).waitFor();
  await page.mouse.move(2, 2);
  await closed(page);
  console.log('card closes after', Math.round(times.closed - times.left), 'ms and allows hover replacement');
}

async function loadGate(browser, url) {
  const page = await browser.newPage({viewport: {width: 720, height: 900}, hasTouch: true, serviceWorkers: 'block'});
  // Like a comparison page, this document lives outside the book directory.
  const address = new URL('../word-card-load-gate.html', url).href;
  const assets = new URL('assets/', url);
  const fontPath = /LinLibertine_R\.otf\?load-gate$/;
  let releaseImage, releaseFont;
  const image = new Promise(resolve => { releaseImage = resolve; });
  const font = new Promise(resolve => { releaseFont = resolve; });
  const requests = [];
  page.on('request', request => {
    if (request.url().endsWith('/words-data.js')) requests.push(request.url());
  });
  await page.route(address, route => route.fulfill({contentType: 'text/html', body: `
    <!DOCTYPE html><html lang="en"><head><meta charset="utf-8">
    <link rel="stylesheet" href="${assets}css/word-cards.css">
    <script>
      window.addEventListener('load', () => {
        const font = new FontFace('Gate probe', 'url(${assets}fonts/linux-libertine/LinLibertine_R.otf?load-gate)');
        document.fonts.add(font);
        font.load();
      }, {once: true});
    </script>
    <script defer src="${assets}scripts/word-cards.js" data-words-src="words-data.js"></script>
    </head><body>
    <a class="glossterm" href="#valsi-klama">klama</a>
    <p id="valsi-klama">Glossary entry</p>
    <img src="word-card-load-gate.svg" alt="" hidden>
    </body></html>`,
  }));
  await page.route('**/word-card-load-gate.svg', async route => {
    await image;
    await route.fulfill({contentType: 'image/svg+xml',
      body: '<svg xmlns="http://www.w3.org/2000/svg" width="1" height="1"/>'});
  });
  await page.route(fontPath, async route => {
    await font;
    await route.continue().catch(() => {});
  });
  const word = page.locator('a.glossterm');
  const earlyInput = async label => {
    await word.hover();
    await word.focus();
    await page.waitForTimeout(350);
    for (const activate of [() => word.click(), () => word.press('Enter'), () => word.tap()]) {
      await activate();
      await page.waitForURL(address + '#valsi-klama', {waitUntil: 'commit'});
      await page.evaluate(() => history.replaceState(null, '', location.pathname));
    }
    assert.deepEqual(requests, []);
    assert.equal(await dialog(page).count(), 0);
    assert.equal(await word.getAttribute('aria-expanded'), null);
    console.log(label, 'hover and focus remain inactive, and mouse, Enter and touch follow the glossary link');
  };

  try {
    await page.goto(address, {waitUntil: 'domcontentloaded'});
    assert.equal(await page.evaluate(() => document.readyState), 'interactive');
    await earlyInput('Before window load');
    const fontRequest = page.waitForRequest(fontPath);
    releaseImage();
    await fontRequest;
    assert.deepEqual(await page.evaluate(() => [document.readyState, document.fonts.status]), ['complete', 'loading']);
    await earlyInput('After load with a font pending');
    releaseFont();
    await page.evaluate(() => document.fonts.ready);
    await atKeyboard(page, word);
    await expectCard(page, 'klama');
    assert.deepEqual(requests, [new URL('scripts/words-data.js', assets).href]);
    assert.equal(page.url(), address);
    console.log('After load and font readiness, focus opens the card with data from the script directory');
  } finally {
    releaseImage();
    releaseFont();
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
    const definition = card.locator('p').first();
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
    console.log('Selected-text drags release press protection. Lost capture, context menu and blur also pass.');
  } finally {
    await page.close();
  }
}

async function layoutChecks(browser, chapterUrl) {
  const page = await browser.newPage({viewport: {width: 1440, height: 900}, serviceWorkers: 'block'});
  try {
    await page.goto(chapterUrl);
    await page.evaluate(() => document.fonts.ready);
    await hoverExpiry(page);
  } finally {
    await page.close();
  }
}

async function languageChecks(browser, chapterUrl) {
  for (const input of ['mouse', 'keyboard', 'touch']) {
    const page = await browser.newPage({
      hasTouch: input === 'touch',
      viewport: {width: input === 'touch' ? 390 : 1440, height: 900},
    });
    try {
      await page.goto(chapterUrl);
      const trigger = page.locator('a.glossterm[href$="#valsi-klama"]').first();
      if (input === 'mouse') await trigger.hover();
      if (input === 'keyboard') await keyboardFocus(page, trigger);
      if (input === 'touch') await trigger.tap();
      const card = page.getByRole('dialog', {name: 'klama: glossary entry'});
      await card.waitFor({timeout: 5000});
      assert.equal(await card.getAttribute('aria-labelledby'), 'cll-word-card-label');
      assert.equal(await card.locator('#cll-word-card-label > span').getAttribute('lang'), 'jbo');
      assert.equal(await card.getAttribute('lang'), 'en');
      console.log(`Word card opens with its language-scoped name by ${input}`);
    } finally {
      await page.close();
    }
  }
  const glossary = await browser.newPage();
  try {
    await glossary.goto(new URL('go01.html', chapterUrl).href);
    const control = glossary.locator('#valsi-klama').getByRole('button', {name: 'Listen to klama'});
    await control.waitFor({timeout: 5000});
    assert.equal(await control.getAttribute('lang'), 'en');
    assert.equal(await control.getAttribute('xml:lang'), 'en');
    assert.equal(await glossary.locator('#valsi-klama .glossterm').getAttribute('lang'), 'jbo');
    console.log('Glossary listen button remains English inside the Lojban headword');
  } finally {
    await glossary.close();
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
        await languageChecks(browser, sections);
        await layoutChecks(browser, sections);
        return;
      }
      await hoverAfterControl(browser, sections);
      await regressionChecks(browser, single, 'single', output);
      await regressionChecks(browser, sections, 'sections', output);
      await loadGate(browser, sections);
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
module.exports = {regressionChecks, pendingTransitions, insideInteractions, retargetedTaps, fallbackChecks, layoutChecks, loadGate, dragRelease, scrollers,
  hoverAfterControl};
