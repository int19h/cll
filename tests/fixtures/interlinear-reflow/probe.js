// Browser probe for the issue #443 reader test.
// Usage: node probe.js BASE_URL OUT_DIR
// BASE_URL serves the html/ folder of make_fixture.py. OUT_DIR receives results.json and PNG screenshots.
// Needs PLAYWRIGHT_BROWSERS_PATH and PLAYWRIGHT_CORE (path to playwright-core).
const fs = require('fs');
const path = require('path');
const pw = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [base, out] = process.argv.slice(2);
if (!base || !out) { console.error('usage: node probe.js BASE_URL OUT_DIR'); process.exit(2); }
fs.mkdirSync(out, { recursive: true });

const WIDTHS = [320, 390, 600, 1000];
const SIZES = [100, 150, 200];
const FONTS = { book: null, wide: '"DejaVu Serif"' };

// Run in the page: measure everything that the six questions need.
function measure() {
  const r = {};
  r.supports = CSS.supports('(width: 1ch) and (width: calc(1em - 1px))');
  const tables = [...document.querySelectorAll('table.rf')];
  r.tableDisplay = [...new Set(tables.map(t => getComputedStyle(t).display))];
  r.cellDisplay = [...new Set(tables.flatMap(t => [...t.querySelectorAll('tr.w > td')].map(c => getComputedStyle(c).display)))];
  r.horizontalScroll = document.documentElement.scrollWidth - document.documentElement.clientWidth;
  r.tables = tables.map(t => {
    const id = t.closest('div.example').id;
    const wrap = t.closest('div.rfw').getBoundingClientRect();
    const rows = [...t.querySelectorAll('tr.w')].map(row => [...row.children]);
    const res = { id, misplaced: 0, gapViolations: 0, overflow: 0, maxOverflowEm: 0, widthMismatch: 0,
      lineStarts: 0, lineStartBorderVisible: 0, innerBordersHidden: 0, lines: 0, afterOverlap: 0 };
    // Width from the style attribute against the used width (question 2).
    for (const row of rows) for (const c of row) {
      const m = /width:([\d.]+)ch/.exec(c.getAttribute('style') || '');
      if (!m) continue;
      const probe = document.createElement('span');
      probe.style.cssText = 'display:inline-block;width:' + m[1] + 'ch';
      c.appendChild(probe);
      const want = probe.getBoundingClientRect().width;
      probe.remove();
      const cs = getComputedStyle(c);
      const got = c.getBoundingClientRect().width - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight)
        - parseFloat(cs.borderLeftWidth) - parseFloat(cs.borderRightWidth);
      if (Math.abs(got - want) > 0.5) res.widthMismatch++;
    }
    // Alignment of the rows (question 3).
    const em = parseFloat(getComputedStyle(rows[0][0]).fontSize);
    const first = rows[0].map(c => c.getBoundingClientRect());
    for (let k = 1; k < rows.length; k++) rows[k].forEach((c, i) => {
      const b = c.getBoundingClientRect(), u = rows[k - 1][i] && rows[k - 1][i].getBoundingClientRect();
      if (!first[i] || Math.abs(first[i].left - b.left) > 0.5) res.misplaced++;
      // Rows stay in step: each cell sits 1.65em below the cell above it (one cell height).
      if (u && Math.abs(b.top - u.top - 1.65 * em) > 0.5) res.gapViolations++;
    });
    // Text wider than its cell (book font check).
    for (const row of rows) for (const c of row) {
      const s = c.firstElementChild; if (!s) continue;
      const cs = getComputedStyle(c);
      const box = c.getBoundingClientRect();
      const right = box.right - parseFloat(cs.paddingRight);
      const range = document.createRange(); range.selectNodeContents(s);
      const tr = range.getBoundingClientRect();
      if (tr.width && tr.right > right + 0.5) { res.overflow++; res.maxOverflowEm = Math.max(res.maxOverflowEm, +((tr.right - right) / em).toFixed(2)); }
    }
    // Separators (question 4): a cell starts a wrapped line when its left edge is the row's leftmost.
    const lastRow = rows[rows.length - 1];
    const tops = new Map();
    for (const row of rows) for (const c of row) {
      const b = c.getBoundingClientRect();
      const key = row === rows[0] ? Math.round(b.top) : null;
      if (key !== null) tops.set(key, true);
    }
    res.lines = tops.size;
    for (const row of rows) for (const c of row) {
      const b = c.getBoundingClientRect();
      const lineStart = b.left - wrap.left < 2;
      const cs = getComputedStyle(c);
      const bw = parseFloat(cs.borderLeftWidth);
      if (lineStart) { res.lineStarts++; if (bw > 0 && b.left >= wrap.left - 0.01) res.lineStartBorderVisible++; }
      else if (!(bw > 0 && cs.borderLeftStyle === 'dotted')) res.innerBordersHidden++;
    }
    // The content after the table starts below the last cell.
    const wrapper = t.closest('div.rfw');
    let next = wrapper.nextElementSibling || wrapper.closest('div.example').nextElementSibling;
    while (next && next.tagName === 'BR') next = next.nextElementSibling;
    const bottom = Math.max(...rows.flat().map(c => c.getBoundingClientRect().bottom));
    if (next && next.getBoundingClientRect().top < bottom - 0.5) res.afterOverlap = +(bottom - next.getBoundingClientRect().top).toFixed(1);
    res.wrapperOverflowsX = Math.round(Math.max(...rows.flat().map(c => c.getBoundingClientRect().right)) - wrap.right);
    return res;
  });
  // Copy text of each table.
  r.copy = tables.map(t => { const s = getSelection(); s.selectAllChildren(t); const x = s.toString(); s.removeAllRanges(); return x; });
  return r;
}

