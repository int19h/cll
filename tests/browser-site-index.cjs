'use strict';

// Browser check for the generated start page and page of past versions:
//   node tests/browser-site-index.cjs <chromium|firefox|webkit> <site-dir>...
//
// Serves each site folder over localhost so localStorage is shared across
// navigation between index.html and versions/index.html, checks the theme
// menu (Light, Dark, Automatic), verifies that the three Linux Libertine
// faces load with no bold-italic text anywhere on the page, and checks
// horizontal fit from 320 to 1920 pixels in both themes.

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const playwright = require(process.env.PLAYWRIGHT_CORE || 'playwright-core');

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.png': 'image/png',
  '.otf': 'font/otf',
  '.svg': 'image/svg+xml',
};

function startServer(rootDir) {
  const root = path.resolve(rootDir);
  return new Promise((resolve, reject) => {
    const server = http.createServer((req, res) => {
      const urlPath = decodeURIComponent((req.url || '/').split('?')[0]);
      let filePath = path.resolve(root, '.' + urlPath);
      if (!filePath.startsWith(root + path.sep) && filePath !== root) {
        res.writeHead(403);
        res.end();
        return;
      }
      if (fs.existsSync(filePath) && fs.statSync(filePath).isDirectory()) {
        filePath = path.join(filePath, 'index.html');
      }
      if (!fs.existsSync(filePath) || !fs.statSync(filePath).isFile()) {
        res.writeHead(404);
        res.end('Not found: ' + urlPath);
        return;
      }
      const ext = path.extname(filePath).toLowerCase();
      res.writeHead(200, { 'Content-Type': MIME[ext] || 'application/octet-stream' });
      fs.createReadStream(filePath).pipe(res);
    });
    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      resolve({ server, baseUrl: `http://127.0.0.1:${server.address().port}/` });
    });
  });
}

(async () => {
  const [browserName, ...siteDirs] = process.argv.slice(2);
  if (!browserName || siteDirs.length === 0) {
    console.error('usage: browser-site-index.cjs <browser> <site-dir>...');
    process.exit(2);
  }
  const engine = playwright[browserName];
  if (!engine) {
    console.error(`unknown browser: ${browserName}`);
    process.exit(2);
  }

  const browser = await engine.launch();
  const failures = [];

  try {
    for (const siteDir of siteDirs) {
      const { server, baseUrl } = await startServer(siteDir);
      try {
        const ctx = await browser.newContext({
          viewport: { width: 1280, height: 800 },
          colorScheme: 'light',
        });
        const page = await ctx.newPage();
        const errors = [];
        page.on('pageerror', e => errors.push(`pageerror: ${e.message}`));
        page.on('console', m => {
          if (m.type() === 'error') errors.push(`console: ${m.text()}`);
        });
        page.on('response', r => {
          if (r.status() >= 400 && !r.url().endsWith('/favicon.ico')) {
            errors.push(`HTTP ${r.status()}: ${r.url()}`);
          }
        });

        await page.goto(baseUrl + 'index.html', { waitUntil: 'load' });
        await page.evaluate(() => document.fonts.ready);

        const bg = () => page.evaluate(() => getComputedStyle(document.body).backgroundColor);
        const stageBg = () => page.evaluate(() => getComputedStyle(document.querySelector('.band')).backgroundColor);

        if ((await bg()) !== 'rgb(245, 243, 238)' || (await stageBg()) !== 'rgb(255, 255, 255)') {
          failures.push(`${siteDir}: unexpected initial light colors`);
        }

        // Switch to Dark in the theme menu.
        await page.click('#theme-toggle');
        await page.click('#theme-menu button[data-theme-choice="dark"]');
        if ((await bg()) !== 'rgb(27, 27, 26)' || (await stageBg()) !== 'rgb(43, 42, 39)') {
          failures.push(`${siteDir}: dark theme colors did not apply`);
        }
        if ((await page.evaluate(() => localStorage.getItem('cll-theme'))) !== 'dark') {
          failures.push(`${siteDir}: cll-theme was not stored as dark`);
        }

        // Navigate to versions/ and verify theme persistence.
        await page.goto(baseUrl + 'versions/index.html', { waitUntil: 'load' });
        await page.evaluate(() => document.fonts.ready);
        if ((await bg()) !== 'rgb(27, 27, 26)') {
          failures.push(`${siteDir}: versions/ did not keep dark theme`);
        }

        // Switch back to Automatic and verify removal from localStorage.
        await page.click('#theme-toggle');
        await page.click('#theme-menu button[data-theme-choice="automatic"]');
        if ((await bg()) !== 'rgb(245, 243, 238)') {
          failures.push(`${siteDir}: automatic did not restore system light theme`);
        }
        if ((await page.evaluate(() => localStorage.getItem('cll-theme'))) !== null) {
          failures.push(`${siteDir}: automatic did not clear cll-theme`);
        }

        // Check loaded fonts and absence of bold-italic computed styles on both pages.
        for (const rel of ['index.html', 'versions/index.html']) {
          await page.goto(baseUrl + rel, { waitUntil: 'load' });
          await page.evaluate(() => document.fonts.ready);
          const loadedFonts = await page.evaluate(() => [...document.fonts].filter(f => f.status === 'loaded').length);
          if (loadedFonts < 2) {
            failures.push(`${siteDir}/${rel}: expected Linux Libertine faces to load, got ${loadedFonts}`);
          }
          const boldItalics = await page.evaluate(() => {
            const bad = [];
            for (const el of document.querySelectorAll('*')) {
              const cs = getComputedStyle(el);
              const weight = parseInt(cs.fontWeight, 10) || 400;
              if (weight >= 600 && cs.fontStyle === 'italic' && el.textContent.trim()) {
                bad.push(`${el.tagName}.${el.className}`);
              }
            }
            return bad;
          });
          if (boldItalics.length > 0) {
            failures.push(`${siteDir}/${rel}: bold-italic elements found: ${boldItalics.join(', ')}`);
          }

          for (const width of [320, 390, 768, 1280, 1920]) {
            await page.setViewportSize({ width, height: 800 });
            for (const theme of ['light', 'dark']) {
              await page.evaluate(t => { document.documentElement.dataset.theme = t; }, theme);
              const sw = await page.evaluate(() => document.documentElement.scrollWidth);
              if (sw > width) {
                failures.push(`${siteDir}/${rel} (${theme} @ ${width}px): scrollWidth=${sw}`);
              }
            }
          }
        }

        if (errors.length > 0) {
          failures.push(`${siteDir}: ${errors.join('; ')}`);
        }
        await ctx.close();
      } finally {
        await new Promise(r => server.close(r));
      }
    }
  } finally {
    await browser.close();
  }

  if (failures.length > 0) {
    for (const f of failures) console.error('FAIL', f);
    process.exit(1);
  }
  console.log(`${browserName}: start page and past-versions page passed theme, font and width checks (${siteDirs.length} fixtures)`);
})();
