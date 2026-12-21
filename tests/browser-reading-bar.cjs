const assert = require('node:assert/strict');
const {pathToFileURL} = require('node:url');
const {resolve, join} = require('node:path');
const {mkdirSync} = require('node:fs');
const {themeControls, chooseTheme} = require('./reading-theme-controls.cjs');
const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [engine, ...urls] = process.argv.slice(2);
// The fixture build derives the reading-bar source from the Actions
// context (scripts/Makefile), so the expectation follows the same
// inputs: an explicit CLL_BOOK_SOURCE_URL, else the workflow
// repository, else the local default (issue #576).
const expectedSource = process.env.CLL_BOOK_SOURCE_URL
  || (process.env.GITHUB_REPOSITORY
    ? `${(process.env.GITHUB_SERVER_URL || 'https://github.com').replace(/\/$/, '')}/${process.env.GITHUB_REPOSITORY}`
    : 'https://github.com/int19h/cll');
const screenshots = process.env.READING_BAR_SCREENSHOTS;
const tocToggle = page => page.getByRole('button', {name: 'Table of contents', exact: true});
const contents = page => page.locator('#reading-contents');
const current = page => contents(page).locator('[aria-current="page"]');
const widthToggle = page => page.getByRole('button', {name: 'Text width', exact: true});
const em = 16;

// Records the text width that the head script set before the body existed.
function recordEarlyWidth() {
  new MutationObserver((records, observer) => {
    if (!document.body) return;
    observer.disconnect();
    window.cllEarlyWidth = document.documentElement.style.getPropertyValue('--cll-measure');
  }).observe(document, {childList: true, subtree: true});
}

async function bodyWidth(page) {
  return page.evaluate(() => getComputedStyle(document.body).maxWidth);
}

// The page follows the slider at the next animation frame.
async function nextFrames(page) {
  await page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));
}

async function widthState(page) {
  await nextFrames(page);
  const slider = page.getByRole('slider', {name: 'Text width'});
  return {
    value: await slider.inputValue(),
    text: await slider.getAttribute('aria-valuetext'),
    shown: await page.locator('#reading-width-value').textContent(),
    reset: await page.getByRole('button', {name: 'Reset text width'}).isDisabled(),
    body: await bodyWidth(page),
    stored: await page.evaluate(() => localStorage.getItem('cll-width')),
  };
}