(async () => {
  const results = [];
  for (const engine of (process.env.ENGINES || 'chromium,webkit,firefox').split(',')) {
    const browser = await pw[engine].launch();
    results.push({ engine, version: browser.version() });
    for (const pageName of ['index', 'fallback']) for (const [font, family] of Object.entries(FONTS)) for (const size of SIZES) {
      const ctx = await browser.newContext({ viewport: { width: 390, height: 800 } });
      const page = await ctx.newPage();
      await page.goto(`${base}/${pageName}.html`);
      let css = `html { font-size: ${size}% !important; }`;
      if (family) css += ` body, body * { font-family: ${family} !important; }`;
      await page.addStyleTag({ content: css });
      await page.evaluate(() => document.fonts.ready);
      for (const width of WIDTHS) {
        await page.setViewportSize({ width, height: 800 });
        await page.waitForTimeout(150);
        const m = await page.evaluate(measure);
        const tag = `${engine}-${pageName}-${font}-${size}-${width}`;
        const shoot = pageName === 'index'
          ? (font === 'book' && (size === 100 || width === 390)) || (font === 'wide' && size === 100 && (width === 390 || width === 600))
          : (font === 'book' && size === 100 && width === 390);
        if (shoot) await page.screenshot({ path: path.join(out, tag + '.png'), fullPage: true });
        results.push({ tag, engine, pageName, font, size, width, ...m, screenshot: shoot ? tag + '.png' : null });
      }
      await ctx.close();
    }
    // Accessibility tree of the joined example and of the three-row example (question 5).
    const ctx = await browser.newContext({ viewport: { width: 390, height: 800 } });
    const page = await ctx.newPage();
    await page.goto(`${base}/index.html`);
    const aria = {};
    for (const id of ['case-joined', 'case-three-rows']) aria[id] = await page.locator(`#${id} table.rf`).ariaSnapshot();
    // Dark theme: the border colour of an inner cell follows the theme.
    const borders = {};
    for (const theme of ['light', 'dark']) {
      await page.evaluate(t => document.documentElement.setAttribute('data-theme', t), theme);
      await page.emulateMedia({ colorScheme: theme });
      borders[theme] = await page.evaluate(() => getComputedStyle(document.querySelectorAll('table.rf tr.w > td')[1]).borderLeftColor);
    }
    results.push({ engine, aria, borders });
    if (engine === 'chromium') {
      const client = await ctx.newCDPSession(page);
      const tree = await client.send('Accessibility.getFullAXTree');
      const names = tree.nodes.filter(n => !n.ignored && (n.role.value === 'StaticText')).map(n => n.name && n.name.value).filter(Boolean);
      results.push({ engine, axStaticText: names.slice(0, 120) });
    }
    await ctx.close();
    await browser.close();
  }
  fs.writeFileSync(path.join(out, 'results.json'), JSON.stringify(results, null, 1));
  // Short summary: one line per run.
  const lines = [];
  for (const r of results) {
    if (!r.tag) continue;
    const t = r.tables.map(x => `${x.id.replace('case-', '')}:mis${x.misplaced}/gap${x.gapViolations}/ovf${x.overflow}(${x.maxOverflowEm})/wm${x.widthMismatch}/ls${x.lineStarts}v${x.lineStartBorderVisible}/ih${x.innerBordersHidden}/after${x.afterOverlap}/wx${x.wrapperOverflowsX}/L${x.lines}`).join(' ');
    lines.push(`${r.tag} sup=${r.supports} disp=${r.tableDisplay}/${r.cellDisplay} hscroll=${r.horizontalScroll} ${t}`);
  }
  fs.writeFileSync(path.join(out, 'summary.txt'), lines.join('\n') + '\n');
  console.log('done', results.length);
})().catch(e => { console.error(e); process.exit(1); });
