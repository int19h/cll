'use strict';

// Browser check for the generated start page, page of past versions and
// page of the newest version:
//   node tests/browser-site-index.cjs <chromium|firefox|webkit> <site-dir|archive-page.html>...
//
//   7. With a default font of 32 px, no text overlaps other text or leaves
//      the window, on the same pages and on one past version (Chromium and
//      Firefox, where a test can set that font).
//
// An argument that ends in .html is the page of a version in an unpacked
// HTML archive. The test opens it from disk.
//
// Verifies across the pages:
//   1. With JavaScript disabled, #theme-toggle stays hidden (display: none)
//      and the page follows the system light and dark color schemes.
//   2. Theme menu (Light, Dark, Automatic), cll-theme storage persistence,
//      and real back/forward cache restoration (pageshow with persisted=true).
//   3. Linux Libertine regular, italic, and bold faces load with no
//      bold-italic computed styles anywhere on the page.
//   4. Linked cover carries a short action aria-label while keeping its
//      descriptive image alt text.
//   5. Document width AND every tile's label and icon boxes fit without
//      overlap across 320..1920 px in steps of 5 px.
//   6. Every visible text element meets WCAG 1.4.3 (>= 4.5:1 contrast) in
//      both light and dark themes, resting and on hover.

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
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

// Helper injected into page.evaluate to measure WCAG contrast of text elements
// inside rootSelector (or document.body), compositing ancestor backgrounds.
async function checkContrastInPage(page, rootSelector, fallbackRgb, contextLabel, failures) {
  const bad = await page.evaluate(({ sel, baseRgb }) => {
    function parseColor(str) {
      if (!str || str === 'transparent') return [0, 0, 0, 0];
      const m = str.match(/rgba?\(\s*([\d.]+)[,\s]+([\d.]+)[,\s]+([\d.]+)(?:[,/\s]+([\d.]+))?\s*\)/);
      if (!m) return [0, 0, 0, 0];
      return [Number(m[1]), Number(m[2]), Number(m[3]), m[4] === undefined ? 1 : Number(m[4])];
    }
    function composite(fg, bg) {
      const a = fg[3] + bg[3] * (1 - fg[3]);
      if (a === 0) return [0, 0, 0, 0];
      return [
        (fg[0] * fg[3] + bg[0] * bg[3] * (1 - fg[3])) / a,
        (fg[1] * fg[3] + bg[1] * bg[3] * (1 - fg[3])) / a,
        (fg[2] * fg[3] + bg[2] * bg[3] * (1 - fg[3])) / a,
        a,
      ];
    }
    function effectiveBg(el) {
      const layers = [];
      for (let cur = el; cur && cur.nodeType === 1; cur = cur.parentElement) {
        const c = parseColor(getComputedStyle(cur).backgroundColor);
        if (c[3] > 0) layers.push(c);
        if (c[3] >= 1) break;
      }
      let bg = [baseRgb[0], baseRgb[1], baseRgb[2], 1];
      for (let i = layers.length - 1; i >= 0; i--) {
        bg = composite(layers[i], bg);
      }
      return bg;
    }
    function luminance(rgb) {
      const chan = rgb.slice(0, 3).map(v => {
        const s = v / 255;
        return s <= 0.04045 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
      });
      return 0.2126 * chan[0] + 0.7152 * chan[1] + 0.0722 * chan[2];
    }
    function contrastRatio(c1, c2) {
      const l1 = luminance(c1);
      const l2 = luminance(c2);
      return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
    }

    const root = sel ? document.querySelector(sel) : document.body;
    if (!root) return [`missing selector ${sel}`];
    const issues = [];
    const candidates = [root, ...root.querySelectorAll('*')];
    for (const el of candidates) {
      const cs = getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden') continue;
      if (el.closest('.quiet')) continue;
      let hasDirectText = false;
      for (const node of el.childNodes) {
        if (node.nodeType === 3 && node.nodeValue.trim().length > 0) {
          hasDirectText = true;
          break;
        }
      }
      if (!hasDirectText) continue;
      const rect = el.getBoundingClientRect();
      if (rect.width === 0 || rect.height === 0) continue;
      const bg = effectiveBg(el);
      const fgRaw = parseColor(cs.color);
      const fg = fgRaw[3] < 1 ? composite(fgRaw, bg) : fgRaw;
      const ratio = contrastRatio(fg, bg);
      if (ratio < 4.5) {
        issues.push(
          `${el.tagName}.${el.className || ''} ("${el.textContent.trim().slice(0, 24)}"): ` +
          `ratio=${ratio.toFixed(3)} fg=${cs.color} bg=rgb(${bg.slice(0, 3).map(n => Math.round(n)).join(',')})`
        );
      }
    }
    return issues;
  }, { sel: rootSelector, baseRgb: fallbackRgb });

  for (const item of bad) {
    failures.push(`${contextLabel}: contrast below 4.5:1: ${item}`);
  }
}

