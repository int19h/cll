// Browser tests of the interlinear examples that wrap (issue #443).
//
//   node tests/browser-interlinear-reflow.cjs MODE ENGINE PAGE [PAGE...] [--option=value...]
//
// MODE is one of:
//   layout    The layout test: every table is in the state that its rule
//             gives, and its cells, texts, borders and copy order are right.
//             Options: --widths=320,390,600,1000 --sizes=100,150,200
//             --fonts=book,wide --pointer=all|sample --a11y (Chromium).
//   fallback  Emulations of readers without the layout. Every box must equal
//             the page without layout rules. PAGE is an ePub page.
//   pagebreak The page break test: the page in columns of a fixed height,
//             with a full new layout before each read. In WebKit, a cut
//             cell in a table taller than the page is a known limit: the
//             test prints its count (KNOWN) and does not fail on it. In
//             Firefox, a cell of a table inside a layout table taller than
//             the page is a known limit too: Firefox does not split such a
//             layout table.
//   switch    The four tests of the size switch. PAGE is an ePub page.
//   font      Every cell text 8 percent wider than measured.
//   narrow    Text columns from 0 to 9.6em.
//   overlay   With the page scripts: each word card that opens from a
//             reflowed cell paints above every cell. PAGE is an online page.
// ENGINE is chromium, webkit or firefox. The shared Playwright is
// PLAYWRIGHT_CORE (default playwright-core).
//
// The test exits with status 1 and lists the faults if a check fails.

const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {resolve, dirname, join} = require('node:path');
const {pathToFileURL} = require('node:url');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

