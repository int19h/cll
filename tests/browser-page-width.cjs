const assert = require('node:assert/strict');
const {readdirSync, statSync} = require('node:fs');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

// The browser's default text size. WIDTH@SIZE checks a page at WIDTH px with
// a default text size of SIZE px, as on a phone with a larger text size
// (issue #479). Chromium sets that size through the DevTools protocol.
// Playwright cannot set it in WebKit, so WebKit skips those passes. The
// large-text rules of the stylesheet apply only on a screen narrower than
// 20em, that is, when WIDTH < 20 * SIZE. At 340@17, 360@18 or 390@19 the
// page keeps its default layout, with the glossary in two columns, and the
// split-word check can report words that also break on main there. Its
// promise holds only for passes inside the large-text rules.
const DEFAULT_FONT_SIZE = 16;
const USAGE = 'Usage: node tests/browser-page-width.cjs WIDTH[@SIZE][,WIDTH[@SIZE]...] HTML-DIRECTORY|HTML-FILE [...]';

// With a large text size, a word must not break between two letters when it
// would fit its line on its own. The page gives such words a break point
// beside them: after a heading label such as "Chapter 10.", and after a
// slash (issue #479). The check measures the run that holds the word, up to
// a space or a hyphen within its text node, so that a run with no such break
// point, such as a long name in code, can still break where it must. A
// no-break space joins its run, and so does a slash: the browser does not
// break after a slash that a letter follows, so a break point after a slash
// is the build's span, which ends the text node. No word of the
// book title may break. Hyphenation also puts a word on two lines, so the
// check turns it off while it measures. Tables, examples and other boxes
// that scroll keep their words whole and are skipped.
function splitWords() {
  const off = document.createElement('style');
  off.textContent = '* { hyphens: manual !important; -webkit-hyphens: manual !important; }';
  document.head.append(off);
  const skip = 'table, div.example, div.informaltable, div.table, .simplelist-scroll, .literallayout, pre, .word-card, math';
  const edge = /[ \t\n\r\f\-\u2010-\u2015]/u;
  const split = [];
  const range = document.createRange();
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const parent = node.parentElement;
    if (!parent || parent.closest(skip) || !parent.getClientRects().length) continue;
    for (const word of node.data.matchAll(/[\p{L}\p{N}'’]+/gu)) {
      if (word[0].length < 2) continue;
      const top = offset => {
        range.setStart(node, offset);
        range.setEnd(node, offset + 1);
        return Math.round(range.getBoundingClientRect().top);
      };
      if (top(word.index + word[0].length - 1) === top(word.index)) continue;
      let start = word.index;
      let end = word.index + word[0].length;
      while (start > 0 && !edge.test(node.data[start - 1])) start--;
      while (end < node.data.length && !edge.test(node.data[end])) end++;
      range.setStart(node, start);
      range.setEnd(node, end);
      const width = [...range.getClientRects()].reduce((sum, rect) => sum + rect.width, 0);
      let block = parent;
      while (block.parentElement && getComputedStyle(block).display.startsWith('inline')) block = block.parentElement;
      const style = getComputedStyle(block);
      const column = block.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
      // The book title scales so that each of its words fits the screen, and
      // a status note leaves its badge room for "Established", in a list
      // item too. Those words never break.
      if (width < column - 1 || parent.closest('.book > .titlepage .title, .status-label')) split.push(word[0]);
    }
  }
  off.remove();
  return split.slice(0, 10);
}

// On a screen narrower than 20em, nothing uses two columns: each half would
// hold only a few large words, and a table in it would run into the other
// half (issue #479).
function columnBoxes() {
  if (!matchMedia('screen and (width < 20em)').matches) return [];
  return [...document.body.querySelectorAll('*')]
    .filter(element => Number(getComputedStyle(element).columnCount) > 1)
    .slice(0, 10)
    .map(element => `${element.localName}.${[...element.classList].join('.')}`);
}

// At the default text size on a screen of 20em or wider, the large-text
// spans must not change a line (issue #479). The check reads the lines of each block that holds a run
// span, takes the spans out of all those blocks at once, reads the lines
// again, and puts the blocks back. Hyphenation stays on, as the reader has
// it.
function plainLines() {
  // Below 20em the large-text rules apply, and the break points are meant
  // to change lines there.
  if (matchMedia('screen and (width < 20em)').matches) return [];
  const lines = block => {
    const rows = new Map();
    const top = block.getBoundingClientRect().top;
    const range = document.createRange();
    const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      for (let index = 0; index < node.data.length; index++) {
        range.setStart(node, index);
        range.setEnd(node, index + 1);
        const rect = range.getBoundingClientRect();
        if (!rect.width && !rect.height) continue;
        const row = Math.round(rect.top - top);
        rows.set(row, (rows.get(row) || '') + node.data[index]);
      }
    }
    return [...rows.values()].map(row => row.replace(/\s+/g, ' ').trim()).filter(Boolean);
  };
  const found = new Set();
  for (const run of document.querySelectorAll('.large-text-run')) {
    // The build never puts a space in a run (a no-break space is not one). The legacy comparison test
    // pages put a line break before each tag, so their runs hold spaces,
    // and their lines are not the book's.
    if (!run.getClientRects().length || /[ \t\n\r\f]/.test(run.textContent)) continue;
    let block = run.parentElement;
    while (block.parentElement && ['inline', 'contents'].includes(getComputedStyle(block).display)) block = block.parentElement;
    found.add(block);
  }
  const blocks = [...found].filter(block => ![...found].some(other => other !== block && other.contains(block)));
  const page = blocks.map(lines);
  const saved = blocks.map(block => block.innerHTML);
  for (const block of blocks) {
    for (const node of block.querySelectorAll('.large-text-break')) node.remove();
    for (const run of block.querySelectorAll('.large-text-run')) run.replaceWith(...run.childNodes);
    block.normalize();
  }
  const plain = blocks.map(lines);
  blocks.forEach((block, index) => { block.innerHTML = saved[index]; });
  return blocks.flatMap((block, index) => JSON.stringify(page[index]) === JSON.stringify(plain[index]) ? []
    : [{plain: plain[index], page: page[index]}]).slice(0, 5);
}

