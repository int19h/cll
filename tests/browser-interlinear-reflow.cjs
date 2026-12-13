// Browser tests of the interlinear examples that wrap (issue #443).
//
//   node tests/browser-interlinear-reflow.cjs MODE ENGINE PAGE [PAGE...] [--option=value...]
//
// The layout: each example is a box (.ix) of word rows (.r) of inline cells
// (.k). The rows lie over each other ("paired"), or, where a column is too
// narrow, the rows stand below each other ("below").
//
// MODE is one of:
//   layout    The layout test: every box is in the state that its rule
//             gives, and its cells, texts, borders and copy order are right.
//             A pointer at each text hits that text.
//             Options: --widths=320,390,600,1000 --sizes=100,150,200
//             --fonts=book,wide --pointer=all|sample|none --variant=NAME
//             --a11y (the accessibility tree), --spaces=yes|no (the white
//             space between the words of a copy; online by default),
//             --media=print (the layout of a print of the page).
//   pagebreak The page break test: the page in columns of a fixed height
//             (--col=330 --page=712 px, text size --em=18 px times --sizes),
//             with a spacer of --shifts px before the content, and a full
//             new layout before each read. No cell is cut by a page edge or
//             split, no gloss is on another page than its word, no texts
//             overlap and no text runs past its column. In Firefox, a cell
//             inside a layout table taller than the page is a known limit:
//             Firefox does not split such a layout table. So is a cell inside
//             a layout table on a page under 10.2em. The ePub stacks the rows
//             of a layout table, so neither applies there. --variant=playbooks
//             drops each @supports block, as Play Books does.
//   switch    The four tests of the size switch. PAGE is an ePub page.
//   font      Every cell text 8 percent wider than measured.
//   narrow    Text columns from 0 to 9.6em.
//   noclamp   A browser without clamp(): the rows are always paired.
//   moves     The cells that the rules of --css=RULES move: none may move,
//             but a cell of a box of one row (class s) may move under 0.5 px.
//   find      The phrase search of the browser (window.find) finds a word
//             and a phrase of the Lojban row, online in WebKit and Firefox.
//             Options: --phrases=PHRASE|PHRASE.
//   captions  Each layout table with an example in a column (div.rfo). In
//             the ePub, whole and with each such row alone, as a reader lays
//             out a page part: the rows and cells stand below each other,
//             each example takes the whole width of the table, no cell text
//             runs past its cell, and the page does not scroll sideways.
//             Online, the whole table: no cell text runs past its column,
//             and the page does not scroll sideways.
//             Options: --widths=320,390,411,600 --sizes=100,125.
//   overlay   With the page scripts: each word card that opens from a cell
//             paints above every cell. PAGE is an online page.
// ENGINE is chromium, webkit or firefox. The shared Playwright is
// PLAYWRIGHT_CORE (default playwright-core).
//
// The test exits with status 1 and lists the faults if a check fails.

const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {resolve, dirname, join, extname} = require('node:path');
const http = require('node:http');
const {pathToFileURL} = require('node:url');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

// A reader parses an ePub page as XHTML. From a file URL, a browser parses
// a page named .html as HTML, which adds a tbody to each table. The test
// serves each ePub page as XHTML from a local server.
const TYPES = {'.css': 'text/css', '.js': 'text/javascript', '.otf': 'font/otf', '.ttf': 'font/ttf', '.woff': 'font/woff',
  '.woff2': 'font/woff2', '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg', '.gif': 'image/gif'};
let server, serverPort;
async function startServer() {
  server = http.createServer((request, response) => {
    const path = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    let body;
    try { body = readFileSync(path); } catch { response.writeHead(404); response.end(); return; }
    const type = /\.x?html$/.test(path) ? (isEpubPage(path) ? 'application/xhtml+xml' : 'text/html') : TYPES[extname(path)] || 'application/octet-stream';
    response.writeHead(200, {'Content-Type': type});
    response.end(body);
  });
  await new Promise(done => server.listen(0, '127.0.0.1', done));
  serverPort = server.address().port;
}
const pageUrl = file => (isEpubPage(file) ? `http://127.0.0.1:${serverPort}${file.split('/').map(encodeURIComponent).join('/')}` : pathToFileURL(file).href);

