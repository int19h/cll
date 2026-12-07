const assert = require('node:assert/strict');
const {pathToFileURL} = require('node:url');
const {resolve, join} = require('node:path');
const {mkdirSync} = require('node:fs');
const {themeControls, chooseTheme} = require('./reading-theme-controls.cjs');
const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [engine, ...urls] = process.argv.slice(2);
const screenshots = process.env.READING_BAR_SCREENSHOTS;
const tocToggle = page => page.getByRole('button', {name: 'Table of contents', exact: true});
const contents = page => page.locator('#reading-contents');
const current = page => contents(page).locator('[aria-current="page"]');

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

    await tocToggle(page).click();
    await contents(page).waitFor();
    assert.equal(await contents(page).getAttribute('role'), 'doc-toc');
    const chapters = contents(page).locator('details');
    if (single) {
      assert.ok(await chapters.count() >= 2);
      assert.equal(await contents(page).locator('details[open]').count(), 0);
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
      assert.equal(await panel.getByRole('link', {name: 'Source on GitHub'}).getAttribute('href'), 'https://github.com/int19h/cll');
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
