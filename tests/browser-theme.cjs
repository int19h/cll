// Browser regression checks against the chapter and single-page HTML editions.
// Pass the URLs of pages that contain the chapter 2 picture.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
const engine = process.env.PLAYWRIGHT_ENGINE || 'chromium';
const screenshots = process.env.THEME_SCREENSHOTS;
const choices = ['Automatic', 'Light', 'Dark'];
const switchMarkup = '.theme-switch';
const palette = {
  light: ['rgb(255, 255, 255)', 'rgb(0, 0, 0)'],
  dark: ['rgb(27, 27, 26)', 'rgb(228, 225, 218)'],
};
const minimumTarget = 24;
const geometryTolerance = 0.001;

async function checkColors(page, scheme) {
  const [paper, ink] = palette[scheme];
  const colors = await page.evaluate(() => [
    getComputedStyle(document.documentElement).backgroundColor,
    getComputedStyle(document.body).backgroundColor,
    getComputedStyle(document.body).color,
  ]);
  assert.deepEqual(colors, [paper, paper, ink], `Expected the ${scheme} book palette`);
}

async function checkSpacing(page, controls) {
  const link = await page.getByRole('link', {name: 'Book Info Page', exact: true}).first().boundingBox();
  assert.ok(link);
  const linkCenter = {x: link.x + link.width / 2, y: link.y + link.height / 2};
  for (const choice of choices) {
    const button = await controls.getByRole('button', {name: choice, exact: true}).boundingBox();
    assert.ok(button);
    // Browser coordinates can round a 24 px edge just below 24.
    assert.ok(button.width + geometryTolerance >= minimumTarget &&
      button.height + geometryTolerance >= minimumTarget,
      `${choice} is smaller than 24 by 24 CSS px: ${JSON.stringify(button)}`);

    // The info link is short. Its WCAG spacing circle must clear each button.
    if (link.width < minimumTarget || link.height < minimumTarget) {
      const nearestX = Math.max(button.x, Math.min(linkCenter.x, button.x + button.width));
      const nearestY = Math.max(button.y, Math.min(linkCenter.y, button.y + button.height));
      const distance = Math.hypot(linkCenter.x - nearestX, linkCenter.y - nearestY);
      assert.ok(distance + geometryTolerance >= minimumTarget / 2,
        `Book Info Page is too close to ${choice}`);
    }
  }
}

async function checkInk(picture, file) {
  const png = await picture.screenshot();
  if (file) fs.writeFileSync(file, png);
  const result = await picture.evaluate(async (image, base64) => {
    const shot = new Image();
    shot.src = 'data:image/png;base64,' + base64;
    await shot.decode();
    const canvas = document.createElement('canvas');
    canvas.width = shot.naturalWidth;
    canvas.height = shot.naturalHeight;
    const context = canvas.getContext('2d');
    context.drawImage(shot, 0, 0);
    const pixels = context.getImageData(0, 0, canvas.width, canvas.height).data;
    function luminance(offset) {
      const channels = Array.from(pixels.slice(offset, offset + 3), channel => {
        const value = channel / 255;
        return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
      });
      return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
    }
    // The picture has a transparent top-left corner. Its screenshot shows
    // the actual canvas there, even when the browser substitutes colours.
    const background = luminance(0);
    let strongInk = 0;
    for (let offset = 0; offset < pixels.length; offset += 4) {
      const ink = luminance(offset);
      const contrast = (Math.max(ink, background) + 0.05) / (Math.min(ink, background) + 0.05);
      if (contrast >= 3) strongInk++;
    }
    return {strongInk, total: pixels.length / 4};
  }, png.toString('base64'));
  assert.ok(result.strongInk >= result.total * 0.01,
    `Too little ink contrasts with the canvas: ${JSON.stringify(result)}`);
}

async function checkCardHighlight(page) {
  await page.keyboard.press('Shift');
  await page.locator('a.glossterm:visible').first().focus();
  const active = page.locator('.word-card-active');
  await active.waitFor();
  const [word, system] = await active.evaluate(element => {
    const sample = document.createElement('span');
    sample.style.backgroundColor = 'Highlight';
    sample.style.color = 'HighlightText';
    document.body.append(sample);
    const colours = node => {
      const style = getComputedStyle(node);
      return [style.backgroundColor, style.color];
    };
    const result = [colours(element), colours(sample)];
    sample.remove();
    return result;
  });
  assert.deepEqual(word, system);
}

