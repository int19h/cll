// Browser tests of the interlinear examples that wrap (issue #443).
//
//   node tests/browser-interlinear-reflow.cjs MODE ENGINE PAGE [PAGE...] [--option=value...]
//
// The layout: each example is one or more boxes (.ix) of word rows (.r) of
// inline cells (.k). The rows are paired ("paired"): they share one place,
// with each gloss under its word. Where the text column is too narrow for
// the box, the rows stand below each other ("below").
//
// Each mode that adds --css to every page it opens also takes --reader=E1
// or --reader=E2: rules that force the cells onto the baseline, as Apple
// Books places them (see READERS below). moves adds them to both sides of
// its comparison. noclamp and overlay do not take them. A mode stops with
// an error at an option that it does not read (see MODE_OPTIONS below). A
// run that makes no check fails.
//
// MODE is one of:
//   layout    The layout test: every box is in the state that its rule
//             gives, and its cells, texts, borders and copy order are right.
//             A pointer at each text hits that text. With the full
//             stylesheet, each cell is an inline block with justify-items
//             normal, and its text has vertical-align baseline, in both
//             editions (--cells=no skips this check).
//             Options: --widths=320,390,600,1000 --sizes=100,150,200
//             --fonts=book,wide --pointer=all|sample|none --variant=NAME
//             --a11y (the accessibility tree), --spaces=yes|no (the white
//             space between the words of a copy; online by default),
//             --media=print (the layout of a print of the page),
//             --halves=width|both (the state that the check expects: from
//             the width group mN alone, the default, or from the size
//             group, which holds both halves of the switch), --copy=no
//             (skips the check of the copy), --css=RULES.
//   pagebreak The page break test: the page in columns of a fixed height
//             (--col=330 --page=712 px, text size --em=18 px times --sizes),
//             with a spacer of --shifts px before the content, and a full
//             new layout before each read. No cell is cut by a page edge or
//             split, and no text runs past its column. In paired rows, each
//             gloss stays on the same page as its word, and no text overlaps
//             the text of the row above it. A box of the picture captions
//             page stays in one page column, unless it is taller than a
//             page. In Firefox, a cell
//             inside a layout table taller than the page is a known limit:
//             Firefox does not split such a layout table. So is a cell inside
//             a layout table on a page under 10.2em. The ePub stacks the rows
//             of a layout table, so neither applies there. --variant=playbooks
//             drops each @supports block, as Play Books does. Options:
//             --sizes=100,125,150,200 --shifts=0,150,300,450, or --steps=N
//             (N spacers spread evenly over a page, in place of --shifts),
//             --css=RULES.
//   switch    The four tests of the size switch. PAGE is an ePub page.
//             Options: --sizes=100,125,150,200 --css=RULES.
//   font      Adds letter spacing based on 8 percent of the width of each
//             cell text in the browser, and checks that the cells of each
//             column of a paired box stay aligned. Options:
//             --widths=320,390,600,1000 --css=RULES.
//   narrow    Text columns from 0 to 9.6em. Options: --sizes=100,200
//             --columns=0,0.5,1,2,3,4,5,6,8,9.6 (the widths of the text
//             column in em) --css=RULES.
//   noclamp   A browser without clamp(): the rows are always paired.
//             Options: --widths=320,390,600,1000 --sizes=100,150,200.
//   moves     The cells that the rules of --css=RULES move: a cell may move
//             up to 0.1 px, and a cell of a box of one row (class s) up to
//             0.5 px.
//             With --against=VARIANT instead of --css, the cells of the full
//             stylesheet against that variant (nolh: without the lh forms).
//             A variant (here or in --variant) that changes nothing in the
//             stylesheet stops the run, because such a run cannot fail.
//             Options: --widths=320,390,600,1000 --sizes=100,150,200.
//   find      The phrase search of the browser (window.find) inside the
//             examples. Each engine must find each phrase without a space.
//             The test takes a phrase with a space as a phrase across
//             cells: WebKit must find it in both editions, and Firefox
//             online.
//             Options: --phrases=PHRASE|PHRASE --css=RULES. With --every,
//             each engine must find each phrase in both editions: for a
//             phrase inside one cell, such as a phrase across a forced
//             break of a long cell text.
//   captions  Spec test 21, the page of picture captions. In the ePub, the
//             blocks of its list (div.rfl): each label stands above its
//             caption, no cell of an example is cut, and no example stands
//             in a table cell. With the justification of Play Books
//             (text-align and text-align-last: justify on the page), each
//             line of a label or a caption has its place with the alignment
//             forced to the left. Each translation table (a table with
//             only rows tr.para) stands at most 4px from the left of its
//             block, and the count of the measured translation tables
//             equals the count in the markup of the page. Online, the
//             layout table (div.rfo): no cell text runs past its cell. The
//             layout does not make the page scroll sideways. With --any, an ePub page
//             without a caption list is no fault (a run over every page).
//             Options: --widths=320,411,800 --sizes=100,125 --css=RULES.
//   fallback  Spec test 11: an ePub page with five emulations of its
//             stylesheet. Kindle: no declaration with max() or clamp(), no
//             display or float on a table element of the structure, and the
//             Kindle block applies. Every box is a plain table with each
//             gloss under its word, and no rule sets a width on a cell.
//             This holds for a top-level box: no box of the ePub stands in
//             a table cell.
//             KOReader: no declaration with max() or clamp(), and the
//             KOReader block applies. Every box is a plain table with each
//             gloss under its word. Play Books: no @supports block and no
//             @media not block. Every box is in the state that the first
//             block and the two blocks after it give. Play Books on iOS: the
//             same, after a rule that sets the top and bottom padding of
//             every td to 3px with !important. No gloss text overlaps the
//             text of the row above. Control: the full stylesheet, which
//             must lay out the cells unlike each emulation. An emulation or
//             a mutation that changes nothing in the stylesheet stops the run.
//             Options: --emulations=kindle,koreader,playbooks,pbios
//             --widths=390,1000 --sizes=100 --mutate=NAME (a change of the
//             stylesheet that the emulation of that name must catch),
//             --css=RULES, --lines=FILE (adds a JSON line for each page,
//             size, width and emulation with the line count of each cell
//             text, to compare two builds), --lines-base=FILE (the --lines
//             output of a base run: each cell text must have the same line
//             count). In the Kindle and KOReader emulations, no word of a
//             cell text breaks inside if it fits the box.
//   htmlparse Each ePub page parsed as XHTML and as HTML (an HTML parser
//             adds a tbody around the rows of a table, as Play Books does).
//             Every cell and every row of full width has the same box,
//             relative to its box, in both parses, and so does the box, and no cell text has more lines than its forced
//             breaks plus one. Options: --widths=390,600 --sizes=100
//             --css=RULES.
//   krwidth   An ePub page with the Kindle emulation, as Kindle shows the
//             cell td.kr. Each table must show at least as much of its cell
//             text in its first view (its wrapper scrolled to the left) as
//             the same table with the base form of td.kr: one no-break space
//             and no class ptN. A wider td.kr pushes the last words of a wide
//             table out of view. A page without a padded td.kr is a fault.
//             Options: --widths=320,390,768 --sizes=100,125 --css=RULES.
//   ruby      A page of the ruby ePub (cll-ruby.epub), where an
//             example is a paragraph of words with ruby (p.exr), each gloss
//             in the ruby text over its word. Each ruby paragraph stays
//             inside the text column, and no word of it runs past the
//             column. Each ruby text stands over its word: its box ends
//             above the box of the word, and the two boxes overlap across.
//             Each part of a word has its gloss over it, and a gloss stands
//             on one line: Chromium breaks a pair at a space or hyphen
//             inside it unless the word (span.b) and the gloss (span.g)
//             cannot break. Chromium reads the stylesheet as Kindle does
//             (the Kindle emulation of the fallback mode), WebKit as Apple
//             Books does. A page without a ruby paragraph is a fault. A
//             pair does not break across lines, and Kindle drops a line
//             break in ruby text, so a pair wider than the column runs past it.
//             The build keeps an example a table if a pair has more than 26
//             characters. The default sizes are those of the bar for a full
//             screen (text up to 125%). Above them, a long word or gloss can
//             run past a narrow column. The search of a browser
//             (window.find) does not find a phrase across two words with
//             ruby, and Kindle search is a test on the device, so this mode
//             does not test search. Two neighbouring glosses on one line
//             must be at least --gap pixels apart (default 2), measured
//             without the no-break spaces at the ends of each ruby text.
//             Run it in Chromium or WebKit: in Firefox, the box of a ruby
//             word is as tall as its line, so the gloss never ends above
//             it. Options: --widths=320,390,1000 --sizes=100,125 --gap=2
//             --css=RULES.
//   overlay   With the page scripts: each word card that opens from a cell
//             paints above every cell. PAGE is an online page. Options:
//             --widths=390,1000.
// ENGINE is chromium, webkit or firefox. The shared Playwright is
// PLAYWRIGHT_CORE (default playwright-core).
//
// The test exits with status 1 and lists the faults if a check fails.

