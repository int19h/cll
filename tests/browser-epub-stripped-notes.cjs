const assert = require('node:assert/strict');
const fs = require('node:fs');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

async function main() {
  const [engine, publication, chapter, html, shots] = process.argv.slice(2);
  assert(engine && publication && chapter && html,
    'Usage: node tests/browser-epub-stripped-notes.cjs ENGINE EPUB-DIR CHAPTER.html HTML-INDEX [SCREENSHOTS]');
  const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
  const browser = await playwright[engine].launch();
  const epub = await browser.newPage({javaScriptEnabled: false, viewport: {width: 390, height: 800}});
  const page = await browser.newPage({viewport: {width: 390, height: 800}});
  try {
    await epub.goto(pathToFileURL(resolve(publication, chapter)).href);
    const reference = epub.locator('a.glossterm[href$="#def-valsi-klama"]').first();
    const href = await reference.getAttribute('href');
    assert.equal(await reference.getAttribute('epub:type'), 'noteref');
    await epub.goto(new URL(href, epub.url()).href);
    const target = epub.locator('#def-valsi-klama');
    assert.equal(await target.getAttribute('epub:type'), 'footnote');
    const markup = await target.evaluate(node => node.innerHTML);
    assert.equal(await target.locator(':scope > p').count(), 6, 'definition and five examples');
    assert.equal(await target.evaluate(node => getComputedStyle(node).marginInlineStart), '0px');

    await page.goto(pathToFileURL(resolve(html)).href);
    await page.evaluate(() => document.fonts.ready);
    // Keep the trigger below the reading bar without scrolling the full book.
    await page.evaluate(() => {
      const source = document.querySelector('a.glossterm[href$="#valsi-klama"]');
      const word = source.cloneNode(false);
      word.textContent = 'klama';
      const top = (document.getElementById('reading-bar')?.getBoundingClientRect().bottom || 0) + 16;
      word.style.cssText = `position: fixed; left: 16px; top: ${top}px`;
      document.body.append(word);
    });
    await page.getByRole('link', {name: 'klama', exact: true}).last().hover();
    const card = page.getByRole('dialog', {name: 'klama: glossary entry'});
    const signature = node => [...node.querySelectorAll('p')].map(p => ({
      text: p.textContent.replace(/\s+/g, ''),
      style: Array.from(p.style).filter(name => !['text-align', 'text-align-last'].includes(name))
        .map(name => [name, p.style.getPropertyValue(name)]),
      math: p.querySelectorAll('math').length,
      languages: [...new Set([...p.querySelectorAll('[lang]')].map(child => child.lang))],
    }));
    assert.deepEqual(await card.evaluate(signature), await target.evaluate(signature));
    assert(await target.locator('p').evaluateAll(paragraphs =>
      paragraphs.every(p => p.style.textAlign === 'left' && p.style.textAlignLast === 'left')));
    assert(await card.locator('p').evaluateAll(paragraphs =>
      paragraphs.every(p => p.style.textAlign === 'start')));
    assert(await page.evaluate(() => !!window.CLL_WORDS?.['valsi-klama']), 'file:// must load the classic card script');
    if (shots) {
      fs.mkdirSync(shots, {recursive: true});
      await card.screenshot({path: resolve(shots, `${engine}-html-card.png`)});
    }

    // Simulate a reader that copies the target and omits the stylesheet.
    await epub.setContent(`<!doctype html><meta charset="utf-8">
      <style>p { margin: 2em; text-indent: 2em; text-align: justify; }</style>
      <main style="box-sizing:border-box; width:320px; margin:auto; padding:12px; border:1px solid; font:18px serif">
        ${markup}
      </main>`);
    const stripped = epub.locator('main');
    assert.deepEqual(await stripped.evaluate(signature), await card.evaluate(signature));
    const layout = await stripped.evaluate(root => {
      const {left, right} = root.getBoundingClientRect();
      return {
        scroll: root.scrollWidth - root.clientWidth,
        paragraphs: [...root.querySelectorAll('p')].map(p => getComputedStyle(p).textIndent),
        fits: [...root.querySelectorAll('.math-keep')].every(node => {
          const box = node.getBoundingClientRect();
          return box.left >= left && box.right <= right && getComputedStyle(node).whiteSpace === 'nowrap';
        }),
        noStylesheet: [...document.styleSheets].every(sheet => !sheet.href),
      };
    });
    assert(layout.noStylesheet && layout.fits && layout.scroll <= 0, JSON.stringify(layout));
    assert(layout.paragraphs.every(indent => indent === '0px'), JSON.stringify(layout));
    if (shots) await stripped.screenshot({path: resolve(shots, `${engine}-epub-pop-up.png`)});
    console.log(`${engine}: file:// card and copied EPUB definition match, including five examples and MathML`);
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