// The text width setting: both ends, reload, Reset, and the 40em rule.
async function textWidth(page, url, file) {
  const slider = page.getByRole('slider', {name: 'Text width'});
  const popup = page.locator('#reading-width');
  assert.equal(await bodyWidth(page), 38 * em + 'px');
  await widthToggle(page).click();
  await popup.waitFor();
  assert.deepEqual([await slider.getAttribute('min'), await slider.getAttribute('max'), await slider.getAttribute('step')],
    ['30', '57', '1']);
  assert.equal(await popup.getAttribute('role'), 'group');
  assert.equal(await popup.locator('svg.i-page').count(), 2);
  assert.deepEqual(await widthState(page),
    {value: '38', text: '100%', shown: '100%', reset: true, body: 38 * em + 'px', stored: null});
  // A disabled Reset shows no hover tint.
  const resetBox0 = await page.getByRole('button', {name: 'Reset text width'}).boundingBox();
  await page.mouse.move(resetBox0.x + resetBox0.width / 2, resetBox0.y + resetBox0.height / 2);
  assert.equal(await page.locator('.reading-width-reset').evaluate(node => getComputedStyle(node).backgroundColor),
    'rgba(0, 0, 0, 0)', 'A disabled Reset has no hover tint');
  await page.mouse.move(5, 500);
  const toggleBox = await widthToggle(page).boundingBox();
  const popupBox = await popup.boundingBox();
  assert.ok(Math.abs(popupBox.x + popupBox.width - toggleBox.x - toggleBox.width) < 1,
    'The width pop-up must end under the right edge of its icon');

  await slider.focus();
  await page.keyboard.press('End');
  assert.deepEqual(await widthState(page),
    {value: '57', text: '150%', shown: '150%', reset: false, body: 57 * em + 'px', stored: '57'});
  const text = await page.locator('main').boundingBox();
  assert.ok(text.width > 55 * em, 'The text column must follow the setting');
  // Two rows: the label, its value right after it, and Reset at the right
  // end; then the slider. The tab order follows: Reset, then the slider.
  const reset = page.getByRole('button', {name: 'Reset text width'});
  const [labelBox, valueBox, resetBox, sliderBox, menuBox] = await Promise.all(
    [page.locator('#reading-width-label'), page.locator('#reading-width-value'), reset, slider, popup].map(node => node.boundingBox()));
  assert.ok(valueBox.x - (labelBox.x + labelBox.width) < em, 'The value follows its label');
  assert.ok(Math.abs(valueBox.y + valueBox.height - labelBox.y - labelBox.height) < 0.25 * em, 'The value sits on the label line');
  assert.ok(resetBox.y < labelBox.y + labelBox.height && resetBox.y + resetBox.height <= sliderBox.y + 0.5,
    'Reset is on the top row, above the slider');
  assert.ok(menuBox.x + menuBox.width - resetBox.x - resetBox.width < 1.5 * em, 'Reset is at the right end');
  assert.equal(await popup.evaluate(node => node.children.length), 2, 'The width pop-up has two rows');
  await page.keyboard.press('Shift+Tab');
  assert.equal(await reset.evaluate(node => node === document.activeElement), true, 'Reset comes before the slider');
  await page.keyboard.press('Tab');
  assert.equal(await slider.evaluate(node => node === document.activeElement), true, 'The slider follows Reset');
  await page.keyboard.press('ArrowLeft');
  assert.equal((await widthState(page)).body, 56 * em + 'px');
  await page.keyboard.press('Home');
  assert.deepEqual(await widthState(page),
    {value: '30', text: '79%', shown: '79%', reset: false, body: 30 * em + 'px', stored: '30'});

  // The stored value applies before the body draws, also after a reload.
  await page.addInitScript(recordEarlyWidth);
  await page.reload();
  if (!file || await page.evaluate(() => localStorage.getItem('cll-width')) !== null) {
    assert.equal(await page.evaluate(() => window.cllEarlyWidth), '30em');
    assert.equal(await bodyWidth(page), 30 * em + 'px');
    await widthToggle(page).click();
    assert.deepEqual(await widthState(page),
      {value: '30', text: '79%', shown: '79%', reset: false, body: 30 * em + 'px', stored: '30'});
  } else {
    await widthToggle(page).click();
    await slider.fill('30');
  }

  // At 40em or less the control is hidden and the stored value has no effect.
  await page.keyboard.press('Escape');
  for (const [width, shown, body] of [[40 * em, false, 38 * em], [40 * em + 1, true, 30 * em], [390, false, 38 * em]]) {
    await page.setViewportSize({width, height: 900});
    assert.equal(await widthToggle(page).isVisible(), shown, `Text width icon at ${width}px`);
    assert.equal(await bodyWidth(page), body + 'px', `Text width at ${width}px`);
  }
  await page.setViewportSize({width: 1366, height: 900});

  await widthToggle(page).click();
  await page.getByRole('button', {name: 'Reset text width'}).click();
  assert.deepEqual(await widthState(page),
    {value: '38', text: '100%', shown: '100%', reset: true, body: 38 * em + 'px', stored: null});
  assert.equal(await slider.evaluate(node => node === document.activeElement), true,
    'Reset gives the focus back to the slider');
  await page.keyboard.press('Escape');
  await page.reload();
  assert.equal(await page.evaluate(() => window.cllEarlyWidth), '');
  assert.equal(await bodyWidth(page), 38 * em + 'px');
}

