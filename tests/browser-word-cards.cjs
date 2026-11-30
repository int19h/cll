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
    resize: () => page.setViewportSize({width: 1430, height: 890}),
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
  await atKeyboard(page, gloss);
  assert.deepEqual(await card.locator('.word-card-glosses [lang=jbo]').allTextContents(), ["fu'ivla"]);
  assert((await card.locator('.word-card-glosses').textContent()).includes("morphologically fu'ivla"));
  await page.keyboard.press('Escape');
  await closed(page);
  await atKeyboard(page, dialect);
  assert.deepEqual(await card.locator('.word-card-glosses [lang=jbo]').allTextContents(), ['ce ki tau jau']);
  assert.equal(await card.locator('.word-card-meta [lang]').count(), 0);
  const noteLanguages = await card.locator('.word-card-note-text [lang=jbo]').allTextContents();
  assert(noteLanguages.includes("jo'au") && !noteLanguages.includes('tcekitaujau'));
  await page.keyboard.press('Escape');
  await closed(page);
  await atKeyboard(page, homograph);
  assert.match(await card.locator('.word-card-glosses').textContent(), /\bdo\b/);
  assert.deepEqual(await card.locator('.word-card-glosses [lang=jbo]').allTextContents(), ['do']);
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
  console.log(layout, 'native word-edge tap', edge, JSON.stringify(trace));
}

