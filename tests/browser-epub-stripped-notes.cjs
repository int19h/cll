// Exercise the published note markup as copied by a reader without final.css.
const assert = require('node:assert/strict');
const {resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const {chromium, webkit} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [, , engine, publication, chapter] = process.argv;
const browserType = {chromium, webkit}[engine];
if (!browserType || !publication) {
  console.error('Usage: node tests/browser-epub-stripped-notes.cjs chromium|webkit EPUB-DIR [FIXTURE-CHAPTER.html]');
  process.exit(2);
}

const samples = {
  sanli: 'section-non-logical-continued-continued.html',
  traji: 'section-all-BAI.html',
  bridi: 'chapter-tour.html',
};

async function checkNavigation(page, url) {
  await page.goto(url('toc.xhtml'));
  const state = await page.evaluate(() => {
    document.documentElement.style.color = 'rgb(231, 231, 231)';
    const link = document.querySelector('nav a');
    return {
      stylesheetLoaded: Array.from(document.styleSheets).some(sheet => sheet.href?.endsWith('/final.css')),
      hasClass: document.body.classList.contains('epub'),
      background: [document.documentElement, document.body].map(node => getComputedStyle(node).backgroundColor),
      linkColor: getComputedStyle(link).color,
    };
  });
  assert.deepEqual(state, {
    stylesheetLoaded: true,
    hasClass: true,
    background: ['rgba(0, 0, 0, 0)', 'rgba(0, 0, 0, 0)'],
    linkColor: 'rgb(231, 231, 231)',
  });
}

async function checkNotes(page, url) {
  const markup = new Map();
  for (const [word, file] of Object.entries(samples)) {
    await page.goto(url(chapter || file));
    markup.set(word, await page.locator(`#word-card-valsi-${word}`).evaluate(note => note.outerHTML));
  }
  await page.goto('about:blank');
  for (const dir of ['ltr', 'rtl']) {
    for (const [width, fontSize] of [[240, 22], [320, 24]]) {
      for (const [word, note] of markup) {
        // Set only the reader's viewport, font size and writing direction.
        await page.setContent(`<!doctype html><html dir="${dir}"><body>
          <main style="width:${width}px; box-sizing:border-box; padding:5px; border:1px solid; margin:auto; font-size:${fontSize}px">
            ${note}
          </main></body></html>`);
        const geometry = await page.evaluate(() => {
          const popup = document.querySelector('main');
          const notes = popup.querySelector('.epub-word-note-notes');
          const [label, value] = notes.children;
          const box = popup.getBoundingClientRect();
          const labelBox = label.getBoundingClientRect();
          const valueBox = value.getBoundingClientRect();

          const walker = document.createTreeWalker(value, NodeFilter.SHOW_TEXT);
          const wordRects = [];
          const word = 'perpendicularity';
          while (walker.nextNode()) {
            const text = walker.currentNode;
            const offset = text.data.indexOf(word);
            if (offset === -1) continue;
            const range = document.createRange();
            range.setStart(text, offset);
            range.setEnd(text, offset + word.length);
            wordRects.push(...range.getClientRects());
          }

          const math = Array.from(value.querySelectorAll('.math-nobreak'))
            .find(wrapper => wrapper.textContent.includes('-est/utmost'));
          let expression = null;
          if (math) {
            const text = document.createRange();
            text.selectNode(math.lastChild);
            const suffix = Array.from(text.getClientRects());
            const formula = math.querySelector('math').getBoundingClientRect();
            expression = {
              display: getComputedStyle(math).display,
              whiteSpace: getComputedStyle(math).whiteSpace,
              suffixLines: new Set(suffix.map(rect => rect.top)).size,
              sameLine: suffix.every(rect => rect.top < formula.bottom && rect.bottom > formula.top),
            };
          }
          return {
            grid: getComputedStyle(notes).display,
            wrap: getComputedStyle(value).overflowWrap,
            ordered: document.dir === 'rtl' ? labelBox.left > valueBox.right : labelBox.right < valueBox.left,
            fits: popup.scrollWidth <= popup.clientWidth + 1,
            longWordLines: wordRects.length,
            longWordFits: wordRects.every(rect => rect.left >= box.left && rect.right <= box.right),
            expression,
            links: Array.from(notes.querySelectorAll('a[lang="jbo"]'))
              .map(link => [link.textContent, getComputedStyle(link).fontStyle]),
          };
        });
        const label = `${word} ${dir} ${width}px/${fontSize}px`;
        assert.equal(geometry.grid, 'grid', label);
        assert.equal(geometry.wrap, 'anywhere', label);
        assert(geometry.ordered, label);
        assert(geometry.fits, `${label} overflows the pop-up`);
        if (word === 'sanli') {
          assert(geometry.longWordLines >= (width === 240 ? 2 : 1), label);
          assert(geometry.longWordFits, `${label} long word spills past the pop-up edge`);
        }
        if (word === 'traji') {
          assert.deepEqual(geometry.expression, {
            display: 'inline-block', whiteSpace: 'nowrap', suffixLines: 1, sameLine: true,
          }, label);
          assert(geometry.links.some(([text, style]) => text === 'rai' && style === 'italic'), label);
        }
        if (word === 'bridi') {
          assert(geometry.links.some(([text, style]) => text === 'sumti' && style === 'italic'), label);
        }
        console.log(`${engine}: ${label} fits and preserves the note layout`);
      }
    }
  }
}

async function run() {
  const url = name => pathToFileURL(resolve(publication, name)).href;
  const browser = await browserType.launch();
  try {
    const page = await browser.newPage({javaScriptEnabled: false, viewport: {width: 460, height: 850}});
    await checkNavigation(page, url);
    await checkNotes(page, url);
  } finally {
    await browser.close();
  }
}

run().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