// A width change keeps the reader's place: the paragraph at the top of the
// text stays there, and the bar keeps naming the same section. On the
// single page the text above would otherwise move by thousands of pixels.
async function keepsPlace(page) {
  const slider = page.getByRole('slider', {name: 'Text width'});
  const place = () => page.evaluate(() => {
    const node = document.querySelector('[data-place-probe]');
    return {
      top: node.getBoundingClientRect().top,
      current: document.querySelector('#reading-contents [aria-current="location"]')?.getAttribute('href'),
      title: document.querySelector('#reading-bar .reading-title').textContent.replace(/\s+/g, ' ').trim(),
    };
  });
  // A paragraph two thirds down the page, its first line just under the bar.
  // Skip zero-margin continuation paragraphs inside a glossary entry, where
  // the bar + 1 px probe lands on the preceding paragraph instead.
  await page.evaluate(() => {
    const paragraphs = [...document.querySelectorAll('main p')]
      .filter(node => node.getClientRects().length && !node.matches('.glossary dd p + p'));
    const node = paragraphs.find(node => node.getBoundingClientRect().top + scrollY > document.documentElement.scrollHeight * 2 / 3) || paragraphs.at(-1);
    node.dataset.placeProbe = '';
  });
  // WebKit can restore the scroll position of an earlier reload late, so
  // place the paragraph until it stays.
  const bar = await page.locator('#reading-bar').evaluate(node => node.getBoundingClientRect().bottom);
  let before;
  for (let attempt = 0; attempt < 10; attempt++) {
    await page.evaluate(bar => {
      scrollBy(0, document.querySelector('[data-place-probe]').getBoundingClientRect().top - bar - 4);
    }, bar);
    await nextFrames(page);
    await page.waitForTimeout(200);
    before = await place();
    if (Math.abs(before.top - bar - 4) < 1) break;
  }
  assert.ok(Math.abs(before.top - bar - 4) < 1, `The paragraph must start under the bar, at ${before.top}`);
  const same = async (step) => {
    await nextFrames(page);
    await page.waitForTimeout(100);
    const after = await place();
    assert.ok(Math.abs(after.top - before.top) < 4, `${step}: the paragraph moved from ${before.top} to ${after.top}`);
    assert.equal(after.current, before.current, `${step}: the current section`);
    assert.equal(after.title, before.title, `${step}: the bar title`);
  };
  await widthToggle(page).click();
  await slider.focus();
  await page.keyboard.press('ArrowRight');
  await same('one step');
  await page.keyboard.press('End');
  await same('End');
  for (let i = 0; i < 6; i++) await page.keyboard.press('ArrowLeft');
  await same('six quick steps');
  await page.keyboard.press('Home');
  await same('Home');
  const box = await slider.boundingBox();
  await page.mouse.move(box.x + 4, box.y + box.height / 2);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width * 0.8, box.y + box.height / 2, {steps: 8});
  await page.mouse.up();
  await same('a drag');
  await page.getByRole('button', {name: 'Reset text width'}).click();
  await same('Reset');
  assert.equal(await bodyWidth(page), 38 * em + 'px');
  // Each change of a run aims at the place where the run started, so the
  // rounding of the scroll position does not add up: after twenty more
  // changes the paragraph is less than a pixel from its first place.
  for (let i = 0; i < 20; i++) {
    await page.keyboard.press(i < 10 ? 'ArrowRight' : 'ArrowLeft');
    await nextFrames(page);
    await page.waitForTimeout(100);
    const {top} = await place();
    assert.ok(Math.abs(top - before.top) < 1, `change ${i + 1} of twenty: the paragraph moved from ${before.top} to ${top}`);
  }
  assert.equal(await bodyWidth(page), 38 * em + 'px');
  // A scroll by the reader starts a new run: the next change keeps the new
  // place and does not pull the page back to the old one.
  await page.keyboard.press('ArrowRight');
  await nextFrames(page);
  await page.waitForTimeout(100);
  const start = await page.evaluate(() => scrollY);
  await page.mouse.move(5, 600);
  await page.mouse.wheel(0, 400);
  await page.waitForFunction(() => new Promise(done => {
    const start = scrollY;
    requestAnimationFrame(() => requestAnimationFrame(() => done(scrollY === start)));
  }));
  // The new place must be away from the old one, or a run that never ends
  // would pass. Near the end of the page no paragraph may be left below, so
  // take the nearest one above.
  await page.evaluate(([bar, start]) => {
    delete document.querySelector('[data-place-probe]').dataset.placeProbe;
    const shown = [...document.querySelectorAll('main p')].filter(node => node.getClientRects().length);
    const away = node => Math.abs(scrollY + node.getBoundingClientRect().top - bar - 4 - start) > 40;
    const node = shown.find(node => node.getBoundingClientRect().top > bar + 40 && away(node)) ??
      shown.findLast(node => node.getBoundingClientRect().top < bar - 40 && away(node));
    node.dataset.placeProbe = '';
    scrollBy(0, node.getBoundingClientRect().top - bar - 4);
  }, [bar, start]);
  await nextFrames(page);
  await page.waitForTimeout(100);
  const moved = await place();
  const scrolled = await page.evaluate(() => scrollY);
  assert.ok(Math.abs(scrolled - start) > 40, `the reader's scroll must move the page from ${start}, not to ${scrolled}`);
  await page.keyboard.press('ArrowLeft');
  await nextFrames(page);
  await page.waitForTimeout(100);
  const kept = await place();
  assert.ok(Math.abs(kept.top - moved.top) < 1, `after a scroll: the paragraph moved from ${moved.top} to ${kept.top}`);
  assert.equal(await bodyWidth(page), 38 * em + 'px');
  // The element that the page keeps in place: the first small element under
  // the bar, found as theme.js finds it.
  const markAnchor = () => page.evaluate(() => {
    delete document.querySelector('[data-place-probe]')?.dataset.placeProbe;
    const top = document.getElementById('reading-bar').getBoundingClientRect().bottom + 1;
    const column = document.body.getBoundingClientRect();
    for (let y = top; y < innerHeight * 2 / 3; y += 12) {
      for (const share of [0.5, 0.25, 0.1]) {
        for (const node of document.elementsFromPoint(column.left + column.width * share, y)) {
          if (node === document.body || node === document.documentElement) break;
          if (node.closest('#reading-bar, .reading-popover')) continue;
          if (node.getBoundingClientRect().height < innerHeight / 2) {
            node.dataset.placeProbe = '';
            return true;
          }
        }
      }
    }
    throw new Error('no element under the bar');
  });
  const change = async (key) => {
    if (!(await slider.isVisible())) await widthToggle(page).click();
    await slider.focus();
    await page.keyboard.press(key);
    await nextFrames(page);
    await page.waitForTimeout(100);
  };
  // The anchor of a run disappears between two changes: a new run starts
  // and keeps the place of a new anchor.
  await markAnchor();
  await page.evaluate(() => {
    const node = document.querySelector('[data-place-probe]');
    node.dataset.hiddenProbe = '';
    node.style.display = 'none';
  });
  await nextFrames(page);
  await markAnchor();
  const shown = await place();
  await change('ArrowRight');
  const afterHidden = await place();
  assert.ok(Math.abs(afterHidden.top - shown.top) < 1, `after the anchor went away: the paragraph moved from ${shown.top} to ${afterHidden.top}`);
  await page.evaluate(() => {
    const node = document.querySelector('[data-hidden-probe]');
    node.style.removeProperty('display');
    delete node.dataset.hiddenProbe;
  });
  // A resize that narrows the column reflows the text and moves the place.
  // WebKit keeps scrollY, but the next change keeps the place shown after
  // the resize, not the one before it.
  await change('End');
  const column = () => page.evaluate(() => document.body.getBoundingClientRect().width);
  const wide = await column();
  const size = page.viewportSize();
  await page.setViewportSize({width: 700, height: 900});
  await nextFrames(page);
  await page.waitForTimeout(100);
  assert.ok(await column() < wide - 40, `the resize must narrow the column from ${wide} px`);
  await markAnchor();
  const resized = await place();
  await change('ArrowLeft');
  const afterResize = await place();
  assert.ok(Math.abs(afterResize.top - resized.top) < 1, `after a resize: the paragraph moved from ${resized.top} to ${afterResize.top}`);
  await page.setViewportSize(size);
  await nextFrames(page);
  if (!(await slider.isVisible())) await widthToggle(page).click();
  await page.getByRole('button', {name: 'Reset text width'}).click();
  await nextFrames(page);
  assert.equal(await bodyWidth(page), 38 * em + 'px');
  await page.keyboard.press('Escape');
  await page.evaluate(() => delete document.querySelector('[data-place-probe]').dataset.placeProbe);
}

