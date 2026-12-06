const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

async function main() {
  const [engine, file, mode] = process.argv.slice(2);
  assert(engine && file, 'Usage: node tests/browser-word-card-scroll.cjs ENGINE PAGE [--measure]');
  const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
  const browser = await playwright[engine].launch();
  try {
    const height = file.endsWith('/section-cu.html') ? 480 : 280;
    const page = await browser.newPage({viewport: {width: 640, height}, hasTouch: true, serviceWorkers: 'block'});
    await page.goto(pathToFileURL(resolve(file)).href);
    await page.evaluate(() => document.fonts.ready);
    const word = page.locator('a.glossterm[href$="#valsi-klama"]').first();
    const card = page.getByRole('dialog', {name: 'klama: glossary entry'});
    const open = async () => {
      await page.keyboard.press('Shift');
      await word.evaluate(link => {
        link.scrollIntoView({block: 'center'});
        link.blur();
        link.focus({preventScroll: true});
      });
      await card.waitFor();
    };
    const snap = () => page.evaluate(() => {
      const card = document.querySelector('.word-card');
      return {bookY: scrollY, focused: document.activeElement.id || document.activeElement.tagName,
        card: card && {top: card.scrollTop, extent: card.scrollHeight - card.clientHeight,
          horizontal: card.scrollWidth - card.clientWidth, tabIndex: card.getAttribute('tabindex')}};
    });
    await open();
    const before = await snap();
    assert(before.card.extent > 0, 'fixture must be clipped');
    await page.keyboard.press('Tab');
    const tab = await snap();
    let down;
    let end = tab;
    if (tab.card && tab.focused === 'cll-word-card') {
      // End targets the document in some browsers. Keep scrolling the
      // focused container with native Arrow Down presses.
      for (let step = 0; step < 20 && end.card && end.card.top < before.card.extent; step++) {
        await page.keyboard.press('ArrowDown');
        await page.waitForTimeout(200);
        end = await snap();
        if (end.card?.top > 0) down ??= end;
      }
    }
    console.log(JSON.stringify({engine, width: 640, height, before, tab, down, end}));
    if (mode === '--measure') return;

    assert.equal(tab.focused, 'cll-word-card');
    assert(down && end.card?.top === before.card.extent, JSON.stringify({down, end}));
    assert.equal(end.bookY, before.bookY, 'scrolling the card must not scroll the book');
    assert.match(await card.locator('p').last().innerText(), /He came in/);
    await page.keyboard.press('Escape');
    assert(await word.evaluate(link => document.activeElement === link));

    for (const [name, action] of Object.entries({
      scroll: () => page.evaluate(() => window.scrollBy(0, scrollY > 40 ? -50 : 50)),
      resize: () => page.setViewportSize({width: 650, height}),
      'outside tap': () => page.touchscreen.tap(2, 2),
      'outside click': () => page.mouse.click(2, 2),
    })) {
      await page.setViewportSize({width: 640, height});
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      await open();
      await page.keyboard.press('Tab');
      assert.equal((await snap()).focused, 'cll-word-card', `Focus must be in the card before ${name}`);
      await action();
      await card.waitFor({state: 'detached'});
      assert(await word.evaluate(link => document.activeElement === link), `${name} must restore focus to the word`);
      console.log(`${engine}: ${name} dismissed the focused card and restored focus`);
    }

    await page.setViewportSize({width: 900, height: 1100});
    await page.evaluate(() => new Promise(requestAnimationFrame));
    await open();
    const short = await snap();
    assert.equal(short.card.extent, 0);
    assert.equal(short.card.horizontal, 0);
    assert.equal(short.card.tabIndex, null);
    await page.keyboard.press('Tab');
    const shortTab = await snap();
    assert.notEqual(shortTab.focused, 'cll-word-card', 'a short card must not add a tab stop');
    assert(!await word.evaluate(link => document.activeElement === link));
    console.log(JSON.stringify({engine, short, shortTab}));
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
