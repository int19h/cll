// The comparison pages' reading bar on pages that use a release's own CSS.
// 1. Keyboard focus in the Contents pop-up is never under its heading or
//    outside the list, going down with Tab and back with Shift+Tab, with
//    and without script.
// 2. A Contents link lands its heading below the bar, at the default text
//    size (with and without script) and at 200% text (with script).
// Usage: node tests/browser-diff-reading-bar.cjs ENGINE PAGE...
const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [engine, ...pages] = process.argv.slice(2);
// DIFF_BAR_ONLY=focus or landing runs one of the two checks.
const only = process.env.DIFF_BAR_ONLY;
const urlOf = path => /^[a-z]+:/.test(path) ? path : pathToFileURL(resolve(path)).href;

// Large text: Chromium sets the browser's default size. Playwright's WebKit
// cannot, so there the bar's own medium size is raised to the same 32px.
async function largeText(context, page) {
  if (engine === 'chromium') {
    const cdp = await context.newCDPSession(page);
    await cdp.send('Page.setFontSizes', {fontSizes: {standard: 32}});
  } else {
    await page.addInitScript(() => {
      document.addEventListener('DOMContentLoaded', () => {
        const style = document.createElement('style');
        style.textContent = '#diff-reading-bar, #diff-reading-contents, .diff-reading-space { font-size: 32px !important; }';
        document.head.append(style);
      });
    });
  }
}

async function focusWalk(browser, url, {width, height, script}) {
  const context = await browser.newContext({viewport: {width, height}, javaScriptEnabled: script});
  const page = await context.newPage();
  await page.route(/^https?:/, route => route.abort());
  await page.goto(url);
  const button = page.getByRole('button', {name: 'Table of contents', exact: true});
  await button.focus();
  await page.keyboard.press('Enter');
  await page.locator('#diff-reading-contents').waitFor({state: 'visible'});
  const hidden = [];
  let links = 0;
  for (const [key, steps] of [['Tab', 70], ['Shift+Tab', 60]]) {
    for (let step = 0; step < steps; step++) {
      await page.keyboard.press(key);
      // Let the browser finish scrolling the list to the focused link.
      await page.waitForTimeout(60);
      const seen = await page.evaluate(() => {
        const contents = document.getElementById('diff-reading-contents');
        const link = document.activeElement;
        if (!contents.contains(link) || link.tagName !== 'A') return null;
        const head = contents.querySelector('.diff-reading-head').getBoundingClientRect();
        const list = contents.querySelector('.diff-reading-list').getBoundingClientRect();
        const outer = contents.getBoundingClientRect();
        const top = Math.max(head.bottom, list.top, outer.top);
        const bottom = Math.min(list.bottom, outer.bottom);
        const box = link.getBoundingClientRect();
        return {href: link.getAttribute('href'), top: box.top, bottom: box.bottom,
          shown: box.top >= top - 0.5 && box.bottom <= bottom + 0.5, area: [top, bottom]};
      });
      if (!seen) continue;
      links++;
      if (!seen.shown) hidden.push(`${key} ${seen.href} at ${seen.top.toFixed(1)}-${seen.bottom.toFixed(1)}, list ${seen.area.map(n => n.toFixed(1)).join('-')}`);
    }
  }
  await context.close();
  assert.ok(links >= 100, `only ${links} focused links`);
  return {links, hidden};
}

async function landing(browser, url, {size, script}) {
  const context = await browser.newContext({viewport: {width: 1600, height: 1080}, javaScriptEnabled: script});
  const page = await context.newPage();
  await page.route(/^https?:/, route => route.abort());
  if (size === 32) await largeText(context, page);
  await page.goto(url);
  const results = [];
  const hrefs = await page.locator('#diff-reading-contents a[href^="#"]').evaluateAll(links => links.map(link => link.getAttribute('href').slice(1)));
  for (const target of [0.3, 0.55, 0.85].map(share => hrefs[Math.floor(hrefs.length * share)])) {
    await page.getByRole('button', {name: 'Table of contents', exact: true}).click();
    const link = page.locator(`#diff-reading-contents a[href="#${target}"]`).first();
    await link.focus();
    await page.keyboard.press('Enter');
    await page.waitForFunction(id => location.hash === '#' + id, target);
    await page.waitForTimeout(300);
    const where = await page.evaluate(id => {
      const bar = document.getElementById('diff-reading-bar').getBoundingClientRect();
      const heading = document.getElementById(decodeURIComponent(id)).getBoundingClientRect();
      return {bar: bar.bottom, heading: heading.top, open: !!document.querySelector(':popover-open')};
    }, target);
    results.push(where);
    assert.ok(where.heading >= where.bar - 0.5,
      `${size}px text, script ${script}: #${target} starts at ${where.heading.toFixed(1)}, under the bar that ends at ${where.bar.toFixed(1)}`);
    if (where.open) await page.keyboard.press('Escape');
  }
  await context.close();
  return results;
}

(async () => {
  assert.ok(pages.length, 'Pass comparison pages');
  const browser = await playwright[engine].launch();
  try {
    for (const path of pages) {
      const url = urlOf(path);
      for (const options of only === 'landing' ? [] : [{width: 390, height: 800, script: true}, {width: 1366, height: 800, script: false}]) {
        const {links, hidden} = await focusWalk(browser, url, options);
        console.log(engine, path, 'focus', JSON.stringify(options), links, 'links');
        assert.deepEqual(hidden, [], `${engine} ${path} ${JSON.stringify(options)}: focused links not fully visible`);
      }
      for (const options of only === 'focus' ? [] : [{size: 16, script: true}, {size: 16, script: false}, {size: 32, script: true}]) {
        const results = await landing(browser, url, options);
        console.log(engine, path, 'landing', JSON.stringify(options), JSON.stringify(results));
      }
    }
  } finally {
    await browser.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