// Each bar icon is tinted while its pop-up is open, and only then.
async function tints(page) {
  const shown = [];
  for (const name of ['toc', 'width', 'theme', 'more']) {
    const selector = `#reading-bar .reading-${name}-toggle`;
    if (await page.locator(selector).isVisible()) shown.push(selector);
  }
  assert.ok(shown.length >= 1, 'At least one pop-up icon');
  const tinted = async () => page.evaluate(selectors => selectors.filter(selector =>
    getComputedStyle(document.querySelector(selector)).backgroundColor !== 'rgba(0, 0, 0, 0)'), shown);
  const expect = async (want, step) => {
    await page.mouse.move(5, 600);
    await page.waitForFunction(([selectors, want]) => JSON.stringify(selectors.filter(selector =>
      getComputedStyle(document.querySelector(selector)).backgroundColor !== 'rgba(0, 0, 0, 0)')) === JSON.stringify(want),
      [shown, want], {timeout: 2000}).catch(() => {});
    assert.deepEqual(await tinted(), want, step);
  };
  for (const selector of shown) {
    await page.locator(selector).click();
    await expect([selector], 'open ' + selector);
    await page.keyboard.press('Escape');
    await expect([], 'Escape closes ' + selector);
  }
  if (shown.length < 2) return;
  await page.locator(shown[0]).click();
  await expect([shown[0]], 'open ' + shown[0]);
  await page.locator(shown[1]).click();
  await expect([shown[1]], 'switch to ' + shown[1]);
  await page.keyboard.press('Escape');
  await expect([], 'Escape after a switch');
}