async function checkThemeUiState(page, expectedChoice, expectedStageBg, expectedBodyBg, label, failures) {
  const state = await page.evaluate(() => {
    const toggle = document.getElementById('theme-toggle');
    const menu = document.getElementById('theme-menu');
    const visibleIcons = [...toggle.querySelectorAll('[data-theme-icon]')]
      .filter(el => !el.hidden && getComputedStyle(el).display !== 'none')
      .map(el => el.dataset.themeIcon);
    const pressed = [...menu.querySelectorAll('button[data-theme-choice]')]
      .filter(el => el.getAttribute('aria-pressed') === 'true')
      .map(el => el.dataset.themeChoice);
    return {
      datasetTheme: document.documentElement.dataset.theme || null,
      stageBg: getComputedStyle(document.querySelector('.band')).backgroundColor,
      bodyBg: getComputedStyle(document.body).backgroundColor,
      visibleIcons,
      pressed,
    };
  });
  const expectedDataset = expectedChoice === 'automatic' ? null : expectedChoice;
  if (
    state.datasetTheme !== expectedDataset ||
    state.stageBg !== expectedStageBg ||
    state.bodyBg !== expectedBodyBg ||
    state.visibleIcons.join(',') !== expectedChoice ||
    state.pressed.join(',') !== expectedChoice
  ) {
    failures.push(`${label}: unexpected theme UI state ${JSON.stringify(state)}`);
  }
}

// The archive copy of a version page, opened with a file: address: the
// theme menu works, the fonts and the cover load from the archive, and
// nothing asks the network. The choice stays after each of several reloads
// and applies before the body exists, so before the first paint. (From disk,
// Chromium often gives an empty localStorage to a page that first reads it
// in an inline script. One reload would not always show that.)
async function checkArchivePage(browser, file, failures) {
  const url = pathToFileURL(path.resolve(file)).href;
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, colorScheme: 'light' });
  const page = await ctx.newPage();
  await page.addInitScript(() => {
    new MutationObserver((_, observer) => {
      if (!document.body) return;
      window.__themeAtBody = document.documentElement.dataset.theme || 'automatic';
      observer.disconnect();
    }).observe(document, { childList: true, subtree: true });
  });
  page.on('pageerror', e => failures.push(`${file}: pageerror: ${e.message}`));
  page.on('requestfailed', r => failures.push(`${file}: request failed: ${r.url()}`));
  page.on('request', r => {
    if (!r.url().startsWith('file:')) failures.push(`${file}: network request: ${r.url()}`);
  });
  await page.goto(url, { waitUntil: 'load' });
  await page.evaluate(() => document.fonts.ready);
  await checkThemeUiState(page, 'automatic', 'rgb(255, 255, 255)', 'rgb(245, 243, 238)', `${file}: initial light`, failures);
  const loaded = await page.evaluate(() => ({
    fonts: [...document.fonts].filter(f => f.status === 'loaded').length,
    cover: document.querySelector('.cover img').naturalWidth,
  }));
  if (loaded.fonts < 2 || loaded.cover !== 800) {
    failures.push(`${file}: fonts or cover did not load from disk: ${JSON.stringify(loaded)}`);
  }
  for (let round = 1; round <= 5; round++) {
    for (const [choice, stage, body] of [
      ['light', 'rgb(255, 255, 255)', 'rgb(245, 243, 238)'],
      ['dark', 'rgb(43, 42, 39)', 'rgb(27, 27, 26)'],
    ]) {
      await page.click('#theme-toggle');
      await page.click(`#theme-menu button[data-theme-choice="${choice}"]`);
      await checkThemeUiState(page, choice, stage, body, `${file}: ${choice} selected`, failures);
      await page.reload({ waitUntil: 'load' });
      await checkThemeUiState(page, choice, stage, body, `${file}: ${choice} after reload ${round}`, failures);
      const early = await page.evaluate(() => window.__themeAtBody);
      if (early !== choice) failures.push(`${file}: ${choice} was ${early} when the body started`);
    }
  }
  for (const width of [320, 390, 768, 1280, 1920]) {
    await page.setViewportSize({ width, height: 800 });
    const scrollWidth = await page.evaluate(() => document.documentElement.scrollWidth);
    if (scrollWidth > width) failures.push(`${file} (@ ${width}px): scrollWidth=${scrollWidth}`);
  }
  await ctx.close();
}