// The top-level blocks and rules of a stylesheet.
function splitBlocks(css) {
  const blocks = [];
  let depth = 0, start = 0, i = 0;
  while (i < css.length) {
    const ch = css[i];
    if (ch === '/' && css[i + 1] === '*') { i = css.indexOf('*/', i + 2) + 2; continue; }
    if (ch === '"' || ch === "'") { i = css.indexOf(ch, i + 1) + 1; continue; }
    if (ch === '{') depth++;
    if (ch === '}') { depth--; if (depth === 0) { blocks.push(css.slice(start, i + 1)); start = i + 1; } }
    if (ch === ';' && depth === 0) { blocks.push(css.slice(start, i + 1)); start = i + 1; }
    i++;
  }
  blocks.push(css.slice(start));
  return blocks;
}
const HEADER = '/* Interlinear examples that wrap to the screen width (issue #443). */';
// The ePub build drops the comment, so the rules start at the block around
// the first wrapper rule.
function layoutParts(css) {
  const first = css.indexOf('div.rfw.rfw {');
  assert(first >= 0, 'the stylesheet has no layout rules');
  const at = css.lastIndexOf('@media', first);
  return [css.slice(0, at).replace(HEADER, ''), splitBlocks(css.slice(at))];
}
const kindOf = block => {
  const head = block.replace(/\/\*[\s\S]*?\*\//g, '').trim().split('{')[0].trim();
  if (head.startsWith('@supports')) return 'supports';
  if (head.includes('not amzn-kf8')) return 'not-kindle';
  if (head.includes('amzn-kf8')) return 'kindle';
  return 'other';
};
const dropDeclarations = (block, pattern) =>
  block.replace(/(?<=[{;]\s*)[a-z-]+\s*:[^;{}]*;?/g, decl => pattern.test(decl) ? '' : decl);
const variant = mapper => css => { const [site, blocks] = layoutParts(css); return site + blocks.map(mapper).join(''); };

// The stylesheet variants. Each takes the whole stylesheet text.
const VARIANTS = {
  full: css => css,
  none: variant(() => ''),
  // A reader that drops each @supports block, as Play Books does.
  playbooks: variant(b => (kindOf(b) === 'supports' ? '' : b)),
  // A reader that also drops the generated content.
  nogenerated: variant(b => (kindOf(b) === 'supports' || kindOf(b) === 'not-kindle' ? '' : b)),
  // A browser without clamp(): the rows are always paired.
  noclamp: variant(b => (kindOf(b) === 'supports' ? '' : dropDeclarations(b, /clamp\(/))),
};

// The code that runs in the page.
const LIB = String.raw`
window.__rf = (() => {
  const px = value => parseFloat(value) || 0;
  const tol = 0.5;
  const boxes = () => [...document.querySelectorAll('.ix')];
  const wordRows = ix => [...ix.children].filter(row => row.classList.contains('r'));
  const otherRows = ix => [...ix.children].filter(row => row.classList.contains('x'));
  const cellsOf = row => [...row.children].filter(cell => cell.classList.contains('k'));
  const textOf = cell => cell.querySelector(':scope > .c');
  const box = el => { const r = el.getBoundingClientRect(); return {l: r.left, t: r.top, r: r.right, b: r.bottom, w: r.width, h: r.height}; };
  const textBox = el => {
    if (!el || !el.textContent.trim()) return null;
    const range = document.createRange();
    range.selectNodeContents(el);
    const rects = [...range.getClientRects()].filter(r => r.width > 0 && r.height > 0);
    if (!rects.length) return null;
    return {l: Math.min(...rects.map(r => r.left)), t: Math.min(...rects.map(r => r.top)),
            r: Math.max(...rects.map(r => r.right)), b: Math.max(...rects.map(r => r.bottom)), rects};
  };
  const label = el => ((el.closest('[id]') || {}).id || '?');
  const probes = new Map();
  function chOf(el) {
    const cs = getComputedStyle(el);
    const key = [cs.fontFamily, cs.fontSize, cs.fontStyle, cs.fontWeight].join('|');
    if (!probes.has(key)) {
      const probe = document.createElement('div');
      probe.style.cssText = 'position:absolute;visibility:hidden;height:0;padding:0;border:0;width:100ch';
      Object.assign(probe.style, {fontFamily: cs.fontFamily, fontSize: cs.fontSize, fontStyle: cs.fontStyle, fontWeight: cs.fontWeight});
      document.body.appendChild(probe);
      probes.set(key, probe.getBoundingClientRect().width / 100);
      probe.remove();
    }
    return probes.get(key);
  }
  // The width of the rows: the content box of the box.
  const contentWidth = ix => {
    const cs = getComputedStyle(ix);
    return ix.getBoundingClientRect().width - px(cs.paddingLeft) - px(cs.paddingRight) - px(cs.borderLeftWidth) - px(cs.borderRightWidth);
  };
  const BLOCKS = [
    {family: 'g', factor: 30, media: 'screen'},
    {family: 'h', factor: 90, media: 'screen and (orientation: portrait)'},
    {family: 'k', factor: 150, media: 'screen and (orientation: portrait) and (max-device-width: 500px)'},
  ];
  // The state that the rules give, or null near a threshold.
  function expected(ix, halves) {
    if (ix.classList.contains('s')) return null;
    const row = wordRows(ix)[1];
    const em = px(getComputedStyle(row).fontSize), ch = chOf(row), width = contentWidth(ix);
    if (halves === 'width') {
      const m = [...ix.classList].find(c => /^m\d+$/.test(c));
      const limit = Number(m.slice(1)) * ch + 0.8 * em + 6;
      if (Math.abs(width - limit) < 1) return null;
      return width > limit ? 'paired' : 'below';
    }
    const block = BLOCKS.filter(b => matchMedia(b.media).matches).pop();
    const name = [...ix.classList].find(c => new RegExp('^' + block.family + '\\d+-\\d+$').test(c));
    const [, w, h] = name.match(/^[a-z](\d+)-(\d+)$/);
    const a = Number(w) * ch - width, b = Number(h) / 100 * em - block.factor / 100 * width;
    if (Math.abs(a) < 1 || Math.abs(b) < 1) return null;
    return a < 0 && b < 0 ? 'paired' : 'below';
  }
  // The state of a box from the computed values of its rules.
  function state(ix) {
    if (ix.classList.contains('s')) return 'single';
    const rows = wordRows(ix);
    const width = contentWidth(ix);
    const em = px(getComputedStyle(rows[0]).fontSize);
    const states = new Set();
    rows.forEach((row, index) => {
      if (index < rows.length - 1) {
        const margin = px(getComputedStyle(row).marginRight);
        if (Math.abs(margin + width) < tol) states.add('paired');
        else if (Math.abs(margin) < 0.01) states.add('below');
        else states.add('mixed:margin=' + margin.toFixed(3) + '/w=' + width.toFixed(3));
      }
      for (const cell of cellsOf(row)) {
        const cs = getComputedStyle(cell);
        const right = px(cs.paddingRight) / em;
        if (Math.abs(right) < 0.01) states.add('paired');
        else if (Math.abs(right - 0.4) < 0.01) states.add('below');
        else states.add('mixed:pad=' + right.toFixed(3));
        // Paired, every cell of a box with two or more word rows has the
        // room of another row above or below its text.
        states.add(px(cs.paddingTop) + px(cs.paddingBottom) > 0.4 * em + 0.01 ? 'paired' : 'below');
      }
    });
    return states.size === 1 ? [...states][0] : 'mixed:' + [...states].join(',');
  }
  // The checks of the layout test for one box. Returns a list of faults.
  function check(ix, options) {
    const faults = [];
    const fault = text => faults.push(text);
    const rows = wordRows(ix);
    const cells = rows.map(cellsOf);
    const st = state(ix);
    if (st.startsWith('mixed')) fault('not in a clean state: ' + st);
    const want = options.halves ? expected(ix, options.halves) : null;
    if (want && st !== want) fault('state ' + st + ', the rule gives ' + want);
    const width = contentWidth(ix);
    const wrapper = ix.parentElement;
    const wbox = box(wrapper);
    const em = px(getComputedStyle(rows[0]).fontSize);
    const all = cells.flat();
    for (const cell of all) {
      const b = box(cell);
      if (b.w > width + 1 + tol) fault('a cell is wider than the box');
      if (b.l < wbox.l - tol || b.r > wbox.r + tol) fault('a cell is outside its wrapper');
      const t = textBox(textOf(cell));
      // A text may use the right padding of 0.4em that its cell has where
      // the rows are below each other. Paired, it has 0.1em of slack for
      // the rounding of the measurement in another engine.
      if (t && options.bookFonts && t.r > b.r - 1 + (st === 'paired' ? 0.1 * em : 0) + tol)
        fault('a text is ' + ((t.r - b.r + 1) / em).toFixed(2) + 'em wider than its cell: ' + cell.textContent.trim());
      if (t && (t.t < b.t - tol || t.b > b.b + tol)) fault('a text runs out of its cell at the top or bottom: ' + cell.textContent.trim());
    }
    if (st === 'paired') {
      const columns = Math.max(...cells.map(r => r.length));
      for (let i = 0; i < columns; i++) {
        const col = cells.filter(r => i < r.length).map(r => r[i]);
        const b0 = box(col[0]);
        for (const cell of col.slice(1)) {
          const b = box(cell);
          // Each row is a float of its own, and Firefox rounds the lines of
          // each row to the pixel on its own. The cells of a column may
          // then differ by a pixel or two in height, never in width.
          if (Math.abs(b.l - b0.l) > tol || Math.abs(b.r - b0.r) > tol || Math.abs(b.t - b0.t) > 0.15 * em || Math.abs(b.b - b0.b) > 0.15 * em)
            { fault('column ' + (i + 1) + ': the cells do not have the same box: ' + ['l', 'r', 't', 'b'].map(k => (b[k] - b0[k]).toFixed(2)).join(' ') + ' ' + JSON.stringify(cell.textContent)); break; }
        }
        const texts = col.map(cell => textBox(textOf(cell))).filter(Boolean);
        for (let j = 1; j < texts.length; j++)
          if (texts[j].t < texts[j - 1].b - tol) fault('column ' + (i + 1) + ': texts overlap');
      }
    }
    if (st === 'below') {
      // Every row wraps at the same points, and the rows do not overlap.
      const lefts = cells.map(r => r.map(cell => box(cell).l));
      for (let r = 1; r < lefts.length; r++)
        for (let i = 0; i < Math.min(lefts[r].length, lefts[0].length); i++)
          if (Math.abs(lefts[r][i] - lefts[0][i]) > tol) { fault('row ' + (r + 1) + ' wraps at other points'); break; }
      for (let r = 1; r < cells.length; r++) {
        const above = Math.max(...cells[r - 1].map(cell => box(cell).b));
        if (cells[r].some(cell => box(cell).t < above - tol)) fault('row ' + (r + 1) + ' lies over the row above it');
      }
    }
    // Wrapped lines: the texts of one row have the same top, the cells do
    // not overlap, and both ends have a border like the inner borders.
    for (const row of cells) {
      const lines = [];
      for (const cell of row) {
        const b = box(cell);
        const line = lines.find(l => Math.abs(l.t - b.t) < tol);
        if (line) line.cells.push(cell); else lines.push({t: b.t, cells: [cell]});
      }
      for (const line of lines) {
        // The top of the inline box of each text, which follows the line and
        // not the font of an element inside the text. An empty cell has no
        // text.
        const tops = line.cells.map(textOf).filter(c => c && c.textContent.trim()).map(c => c.getClientRects()[0].top);
        // With another font, Chromium can set an itemized text a pixel higher.
        if (tops.length && Math.max(...tops) - Math.min(...tops) > Math.max(tol, 0.1 * em)) fault('the texts of a wrapped line do not have one top: ' + tops.map(t => t.toFixed(2)).join(' '));
        const bs = line.cells.map(box).sort((a, b) => a.l - b.l);
        for (let i = 1; i < bs.length; i++) if (bs[i - 1].r - bs[i].l > 1 + tol) fault('the cells of a wrapped line overlap');
        const inner = getComputedStyle(line.cells[0]);
        for (const [cell, side] of [[line.cells[0], 'Left'], [line.cells[line.cells.length - 1], 'Right']]) {
          const cs = getComputedStyle(cell);
          if (cs['border' + side + 'Width'] !== '1px' || cs['border' + side + 'Style'] !== 'dotted' ||
              cs['border' + side + 'Color'] !== inner.borderRightColor)
            fault('a wrapped line has no ' + side.toLowerCase() + ' border like the inner borders');
        }
      }
    }
    // The rows of full width and the content after the box start below the
    // last cell. The margin below a cell may overlap the next content.
    const bottom = Math.max(...all.map(cell => box(cell).b));
    for (const row of otherRows(ix)) if (box(row).t < bottom - tol) fault('a row of full width lies over the cells');
    const last = Math.max(bottom, ...otherRows(ix).map(row => box(row).b));
    let next = wrapper.nextElementSibling;
    while (next && (getComputedStyle(next).display === 'none' || box(next).h === 0)) next = next.nextElementSibling;
    if (next && box(next).t < last - tol) fault('the content after the box starts above its last cell');
    if (options.copy) {
      const selection = getSelection();
      selection.removeAllRanges();
      const range = document.createRange();
      range.selectNode(ix);
      selection.addRange(range);
      const raw = selection.toString().normalize('NFKC');
      selection.removeAllRanges();
      // The rows in order. A forced break in a cell copies as a line break,
      // so the comparison drops all white space. Chromium copies a MathML x
      // as the italic letter U+1D465, which NFKC turns back into x.
      const copied = raw.replace(/\s+/g, '');
      let at = 0;
      outer: for (const row of cells)
        for (const cell of row) {
          const word = cell.textContent.normalize('NFKC').replace(/\s+/g, '');
          if (!word) continue;
          const found = copied.indexOf(word, at);
          if (found < 0) { fault('the copy does not give the rows in order at "' + word + '"'); break outer; }
          at = found + word.length;
        }
      // White space between two neighbour cells of a row in the copy of
      // both, so that their words do not run together. The online HTML
      // only. Chromium drops the space at the end of each cell text, so the
      // test does not ask it there.
      if (options.spaces) {
        const copyOf = (from, to) => {
          const r = document.createRange();
          r.setStartBefore(from); r.setEndAfter(to);
          selection.removeAllRanges(); selection.addRange(r);
          const text = selection.toString().normalize('NFKC');
          selection.removeAllRanges();
          return text;
        };
        outer: for (const row of cells) {
          const filled = row.filter(cell => cell.textContent.trim());
          for (let i = 1; i < filled.length; i++) {
            const a = copyOf(filled[i - 1], filled[i - 1]).trim(), b = copyOf(filled[i], filled[i]).trim();
            const both = copyOf(filled[i - 1], filled[i]);
            if (!both.includes(a) || !/^\s/.test(both.slice(both.indexOf(a) + a.length)))
              { fault('the copy joins the words "' + a + '" and "' + b + '"'); break outer; }
          }
        }
      }
    }
    return {state: st, faults};
  }
  // A pointer at the middle of each text of a box hits that text.
  function pointer(ix) {
    const faults = [];
    for (const span of ix.querySelectorAll(':scope > .r > .k > .c')) {
      span.scrollIntoView({block: 'center', inline: 'nearest'});
      const t = textBox(span);
      if (!t) continue;
      const r = t.rects[0];
      const x = r.left + Math.min(r.width / 2, 6), y = r.top + r.height / 2;
      if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) continue;
      const hit = document.elementFromPoint(x, y);
      if (!hit || !(hit === span || span.contains(hit)))
        faults.push('a pointer at "' + span.textContent.trim() + '" hits ' + (hit ? hit.tagName.toLowerCase() + '.' + [...hit.classList].join('.') + ' "' + hit.textContent.trim().slice(0, 20) + '"' : 'nothing'));
    }
    return faults;
  }
  return {boxes, check, pointer, state, expected, box, textBox, textOf, wordRows, otherRows, cellsOf, contentWidth, chOf, label};
})();
`;

function parseArgs(argv) {
  const options = {};
  const positional = [];
  for (const arg of argv) {
    const match = arg.match(/^--([a-z0-9-]+)(?:=(.*))?$/);
    if (match) options[match[1]] = match[2] === undefined ? true : match[2];
    else positional.push(arg);
  }
  return {options, positional};
}

const list = (value, fallback) => (value === undefined ? fallback : String(value)).split(',').filter(Boolean);

async function openPage(browser, file, {width = 1000, height = 800, variant = 'full', screen, extraCss = '', scripts = false} = {}) {
  const context = await browser.newContext({
    viewport: {width, height}, javaScriptEnabled: scripts, ...(screen ? {screen} : {}),
  });
  // The stylesheet is final.css in the folder of the page, or, on a
  // comparison page, the final.css that the page links to elsewhere.
  const href = (readFileSync(file, 'utf8').match(/<link\b[^>]*\bhref="((?:[^"]*\/)?final\.css)"/) || [])[1];
  assert.ok(href, `${file}: one link to final.css`);
  const cssFile = join(dirname(file), href);
  const css = readFileSync(cssFile, 'utf8');
  const variantCss = VARIANTS[variant](css);
  // Inline rules resolve their URLs against the page, so a changed
  // stylesheet needs the folder of the page.
  assert.ok(variantCss === css || dirname(cssFile) === dirname(file), `${file}: --variant and --css need final.css in the folder of the page`);
  // Without the page's own scripts, remote fonts and media need no network.
  const page = await context.newPage();
  await page.goto(pageUrl(file));
  // Routes do not apply to file URLs, so the variant replaces the stylesheet
  // link in place. final.css is in the folder of the page, so its relative
  // URLs keep their meaning.
  const replaced = await page.evaluate(variantCss => {
    const links = [...document.querySelectorAll('link[rel~="stylesheet"]')].filter(link => /(^|\/)final\.css$/.test(link.getAttribute('href')));
    if (variantCss === null) return links.length;
    for (const link of links) {
      const style = document.createElement('style');
      style.textContent = variantCss;
      link.replaceWith(style);
    }
    return links.length;
  }, variantCss === css ? null : variantCss);
  assert.equal(replaced, 1, `${file}: one link to final.css`);
  // addStyleTag waits for a load event that never comes without scripts.
  if (extraCss) await page.evaluate(css => { const style = document.createElement('style'); style.textContent = css; document.head.append(style); }, extraCss);
  await page.evaluate(LIB);
  await fontsLoaded(page);
  return {context, page};
}

// Without scripts, Firefox never settles document.fonts.ready, so the test
// polls the status after a layout. A new window width can need a face that
// was not loaded yet, so the test waits again after each resize.
async function fontsLoaded(page) {
  for (let i = 0; i < 200; i++) {
    const status = await page.evaluate(() => { void document.body.offsetHeight; return document.fonts.status; });
    if (status === 'loaded' && i > 0) return;
    await new Promise(done => setTimeout(done, 50));
  }
  throw new Error('the fonts did not load');
}

const sizeCss = size => `html { font-size: ${size}% !important; }`;
const WIDE_FONT = 'body, body *:not(math):not(math *) { font-family: "DejaVu Serif" !important; }';

class Report {
  constructor(name) { this.name = name; this.faults = []; this.runs = 0; this.notes = []; }
  add(where, faults) { this.runs++; for (const f of faults) this.faults.push(`${where}: ${f}`); }
  note(text) { this.notes.push(text); }
  finish() {
    for (const note of this.notes) console.log(note);
    // The count of each kind of fault, without the place and the words.
    const kinds = new Map();
    for (const fault of this.faults) {
      const kind = fault.split(': ').slice(1).join(': ').replace(/^[^:]*-id-[^:]*: |^section-[^:]*: /, '')
        .replace(/"[^"]*"/g, '"…"').replace(/: [^:]*$/, '').replace(/[0-9]+(\.[0-9]+)?/g, 'N');
      kinds.set(kind, (kinds.get(kind) || 0) + 1);
    }
    for (const [kind, count] of [...kinds].sort((a, b) => b[1] - a[1])) console.log(`KIND ${count} ${kind}`);
    // The count of faults for each page, variant and text size.
    const places = new Map();
    for (const fault of this.faults) {
      const place = fault.split(': ')[0].replace(/ shift \d+$/, '').replace(/ \d+px$/, '');
      places.set(place, (places.get(place) || 0) + 1);
    }
    for (const [place, count] of [...places].sort((a, b) => b[1] - a[1]).slice(0, 40)) console.log(`WHERE ${count} ${place}`);
    const shown = this.faults.slice(0, 200);
    for (const fault of shown) console.log('FAIL ' + fault);
    if (this.faults.length > shown.length) console.log(`... and ${this.faults.length - shown.length} more`);
    console.log(`${this.name}: ${this.runs} runs, ${this.faults.length} faults`);
    return this.faults.length ? 1 : 0;
  }
}

// An ePub page declares the ePub namespace. The test reads that from the
// page, not from its path, so that a copy of the ePub folder counts too.
const isEpubPage = file => readFileSync(file, 'utf8').slice(0, 2000).includes('xmlns:epub=');

async function layout(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  const sizes = list(options.sizes, '100,150,200').map(Number);
  const fonts = list(options.fonts, 'book,wide');
  const halves = options.halves || 'width';
  for (const file of files) {
    const epub = isEpubPage(file);
    for (const font of fonts) {
      for (const size of sizes) {
        // --css adds rules, for example to break the layout on purpose.
        const extra = sizeCss(size) + (font === 'wide' ? WIDE_FONT : '') + (options.css || '');
        const {context, page} = await openPage(browser, file, {width: widths[0], extraCss: extra, variant: options.variant || 'full'});
        // --media=print: the page as a print lays it out. Online, the
        // structure rules apply in a print too.
        if (options.media) await page.emulateMedia({media: options.media});
        // The block for the engine of KOReader uses a media feature that no
        // browser knows, so its query is false and the results here hold.
        if (epub && await page.evaluate(() => matchMedia('(-cr-max-cre-dom-version: 99999999)').matches)) {
          report.add(`${engine} ${file.split('/').pop()} ${size}%`, ['the query of the KOReader block is true']);
        }
        for (const width of widths) {
          await page.setViewportSize({width, height: 800});
          await fontsLoaded(page);
          const result = await page.evaluate(({bookFonts, halves, copy, spaces, scrollBoxes, epub, widePage}) => {
            const out = {faults: [], states: {}, boxes: 0};
            for (const ix of __rf.boxes()) {
              out.boxes++;
              // Chromium and Firefox do not split a scroll box across pages,
              // so in the ePub no box around an example may scroll or hide.
              if (scrollBoxes) for (let el = ix.parentElement; el; el = el.parentElement) {
                const style = getComputedStyle(el);
                for (const value of [style.overflowX, style.overflowY])
                  if (/^(auto|scroll|hidden)$/.test(value)) {
                    out.faults.push(__rf.label(ix) + ': an ancestor is a scroll box: ' + el.tagName.toLowerCase() + '.' + [...el.classList].join('.') + ' ' + value);
                    break;
                  }
              }
              const {state, faults} = __rf.check(ix, {bookFonts, halves, copy, spaces});
              out.states[state] = (out.states[state] || 0) + 1;
              for (const f of faults) out.faults.push(__rf.label(ix) + ': ' + f);
            }
            // The boxes around a wrapper. In the ePub, no character lies
            // outside a box with rfe or rfo, unless a scroll box inside it
            // brings it into view. Online, no box with rfo scrolls sideways.
            // On a wide page, each example inside a box with rfo has its
            // rows paired. The limits: a box with rfe of 9.6em or more, and
            // a box with rfo of 10.2em or more (the limit of the layout
            // table). With a wider font, the title of an example (two
            // no-break spaces, no break point) can be wider than its box, so
            // with that font the check skips the characters of
            // div.example-title, and it checks only the boxes with rfe: the
            // least width of the plain content in a layout table grows with
            // the font.
            const scrollsInto = (el, r, stop) => {
              for (; el && el !== stop; el = el.parentElement) {
                const style = getComputedStyle(el);
                if (!/auto|scroll/.test(style.overflowX) || el.scrollWidth <= el.clientWidth) continue;
                const b = el.getBoundingClientRect();
                if (r.left >= b.left - el.scrollLeft - 2 && r.right <= b.left - el.scrollLeft + el.scrollWidth + 2) return true;
              }
              return false;
            };
            for (const box of document.querySelectorAll(bookFonts ? 'div.rfe, div.rfo' : 'div.rfe')) {
              const b = box.getBoundingClientRect();
              const em = parseFloat(getComputedStyle(box).fontSize);
              const outer = box.classList.contains('rfo');
              // In the ePub, the rows of a layout table stand below each
              // other, so its limit is that of an example.
              if (b.width < (outer && !epub ? 10.2 : 9.6) * em - 0.5) continue;
              const label = __rf.label(box) + ' ' + box.className;
              if (epub) {
                let cut = 0, sample = '';
                const walker = document.createTreeWalker(box, NodeFilter.SHOW_TEXT);
                for (let node = walker.nextNode(); node; node = walker.nextNode()) {
                  for (let i = 0; i < node.length; i++) {
                    if (/\s/.test(node.data[i])) continue;
                    if (!bookFonts && node.parentElement.closest('div.example-title')) continue;
                    const range = document.createRange();
                    range.setStart(node, i); range.setEnd(node, i + 1);
                    const r = range.getBoundingClientRect();
                    if (!r.width) continue;
                    if ((r.right > b.right + 1 || r.left < b.left - 1) && !scrollsInto(node.parentElement, r, box)) {
                      cut++;
                      if (sample.length < 30) sample += node.data[i];
                    }
                  }
                }
                if (cut) out.faults.push(`${label}: ${cut} characters outside a box of ${(b.width / em).toFixed(1)}em: ${sample}`);
              } else if (outer && box.scrollWidth > box.clientWidth + 1) {
                out.faults.push(`${label}: a box of ${(b.width / em).toFixed(1)}em scrolls sideways (${box.scrollWidth} > ${box.clientWidth})`);
              }
              if (widePage && outer)
                for (const ix of box.querySelectorAll('.ix'))
                  if (!['paired', 'single'].includes(__rf.state(ix))) out.faults.push(`${label}: on a wide page an example inside has the state ${__rf.state(ix)}`);
            }
            // The space around each box with rfe or rfo. Without a scroll
            // box, the box needs its own formatting context, or the margins
            // of its content collapse with the margins outside it. The space
            // from the text before the box to its first text, and from its
            // last text to the text after it, must be the space of the same
            // page with scroll boxes, within 1 px. A box that would scroll
            // there is not compared.
            if (scrollBoxes) {
              const textBox = node => {
                if (!node.data.trim()) return null;
                const range = document.createRange();
                range.selectNodeContents(node);
                const rects = [...range.getClientRects()].filter(r => r.width && r.height);
                return rects.length ? {top: Math.min(...rects.map(r => r.top)), bottom: Math.max(...rects.map(r => r.bottom))} : null;
              };
              const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
              const step = (from, forward, inside) => {
                walker.currentNode = from;
                for (let node = forward ? walker.nextNode() : walker.previousNode(); node; node = forward ? walker.nextNode() : walker.previousNode()) {
                  if (inside && !inside.contains(node)) return null;
                  const b = textBox(node);
                  if (b) return b;
                }
                return null;
              };
              const spaces = () => [...document.querySelectorAll('div.rfe, div.rfo')].map(box => {
                let last = box;
                while (last.lastChild) last = last.lastChild;
                const first = step(box, true, box);
                const final = (last.nodeType === 3 && textBox(last)) || step(last, false, box);
                const before = step(box, false, null);
                const after = step(last, true, null);
                return {box, above: before && first ? first.top - before.bottom : null,
                        below: after && final ? after.top - final.bottom : null};
              });
              const got = spaces();
              const style = document.createElement('style');
              style.textContent = 'div.rfe.rfe.rfe.rfe, div.rfo.rfo.rfo.rfo { overflow: visible !important; overflow-x: auto !important; display: block !important; }';
              document.head.append(style);
              void document.body.offsetHeight;
              const base = spaces();
              const scrolls = base.map(({box}) => box.scrollWidth > box.clientWidth + 1);
              style.remove();
              void document.body.offsetHeight;
              got.forEach((g, i) => {
                if (scrolls[i]) return;
                const label = __rf.label(g.box) + ' ' + g.box.className;
                for (const side of ['above', 'below']) {
                  const a = g[side], b = base[i][side];
                  if (a !== null && b !== null && Math.abs(a - b) > 1)
                    out.faults.push(`${label}: the space ${side} the box is ${a.toFixed(1)} px, with a scroll box ${b.toFixed(1)} px`);
                }
              });
            }
            // The page may scroll sideways for other reasons (a long word in
            // a heading at a large text size). The layout must not add to it.
            const scroll = document.scrollingElement;
            const wide = scroll.scrollWidth;
            if (wide > scroll.clientWidth + 0.5) {
              const style = document.createElement('style');
              style.textContent = '.ix, .ix * { all: revert !important; } div.rfw, div.rfe, div.rfo { all: revert !important; }';
              document.head.append(style);
              const plain = scroll.scrollWidth;
              style.remove();
              void document.body.offsetHeight;
              if (wide > Math.max(plain, scroll.clientWidth) + 0.5) out.faults.push('the layout makes the page scroll sideways: ' + wide + ' > ' + plain);
            }
            return out;
          }, {bookFonts: font === 'book', halves, copy: options.copy !== 'no', spaces: options.spaces === 'yes' || (!epub && options.spaces !== 'no'),
              scrollBoxes: epub && (options.variant || 'full') === 'full', epub, widePage: width >= 1000 && size === 100});
          const where = `${engine} ${file.split('/').slice(-2).join('/')} ${font} ${size}% ${width}px`;
          report.add(where, result.faults);
          report.note(`${where}: ${result.boxes} examples, states ${JSON.stringify(result.states)}`);
          const doPointer = options.pointer === 'all' || (options.pointer !== 'none' && width === widths[0] && size === sizes[0] && font === fonts[0]);
          if (doPointer) {
            const faults = await page.evaluate(() => {
              const out = [];
              for (const ix of __rf.boxes()) for (const f of __rf.pointer(ix)) out.push(__rf.label(ix) + ': ' + f);
              return out;
            });
            report.add(where + ' pointer', faults);
          }
        }
        if (options.a11y && size === sizes[0] && font === fonts[0]) {
          // The accessibility tree of the first example: a table of rows of
          // cells. In the online HTML, the example of the fixture with a
          // joined line lists the whole Lojban row first.
          const where = `${engine} ${file.split('/').slice(-2).join('/')} accessibility tree`;
          const faults = [];
          const first = page.locator('.ix').first();
          if (await first.count()) {
            const tree = await first.ariaSnapshot();
            if (!/^- table/.test(tree) || !/^  - row/m.test(tree) || !/^    - cell/m.test(tree))
              faults.push('the first example is not a table of rows of cells:\n' + tree);
          }
          const joined = page.locator('.ix', {hasText: '[within]'}).first();
          if (!epub && await joined.count()) {
            const tree = await joined.ariaSnapshot();
            const lojban = tree.lastIndexOf('gerku'), gloss = tree.indexOf('The');
            const words = ['lo', 'nanmu', "ca'u", "ne'i", 'batci', 'gerku', 'The', 'man', '[front]', '[within]', 'bites', 'dog'];
            let at = -1, ok = true;
            for (const word of words) { const found = tree.indexOf(word, at + 1); if (found < 0) { ok = false; break; } at = found; }
            if (!ok || lojban > gloss) faults.push('the tree does not list the whole Lojban row first:\n' + tree);
          }
          report.add(where, faults);
        }
        await context.close();
      }
    }
  }
}

// The cells that a rule moves: each cell box with the full rules, and with
// the rules of --css added. A cell that moves more than 0.5 px is a fault.
async function moves(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  const sizes = list(options.sizes, '100,150,200').map(Number);
  assert(options.css, 'moves needs --css=RULES');
  const measure = page => page.evaluate(() => [...document.querySelectorAll('.ix .k')].map(cell => {
    const b = cell.getBoundingClientRect();
    return [b.left, b.top, b.width, b.height];
  }));
  const single = page => page.evaluate(() => [...document.querySelectorAll('.ix .k')].map(cell => cell.closest('.ix').classList.contains('s')));
  for (const file of files) for (const size of sizes) {
    const {context, page} = await openPage(browser, file, {width: widths[0], extraCss: sizeCss(size)});
    for (const width of widths) {
      await page.setViewportSize({width, height: 800});
      await fontsLoaded(page);
      const before = await measure(page);
      await page.evaluate(css => { const style = document.createElement('style'); style.id = 'rf-moves'; style.textContent = css; document.head.append(style); }, options.css);
      await fontsLoaded(page);
      const after = await measure(page);
      await page.evaluate(() => document.getElementById('rf-moves').remove());
      // A box of one row (class s) has nothing to line up: a move under
      // 0.5 px there is a rounding of the gap. A cell of any other box may
      // not move.
      const kinds = await single(page);
      const shift = before.map((b, i) => Math.max(...b.map((v, k) => Math.abs(v - after[i][k]))));
      const limit = i => (kinds[i] ? 0.5 : 0.1);
      const moved = shift.filter((v, i) => v > limit(i)).length;
      const largest = flag => Math.max(0, ...shift.filter((v, i) => kinds[i] === flag));
      const where = `${engine} ${file.split('/').pop()} ${size}% ${width}px`;
      report.note(`${where}: ${before.length} cells, ${moved} moved; largest move ${largest(false).toFixed(2)} px, ` +
                  `in boxes of one row ${largest(true).toFixed(2)} px`);
      report.add(where, moved ? [`${moved} of ${before.length} cells move`] : []);
    }
    await context.close();
  }
}

// Without clamp() the rows are always paired.
async function noclamp(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  const sizes = list(options.sizes, '100,150,200').map(Number);
  for (const file of files) for (const size of sizes) {
    const {context, page} = await openPage(browser, file, {width: widths[0], variant: 'noclamp', extraCss: sizeCss(size)});
    for (const width of widths) {
      await page.setViewportSize({width, height: 800});
      await fontsLoaded(page);
      const states = await page.evaluate(() => __rf.boxes().map(ix => __rf.state(ix)));
      const bad = states.filter(s => s !== 'paired' && s !== 'single');
      report.add(`${engine} ${file.split('/').pop()} noclamp ${size}% ${width}px`, bad.length ? [`${bad.length} examples not paired: ${[...new Set(bad)].join(' ')}`] : []);
    }
    await context.close();
  }
}

// The page break test. Each page of the ePub goes into page columns of
// COL x PAGE px with a text size of EM px times the size, after a spacer
// of SHIFT px. For each example after a full new layout:
//   cut      a cell box that a page edge crosses
//   cuttext  a text that a page edge crosses
//   frag     a cell in more than one piece
//   apart    two cells of one column on different pages (paired state)
//   off      two cells of one column with different left edges (paired)
//   overlap  two texts of one column that touch, or that are in the wrong
//            order (paired)
//   tallcell a cell more than 5 percent higher than the lowest cell of its
//            example (paired)
//   spill    a text that ends right of the column
async function pagebreak(browser, engine, files, options, report) {
  const sizes = list(options.sizes, '100,125,150,200').map(Number);
  const col = Number(options.col || 330), pageHeight = Number(options.page || 712), em = Number(options.em || 18);
  const shifts = options.steps
    ? Array.from({length: Number(options.steps)}, (_, i) => Math.round(i * pageHeight / Number(options.steps)))
    : list(options.shifts, '0,150,300,450').map(Number);
  const gap = 40;
  for (const file of files) {
    const {context, page} = await openPage(browser, file, {width: 393, height: 780, variant: options.variant || 'full'});
    if (!(await page.evaluate(() => __rf.boxes().length))) { await context.close(); continue; }
    for (const size of sizes) {
      let known = 0;
      for (const shift of shifts) {
        const result = await page.evaluate(({size, shift, col, pageHeight, em, gap, firefox}) => {
          const step = col + gap;
          document.documentElement.style.fontSize = (em * size / 100) + 'px';
          const B = document.body.style;
          Object.assign(B, {margin: '0', padding: '0', width: col + 'px', maxWidth: 'none', height: pageHeight + 'px',
            columns: col + 'px auto', columnGap: gap + 'px', columnFill: 'auto', overflow: 'visible'});
          let spacer = document.getElementById('rf-spacer');
          if (!spacer) { spacer = document.createElement('div'); spacer.id = 'rf-spacer'; document.body.insertBefore(spacer, document.body.firstChild); }
          spacer.style.height = shift + 'px';
          // A full new layout before the read. WebKit moves the boxes below
          // a spacer that changes, and does not lay them out again.
          B.display = 'none'; void document.documentElement.offsetHeight; B.display = ''; void document.body.offsetHeight;
          const origin = document.body.getBoundingClientRect();
          const colOf = x => Math.floor((x - origin.left + 0.5) / step);
          const faults = [];
          let known = 0, cells = 0;
          for (const ix of __rf.boxes()) {
            const flag = (kind, cell) => faults.push(__rf.label(ix) + ': ' + kind + (cell ? ': ' + cell.textContent.trim().slice(0, 30) : ''));
            // Firefox does not split a layout table across pages at all,
            // also with plain tables. An example inside a layout table that
            // is taller than a page then runs past the page.
            // In the ePub, the rows of a layout table stand below each other
            // as blocks, and these limits do not apply.
            const outer = [ix.closest('div.rfo > table')].find(t => t && getComputedStyle(t).display === 'table');
            const unsplit = firefox && outer && [...outer.getClientRects()].reduce((sum, r) => sum + r.height, 0) > pageHeight + 0.5;
            // A layout table needs a page of 10.2em. On a narrower page, its
            // box shows what it does not hold, so its cells can spill.
            const narrowPage = outer && col < 10.2 * parseFloat(getComputedStyle(outer).fontSize);
            const rows = __rf.wordRows(ix).map(__rf.cellsOf);
            const boxes = rows.map(r => r.map(k => k.getBoundingClientRect()));
            const texts = rows.map(r => r.map(k => __rf.textBox(__rf.textOf(k))));
            const paired = ix.classList.contains('s') || rows.length < 2 ||
              boxes.every(r => !r.length || !boxes[0].length || (Math.abs(r[0].top - boxes[0][0].top) < 1.5 && colOf(r[0].left) === colOf(boxes[0][0].left)));
            const heights = boxes.flat().map(q => q.height);
            const lowest = Math.min(...heights);
            rows.forEach((r, ri) => r.forEach((k, i) => {
              cells++;
              const q = boxes[ri][i], t = texts[ri][i];
              const page = colOf(q.left);
              const top = origin.top, bottom = origin.top + pageHeight;
              let bad = [];
              if (k.getClientRects().length > 1) bad.push('frag');
              if (q.bottom > bottom + 0.5 || q.top < top - 0.5) bad.push('cut');
              if (t && t.rects.some(x => x.bottom > bottom + 0.5 || x.top < top - 0.5)) bad.push('cuttext');
              if (t && t.r - origin.left - page * step > col + 1) bad.push('spill');
              if (paired && rows.length > 1 && q.height > lowest * 1.05) bad.push('tallcell');
              if (paired && ri > 0 && boxes[0][i]) {
                const q0 = boxes[0][i];
                if (colOf(q.left) !== colOf(q0.left)) bad.push('apart');
                else if (Math.abs(q.left - q0.left) > 1.5 || Math.abs(q.top - q0.top) > 1.5) bad.push('off');
                const up = texts[ri - 1][i];
                if (t && up && colOf(t.l) === colOf(up.l) && t.t < up.b - 1) bad.push('overlap');
              }
              if (bad.length && (unsplit || narrowPage)) { known += bad.length; bad = []; }
              for (const kind of bad) flag(kind, k);
            }));
          }
          return {faults, known, cells};
        }, {size, shift, col, pageHeight, em, gap, firefox: engine === 'firefox'});
        report.add(`${engine} ${file.split('/').pop()} ${options.variant || 'full'} ${size}% shift ${shift}`, result.faults);
        known += result.known;
      }
      if (known) report.note(`KNOWN ${known} faults inside a layout table that Firefox does not split, or on a page under 10.2em: ${file.split('/').pop()} ${size}%`);
    }
    await context.close();
  }
}

// The four tests of the size switch.
async function switchTests(browser, engine, files, options, report) {
  const sizes = list(options.sizes, '100,125,150,200').map(Number);
  const windows = [
    // [width, height, screen width, screen height]
    [320, 640, 360, 740], [360, 740, 360, 740], [390, 844, 390, 844], [412, 915, 412, 915],
    [740, 360, 740, 360], [844, 390, 844, 390],
    [600, 900, 800, 1280], [768, 1024, 768, 1024], [1024, 768, 1024, 768], [480, 900, 1200, 1900],
    [1280, 800, 1280, 800],
  ];
  for (const file of files) {
    // (a) Sizes of the window and the text, with both halves (a reader
    // without @supports) and with the width half.
    for (const [variant, halves] of [['playbooks', 'both'], ['full', 'width']]) {
      for (const [width, height, sw, sh] of windows) for (const size of sizes) {
        const {context, page} = await openPage(browser, file, {width, height, variant, screen: {width: sw, height: sh}, extraCss: sizeCss(size)});
        const result = await page.evaluate(({halves}) => {
          const faults = [];
          const device = matchMedia('(max-device-width: 500px)').matches;
          const factor = matchMedia('screen and (orientation: portrait) and (max-device-width: 500px)').matches ? 1.5
            : matchMedia('screen and (orientation: portrait)').matches ? 0.9 : 0.3;
          const states = {};
          for (const ix of __rf.boxes()) {
            const st = __rf.state(ix);
            states[st] = (states[st] || 0) + 1;
            const label = __rf.label(ix);
            if (st.startsWith('mixed')) { faults.push(label + ': not clean: ' + st); continue; }
            const want = __rf.expected(ix, halves);
            if (want && want !== st) faults.push(label + ': state ' + st + ', the last block gives ' + want);
            if (st === 'paired' && halves === 'both') {
              const b = ix.getBoundingClientRect();
              if (b.height > factor * __rf.contentWidth(ix) + 1) faults.push(label + ': paired and taller than K times its width');
              if (innerHeight >= factor * __rf.contentWidth(ix) && b.height > innerHeight + 1) faults.push(label + ': paired and taller than the window');
            }
          }
          return {faults, states, device, factor};
        }, {halves});
        const where = `${engine} ${file.split('/').pop()} ${variant} ${width}x${height} screen ${sw}x${sh} ${size}%`;
        report.note(`${where}: phone query ${result.device}, factor ${result.factor}, ${JSON.stringify(result.states)}`);
        if ((sw <= 500) !== result.device && width < height) report.note(`${where}: the engine does not emulate the device width`);
        report.add(where, result.faults);
        await context.close();
      }
    }
    // (b) and (c): widths at, near and above the threshold.
    for (const [variant, halves] of [['playbooks', 'both'], ['full', 'width']]) {
      const {context, page} = await openPage(browser, file, {width: 1400, height: 1000, variant});
      const result = await page.evaluate(({halves}) => {
        const faults = [];
        let runs = 0;
        const boxes = __rf.boxes().filter(ix => !ix.classList.contains('s'));
        for (const ix of boxes.slice(0, 60)) {
          const wrapper = ix.parentElement;
          const row = __rf.wordRows(ix)[1];
          const cs = getComputedStyle(row);
          const em = parseFloat(cs.fontSize), ch = __rf.chOf(row);
          let limit;
          if (halves === 'width') {
            const m = [...ix.classList].find(c => /^m\d+$/.test(c));
            limit = Number(m.slice(1)) * ch + 0.8 * em + 6;
          } else {
            const name = [...ix.classList].find(c => /^g\d+-\d+$/.test(c));
            const [, w, h] = name.match(/^g(\d+)-(\d+)$/);
            limit = Math.max(Number(w) * ch, Number(h) / 100 * em / 0.3);
          }
          const label = __rf.label(ix);
          const offsets = [0, 0.001, -0.001, 0.01, -0.01, 0.05, -0.05, 0.1, -0.1, 0.2, -0.2];
          for (const offset of offsets) {
            wrapper.style.width = (limit + 1 + offset) + 'px';
            wrapper.style.minWidth = '0';
            const st = __rf.state(ix);
            runs++;
            if (st.startsWith('mixed')) faults.push(label + ' at the threshold ' + (offset >= 0 ? '+' : '') + offset + 'px: ' + st);
          }
          for (let k = 0; k < 20; k++) {
            wrapper.style.width = (limit + 1 + 0.3 + k * 0.137) + 'px';
            const st = __rf.state(ix);
            runs++;
            if (st !== 'paired') faults.push(label + ' at ' + (0.3 + k * 0.137).toFixed(3) + 'px above the threshold: ' + st);
          }
          wrapper.style.width = '';
          wrapper.style.minWidth = '';
        }
        return {faults, runs};
      }, {halves});
      report.add(`${engine} ${file.split('/').pop()} ${variant} threshold (${result.runs} widths)`, result.faults);
      await context.close();
    }
    // (d) A reader without @supports: only the window height changes.
    for (const [width, heights] of [[390, [700, 760, 844, 900, 1200]], [844, [300, 390, 500, 600, 800]]]) for (const size of sizes) {
      const {context, page} = await openPage(browser, file, {width, height: heights[0], variant: 'playbooks', screen: {width, height: heights[2]}, extraCss: sizeCss(size)});
      const shots = [];
      for (const height of heights) {
        await page.setViewportSize({width, height});
        await fontsLoaded(page);
        shots.push(await page.evaluate(() => __rf.boxes().map(ix => { const b = ix.getBoundingClientRect(); return __rf.state(ix) + ' ' + b.width.toFixed(2) + 'x' + b.height.toFixed(2); })));
      }
      const faults = [];
      for (let i = 1; i < shots.length; i++) {
        const changed = shots[i].filter((s, j) => s !== shots[0][j]).length;
        if (changed) faults.push(`${changed} examples change their state or size between heights ${heights[0]} and ${heights[i]}`);
      }
      report.add(`${engine} ${file.split('/').pop()} height only, width ${width}, ${size}%`, faults);
      await context.close();
    }
  }
}

// Every cell text 8 percent wider than measured: the columns stay in step.
async function font(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  for (const file of files) {
    const {context, page} = await openPage(browser, file, {width: widths[0]});
    for (const width of widths) {
      await page.setViewportSize({width, height: 800});
      await fontsLoaded(page);
      const faults = await page.evaluate(() => {
        for (const span of document.querySelectorAll('.ix .k > .c')) {
          span.style.letterSpacing = '';
          const t = __rf.textBox(span);
          const chars = span.textContent.replace(/\s/g, '').length;
          if (t && chars) span.style.letterSpacing = (0.08 * (t.r - t.l) / chars) + 'px';
        }
        const out = [];
        for (const ix of __rf.boxes()) {
          if (__rf.state(ix) !== 'paired') continue;
          const cells = __rf.wordRows(ix).map(__rf.cellsOf);
          const columns = Math.max(...cells.map(r => r.length));
          for (let i = 0; i < columns; i++) {
            const col = cells.filter(r => i < r.length).map(r => __rf.box(r[i]));
            if (col.some(b => Math.abs(b.l - col[0].l) > 0.5 || Math.abs(b.t - col[0].t) > 0.5 || Math.abs(b.b - col[0].b) > 0.5))
              { out.push(__rf.label(ix) + ': column ' + (i + 1) + ' is out of step'); break; }
          }
        }
        return out;
      });
      report.add(`${engine} ${file.split('/').pop()} 8% wider texts ${width}px`, faults);
    }
    await context.close();
  }
}

// Text columns from 0 to 9.6em: no character leaves its wrapper.
async function narrow(browser, engine, files, options, report) {
  const sizes = list(options.sizes, '100,200').map(Number);
  const columns = list(options.columns, '0,0.5,1,2,3,4,5,6,8,9.6').map(Number);
  for (const file of files) for (const size of sizes) {
    const {context, page} = await openPage(browser, file, {width: 400, extraCss: sizeCss(size) + (options.css || '')});
    for (const column of columns) {
      const result = await page.evaluate(column => {
        let style = document.querySelector('style.rf-narrow');
        if (!style) { style = document.createElement('style'); style.className = 'rf-narrow'; document.head.append(style); }
        style.textContent = `div.example-contents, div.example-contents ~ *, body > *, section, div.section { max-width: none !important; }
          div.example-contents { width: ${column}em !important; margin: 0 !important; padding: 0 !important; }`;
        let cut = 0, total = 0;
        // A formula does not wrap. A character that its scroll box (the
        // wrapper of the online HTML, or the row of a formula) can bring
        // into view counts as inside.
        const scrolls = (el, r, stop) => {
          // The box of a glyph reaches down to the descent of its font, which
          // holds no ink for most glyphs: a denominator of a formula can reach
          // past the bottom of its row and show in full.
          const descent = 0.25 * parseFloat(getComputedStyle(el).fontSize);
          for (; el && el !== stop.parentElement; el = el.parentElement) {
            if (!/auto|scroll/.test(getComputedStyle(el).overflowX) || el.scrollWidth <= el.clientWidth) continue;
            // scrollWidth is a whole number and counts the advance of a
            // glyph. The box of an italic glyph reaches past it.
            const b = el.getBoundingClientRect(), slack = Math.max(1.5, 0.1 * parseFloat(getComputedStyle(el).fontSize));
            const left = b.left - el.scrollLeft, top = b.top - el.scrollTop;
            if (r.left >= left - slack && r.right <= left + el.scrollWidth + slack &&
                r.top >= top - slack && r.bottom <= top + Math.max(el.scrollHeight, b.height) + slack + descent) return true;
          }
          return false;
        };
        for (const ix of __rf.boxes()) {
          const w = ix.parentElement.getBoundingClientRect();
          const walker = document.createTreeWalker(ix, NodeFilter.SHOW_TEXT);
          for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            if (node.parentElement.closest('.kr')) continue;
            for (let i = 0; i < node.length; i++) {
              if (/\s/.test(node.data[i])) continue;
              const range = document.createRange();
              range.setStart(node, i); range.setEnd(node, i + 1);
              const r = range.getBoundingClientRect();
              if (!r.width) continue;
              total++;
              if ((r.left < w.left - 0.5 || r.right > w.right + 0.5 || r.top < w.top - 0.5 || r.bottom > w.bottom + 0.5) &&
                  !scrolls(node.parentElement, r, ix.parentElement)) cut++;
            }
          }
        }
        return {cut, total};
      }, column);
      report.add(`${engine} ${file.split('/').pop()} column ${column}em ${size}%`, result.cut ? [`${result.cut} of ${result.total} characters are outside their wrapper`] : []);
    }
    await context.close();
  }
}

// The phrase search of the browser. In the online HTML, WebKit and Firefox
// find a phrase of several words of a Lojban row. Chromium finds a single
// word only, because each cell has a set width. Each engine finds one word.
async function find(browser, engine, files, options, report) {
  const phrases = list(options.phrases, '').length ? String(options.phrases).split('|') : [];
  assert(phrases.length, 'find needs --phrases=PHRASE|PHRASE');
  for (const file of files) {
    const {context, page} = await openPage(browser, file, {width: 393, height: 780});
    const faults = [];
    for (const phrase of phrases) {
      const hits = await page.evaluate(phrase => {
        getSelection().removeAllRanges();
        let n = 0, inside = 0;
        while (window.find(phrase, false, false, false) && n < 200) {
          n++;
          const node = getSelection().anchorNode;
          if (node && node.parentElement && node.parentElement.closest('.ix')) inside++;
        }
        return inside;
      }, phrase);
      const several = phrase.trim().includes(' ');
      const must = !several || (!isEpubPage(file) && engine !== 'chromium');
      report.note(`${engine} ${file.split('/').pop()} "${phrase}": ${hits} hits in examples`);
      if (must && !hits) faults.push(`no hit for "${phrase}" in an example`);
    }
    report.add(`${engine} ${file.split('/').pop()} find`, faults);
    await context.close();
  }
}

// An overlay that the page script opens from a word inside a cell paints
// above every cell. The page runs its scripts. Each word card link inside a
// cell opens its card from the keyboard, and each other cell text inside
// the card must be under it.
async function overlay(browser, engine, files, options, report) {
  const widths = list(options.widths, '390,1000').map(Number);
  let links = 0;
  const LINKS = '.ix .k > .c a[href*="#"]';
  for (const file of files) for (const width of widths) {
    const context = await browser.newContext({viewport: {width, height: 844}});
    const page = await context.newPage();
    await page.goto(pathToFileURL(file).href, {waitUntil: 'load'});
    await page.evaluate(() => document.fonts.ready);
    const count = await page.locator(LINKS).count();
    const where = `${engine} ${file.split('/').slice(-2).join('/')} ${width}px`;
    const faults = [];
    for (let i = 0; i < count; i++) {
      const link = page.locator(LINKS).nth(i);
      await link.evaluate(a => { a.scrollIntoView({block: 'start'}); window.scrollBy(0, -150); });
      await page.keyboard.press('Shift');
      await link.evaluate(a => { a.blur(); a.focus({preventScroll: true}); });
      const opened = await page.waitForSelector('#cll-word-card', {timeout: 3000}).then(() => true, () => false);
      if (!opened) continue;
      links++;
      await page.waitForTimeout(300);
      const result = await page.evaluate(() => {
        const card = document.getElementById('cll-word-card');
        const box = card.getBoundingClientRect();
        const out = [];
        for (const span of document.querySelectorAll('.ix .k > .c')) {
          if (span.contains(card)) continue;
          const range = document.createRange();
          range.selectNodeContents(span);
          for (const r of range.getClientRects()) {
            const left = Math.max(r.left, box.left) + 1, right = Math.min(r.right, box.right) - 1;
            const top = Math.max(r.top, box.top) + 1, bottom = Math.min(r.bottom, box.bottom) - 1;
            if (left >= right || top >= bottom) continue;
            const x = (left + right) / 2, y = (top + bottom) / 2;
            if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) continue;
            const hit = document.elementFromPoint(x, y);
            if (!card.contains(hit)) out.push(`the text "${span.textContent.trim()}" of another cell is on top of the card`);
            break;
          }
        }
        return {word: document.activeElement.textContent.trim(), faults: out};
      });
      for (const f of result.faults) faults.push(`card of "${result.word}": ${f}`);
      await page.keyboard.press('Escape');
      await page.waitForSelector('#cll-word-card', {state: 'detached', timeout: 3000}).catch(() => {});
    }
    report.add(where, faults);
    await context.close();
  }
  // A run without any card would test nothing.
  report.add(`${engine} overlay`, links ? [] : ['no word card opened from a cell of an example']);
  report.note(`${engine}: ${links} word cards opened from cells of examples`);
}