// The single page follows the section that reaches the top third of the window.
async function followReader(page) {
  const title = () => page.locator('#reading-bar .reading-title').evaluate(node =>
    [...node.childNodes].filter(child => !child.matches?.('.reading-quiet')).map(child => child.textContent).join('').replace(/\s+/g, ' ').trim());
  const marked = () => contents(page).locator('[aria-current]').evaluateAll(nodes =>
    nodes.map(node => [node.getAttribute('href'), node.getAttribute('aria-current')]));
  const bookTitle = (await page.locator('.book > .titlepage .title').first().textContent()).trim();
  const settle = async (expected) => {
    await page.waitForFunction(([href]) =>
      document.querySelector('#reading-contents [aria-current="location"]')?.getAttribute('href') === href, [expected]);
  };
  await page.evaluate(() => scrollTo(0, 0));
  await settle('#' + await page.locator('.book').getAttribute('id'));
  assert.equal(await title(), bookTitle);

  const place = async (id, offset) => page.evaluate(([id, offset]) => {
    const target = document.getElementById(id);
    scrollBy(0, target.getBoundingClientRect().top - (innerHeight / 3 + offset));
  }, [id, offset]);
  await place('section-reading-inline', -20);
  await settle('#section-reading-inline');
  assert.equal(await title(), '2.2.1. A subsection on the same page');
  assert.deepEqual(await marked(), [['#section-reading-inline', 'location']]);
  await place('section-reading-inline', 20);
  await settle('#section-reading-navigation');
  assert.equal(await title(), '2.2. Reading navigation');
  assert.deepEqual(await marked(), [['#section-reading-navigation', 'location']]);
  // The bar keeps the language of a Lojban title.
  await place('chapter-language-boundaries', -5);
  await settle('#chapter-language-boundaries');
  assert.equal(await title(), 'Chapter 4. Effective language for coi');
  assert.equal(await page.locator('#reading-bar .reading-title [lang="jbo"]').textContent(), 'coi');
  assert.equal(await page.locator('#reading-bar .reading-title [id]').count(), 0);

  await place('section-reading-navigation', -20);
  await settle('#section-reading-navigation');
  await tocToggle(page).click();
  await contents(page).waitFor();
  const entry = contents(page).locator('[aria-current="location"]');
  assert.equal(await entry.evaluate(node => node.closest('details').open), true);
  await page.waitForFunction(() => {
    const panel = document.querySelector('#reading-contents');
    const row = panel.querySelector('[aria-current]').getBoundingClientRect();
    const list = panel.querySelector('ol').getBoundingClientRect();
    return row.top >= list.top - 1 && row.bottom <= list.bottom + 1;
  });
  await contents(page).getByRole('button', {name: 'Close contents'}).click();
  await contents(page).waitFor({state: 'hidden'});
}

async function checkFocus(locator) {
  assert.deepEqual(await locator.evaluate(node => {
    const style = getComputedStyle(node);
    return [node === document.activeElement, style.outlineWidth, style.outlineStyle];
  }), [true, '2px', 'solid']);
}