// A reader can set a default font of 32 px, twice the normal size.
async function checkLargeText(browserName, baseUrl, siteDir, pages, failures) {
  const firefoxUserPrefs = { 'font.size.variable.x-western': 32 };
  const browser = await playwright[browserName].launch(browserName === 'firefox' ? { firefoxUserPrefs } : {});
  try {
    const page = await (await browser.newContext({ colorScheme: 'light' })).newPage();
    if (browserName === 'chromium') {
      const session = await page.context().newCDPSession(page);
      await session.send('Page.enable');
      await session.send('Page.setFontSizes', { fontSizes: { standard: 32 } });
    }
    for (const rel of pages) {
      for (const width of [320, 390, 480, 600, 640, 768, 1280]) {
        await page.setViewportSize({ width, height: 800 });
        await page.goto(baseUrl + rel, { waitUntil: 'load' });
        await page.evaluate(() => document.fonts.ready);
        const result = await page.evaluate(() => {
          const boxes = [];
          const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          while (walker.nextNode()) {
            const node = walker.currentNode;
            if (!node.nodeValue.trim() || node.parentElement.closest('script, style')) continue;
            const range = document.createRange();
            range.selectNodeContents(node);
            for (const box of range.getClientRects()) {
              if (box.width < 1) continue;
              // The box of a line of text is higher than its letters.
              const trim = box.height * 0.2;
              boxes.push({
                node, text: node.nodeValue.trim().slice(0, 30),
                left: box.left, right: box.right, top: box.top + trim, bottom: box.bottom - trim,
              });
            }
          }
          const bad = [];
          const windowWidth = document.documentElement.clientWidth;
          boxes.forEach((a, i) => {
            if (a.left < 0 || a.right > windowWidth + 0.5) {
              bad.push(`"${a.text}" leaves the window: ${a.left.toFixed(1)}..${a.right.toFixed(1)}`);
            }
            for (const b of boxes.slice(i + 1)) {
              if (a.node !== b.node &&
                  Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
                  Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 1) {
                bad.push(`"${a.text}" overlaps "${b.text}"`);
              }
            }
          });
          return {
            bad,
            rem: parseFloat(getComputedStyle(document.documentElement).fontSize),
            scrollWidth: document.documentElement.scrollWidth,
          };
        });
        const label = `${siteDir}/${rel} (32 px font @ ${width}px)`;
        if (result.rem !== 32) failures.push(`${label}: the default font is ${result.rem}px`);
        if (result.scrollWidth > width) failures.push(`${label}: scrollWidth=${result.scrollWidth}`);
        if (result.bad.length > 0) failures.push(`${label}: ${result.bad.slice(0, 5).join('; ')}`);
      }
    }
  } finally {
    await browser.close();
  }
}

