// Render the EPUB's unmodified pages with the styles a reader would inject.
const assert = require('node:assert/strict');
const {mkdir, readFile} = require('node:fs/promises');
const {join, resolve} = require('node:path');
const {pathToFileURL} = require('node:url');
const {chromium, webkit} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [, , publication, output, fixture, engine = 'webkit'] = process.argv;
const browserType = {chromium, webkit}[engine];
const viewport = {width: 900, height: 1000};
if (!publication || !output || !browserType) {
  console.error('Usage: node tests/browser-epub-diagrams.cjs EPUB-DIR SCREENSHOT-DIR [FIXTURE-CHAPTER.html [chromium|webkit]]');
  process.exit(2);
}

const samples = {
  dense: ['chapter-lujvo.html', 'chapter-lujvo.png'],
  sparse: ['chapter-tour.html', 'chapter-2-diagram.svg.png'],
};

const themes = {
  white: {background: '#ffffff'},
  sepia: {background: '#faf4e8'},
  gray: {background: '#47474a'},
  night: {background: '#121212'},
  'readium-sepia': {background: '#faf4e8', appearance: 'sepia'},
  'readium-night': {background: '#121212', appearance: 'night', inverted: true},
  'readium-contrast-black': {background: '#000000', appearance: 'night', inverted: true},
  'readium-contrast-blue': {background: '#181842', appearance: 'night', inverted: true},
  'readium-other-night': {background: '#47474a', appearance: 'night'},
  'readium-custom-background': {background: '#faf4e8', appearance: 'night', custom: true},
  'calibre-night': {background: '#39322B', calibre: true},
  'apple-night': {background: '#1b1b1d', apple: true},
};

async function setTheme(page, theme) {
  const applied = await page.evaluate(({background, appearance, custom, calibre, apple}) => {
    const root = document.documentElement;
    if (appearance) {
      root.setAttribute('data-readiumcss', 'yes');
      root.style.setProperty('--USER__appearance', `readium-${appearance}-on`);
      root.style.setProperty('--RS__backgroundColor', custom ? '#121212' : background);
      if (custom) root.style.setProperty('--USER__backgroundColor', background);
    }
    if (calibre) {
      root.classList.add('is-calibre-viewer');
      root.style.setProperty('--calibre-viewer-background-color', background);
      document.body.classList.add('calibre-viewer-dark-colors');
    }
    if (apple) root.id = 'test-clear-background-color';
    // Model the reader clearing background-color at a higher priority
    // than the book. The page itself is still painted by the reader.
    const style = document.createElement('style');
    style.textContent = `
      :root { background-color: ${background} !important; }
      :root body { background-color: transparent !important; }
      :root#test-clear-background-color * {
        background-color: transparent !important;
      }
      :root[style*="readium-night-on"] *:not(a),
      :root[style*="readium-sepia-on"] *:not(a),
      :root[style*="--USER__backgroundColor"] * {
        background-color: transparent !important;
      }
      :root[style*="readium-sepia-on"] img { mix-blend-mode: multiply; }
      body.calibre-viewer-dark-colors img { background-color: transparent !important; }
    `;
    document.head.append(style);
    // Probe the reader rule on an image outside the publisher's diagram rules.
    const probe = document.createElement('img');
    probe.hidden = true;
    probe.style.backgroundColor = 'rgb(1, 2, 3)';
    document.body.append(probe);
    const documentStyle = getComputedStyle(root);
    const probeStyle = getComputedStyle(probe);
    const state = {
      viewport: {width: innerWidth, height: innerHeight},
      background: documentStyle.backgroundColor,
      bodyBackground: getComputedStyle(document.body).backgroundColor,
      reader: root.getAttribute('data-readiumcss'),
      appearance: documentStyle.getPropertyValue('--USER__appearance').trim(),
      readerBackground: documentStyle.getPropertyValue('--RS__backgroundColor').trim(),
      userBackground: documentStyle.getPropertyValue('--USER__backgroundColor').trim(),
      calibre: root.classList.contains('is-calibre-viewer'),
      calibreBackground: documentStyle.getPropertyValue('--calibre-viewer-background-color').trim(),
      resetBackground: probeStyle.backgroundColor,
      blend: probeStyle.mixBlendMode,
    };
    probe.remove();
    return state;
  }, theme);
  const {background, appearance, custom, calibre, apple} = theme;
  const transparent = 'rgba(0, 0, 0, 0)';
  assert.deepEqual(applied, {
    viewport,
    background: `rgb(${background.match(/[a-f\d]{2}/gi).map(pair => parseInt(pair, 16)).join(', ')})`,
    bodyBackground: transparent,
    reader: appearance ? 'yes' : null,
    appearance: appearance ? `readium-${appearance}-on` : '',
    readerBackground: appearance ? (custom ? '#121212' : background) : '',
    userBackground: custom ? background : '',
    calibre: Boolean(calibre),
    calibreBackground: calibre ? background : '',
    resetBackground: appearance || apple || calibre ? transparent : 'rgb(1, 2, 3)',
    blend: appearance === 'sepia' ? 'multiply' : 'normal',
  }, `diagram reader setup ${JSON.stringify(theme)}`);
}

