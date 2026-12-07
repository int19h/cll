const assert = require('node:assert/strict');
const {join} = require('node:path');
const {mkdirSync} = require('node:fs');
const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [engine, sectionUrl, singleUrl] = process.argv.slice(2);
const screenshots = process.env.READING_BAR_SCREENSHOTS;

async function focusedRow(page) {
  return page.locator('#reading-contents').evaluate(async panel => {
    await new Promise(requestAnimationFrame);
    const row = document.activeElement;
    const list = panel.querySelector('ol');
    if (row === list) return {scroller: true};
    if (!panel.contains(row) || !row.matches('a, summary')) return null;
    const heading = panel.querySelector('.reading-popover-head').getBoundingClientRect();
    const panelBox = panel.getBoundingClientRect();
    const rect = row.getBoundingClientRect();
    return {
      label: row.textContent.trim().replace(/\s+/g, ' '),
      top: rect.top,
      bottom: rect.bottom,
      visibleTop: heading.bottom,
      visibleBottom: Math.min(panelBox.top + panel.clientTop + panel.clientHeight, innerHeight),
      scrollTop: panel.scrollTop + list.scrollTop,
    };
  });
}

async function checkVisibility(page, url, single) {
  const edition = single ? 'single' : 'section';
  await page.goto(url);
  await page.evaluate(() => document.fonts.ready);
  await page.getByRole('button', {name: 'Table of contents', exact: true}).click();
  const panel = page.locator('#reading-contents');
  const close = panel.getByRole('button', {name: 'Close contents'});
  if (single) {
    // Open a chapter so both links and chapter summaries appear in the walk.
    await panel.locator('details').first().evaluate(chapter => { chapter.open = true; });
  } else {
    const current = panel.locator('[aria-current="page"]');
    await page.waitForFunction(() => {
      const panel = document.querySelector('#reading-contents');
      const row = panel.querySelector('[aria-current="page"]').getBoundingClientRect();
      return row.top >= panel.querySelector('.reading-popover-head').getBoundingClientRect().bottom - 1 &&
        row.bottom <= panel.getBoundingClientRect().bottom;
    });
    assert.equal(await current.count(), 1);
  }

  await close.focus();
  const count = Math.min(46, await panel.locator('a:visible, summary:visible').count());
  assert.ok(count > 4, 'The list must have enough entries to exercise scrolling');
  const problems = [];
  let maxScroll = 0;
  let screenshotTaken = false;
  for (const [key, steps] of [['Tab', count], ['Shift+Tab', count - 1]]) {
    for (let step = 0; step < steps; step++) {
      await page.keyboard.press(key);
      let row = await focusedRow(page);
      // Firefox can give the scroll area itself a tab stop before its rows.
      if (row?.scroller) {
        await page.keyboard.press(key);
        row = await focusedRow(page);
      }
      assert.ok(row && !row.scroller, `Expected Contents row on ${edition}, ${key} step ${step + 1}`);
      maxScroll = Math.max(maxScroll, row.scrollTop);
      const unobscured = row.top >= row.visibleTop - 1 && row.bottom <= row.visibleBottom + 1;
      if (!unobscured) problems.push({key, ...row});
      if (screenshots && !screenshotTaken && key === 'Shift+Tab' && unobscured &&
          row.scrollTop > 0 && row.top - row.visibleTop < 12) {
        mkdirSync(screenshots, {recursive: true});
        await page.screenshot({path: join(screenshots, `${engine}-${edition}-focused.png`)});
        screenshotTaken = true;
      }
    }
  }

  const firstRow = await focusedRow(page);
  assert.ok(maxScroll > firstRow.scrollTop, 'The test must scroll down and back up');
  assert.deepEqual(problems, [], `${engine} ${edition}: Contents hid ${problems.length} focused rows`);
  console.log(`${engine} ${edition}: ${2 * count - 1} focused rows fully visible; scrolled ${maxScroll}px`);
}

async function main() {
  assert.ok(['chromium', 'webkit', 'firefox'].includes(engine));
  assert.ok(sectionUrl && singleUrl, 'Pass the section and single-page URLs');
  const browser = await playwright[engine].launch();
  const problems = [];
  try {
    for (const [url, single] of [[sectionUrl, false], [singleUrl, true]]) {
      const context = await browser.newContext({
        viewport: {width: 900, height: Number(process.env.CONTENTS_TEST_HEIGHT || 300)},
        serviceWorkers: 'block',
      });
      try {
        await checkVisibility(await context.newPage(), url, single);
      } catch (error) {
        problems.push(error);
        console.error(error);
      } finally {
        await context.close();
      }
    }
  } finally {
    await browser.close();
  }
  if (problems.length) process.exitCode = 1;
}

main().catch(error => { console.error(error); process.exitCode = 1; });