const assert = require('node:assert/strict');
const {readFileSync, appendFileSync} = require('node:fs');
const {resolve, dirname, join, extname} = require('node:path');
const http = require('node:http');
const {pathToFileURL} = require('node:url');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

// A reader parses an ePub page as XHTML. From a file URL, a browser parses
// a page named .html as HTML, which adds a tbody to each table. The test
// serves each ePub page as XHTML from a local server. With ?parse=html, it
// serves the page as HTML, as some readers parse it (Play Books).
const TYPES = {'.css': 'text/css', '.js': 'text/javascript', '.otf': 'font/otf', '.ttf': 'font/ttf', '.woff': 'font/woff',
  '.woff2': 'font/woff2', '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg', '.gif': 'image/gif'};
let server, serverPort;
async function startServer() {
  server = http.createServer((request, response) => {
    const url = new URL(request.url, 'http://localhost');
    const path = decodeURIComponent(url.pathname);
    let body;
    try { body = readFileSync(path); } catch { response.writeHead(404); response.end(); return; }
    const xhtml = isEpubPage(path) && url.searchParams.get('parse') !== 'html';
    const type = /\.x?html$/.test(path) ? (xhtml ? 'application/xhtml+xml' : 'text/html') : TYPES[extname(path)] || 'application/octet-stream';
    response.writeHead(200, {'Content-Type': type});
    response.end(body);
  });
  await new Promise(done => server.listen(0, '127.0.0.1', done));
  serverPort = server.address().port;
}
const pageUrl = (file, parse) => (isEpubPage(file)
  ? `http://127.0.0.1:${serverPort}${file.split('/').map(encodeURIComponent).join('/')}${parse === 'html' ? '?parse=html' : ''}`
  : pathToFileURL(file).href);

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
  // An engine without the lh unit: the room and the strut keep their em
  // forms. The unit follows a digit, so no word boundary stands before it.
  nolh: variant(b => dropDeclarations(b, /\dlh\b/)),
};
// The stylesheet as a variant reads it, with nothing dropped. A variant or a
// mutation that gives this text changes nothing, and its run cannot fail.
const unchanged = variant(b => b);
const assertChanges = (css, changed, name) =>
  assert.ok(changed !== css && changed !== unchanged(css), `${name} changes nothing in the stylesheet`);

