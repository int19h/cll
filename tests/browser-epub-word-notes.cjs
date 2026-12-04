// Test the packaged EPUB's XHTML and CSS with reader-selected page colors.
const assert = require('node:assert/strict');
const {mkdir} = require('node:fs/promises');
const {join, resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const {webkit} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [, , unpacked, output, baseline] = process.argv;
const viewport = {width: 600, height: 760};
if (!unpacked) {
  console.error('Usage: node tests/browser-epub-word-notes.cjs UNPACKED-EPUB [SCREENSHOT-DIR] [UNPACKED-ROUND-4-EPUB]');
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

// Thorium 3.5.1 presets from computeReadiumCssJsonMessage.ts. The popup
// background can differ from the reading page (notably in Night).
const readerThemes = {
  neutral: {appearance: 'default', popup: '#ffffff', colors: ['#0b486b', '#713b0d']},
  sepia: {appearance: 'sepia', background: '#faf4e8', text: 'black', popup: '#faf4e8', colors: ['#0b486b', '#713b0d']},
  night: {appearance: 'night', background: '#121212', text: '#fff', popup: '#333333', colors: ['#b2ddfa', '#ffd396']},
  paper: {appearance: 'sepia', background: '#E9DDC8', text: '#000000', popup: '#e9ddc8'},
  'high-contrast': {appearance: 'night', background: '#000000', text: '#FFFF00', popup: '#333333'},
  'custom-background': {appearance: 'night', background: '#121212', text: '#fff', userBackground: '#252546', popup: '#252546'},
  'custom-foreground': {appearance: 'night', background: '#121212', text: '#fff', userText: '#FFFF00', popup: '#333333'},
  'no-appearance': {popup: '#ffffff'},
  'no-reader-marker': {appearance: 'default', identified: false, popup: '#ffffff'},
};

// Calibre's built-in color pairs from read_book/globals.pyj.
const calibreThemes = {
  white: {popup: '#ffffff', text: '#000000', colors: ['#0b486b', '#713b0d']},
  black: {popup: '#000000', text: '#ffffff', colors: ['#b2ddfa', '#ffd396']},
  'sepia-light': {popup: '#F6F3E9', text: '#39322B', colors: ['#0b486b', '#713b0d']},
  'sepia-dark': {popup: '#39322B', text: '#F6F3E9', colors: ['#b2ddfa', '#ffd396']},
  'book-colors-overridden': {popup: '#000000', text: '#ffffff', override: true},
  'custom-background': {popup: '#2e3851', text: '#ffffff'},
  'custom-foreground': {popup: '#000000', text: '#FFFF00'},
  'no-palette': {popup: '#ffffff', text: '#000000', palette: false},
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

async function noteColors(note) {
  return note.evaluate((element, selectors) => {
    function channels(rgb) {
      return rgb.match(/[\d.]+/g).map(Number);
    }

    // A transparent publication page is painted on the browser canvas.
    const canvas = document.createElement('span');
    canvas.hidden = true;
    canvas.style.backgroundColor = 'Canvas';
    document.body.append(canvas);
    const canvasBackground = channels(getComputedStyle(canvas).backgroundColor);
    canvas.remove();

    function backgroundOf(node) {
      for (let ancestor = node; ancestor; ancestor = ancestor.parentElement) {
        const background = channels(getComputedStyle(ancestor).backgroundColor);
        if (background[3] === 0) continue;
        if (background.length === 3 || background[3] === 1) return background;
        throw new Error('Expected an opaque page background');
      }
      return canvasBackground;
    }

    return Object.entries(selectors).flatMap(([field, selector]) =>
      [...element.querySelectorAll(selector)].map(node => ({
        field,
        foreground: channels(getComputedStyle(node).color),
        inherited: channels(getComputedStyle(node.parentElement).color),
        background: backgroundOf(node),
      })),
    );
  }, fields);
}

async function noteRendering(note) {
  return note.evaluate(element => ({
    markup: element.outerHTML,
    colors: [element, ...element.querySelectorAll('*')].map(node => {
      const style = getComputedStyle(node);
      return [style.color, style.backgroundColor, style.borderTopColor, style.textDecorationColor, style.fill, style.stroke];
    }),
  }));
}

function testContrast(samples, word, minima) {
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
}

async function applyPageTheme(page, colors) {
  const applied = await page.evaluate(colors => {
    if (colors) {
      const {background, foreground} = colors;
      const style = document.createElement('style');
      style.id = 'epub-note-test-theme';
      style.textContent = `:root, body { background-color: ${background} !important; color: ${foreground} !important; }`;
      document.head.append(style);
    }
    return {
      viewport: {width: innerWidth, height: innerHeight},
      theme: Boolean(document.getElementById('epub-note-test-theme')),
      colors: [document.documentElement, document.body].map(node => {
        const {backgroundColor, color} = getComputedStyle(node);
        return [backgroundColor, color];
      }),
    };
  }, colors);
  assert.deepEqual(applied.viewport, viewport, 'word note viewport setup');
  assert.equal(applied.theme, Boolean(colors), 'word note page theme setup');
  if (colors) {
    const pair = [cssRgb(colors.background), cssRgb(colors.foreground)];
    assert.deepEqual(applied.colors, [pair, pair], 'word note page colors setup');
  }
}

// Model the reader's injection, without editing the publisher's XHTML or
// stylesheet. These rules follow Thorium's styles.ts and ReadiumCSS-after.css.
async function applyReaderTheme(page, id, theme) {
  const applied = await page.evaluate(({id, theme}) => {
    const root = document.documentElement;
    if (theme.identified !== false) root.setAttribute('data-readiumcss', 'yes');
    if (theme.appearance) root.style.setProperty('--USER__appearance', `readium-${theme.appearance}-on`);
    if (theme.background) root.style.setProperty('--RS__backgroundColor', theme.background);
    if (theme.text) root.style.setProperty('--RS__textColor', theme.text);
    if (theme.userBackground) root.style.setProperty('--USER__backgroundColor', theme.userBackground);
    if (theme.userText) root.style.setProperty('--USER__textColor', theme.userText);
    const style = document.createElement('style');
    style.textContent = `
      :root dialog#r2-popup-dialog[open] { background: white !important; display: block; width: 90%; }
      :root[style*="readium-night-on"] dialog#r2-popup-dialog { background: #333333 !important; }
      :root[style*="readium-sepia-on"] dialog#r2-popup-dialog { background: var(--RS__backgroundColor) !important; }
      :root[style*="--USER__backgroundColor"] dialog#r2-popup-dialog { background: var(--USER__backgroundColor) !important; }
      :root[style*="readium-night-on"], :root[style*="readium-sepia-on"] { color: var(--RS__textColor); }
      :root[style*="--USER__textColor"] { color: var(--USER__textColor) !important; }
      :root[style*="readium-night-on"] *:not(a), :root[style*="readium-sepia-on"] *:not(a) { color: inherit !important; }
      .r2-footnote-container { padding: 0.3em; }
    `;
    document.head.append(style);
    const dialog = document.createElement('dialog');
    dialog.id = 'r2-popup-dialog';
    const popup = document.createElement('div');
    popup.className = 'r2-footnote-container';
    popup.innerHTML = document.getElementById(id).innerHTML;
    dialog.append(popup);
    document.body.append(dialog);
    dialog.showModal();
    const probe = document.createElement('span');
    probe.style.color = 'rgb(1, 2, 3)';
    popup.append(probe);
    const rootStyle = getComputedStyle(root);
    const dialogStyle = getComputedStyle(dialog);
    const state = {
      marker: root.getAttribute('data-readiumcss'),
      variables: ['--USER__appearance', '--RS__backgroundColor', '--RS__textColor',
        '--USER__backgroundColor', '--USER__textColor'].map(name => rootStyle.getPropertyValue(name).trim()),
      modal: dialog.matches(':modal'),
      display: dialogStyle.display,
      width: dialogStyle.width,
      background: dialogStyle.backgroundColor,
      probeColor: getComputedStyle(probe).color,
    };
    probe.remove();
    return state;
  }, {id, theme});
  const reset = theme.appearance === 'night' || theme.appearance === 'sepia';
  assert.deepEqual(applied, {
    marker: theme.identified === false ? null : 'yes',
    variables: [theme.appearance ? `readium-${theme.appearance}-on` : '',
      theme.background ?? '', theme.text ?? '', theme.userBackground ?? '', theme.userText ?? ''],
    modal: true,
    display: 'block',
    width: `${viewport.width * 0.9}px`,
    background: cssRgb(theme.popup),
    probeColor: reset ? cssRgb(theme.userText ?? (theme.text === 'black' ? '#000000' : theme.text)) : 'rgb(1, 2, 3)',
  }, `Readium popup setup ${JSON.stringify(theme)}`);
}

async function applyCalibreTheme(page, theme) {
  const applied = await page.evaluate(theme => {
    const root = document.documentElement;
    if (theme.palette !== false) {
      root.style.setProperty('--calibre-viewer-background-color', theme.popup);
      root.style.setProperty('--calibre-viewer-foreground-color', theme.text);
    }
    document.body.classList.add('calibre-footnote-container');
    const style = document.createElement('style');
    // Calibre paints the popup behind a transparent iframe. Simulate that
    // outer surface on the root while keeping the book's own styles intact.
    style.textContent = `
      :root { background-color: ${theme.popup} !important; }
      body { background-color: transparent !important; color: ${theme.text}; }
      ${theme.override ? `body * { color: ${theme.text} !important; }` : ''}
    `;
    document.head.append(style);
    const probe = document.createElement('span');
    probe.style.color = 'rgb(1, 2, 3)';
    document.body.append(probe);
    const rootStyle = getComputedStyle(root);
    const bodyStyle = getComputedStyle(document.body);
    const state = {
      container: document.body.classList.contains('calibre-footnote-container'),
      variables: ['--calibre-viewer-background-color', '--calibre-viewer-foreground-color']
        .map(name => rootStyle.getPropertyValue(name).trim()),
      background: rootStyle.backgroundColor,
      bodyBackground: bodyStyle.backgroundColor,
      color: bodyStyle.color,
      probeColor: getComputedStyle(probe).color,
    };
    probe.remove();
    return state;
  }, theme);
  assert.deepEqual(applied, {
    container: true,
    variables: theme.palette === false ? ['', ''] : [theme.popup, theme.text],
    background: cssRgb(theme.popup),
    bodyBackground: 'rgba(0, 0, 0, 0)',
    color: cssRgb(theme.text),
    probeColor: theme.override ? cssRgb(theme.text) : 'rgb(1, 2, 3)',
  }, `Calibre popup setup ${JSON.stringify(theme)}`);
}

function rgb(hex) {
  return hex.slice(1).replace(/^(.)(.)(.)$/, '$1$1$2$2$3$3')
    .match(/[a-f\d]{2}/gi).map(channel => parseInt(channel, 16));
}

function cssRgb(hex) {
  return `rgb(${rgb(hex).join(', ')})`;
}

async function setScheme(page, scheme) {
  await page.emulateMedia({colorScheme: scheme});
  assert(await page.evaluate(scheme => matchMedia(`(prefers-color-scheme: ${scheme})`).matches, scheme),
    `word note system preference setup: ${scheme}`);
}

async function testReaderTheme(popup, theme, label, minima) {
  const rendered = await noteColors(popup);
  assert(rendered.some(sample => sample.field === 'word class'), label);
  assert(rendered.some(sample => sample.field === 'glossary link'), label);
  for (const {field, foreground, background, inherited} of rendered) {
    assert.deepEqual(background, rgb(theme.popup), `${label} popup background`);
    if (field.endsWith('link')) continue;
    const expected = theme.colors ? rgb(theme.colors[field === 'word class' ? 0 : 1]) : inherited;
    assert.deepEqual(foreground, expected, `${label} ${field}`);
    const ratio = contrast(foreground, background);
    assert(ratio >= 4.5, `${label} ${field} has ${ratio.toFixed(2)}:1 contrast`);
    const key = `${label.split(',')[0]} ${field}`;
    minima.set(key, Math.min(minima.get(key) ?? Infinity, ratio));
  }
}

async function assertInherited(note, label) {
  for (const {field, foreground, inherited} of await noteColors(note)) {
    if (field.endsWith('link')) continue;
    assert.deepEqual(foreground, inherited, `${label} inline ${field}`);
  }
}

async function run() {
  if (output) await mkdir(output, {recursive: true});
  const browser = await webkit.launch();
  const minima = new Map();
  const readerMinima = new Map();
  let baselineMatches = 0;
  try {
    const context = await browser.newContext({javaScriptEnabled: false, viewport});
    const page = await context.newPage();
    const oldPage = baseline ? await context.newPage() : null;
    for (const [word, file] of Object.entries(samples)) {
      const id = `word-card-valsi-${word}`;
      await page.goto(pathToFileURL(resolve(unpacked, file)).href);
      if (oldPage) await oldPage.goto(pathToFileURL(resolve(baseline, file)).href);
      const note = page.locator(`#${id}`);
      for (const [theme, colors] of Object.entries(themes)) {
        await applyPageTheme(page, colors);
        if (oldPage) await applyPageTheme(oldPage, colors);
        for (const scheme of ['light', 'dark']) {
          await setScheme(page, scheme);
          console.log(`${word}, ${theme} page, ${scheme} system preference`);
          testContrast(await noteColors(note), word, minima);
          if (oldPage) {
            await setScheme(oldPage, scheme);
            assert.deepEqual(await noteRendering(note), await noteRendering(oldPage.locator(`#${id}`)),
              `${word}, ${theme}, ${scheme} differs from round 4 without a hook`);
            baselineMatches += 1;
          }
          if (output && ((theme === 'packaged' && scheme === 'dark') ||
                         (theme === 'night' && scheme === 'light'))) {
            await note.screenshot({path: join(output, `${word}-${theme}-system-${scheme}.png`)});
          }
        }
        if (colors) {
          await page.evaluate(() => document.getElementById('epub-note-test-theme').remove());
          if (oldPage) await oldPage.evaluate(() => document.getElementById('epub-note-test-theme').remove());
        }
      }
      for (const [themeName, theme] of Object.entries(readerThemes)) {
        await page.goto(pathToFileURL(resolve(unpacked, file)).href);
        await applyReaderTheme(page, id, theme);
        const popup = page.locator('.r2-footnote-container');
        for (const scheme of ['light', 'dark']) {
          await setScheme(page, scheme);
          const label = `Readium ${themeName}, ${word}, ${scheme} system preference`;
          await testReaderTheme(popup, theme, label, readerMinima);
          await assertInherited(note, label);
          if (output && theme.colors && scheme === (themeName === 'night' ? 'light' : 'dark')) {
            await popup.screenshot({path: join(output, `${word}-readium-${themeName}-system-${scheme}.png`)});
          }
          console.log(`${label}: passed`);
        }
      }
      for (const [themeName, theme] of Object.entries(calibreThemes)) {
        await page.goto(pathToFileURL(resolve(unpacked, file)).href);
        await applyCalibreTheme(page, theme);
        for (const scheme of ['light', 'dark']) {
          await setScheme(page, scheme);
          const label = `Calibre ${themeName}, ${word}, ${scheme} system preference`;
          await testReaderTheme(note, theme, label, readerMinima);
          if (output && theme.colors && scheme === (themeName === 'black' || themeName === 'sepia-dark' ? 'light' : 'dark')) {
            await note.screenshot({path: join(output, `${word}-calibre-${themeName}-system-${scheme}.png`)});
          }
          await page.evaluate(() => document.body.classList.remove('calibre-footnote-container'));
          await assertInherited(note, label);
          await page.evaluate(() => document.body.classList.add('calibre-footnote-container'));
          console.log(`${label}: passed`);
        }
      }
    }
  } finally {
    await browser.close();
  }

  for (const field of Object.keys(fields)) {
    assert(minima.has(field), `No sample for ${field}`);
    console.log(`Minimum ${field} contrast: ${minima.get(field).toFixed(2)}:1`);
  }
  if (baseline) console.log(`No-hook cases matching round 4: ${baselineMatches}`);
  for (const [field, minimum] of readerMinima) {
    console.log(`Minimum ${field} contrast: ${minimum.toFixed(2)}:1`);
  }
}

run().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
