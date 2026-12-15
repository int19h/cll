const assert = require('node:assert/strict');
const {chromium} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
const {readFontRules} = require('./screen-font-size-rules.cjs');
const {themeControls, chooseTheme} = require('./reading-theme-controls.cjs');

const referenceWidth = 900;
const phoneWidth = 390;
const widths = [referenceWidth, 1280, 1920, 3600, phoneWidth];
const readerSizes = [16, 20];
const tolerance = 0.02;
const requiredSelectors = [
  'p', '.interlinear-gloss-example span.comment', '.varname', 'table.cmavo-list td',
  '.glossary dt', '.indexdiv dt', '.book > .titlepage h1.title',
  '#reading-bar a', '.reading-title', '.hangul', 'code.filename',
  'button.tutci', '.word-card > p',
];

function readSizes({scope, rules, requiredSelectors}) {
  const root = scope === 'html' ? document.body : document.querySelector(scope);
  const nodes = [root, ...root.querySelectorAll('*')];
  if (scope === 'html') nodes.unshift(document.documentElement);
  const samples = [];
  const measured = new Map();
  function add(node, index, pseudo, style, visible) {
    const classes = Array.from(node.classList, name => `.${name}`).join('');
    const label = node.localName + (node.id ? `#${node.id}` : '') + classes + pseudo;
    samples.push([`${index}${pseudo}`, {
      label, visible, size: parseFloat(style.fontSize),
      compactTitle: Boolean(node.closest('.book > .titlepage .title')),
    }]);
    if (visible) {
      if (!measured.has(node)) measured.set(node, new Set());
      measured.get(node).add(pseudo);
    }
  }

  for (const [index, node] of nodes.entries()) {

    const visible = node.checkVisibility({visibilityProperty: true, opacityProperty: true}) &&
      node.getClientRects().length > 0;
    add(node, index, '', getComputedStyle(node), visible);
    if (!visible) continue;
    for (const pseudo of ['::before', '::after']) {
      const style = getComputedStyle(node, pseudo);
      const content = style.content;
      // Generated content with no glyph, such as the zero-width break point
      // of a large text size (issue #479), has no text size to compare.
      if (content === 'none' || content === 'normal' || /^(?:"[\s\u200B]*"|'[\s\u200B]*')(?:\s*\/.*)?$/.test(content)) continue;
      if (style.display !== 'none' && style.visibility === 'visible' && Number(style.opacity) > 0) {
        add(node, index, pseudo, style, true);
      }
    }
  }

  const matched = rules.filter(({target, pseudo, queries, features}) =>
    queries.every(query => matchMedia(query).matches) && features.every(condition => CSS.supports(condition)) &&
    Array.from(document.querySelectorAll(target)).some(node => measured.get(node)?.has(pseudo)));
  const selectors = requiredSelectors.filter(selector =>
    Array.from(document.querySelectorAll(selector)).some(node => measured.get(node)?.has('')));
  return {samples, rules: matched.map(rule => rule.label), selectors};
}

function compareSizes(readings) {
  const failures = new Map();
  function compare(from, to, ratio, description, phone = false) {
    const keys = new Set([...from.keys(), ...to.keys()]);
    for (const key of keys) {
      const before = from.get(key);
      const after = to.get(key);
      const sample = before?.visible ? before : after;
      if (!sample?.visible || phone && sample.compactTitle) continue;
      // A generated glyph can exist at only one width. At that width it still
      // needs to exist and scale at both reader defaults.
      if (ratio === 1 && (!before || !after)) continue;
      if (before && after && before.label !== after.label) {
        failures.set(sample.label, `${description}: expected the same sample, saw ${before.label} and ${after.label}`);
        continue;
      }
      const expected = before?.size * ratio;
      const actual = after?.size;
      if (!Number.isFinite(actual) || !Number.isFinite(expected) || Math.abs(actual - expected) > tolerance) {
        if (!failures.has(sample.label)) {
          failures.set(sample.label, `${sample.label} ${description}: ${before?.size}px → ${actual}px (expected ${expected}px)`);
        }
      }
    }
  }
  for (const width of widths) {
    // At the phone width, a 20px default is a large text size, and the title
    // page heading shrinks to fit the column.
    compare(readings.get(`16/${width}`), readings.get(`20/${width}`), 20 / 16,
      `at ${width}px with a 16px → 20px reader default`, width === phoneWidth);
  }
  for (const readerSize of readerSizes) {
    for (const width of widths.slice(1)) {
      compare(readings.get(`${readerSize}/${referenceWidth}`), readings.get(`${readerSize}/${width}`), 1,
        `at ${referenceWidth}px → ${width}px with a ${readerSize}px reader default`, width === phoneWidth);
    }
  }
  return failures;
}