async function checkPage(browser, url, width, scheme, forced, folder) {
  const context = await browser.newContext({
    colorScheme: scheme,
    forcedColors: forced ? 'active' : 'none',
    viewport: {width, height: 900},
    serviceWorkers: 'block',
  });
  try {
    const page = await context.newPage();
    await page.goto(url, {waitUntil: 'domcontentloaded'});
    await page.evaluate(() => document.fonts.ready);
    if (forced) await page.waitForFunction(() => matchMedia('(forced-colors: active)').matches);
    const picture = page.locator('img[src$="/chapter-tour.png"]');
    await picture.evaluate(image => image.decode());
    const controls = page.getByRole('group', {name: 'Colour theme'});
    const button = choice => themeButton(page, choice);
    await checkSpacing(page, controls);
    const infoLink = page.getByRole('link', {name: 'Book Info Page', exact: true}).first();
    await infoLink.focus();
    await page.keyboard.press('Tab');
    assert.equal(await button('Automatic').evaluate(element => element === document.activeElement
      && getComputedStyle(element).outlineStyle === 'solid'
      && getComputedStyle(element).outlineWidth === '2px'), true);

    for (const choice of choices) {
      if (choice !== 'Automatic') await button(choice).click();
      if (!forced) await checkColors(page, choice === 'Automatic' ? scheme : choice.toLowerCase());
      for (const option of choices) {
        assert.equal(await button(option).getAttribute('aria-pressed'), String(option === choice));
        const underline = await button(option).locator('span').evaluate(element =>
          getComputedStyle(element).borderBottomStyle);
        assert.equal(underline, option === choice ? 'none' : 'dashed');
      }
      const imageFile = folder && path.join(folder, `${choice.toLowerCase()}-ink.png`);
      await checkInk(picture, imageFile);
      if (folder) {
        const header = page.locator('.back-to-info-link').first();
        await header.scrollIntoViewIfNeeded();
        const link = await header.boundingBox();
        const group = await controls.boundingBox();
        await page.screenshot({
          path: path.join(folder, `${choice.toLowerCase()}-switch.png`),
          clip: {x: group.x, y: link.y, width: group.width, height: group.y + group.height - link.y + 4},
        });
      }
      if (forced) await checkCardHighlight(page);
    }
  } finally {
    await context.close();
  }
}

function themeButton(page, name) {
  return page.getByRole('group', {name: 'Colour theme'}).getByRole('button', {name, exact: true});
}

async function checkPersistence(context, [chapter, single], scheme) {
  // Sample the preference while the parser is still at the start of the body.
  // A script deferred until after parsing can otherwise pass a paint check.
  await context.route(single, async route => {
    const response = await route.fetch();
    const html = await response.text();
    const probe = `<script>
      window.themeAtBodyStart = document.documentElement.dataset.theme;
      new PerformanceObserver((list, observer) => {
        if (!list.getEntries().some(entry => entry.name === 'first-contentful-paint')) return;
        window.paperAtFirstContentfulPaint = getComputedStyle(document.body).backgroundColor;
        observer.disconnect();
      }).observe({ type: 'paint', buffered: true });
    </script>`;
    assert.match(html, /<body\b[^>]*>/i);
    await route.fulfill({response, body: html.replace(/<body\b[^>]*>/i, '$&' + probe)});
  });
  const page = await context.newPage();
  const choice = scheme === 'light' ? 'Dark' : 'Light';
  const selected = choice.toLowerCase();
  await page.goto(chapter);
  await themeButton(page, choice).click();
  await checkColors(page, selected);

  async function checkRestored() {
    await page.waitForFunction(() => window.paperAtFirstContentfulPaint !== undefined);
    assert.deepEqual(await page.evaluate(() => [
      window.themeAtBodyStart, window.paperAtFirstContentfulPaint,
    ]), [selected, palette[selected][0]]);
    await checkColors(page, selected);
  }
  await page.goto(single);
  await checkRestored();
  await page.reload();
  await checkRestored();
  await themeButton(page, 'Automatic').click();
  assert.equal(await page.evaluate(() => localStorage.getItem('cll-theme')), null);
  await checkColors(page, scheme);
}