async function runRealBfcacheCheck(baseUrl, siteLabel, failures) {
  const bfBrowser = await playwright.chromium.launch({
    channel: 'chromium',
    ignoreDefaultArgs: ['--disable-back-forward-cache'],
  });
  try {
    for (const [startPath, otherPath] of [['', 'versions/'], ['versions/', '']]) {
      const ctx = await bfBrowser.newContext({
        viewport: { width: 1024, height: 800 },
        colorScheme: 'light',
      });
      const page = await ctx.newPage();

      await page.goto(baseUrl + startPath, { waitUntil: 'load' });
      await page.evaluate(() => {
        localStorage.removeItem('cll-theme');
        window.addEventListener('pageshow', e => { window.__persisted = e.persisted; });
      });
      await page.click('#theme-toggle');
      await page.click('#theme-menu button[data-theme-choice="automatic"]');

      // Navigate via the top bar link to the sibling page.
      await page.locator('nav.bar a').first().click();
      await page.waitForURL(baseUrl + otherPath);
      await page.evaluate(() => {
        window.addEventListener('pageshow', e => { window.__persisted = e.persisted; });
      });
      await page.click('#theme-toggle');
      await page.click('#theme-menu button[data-theme-choice="dark"]');

      // Go Back: must restore from BFCache with Dark theme, icon, and pressed state.
      await page.goBack({ waitUntil: 'commit' });
      await page.waitForTimeout(150);
      const backPersisted = await page.evaluate(() => window.__persisted === true);
      if (!backPersisted) {
        const reasons = await page.evaluate(() =>
          performance.getEntriesByType('navigation')[0]?.notRestoredReasons?.toJSON?.() || null
        );
        failures.push(`${siteLabel} (${startPath || 'index'} Back): page was not restored from BFCache (${JSON.stringify(reasons)})`);
      }
      await checkThemeUiState(
        page, 'dark', 'rgb(43, 42, 39)', 'rgb(27, 27, 26)',
        `${siteLabel} (${startPath || 'index'} after BFCache Back)`, failures
      );

      // Now switch to Automatic (removes storage key) and go Forward: sibling page
      // must also restore from BFCache and reset to Automatic!
      await page.click('#theme-toggle');
      await page.click('#theme-menu button[data-theme-choice="automatic"]');
      await page.goForward({ waitUntil: 'commit' });
      await page.waitForTimeout(150);
      const forwardPersisted = await page.evaluate(() => window.__persisted === true);
      if (!forwardPersisted) {
        failures.push(`${siteLabel} (${otherPath || 'index'} Forward): page was not restored from BFCache`);
      }
      await checkThemeUiState(
        page, 'automatic', 'rgb(255, 255, 255)', 'rgb(245, 243, 238)',
        `${siteLabel} (${otherPath || 'index'} after BFCache Forward)`, failures
      );

      await ctx.close();
    }
  } finally {
    await bfBrowser.close();
  }
}