// The layout blocks of a stylesheet: the top-level blocks with .rf or .rfw
// selectors. The rest of the stylesheet stays as it is.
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
const isLayout = block => /\.rfw?\b/.test(block) && /^\s*(\/\*[\s\S]*?\*\/\s*)*@/.test(block);
const kindOf = block => {
  const head = block.replace(/\/\*[\s\S]*?\*\//g, '').trim().split('{')[0].trim();
  if (head.startsWith('@supports')) return 'supports';
  if (head.includes('amzn-kf8')) return 'kindle';
  if (head.includes('orientation')) return 'later';
  return 'first';
};
// Drop every declaration whose text matches the pattern.
const dropDeclarations = (block, pattern) =>
  block.replace(/(?<=[{;]\s*)[a-z-]+\s*:[^;{}]*;?/g, decl => pattern.test(decl) ? '' : decl);

// The stylesheet variants. Each takes the whole stylesheet text.
const VARIANTS = {
  full: css => css,
  none: css => splitBlocks(css).filter(b => !isLayout(b)).join(''),
  // A reader with the layout rules as Play Books reads them: no @supports.
  playbooks: css => splitBlocks(css).filter(b => !(isLayout(b) && kindOf(b) === 'supports')).join(''),
  // No flexbox and no calc(): KOReader. Such a reader also does not know
  // overflow: clip, the form of overflow with two values, or text-wrap-mode,
  // which came to every engine years after flexbox. (With
  // clip, the wrapper is no formatting context, and the margin of a table
  // outside an example would collapse through it.)
  nofc: css => splitBlocks(css).map(b => {
    if (!isLayout(b)) return b;
    if (kindOf(b) === 'supports' || kindOf(b) === 'kindle') return '';
    return dropDeclarations(b, /flex|calc\(|clamp\(|contents|align-|overflow:\s*\S+\s+[^;\s]|text-wrap-mode/);
  }).join(''),
  // Kindle: calc(), no flexbox, no clamp(), no @supports, and the Kindle block.
  kindle: css => splitBlocks(css).map(b => {
    if (!isLayout(b)) return b;
    if (kindOf(b) === 'supports') return '';
    if (kindOf(b) === 'kindle') return b.replace('amzn-kf8', 'screen');
    return dropDeclarations(b, /flex|clamp\(|contents|align-/);
  }).join(''),
  // Kindle with clamp().
  kindle2: css => splitBlocks(css).map(b => {
    if (!isLayout(b)) return b;
    if (kindOf(b) === 'supports') return '';
    if (kindOf(b) === 'kindle') return b.replace('amzn-kf8', 'screen');
    return dropDeclarations(b, /flex|contents|align-/);
  }).join(''),
  // Kindle with clamp() that also applies the @supports block.
  kindle3: css => splitBlocks(css).map(b => {
    if (!isLayout(b)) return b;
    if (kindOf(b) === 'kindle') return b.replace('amzn-kf8', 'screen');
    if (kindOf(b) === 'supports') return dropDeclarations(b, /flex|contents|align-/).replace(/@supports\s*\([^)]*\)/, '@supports (color: red)');
    return dropDeclarations(b, /flex|contents|align-/);
  }).join(''),
  // A browser without clamp(): the rows are always in one place.
  noclamp: css => splitBlocks(css).map(b => {
    if (!isLayout(b)) return b;
    if (kindOf(b) === 'supports') return '';
    return dropDeclarations(b, /clamp\(/);
  }).join(''),
};

// The code that runs in the page.
const LIB = String.raw`
window.__rf = (() => {
  const px = value => parseFloat(value) || 0;
  const tol = 0.5;
  const rowsOf = table => [...table.querySelectorAll(':scope > tr, :scope > tbody > tr')];
  const wordRows = table => rowsOf(table).filter(row => row.classList.contains('w'));
  const cellsOf = row => [...row.children].filter(cell => cell.tagName === 'TD' || cell.tagName === 'TH');
  const box = el => { const r = el.getBoundingClientRect(); return {l: r.left, t: r.top, r: r.right, b: r.bottom, w: r.width, h: r.height}; };
  const textBox = el => {
    const range = document.createRange();
    range.selectNodeContents(el);
    const rects = [...range.getClientRects()].filter(r => r.width > 0 && r.height > 0);
    if (!rects.length || !el.textContent.trim()) return null;
    return {l: Math.min(...rects.map(r => r.left)), t: Math.min(...rects.map(r => r.top)),
            r: Math.max(...rects.map(r => r.right)), b: Math.max(...rects.map(r => r.bottom))};
  };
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
  const contentWidth = table => {
    const cs = getComputedStyle(table);
    return table.getBoundingClientRect().width - px(cs.paddingLeft) - px(cs.paddingRight) - px(cs.borderLeftWidth) - px(cs.borderRightWidth);
  };
  const BLOCKS = [
    {family: 'g', factor: 30, media: 'screen'},
    {family: 'h', factor: 90, media: 'screen and (orientation: portrait)'},
    {family: 'k', factor: 150, media: 'screen and (orientation: portrait) and (max-device-width: 500px)'},
  ];
  // The state that the rules give, or null near a threshold.
  function expected(table, halves) {
    if (table.classList.contains('s')) return null;
    const row = wordRows(table)[1];
    const em = px(getComputedStyle(row).fontSize), ch = chOf(row), width = contentWidth(table);
    if (halves === 'width') {
      const m = [...table.classList].find(c => /^m\d+$/.test(c));
      const limit = Number(m.slice(1)) * ch + 0.8 * em + 6;
      if (Math.abs(width - limit) < 1) return null;
      return width > limit ? 'one' : 'below';
    }
    const block = BLOCKS.filter(b => matchMedia(b.media).matches).pop();
    const name = [...table.classList].find(c => new RegExp('^' + block.family + '\\d+-\\d+$').test(c));
    const [, w, h] = name.match(/^[a-z](\d+)-(\d+)$/);
    const a = Number(w) * ch - width, b = Number(h) / 100 * em - block.factor / 100 * width;
    if (Math.abs(a) < 1 || Math.abs(b) < 1) return null;
    return a < 0 && b < 0 ? 'one' : 'below';
  }
  // The state of a table from the computed values of its rules.
  function state(table) {
    if (table.classList.contains('s')) return 'single';
    const rows = wordRows(table);
    const width = contentWidth(table);
    const em = px(getComputedStyle(rows[0]).fontSize);
    const states = new Set();
    rows.forEach((row, index) => {
      const margin = px(getComputedStyle(row).marginLeft);
      if (index > 0) {
        if (Math.abs(margin + width - 1) < tol) states.add('one');
        else if (Math.abs(margin) < 0.01) states.add('below');
        else states.add('mixed:margin=' + margin.toFixed(3) + '/w=' + width.toFixed(3));
      }
      for (const cell of cellsOf(row)) {
        const cs = getComputedStyle(cell);
        const right = px(cs.paddingRight) / em;
        if (Math.abs(right - 0.4) < 0.01) states.add('one');
        else if (Math.abs(right - 1.2) < 0.01) states.add('below');
        else states.add('mixed:pad=' + right.toFixed(3));
        // With the rows in one place, every cell of a table with two or
        // more word rows has room above or below its text.
        states.add(px(cs.paddingTop) + px(cs.paddingBottom) > 0.01 ? 'one' : 'below');
      }
    });
    return states.size === 1 ? [...states][0] : 'mixed:' + [...states].join(',');
  }
  // The checks of the layout test for one table. Returns a list of faults.
  function check(table, options) {
    const faults = [];
    const fault = text => faults.push(text);
    const rows = wordRows(table);
    const cells = rows.map(cellsOf);
    const st = state(table);
    if (st.startsWith('mixed')) fault('not in a clean state: ' + st);
    const want = options.halves ? expected(table, options.halves) : null;
    if (want && st !== want) fault('state ' + st + ', the rule gives ' + want);
    const tbox = box(table), width = contentWidth(table);
    const wrapper = table.parentElement;
    const wbox = box(wrapper);
    const em = px(getComputedStyle(rows[0]).fontSize);
    const all = cells.flat();
    for (const cell of all) {
      const b = box(cell);
      if (b.w > width + 1 + tol) fault('a cell is wider than the table');
      if (b.l < wbox.l - tol || b.r > wbox.r + tol) fault('a cell is outside its wrapper');
    }
    if (st === 'one') {
      const columns = Math.max(...cells.map(r => r.length));
      for (let i = 0; i < columns; i++) {
        const col = cells.filter(r => i < r.length).map(r => r[i]);
        const b0 = box(col[0]);
        for (const cell of col.slice(1)) {
          const b = box(cell);
          if (Math.abs(b.l - b0.l) > tol || Math.abs(b.r - b0.r) > tol || Math.abs(b.t - b0.t) > tol || Math.abs(b.b - b0.b) > tol)
            fault('column ' + (i + 1) + ': the cells do not have the same box');
        }
        const texts = col.map(cell => textBox(cell.querySelector(':scope > .c'))).filter(Boolean);
        for (let j = 1; j < texts.length; j++)
          if (texts[j].t < texts[j - 1].b - tol) fault('column ' + (i + 1) + ': texts overlap');
      }
      if (options.bookFonts) {
        for (const cell of all) {
          const t = textBox(cell.querySelector(':scope > .c'));
          if (!t) continue;
          const cs = getComputedStyle(cell);
          const contentRight = box(cell).r - px(cs.borderRightWidth) - px(cs.paddingRight);
          if (t.r - contentRight > 0.1 * em) fault('a text is ' + ((t.r - contentRight) / em).toFixed(2) + 'em wider than its cell: ' + cell.textContent.trim());
        }
      }
    }
    if (st === 'below') {
      // Every row wraps at the same points.
      const lefts = cells.map(r => r.map(cell => box(cell).l));
      for (let r = 1; r < lefts.length; r++)
        for (let i = 0; i < Math.min(lefts[r].length, lefts[0].length); i++)
          if (Math.abs(lefts[r][i] - lefts[0][i]) > tol) { fault('row ' + (r + 1) + ' wraps at other points'); break; }
      for (const cell of all) {
        const t = textBox(cell.querySelector(':scope > .c'));
        if (!t) continue;
        const b = box(cell);
        if (t.r > b.r + tol || t.l < b.l - tol) fault('a text runs out of its cell: ' + cell.textContent.trim());
      }
    }
    // Wrapped lines: the texts of one row have the same top, the columns do
    // not overlap, and both ends have a border like the inner borders.
    for (const row of cells) {
      const lines = [];
      for (const cell of row) {
        const b = box(cell);
        const line = lines.find(l => Math.abs(l.t - b.t) < tol);
        if (line) line.cells.push(cell); else lines.push({t: b.t, cells: [cell]});
      }
      for (const line of lines) {
        const tops = line.cells.map(cell => box(cell.querySelector(':scope > .c')).t);
        if (Math.max(...tops) - Math.min(...tops) > tol) fault('the texts of a wrapped line do not have one top');
        const boxes = line.cells.map(box).sort((a, b) => a.l - b.l);
        for (let i = 1; i < boxes.length; i++) if (boxes[i - 1].r - boxes[i].l > 1 + tol) fault('the cells of a wrapped line overlap');
        if (st === 'below' && rows.length > 1) {
          const heights = line.cells.map(cell => { const t = box(cell.querySelector(':scope > .c')); return t.h; });
          const tallest = Math.max(...heights);
          for (const cell of line.cells) {
            const cs = getComputedStyle(cell);
            const inner = box(cell).h - px(cs.paddingTop) - px(cs.paddingBottom) - px(cs.borderTopWidth) - px(cs.borderBottomWidth);
            if (Math.abs(inner - tallest) > 1) { fault('a wrapped line is not as tall as its tallest text'); break; }
          }
        }
        const inner = getComputedStyle(line.cells[0]);
        const ends = [[line.cells[0], 'Left'], [line.cells[line.cells.length - 1], 'Right']];
        for (const [cell, side] of ends) {
          const cs = getComputedStyle(cell);
          if (cs['border' + side + 'Width'] !== '1px' || cs['border' + side + 'Style'] !== 'dotted' ||
              cs['border' + side + 'Color'] !== inner.borderRightColor)
            fault('a wrapped line has no ' + side.toLowerCase() + ' border like the inner borders');
        }
      }
    }
    // The content after the table starts below the last cell.
    const bottom = Math.max(...all.map(cell => box(cell).b));
    for (const row of rowsOf(table).filter(row => row.classList.contains('x')))
      for (const cell of cellsOf(row)) if (box(cell).t < bottom - tol) fault('an equation row lies over the cells');
    let next = wrapper.nextElementSibling;
    while (next && (getComputedStyle(next).display === 'none' || box(next).h === 0)) next = next.nextElementSibling;
    // The border edge of the last cell or equation row; the margin below a
    // cell may overlap the next content.
    const last = Math.max(bottom, ...rowsOf(table).filter(row => row.classList.contains('x')).flatMap(row => cellsOf(row).map(cell => box(cell).b)));
    if (next && box(next).t < last - tol) fault('the content after the table starts above its last cell');
    if (options.copy) {
      const selection = getSelection();
      selection.removeAllRanges();
      const range = document.createRange();
      range.selectNode(table);
      selection.addRange(range);
      // A forced break in a cell copies as a line break, so the comparison
      // drops all white space. Chromium copies a MathML x as the italic
      // letter U+1D465, which NFKC turns back into x.
      const copied = selection.toString().normalize('NFKC').replace(/\s+/g, '');
      selection.removeAllRanges();
      let at = 0;
      outer: for (const row of cells)
        for (const cell of row) {
          const word = cell.textContent.normalize('NFKC').replace(/\s+/g, '');
          if (!word) continue;
          const found = copied.indexOf(word, at);
          if (found < 0) { fault('the copy does not give the rows in order at "' + word + '"'); break outer; }
          at = found + word.length;
        }
    }
    return {state: st, faults};
  }
  function pointer(table) {
    const faults = [];
    table.scrollIntoView({block: 'center', inline: 'nearest'});
    for (const span of table.querySelectorAll('tr.w > td > .c')) {
      const t = textBox(span);
      if (!t) continue;
      const x = (t.l + t.r) / 2, y = Math.min((t.t + t.b) / 2, t.t + 8);
      if (x < 0 || y < 0 || x >= innerWidth || y >= innerHeight) continue;
      const hit = document.elementFromPoint(x, y);
      if (!hit || !(hit === span || span.contains(hit))) {
        faults.push('a pointer at "' + span.textContent.trim() + '" hits ' + (hit ? hit.tagName + '.' + hit.className : 'nothing'));
      }
    }
    return faults;
  }
  const tables = () => [...document.querySelectorAll('table.rf')];
  return {tables, check, pointer, state, expected, box, textBox, wordRows, cellsOf, contentWidth, chOf, rowsOf};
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

async function openPage(browser, file, {width = 1000, height = 800, variant = 'full', screen, extraCss = ''} = {}) {
  const context = await browser.newContext({
    viewport: {width, height}, javaScriptEnabled: false, ...(screen ? {screen} : {}),
  });
  const css = readFileSync(join(dirname(file), 'final.css'), 'utf8');
  const variantCss = VARIANTS[variant](css);
  // The page's own scripts do not run, so remote fonts and media need no network.
  const page = await context.newPage();
  await page.goto(pathToFileURL(file).href);
  // Routes do not apply to file URLs, so the variant replaces the stylesheet
  // link in place. final.css is in the folder of the page, so its relative
  // URLs keep their meaning.
  const replaced = await page.evaluate(variantCss => {
    const links = [...document.querySelectorAll('link[rel~="stylesheet"]')].filter(link => /(^|\/)final\.css$/.test(link.getAttribute('href')));
    for (const link of links) {
      const style = document.createElement('style');
      style.textContent = variantCss;
      link.replaceWith(style);
    }
    return links.length;
  }, variantCss);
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
      const place = fault.split(': ')[0].replace(/ step \d+$/, '').replace(/ \d+px$/, '');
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

// Test 2 (and test 3 with --a11y).
// An ePub page declares the ePub namespace. The test reads that from the
// page, not from its path, so that a copy of the ePub folder counts too.
const isEpubPage = file => readFileSync(file, 'utf8').slice(0, 2000).includes('xmlns:epub=');

async function layout(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  const sizes = list(options.sizes, '100,150,200').map(Number);
  const fonts = list(options.fonts, 'book,wide');
  const halves = options.halves || 'width';
  for (const file of files) {
    for (const font of fonts) {
      for (const size of sizes) {
        // --css adds rules, for example to break the layout on purpose.
        const extra = sizeCss(size) + (font === 'wide' ? WIDE_FONT : '') + (options.css || '');
        const {context, page} = await openPage(browser, file, {width: widths[0], extraCss: extra, variant: options.variant || 'full'});
        for (const width of widths) {
          await page.setViewportSize({width, height: 800});
          await fontsLoaded(page);
          const result = await page.evaluate(({bookFonts, halves, copy, scrollBoxes, epub, widePage}) => {
            const out = {faults: [], states: {}, tables: 0};
            for (const table of __rf.tables()) {
              out.tables++;
              // Chromium and Firefox do not split a scroll box across pages,
              // so in the ePub no box around the table may scroll or hide.
              if (scrollBoxes) for (let el = table.parentElement; el; el = el.parentElement) {
                const style = getComputedStyle(el);
                for (const value of [style.overflowX, style.overflowY])
                  if (/^(auto|scroll|hidden)$/.test(value)) {
                    out.faults.push(((table.closest('[id]') || {}).id || '?') + ': an ancestor is a scroll box: ' + el.tagName.toLowerCase() + '.' + [...el.classList].join('.') + ' ' + value);
                    break;
                  }
              }
              const {state, faults} = __rf.check(table, {bookFonts, halves, copy});
              out.states[state] = (out.states[state] || 0) + 1;
              const label = (table.closest('[id]') || {}).id || '?';
              for (const f of faults) out.faults.push(label + ': ' + f);
            }
            // The boxes around a wrapper (F3 of the code review). In the
            // ePub, no character lies outside a box with rfe or rfo, unless
            // a scroll box inside it brings it into view. Online, no box with
            // rfo scrolls sideways. On a wide page, each table inside a box
            // with rfo has its rows in one place. The limits: a box with rfe
            // of 9.6em or more (the general limit), and a box with rfo of
            // 10.2em or more (the limit of the layout table). With a wider
            // font, the title of an example (two no-break spaces, no break
            // point) can be wider than its box. That is a known limit, so
            // with that font the check skips the characters of div.example-
            // title, and it checks only the boxes with rfe: the least width
            // of the plain content in a layout table grows with the font.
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
              if (b.width < (outer ? 10.2 : 9.6) * em - 0.5) continue;
              const label = ((box.closest('[id]') || {}).id || '?') + ' ' + box.className;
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
                for (const table of box.querySelectorAll('table.rf'))
                  if (__rf.state(table) !== 'one') out.faults.push(`${label}: on a wide page a table inside has the state ${__rf.state(table)}`);
            }
            // The space around each box with rfe or rfo (finding A of the
            // round 3 ruling). Without a scroll box, the box needs its own
            // formatting context, or the margins of its content collapse with
            // the margins outside it. The space from the text before the box
            // to its first text, and from its last text to the text after it,
            // must be the space of the same page with scroll boxes, within
            // 1 px. A box that would scroll there is not compared.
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
                  if (inside !== undefined && inside !== null && !inside.contains(node)) return null;
                  const b = textBox(node);
                  if (b) return b;
                }
                return null;
              };
              const spaces = () => [...document.querySelectorAll('div.rfe, div.rfo')].map(box => {
                let last = box;
                while (last.lastChild) last = last.lastChild;
                const first = step(box, true, box);
                const final = textBox(last) || step(last, false, box);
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
                const label = ((g.box.closest('[id]') || {}).id || '?') + ' ' + g.box.className;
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
              const marked = [...document.querySelectorAll('.rf, .rfw, .rfe')].map(el => [el, el.className]);
              for (const [el] of marked) el.classList.remove('rf', 'rfw', 'rfe');
              const plain = scroll.scrollWidth;
              for (const [el, name] of marked) el.className = name;
              if (wide > Math.max(plain, scroll.clientWidth) + 0.5) out.faults.push('the layout makes the page scroll sideways: ' + wide + ' > ' + plain);
            }
            return out;
          }, {bookFonts: font === 'book', halves, copy: options.copy !== 'no',
              scrollBoxes: isEpubPage(file) && (options.variant || 'full') === 'full',
              epub: isEpubPage(file), widePage: width >= 1000 && size === 100});
          const where = `${engine} ${file.split('/').slice(-2).join('/')} ${font} ${size}% ${width}px`;
          report.add(where, result.faults);
          report.note(`${where}: ${result.tables} tables, states ${JSON.stringify(result.states)}`);
          const doPointer = options.pointer === 'all' || (options.pointer !== 'none' && width === widths[0] && size === sizes[0] && font === fonts[0]);
          if (doPointer) {
            const faults = await page.evaluate(() => {
              const out = [];
              for (const table of __rf.tables()) for (const f of __rf.pointer(table)) out.push(((table.closest('[id]') || {}).id || '?') + ': ' + f);
              return out;
            });
            report.add(where + ' pointer', faults);
          }
        }
        if (options.a11y && engine === 'chromium' && size === sizes[0] && font === fonts[0]) {
          // Test 3 is about a joined example, so it runs on the online HTML.
          const locator = page.locator('table.rf', {hasText: '[within]'}).first();
          if (!isEpubPage(file) && await locator.count() > 0) {
          const snapshot = await locator.ariaSnapshot();
          const lojban = snapshot.lastIndexOf('gerku'), gloss = snapshot.indexOf('The');
          const words = ["lo", "nanmu", "ca'u", "ne'i", "batci", "gerku", "The", "man", "[front]", "[within]", "bites", "dog."];
          let at = -1, ok = true;
          for (const word of words) { const found = snapshot.indexOf(word, at + 1); if (found < 0) { ok = false; break; } at = found; }
          report.add(`${engine} accessibility tree of Example 10.14`, ok && lojban < gloss ? [] : ['the tree does not list the whole Lojban row first:\n' + snapshot]);
          }
        }
        await context.close();
      }
    }
  }
}

// Test 11.
async function fallback(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  const sizes = list(options.sizes, '100,150,200').map(Number);
  const variants = list(options.variants, 'nofc,kindle,kindle2,kindle3,full');
  const snapshot = async (page, props) => page.evaluate(props => {
    const out = [];
    // A border of width zero shows nothing, whatever its style and color.
    const border = el => { const cs = getComputedStyle(el); return ['Left', 'Right', 'Top', 'Bottom'].map(s => cs['border' + s + 'Width'] === '0px' ? '0px' : cs['border' + s + 'Width'] + ' ' + cs['border' + s + 'Style'] + ' ' + cs['border' + s + 'Color']).join('|'); };
    const r = el => { const b = el.getBoundingClientRect(); return [b.left, b.top, b.width, b.height].map(v => Math.round(v * 100) / 100).join(','); };
    for (const table of document.querySelectorAll('table.rf')) {
      out.push('wrapper ' + r(table.parentElement));
      // The wrapper and its boxes too: in a Kindle-like engine that applies
      // the @supports block, the Kindle block must set break-inside back.
      if (props) for (const el of [table.parentElement, table.closest('div.rfe'), table.closest('div.rfo')].filter(Boolean)) {
        const cs = getComputedStyle(el);
        out.push('box values ' + props.map(p => p + '=' + cs.getPropertyValue(p)).join(';'));
      }
      out.push('table ' + r(table) + ' ' + border(table));
      for (const cell of table.querySelectorAll('td')) {
        out.push('cell ' + r(cell) + ' ' + border(cell));
        const c = cell.querySelector(':scope > .c');
        if (c) { const t = __rf.textBox(c); out.push('text ' + (t ? [t.l, t.t, t.r, t.b].map(v => Math.round(v * 100) / 100).join(',') : '-')); }
        if (props) {
          for (const el of [cell, c, cell.parentElement].filter(Boolean)) {
            const cs = getComputedStyle(el);
            out.push('values ' + props.map(p => p + '=' + cs.getPropertyValue(p)).join(';'));
          }
        }
      }
      if (props) { const cs = getComputedStyle(table); out.push('table values ' + props.map(p => p + '=' + cs.getPropertyValue(p)).join(';')); }
    }
    for (const el of document.querySelectorAll('body > *, section > *, div.section > *, div.chapter > *, p, h1, h2, h3')) out.push('block ' + r(el));
    return out;
  }, props);
  for (const file of files) {
    const css = readFileSync(join(dirname(file), 'final.css'), 'utf8');
    const props = [...new Set([...splitBlocks(css).filter(isLayout).join('\n').matchAll(/([a-z-]+)\s*:/g)].map(m => m[1]))]
      .filter(p => !['screen', 'orientation', 'max-device-width', 'display'].includes(p));
    for (const size of sizes) {
      for (const width of widths) {
        const base = await openPage(browser, file, {width, variant: 'none', extraCss: sizeCss(size)});
        const plain = await snapshot(base.page, null);
        const plainValues = await snapshot(base.page, props);
        await base.context.close();
        for (const variant of variants) {
          const run = await openPage(browser, file, {width, variant, extraCss: sizeCss(size)});
          const withValues = variant === 'kindle2' || variant === 'kindle3';
          const got = await snapshot(run.page, withValues ? props : null);
          await run.context.close();
          const where = `${engine} ${file.split('/').pop()} ${variant} ${size}% ${width}px`;
          if (variant === 'full') {
            const differs = got.length !== plain.length || got.some((line, i) => line !== plain[i]);
            report.add(where + ' (control)', differs ? [] : ['the full rules give the same boxes as no rules']);
            continue;
          }
          const faults = diff(got, withValues ? plainValues : plain);
          report.add(where, faults);
        }
      }
    }
  }
  function diff(a, b) {
    const out = [];
    if (a.length !== b.length) out.push(`${a.length} items, the plain page has ${b.length}`);
    for (let i = 0; i < Math.min(a.length, b.length) && out.length < 5; i++) {
      if (a[i] === b[i]) continue;
      if (a[i].includes('values ') && b[i].includes('values ')) {
        const parse = line => Object.fromEntries(line.replace(/^.*values /, '').split(';').map(pair => pair.split('=')));
        const x = parse(a[i]), y = parse(b[i]);
        out.push(`item ${i}: ` + Object.keys(x).filter(k => x[k] !== y[k]).map(k => `${k}=${x[k]} (plain ${y[k]})`).join(', '));
      } else out.push(`item ${i}: ${a[i]} | plain: ${b[i]}`);
    }
    const count = a.filter((line, i) => line !== b[i]).length;
    if (count > 5) out.push(`${count} items differ`);
    return out;
  }
}

// Test 11, last part: without clamp() the rows are always in one place.
async function noclamp(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  const sizes = list(options.sizes, '100,150,200,300').map(Number);
  for (const file of files) for (const size of sizes) {
    const {context, page} = await openPage(browser, file, {width: widths[0], variant: 'noclamp', extraCss: sizeCss(size)});
    for (const width of widths) {
      await page.setViewportSize({width, height: 800});
      await fontsLoaded(page);
      const states = await page.evaluate(() => __rf.tables().map(t => __rf.state(t)));
      const bad = states.filter(s => s !== 'one' && s !== 'single');
      report.add(`${engine} ${file.split('/').pop()} noclamp ${size}% ${width}px`, bad.length ? [`${bad.length} tables not in one place: ${[...new Set(bad)].join(' ')}`] : []);
    }
    await context.close();
  }
}

// Test 13.
async function pagebreak(browser, engine, files, options, report) {
  const sizes = list(options.sizes, '100,150,200,300').map(Number);
  const steps = Number(options.steps || 31);
  const pageWidth = 390, pageHeight = 700, gap = 40;
  for (const file of files) for (const size of sizes) {
    // Only the page columns and the text size. The test turns no rule of the
    // shipped stylesheet off.
    const columns = `html { font-size: ${size}% !important; } body { margin: 0 !important; padding: 0 !important; width: ${pageWidth}px !important; max-width: none !important; height: ${pageHeight}px !important; columns: ${pageWidth}px auto; column-gap: ${gap}px; column-fill: auto; overflow: visible !important; } div.rf-spacer { break-inside: avoid; }`
      + (options.css || '');
    const {context, page} = await openPage(browser, file, {width: 1200, height: pageHeight + 100, extraCss: columns, variant: options.variant || 'full'});
    let known = 0;
    for (let step = 0; step < steps; step++) {
      const result = await page.evaluate(({step, steps, pageWidth, pageHeight, gap, webkit, firefox}) => {
        let spacer = document.querySelector('div.rf-spacer');
        if (!spacer) { spacer = document.createElement('div'); spacer.className = 'rf-spacer'; document.body.prepend(spacer); }
        spacer.style.height = (step * pageHeight / steps) + 'px';
        // A full new layout before the read. WebKit moves the boxes below a
        // spacer that changes and does not lay the flex items out again, so
        // without it the test reads boxes that no reader shows.
        document.body.style.display = 'none';
        void document.body.offsetHeight;
        document.body.style.display = '';
        void document.body.offsetHeight;
        const origin = document.body.getBoundingClientRect();
        const pitch = pageWidth + gap;
        const faults = [];
        let cells = 0, known = 0;
        const colOf = rect => Math.floor((rect.left - origin.left + 0.5) / pitch);
        for (const table of __rf.tables()) {
          const rows = __rf.wordRows(table);
          const one = __rf.state(table) === 'one';
          // WebKit does not break a flex container between its lines, so it
          // cuts a table that is taller than the page at the page edge. That
          // is a known limit (the parts of the table add up to more than one
          // page). Chromium and Firefox have no such limit.
          const tall = webkit && [...table.getClientRects()].reduce((sum, r) => sum + r.height, 0) > pageHeight + 0.5;
          // Firefox does not split a layout table across pages at all, also
          // with plain tables. A table with the layout inside a layout table
          // that is taller than a page then runs past the page. That is a
          // known limit too.
          const outer = table.closest('div.rfo > table');
          const unsplit = firefox && outer && [...outer.getClientRects()].reduce((sum, r) => sum + r.height, 0) > pageHeight + 0.5;
          // Below a page of 10.2em, a layout table can be wider than the
          // page, and the box around it shows what it does not hold. That is
          // the designed limit of the box, so a cell outside the page counts
          // as known there. A cell that a page edge cuts is still a fault.
          const narrow = outer && pageWidth < 10.2 * parseFloat(getComputedStyle(outer.parentElement).fontSize);
          const columnsOf = [];
          rows.forEach(row => __rf.cellsOf(row).forEach((cell, i) => {
            cells++;
            const rects = [...cell.getClientRects()].filter(r => r.width > 0 && r.height > 0);
            if (rects.length === 0) return;
            if (rects.length > 1) {
              // Say how much of the cell and of its text each page holds.
              const text = cell.querySelector(':scope > .c');
              const parts = rs => rs.map(r => Math.round(r.height)).join('+');
              const textRects = text ? [...text.getClientRects()].filter(r => r.width > 0 && r.height > 0) : [];
              if (tall || unsplit) known++;
              else faults.push(`a page edge cuts a cell (${parts(rects)} px, text ${parts(textRects)} px): ${cell.textContent.trim()}`);
              return;
            }
            const r = rects[0];
            const column = colOf(r);
            const x = r.left - origin.left - column * pitch;
            if (x < -1 || x + r.width > pageWidth + 1 + 1 || r.top < origin.top - 1 || r.bottom > origin.top + pageHeight + 1) {
              if (unsplit || narrow) known++;
              else faults.push('a cell is outside every page: ' + cell.textContent.trim());
            }
            if (one) (columnsOf[i] = columnsOf[i] || new Set()).add(column);
          }));
          if (one && columnsOf.some(set => set && set.size > 1)) faults.push('a column of a table in one place is on two pages: ' + ((table.closest('[id]') || {}).id || '?'));
        }
        return {faults, cells, known};
      }, {step, steps, pageWidth, pageHeight, gap, webkit: engine === 'webkit', firefox: engine === 'firefox'});
      report.add(`${engine} ${file.split('/').pop()} ${size}% step ${step}`, result.faults);
      known += result.known;
    }
    report.note(`KNOWN ${known} cells at a known limit (WebKit: a table taller than the page; Firefox: an unsplit layout table; all: a layout table in a page under 10.2em): ${file.split('/').pop()} ${size}%`);
    await context.close();
  }
}

// Test 14.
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
    // (a) Sizes of the window and the text, with both halves and with the width half.
    for (const [variant, halves] of [['playbooks', 'both'], ['full', 'width']]) {
      for (const [width, height, sw, sh] of windows) for (const size of sizes) {
        const {context, page} = await openPage(browser, file, {width, height, variant, screen: {width: sw, height: sh}, extraCss: sizeCss(size)});
        const result = await page.evaluate(({halves, sw}) => {
          const faults = [];
          const device = matchMedia('(max-device-width: 500px)').matches;
          const factor = matchMedia('screen and (orientation: portrait) and (max-device-width: 500px)').matches ? 1.5
            : matchMedia('screen and (orientation: portrait)').matches ? 0.9 : 0.3;
          const states = {};
          for (const table of __rf.tables()) {
            const st = __rf.state(table);
            states[st] = (states[st] || 0) + 1;
            const label = (table.closest('[id]') || {}).id || '?';
            if (st.startsWith('mixed')) { faults.push(label + ': not clean: ' + st); continue; }
            const want = __rf.expected(table, halves);
            if (want && want !== st) faults.push(label + ': state ' + st + ', the last block gives ' + want);
            if (st === 'one' && halves === 'both') {
              const b = table.getBoundingClientRect();
              if (b.height > factor * __rf.contentWidth(table) + 1) faults.push(label + ': in one place and taller than K times its width');
              if (innerHeight >= factor * __rf.contentWidth(table) && b.height > innerHeight + 1) faults.push(label + ': in one place and taller than the window');
            }
          }
          return {faults, states, device, factor};
        }, {halves, sw});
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
        const tables = __rf.tables().filter(t => !t.classList.contains('s'));
        for (const table of tables.slice(0, 60)) {
          const wrapper = table.parentElement;
          const row = __rf.wordRows(table)[1];
          const cs = getComputedStyle(row);
          const em = parseFloat(cs.fontSize), ch = __rf.chOf(row);
          let limit;
          if (halves === 'width') {
            const m = [...table.classList].find(c => /^m\d+$/.test(c));
            limit = Number(m.slice(1)) * ch + 0.8 * em + 6;
          } else {
            const name = [...table.classList].find(c => /^g\d+-\d+$/.test(c));
            const [, w, h] = name.match(/^g(\d+)-(\d+)$/);
            limit = Math.max(Number(w) * ch, Number(h) / 100 * em / 0.3);
          }
          const label = (table.closest('[id]') || {}).id || '?';
          const offsets = [0, 0.001, -0.001, 0.01, -0.01, 0.05, -0.05, 0.1, -0.1, 0.2, -0.2];
          for (const offset of offsets) {
            wrapper.style.width = (limit + 1 + offset) + 'px';
            wrapper.style.minWidth = '0';
            const st = __rf.state(table);
            runs++;
            if (st.startsWith('mixed')) faults.push(label + ' at the threshold ' + (offset >= 0 ? '+' : '') + offset + 'px: ' + st);
          }
          for (let k = 0; k < 20; k++) {
            wrapper.style.width = (limit + 1 + 0.3 + k * 0.137) + 'px';
            const st = __rf.state(table);
            runs++;
            if (st !== 'one') faults.push(label + ' at ' + (0.3 + k * 0.137).toFixed(3) + 'px above the threshold: ' + st);
          }
          wrapper.style.width = '';
          wrapper.style.minWidth = '';
        }
        return {faults, runs};
      }, {halves});
      report.add(`${engine} ${file.split('/').pop()} ${variant} threshold (${result.runs} widths)`, result.faults);
      await context.close();
    }
    // (d) Play Books: only the window height changes.
    for (const [width, heights] of [[390, [700, 760, 844, 900, 1200]], [844, [300, 390, 500, 600, 800]]]) for (const size of sizes) {
      const {context, page} = await openPage(browser, file, {width, height: heights[0], variant: 'playbooks', screen: {width, height: heights[2]}, extraCss: sizeCss(size)});
      const shots = [];
      for (const height of heights) {
        await page.setViewportSize({width, height});
        await fontsLoaded(page);
        shots.push(await page.evaluate(() => __rf.tables().map(t => { const b = t.getBoundingClientRect(); return __rf.state(t) + ' ' + b.width.toFixed(2) + 'x' + b.height.toFixed(2); })));
      }
      const faults = [];
      for (let i = 1; i < shots.length; i++) {
        const changed = shots[i].filter((s, j) => s !== shots[0][j]).length;
        if (changed) faults.push(`${changed} tables change their state or size between heights ${heights[0]} and ${heights[i]}`);
      }
      report.add(`${engine} ${file.split('/').pop()} height only, width ${width}, ${size}%`, faults);
      await context.close();
    }
  }
}

// Test 15.
async function font(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  for (const file of files) {
    const {context, page} = await openPage(browser, file, {width: widths[0]});
    for (const width of widths) {
      await page.setViewportSize({width, height: 800});
      await fontsLoaded(page);
      const faults = await page.evaluate(() => {
        for (const span of document.querySelectorAll('table.rf tr.w > td > .c')) {
          span.style.letterSpacing = '';
          const t = __rf.textBox(span);
          const chars = span.textContent.replace(/\s/g, '').length;
          if (t && chars) span.style.letterSpacing = (0.08 * (t.r - t.l) / chars) + 'px';
        }
        const out = [];
        for (const table of __rf.tables()) {
          if (__rf.state(table) !== 'one') continue;
          const cells = __rf.wordRows(table).map(__rf.cellsOf);
          const columns = Math.max(...cells.map(r => r.length));
          for (let i = 0; i < columns; i++) {
            const col = cells.filter(r => i < r.length).map(r => __rf.box(r[i]));
            if (col.some(b => Math.abs(b.l - col[0].l) > 0.5 || Math.abs(b.t - col[0].t) > 0.5 || Math.abs(b.b - col[0].b) > 0.5))
              { out.push(((table.closest('[id]') || {}).id || '?') + ': column ' + (i + 1) + ' is out of step'); break; }
          }
        }
        return out;
      });
      report.add(`${engine} ${file.split('/').pop()} 8% wider texts ${width}px`, faults);
    }
    await context.close();
  }
}

// Test 16.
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
          for (; el && el !== stop.parentElement; el = el.parentElement) {
            if (!/auto|scroll/.test(getComputedStyle(el).overflowX) || el.scrollWidth <= el.clientWidth) continue;
            // scrollWidth is a whole number and counts the advance of a
            // glyph. The box of an italic glyph reaches past it.
            const b = el.getBoundingClientRect(), slack = Math.max(1.5, 0.1 * parseFloat(getComputedStyle(el).fontSize));
            const left = b.left - el.scrollLeft, top = b.top - el.scrollTop;
            if (r.left >= left - slack && r.right <= left + el.scrollWidth + slack &&
                r.top >= top - slack && r.bottom <= top + Math.max(el.scrollHeight, b.height) + slack) return true;
          }
          return false;
        };
        for (const table of __rf.tables()) {
          const w = table.parentElement.getBoundingClientRect();
          const walker = document.createTreeWalker(table, NodeFilter.SHOW_TEXT);
          for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            for (let i = 0; i < node.length; i++) {
              if (/\s/.test(node.data[i])) continue;
              const range = document.createRange();
              range.setStart(node, i); range.setEnd(node, i + 1);
              const r = range.getBoundingClientRect();
              if (!r.width) continue;
              total++;
              if ((r.left < w.left - 0.5 || r.right > w.right + 0.5 || r.top < w.top - 0.5 || r.bottom > w.bottom + 0.5) &&
                  !scrolls(node.parentElement, r, table.parentElement)) cut++;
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

// Test F2 of the code review: an overlay that the page script opens from a
// word inside a reflowed cell paints above every cell. The page runs its
// scripts. Each word card link inside a cell opens its card from the
// keyboard, and each later cell text inside the card must be under it.
async function overlay(browser, engine, files, options, report) {
  const widths = list(options.widths, '390,1000').map(Number);
  let links = 0;
  for (const file of files) for (const width of widths) {
    const context = await browser.newContext({viewport: {width, height: 844}});
    const page = await context.newPage();
    await page.goto(pathToFileURL(file).href, {waitUntil: 'load'});
    await page.evaluate(() => document.fonts.ready);
    const count = await page.locator('table.rf tr.w > td > .c a[href*="#"]').count();
    const where = `${engine} ${file.split('/').slice(-2).join('/')} ${width}px`;
    const faults = [];
    for (let i = 0; i < count; i++) {
      const link = page.locator('table.rf tr.w > td > .c a[href*="#"]').nth(i);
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
        for (const span of document.querySelectorAll('table.rf tr.w > td > .c')) {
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
            if (!card.contains(hit)) out.push(`the text "${span.textContent.trim()}" of a later cell is on top of the card`);
            break;
          }
        }
        return {word: document.activeElement.textContent.trim(), faults: out};
      });
      for (const f of result.faults) faults.push(`card of "${result.word}": ${f}`);
      await page.keyboard.press('Escape');
      await page.waitForSelector('#cll-word-card', {state: 'detached', timeout: 3000}).catch(() => {});
      if (await page.locator('.word-card-host').count()) faults.push(`card of "${result.word}": a lifted box keeps its mark after the card closes`);
    }
    report.add(where, faults);
    await context.close();
  }
  // A run without any card would test nothing.
  report.add(`${engine} overlay`, links ? [] : ['no word card opened from a reflowed cell']);
  report.note(`${engine}: ${links} word cards opened from reflowed cells`);
}

async function main() {
  const {options, positional} = parseArgs(process.argv.slice(2));
  const [mode, engine, ...paths] = positional;
  const modes = {layout, fallback, noclamp, pagebreak, switch: switchTests, font, narrow, overlay};
  assert(modes[mode] && ['chromium', 'webkit', 'firefox'].includes(engine) && paths.length,
    'Usage: node tests/browser-interlinear-reflow.cjs MODE ENGINE PAGE [PAGE...] [--option=value]');
  const files = paths.map(path => resolve(path));
  // Chromium on Linux hints the fonts and rounds every glyph advance and 1ch
  // to whole pixels (Libertine "0": 7px for 7.44px at 16px). Phones and the
  // other engines do not, so the test turns the hinting off.
  const browser = await playwright[engine].launch(engine === 'chromium' ? {args: ['--font-render-hinting=none']} : {});
  const report = new Report(`${mode} ${engine}`);
  try {
    await modes[mode](browser, engine, files, options, report);
  } finally {
    await browser.close();
  }
  process.exitCode = report.finish();
}

main().catch(error => { console.error(error); process.exitCode = 2; });
