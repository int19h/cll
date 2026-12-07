const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {join, resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const {chromium} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const source = readFileSync(join(__dirname, 'reading-bar-tap-targets.js'), 'utf8');
const targets = '(' + source + ')()';
const openMenu = '(' + source + ")('menu')";
const widthMenu = '(' + source + ")('width')";
const paths = process.argv.slice(2).map(path => pathToFileURL(resolve(path)).href);
const screenshots = process.env.READING_BAR_SCREENSHOTS;

async function load(page, url) {
  await page.goto(url);
  await page.locator('.reading-theme-ready').first().waitFor({state: 'attached'});
  await page.evaluate(async () => {
    await document.fonts.ready;
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  });
}

async function probe(page, url, size, width) {
  await page.setViewportSize({width, height: 900});
  await load(page, url);
  const {font, viewport, issues, actions} = await page.evaluate(targets);
  assert.equal(font, size + 'px', 'effective browser default');
  assert.equal(viewport, width, 'effective viewport');
  // The text width control appears only on windows wider than 40em.
  const widthShown = actions.some(action => action.name === 'Text width');
  if (widthShown !== width > 40 * size) issues.push('Text width shown: ' + widthShown + ' at ' + width + 'px');
  let wrapped;
  if (widthShown) {
    const layout = await page.evaluate(widthMenu);
    issues.push(...layout.issues);
    wrapped = layout.wrapped;
    if (screenshots && (width === 40 * size + 1 || width === 1280)) {
      await page.evaluate(() => document.getElementById('reading-width').showPopover());
      await page.screenshot({path: join(screenshots, `chromium-width-${size}-${width}.png`), clip: {x: Math.max(0, width - 420), y: 0, width: Math.min(width, 420), height: 260}});
      await page.evaluate(() => document.getElementById('reading-width').hidePopover());
    }
  }

  if ([320, 360, 390].includes(width)) {
    const section = url.includes('/xhtml_section_chunks/');
    assert.equal(actions.length, section ? 4 : 2, 'Compact mode keeps all available actions');
    if (screenshots && width === 320 && size === 32) {
      await page.screenshot({path: join(screenshots, 'chromium-' + (section ? 'section' : 'single') + '-320-200.png')});
    }
    for (const [index, {name, target, href}] of actions.entries()) {
      if (index > 0) await load(page, url);
      const measured = await page.evaluate(targets);
      const {x, y} = measured.actions.find(action => action.name === name);
      await page.touchscreen.tap(x, y);
      if (target) {
        await page.locator('.reading-popover:popover-open').waitFor({timeout: 1000}).catch(() => {});
        const menu = await page.evaluate(openMenu);
        if (menu?.id !== target) issues.push('Tapping ' + name + ' opened ' + menu?.id);
        else if (menu.clipped) issues.push(name + ' panel is outside the visible viewport');
      } else {
        await page.waitForURL(href, {timeout: 1500}).catch(() => {});
        if (page.url() !== href) {
          const open = await page.evaluate(() => document.querySelector('.reading-popover:popover-open')?.id);
          issues.push('Tapping ' + name + ' left the URL at ' + page.url() + ' with ' + open + ' open');
        }
      }
    }
  }
  console.log(JSON.stringify({engine: 'chromium', font, viewport, url, controls: actions.length, wrapped, issues}));
  return issues;
}

(async () => {
  assert.equal(paths.length, 2, 'Pass a section page with both neighbors and the single page');
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({
      viewport: {width: 320, height: 900}, isMobile: true, hasTouch: true, serviceWorkers: 'block',
    });
    const cdp = await page.context().newCDPSession(page);
    const issues = [];
    for (const size of [16, 24, 32]) {
      await cdp.send('Page.setFontSizes', {fontSizes: {standard: size}});
      for (const width of [320, 360, 390, 32 * size - 1, 32 * size + 1, 40 * size - 1, 40 * size + 1, 1280]) {
        for (const url of paths) issues.push(...await probe(page, url, size, width));
      }
    }
    assert.deepEqual(issues, []);
  } finally {
    await browser.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