(async () => {
  const [browserName, ...targets] = process.argv.slice(2);
  const siteDirs = targets.filter(target => !target.endsWith('.html'));
  const archivePages = targets.filter(target => target.endsWith('.html'));
  if (!browserName || targets.length === 0) {
    console.error('usage: browser-site-index.cjs <browser> <site-dir|archive-page.html>...');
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
    for (const file of archivePages) await checkArchivePage(browser, file, failures);

    for (const [siteIndex, siteDir] of siteDirs.entries()) {
      const { server, baseUrl } = await startServer(siteDir);
      // The start page's cover opens the book of the newest version.
      const newest = /<a class="cover" href="([^"/]+)\//.exec(
        fs.readFileSync(path.join(siteDir, 'index.html'), 'utf8'))[1];
      const versionRel = `${newest}/index.html`;
      try {
        // 1. JavaScript disabled check in both light and dark system schemes on every page.
        for (const [scheme, expStage, expBody] of [
          ['light', 'rgb(255, 255, 255)', 'rgb(245, 243, 238)'],
          ['dark', 'rgb(43, 42, 39)', 'rgb(27, 27, 26)'],
        ]) {
          const noJsCtx = await browser.newContext({
            viewport: { width: 833, height: 780 },
            javaScriptEnabled: false,
            colorScheme: scheme,
          });
          const noJsPage = await noJsCtx.newPage();
          for (const rel of ['', 'versions/', versionRel]) {
            await noJsPage.goto(baseUrl + rel, { waitUntil: 'load' });
            const noJsState = await noJsPage.evaluate(() => {
              const btn = document.getElementById('theme-toggle');
              const menu = document.getElementById('theme-menu');
              const box = btn.getBoundingClientRect();
              return {
                btnHidden: btn.hidden,
                btnDisplay: getComputedStyle(btn).display,
                btnWidth: box.width,
                btnHeight: box.height,
                menuDisplay: getComputedStyle(menu).display,
                stageBg: getComputedStyle(document.querySelector('.band')).backgroundColor,
                bodyBg: getComputedStyle(document.body).backgroundColor,
              };
            });
            if (
              !noJsState.btnHidden ||
              noJsState.btnDisplay !== 'none' ||
              noJsState.btnWidth !== 0 ||
              noJsState.btnHeight !== 0 ||
              noJsState.menuDisplay !== 'none' ||
              noJsState.stageBg !== expStage ||
              noJsState.bodyBg !== expBody
            ) {
              failures.push(`${siteDir}/${rel} (no-JS ${scheme}): unexpected state ${JSON.stringify(noJsState)}`);
            }
          }
          await noJsCtx.close();
        }

        // 2. Interactive theme menu, persisted pageshow handler, fonts, cover link, widths, and contrast.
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

        await checkThemeUiState(
          page, 'automatic', 'rgb(255, 255, 255)', 'rgb(245, 243, 238)',
          `${siteDir}: initial light`, failures
        );

        // Cover link short action name + descriptive img alt.
        const coverInfo = await page.evaluate(() => {
          const cover = document.querySelector('a.cover');
          if (!cover) return null;
          const img = cover.querySelector('img');
          return {
            ariaLabel: cover.getAttribute('aria-label'),
            imgAlt: img ? img.getAttribute('alt') : null,
          };
        });
        if (coverInfo) {
          if (!/^Read version .+ online$/.test(coverInfo.ariaLabel || '')) {
            failures.push(`${siteDir}: unexpected cover link aria-label ${JSON.stringify(coverInfo.ariaLabel)}`);
          }
          if (!coverInfo.imgAlt || !coverInfo.imgAlt.startsWith('The cover of the book:')) {
            failures.push(`${siteDir}: cover img lost descriptive alt ${JSON.stringify(coverInfo.imgAlt)}`);
          }
        }

        // Switch to Dark in the theme menu.
        await page.click('#theme-toggle');
        await page.click('#theme-menu button[data-theme-choice="dark"]');
        await checkThemeUiState(
          page, 'dark', 'rgb(43, 42, 39)', 'rgb(27, 27, 26)',
          `${siteDir}: dark selected`, failures
        );
        if ((await page.evaluate(() => localStorage.getItem('cll-theme'))) !== 'dark') {
          failures.push(`${siteDir}: cll-theme was not stored as dark`);
        }

        // Navigate to versions/ and verify theme persistence.
        await page.goto(baseUrl + 'versions/index.html', { waitUntil: 'load' });
        await page.evaluate(() => document.fonts.ready);
        await checkThemeUiState(
          page, 'dark', 'rgb(43, 42, 39)', 'rgb(27, 27, 26)',
          `${siteDir}: versions keeps dark`, failures
        );
        await page.goto(baseUrl + versionRel, { waitUntil: 'load' });
        await checkThemeUiState(
          page, 'dark', 'rgb(43, 42, 39)', 'rgb(27, 27, 26)',
          `${siteDir}: ${versionRel} keeps dark`, failures
        );
        await page.reload({ waitUntil: 'load' });
        await checkThemeUiState(
          page, 'dark', 'rgb(43, 42, 39)', 'rgb(27, 27, 26)',
          `${siteDir}: ${versionRel} keeps dark after a reload`, failures
        );

        // Switch back to Automatic and verify removal from localStorage.
        await page.click('#theme-toggle');
        await page.click('#theme-menu button[data-theme-choice="automatic"]');
        await checkThemeUiState(
          page, 'automatic', 'rgb(255, 255, 255)', 'rgb(245, 243, 238)',
          `${siteDir}: automatic restored`, failures
        );
        if ((await page.evaluate(() => localStorage.getItem('cll-theme'))) !== null) {
          failures.push(`${siteDir}: automatic did not clear cll-theme`);
        }

        // Verify persisted pageshow listener in every engine (and real BFCache below in Chromium).
        for (const rel of ['index.html', 'versions/index.html', versionRel]) {
          await page.goto(baseUrl + rel, { waitUntil: 'load' });
          await page.evaluate(() => {
            localStorage.setItem('cll-theme', 'dark');
            window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true }));
          });
          await checkThemeUiState(
            page, 'dark', 'rgb(43, 42, 39)', 'rgb(27, 27, 26)',
            `${siteDir}/${rel}: persisted pageshow -> dark`, failures
          );
          await page.evaluate(() => {
            localStorage.removeItem('cll-theme');
            window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true }));
          });
          await checkThemeUiState(
            page, 'automatic', 'rgb(255, 255, 255)', 'rgb(245, 243, 238)',
            `${siteDir}/${rel}: persisted pageshow -> automatic`, failures
          );
        }

        // 3. Fonts, no bold-italic, resting + hover WCAG >= 4.5:1 contrast, and 320..1920 px sweep.
        for (const rel of ['index.html', 'versions/index.html', versionRel]) {
          await page.setViewportSize({ width: 1280, height: 900 });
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

          // Resting and hover contrast in both light and dark themes.
          for (const [theme, fallbackRgb] of [['light', [255, 255, 255]], ['dark', [27, 27, 26]]]) {
            await page.evaluate(t => { document.documentElement.dataset.theme = t; }, theme);
            await page.mouse.move(0, 0);
            await checkContrastInPage(page, null, fallbackRgb, `${siteDir}/${rel} (${theme} resting)`, failures);

            // Hover every bar link/button and every tile.
            const hoverSelectors = rel !== 'versions/index.html'
              ? ['nav.bar a', '#theme-toggle', '.tile', '.files a', '.plain a', 'footer.foot a']
              : ['nav.bar a', '#theme-toggle', '.versions a', 'footer.foot a'];
            for (const sel of hoverSelectors) {
              const count = await page.locator(sel).count();
              // Check every tile and bar control; sample first 3 links of long lists.
              const limit = (sel === '.tile' || sel === 'nav.bar a' || sel === '#theme-toggle') ? count : Math.min(count, 3);
              for (let i = 0; i < limit; i++) {
                const loc = page.locator(sel).nth(i);
                await loc.hover();
                await loc.evaluate(el => el.setAttribute('data-contrast-hover', '1'));
                await checkContrastInPage(
                  page, '[data-contrast-hover="1"]', fallbackRgb,
                  `${siteDir}/${rel} (${theme} hover ${sel}[${i}])`, failures
                );
                await loc.evaluate(el => el.removeAttribute('data-contrast-hover'));
              }
            }

            // Open the theme menu popover and check its buttons at rest and hovered.
            await page.click('#theme-toggle');
            await checkContrastInPage(page, '#theme-menu', fallbackRgb, `${siteDir}/${rel} (${theme} menu resting)`, failures);
            const menuButtons = page.locator('#theme-menu button[data-theme-choice]');
            const menuCount = await menuButtons.count();
            for (let i = 0; i < menuCount; i++) {
              const btn = menuButtons.nth(i);
              await btn.hover();
              await btn.evaluate(el => el.setAttribute('data-contrast-hover', '1'));
              await checkContrastInPage(
                page, '[data-contrast-hover="1"]', fallbackRgb,
                `${siteDir}/${rel} (${theme} menu hover[${i}])`, failures
              );
              await btn.evaluate(el => el.removeAttribute('data-contrast-hover'));
            }
            await page.keyboard.press('Escape');
            await page.mouse.move(0, 0);
          }

          // Sweep 320..1920 px in steps of 5 px on the pages with tiles (plus every integer
          // width across 576..608 px and 832..840 px) and steps of 10 px on versions/.
          const step = rel !== 'versions/index.html' ? 5 : 10;
          const widthsToCheck = new Set();
          for (let w = 320; w <= 1920; w += step) widthsToCheck.add(w);
          if (rel !== 'versions/index.html') {
            for (let w = 576; w <= 608; w++) widthsToCheck.add(w);
            for (let w = 832; w <= 840; w++) widthsToCheck.add(w);
            widthsToCheck.add(960);
            widthsToCheck.add(961);
          }
          await page.evaluate(() => { document.documentElement.dataset.theme = 'dark'; });
          for (const width of [...widthsToCheck].sort((a, b) => a - b)) {
            await page.setViewportSize({ width, height: 800 });
            const fit = await page.evaluate(hasTiles => {
              const sw = document.documentElement.scrollWidth;
              const tileIssues = [];
              if (hasTiles) {
                for (const tile of document.querySelectorAll('.tile')) {
                  const tileBox = tile.getBoundingClientRect();
                  const nameEl = tile.querySelector('.name');
                  const signEl = tile.querySelector('.sign');
                  if (!nameEl || !signEl) continue;
                  const range = document.createRange();
                  range.selectNodeContents(nameEl);
                  const rects = Array.from(range.getClientRects());
                  const nameRight = Math.max(...rects.map(r => r.right));
                  const nameLeft = Math.min(...rects.map(r => r.left));
                  const signBox = signEl.getBoundingClientRect();
                  // Label text must clear the icon by at least 4 px and stay inside the tile.
                  if (nameRight > signBox.left - 4) {
                    tileIssues.push(
                      `"${nameEl.textContent.trim()}" right=${nameRight.toFixed(2)} vs icon left=${signBox.left.toFixed(2)}`
                    );
                  }
                  if (nameLeft < tileBox.left || signBox.right > tileBox.right + 0.5) {
                    tileIssues.push(`"${nameEl.textContent.trim()}" overflows tile box`);
                  }
                  for (const sub of tile.querySelectorAll('.for, .size')) {
                    const sr = document.createRange();
                    sr.selectNodeContents(sub);
                    const subRight = Math.max(...Array.from(sr.getClientRects(), r => r.right));
                    if (subRight > tileBox.right + 0.5) {
                      tileIssues.push(`"${sub.textContent.trim()}" overflows tile right (${subRight.toFixed(2)} > ${tileBox.right.toFixed(2)})`);
                    }
                  }
                }
              }
              return { sw, tileIssues };
            }, rel !== 'versions/index.html');

            if (fit.sw > width) {
              failures.push(`${siteDir}/${rel} (@ ${width}px): scrollWidth=${fit.sw}`);
              break;
            }
            if (fit.tileIssues.length > 0) {
              failures.push(`${siteDir}/${rel} (@ ${width}px): tile overlap/overflow: ${fit.tileIssues.join('; ')}`);
              break;
            }
          }
        }

        if (errors.length > 0) {
          failures.push(`${siteDir}: ${errors.join('; ')}`);
        }
        await ctx.close();

        // 4. The same pages and the first past version with a large default font.
        if (browserName !== 'webkit') {
          const past = /<td class="v"><a href="\.\.\/([^"/]+)\//.exec(
            fs.readFileSync(path.join(siteDir, 'versions', 'index.html'), 'utf8'))[1];
          await checkLargeText(
            browserName, baseUrl, siteDir, ['index.html', 'versions/index.html', versionRel, `${past}/index.html`], failures);
        }

        // 5. Real back/forward cache restoration check on the start page and the page of past versions (run on the full fixture in Chromium).
        if (browserName === 'chromium' && siteIndex === siteDirs.length - 1) {
          await runRealBfcacheCheck(baseUrl, siteDir, failures);
        }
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
  console.log(`${browserName}: start page, past-versions page and version page passed no-JS, theme, BFCache, contrast, font, large text and 320..1920px tile/width checks (${siteDirs.length} fixtures, ${archivePages.length} archive pages from disk)`);
})();
