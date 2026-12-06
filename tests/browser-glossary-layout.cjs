const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');

function glossaryGeometry(epub) {
  const wrap = ['ca', 'cmene', 'klama'].map(word => {
    const definition = epub ? document.querySelector(`#def-valsi-${word}`) :
      document.querySelector(`#valsi-${word}`).nextElementSibling;
    const phrases = [...definition.querySelectorAll('p em[lang=jbo]')];
    const right = definition.getBoundingClientRect().right;
    const examples = phrases.map(phrase => {
      const range = document.createRange();
      range.selectNodeContents(phrase);
      const rects = [...range.getClientRects()];
      return {
        right: Math.max(...rects.map(rect => rect.right)),
        lines: new Set(rects.map(rect => Math.round(rect.top))).size,
        style: getComputedStyle(phrase).fontStyle,
        wrap: getComputedStyle(phrase).whiteSpace,
      };
    });
    return {word, right, examples};
  });
  const copies = epub ? ['bridi', 'klama'].map(word => {
    const target = document.querySelector(`#def-valsi-${word}`);
    const list = target.closest('ul');
    const term = target.parentElement.previousElementSibling;
    const paragraph = target.querySelector('p');
    const attributes = ['marginInlineStart', 'marginInlineEnd', 'paddingInlineStart', 'paddingInlineEnd',
      'textIndent', 'columnCount', 'columnGap', 'listStyleType', 'listStylePosition'];

    // Model a reader retaining the list, row and definition's offsets.
    // Column placement belongs to the live appendix grid, outside this copy.
    const panel = document.createElement('aside');
    panel.style.cssText = 'position:fixed; top:0; left:0; width:100%; margin:0; padding:0';
    let copy = target.cloneNode(true);
    const anchor = copy;
    const styles = [];
    for (let original = target; original; original = original.parentElement) {
      const rendered = getComputedStyle(original);
      const shell = original === target ? copy : document.createElement(original.localName);
      const properties = Object.fromEntries(attributes.map(key => [key, rendered[key]]));
      Object.assign(shell.style, properties);
      if (original !== target) shell.append(copy);
      copy = shell;
      styles.push({tag: original.localName, ...properties});
      if (original.matches('section.glossary')) break;
    }
    panel.append(copy);
    document.body.append(panel);
    const range = document.createRange();
    range.selectNodeContents(anchor.querySelector('p'));
    const result = {
      word, styles, inset: anchor.getBoundingClientRect().left - panel.getBoundingClientRect().left,
      textInset: range.getClientRects()[0].left - panel.getBoundingClientRect().left,
      appendixInset: term.getBoundingClientRect().left - list.getBoundingClientRect().left,
      appendixGutter: target.getBoundingClientRect().left - term.getBoundingClientRect().left,
      indent: getComputedStyle(paragraph).textIndent,
      em: parseFloat(getComputedStyle(list).fontSize),
    };
    panel.remove();
    return result;
  }) : [];
  return {wrap, copies, css: [...document.styleSheets].some(sheet => sheet.href?.endsWith('/final.css'))};
}

async function main() {
  const [engine, epub, html, mode] = process.argv.slice(2);
  assert(engine && epub && html, 'Usage: node tests/browser-glossary-layout.cjs ENGINE EPUB-GLOSSARY HTML-GLOSSARY [--measure]');
  const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
  const browser = await playwright[engine].launch();
  try {
    for (const width of [320, 390]) {
      const page = await browser.newPage({viewport: {width, height: 900}, javaScriptEnabled: false});
      for (const [format, file] of [['epub', epub], ['html', html]]) {
        await page.goto(pathToFileURL(resolve(file)).href);
        await page.evaluate(() => document.fonts.ready);
        const result = await page.evaluate(glossaryGeometry, format === 'epub');
        console.log(JSON.stringify({engine, format, width, ...result}));
        if (mode === '--measure') continue;
        assert(result.css, 'the publication stylesheet must be loaded');
        for (const {word, right, examples} of result.wrap) {
          assert(examples.length > 0 && examples.some(example => example.lines > 1), `${word}: fixture must wrap`);
          for (const example of examples) {
            assert(example.style === 'italic' && example.wrap === 'normal' && example.right <= right + 1,
              JSON.stringify({word, right, example}));
          }
        }
        for (const copy of result.copies) {
          assert.equal(copy.indent, '0px');
          assert(Math.abs(copy.inset) < 1 && Math.abs(copy.textInset) < 2, JSON.stringify(copy));
          assert(Math.abs(copy.appendixInset - 1.75 * copy.em) < 1, JSON.stringify(copy));
          assert(Math.abs(copy.appendixGutter - 2 * copy.em) < 1, JSON.stringify(copy));
          for (const s of copy.styles) {
            assert.equal(s.columnCount, 'auto', JSON.stringify(s));
            if (['ul', 'li'].includes(s.tag)) assert.equal(s.listStyleType, 'none', JSON.stringify(s));
            for (const key of ['marginInlineStart', 'marginInlineEnd', 'paddingInlineStart', 'paddingInlineEnd']) {
              assert.equal(s[key], '0px', JSON.stringify(s));
            }
          }
        }
      }
      await page.close();
    }
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