async function pendingTransitions(browser, url) {
  const context = await browser.newContext({
    viewport: {width: 1440, height: 900}, hasTouch: true, serviceWorkers: 'block',
  });
  const page = await context.newPage();
  const dataUrl = '**/words-data.js';
  const address = new URL('section-BAI.html', url).href;
  const finishes = {
    show: async () => {},
    focus: (_trigger, other) => other.locator('xpath=following-sibling::button[1]').focus(),
    // A real Escape can cancel the intercepted network request in Firefox.
    // Exercise the controller's key event with the response still deliverable.
    Escape: async () => {
      const unhandled = await page.evaluate(() => document.activeElement.dispatchEvent(
        new KeyboardEvent('keydown', {key: 'Escape', bubbles: true, cancelable: true})
      ));
      assert.equal(unhandled, false, 'Escape did not dismiss the pending request');
    },
    scroll: () => page.evaluate(() => new Promise(resolve => {
      window.addEventListener('scroll', resolve, {once: true});
      window.scrollBy(0, 60);
    })),
    resize: () => page.setViewportSize({width: 1400, height: 880}),
    outside: async () => {
      await page.touchscreen.tap(2, 2);
      // The outside release fallback needs time for compatibility click dispatch.
      await page.waitForTimeout(400);
    },
    replace: (_trigger, other) => keyboardFocus(page, other),
  };
  const starts = {
    keyboard: trigger => keyboardFocus(page, trigger),
    pointer: trigger => trigger.hover(),
    touch: trigger => trigger.tap(),
  };
  const isCard = async word => {
    const card = dialog(page);
    await card.waitFor();
    assert.equal(await card.getAttribute('aria-label'), word + ': glossary entry');
  };
  try {
    for (const [owner, start] of Object.entries(starts)) {
      const actions = {...finishes};
      if (owner === 'pointer') {
        actions.leave = () => page.mouse.move(2, 2);
        actions.pointerReplace = (_trigger, other) => other.hover();
      }
      if (owner === 'touch') {
        actions.cancelGesture = trigger => trigger.evaluate(link => {
          link.focus({preventScroll: true});
          const touch = {bubbles: true, pointerId: 20, pointerType: 'touch'};
          document.body.dispatchEvent(new PointerEvent('pointerdown', touch));
          link.blur();
          document.body.dispatchEvent(new PointerEvent('pointercancel', touch));
        });
      }
      actions.touchReplace = (_trigger, other) => other.tap();
      for (const [action, finish] of Object.entries(actions)) {
        let release;
        const held = new Promise(resolve => { release = resolve; });
        let complete;
        const continued = new Promise(resolve => { complete = resolve; });
        const route = async route => {
          await held;
          try {
            await route.continue();
            complete(null);
          } catch (error) {
            complete(error);
          }
        };
        await page.route(dataUrl, route);
        try {
          await page.setViewportSize({width: 1440, height: 900});
          await page.goto(address);
          await page.evaluate(() => document.fonts.ready);
          const trigger = await fixture(page, 'pending-first', 'klama', 'top:25px;left:8px');
          const other = await fixture(page, 'pending-other', 'kihu', 'top:25px;right:8px', "ki'u");
          await other.evaluate(node =>
            node.after(Object.assign(document.createElement('button'), {textContent: 'Outside card'})));
          const requested = page.waitForRequest(dataUrl);
          await start(trigger);
          await requested;
          await finish(trigger, other);
          assert.equal(await dialog(page).count(), 0, 'dialog opened while data was held');
          release();
          assert.ifError(await continued);
          await page.waitForFunction(() => Boolean(window.CLL_WORDS));
          if (action === 'show') await isCard('klama');
          else if (/replace/i.test(action)) await isCard("ki'u");
          else {
            // Allow the 300 ms hover delay to complete on a stale request.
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
        } catch (cause) {
          throw new Error(`Pending transition failed for ${owner} and ${action}`, {cause});
        } finally {
          release();
          await page.unroute(dataUrl, route);
        }
      }
    }

    // Native focus can scroll a previously offscreen word into view.
    // That reveal should not cancel the new keyboard selection.
    await page.setViewportSize({width: 1440, height: 300});
    await page.goto(address);
    const deepWord = page.locator('a.glossterm[href$="#valsi-klama"]').last();
    const before = await page.evaluate(() => scrollY);
    await deepWord.focus();
    await isCard('klama');
    assert(await focused(deepWord));
    assert((await page.evaluate(() => scrollY)) > before, 'the native focus probe did not scroll');
    console.log('keyboard focus reveal passed');
    await page.setViewportSize({width: 1440, height: 900});

    // Astra's actual section 9.6 case, with the data held or already loaded.
    for (const delayed of [true, false]) {
      let release;
      const held = new Promise(resolve => { release = resolve; });
      if (!delayed) release();
      const route = async route => {
        await held;
        await route.continue();
      };
      await page.route(dataUrl, route);
      try {
        await page.goto(address);
        await page.evaluate(() => document.fonts.ready);
        const trigger = page.locator('a.glossterm[href$="#valsi-klama"]').first();
        const audio = trigger.locator('xpath=following-sibling::button[1]');
        await audio.waitFor({state: 'attached'});
        await trigger.evaluate(node => node.scrollIntoView({block: 'center'}));
        await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const requested = page.waitForRequest(dataUrl);
        await trigger.tap();
        await requested;
        if (delayed) {
          if (!await focused(trigger)) await trigger.focus();
        } else {
          await isCard('klama');
          await dialog(page).getByRole('link', {name: 'Open in the glossary'}).focus();
        }
        await page.keyboard.press('Tab');
        assert(await focused(audio), 'Tab should reach the pronunciation button');
        release();
        await page.waitForFunction(() => Boolean(window.CLL_WORDS));
        await page.waitForTimeout(330);
        await closed(page);
        assert(await focused(audio), 'the canceled card changed focus');
        console.log('section 9.6 touch then Tab', delayed ? 'pending' : 'open', 'passed');
      } finally {
        release();
        await page.unroute(dataUrl, route);
      }
    }
  } finally {
    await context.close();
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
      if (page.url() !== address.href) await page.goto(address.href);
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
      await dialog(page).getByRole('link', {name: 'Open in the glossary'}).focus();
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
      assert.equal(await page.locator('[data-card-scroll-probe]').evaluate(node => node.scrollLeft), movement.current);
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
    await tapAtWordEdge(page, browser.browserType().name(), layout);
    await placement(page, save);
    console.log(layout, 'viewport edges, focus and language tree, complete collapsed and expanded accessibility snapshots');
  } finally {
    await context.close();
  }
  await scrollers(browser, url);
  if (layout === 'sections') await pendingTransitions(browser, url);
}

if (require.main === module) {
  const [engine, single, sections, output] = process.argv.slice(2);
  (async () => {
    assert(engine && single && sections, 'Usage: browser-word-cards.cjs ENGINE SINGLE_INDEX_URL SECTIONS_ROOT_URL [OUTPUT]');
    if (output) fs.mkdirSync(output, {recursive: true});
    const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
    const browser = await playwright[engine].launch();
    try {
      await regressionChecks(browser, single, 'single', output);
      await regressionChecks(browser, sections, 'sections', output);
    } finally {
      await browser.close();
    }
  })().catch(error => {
    console.error(error);
    process.exitCode = 1;
  });
}
module.exports = {regressionChecks, pendingTransitions};
