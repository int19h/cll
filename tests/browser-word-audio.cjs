const assert = require('node:assert/strict');
const {readdirSync, statSync} = require('node:fs');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

function measure() {
  const orphans = [];
  let total = 0;
  for (const button of document.querySelectorAll('button.tutci')) {
    const audio = button.previousElementSibling;
    if (audio?.localName !== 'audio' || button.classList.contains('tutci-mupli')) continue;
    const link = [...button.parentElement.querySelectorAll(':scope > a.glossterm')].find(candidate => {
      const word = candidate.querySelector('em.glossterm')?.innerText;
      return word && audio.id === 'sance_' + encodeURIComponent(word).replace(/'/g, 'h');
    });
    if (!link) continue;
    const word = [...link.getClientRects()].filter(rect => rect.width && rect.height).at(-1);
    const control = button.getBoundingClientRect();
    if (!word || !control.width) continue;
    total++;
    if (control.top >= word.bottom - 1) orphans.push(link.textContent.trim());
  }
  return {total, orphans};
}

async function main() {
  const [engine, input, ...options] = process.argv.slice(2);
  assert(['chromium', 'webkit'].includes(engine) && input,
    'Usage: node tests/browser-word-audio.cjs ENGINE PAGE-OR-SECTION-DIR [--measure] [--limit=60] [--width=390]');
  const limit = Number(options.find(arg => arg.startsWith('--limit='))?.split('=')[1] ?? Infinity);
  const widthArg = options.find(arg => arg.startsWith('--width='))?.split('=')[1];
  const widths = widthArg ? [Number(widthArg)] : [360, 390, 768, 1024];
  const files = statSync(input).isDirectory() ?
    readdirSync(input).filter(name => /^section-.*\.html$/.test(name)).sort().slice(0, limit)
      .map(name => resolve(input, name)) : [resolve(input)];
  assert(files.length > 0);
  const browser = await require(process.env.PLAYWRIGHT_CORE || 'playwright-core')[engine].launch();
  try {
    const page = await browser.newPage({serviceWorkers: 'block'});
    // Run the publication's initializer. Supply availability and readiness
    // locally so the test does not need all of the audio assets.
    await page.addInitScript(() => {
      const fetchFile = window.fetch;
      window.fetch = (url, options) => options?.method === 'HEAD' && /\.(mp3|ogg)$/.test(url) ?
        Promise.resolve(new Response(null, {status: 200})) : fetchFile(url, options);
      window.Audio = function () {
        const audio = document.createElement('audio');
        Object.defineProperty(audio, 'src', {set() {
          queueMicrotask(() => audio.dispatchEvent(new Event('canplaythrough')));
        }});
        audio.play = () => Promise.resolve();
        return audio;
      };
    });
    for (const width of widths) {
      await page.setViewportSize({width, height: 900});
      let total = 0;
      let orphanCount = 0;
      const examples = [];
      for (const file of files) {
        await page.goto(pathToFileURL(file).href);
        await page.evaluate(() => document.fonts.ready);
        const expected = await page.locator('a.glossterm > em.glossterm:visible').count();
        if (!expected) continue;
        await page.waitForFunction(expected =>
          [...document.querySelectorAll('button.tutci:not(.tutci-mupli)')].filter(button =>
            button.previousElementSibling?.localName === 'audio' && button.getBoundingClientRect().width).length >= expected,
        expected, {timeout: 5000});
        const result = await page.evaluate(measure);
        assert.equal(result.total, expected, `Every word button must be measurable in ${file}`);
        total += result.total;
        orphanCount += result.orphans.length;
        for (const word of result.orphans.slice(0, 6 - examples.length)) examples.push({file, word});
      }
      console.log(JSON.stringify({engine, width, pages: files.length, buttons: total, orphans: orphanCount, examples}));
      assert(total > 0, 'Fixture must produce pronunciation buttons');
      if (!options.includes('--measure')) assert.equal(orphanCount, 0, 'Keep every pronunciation button with its word');
    }
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