async function keyboard(page) {
  await page.keyboard.press('Tab');
  const skip = page.getByRole('link', {name: 'Skip to text'});
  await checkFocus(skip);
  await page.keyboard.press('Enter');
  assert.equal(await page.evaluate(() => document.activeElement.id), 'text');
  await skip.focus();
  await page.keyboard.press('Tab');
  await checkFocus(tocToggle(page));
  await page.keyboard.press('Enter');
  await contents(page).waitFor();
  await page.keyboard.press('Tab');
  await checkFocus(contents(page).getByRole('button', {name: 'Close contents'}));
  await page.keyboard.press('Escape');
  await contents(page).waitFor({state: 'hidden'});
  await checkFocus(tocToggle(page));

  for (const name of [/^Previous: /, /^Next: /, 'About this book', 'Source on GitHub']) {
    await page.keyboard.press('Tab');
    await checkFocus(page.getByRole('navigation', {name: 'Book'}).getByRole('link', {name}));
  }
  await page.keyboard.press('Tab');
  await checkFocus(widthToggle(page));
  await page.keyboard.press('Enter');
  await page.keyboard.press('Tab');
  await checkFocus(page.getByRole('slider', {name: 'Text width'}));
  await page.keyboard.press('Escape');
  await page.locator('#reading-width').waitFor({state: 'hidden'});
  await checkFocus(widthToggle(page));
  await page.keyboard.press('Tab');
  const {toggle, menu} = themeControls(page);
  await checkFocus(toggle);
  await page.keyboard.press('Enter');
  await page.keyboard.press('Tab');
  await checkFocus(menu.getByRole('button', {name: 'Automatic', exact: true}));
  await page.keyboard.press('Escape');
  await menu.waitFor({state: 'hidden'});
  await checkFocus(toggle);
}

async function originalLandmarks(page, url, single) {
  assert.equal(await page.getByRole('main').count(), 1);
  const title = page.locator('.reading-title');
  assert.equal(await title.evaluate(node => node.lastChild.textContent.trim()), (await page.title()).trim());
  if (single) {
    assert.equal(await page.locator('#reading-end').count(), 0);
    assert.equal(await page.locator('#reading-full-contents[role="doc-toc"]').count(), 1);
  } else {
    const headings = page.getByRole('main').getByRole('heading');
    assert.equal(await headings.first().evaluate(node => node.localName), 'h1');
    const chapter = headings.first().getByRole('link');
    assert.match(await chapter.getAttribute('href'), /\/?.*chapter-.*\.html$/);
    assert.equal(await page.locator('#reading-end a[rel]').count(), 2);
    const bar = page.locator('#reading-bar');
    for (const rel of ['prev', 'next']) {
      const link = bar.locator(`a[rel="${rel}"]`);
      const end = page.locator(`#reading-end a[rel="${rel}"]`);
      assert.equal(await link.getAttribute('href'), await end.getAttribute('href'));
      assert.ok((await link.getAttribute('title')).endsWith(await end.evaluate(node => node.lastChild.textContent.trim())));
    }
    const anchor = await page.locator('main section[id]').first().getAttribute('id');
    await page.goto(new URL('#' + anchor, url).href);
    const barBottom = (await bar.boundingBox()).height;
    assert.ok((await page.locator('main section[id]').first().boundingBox()).y >= barBottom);
    if (new URL(url).pathname.endsWith('/section-reading-navigation.html')) {
      await page.goto(new URL('section-reading-nested.html', url).href);
      const outline = await page.locator('main h1, main h2, main h3').evaluateAll(
        headings => headings.slice(0, 2).map(heading => heading.localName));
      assert.deepEqual(outline, ['h1', 'h2']);
    }
  }
}