async function setScheme(page, scheme) {
  await page.emulateMedia({colorScheme: scheme});
  assert(await page.evaluate(scheme => matchMedia(`(prefers-color-scheme: ${scheme})`).matches, scheme),
    `diagram system preference setup: ${scheme}`);
}

function luminance(color) {
  const linear = color.map(channel => channel / 255)
    .map(channel => channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4);
  return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
}

async function screenshotContrast(page, screenshot, background, inverted) {
  const pixels = await page.evaluate(async data => {
    const img = new Image();
    img.src = `data:image/png;base64,${data}`;
    await img.decode();
    const canvas = document.createElement('canvas');
    canvas.width = img.width;
    canvas.height = img.height;
    const context = canvas.getContext('2d');
    context.drawImage(img, 0, 0);
    const {data: rgba} = context.getImageData(0, 0, canvas.width, canvas.height);
    const histogram = new Map();
    for (let offset = 0; offset < rgba.length; offset += 4) {
      const rgb = rgba.slice(offset, offset + 3).join(',');
      histogram.set(rgb, (histogram.get(rgb) || 0) + 1);
    }
    return [...histogram.entries()];
  }, screenshot.toString('base64'));
  const behind = background.match(/[a-f0-9]{2}/gi).map(pair => parseInt(pair, 16));
  const behindLight = luminance(behind);
  const [mostFrequent] = pixels.sort((a, b) => b[1] - a[1]);
  assert.equal(mostFrequent[0], behind.join(','), 'measured backing color');

  // Sample the solid strokes. Intermediate antialiasing pixels are blends
  // with the backing, so even ideal antialiasing approaches 1:1 at edges.
  const ink = pixels.filter(([rgb]) => rgb !== mostFrequent[0])
    .map(([rgb, count]) => [luminance(rgb.split(',').map(Number)), count])
    .sort(([first], [second]) => inverted ? second - first : first - second);
  const sampleSize = ink.reduce((sum, [, count]) => sum + count, 0);
  assert(sampleSize > 100, 'diagram must include ink');
  let seen = 0;
  const [inkLight] = ink.find(([, count]) => {
    seen += count;
    return seen >= sampleSize * 0.1;
  });
  return (Math.max(inkLight, behindLight) + 0.05) / (Math.min(inkLight, behindLight) + 0.05);
}