// The code that runs in the page.
const LIB = String.raw`
window.__rf = (() => {
  const px = value => parseFloat(value) || 0;
  const tol = 0.5;
  const boxes = () => [...document.querySelectorAll('.ix')];
  // In the ePub, a tbody holds the rows of a box.
  const rowsOf = ix => [...(ix.querySelector(':scope > tbody') || ix).children];
  const wordRows = ix => rowsOf(ix).filter(row => row.classList.contains('r'));
  const otherRows = ix => rowsOf(ix).filter(row => row.classList.contains('x'));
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
    // Spec test 7a: in both editions, every cell is an inline block, and
    // its text stays on the baseline. Firefox and WebKit find no phrase
    // across grid items, which are blocks. A reader that sizes each line
    // box to its glyphs (Apple Books) raises a text at the top of its line
    // that has no tall letters.
    if (options.cells) {
      const other = all.find(cell => getComputedStyle(cell).display !== 'inline-block');
      if (other) fault('a cell has display ' + getComputedStyle(other).display + ', not inline-block');
      const loose = all.find(cell => getComputedStyle(cell).justifyItems !== 'normal');
      if (loose) fault('a cell has justify-items ' + getComputedStyle(loose).justifyItems + ', not normal');
      const raised = all.map(textOf).find(c => c && getComputedStyle(c).verticalAlign !== 'baseline');
      if (raised) fault('a cell text has vertical-align ' + getComputedStyle(raised).verticalAlign + ', not baseline');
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
    // not overlap, and both ends have a border like the inner borders. The
    // test finds the lines by the horizontal order of the cells, not by the
    // top that it tests: a cell continues the line of the cell before it if
    // it starts within 0.25em of their shared border and the two overlap
    // vertically. Any other cell starts a new line.
    for (const row of cells) {
      const lines = [];
      let prev = null;
      for (const cell of row) {
        const b = box(cell);
        if (prev && Math.abs(prev.r - b.l - 1) <= 0.25 * em && b.t < prev.b && b.b > prev.t) lines[lines.length - 1].cells.push(cell);
        else lines.push({cells: [cell]});
        prev = b;
      }
      for (const line of lines) {
        // The top of the inline box of each text, which follows the line and
        // not the font of an element inside the text. An empty cell has no
        // text.
        const tops = line.cells.map(textOf).filter(c => c && c.textContent.trim()).map(c => c.getClientRects()[0].top);
        // With another font, Chromium can set an itemized text a pixel higher.
        if (tops.length && Math.max(...tops) - Math.min(...tops) > Math.max(tol, 0.1 * em)) fault('the texts of a wrapped line do not have one top: ' + tops.map(t => t.toFixed(2)).join(' '));
        const bs = line.cells.map(box).sort((a, b) => a.l - b.l);
        // Neighbour cells share one border: each cell starts 1px before the
        // end of the cell before it (margin-left: -1px).
        for (let i = 1; i < bs.length; i++) {
          const overlap = bs[i - 1].r - bs[i].l;
          if (overlap > 1 + tol) fault('the cells of a wrapped line overlap');
          else if (overlap < 1 - tol) fault('two cells of a wrapped line do not share one border');
        }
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
      // The empty lines of a cell (a zero-width space in ::after, after the
      // text) are generated content, which no copy holds: the copy has no
      // more zero-width spaces than the cell texts and the rows of full
      // width.
      const zwsp = text => (text.match(/\u200b/g) || []).length;
      const own = [...ix.querySelectorAll('.k > .c, .x')].reduce((sum, node) => sum + zwsp(node.textContent), 0);
      if (zwsp(raw) > own) fault('the copy holds a generated empty line');
      // The rows in order. The comparison drops all white space: a copy may
      // hold a line break between the cells of a row. Chromium copies a MathML x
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
      // both, so that their words do not run together. By default the test
      // asks this on online pages, in every engine, and not on ePub pages.
      // --spaces=yes or --spaces=no sets it for every page.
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
  // A pointer at the first line box of each text of a box hits that text.
  // The pointer is at half the height of the line box, and 6 px from its
  // left edge, or at its middle if the line box is narrower than 12 px.
  function pointer(ix) {
    const faults = [];
    for (const span of wordRows(ix).flatMap(row => cellsOf(row).map(textOf).filter(Boolean))) {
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

async function openPage(browser, file, {width = 1000, height = 800, variant = 'full', screen, extraCss = '', scripts = false, parse, cssText} = {}) {
  const context = await browser.newContext({
    viewport: {width, height}, javaScriptEnabled: scripts, ...(screen ? {screen} : {}),
  });
  // The stylesheet is final.css in the folder of the page, or, on a
  // comparison page, the final.css that the page links to elsewhere.
  const href = (readFileSync(file, 'utf8').match(/<link\b[^>]*\bhref="((?:[^"]*\/)?final\.css)"/) || [])[1];
  assert.ok(href, `${file}: one link to final.css`);
  const cssFile = join(dirname(file), href);
  const css = readFileSync(cssFile, 'utf8');
  assert.ok(cssText || VARIANTS[variant], `--variant: one of ${Object.keys(VARIANTS).join(', ')}`);
  const variantCss = cssText ? cssText(css) : VARIANTS[variant](css);
  if (!cssText && variant !== 'full') assertChanges(css, variantCss, `the variant ${variant}`);
  // Inline rules resolve their URLs against the page, so a changed
  // stylesheet needs the folder of the page.
  assert.ok(variantCss === css || dirname(cssFile) === dirname(file), `${file}: --variant and --css need final.css in the folder of the page`);
  // Without the page's own scripts, remote fonts and media need no network.
  const page = await context.newPage();
  await page.goto(pageUrl(file, parse));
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
  // examples counts the examples that a mode checks; null for a mode that
  // does not count them.
  constructor(name, countsExamples) { this.name = name; this.faults = []; this.runs = 0; this.notes = []; this.examples = countsExamples ? 0 : null; }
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
    // A run that made no check tests nothing, for example after --widths=
    // or --steps=0, so it fails.
    if (!this.runs) {
      console.log(`FAIL ${this.name}: the run made no check (is a list of widths, sizes, steps or pages empty?)`);
      return 1;
    }
    // A layout or moves run that found no example on its pages checks
    // nothing either.
    if (this.examples === 0) {
      console.log(`FAIL ${this.name}: the run checked no example (do the pages hold examples?)`);
      return 1;
    }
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
        // The block after the Kindle block is for the engine of KOReader. It
        // uses a media feature that no browser knows, so its query is false
        // and the results here hold. The test reads the query from the
        // loaded stylesheet.
        if (epub) {
          const query = await page.evaluate(() => {
            for (const sheet of document.styleSheets) {
              const media = [...sheet.cssRules].filter(rule => rule instanceof CSSMediaRule);
              const kindle = media.findIndex(rule => /^amzn-kf8$/.test(rule.media.mediaText.trim()));
              if (kindle >= 0) return media[kindle + 1] ? media[kindle + 1].media.mediaText : '';
            }
            return '';
          });
          const matches = await page.evaluate(query => matchMedia(query).matches, query);
          if (!query || matches) report.add(`${engine} ${file.split('/').pop()} ${size}%`, [`the query of the block after the Kindle block (${query || 'none'}) is true`]);
        }
        for (const width of widths) {
          await page.setViewportSize({width, height: 800});
          await fontsLoaded(page);
          const result = await page.evaluate(({bookFonts, halves, copy, spaces, scrollBoxes, cells, epub, widePage}) => {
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
              const {state, faults} = __rf.check(ix, {bookFonts, halves, copy, spaces, cells, epub});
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
              scrollBoxes: epub && (options.variant || 'full') === 'full', cells: (options.variant || 'full') === 'full' && options.cells !== 'no',
              epub, widePage: width >= 1000 && size === 100});
          const where = `${engine} ${file.split('/').slice(-2).join('/')} ${font} ${size}% ${width}px`;
          report.add(where, result.faults);
          report.note(`${where}: ${result.boxes} examples, states ${JSON.stringify(result.states)}`);
          report.examples += result.boxes;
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
          // cells. In the ePub, the rows are in one row group (the tbody).
          // In the online HTML and in the main ePub, the example of the
          // fixture with a joined line (reflow-uneven-inside) lists the whole
          // Lojban row first. The table ePub (a page in a folder
          // epub-tables) does not join.
          const where = `${engine} ${file.split('/').slice(-2).join('/')} accessibility tree`;
          const faults = [];
          const first = page.locator('.ix').first();
          if (await first.count()) {
            const tree = await first.ariaSnapshot();
            // A name with ": " in it puts the line in quotes: - 'row "A: mi"'.
            const row = epub ? /^  - rowgroup:?\n    - '?row/m : /^  - '?row/m;
            const cell = epub ? /^      - '?cell/m : /^    - '?cell/m;
            if (!/^- table/.test(tree) || !row.test(tree) || !cell.test(tree))
              faults.push('the first example is not a table of rows of cells:\n' + tree);
          }
          const joined = page.locator('#reflow-uneven-inside .ix').first();
          if (!file.split('/').includes('epub-tables') && await joined.count()) {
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
// the rules of --css added. A cell that moves more than 0.1 px is a fault,
// or more than 0.5 px in a box of one row.
async function moves(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  const sizes = list(options.sizes, '100,150,200').map(Number);
  assert(options.css || options.against, 'moves needs --css=RULES or --against=VARIANT');
  const measure = page => page.evaluate(() => [...document.querySelectorAll('.ix .k')].map(cell => {
    const b = cell.getBoundingClientRect();
    return [b.left, b.top, b.width, b.height];
  }));
  const single = page => page.evaluate(() => [...document.querySelectorAll('.ix .k')].map(cell => cell.closest('.ix').classList.contains('s')));
  for (const file of files) for (const size of sizes) {
    // The reader model (--reader) stands on both sides of the comparison:
    // it is not part of the change under test.
    const base = sizeCss(size) + (options.model || '');
    const {context, page} = await openPage(browser, file, {width: widths[0], extraCss: base});
    const other = options.against && await openPage(browser, file, {width: widths[0], variant: options.against, extraCss: base});
    for (const width of widths) {
      await page.setViewportSize({width, height: 800});
      await fontsLoaded(page);
      const before = await measure(page);
      let after;
      if (other) {
        await other.page.setViewportSize({width, height: 800});
        await fontsLoaded(other.page);
        after = await measure(other.page);
        if (after.length !== before.length) { report.add(`${engine} ${file.split('/').pop()} ${size}% ${width}px`, ['the variant has another count of cells']); continue; }
      } else {
        await page.evaluate(css => { const style = document.createElement('style'); style.id = 'rf-moves'; style.textContent = css; document.head.append(style); }, options.css);
        await fontsLoaded(page);
        after = await measure(page);
        await page.evaluate(() => document.getElementById('rf-moves').remove());
      }
      // A box of one row (class s) has nothing to line up: a move of up to
      // 0.5 px there is a rounding of the gap. A cell of any other box may
      // move up to 0.1 px.
      const kinds = await single(page);
      const shift = before.map((b, i) => Math.max(...b.map((v, k) => Math.abs(v - after[i][k]))));
      const limit = i => (kinds[i] ? 0.5 : 0.1);
      const moved = shift.filter((v, i) => v > limit(i)).length;
      const largest = flag => Math.max(0, ...shift.filter((v, i) => kinds[i] === flag));
      const where = `${engine} ${file.split('/').pop()} ${size}% ${width}px`;
      report.note(`${where}: ${before.length} cells, ${moved} moved; largest move ${largest(false).toFixed(2)} px, ` +
                  `in boxes of one row ${largest(true).toFixed(2)} px`);
      report.add(where, moved ? [`${moved} of ${before.length} cells move`] : []);
      // The cells of the examples: none means no example.
      report.examples += before.length;
    }
    await context.close();
    if (other) await other.context.close();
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
// of SHIFT px. For each box after a full new layout:
//   cut      a cell box that a page edge crosses
//   cuttext  a text that a page edge crosses
//   frag     a cell in more than one piece
//   apart    two cells of one column on different pages (paired state,
//            from the computed rules of the box before the page columns)
//   off      two cells of one column whose left edges or tops differ by
//            more than 1.5 px (paired)
//   overlap  a text that starts more than 1 px above the bottom of the
//            text of the row above it, in the same page column: the texts
//            overlap, or they are in the wrong order (paired)
//   tallcell a cell more than 5 percent higher than the lowest cell of its
//            box (paired)
//   spill    a text that ends right of the column
//   split    a box of the picture captions page (div.rfl) in more than
//            one page column, though it is not taller than a page
async function pagebreak(browser, engine, files, options, report) {
  const sizes = list(options.sizes, '100,125,150,200').map(Number);
  const col = Number(options.col || 330), pageHeight = Number(options.page || 712), em = Number(options.em || 18);
  const shifts = options.steps
    ? Array.from({length: Number(options.steps)}, (_, i) => Math.round(i * pageHeight / Number(options.steps)))
    : list(options.shifts, '0,150,300,450').map(Number);
  const gap = 40;
  for (const file of files) {
    const {context, page} = await openPage(browser, file, {width: 393, height: 780, variant: options.variant || 'full', extraCss: options.css || ''});
    if (!(await page.evaluate(() => __rf.boxes().length))) { await context.close(); continue; }
    for (const size of sizes) {
      let known = 0;
      for (const shift of shifts) {
        const result = await page.evaluate(({size, shift, col, pageHeight, em, gap, firefox}) => {
          const step = col + gap;
          document.documentElement.style.fontSize = (em * size / 100) + 'px';
          const B = document.body.style;
          // The state of each box, from its computed rules, before the page
          // columns: the body has the width of a column, but no columns, so
          // no page break splits a box and its width is that of one column.
          // A page break that moves a gloss row away from its Lojban row
          // then cannot turn a paired box into a box that the pair checks
          // skip.
          Object.assign(B, {margin: '0', padding: '0', width: col + 'px', maxWidth: 'none', height: 'auto', columns: 'auto', overflow: 'visible'});
          void document.body.offsetHeight;
          const before = new Map(__rf.boxes().map(ix => [ix, __rf.state(ix)]));
          const boxHeights = new Map(__rf.boxes().map(ix => [ix, ix.getBoundingClientRect().height]));
          Object.assign(B, {height: pageHeight + 'px', columns: col + 'px auto', columnGap: gap + 'px', columnFill: 'auto'});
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
            const paired = rows.length > 1 && before.get(ix) === 'paired';
            // An example of the picture captions page stays whole: its cells
            // stand in one page column, unless the example is taller than a
            // page.
            if (ix.closest('div.rfl') && new Set(boxes.flat().map(q => colOf(q.left))).size > 1) {
              if (boxHeights.get(ix) > pageHeight + 0.5) known++;
              else flag('split');
            }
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
      if (known) report.note(`KNOWN ${known} faults inside a layout table that Firefox does not split, on a page under 10.2em, or in a captions example taller than a page: ${file.split('/').pop()} ${size}%`);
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
        const {context, page} = await openPage(browser, file, {width, height, variant, screen: {width: sw, height: sh}, extraCss: sizeCss(size) + (options.css || '')});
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
      const {context, page} = await openPage(browser, file, {width: 1400, height: 1000, variant, extraCss: options.css || ''});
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
      const {context, page} = await openPage(browser, file, {width, height: heights[0], variant: 'playbooks', screen: {width, height: heights[2]}, extraCss: sizeCss(size) + (options.css || '')});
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

// Letter spacing based on 8 percent of the width of each cell text in the
// browser, spread over its characters other than white space. The cells of
// each column of a paired box keep their left edge, top and bottom within
// 0.5 px.
async function font(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,600,1000').map(Number);
  for (const file of files) {
    const {context, page} = await openPage(browser, file, {width: widths[0], extraCss: options.css || ''});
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
      report.add(`${engine} ${file.split('/').pop()} extra letter spacing ${width}px`, faults);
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
// find a phrase whose words stand in several cells of a Lojban row.
// Chromium does not, because each cell has a set width, but it finds a
// phrase inside one cell. Each engine finds one word.
async function find(browser, engine, files, options, report) {
  const phrases = list(options.phrases, '').length ? String(options.phrases).split('|') : [];
  assert(phrases.length, 'find needs --phrases=PHRASE|PHRASE');
  for (const file of files) {
    const {context, page} = await openPage(browser, file, {width: 393, height: 780, extraCss: options.css || ''});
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
      // The test takes a phrase with a space as a phrase across cells.
      // WebKit (the engine of Apple Books) must find it in both editions,
      // Firefox online. With --every, each engine must find each phrase,
      // for example a phrase inside one cell.
      const several = phrase.trim().includes(' ');
      const must = options.every || !several || engine === 'webkit' || (!isEpubPage(file) && engine === 'firefox');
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

// Spec test 21: the page of picture captions. In the ePub, the build turns
// its layout table into blocks (div.rfl > div.rfr > div.rfh, div.rfd): each
// label stands above its caption, no cell of an example is cut, and with
// the justification of Play Books each line of a label or a caption has the
// place that it has with the alignment forced to the left. Online, the
// layout table (div.rfo) keeps its columns: no cell text runs past its cell.
// In both, the page does not scroll sideways.
async function captions(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,411,800').map(Number);
  const sizes = list(options.sizes, '100,125').map(Number);
  let translationCount = 0;
  for (const file of files) for (const size of sizes) {
    const epub = isEpubPage(file);
    // Play Books justifies the text of a book, the last line too.
    const justify = epub ? 'html, body { text-align: justify; text-align-last: justify; }\n' : '';
    const {context, page} = await openPage(browser, file, {width: widths[0], extraCss: justify + sizeCss(size) + (options.css || '')});
    // The translation tables of the markup: a table that keeps the class
    // of an interlinear table (a box loses it) and has only rows tr.para.
    const markup = epub ? [...readFileSync(file, 'utf8').matchAll(/<table class="interlinear-gloss[^"]*"[^>]*>([\s\S]*?)<\/table>/g)]
      .filter(([, body]) => [...body.matchAll(/<tr\b[^>]*>/g)].every(([row]) => /class="para"/.test(row))).length : 0;
    for (const width of widths) {
      await page.setViewportSize({width, height: 800});
      const {count, faults, translations} = await page.evaluate(epub => {
        const faults = [];
        const html = document.documentElement;
        // The page may scroll sideways for other reasons, such as a wide
        // list table. The layout must not add to it: no box, no wrapper of an
        // example and no part of a caption list reaches past the page. (A
        // wrapper clips the box inside it, but the box is in the list, so
        // the check holds without the clip.)
        if (html.scrollWidth > html.clientWidth + 1) {
          const past = [...document.querySelectorAll('.ix, div.rfw, div.rfe, div.rfo, div.rfl, div.rfl *')]
            .find(el => el.getBoundingClientRect().right > html.clientWidth + 1);
          if (past) faults.push(`the layout makes the page scroll sideways: ${past.tagName.toLowerCase()}.${[...past.classList].join('.')} ends at ` +
            `${Math.round(past.getBoundingClientRect().right)}px in ${html.clientWidth}px`);
        }
        const words = node => node.textContent.replace(/\s+/g, ' ').trim().slice(0, 20);
        // No cell text of an example runs past its cell, and no cell past
        // its box or the part around the box.
        const cut = (part, label) => {
          const pb = part.getBoundingClientRect();
          for (const ix of part.querySelectorAll('.ix')) {
            for (const cell of ix.querySelectorAll('.k')) {
              const cb = cell.getBoundingClientRect();
              const text = cell.querySelector(':scope > .c, :scope > .z');
              if (text && text.getBoundingClientRect().right > cb.right + 1) { faults.push(`${label}: a cell text runs past its cell`); return; }
              if (cb.right > pb.right + 1) { faults.push(`${label}: a cell runs past its part of the page`); return; }
            }
          }
        };
        if (!epub) {
          const tables = [...document.querySelectorAll('div.rfo > table')];
          for (const table of tables) for (const row of table.rows) for (const cell of row.cells) cut(cell, words(row.cells[0]));
          return {count: tables.length, faults, translations: 0};
        }
        // Spec test 21, the class of ruling 8: each translation table in its
        // own div.informaltable stands at the left edge of its block, not
        // centered.
        let translations = 0;
        for (const table of document.querySelectorAll('table.interlinear-gloss, table.interlinear-gloss-itemized')) {
          if (table.classList.contains('ix') || [...table.rows].some(row => !row.classList.contains('para'))) continue;
          translations++;
          const holder = table.parentElement, area = holder.parentElement;
          const ab = area.getBoundingClientRect(), cs = getComputedStyle(area);
          const gap = table.getBoundingClientRect().left - ab.left - parseFloat(cs.paddingLeft) - parseFloat(cs.borderLeftWidth);
          if (gap > 4) faults.push(`a translation stands ${gap.toFixed(0)}px from the left of its block: ${words(table)}`);
        }
        if (document.querySelector('div.rfo, td .ix, th .ix')) faults.push('an example inside a table cell');
        const lists = [...document.querySelectorAll('div.rfl')];
        for (const list of lists) for (const row of list.children) {
          const [head, body] = row.children;
          const label = words(head);
          const hb = head.getBoundingClientRect(), bb = body.getBoundingClientRect();
          if (hb.bottom > bb.top + 1) faults.push(`${label}: the label does not stand above its caption`);
          cut(body, label);
        }
        // The lines of the labels and the captions, outside the examples.
        const lines = () => lists.flatMap(list => {
          const out = [];
          const walker = document.createTreeWalker(list, NodeFilter.SHOW_TEXT);
          for (let node = walker.nextNode(); node; node = walker.nextNode()) {
            if (!node.data.trim() || node.parentElement.closest('.ix')) continue;
            const range = document.createRange(); range.selectNodeContents(node);
            for (const r of range.getClientRects()) out.push([r.left, r.width, node.data.trim().slice(0, 20)]);
          }
          return out;
        });
        const shown = lines();
        const left = document.createElement('style');
        left.textContent = 'div.rfl div.rfh, div.rfl div.rfd, div.rfl div.rfh *, div.rfl div.rfd * { text-align: left !important; text-align-last: auto !important; }';
        document.head.append(left);
        const plain = lines();
        left.remove();
        const spread = shown.findIndex((l, i) => !plain[i] || Math.abs(l[0] - plain[i][0]) > 0.5 || Math.abs(l[1] - plain[i][1]) > 0.5);
        if (spread >= 0) faults.push(`a line of a label or a caption is spread: ${shown[spread][2]}`);
        return {count: lists.length, faults, translations};
      }, epub);
      if (!count && !(options.any && epub)) faults.push(epub ? 'no caption list' : 'no layout table with an example');
      if (translations !== markup) faults.push(`${translations} translation tables measured, ${markup} in the markup`);
      report.add(`${engine} ${file.split('/').pop()} ${size}% ${width}px`, faults);
      if (size === sizes[0] && width === widths[0]) translationCount += translations;
    }
    await context.close();
  }
  report.note(`${engine}: ${translationCount} translation tables measured on ${files.length} pages`);
}

// The emulations of spec test 11, on the whole stylesheet text.
const KOREADER_QUERY = '@media (-cr-max-cre-dom-version: 99999999)';
const dropFunctions = css => css.replace(/([^{}]+)\{([^{}]*)\}/g, (all, selector, body) =>
  selector + '{' + body.split(';').filter(decl => !/max\(|clamp\(/.test(decl)).join(';') + '}');
// A table element of the structure: a selector of the box, a row or a cell,
// not of the text in a cell.
const tableElement = selector => selector.split(',').some(part => /\.ix|\.kr/.test(part) &&
  !/(\.c|\.z|math|\.math-[a-z]+|\.comment|::after|sub|\.rf[weo])(\.[\w-]+|:[\w-]+)*\s*$/.test(part.trim()));
// Kindle applies no display and no float to the table elements of a box at
// the top level. This holds for a top-level box only: the ePub has no box
// inside a table cell (the markup check).
const kindle = css => {
  css = css.replace(/@media not amzn-kf8/g, '@media not all').replace(/@media amzn-kf8/g, '@media all');
  const at = css.lastIndexOf('@media all');
  const isLayout = decl => /^\s*(display|float)\s*:/.test(decl);
  const head = css.slice(0, at).replace(/([^{}]+)\{([^{}]*)\}/g, (all, selector, body) =>
    (tableElement(selector) ? selector + '{' + body.split(';').filter(decl => !isLayout(decl)).join(';') + '}' : all));
  return dropFunctions(head + css.slice(at));
};
const EMULATIONS = {
  kindle,
  koreader: css => dropFunctions(css).replace(KOREADER_QUERY, '@media all'),
  playbooks: VARIANTS.nogenerated,
  pbios: css => 'td { padding-top: 3px !important; padding-bottom: 3px !important; }\n' + VARIANTS.nogenerated(css),
};
// The mutations that each emulation must catch.
const FALLBACK_MUTATIONS = {
  // A cell width outside max(), which Kindle applies.
  kindle: css => css.replace('max-width: max(calc(100% + 1px), 0px);', 'max-width: 4em;'),
  // No KOReader block.
  koreader: css => css.replace(KOREADER_QUERY, '@media not all'),
  // The width classes in @supports, which Play Books drops.
  playbooks: css => {
    const widths = css.match(/\n  \.ix \.k\.w\d+ \{[^}]*\}/g) || [];
    for (const rule of widths) css = css.replace(rule, '');
    return css + '@supports (display: flex) {\n  @media screen {' + widths.join('') + '\n  }\n}\n';
  },
  // The paddings of the structure without !important.
  pbios: css => { const [site, blocks] = layoutParts(css); return site + blocks.join('').replace(/(padding[a-z-]*:[^;{}]*?) !important/g, '$1'); },
};

async function fallback(browser, engine, files, options, report) {
  const emulations = list(options.emulations, 'kindle,koreader,playbooks,pbios');
  const widths = list(options.widths, '390,1000').map(Number);
  const sizes = list(options.sizes, '100').map(Number);
  const mutate = options.mutate ? FALLBACK_MUTATIONS[options.mutate] : css => css;
  assert.ok(mutate, `--mutate: one of ${Object.keys(FALLBACK_MUTATIONS).join(', ')}`);
  // --lines-base=FILE: the --lines output of a base run. Each cell text must
  // have the line count that it has there.
  const linesBase = options['lines-base'] ? new Map(readFileSync(options['lines-base'], 'utf8').split('\n').filter(Boolean).map(line => {
    const j = JSON.parse(line); return [[j.engine, j.file, j.emulation, j.size, j.width].join(' '), j.lines]; })) : null;
  for (const file of files) for (const size of sizes) for (const width of widths) {
    // A phone upright: the screen is as large as the window.
    const screen = {width, height: width < 500 ? 844 : 800};
    const layoutOf = async emulation => {
      const {context, page} = await openPage(browser, file, {width, height: screen.height, screen, extraCss: sizeCss(size) + (options.css || ''),
        cssText: css => {
          if (emulation === 'control') return css;
          const mutated = mutate(css);
          if (options.mutate) assertChanges(css, mutated, `the mutation ${options.mutate}`);
          const emulated = EMULATIONS[emulation](mutated);
          assertChanges(mutated, emulated, `the emulation ${emulation}`);
          return emulated;
        }});
      const result = await page.evaluate(emulation => {
        const out = {boxes: 0, faults: [], cells: [], lines: []};
        // The rules that set a width on an element.
        const widthRules = [];
        const walk = rules => { for (const rule of rules) {
          if (rule.cssRules && !(rule instanceof CSSStyleRule)) { if (!rule.media || matchMedia(rule.media.mediaText).matches) walk(rule.cssRules); continue; }
          if (!(rule instanceof CSSStyleRule)) continue;
          const set = ['width', 'min-width', 'max-width'].filter(name => { const v = rule.style.getPropertyValue(name); return v && !/^(auto|none|0(px)?)$/.test(v.trim()); });
          if (set.length) widthRules.push([rule.selectorText, set.join(' ')]);
        } };
        for (const sheet of document.styleSheets) { try { walk(sheet.cssRules); } catch { /* another origin */ } }
        for (const ix of __rf.boxes()) {
          out.boxes++;
          const rows = __rf.wordRows(ix), cells = rows.map(__rf.cellsOf);
          // The lines of each cell text, for --lines.
          for (const cell of cells.flat()) {
            const text = __rf.textOf(cell);
            let lines = 0;
            if (text && text.textContent.trim()) {
              const range = document.createRange();
              range.selectNodeContents(text);
              const font = parseFloat(getComputedStyle(text).fontSize);
              const tops = [...range.getClientRects()].filter(r => r.width > 0).map(r => r.top).sort((a, b) => a - b);
              for (let i = 0; i < tops.length; i++) if (!i || tops[i] - tops[i - 1] > 0.6 * font) lines++;
            }
            out.lines.push(lines);
          }
          // The fingerprint for the control: the places of the cells, and
          // the computed styles of the box, its rows, its cells and their
          // generated content.
          const look = (el, pseudo) => { const cs = getComputedStyle(el, pseudo);
            return [cs.display, cs.float, cs.paddingTop, cs.paddingRight, cs.width, cs.breakInside, cs.content].join('/'); };
          out.cells.push(look(ix), look(ix, '::after'), ...rows.map(row => look(row)), ...cells.flat().map(c => {
            const b = c.getBoundingClientRect(); return [b.left, b.top, b.width].map(Math.round).join(',') + look(c) + look(c, '::after'); }));
          const f = [];
          if (emulation === 'kindle' || emulation === 'koreader') {
            if (getComputedStyle(ix).display !== 'table') f.push('not a table: display ' + getComputedStyle(ix).display);
            // A table cell is as wide as its longest word, so no word of a
            // cell text breaks inside unless it is wider than the room of the
            // box. A word here runs to a space, or to the end of a hyphen, a
            // dash or a slash, where a line may break (Firefox breaks after
            // the slash of "and/or").
            const room = ix.parentElement.clientWidth;
            for (const cell of cells.flat()) {
              const text = __rf.textOf(cell);
              if (!text) continue;
              const walker = document.createTreeWalker(text, NodeFilter.SHOW_TEXT);
              let broken = null;
              for (let node = walker.nextNode(); node && !broken; node = walker.nextNode()) {
                const font = parseFloat(getComputedStyle(node.parentElement).fontSize);
                for (const m of node.data.matchAll(/[^\s\-\u2010\u2014/]+[\-\u2010\u2014/]?/g)) {
                  const range = document.createRange();
                  range.setStart(node, m.index); range.setEnd(node, m.index + m[0].length);
                  const rects = [...range.getClientRects()].filter(r => r.width > 0);
                  const tops = rects.map(r => r.top).sort((a, b) => a - b);
                  const width = rects.reduce((sum, r) => sum + r.width, 0);
                  if (tops.length > 1 && tops[tops.length - 1] - tops[0] > 0.6 * font && width <= room) { broken = m[0]; break; }
                }
              }
              if (broken) { f.push(`a word breaks inside, though it fits the box: ${broken}`); break; }
            }
            const first = (cells[0] || []).map(c => c.getBoundingClientRect().left);
            cells.slice(1).forEach((row, r) => row.forEach((cell, i) => {
              const left = cell.getBoundingClientRect().left;
              if (first[i] !== undefined && Math.abs(left - first[i]) > 1) f.push(`row ${r + 2}, column ${i + 1}: the cell is ${(left - first[i]).toFixed(0)}px from its column`);
            }));
            const tops = rows.map(row => row.getBoundingClientRect().top);
            for (let i = 1; i < tops.length; i++) if (tops[i] <= tops[i - 1] + 1) f.push(`row ${i + 1} does not stand below row ${i}`);
            if (emulation === 'kindle') for (const cell of [...ix.querySelectorAll('td')]) {
              const hit = widthRules.find(([selector]) => { try { return cell.matches(selector); } catch { return false; } });
              if (hit) { f.push(`a rule sets the ${hit[1]} of a cell: ${hit[0]}`); break; }
            }
          } else {
            const {faults} = __rf.check(ix, {bookFonts: true, halves: 'both'});
            f.push(...faults);
            if (emulation === 'pbios') {
              const span = cell => { const t = __rf.textBox(__rf.textOf(cell)); return t && {t: t.t, b: t.b}; };
              for (let r = 1; r < cells.length; r++) cells[r].forEach((cell, i) => {
                const up = cells[r - 1][i], a = up && span(up), b = span(cell);
                if (a && b && b.t < a.b - 1) f.push(`row ${r + 1}, column ${i + 1}: the text overlaps the row above: ${cell.textContent.trim()}`);
              });
            }
          }
          for (const fault of f.slice(0, 3)) out.faults.push(__rf.label(ix) + ': ' + fault);
        }
        return out;
      }, emulation);
      await context.close();
      return result;
    };
    const control = await layoutOf('control');
    for (const emulation of emulations) {
      const result = await layoutOf(emulation);
      const faults = [...result.faults];
      if (!result.boxes) faults.push('no box');
      if (!options.mutate && result.cells.join(' ') === control.cells.join(' ')) faults.push(`the ${emulation} emulation lays out the cells as the full stylesheet does`);
      if (linesBase) {
        const key = [engine, file.split('/').pop(), emulation, size, width].join(' ');
        const base = linesBase.get(key);
        if (!base) faults.push('no line counts in --lines-base for ' + key);
        else if (base.length !== result.lines.length) faults.push(`${result.lines.length} cell texts, ${base.length} in --lines-base`);
        else {
          const changed = base.filter((n, i) => n !== result.lines[i]).length;
          if (changed) faults.push(`${changed} of ${base.length} cell texts have another line count than in --lines-base`);
        }
      }
      report.add(`${engine} ${file.split('/').pop()} ${emulation}${options.mutate ? ' mutated ' + options.mutate : ''} ${size}% ${width}px`, faults);
      if (options.lines) appendFileSync(options.lines, JSON.stringify({engine, file: file.split('/').pop(), emulation, size, width, lines: result.lines}) + '\n');
    }
  }
}

// The cells of every box: their place in the box, and their lines. Each
// ePub page is parsed as XHTML and as HTML. A cell text has one line for
// each part between its forced breaks: a cell with a width class has room
// for its widest part, and a cell of a box of one row has no set width.
async function krwidth(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,768').map(Number);
  const sizes = list(options.sizes, '100,125').map(Number);
  for (const file of files) for (const size of sizes) for (const width of widths) {
    const height = width < 500 ? 844 : 1024;
    const {context, page} = await openPage(browser, file, {width, height, screen: {width, height},
      extraCss: sizeCss(size) + (options.css || ''), cssText: css => EMULATIONS.kindle(css)});
    const where = `${engine} ${file.split('/').pop()} ${width}px ${size}%`;
    // The width of the cell texts of each table inside the view of its
    // wrapper, scrolled to the left.
    const measure = () => page.evaluate(() => [...document.querySelectorAll('table.ix')].map(table => {
      const wrapper = table.parentElement;
      wrapper.scrollLeft = 0;
      const view = wrapper.getBoundingClientRect();
      const right = Math.min(view.left + wrapper.clientWidth, document.documentElement.clientWidth);
      let shown = 0;
      for (const text of table.querySelectorAll('td.k .c')) {
        const range = document.createRange();
        range.selectNodeContents(text);
        for (const r of range.getClientRects()) shown += Math.max(0, Math.min(r.right, right) - Math.max(r.left, view.left));
      }
      return {label: (table.closest('[id]') || {}).id || 'a table', padded: !!table.querySelector('td.kr[class*="pt"]'), shown};
    }));
    const built = await measure();
    await page.evaluate(() => {
      for (const cell of document.querySelectorAll('td.kr')) { cell.className = 'kr'; cell.textContent = '\u00a0'; }
    });
    const base = await measure();
    const faults = [];
    if (!built.some(table => table.padded)) faults.push('no table with a padded td.kr');
    built.forEach((table, i) => {
      if (table.shown < base[i].shown - 0.5)
        faults.push(`${table.label}: the table shows ${(base[i].shown - table.shown).toFixed(1)}px less cell text than with the base form of td.kr`);
    });
    report.add(where, faults);
    await context.close();
  }
}

async function ruby(browser, engine, files, options, report) {
  const widths = list(options.widths, '320,390,1000').map(Number);
  const sizes = list(options.sizes, '100,125').map(Number);
  for (const file of files) for (const size of sizes) for (const width of widths) {
    // Chromium reads the stylesheet as Kindle does; WebKit reads it as
    // Apple Books does.
    const {context, page} = await openPage(browser, file, {width, height: 800, extraCss: sizeCss(size) + (options.css || ''),
      cssText: css => (engine === 'chromium' ? EMULATIONS.kindle(css) : css)});
    const where = `${engine} ${file.split('/').pop()} ${width}px ${size}%`;
    const result = await page.evaluate(({gap}) => {
      const faults = [];
      const paragraphs = [...document.querySelectorAll('p.exr')];
      const label = p => (p.closest('[id]') || {}).id || 'a ruby paragraph';
      for (const p of paragraphs) {
        const column = p.parentElement.getBoundingClientRect();
        const box = p.getBoundingClientRect();
        if (box.left < column.left - 1 || box.right > column.right + 1 || p.scrollWidth > p.clientWidth + 1)
          faults.push(`${label(p)}: the paragraph runs past its column`);
        for (const r of p.querySelectorAll('ruby')) {
          const rt = r.querySelector('rt');
          const range = document.createRange();
          range.setStart(r, 0);
          range.setEndBefore(rt);
          // Chromium can break a pair whose word has a space, with a part of
          // the gloss over each part of the word, so the test compares the
          // parts on each line.
          const bases = [...range.getClientRects()].filter(r => r.width > 0);
          const glosses = [...rt.getClientRects()].filter(r => r.width > 0);
          const word = range.toString().trim() || '(empty)';
          if ([...bases, ...glosses].some(r => r.right > column.right + 1 || r.left < column.left - 1))
            faults.push(`${label(p)}: "${word}" runs past the column`);
          const over = (gloss, base) => gloss.bottom <= base.top + 1 && base.top - gloss.bottom < gloss.height + 2;
          const across = (gloss, base) => gloss.right > base.left && gloss.left < base.right;
          // The number of lines that a list of boxes stands on.
          const lines = boxes => boxes.reduce((tops, b) => (tops.some(t => Math.abs(t - b.top) <= 2) ? tops : [...tops, b.top]), []).length;
          if (!bases.length || !glosses.length) faults.push(`${label(p)}: "${word}" has no box for its word or its gloss`);
          else if (lines(glosses) > 1) faults.push(`${label(p)}: the gloss of "${word}" stands on two lines`);
          else if (!bases.every(base => glosses.some(gloss => over(gloss, base) && across(gloss, base))))
            faults.push(`${label(p)}: a part of "${word}" has no gloss over it`);
          else if (!glosses.every(gloss => bases.some(base => over(gloss, base) && across(gloss, base))))
            faults.push(`${label(p)}: the gloss of "${word}" does not stand over the word`);
        }
        // Two neighbouring glosses on one line keep a visible gap: the text
        // of each without the spaces at its ends. Where a gloss is wider
        // than its word, WebKit (Apple Books) lets it reach over the space
        // between the pairs, so the build puts a no-break space at each end.
        const ink = ruby => {
          const span = ruby.querySelector('rt .g') || ruby.querySelector('rt');
          const nodes = [], walker = document.createTreeWalker(span, NodeFilter.SHOW_TEXT);
          for (let node; (node = walker.nextNode());) nodes.push(node);
          const text = nodes.map(node => node.data).join('');
          const start = text.search(/[^\s\u00a0]/);
          if (start < 0) return [];
          const end = text.replace(/[\s\u00a0]+$/, '').length;
          const at = offset => {
            let seen = 0;
            for (const node of nodes) { if (offset <= seen + node.data.length) return [node, offset - seen]; seen += node.data.length; }
            return [nodes[nodes.length - 1], nodes[nodes.length - 1].data.length];
          };
          const range = document.createRange();
          range.setStart(...at(start));
          range.setEnd(...at(end));
          return [...range.getClientRects()].filter(r => r.width > 0);
        };
        const rubies = [...p.querySelectorAll('ruby')];
        for (let i = 0; i + 1 < rubies.length; i++) {
          const left = ink(rubies[i]).pop(), right = ink(rubies[i + 1])[0];
          if (!left || !right || Math.abs(left.top - right.top) > 2 || right.left < left.left) continue;
          if (right.left - left.right < gap)
            faults.push(`${label(p)}: the glosses of "${rubies[i].firstChild.textContent.trim()}" and ` +
                        `"${rubies[i + 1].firstChild.textContent.trim()}" touch (${(right.left - left.right).toFixed(1)} px apart)`);
        }
      }
      return {count: paragraphs.length, faults};
    }, {gap: Number(options.gap || 2)});
    if (!result.count) result.faults.push('no ruby paragraph');
    if (size === sizes[0] && width === widths[0]) report.note(`${engine} ${file.split('/').pop()}: ${result.count} ruby paragraphs`);
    report.add(where, result.faults);
    await context.close();
  }
}

async function htmlparse(browser, engine, files, options, report) {
  const widths = list(options.widths, '390,600').map(Number);
  const sizes = list(options.sizes, '100').map(Number);
  for (const file of files) {
    if (!isEpubPage(file)) { report.add(`${engine} ${file.split('/').pop()}`, ['not an ePub page']); continue; }
    for (const size of sizes) for (const width of widths) {
      const geometry = {};
      for (const parse of ['xhtml', 'html']) {
        const {context, page} = await openPage(browser, file, {width, height: 844, parse, extraCss: sizeCss(size) + (options.css || '')});
        geometry[parse] = await page.evaluate(() => [...document.querySelectorAll('.ix')].map(ix => {
          const o = ix.getBoundingClientRect();
          // The word cells, the rows of full width, and the box itself.
          const cells = [...ix.querySelectorAll('.k, .x'), ix].map(k => {
            const q = k.getBoundingClientRect();
            const text = k.classList.contains('k') ? k.querySelector(':scope > .c') : null;
            let lines = 0, breaks = 0;
            if (text && text.textContent.trim()) {
              const range = document.createRange();
              range.selectNodeContents(text);
              const font = parseFloat(getComputedStyle(text).fontSize);
              const tops = [...range.getClientRects()].filter(r => r.width > 0).map(r => r.top).sort((a, b) => a - b);
              for (let i = 0; i < tops.length; i++) if (!i || tops[i] - tops[i - 1] > 0.6 * font) lines++;
              breaks = text.querySelectorAll('.fb').length;
            }
            return {box: [q.left - o.left, q.top - o.top, q.width, q.height], lines, breaks,
              text: (k === ix ? 'the box: ' : k.classList.contains('x') ? 'a row of full width: ' : '') + k.textContent.trim().slice(0, 30)};
          });
          return {id: (ix.closest('[id]') || {}).id || '?', tbody: !!ix.querySelector(':scope > tbody'), cells};
        }));
        await context.close();
      }
      const faults = [];
      const [xhtml, html] = [geometry.xhtml, geometry.html];
      if (xhtml.length !== html.length) faults.push(`${xhtml.length} boxes as XHTML, ${html.length} as HTML`);
      xhtml.forEach((box, i) => {
        const other = html[i];
        if (!other) return;
        if (other.cells.length !== box.cells.length) { faults.push(`${box.id}: ${box.cells.length} cells as XHTML, ${other.cells.length} as HTML`); return; }
        const moved = box.cells.findIndex((cell, j) => cell.box.some((v, n) => Math.abs(v - other.cells[j].box[n]) > 1));
        if (moved >= 0) {
          const a = box.cells[moved].box, b = other.cells[moved].box;
          faults.push(`${box.id}: the HTML parse moves a cell: ${b.map((v, n) => (v - a[n]).toFixed(1)).join(' ')}: ${box.cells[moved].text}`);
        }
      });
      for (const [parse, boxes] of [['XHTML', xhtml], ['HTML', html]]) for (const box of boxes) for (const cell of box.cells) {
        if (cell.lines > cell.breaks + 1) faults.push(`${box.id}: as ${parse}, a cell text has ${cell.lines} lines for ${cell.breaks} forced breaks: ${cell.text}`);
      }
      report.add(`${engine} ${file.split('/').pop()} ${size}% ${width}px`, faults);
    }
  }
}

// Models of a reader's layout, added before --css. E1: each cell is an
// inline block on the baseline, whatever vertical-align says, so the
// reader places it by the baseline of its last line box. E2: E1, and the
// empty mark of an empty cell on the baseline too. Apple Books places a
// cell so.
const READERS = {
  E1: '.ix .k { vertical-align: baseline !important; display: inline-block !important; }',
  E2: '.ix .k { vertical-align: baseline !important; display: inline-block !important; } ' +
      '.ix .k > .z { vertical-align: baseline !important; }',
};

// The options that each mode reads. A mode stops at any other option, so
// that no option is ignored silently. --reader goes where the mode adds
// --css to every page that it opens, and in moves to both sides.
const MODE_OPTIONS = {
  layout: ['widths', 'sizes', 'fonts', 'halves', 'css', 'variant', 'media', 'copy', 'spaces', 'cells', 'pointer', 'a11y', 'reader'],
  moves: ['widths', 'sizes', 'css', 'against', 'reader'],
  noclamp: ['widths', 'sizes'],
  pagebreak: ['sizes', 'col', 'page', 'em', 'steps', 'shifts', 'variant', 'css', 'reader'],
  switch: ['sizes', 'css', 'reader'],
  font: ['widths', 'css', 'reader'],
  narrow: ['sizes', 'columns', 'css', 'reader'],
  find: ['phrases', 'css', 'every', 'reader'],
  overlay: ['widths'],
  captions: ['widths', 'sizes', 'css', 'any', 'reader'],
  htmlparse: ['widths', 'sizes', 'css', 'reader'],
  krwidth: ['widths', 'sizes', 'css', 'reader'],
  ruby: ['widths', 'sizes', 'css', 'reader', 'gap'],
  fallback: ['emulations', 'widths', 'sizes', 'mutate', 'lines-base', 'lines', 'css', 'reader'],
};

async function main() {
  const {options, positional} = parseArgs(process.argv.slice(2));
  const [mode, engine, ...paths] = positional;
  const modes = {layout, moves, noclamp, pagebreak, switch: switchTests, font, narrow, find, overlay, captions, htmlparse, fallback, krwidth, ruby};
  assert(modes[mode] && ['chromium', 'webkit', 'firefox'].includes(engine) && paths.length,
    'Usage: node tests/browser-interlinear-reflow.cjs MODE ENGINE PAGE [PAGE...] [--option=value]');
  const allowed = MODE_OPTIONS[mode];
  assert(options.reader === undefined || allowed.includes('reader'),
    `--reader=${options.reader}: the mode ${mode} opens its pages without the added rules, so it cannot apply a reader model`);
  const unknown = Object.keys(options).filter(name => !allowed.includes(name));
  assert(!unknown.length, `the mode ${mode} does not read ${unknown.map(name => '--' + name).join(', ')}; ` +
    `it reads ${allowed.map(name => '--' + name).join(', ')}`);
  if (options.reader !== undefined) {
    assert(READERS[options.reader], `--reader=${options.reader}: not one of ${Object.keys(READERS).join(', ')}`);
    if (mode === 'moves') options.model = READERS[options.reader];
    else options.css = READERS[options.reader] + ' ' + (options.css || '');
  }
  const files = paths.map(path => resolve(path));
  // Chromium on Linux hints the fonts and rounds every glyph advance and 1ch
  // to whole pixels (Libertine "0": 7px for 7.44px at 16px). Phones and the
  // other engines do not, so the test turns the hinting off.
  // The server closes in every case, also if the browser does not launch or
  // does not close, so that a failed run exits at once.
  await startServer();
  let browser = null;
  const report = new Report(`${mode} ${engine}`, mode === 'layout' || mode === 'moves');
  try {
    browser = await playwright[engine].launch(engine === 'chromium' ? {args: ['--font-render-hinting=none']} : {});
    await modes[mode](browser, engine, files, options, report);
  } finally {
    try {
      if (browser) await browser.close();
    } finally {
      server.close();
    }
  }
  process.exitCode = report.finish();
}

main().catch(error => { console.error(error); process.exitCode = 2; });