// A layout table (in div.rfo) whose column holds examples. A reader can lay
// out each page part of the table on its own (Play Books does), so in the
// ePub the test keeps the whole table and then each row with an example
// alone. There the rows and cells stand below each other, and each example
// takes the whole width of the table. Online, the outer table keeps its
// columns, and a browser lays out the whole table.
async function captions(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,411,600').map(Number);
  const sizes = list(options.sizes, '100,125').map(Number);
  for (const file of files) for (const size of sizes) {
    const epub = isEpubPage(file);
    const {context, page} = await openPage(browser, file, {width: widths[0], extraCss: sizeCss(size) + (options.css || '')});
    const cases = await page.evaluate(epub => {
      const out = [];
      document.querySelectorAll('div.rfo > table').forEach((table, t) => {
        out.push([t, -1]);
        if (epub) [...table.rows].forEach((row, r) => { if (row.querySelector('div.rfw')) out.push([t, r]); });
      });
      return out;
    }, epub);
    if (!cases.length) report.add(`${engine} ${file.split('/').pop()}`, ['no layout table with an example']);
    for (const width of widths) {
      await page.setViewportSize({width, height: 800});
      for (const [t, r] of cases) {
        const faults = await page.evaluate(([t, r, epub]) => {
          const table = document.querySelectorAll('div.rfo > table')[t];
          const rows = [...table.rows];
          // A page part: the row alone in its table.
          const removed = r < 0 ? [] : rows.filter((row, i) => i !== r).map(row => [row, row.parentNode, row.nextSibling]);
          removed.forEach(([row]) => row.remove());
          void document.body.offsetHeight;
          const faults = [];
          const page = document.documentElement;
          if (page.scrollWidth > page.clientWidth + 1) faults.push(`the page scrolls sideways: ${page.scrollWidth}px in ${page.clientWidth}px`);
          const box = table.getBoundingClientRect();
          for (const row of (r < 0 ? rows : [rows[r]]).filter(row => row.querySelector('div.rfw'))) {
            const cells = [...row.cells];
            const label = cells[0].textContent.replace(/\s+/g, ' ').trim().slice(0, 20);
            for (const cell of cells) {
              const cb = cell.getBoundingClientRect();
              for (const text of cell.querySelectorAll('.ix .c, .ix .z')) {
                if (text.getBoundingClientRect().right > cb.right + 1) { faults.push(`${label}: a cell text runs past its cell`); break; }
              }
              if (epub) {
                // Stacked: each cell takes the width of the table, below the
                // cell before it.
                if (getComputedStyle(cell).display !== 'block') faults.push(`${label}: a cell is not a block`);
                if (Math.abs(cb.left - box.left) > 1 || Math.abs(cb.width - box.width) > 1) {
                  faults.push(`${label}: a cell takes ${cb.width.toFixed(0)}px of the ${box.width.toFixed(0)}px of the table`);
                }
                const before = cell.previousElementSibling;
                if (before && before.getBoundingClientRect().bottom > cb.top + 1) faults.push(`${label}: a cell stands beside the cell before it`);
              }
            }
          }
          removed.reverse().forEach(([row, parent, next]) => parent.insertBefore(row, next));
          return faults;
        }, [t, r, epub]);
        report.add(`${engine} ${file.split('/').pop()} ${size}% ${width}px table ${t} ${r < 0 ? 'whole' : `row ${r} alone`}`, faults);
      }
    }
    await context.close();
  }
}

async function main() {
  const {options, positional} = parseArgs(process.argv.slice(2));
  const [mode, engine, ...paths] = positional;
  const modes = {layout, moves, noclamp, pagebreak, switch: switchTests, font, narrow, find, overlay, captions};
  assert(modes[mode] && ['chromium', 'webkit', 'firefox'].includes(engine) && paths.length,
    'Usage: node tests/browser-interlinear-reflow.cjs MODE ENGINE PAGE [PAGE...] [--option=value]');
  const files = paths.map(path => resolve(path));
  // Chromium on Linux hints the fonts and rounds every glyph advance and 1ch
  // to whole pixels (Libertine "0": 7px for 7.44px at 16px). Phones and the
  // other engines do not, so the test turns the hinting off.
  await startServer();
  const browser = await playwright[engine].launch(engine === 'chromium' ? {args: ['--font-render-hinting=none']} : {});
  const report = new Report(`${mode} ${engine}`);
  try {
    await modes[mode](browser, engine, files, options, report);
  } finally {
    await browser.close();
    server.close();
  }
  process.exitCode = report.finish();
}

main().catch(error => { console.error(error); process.exitCode = 2; });
