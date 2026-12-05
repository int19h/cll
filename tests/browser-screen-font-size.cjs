const assert = require('node:assert/strict');
const {chromium} = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

async function checkStyles(page) {
  const violations = await page.evaluate(() => {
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
  assert.deepEqual(violations, [], violations.join('\n'));
}

async function main() {
  const [url] = process.argv.slice(2);
  assert.ok(url, 'Pass the URL of a built HTML page');
  const browser = await chromium.launch();
  try {
    const context = await browser.newContext();
    const page = await context.newPage();
    await page.goto(url);
    await checkStyles(page);

    const cdp = await context.newCDPSession(page);
    for (const fontSize of [16, 20]) {
      await cdp.send('Page.setFontSizes', {fontSizes: {standard: fontSize}});
      for (const width of [1280, 1920, 3600]) {
        await page.setViewportSize({width, height: 900});
        const sizes = await page.evaluate(() =>
          [document.documentElement, document.body].map(node => getComputedStyle(node).fontSize));
        assert.deepEqual(sizes, [`${fontSize}px`, `${fontSize}px`],
          `Expected the ${fontSize}px browser default at viewport width ${width}px`);
      }
    }
    console.log('Screen font sizes follow the 16px and 20px browser defaults at 1280px, 1920px and 3600px');
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
