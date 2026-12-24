// Changed Zbalermorna text keeps the book's Crisa face and ligatures
// (issue #623). The page mixes the comparison styles from
// scripts/docbook-diff-style.xsl with the new book's .zbalermorna rule.
// Every phrase is the book's span-in-em wrapping; the element that
// holds the text must compute to the same family, size, style and
// ligature setting, unchanged, added and deleted, in the old and the
// new marking. Ordinary changed text keeps ligatures off.
// Usage: node tests/browser-diff-zbalermorna.cjs chromium
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {resolve} = require('node:path');
const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const [engine] = process.argv.slice(2);
assert.equal(engine, 'chromium', 'Usage: node tests/browser-diff-zbalermorna.cjs chromium');

const xsl = readFileSync(resolve(__dirname, '../scripts/docbook-diff-style.xsl'), 'utf8');
const diffCss = xsl.split('<xsl:text>')[1].split('</xsl:text>')[0];
const run = '\uED9A\u25CC\uEDA0';
const oldRun = '\uED9A\uED9A\uEDA0';
const newPhrase = (id, text) =>
  `<span class="foreignphrase zbalermorna"><em class="foreignphrase zbalermorna" id="${id}">${text}</em></span>`;
const oldPhrase = (id, text) =>
  `<span lang="zlm" class="foreignphrase"><em lang="zlm" class="foreignphrase" id="${id}">${text}</em></span>`;

const html = `<style>
body { font-size: 16px; }
.zbalermorna { font-family: "Crisa CLL"; font-style: normal; font-size: 110%;
  font-weight: 100; font-feature-settings: "liga" 1, "clig" 1, "dlig" 1, "hlig" 1; }
${diffCss}
</style>
<p>${newPhrase('unchanged-new', run)}</p>
<p><span class="added">${newPhrase('added-new', run)}</span></p>
<p><span class="foreignphrase zbalermorna"><em class="foreignphrase zbalermorna"><span class="deleted" id="deleted-new">${oldRun}</span></em></span></p>
<p><span class="added">${oldPhrase('added-old', run)}</span></p>
<p><span class="deleted">${oldPhrase('deleted-old', oldRun)}</span></p>
<p><span class="added" id="ordinary">correct turn</span></p>`;

function measure() {
  const style = (id) => {
    const cs = getComputedStyle(document.getElementById(id));
    return {family: cs.fontFamily.split(',')[0].trim(), size: cs.fontSize,
      style: cs.fontStyle, weight: cs.fontWeight, features: cs.fontFeatureSettings};
  };
  return Object.fromEntries(['unchanged-new', 'added-new', 'deleted-new',
    'added-old', 'deleted-old', 'ordinary'].map((id) => [id, style(id)]));
}

async function main() {
  const browser = await playwright[engine].launch();
  try {
    const page = await browser.newPage();
    await page.setContent(html);
    const got = await page.evaluate(measure);
    const want = {family: '"Crisa CLL"', size: '19.36px', style: 'normal', weight: '100'};
    for (const id of ['unchanged-new', 'added-new', 'deleted-new', 'added-old', 'deleted-old']) {
      for (const [key, value] of Object.entries(want)) {
        assert.equal(got[id][key], value, `${id} ${key}: ${JSON.stringify(got[id])}`);
      }
      assert(got[id].features.includes('"liga"') && !got[id].features.includes('"liga" 0'),
        `${id} ligatures: ${got[id].features}`);
    }
    assert(got.ordinary.features.includes('"liga" 0'),
      `ordinary changed text keeps ligatures off: ${got.ordinary.features}`);
    console.log(`${engine}: zbalermorna computed styles pass`);
  } finally {
    await browser.close();
  }
}

main().catch((error) => { console.error(error); process.exitCode = 1; });
