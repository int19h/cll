// Screenshot the CSS feature probe in Chromium, WebKit and Firefox.
// Usage: node shoot.js URL OUT_DIR   (PLAYWRIGHT_CORE and PLAYWRIGHT_BROWSERS_PATH set)
const pw = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
const [url, out] = process.argv.slice(2);
(async () => {
  for (const e of ['chromium', 'webkit', 'firefox']) {
    const b = await pw[e].launch();
    for (const [w, size] of [[390, 100], [390, 150], [1000, 100], [1000, 150]]) {
      const p = await (await b.newContext({ viewport: { width: w, height: 800 } })).newPage();
      await p.goto(url);
      if (size !== 100) await p.addStyleTag({ content: `html { font-size: ${size}% !important; }` });
      await p.waitForTimeout(300);
      await p.screenshot({ path: `${out}/${e}-${w}-${size}.png`, fullPage: true });
    }
    await b.close();
  }
})();