async function readingPage(browser, url, {single, narrow, flags, colorScheme}) {
  const context = await browser.newContext({
    colorScheme, forcedColors: flags.forced ? 'active' : 'none',
    javaScriptEnabled: !flags.noScript,
    viewport: {width: narrow ? 390 : 1366, height: 900},
    serviceWorkers: 'block',
  });
  try {
    const page = await context.newPage();
    await page.goto(url);
    const bar = page.locator('#reading-bar');
    const barBox = await bar.boundingBox();
    assert.equal(barBox.height, 44);
    assert.equal(barBox.x, 0);
    const right = await bar.locator('.reading-right').boundingBox();
    assert.ok(right.y >= barBox.y && right.y + right.height <= barBox.y + barBox.height,
      'The right-hand controls must fit inside the bar');
    if (!narrow) {
      const github = await bar.getByRole('link', {name: 'Source on GitHub'}).locator('svg').boundingBox();
      assert.deepEqual([github.width, github.height], [18, 18]);
      if (!flags.noScript) {
        const theme = await bar.getByRole('button', {name: 'Colour theme'}).locator('svg:visible').boundingBox();
        const contentsIcon = await tocToggle(page).locator('svg').boundingBox();
        assert.ok(Math.abs(theme.y + theme.height / 2 - contentsIcon.y - contentsIcon.height / 2) < 0.1,
          'The theme and Contents icons must have the same vertical center');
      }
    }
    const band = await page.locator('.reading-middle').boundingBox();
    assert.ok(Math.abs(band.x + band.width / 2 - page.viewportSize().width / 2) < 1);
    const tocBox = await tocToggle(page).boundingBox();
    assert.deepEqual([tocBox.width, tocBox.height], [40, 40]);
    assert.equal(await bar.evaluate(node => getComputedStyle(node).position), 'fixed');

    if (!flags.noScript && !narrow && !single && !flags.forced && colorScheme === 'light' && url.startsWith('http')) {
      await originalLandmarks(page, url, single);
      // Reload to start from the first item in the sequential focus order.
      await page.goto(url);
      await page.reload();
      await keyboard(page);
    }
    if (single) await originalLandmarks(page, url, single);
    if (!flags.noScript && !narrow && !flags.forced && colorScheme === 'light') {
      if (single) await followReader(page);
      await textWidth(page, url, url.startsWith('file:'));
      if (single) await keepsPlace(page);
    }
    if (single && flags.noScript) {
      assert.equal(await contents(page).locator('[aria-current]').count(), 0);
    }
    if (narrow || flags.noScript) {
      assert.equal(await widthToggle(page).isVisible(), false);
    }

    // The observer reports the reader's position after the first layout.
    if (single && !flags.noScript) await contents(page).locator('[aria-current="location"]').waitFor({state: 'attached'});
    if (!flags.forced) await tints(page);
    await tocToggle(page).click();
    await contents(page).waitFor();
    assert.equal(await contents(page).getAttribute('role'), 'doc-toc');
    if (!flags.forced) {
      // With script, no screen :has() rule applies in any style sheet: in
      // Chromium it restyles the whole single page after every change to
      // the bar title. A file: page cannot read its style rules.
      if (url.startsWith('http')) assert.deepEqual(await page.evaluate(() => {
        const active = [];
        const inert = media => /scripting:\s*none/.test(media) || /^\s*print\s*$/.test(media);
        const walk = (rules, media, where) => {
          for (const rule of rules) {
            if (rule.selectorText?.includes(':has(') && !inert(media)) active.push(where + ': ' + rule.selectorText);
            if (rule.cssRules) walk(rule.cssRules, rule.conditionText ? media + ' ' + rule.conditionText : media, where);
          }
        };
        let read = 0;
        for (const sheet of document.styleSheets) {
          walk(sheet.cssRules, sheet.media.mediaText, sheet.href || 'inline style');
          read++;
        }
        if (read < 4) active.push('only ' + read + ' style sheets');
        return active;
      }), []);
    }
    const chapters = contents(page).locator('details');
    if (single) {
      assert.ok(await chapters.count() >= 2);
      // Only the chapter of the current section opens.
      assert.equal(await contents(page).locator('details[open]').count(),
        await contents(page).locator('details [aria-current="location"]').count());
    } else {
      assert.equal(await chapters.count(), 1);
      assert.equal(await chapters.first().getAttribute('open'), 'open');
      assert.equal(await current(page).count(), 1);
      assert.ok(await contents(page).getByRole('link', {name: 'Title page and full contents'}).isVisible());
    }
    if (flags.forced) {
      await page.waitForFunction(() => matchMedia('(forced-colors: active)').matches);
      const [active, sample] = await current(page).evaluate(node => {
        const probe = document.createElement('span');
        probe.style.cssText = 'color: HighlightText; background-color: Highlight; forced-color-adjust: none';
        document.body.append(probe);
        const colors = item => {
          const css = getComputedStyle(item);
          return [css.color, css.backgroundColor];
        };
        const values = [colors(node), colors(probe)];
        probe.remove();
        return values;
      });
      assert.deepEqual(active, sample);
    }
    if (screenshots && !flags.noScript && !flags.forced && !url.startsWith('file:')) {
      mkdirSync(screenshots, {recursive: true});
      await page.screenshot({path: join(screenshots, `${engine}-${single ? 'single' : 'section'}-${narrow ? 'phone' : 'desktop'}-${colorScheme}.png`)});
    }
    if (single && !flags.noScript) {
      await chapters.first().locator('summary').click();
      const link = chapters.first().getByRole('link').last();
      const href = await link.getAttribute('href');
      await link.click();
      await contents(page).waitFor({state: 'hidden'});
      assert.equal(new URL(page.url()).hash, href);
    } else {
      await contents(page).getByRole('button', {name: 'Close contents'}).click();
      await contents(page).waitFor({state: 'hidden'});
    }

    if (narrow) {
      const more = page.getByRole('button', {name: 'More', exact: true});
      await more.click();
      const panel = page.locator('#reading-more');
      assert.equal(await panel.getByRole('link', {name: 'About this book'}).getAttribute('href'), 'http://www.lojban.org/cll');
      assert.equal(await panel.getByRole('link', {name: 'Source on GitHub'}).getAttribute('href'), expectedSource);
      assert.equal(await panel.getByRole('button', {name: 'Automatic'}).isVisible(), !flags.noScript);
      if (!flags.noScript) {
        const buttons = panel.getByRole('button');
        const links = panel.getByRole('link');
        const dimensions = row => row.evaluate(node => {
          const {fontSize, lineHeight, textAlign} = getComputedStyle(node);
          const {width, height} = node.getBoundingClientRect();
          return {fontSize, lineHeight, textAlign, width, height};
        });
        const link = await dimensions(links.first());
        for (const button of await buttons.all()) {
          assert.deepEqual(await dimensions(button), link, 'Theme choices must match the link rows');
        }
      }
      await page.mouse.click(1, 100);
      await panel.waitFor({state: 'hidden'});
    }
    if (flags.noScript) {
      assert.equal(await page.locator('.reading-theme-toggle').isVisible(), false);
    } else {
      const {toggle, menu} = themeControls(page);
      await chooseTheme(page, colorScheme === 'dark' ? 'Light' : 'Dark');
      assert.equal(await page.locator('html').getAttribute('data-theme'), colorScheme === 'dark' ? 'light' : 'dark');
      assert.equal(await menu.isVisible(), false);
      assert.equal(await toggle.evaluate(node => node === document.activeElement), true);
    }
    if (engine === 'chromium' && !narrow && !flags.noScript && !flags.forced) {
      await page.emulateMedia({media: 'print'});
      for (const selector of ['#reading-bar', '#reading-end', '#reading-contents', '#reading-skip']) {
        assert.equal(await page.locator(selector).isVisible(), false, selector);
      }
      await page.emulateMedia({media: 'screen'});
      await page.setViewportSize({width: 760, height: 450});
      assert.equal(await bar.evaluate(node => getComputedStyle(node).position), 'absolute');
    }
  } finally {
    await context.close();
  }
}

async function main() {
  assert.ok(['chromium', 'webkit'].includes(engine));
  assert.equal(urls.length, 4, 'Pass the section and single-page URLs and their local file paths');
  const browser = await playwright[engine].launch();
  try {
    for (const [index, source] of urls.entries()) {
      const single = index % 2 === 1;
      const url = index < 2 ? source : pathToFileURL(resolve(source)).href;
      for (const narrow of [false, true]) {
        for (const colorScheme of ['light', 'dark']) {
          const modes = [{}, {noScript: true}];
          if (engine === 'chromium' && !single && index === 0) modes.push({forced: true});
          for (const flags of modes) {
            const label = [engine, index < 2 ? 'http' : 'file', single ? 'single' : 'section',
              narrow ? 'phone' : 'desktop', colorScheme, flags.noScript ? 'no script' : flags.forced ? 'forced' : 'script'].join(' ');
            try {
              await readingPage(browser, url, {single, narrow, flags, colorScheme});
            } catch (error) {
              throw new Error(label, {cause: error});
            }
            console.log(label, 'passed');
          }
        }
      }
    }
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
