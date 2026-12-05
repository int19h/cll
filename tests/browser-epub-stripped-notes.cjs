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
      readerColor: getComputedStyle(document.documentElement).color,
      hasClass: document.body.classList.contains('epub'),
      background: [document.documentElement, document.body].map(node => getComputedStyle(node).backgroundColor),
      linkColor: getComputedStyle(link).color,
    };
  });
  assert.deepEqual(state, {
    stylesheetLoaded: true,
    readerColor: 'rgb(231, 231, 231)',
    hasClass: true,
    background: ['rgba(0, 0, 0, 0)', 'rgba(0, 0, 0, 0)'],
    linkColor: 'rgb(231, 231, 231)',
  });
}

async function checkNotes(page, url) {
  const markup = new Map();
  for (const [word, file] of Object.entries(samples)) {
    await page.goto(url(chapter || file));
    const id = `word-card-valsi-${word}`;
    const reference = page.locator(`a[href="word-notes.xhtml#${id}"]`).first();
    assert.equal(await reference.getAttribute('epub:type'), 'noteref');
    assert.equal(await reference.getAttribute('role'), 'doc-noteref');
    await page.goto(new URL(await reference.getAttribute('href'), page.url()).href);
    const note = page.locator(`#${id}`);
    assert.equal(await note.getAttribute('epub:type'), 'footnote');
    markup.set(word, await note.evaluate(element => element.outerHTML));
  }
  await page.goto('about:blank');
  for (const dir of ['ltr', 'rtl']) {
    for (const [width, fontSize, font] of [
      [240, 22, 'Liberation Serif'], [320, 24, 'Liberation Serif'],
      [240, 22, 'DejaVu Sans'], [320, 24, 'DejaVu Sans'],
    ]) {
      for (const [word, note] of markup) {
        const label = `${word} ${dir} ${width}px/${fontSize}px (${font})`;
        // Give the copied note a wide reader font and default paragraph styles.
        await page.setContent(`<!doctype html><html dir="${dir}"><head>
          <style>p { margin: 1em 0; text-indent: 1.5em; text-align: justify; }</style>
          </head><body>
          <main style="width:${width}px; box-sizing:border-box; padding:5px; border:1px solid; margin:auto; font-size:${fontSize}px">
            <p id="reader-paragraph" hidden></p>
            ${note}
          </main></body></html>`);
        const setup = await page.evaluate(font => {
          const popup = document.querySelector('main');
          popup.style.fontFamily = `"${font}", serif`;
          const computed = getComputedStyle(popup);
          const paragraph = getComputedStyle(document.getElementById('reader-paragraph'));
          const canvas = document.createElement('canvas').getContext('2d');
          const measure = family => {
            canvas.font = `${computed.fontSize} ${family}`;
            return canvas.measureText('Glosses perpendicularity').width;
          };
          return {
            font: computed.fontFamily.split(',')[0].replace(/["']/g, '').trim(),
            fontAvailable: measure(`"${font}", monospace`) !== measure('monospace'),
            size: computed.fontSize,
            width: popup.getBoundingClientRect().width,
            direction: computed.direction,
            margin: paragraph.marginTop,
            indent: paragraph.textIndent,
            align: paragraph.textAlign,
            hasLinkedStylesheet: [...document.styleSheets].some(sheet => sheet.href),
          };
        }, font);
        assert.deepEqual(setup, {
          font, fontAvailable: true, size: `${fontSize}px`, width, direction: dir,
          margin: `${fontSize}px`, indent: `${1.5 * fontSize}px`, align: 'justify', hasLinkedStylesheet: false,
        }, `${label}: copied-note setup`);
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

          let wordNeedsWrap = false;
          if (wordRects.length) {
            const unwrapped = document.createElement('span');
            unwrapped.textContent = word;
            unwrapped.style.cssText = 'position:absolute; white-space:nowrap';
            value.append(unwrapped);
            wordNeedsWrap = unwrapped.getBoundingClientRect().width > valueBox.width + 1;
            unwrapped.remove();
          }

          const math = Array.from(value.querySelectorAll('.math-keep'))
            .find(wrapper => wrapper.textContent.includes('-est/utmost'));
          let expression = null;
          if (math) {
            const text = document.createRange();
            text.selectNode(math.lastChild);
            const suffix = Array.from(text.getClientRects());
            const mathBox = math.querySelector('.math-nobreak');
            const formula = mathBox.querySelector('math').getBoundingClientRect();
            const bounds = [mathBox.getBoundingClientRect(), formula, ...suffix];
            expression = {
              display: getComputedStyle(mathBox).display,
              whiteSpace: getComputedStyle(math).whiteSpace,
              suffixLines: new Set(suffix.map(rect => rect.top)).size,
              sameLine: suffix.every(rect => rect.top < formula.bottom && rect.bottom > formula.top),
              leftOverhang: Math.max(0, ...bounds.map(rect => box.left - rect.left)),
              rightOverhang: Math.max(0, ...bounds.map(rect => rect.right - box.right)),
            };
          }
          const labels = Array.from(popup.querySelectorAll('.epub-word-note-label')).map(label => {
            const range = document.createRange();
            range.selectNodeContents(label);
            const rects = Array.from(range.getClientRects());
            const value = label.nextElementSibling;
            const boundary = value && getComputedStyle(label.parentElement).display === 'grid'
              ? value.getBoundingClientRect()
              : null;
            return {
              text: label.textContent,
              lines: new Set(rects.map(rect => rect.top)).size,
              size: parseFloat(getComputedStyle(label).fontSize),
              fits: rects.every(rect => rect.left >= box.left && rect.right <= box.right &&
                (!boundary || (document.dir === 'rtl' ? rect.left >= boundary.right : rect.right <= boundary.left))),
            };
          });
          const paragraphs = Array.from(popup.querySelectorAll('aside > p')).map(field => {
            const style = getComputedStyle(field);
            return {
              name: field.className,
              indent: style.textIndent,
              bottom: style.marginBottom,
              topEm: parseFloat(style.marginTop) / parseFloat(style.fontSize),
            };
          });
          // Measure prose overflow separately from the deliberately unbreakable formula.
          // Its layout has already been recorded above.
          if (math && math.getBoundingClientRect().width > valueBox.width) {
            math.style.display = 'inline-block';
            math.style.maxWidth = '100%';
            math.style.overflow = 'hidden';
          }
          return {
            labels,
            paragraphs,
            grid: getComputedStyle(notes).display,
            wrap: getComputedStyle(value).overflowWrap,
            ordered: document.dir === 'rtl' ? labelBox.left > valueBox.right : labelBox.right < valueBox.left,
            fits: popup.scrollWidth <= popup.clientWidth + 1,
            wordNeedsWrap,
            longWordLines: new Set(wordRects.map(rect => rect.top)).size,
            longWordFits: wordRects.every(rect => rect.left >= box.left && rect.right <= box.right),
            expression,
            links: Array.from(notes.querySelectorAll('a[lang="jbo"]'))
              .map(link => [link.textContent, getComputedStyle(link).fontStyle]),
          };
        });
        assert.equal(geometry.grid, 'grid', label);
        assert.equal(geometry.wrap, 'anywhere', label);
        assert(geometry.ordered, label);
        assert(geometry.labels.some(field => field.text === 'Glosses'), label);
        assert(geometry.labels.some(field => field.text === 'Notes'), label);
        for (const field of geometry.labels) {
          assert.equal(field.lines, 1, `${label}: ${field.text} must stay on one line`);
          assert(field.fits, `${label}: ${field.text} spills out of its column`);
          if (field.text === 'Glosses' || field.text === 'Notes') {
            assert(Math.abs(field.size - 0.94 * fontSize) < 0.01, `${label}: ${field.text} font size`);
          }
        }
        const paragraphMargins = {header: 0, definition: 0.4, glosses: 0.3, notes: 0.55, footer: 0.55};
        for (const field of geometry.paragraphs) {
          const name = field.name.replace('epub-word-note-', '');
          assert.equal(field.indent, '0px', `${label}: ${name} indent`);
          assert.equal(field.bottom, '0px', `${label}: ${name} bottom margin`);
          assert(Math.abs(field.topEm - paragraphMargins[name]) < 0.01, `${label}: ${name} top margin`);
        }
        assert(geometry.fits, `${label} overflows the pop-up outside the unbreakable formula`);
        if (word === 'sanli') {
          const expectedLines = geometry.wordNeedsWrap ? 2 : 1;
          assert(geometry.longWordLines >= expectedLines, `${label}: long-word wrapping`);
          assert(geometry.longWordFits, `${label} long word spills past the pop-up edge`);
        }
        if (word === 'traji') {
          assert(geometry.expression, `${label}: missing formula`);
          const {leftOverhang, rightOverhang, ...layout} = geometry.expression;
          assert.deepEqual(layout, {
            display: 'inline-block', whiteSpace: 'nowrap', suffixLines: 1, sameLine: true,
          }, label);
          // At 240px WebKit can extend the intact group 3.19px past the pop-up.
          const tolerance = width === 240 ? 4 : 1;
          assert(leftOverhang <= tolerance && rightOverhang <= tolerance,
            `${label}: intact formula overhangs by ${leftOverhang.toFixed(2)}px left and ${rightOverhang.toFixed(2)}px right (limit ${tolerance}px)`);
          assert(geometry.links.some(([text, style]) => text === 'rai' && style === 'italic'), label);
        }
        if (word === 'bridi') {
          assert(geometry.links.some(([text, style]) => text === 'sumti' && style === 'italic'), label);
        }
        console.log(`${engine}: ${label} preserves the note layout`);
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
