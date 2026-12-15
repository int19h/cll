// Open local DocBook comparison pages directly from disk (file://) without
// symlinks or an HTTP server, and check that their stylesheets, images,
// reading bar, and word cards load from ../xhtml_no_chunks/ (issues #405, #458).
//
// Usage: node tests/browser-local-comparison.cjs chromium|firefox|webkit PAGE...

'use strict';

const assert = require('node:assert/strict');
const {existsSync} = require('node:fs');
const {dirname, join, resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

async function checkPage(browser, engine, filePath) {
  const resolved = resolve(filePath);
  const dir = dirname(resolved);
  // Ensure the comparison folder itself holds no copied or symlinked assets:
  // every asset must come from ../xhtml_no_chunks/.
  assert(!existsSync(join(dir, 'final.css')), `${dir} must not contain its own final.css`);
  assert(!existsSync(join(dir, 'assets')), `${dir} must not contain its own assets/`);

  const context = await browser.newContext({
    viewport: {width: 1024, height: 768},
    serviceWorkers: 'block',
  });
  const page = await context.newPage();
  const pageErrors = [];
  const failedRequests = [];
  page.on('pageerror', error => pageErrors.push(String(error)));
  page.on('requestfailed', req => failedRequests.push(`${req.url()} (${req.failure()?.errorText})`));

  try {
    await page.goto(pathToFileURL(resolved).href, {waitUntil: 'load'});
    await page.evaluate(() => document.fonts.ready);

    const state = await page.evaluate(() => {
      const sheets = [...document.styleSheets]
        .filter(sheet => sheet.href)
        .map(sheet => sheet.href);
      const added = document.querySelector('span.added');
      const deleted = document.querySelector('span.deleted');
      const banner = document.querySelector('.diff-banner');
      const bar = document.getElementById('diff-reading-bar');
      const img = document.querySelector('img[src*="../xhtml_no_chunks/assets/media/"]');
      return {
        sheets,
        hasOfflineReady: document.documentElement.hasAttribute('data-offline'),
        bannerDisplay: banner ? getComputedStyle(banner).display : null,
        barPosition: bar ? getComputedStyle(bar).position : null,
        bodyMaxWidth: getComputedStyle(document.body).maxWidth,
        addedBg: added ? getComputedStyle(added).backgroundColor : null,
        deletedDecoration: deleted ? getComputedStyle(deleted).textDecorationLine : null,
        imageLoaded: img ? (img.complete && img.naturalWidth > 0) : null,
      };
    });

    assert.deepEqual(pageErrors, [], `${engine} ${filePath} had page errors`);
    assert.deepEqual(failedRequests, [], `${engine} ${filePath} had failed asset requests`);
    assert(
      state.sheets.some(href => href.endsWith('/xhtml_no_chunks/final.css')),
      `${engine} ${filePath} did not load ../xhtml_no_chunks/final.css: ${state.sheets}`,
    );
    assert(
      state.sheets.some(href => href.endsWith('/xhtml_no_chunks/assets/css/word-cards.css')),
      `${engine} ${filePath} did not load ../xhtml_no_chunks/assets/css/word-cards.css: ${state.sheets}`,
    );
    assert.equal(state.hasOfflineReady, false, 'comparison page must not register the offline worker');
    assert.equal(state.bannerDisplay, 'block', 'comparison banner must be styled');
    assert.equal(state.barPosition, 'fixed', 'comparison reading bar must be fixed on screen');
    assert.equal(state.addedBg, 'rgb(151, 242, 149)', 'added span must use cll.diff.styles background');
    assert(state.deletedDecoration?.includes('line-through'), 'deleted span must be struck through');
    assert.equal(state.imageLoaded, true, 'chapter image must load from ../xhtml_no_chunks/assets/media/');

    // Open the comparison reading-bar contents pop-up and close it.
    const tocButton = page.getByRole('button', {name: 'Table of contents', exact: true});
    await tocButton.click();
    await page.locator('#diff-reading-contents').waitFor({state: 'visible'});
    await page.keyboard.press('Escape');

    // Activate glossary links on the comparison page (including an added
    // word link when present, which is required on the CI fixture) and make
    // sure that word cards load definitions from ../xhtml_no_chunks/.
    const isFixture = (await page.locator('#chapter-word-card-test').count()) > 0;
    if (isFixture) {
      assert(
        (await page.locator('div.added a.glossterm[href="#valsi-klama"]').count()) > 0,
        'fixture comparison page must contain div.added a.glossterm[href="#valsi-klama"]',
      );
    }
    const addedLinks = page.locator('.added a.glossterm[href^="#valsi-"]:visible');
    const allLinks = page.locator('a.glossterm[href^="#valsi-"]:visible');
    const targets = [];
    if ((await addedLinks.count()) > 0) {
      targets.push({label: 'added word link (hover)', locator: addedLinks.first(), mode: 'hover'});
    } else {
      targets.push({label: 'first word link (hover)', locator: allLinks.first(), mode: 'hover'});
    }
    const secondIndex = (await allLinks.count()) > 1 ? 1 : 0;
    targets.push({label: 'word link (keyboard focus)', locator: allLinks.nth(secondIndex), mode: 'keyboard'});

    for (const target of targets) {
      // Scroll to the center of the viewport so the fixed reading bar never covers the link.
      await target.locator.evaluate(el => el.scrollIntoView({block: 'center'}));
      if (target.mode === 'hover') {
        await page.mouse.move(1, 1);
        await target.locator.hover();
      } else {
        await page.mouse.move(1, 1);
        await page.evaluate(() => {
          if (document.activeElement && typeof document.activeElement.blur === 'function') {
            document.activeElement.blur();
          }
        });
        await page.keyboard.press('Shift');
        await target.locator.focus();
      }
      const card = page.locator('#cll-word-card');
      await card.waitFor({state: 'visible', timeout: 10000});
      const cardInfo = await card.evaluate(el => ({
        role: el.getAttribute('role'),
        position: getComputedStyle(el).position,
        text: el.textContent.trim(),
      }));
      assert.equal(cardInfo.role, 'dialog');
      assert.equal(cardInfo.position, 'fixed', 'word-cards.css must style #cll-word-card');
      assert(cardInfo.text.length > 10, `word card for ${target.label} had empty definition: ${cardInfo.text}`);
      await page.keyboard.press('Escape');
      await card.waitFor({state: 'detached'});
    }

    assert.deepEqual(pageErrors, [], `${engine} ${filePath} had page errors after opening word cards`);
    assert.deepEqual(failedRequests, [], `${engine} ${filePath} had failed requests after opening word cards`);
    console.log(`${engine}: ${filePath} opened from disk with styles, reading bar, and word cards`);
  } finally {
    await context.close();
  }
}

async function main() {
  const [engine, ...files] = process.argv.slice(2);
  assert(
    ['chromium', 'firefox', 'webkit'].includes(engine) && files.length > 0,
    'Usage: node tests/browser-local-comparison.cjs chromium|firefox|webkit PAGE...',
  );
  const browser = await playwright[engine].launch();
  try {
    for (const file of files) {
      await checkPage(browser, engine, file);
    }
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
