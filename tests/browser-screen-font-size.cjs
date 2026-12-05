const assert = require('node:assert/strict');
const {chromium} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const referenceWidth = 900;
const phoneWidth = 390;
const widths = [referenceWidth, 1280, 1920, 3600, phoneWidth];
const readerSizes = [16, 20];
const tolerance = 0.02;
const requiredSelectors = [
  'p', '.interlinear-gloss-example span.comment', '.varname', 'table.cmavo-list td',
  '.glossary dt', '.indexdiv dt', '.book > .titlepage h1.title',
  '.navheader a', '.back-to-info-link a',
];

async function declarationViolations(page) {
  return page.evaluate(() => {
    const violations = [];
    const fixedSize = /(?:\d|\.)(?:px|pt)\b/i;
    const viewportWidth = /\bwidth\b/i;
    const printOnly = media => media.split(',').every(query => /^\s*(?:only\s+)?print\b/i.test(query));

    function checkRules(rules, widths = []) {
      for (const rule of rules) {
        if (rule.type === CSSRule.PAGE_RULE || rule.media && printOnly(rule.media.mediaText)) continue;
        const media = rule.media?.mediaText;
        const nextWidths = media && viewportWidth.test(media) ? [...widths, media] : widths;
        if (rule.style && rule.selectorText) {
          const size = rule.style.fontSize;
          const font = rule.style.getPropertyValue('font');
          // CSSOM expands the font shorthand, except when it contains var().
          if (fixedSize.test(size || font)) {
            violations.push(`${rule.selectorText} uses a fixed font size (${size || font})`);
          }
          // The existing compact title page keeps a smaller, relative heading on phones.
          const compactTitle = nextWidths.length === 1 &&
            nextWidths[0] === 'screen and (max-width: 512px)' &&
            rule.selectorText === '.book > .titlepage .title' && size;
          if (nextWidths.length && (size || font) && !compactTitle) {
            violations.push(`${rule.selectorText} sets a font size at ${nextWidths.join(' / ')}`);
          }
        }
        if (rule.cssRules) checkRules(rule.cssRules, nextWidths);
        if (rule.styleSheet) checkRules(rule.styleSheet.cssRules, nextWidths);
      }
    }

    for (const sheet of document.styleSheets) {
      if (!printOnly(sheet.media.mediaText)) {
        const widths = viewportWidth.test(sheet.media.mediaText) ? [sheet.media.mediaText] : [];
        checkRules(sheet.cssRules, widths);
      }
    }
    for (const element of document.querySelectorAll('[style]')) {
      const size = element.style.fontSize || element.style.getPropertyValue('font');
      if (fixedSize.test(size)) violations.push(`${element.localName} uses a fixed inline font size (${size})`);
    }
    return violations;
  });
}

async function checkComputedSizes(page, cdp, url, coverage) {
  const response = await page.goto(url, {waitUntil: 'domcontentloaded'});
  assert(response?.ok(), `Could not load ${url} (HTTP ${response?.status()})`);
  await page.evaluate(() => document.fonts.ready);
  assert(await page.evaluate(() => Array.from(document.styleSheets).some(sheet =>
    sheet.href && new URL(sheet.href).pathname.endsWith('/final.css') && sheet.cssRules.length)),
  `${url} did not load final.css`);

  // Keep the same DOM nodes when changing settings, including text below the fold.
  const elements = await page.evaluateHandle(() => Array.from(document.querySelectorAll('html, body, body *')));
  try {
    const samples = await elements.evaluate(nodes => nodes.map(node => {
      const classes = Array.from(node.classList, name => `.${name}`).join('');
      return {
        label: node.localName + (node.id ? `#${node.id}` : '') + classes,
        compactTitle: Boolean(node.closest('.book > .titlepage .title')),
      };
    }));
    const readings = new Map();
    for (const readerSize of readerSizes) {
      await cdp.send('Page.setFontSizes', {fontSizes: {standard: readerSize}});
      for (const width of widths) {
        await page.setViewportSize({width, height: 900});
        const snapshot = await elements.evaluate(nodes => nodes.map(node => ({
          size: parseFloat(getComputedStyle(node).fontSize),
          visible: node.checkVisibility({visibilityProperty: true, opacityProperty: true}) &&
            node.getClientRects().length > 0,
        })));
        readings.set(`${readerSize}/${width}`, snapshot);
      }
    }

    const snapshots = [...readings.values()];
    const visible = samples.map((_, index) => snapshots.some(snapshot => snapshot[index].visible));
    const mismatches = [];
    function compare(index, from, to, ratio, description) {
      const actual = to[index].size;
      const expected = from[index].size * ratio;
      if (!Number.isFinite(actual) || !Number.isFinite(expected) || Math.abs(actual - expected) > tolerance) {
        mismatches.push(`${samples[index].label} ${description}: ${from[index].size}px → ${actual}px (expected ${expected}px)`);
      }
    }
    for (let index = 0; index < samples.length; index++) {
      if (!visible[index]) continue;
      for (const width of widths) {
        compare(index, readings.get(`16/${width}`), readings.get(`20/${width}`), 20 / 16,
          `at ${width}px with a 16px → 20px reader default`);
      }
      for (const readerSize of readerSizes) {
        for (const width of widths.slice(1)) {
          // The smaller phone title still has to scale with the reader default.
          if (width === phoneWidth && samples[index].compactTitle) continue;
          compare(index, readings.get(`${readerSize}/${referenceWidth}`),
            readings.get(`${readerSize}/${width}`), 1,
            `at ${referenceWidth}px → ${width}px with a ${readerSize}px reader default`);
        }
      }
    }
    for (const [settings, snapshot] of readings) {
      const readerSize = Number(settings.split('/')[0]);
      // The ordered list starts with html and body.
      for (const index of [0, 1]) {
        if (snapshot[index].size !== readerSize) {
          mismatches.push(`${samples[index].label} at reader default/viewport ${settings}: ${snapshot[index].size}px (expected ${readerSize}px)`);
        }
      }
    }
    assert.equal(mismatches.length, 0, `${url} has ${mismatches.length} computed size mismatches\n${mismatches.slice(0, 16).join('\n')}`);

    const selectors = await elements.evaluate((nodes, {visible, requiredSelectors}) =>
      requiredSelectors.filter(selector => nodes.some((node, index) => visible[index] && node.matches(selector))),
    {visible, requiredSelectors});
    for (const selector of selectors) coverage.add(selector);
    console.log(`${new URL(url).pathname}: checked the computed font size of ${visible.filter(Boolean).length} visible elements`);
  } finally {
    await elements.dispose();
  }
}

async function main() {
  const urls = process.argv.slice(2);
  assert.ok(urls.length, 'Pass URLs of built HTML pages that cover the required text styles');
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext({serviceWorkers: 'block'});
    // Audio probes add controls asynchronously and can leave large pages loading.
    await context.route('**/assets/scripts/sance.js', route => route.fulfill({body: '', contentType: 'text/javascript'}));
    const page = await context.newPage();
    const cdp = await context.newCDPSession(page);
    const coverage = new Set();
    const declarations = new Set();
    for (const url of urls) {
      await checkComputedSizes(page, cdp, url, coverage);
      for (const violation of await declarationViolations(page)) declarations.add(violation);
    }
    const missing = requiredSelectors.filter(selector => !coverage.has(selector));
    assert.deepEqual(missing, [], 'Missing visible typography samples');
    assert.equal(declarations.size, 0, [...declarations].join('\n'));
    console.log('Visible text scales with the reader default and keeps its size across widths except for the compact title');
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