async function main() {
  const [widthArg = '', ...paths] = process.argv.slice(2);
  const engine = process.env.CLL_WIDTH_BROWSER || 'chromium';
  assert(['chromium', 'webkit'].includes(engine), 'CLL_WIDTH_BROWSER must be chromium or webkit');
  const requested = widthArg.split(',').map(item => {
    const match = /^([1-9][0-9]*)(?:@([1-9][0-9]*))?$/.exec(item);
    assert(match, USAGE);
    const width = Number(match[1]);
    const fontSize = match[2] ? Number(match[2]) : DEFAULT_FONT_SIZE;
    const label = fontSize === DEFAULT_FONT_SIZE ? `${width}px`
      : `${width}px with ${fontSize}px text (${Math.round(fontSize / DEFAULT_FONT_SIZE * 100)}%)`;
    return {width, fontSize, label};
  });
  assert(paths.length, USAGE);
  const skipped = engine === 'chromium' ? [] : requested.filter(pass => pass.fontSize !== DEFAULT_FONT_SIZE);
  const passes = requested.filter(pass => !skipped.includes(pass));
  assert(passes.length, `${engine} cannot run any of the requested passes`);
  // Passes at one text size share a page load.
  const sizes = [...new Set(passes.map(pass => pass.fontSize))];

  const files = paths.flatMap(path => {
    if (statSync(path).isFile()) return [resolve(path)];
    const pages = readdirSync(path, {withFileTypes: true})
      .filter(entry => entry.isFile() && entry.name.endsWith('.html'));
    assert(pages.length, `No HTML pages in ${path}`);
    return pages.map(entry => resolve(path, entry.name));
  });
  const browser = await playwright[engine].launch();
  try {
    const viewport = width => ({width, height: 800});
    const context = await browser.newContext({
      viewport: viewport(passes[0].width), hasTouch: true, isMobile: true, javaScriptEnabled: false,
    });
    const failures = new Map(passes.map(pass => [pass.label, []]));
    // Use a few reusable tabs so the section edition can be checked in full.
    const pending = files.values();
    await Promise.all(Array.from({length: 4}, async () => {
      const page = await context.newPage();
      const cdp = sizes.some(size => size !== DEFAULT_FONT_SIZE) ? await context.newCDPSession(page) : null;
      for (const file of pending) {
        for (const size of sizes) {
          const group = passes.filter(pass => pass.fontSize === size);
          if (cdp) await cdp.send('Page.setFontSizes', {fontSizes: {standard: size}});
          await page.setViewportSize(viewport(group[0].width));
          await page.goto(pathToFileURL(file).href);
          for (const [index, pass] of group.entries()) {
            if (index > 0) await page.setViewportSize(viewport(pass.width));
            const dimensions = await page.evaluate(async () => {
              await document.fonts.ready;
              // The default text size, whatever the page sets on its root.
              const sample = document.createElement('span');
              sample.style.fontSize = 'medium';
              document.body.append(sample);
              const font = getComputedStyle(sample).fontSize;
              sample.remove();
              return {
                viewport: document.documentElement.clientWidth,
                document: document.scrollingElement.scrollWidth,
                css: [...document.styleSheets].some(sheet => sheet.href?.endsWith('/final.css')),
                font,
              };
            });
            if (pass.fontSize !== DEFAULT_FONT_SIZE) {
              dimensions.split = await page.evaluate(splitWords);
              dimensions.columns = await page.evaluate(columnBoxes);
            } else {
              dimensions.lines = await page.evaluate(plainLines);
            }
            if (!dimensions.css || dimensions.viewport !== pass.width || dimensions.document > pass.width
                || dimensions.font !== `${pass.fontSize}px` || dimensions.split?.length || dimensions.columns?.length
                || dimensions.lines?.length) {
              failures.get(pass.label).push(`${file}: ${JSON.stringify(dimensions)}`);
            }
          }
        }
      }
    }));
    const messages = [];
    for (const [label, pages] of failures) {
      console.log(`${engine}: checked ${files.length} HTML pages at ${label}, ${pages.length} failed`);
      if (pages.length) messages.push(`${label}:\n${pages.sort().join('\n')}`);
    }
    for (const pass of skipped) {
      console.log(`${engine}: skipped ${pass.label}, which needs Chromium`);
    }
    assert(!messages.length, `Pages wider than the requested viewport, with a word that breaks between two letters although it fits its line, with two columns on a narrow screen, with a line that the large-text spans change at the default text size, or missing the expected viewport, text size or stylesheet:\n${messages.join('\n')}`);
  } finally {
    await browser.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