async function run() {
  await mkdir(output, {recursive: true});
  const url = name => pathToFileURL(resolve(publication, name)).href;
  const browser = await browserType.launch();
  try {
    const page = await browser.newPage({javaScriptEnabled: false, viewport});
    const diagrams = fixture ? {fixture: [fixture, 'chapter-tour.png']} : samples;
    for (const [sample, [chapter, name]] of Object.entries(diagrams)) {
      let minimum = Infinity;
      for (const [label, theme] of Object.entries(themes)) {
        if (fixture && !theme.apple && !theme.inverted) continue;
        await page.goto(url(chapter));
        await setTheme(page, theme);
        const diagram = page.locator(`img.epub-ink-diagram[src="assets/media/${name}"]`);
        for (const scheme of ['light', 'dark']) {
          await setScheme(page, scheme);
          const style = await diagram.evaluate(image => {
            const {backgroundColor, backgroundImage, filter, paddingTop, mixBlendMode} = getComputedStyle(image);
            return {backgroundColor, backgroundImage, filter, paddingTop, mixBlendMode};
          });
          const context = `${sample} ${label}, ${scheme} system preference`;
          assert.equal(style.backgroundColor, theme.inverted || theme.apple ? 'rgba(0, 0, 0, 0)' : 'rgb(255, 255, 255)', context);
          assert.equal(style.backgroundImage, theme.inverted ? 'none' : 'linear-gradient(rgb(255, 255, 255), rgb(255, 255, 255))', context);
          assert.equal(style.filter, theme.inverted ? 'invert(1) sepia(0.15) brightness(0.9)' : 'none', context);
          assert.equal(style.mixBlendMode, 'normal', context);
          assert(parseFloat(style.paddingTop) > 0, context);
          const screenshot = await diagram.screenshot({
            path: scheme === 'dark' ? join(output, `${sample}-${label}.png`) : undefined,
          });
          const ratio = await screenshotContrast(page, screenshot, theme.inverted ? theme.background : '#ffffff', theme.inverted);
          assert(ratio >= 4.5, `${context}: ${ratio.toFixed(2)}:1`);
          minimum = Math.min(minimum, ratio);
          console.log(`${context}: ${ratio.toFixed(2)}:1`);
        }
      }
      console.log(`Minimum ${sample} contrast: ${minimum.toFixed(2)}:1`);
    }

    if (fixture) return;

    // Calibre's browser reader replaces the original PNG URL and clears
    // image backgrounds in dark palettes. It keeps the image's classes.
    const [chapter, name] = samples.sparse;
    const original = await readFile(resolve(publication, 'assets/media', name));
    for (const background of ['gray', 'night']) {
      await page.goto(url(chapter));
      await setTheme(page, {...themes[background], calibre: true});
      const diagram = page.locator('img.epub-predication-diagram');
      const style = () => diagram.evaluate(image => {
        const {backgroundColor, backgroundImage, paddingTop, width, filter} = getComputedStyle(image);
        return {backgroundColor, backgroundImage, paddingTop, width, filter};
      });
      const packaged = await style();
      await diagram.evaluate(async (image, png) => {
        const bytes = Uint8Array.from(atob(png), character => character.charCodeAt(0));
        image.src = URL.createObjectURL(new Blob([bytes], {type: 'image/png'}));
        await image.decode();
      }, original.toString('base64'));
      assert.match(await diagram.getAttribute('src'), /^blob:/);
      for (const scheme of ['light', 'dark']) {
        await setScheme(page, scheme);
        const rewritten = await style();
        assert.deepEqual(rewritten, packaged);
        assert.equal(rewritten.backgroundColor, 'rgb(255, 255, 255)');
        assert(parseFloat(rewritten.paddingTop) > 0);
        assert.equal(rewritten.width, '299.625px');
        assert.equal(rewritten.filter, 'none');
        const screenshot = await diagram.screenshot({
          path: scheme === 'dark' ? join(output, `sparse-calibre-blob-${background}.png`) : undefined,
        });
        const ratio = await screenshotContrast(page, screenshot, '#ffffff', false);
        assert(ratio >= 4.5);
        console.log(`Calibre blob ${background}, ${scheme} system preference: ${ratio.toFixed(2)}:1, ${JSON.stringify(rewritten)}`);
      }
    }

    await page.goto(url('cover.html'));
    const cover = page.locator('img');
    const data = await cover.evaluate(image => {
      const {filter, backgroundColor} = getComputedStyle(image);
      return [image.naturalWidth, image.naturalHeight, image.getAttribute('src'), filter, backgroundColor];
    });
    assert.deepEqual(data, [1920, 3000, 'assets/media/cover.png', 'none', 'rgba(0, 0, 0, 0)']);
    await page.screenshot({path: join(output, 'cover-page.png'), fullPage: true});
  } finally {
    await browser.close();
  }
}

run().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
