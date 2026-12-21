// No sideways-scrolling box may gain a vertical scrollbar (issue #591).
//
//   node tests/browser-scrollbars.cjs ENGINE PAGE [PAGE...]
//
// For every element of PAGE whose computed overflow-x is auto or scroll
// (a sideways-scrolling box), at 1280, 768 and 390px wide and at 100%
// and 125% text, the vertical overflow (scrollHeight - clientHeight)
// must be 0: with overflow-y computing to auto such a box showed a
// vertical scrollbar for 1-4px of overflow. Every glyph box of a
// descendant must also end inside the box's padding box, so the fix
// may not clip a descender, a radical or a dotted border. At 390px at
// least one box of the fixture must be too wide, must keep
// scrollWidth > clientWidth, and must still scroll sideways.
const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

async function main() {
  const [engine, ...files] = process.argv.slice(2);
  assert(engine && files.length, 'Usage: node tests/browser-scrollbars.cjs ENGINE PAGE [PAGE...]');
  const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
  const browser = await playwright[engine].launch();
  try {
    const page = await browser.newPage({viewport: {width: 1280, height: 900}});
    let wide = 0;
    for (const file of files) {
      await page.goto(pathToFileURL(resolve(file)).href);
      await page.evaluate(() => document.fonts.ready);
      for (const width of [1280, 768, 390]) {
        for (const size of [100, 125]) {
          await page.setViewportSize({width, height: 900});
          await page.evaluate(s => {
            if (s === 100) document.documentElement.style.removeProperty('font-size');
            else document.documentElement.style.setProperty('font-size', s + '%', 'important');
          }, size);
          const report = await page.evaluate(() => {
            const bad = [];
            const clipped = [];
            let boxes = 0;
            let wideBoxes = [];
            for (const el of document.querySelectorAll('*')) {
              const cs = getComputedStyle(el);
              if (!/auto|scroll/.test(cs.overflowX)) continue;
              boxes++;
              const dv = el.scrollHeight - el.clientHeight;
              const dh = el.scrollWidth - el.clientWidth;
              const name = el.tagName + '.' + String(el.className).slice(0, 60);
              if (dv > 0) bad.push(`${name} dv=${dv} at oy=${cs.overflowY}`);
              if (dh > 0) wideBoxes.push(name);
              // No descendant glyph box may end below the padding box.
              const box = el.getBoundingClientRect();
              const padBottom = box.bottom - parseFloat(cs.borderBottomWidth);
              for (const d of el.querySelectorAll('*')) {
                const r = d.getBoundingClientRect();
                if (r.height && r.bottom > padBottom + 0.6) {
                  clipped.push(`${name} clips ${d.tagName}.${String(d.className).slice(0, 30)} by ${(r.bottom - padBottom).toFixed(1)}px`);
                  break;
                }
              }
            }
            return {bad, clipped, boxes, wideBoxes};
          });
          assert.equal(report.bad.length, 0,
            `${file} ${width}px ${size}%: vertical overflow: ${report.bad.join('; ')}`);
          assert.equal(report.clipped.length, 0,
            `${file} ${width}px ${size}%: clipped content: ${report.clipped.join('; ')}`);
          assert(report.boxes > 0, `${file}: fixture has no sideways-scrolling box`);
          if (width === 390 && size === 100) {
            assert(report.wideBoxes.length > 0,
              `${file}: no box is too wide at 390px, sideways scrolling is untested`);
            wide += report.wideBoxes.length;
            // Sideways scrolling still works on a too-wide box.
            const scrolled = await page.evaluate(() => {
              for (const el of document.querySelectorAll('*')) {
                if (el.scrollWidth - el.clientWidth > 10) {
                  el.scrollLeft = 25;
                  if (el.scrollLeft > 0) return true;
                }
              }
              return false;
            });
            assert(scrolled, `${file}: a too-wide box no longer scrolls sideways`);
          }
        }
      }
      await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
    }
    console.log(`${engine}: no vertical overflow, no clipping, ${wide} too-wide box(es) still scroll sideways`);
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
