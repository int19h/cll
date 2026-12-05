const assert = require('node:assert/strict');
const {chromium} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');
const {readFontRules} = require('./screen-font-size-rules.cjs');

const referenceWidth = 900;
const phoneWidth = 390;
const widths = [referenceWidth, 1280, 1920, 3600, phoneWidth];
const readerSizes = [16, 20];
const tolerance = 0.02;
const requiredSelectors = [
  'p', '.interlinear-gloss-example span.comment', '.varname', 'table.cmavo-list td',
  '.glossary dt', '.indexdiv dt', '.book > .titlepage h1.title',
  '.navheader a', '.back-to-info-link a', '.hangul', 'code.filename',
  'button.tutci', '.word-card-headword', '.word-card-more[aria-expanded="true"]',
  '.theme-switch button[aria-pressed="true"]',
];

function readSizes({scope, rules, requiredSelectors}) {
  const root = scope === 'html' ? document.body : document.querySelector(scope);
  const nodes = [root, ...root.querySelectorAll('*')];
  if (scope === 'html') nodes.unshift(document.documentElement);
  const samples = [];
  const measured = new Map();
  function add(node, index, pseudo, style, visible, clipped = false) {
    const classes = Array.from(node.classList, name => `.${name}`).join('');
    const label = node.localName + (node.id ? `#${node.id}` : '') + classes + pseudo;
    samples.push([`${index}${pseudo}`, {
      label, visible, clipped, size: parseFloat(style.fontSize),
      compactTitle: Boolean(node.closest('.book > .titlepage .title')),
    }]);
    if (visible) {
      if (!measured.has(node)) measured.set(node, new Set());
      measured.get(node).add(pseudo);
    }
  }

  for (const [index, node] of nodes.entries()) {
    // Text past the collapsed excerpt is tested in the expanded card state.
    const excerpt = node.closest('.word-card-clamped');
    const clipped = excerpt && node !== excerpt && !Array.from(node.getClientRects()).some(rect => {
      const bounds = excerpt.getBoundingClientRect();
      return rect.height > 0 && rect.bottom > bounds.top && rect.top < bounds.bottom;
    });
    const visible = node.checkVisibility({visibilityProperty: true, opacityProperty: true}) &&
      node.getClientRects().length > 0 && !clipped;
    add(node, index, '', getComputedStyle(node), visible, clipped);
    if (!visible) continue;
    for (const pseudo of ['::before', '::after']) {
      const style = getComputedStyle(node, pseudo);
      const content = style.content;
      if (content === 'none' || content === 'normal' || /^(?:""|'')(?:\s*\/.*)?$/.test(content)) continue;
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
      if (!sample?.visible || before?.clipped || after?.clipped || phone && sample.compactTitle) continue;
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
    compare(readings.get(`16/${width}`), readings.get(`20/${width}`), 20 / 16,
      `at ${width}px with a 16px → 20px reader default`);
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
  const response = await page.goto(url, {waitUntil: 'domcontentloaded'});
  assert(response?.ok(), `Could not load ${url} (HTTP ${response?.status()})`);
  await page.evaluate(() => document.fonts.ready);
  const {bookCssLoaded, rules, declarations} = await page.evaluate(readFontRules);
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
        const dark = page.getByRole('button', {name: 'Dark', exact: true});
        await page.emulateMedia({colorScheme: 'dark'});
        await dark.press('Enter');
        await page.getByRole('button', {name: 'Dark', pressed: true}).waitFor();
        await sample('dark theme', size, width);
        await page.emulateMedia({colorScheme: 'light'});
        await page.getByRole('button', {name: 'Automatic', exact: true}).press('Enter');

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
        await card.getByRole('button', {name: 'Show all notes'}).press('Enter');
        await card.getByRole('button', {name: 'Show fewer notes'}).waitFor();
        await sample('word card with expanded notes', size, width, '#cll-word-card');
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
