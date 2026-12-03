// Test the packaged EPUB's XHTML and CSS with reader-selected page colors.
const assert = require('node:assert/strict');
const {mkdir} = require('node:fs/promises');
const {join, resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const {webkit} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [, , unpacked, output] = process.argv;
if (!unpacked) {
  console.error('Usage: node tests/browser-epub-word-notes.cjs UNPACKED-EPUB [SCREENSHOT-DIR]');
  process.exit(2);
}

const samples = {
  bapli: 'section-all-BAI.html',
  kaha: 'section-BAI.html',
  ckaji: 'section-dialects-abstraction.html',
};

const themes = {
  packaged: null,
  white: {background: '#ffffff', foreground: '#161616'},
  sepia: {background: '#f4ecd8', foreground: '#433422'},
  gray: {background: '#47474a', foreground: '#eeeeee'},
  night: {background: '#1b1b1d', foreground: '#eeeeee'},
  custom: {background: '#ffffff', foreground: '#6f757a'},
};

const fields = {
  'word class': '.epub-word-note-type',
  rafsi: 'em.epub-word-note-value',
  "selma'o": 'span.epub-word-note-value',
  'note link': '.epub-word-note-notes a',
  'glossary link': '.epub-word-note-footer a',
};

function luminance([red, green, blue]) {
  const linear = [red, green, blue].map(channel => channel / 255)
    .map(channel => channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4);
  return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
}

function contrast(foreground, background) {
  const light = luminance(foreground) + 0.05;
  const dark = luminance(background) + 0.05;
  return Math.max(light, dark) / Math.min(light, dark);
}

async function testNote(page, word, minima) {
  const note = page.locator(`#word-card-valsi-${word}`);
  const samples = await note.evaluate((element, selectors) => {
    function channels(rgb) {
      return rgb.match(/[\d.]+/g).map(Number);
    }

    function backgroundOf(node) {
      for (let ancestor = node; ancestor; ancestor = ancestor.parentElement) {
        const background = channels(getComputedStyle(ancestor).backgroundColor);
        if (background[3] === 0) continue;
        if (background.length === 3 || background[3] === 1) return background;
        throw new Error('Expected an opaque page background');
      }
      throw new Error('No page background found');
    }

    return Object.entries(selectors).flatMap(([field, selector]) =>
      [...element.querySelectorAll(selector)].map(node => ({
        field,
        foreground: channels(getComputedStyle(node).color),
        background: backgroundOf(node),
      })),
    );
  }, fields);
  assert(samples.some(sample => sample.field === 'word class'), word);
  assert(samples.some(sample => sample.field === 'glossary link'), word);

  const measurements = [];
  for (const {field, foreground, background} of samples) {
    const ratio = contrast(foreground, background);
    measurements.push(`${field} ${ratio.toFixed(2)}:1`);
    minima.set(field, Math.min(minima.get(field) ?? Infinity, ratio));
    assert(ratio >= 4.5, `${word} ${field} has ${ratio.toFixed(2)}:1 contrast`);
  }
  console.log(measurements.join(', '));
  return note;
}

async function run() {
  if (output) await mkdir(output, {recursive: true});
  const browser = await webkit.launch();
  const minima = new Map();
  try {
    const page = await browser.newPage({javaScriptEnabled: false, viewport: {width: 600, height: 760}});
    for (const [word, file] of Object.entries(samples)) {
      await page.goto(pathToFileURL(resolve(unpacked, file)).href);
      for (const [theme, colors] of Object.entries(themes)) {
        // Apply the reader's page style without changing the read-only package
        // or overriding the note's own selectors.
        if (colors) {
          await page.evaluate(({background, foreground}) => {
            const style = document.createElement('style');
            style.id = 'epub-note-test-theme';
            style.textContent = `:root, body { background-color: ${background} !important; color: ${foreground} !important; }`;
            document.head.append(style);
          }, colors);
        }
        for (const scheme of ['light', 'dark']) {
          await page.emulateMedia({colorScheme: scheme});
          console.log(`${word}, ${theme} page, ${scheme} system preference`);
          const note = await testNote(page, word, minima);
          if (output && ((theme === 'packaged' && scheme === 'dark') ||
                         (theme === 'night' && scheme === 'light'))) {
            await note.screenshot({path: join(output, `${word}-${theme}-system-${scheme}.png`)});
          }
        }
        if (colors) await page.evaluate(() => document.getElementById('epub-note-test-theme').remove());
      }
    }
  } finally {
    await browser.close();
  }

  for (const field of Object.keys(fields)) {
    assert(minima.has(field), `No sample for ${field}`);
    console.log(`Minimum ${field} contrast: ${minima.get(field).toFixed(2)}:1`);
  }
}

run().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