async function measurePage(page, cdp, url, coverage) {
  // The controller enables cards after the window load event and fonts.
  const response = await page.goto(url, {waitUntil: 'load'});
  assert(response?.ok(), `Could not load ${url} (HTTP ${response?.status()})`);
  await page.evaluate(() => document.fonts.ready);
  const {bookCssLoaded, rules: allRules, declarations} = await page.evaluate(readFontRules);
  // The auxiliary chapter-only build still uses the old switch.
  const rules = allRules.filter(rule => !rule.target.startsWith('.theme-switch'));
  assert(bookCssLoaded, `${url} did not load final.css`);
  for (const {label} of rules) coverage.rules.add(label);
  for (const declaration of declarations) coverage.declarations.add(declaration);

  const hasWordCardFixture = new URL(url).pathname.endsWith('/chapter-word-card-test.html');
  if (hasWordCardFixture) await page.locator('button.tutci').first().waitFor();
  const states = new Map();
  const defaults = [];
  async function sample(state, size, width, scope = 'html') {
    // Opening a card can load the math font for the first time.
    await page.evaluate(() => document.fonts.ready);
    const result = await page.evaluate(readSizes, {scope, rules, requiredSelectors});
    for (const selector of result.selectors) coverage.selectors.add(selector);
    for (const rule of result.rules) coverage.measuredRules.add(rule);
    if (!states.has(state)) states.set(state, new Map());
    states.get(state).set(`${size}/${width}`, new Map(result.samples));
    if (state === 'page') {
      for (const [key, item] of result.samples) {
        if (!key.includes(':') && ['html', 'body'].includes(item.label.split(/[.#]/)[0]) && item.size !== size) {
          defaults.push(`${item.label} at ${width}px with ${size}px reader default: ${item.size}px`);
        }
      }
    }
  }

  for (const size of readerSizes) {
    await cdp.send('Page.setFontSizes', {fontSizes: {standard: size}});
    for (const width of widths) {
      await page.setViewportSize({width, height: 900});
      await sample('page', size, width);
      if (hasWordCardFixture) {
        await page.emulateMedia({colorScheme: 'dark'});
        await chooseTheme(page, 'Dark');
        const {toggle, menu} = themeControls(page);
        await toggle.click();
        await sample('dark theme', size, width);
        await page.emulateMedia({colorScheme: 'light'});
        await menu.getByRole('button', {name: 'Automatic', exact: true}).click();
        await page.getByRole('button', {name: 'Table of contents', exact: true}).click();
        await sample('contents', size, width);
        await page.keyboard.press('Escape');
        const widthToggle = page.getByRole('button', {name: 'Text width', exact: true});
        if (await widthToggle.isVisible()) {
          await widthToggle.click();
          await sample('text width', size, width);
          await page.keyboard.press('Escape');
        } else {
          // At 40em or less the control is hidden: nothing to compare.
          if (!states.has('text width')) states.set('text width', new Map());
          states.get('text width').set(`${size}/${width}`, new Map());
        }

        // The app computes the card's inline size when it opens. Reopen it
        // at each setting so that we measure what the reader would see.
        await page.keyboard.press('Shift');
        await page.locator('a.glossterm[href$="#valsi-klama"]').first().evaluate(link => {
          link.blur();
          link.focus({preventScroll: true});
        });
        const card = page.getByRole('dialog', {name: 'klama: glossary entry'});
        await card.waitFor();
        await sample('word card', size, width, '#cll-word-card');
        await page.keyboard.press('Escape');
        await card.waitFor({state: 'detached'});
      }
    }
  }

  const problems = [];
  for (const [state, readings] of states) {
    const differences = compareSizes(readings);
    if (differences.size) {
      problems.push(`${url} (${state}): ${differences.size} computed size mismatches\n${[...differences.values()].slice(0, 16).join('\n')}`);
    } else {
      console.log(`${new URL(url).pathname} (${state}): computed sizes passed`);
    }
  }
  if (defaults.length) problems.push(`${url}: expected the browser default on html and body\n${defaults.join('\n')}`);
  return problems;
}

async function main() {
  const urls = process.argv.slice(2);
  assert.ok(urls.length, 'Pass URLs of built HTML pages that cover the required text styles');
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({serviceWorkers: 'block', colorScheme: 'light'});
    // Let the real audio script load one recording and add its control.
    // Skip unrelated audio requests to keep the sampled state repeatable.
    await context.route('**/assets/media/{vreji,examples}/**', route =>
      new URL(route.request().url()).pathname.endsWith('/vreji/bapli.mp3')
        ? route.continue() : route.fulfill({status: 404}));
    const page = await context.newPage();
    const cdp = await context.newCDPSession(page);
    const coverage = {rules: new Set(), measuredRules: new Set(), selectors: new Set(), declarations: new Set()};
    const problems = [];
    for (const url of urls) problems.push(...await measurePage(page, cdp, url, coverage));
    const missing = requiredSelectors.filter(selector => !coverage.selectors.has(selector));
    const uncovered = [...coverage.rules].filter(rule => !coverage.measuredRules.has(rule));
    if (missing.length) problems.push('Missing visible typography samples:\n' + missing.join('\n'));
    if (uncovered.length) problems.push('Font-sizing rules without a measured match:\n' + uncovered.join('\n'));
    if (coverage.declarations.size) problems.push([...coverage.declarations].join('\n'));
    assert.equal(problems.length, 0, problems.join('\n\n'));
    console.log(`Measured all ${coverage.rules.size} font-sizing selectors and their visible text states`);
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