async function checkStylesheetFallback(context, url, mode, scheme, forced) {
  const missingTheme = mode === 'missing stylesheet';
  if (missingTheme) {
    await context.route('**/assets/css/theme.css', route => route.abort());
  } else {
    await context.route(/\/assets\/css\/(theme|word-cards)\.css$/, async route => {
      const response = await route.fetch();
      const css = await response.text();
      assert.ok(css.includes('light-dark('));
      await route.fulfill({response, body: css.replaceAll('light-dark(', 'unsupported-color(')});
    });
  }
  const page = await context.newPage();
  await page.goto(url);
  assert.equal(await page.locator(switchMarkup).isVisible(), false);
  if (forced) {
    await page.waitForFunction(() => matchMedia('(forced-colors: active)').matches);
    await checkInk(page.locator('img[src$="/chapter-tour.png"]'));
    await checkCardHighlight(page);
  } else {
    await checkColors(page, 'light');
    const word = page.locator('a.glossterm:visible').first();
    assert.equal(await word.evaluate(element => getComputedStyle(element).color), 'rgb(11, 72, 107)');
    await page.keyboard.press('Shift');
    await word.focus();
  }
  const card = page.locator('.word-card');
  await card.waitFor();
  if (!forced) {
    const expected = missingTheme && scheme === 'dark' ? ['rgb(38, 38, 36)', palette.dark[1]] : palette.light;
    assert.deepEqual(await card.evaluate(element => {
      const style = getComputedStyle(element);
      return [style.backgroundColor, style.color];
    }), expected);
  }
  if (screenshots) {
    const label = [mode.replaceAll(' ', '-'), forced ? 'forced' : 'normal', scheme].join('-');
    await page.screenshot({path: path.join(screenshots, `${label}.png`)});
  }
}

async function checkDegradedModes(browser, urls) {
  for (const scheme of ['light', 'dark']) {
    for (const mode of ['persistence', 'storage blocked', 'no script', 'script blocked']) {
      const context = await browser.newContext({
        colorScheme: scheme,
        javaScriptEnabled: mode !== 'no script',
        serviceWorkers: 'block',
      });
      try {
        if (mode === 'persistence') {
          await checkPersistence(context, urls, scheme);
        } else {
          if (mode === 'storage blocked') {
            await context.addInitScript(() => {
              Object.defineProperty(window, 'localStorage', {
                get() { throw new DOMException('Storage is disabled', 'SecurityError'); },
              });
            });
          }
          if (mode === 'script blocked') {
            await context.route('**/assets/scripts/theme.js', route => route.abort());
          }
          const page = await context.newPage();
          await page.goto(urls[0]);
          await checkColors(page, scheme);
          if (mode === 'storage blocked') {
            const choice = scheme === 'dark' ? 'Light' : 'Dark';
            await themeButton(page, choice).click();
            await checkColors(page, choice.toLowerCase());
            await page.goto(urls[1]);
            await checkColors(page, scheme);
          } else {
            assert.equal(await page.locator(switchMarkup).isVisible(), false);
          }
        }
      } catch (error) {
        throw new Error(`${mode}, system ${scheme}`, {cause: error});
      } finally {
        await context.close();
      }
      console.log(`chromium ${mode}, system ${scheme} passed`);
    }
    for (const mode of ['unsupported function', 'missing stylesheet']) {
      for (const forced of [false, true]) {
        const label = `${mode}, ${forced ? 'forced' : 'system'} ${scheme}`;
        const context = await browser.newContext({
          colorScheme: scheme, forcedColors: forced ? 'active' : 'none', serviceWorkers: 'block',
        });
        try {
          await checkStylesheetFallback(context, urls[0], mode, scheme, forced);
        } catch (error) {
          throw new Error(label, {cause: error});
        } finally {
          await context.close();
        }
        console.log(`chromium ${label} passed`);
      }
    }
  }
}

async function main() {
  const urls = process.argv.slice(2);
  assert.equal(urls.length, 2, 'Pass the chapter and single-page URLs');
  const browser = await playwright[engine].launch();
  try {
    for (const [index, url] of urls.entries()) {
      for (const width of [1366, 390]) {
        // Chromium exercises both light and dark forced palettes. The other
        // engines supply the ordinary light and dark screenshots.
        for (const forced of engine === 'chromium' ? [false, true] : [false]) {
          for (const scheme of ['light', 'dark']) {
            const label = [engine, index === 0 ? 'chunked' : 'single', width,
              forced ? 'forced' : 'normal', scheme].join('-');
            const folder = screenshots && path.join(screenshots, label);
            if (folder) fs.mkdirSync(folder, {recursive: true});
            try {
              await checkPage(browser, url, width, scheme, forced, folder);
            } catch (error) {
              throw new Error(label, {cause: error});
            }
            console.log(label, 'spacing, selected state, and ink passed');
          }
        }
      }
    }
    if (engine === 'chromium') await checkDegradedModes(browser, urls);
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
