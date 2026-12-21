// No sideways-scrolling box may gain a vertical scrollbar, and the
// space after an example or a display equation may not grow (issue #591).
//
//   node tests/browser-scrollbars.cjs ENGINE PAGE [PAGE...]
//
// For every element of PAGE whose computed overflow-x is auto or scroll
// (a sideways-scrolling box), at 1280, 768 and 390px wide and at 100%
// and 125% text, the vertical overflow (scrollHeight - clientHeight)
// must be 0: with overflow-y computing to auto such a box showed a
// vertical scrollbar for 1-4px of overflow. Every descendant's box must
// also end inside the box's padding box, so a fix may not clip a
// descender, a radical or a dotted border. At 390px the fixture's
// too-wide display equation must keep scrollWidth > clientWidth and
// must still scroll sideways. On the online fixture page, the distance
// from the last content of an example or equation to what follows it
// (the next example's title or the next paragraph) must equal the
// distance on main, so the room that holds the overflow may not add
// visible space.
const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

// Distances in px at 100% and 125% text, measured on main (472cbd24)
// in Chromium, Firefox and WebKit, which agreed within a pixel. The
// assertion allows 1px for rounding.
const SPACING = {
  rowsToNextExample: {100: 6.4, 125: 8},
  displayToNextExample: {100: 14.4, 125: 18},
  translationToParagraph: {100: 22.4, 125: 28},
  standaloneToParagraph: {100: 16, 125: 20},
};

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
            // The too-wide display equation itself still scrolls sideways.
            const scrolled = await page.evaluate(() => {
              for (const el of document.querySelectorAll('div.informalequation, div.equation')) {
                if (el.scrollWidth - el.clientWidth > 10) {
                  el.scrollLeft = 25;
                  if (el.scrollLeft > 0) return true;
                }
              }
              return false;
            });
            assert(scrolled, `${file}: a too-wide display equation no longer scrolls sideways`);
          }
          // Visible spacing after an example or equation (online page only:
          // the ePub chapter has the same shapes but its own margins).
          if (width === 1280 && file.includes('xhtml_section_chunks')) {
            const gaps = await page.evaluate(() => {
              function contentBottom(el) {
                let b = -Infinity;
                for (const d of el.querySelectorAll('*')) {
                  const r = d.getBoundingClientRect();
                  if (r.height) b = Math.max(b, r.bottom);
                }
                return b;
              }
              function nextBlock(el) {
                let n = el.nextElementSibling;
                while (n && n.tagName === 'BR') n = n.nextElementSibling;
                return n;
              }
              function exampleWith(text) {
                for (const e of document.querySelectorAll('div.example')) {
                  if (e.textContent.includes(text)) return e;
                }
                return null;
              }
              const out = {};
              const rows = exampleWith('like Example 18.122');
              if (rows) out.rowsToNextExample = Math.round((nextBlock(rows).getBoundingClientRect().top - contentBottom(rows)) * 10) / 10;
              const disp = exampleWith('like Example 18.120');
              if (disp) {
                const math = disp.querySelector('div.informalequation math, div.equation math');
                out.displayToNextExample = Math.round((nextBlock(disp).getBoundingClientRect().top - math.getBoundingClientRect().bottom) * 10) / 10;
              }
              const tr = exampleWith('like Example 18.118');
              if (tr) out.translationToParagraph = Math.round((nextBlock(tr).getBoundingClientRect().top - contentBottom(tr)) * 10) / 10;
              for (const e of document.querySelectorAll('div.informalequation, div.equation')) {
                if (e.closest('div.example')) continue;
                const math = e.querySelector('math');
                out.standaloneToParagraph = Math.round((nextBlock(e).getBoundingClientRect().top - math.getBoundingClientRect().bottom) * 10) / 10;
                break;
              }
              return out;
            });
            for (const [key, value] of Object.entries(gaps)) {
              const expected = SPACING[key] && SPACING[key][size];
              assert(expected != null, `no spacing expectation for ${key}`);
              assert(Math.abs(value - expected) <= 1,
                `${file} ${size}%: ${key} is ${value}px, expected ${expected}px (the space after an example or equation grew)`);
            }
          }
        }
      }
      await page.evaluate(() => document.documentElement.style.removeProperty('font-size'));
    }
    console.log(`${engine}: no vertical overflow, no clipping, spacing as on main, ${wide} too-wide box(es) still scroll sideways`);
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
