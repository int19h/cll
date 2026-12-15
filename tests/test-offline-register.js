#!/usr/bin/env node
// Registration for the book service worker.
// Run: node tests/test-offline-register.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const SOURCE = fs.readFileSync(path.join(__dirname, '../assets/scripts/offline.js'), 'utf8');
const BOOK = 'https://example.test/cll/1.3.8/xhtml_section_chunks/';
const SCRIPT = BOOK + 'assets/scripts/offline.js';
const unhandled = [];
process.on('unhandledRejection', (error) => unhandled.push(error));

function boot({ href, src = SCRIPT, protocol = 'https:', secure = true, readyState = 'loading',
  serviceWorker, saveData = false, connection = true, resources, fonts, styleSheets }) {
  const calls = [];
  const attrs = {};
  const listeners = {};
  let ready = Promise.resolve();
  const navigator = {};
  if (serviceWorker !== null) {
    navigator.serviceWorker = serviceWorker || {
      register(url) { calls.push(url); return Promise.resolve(); },
      get ready() { return ready; },
    };
  }
  if (connection) navigator.connection = { saveData };
  const window = {
    isSecureContext: secure,
    addEventListener(name, fn) { listeners[name] = fn; },
  };
  const sandbox = {
    URL, Promise, setTimeout, clearTimeout,
    location: { protocol, href },
    window,
    navigator,
    document: {
      readyState,
      currentScript: src ? { src } : null,
      documentElement: { setAttribute(name, value) { attrs[name] = value; } },
    },
  };
  if (resources) {
    window.performance = sandbox.performance = {
      getEntriesByType(type) { return type === 'resource' ? resources.map((name) => ({ name })) : []; },
    };
    window.MessageChannel = sandbox.MessageChannel = MessageChannel;
  }
  if (fonts) sandbox.document.fonts = fonts;
  if (styleSheets) {
    sandbox.document.styleSheets = styleSheets;
    window.CSSFontFaceRule = sandbox.CSSFontFaceRule = FontFaceRule;
  }
  vm.createContext(sandbox);
  vm.runInContext(SOURCE, sandbox);
  return { calls, attrs, listeners, navigator };
}

class FontFaceRule {
  constructor(family, src) {
    this.style = { getPropertyValue: (name) => (name === 'font-family' ? family : name === 'src' ? src : '') };
  }
}

async function settle() {
  await new Promise((resolve) => setImmediate(resolve));
}

(async () => {
  // 1. A page in the book folder registers once, after load.
  const page = boot({ href: BOOK + 'section-gismu.html', saveData: false });
  assert.deepEqual(page.calls, []);
  assert.equal(typeof page.listeners.load, 'function');
  page.listeners.load();
  await settle();
  assert.deepEqual(page.calls, [BOOK + 'sw.js']);
  assert.equal(page.attrs['data-offline'], 'ready');

  const loaded = boot({ href: BOOK + 'index.html', readyState: 'complete' });
  await settle();
  assert.deepEqual(loaded.calls, [BOOK + 'sw.js']);
  assert.equal(loaded.listeners.load, undefined);
  assert.equal(loaded.attrs['data-offline'], 'ready');

  // 2. A comparison page loads the script from the book folder and does not register.
  const diffSrc = 'https://example.test/cll/1.3.8/xhtml_no_chunks/assets/scripts/offline.js';
  const diff = boot({
    href: 'https://example.test/cll/1.3.8/diff_from_previous/difference.html',
    src: diffSrc,
  });
  if (diff.listeners.load) diff.listeners.load();
  await settle();
  assert.deepEqual(diff.calls, []);

  // 3. A file: page does not register. Secure context is set so the protocol check is the one that returns.
  const filePage = boot({
    href: 'file:///tmp/book/index.html',
    src: 'file:///tmp/book/assets/scripts/offline.js',
    protocol: 'file:',
    secure: true,
  });
  if (filePage.listeners.load) filePage.listeners.load();
  await settle();
  assert.deepEqual(filePage.calls, []);

  // 4. A browser with no service worker does not throw.
  const oldBrowser = boot({ href: BOOK + 'index.html', serviceWorker: null });
  assert.deepEqual(oldBrowser.calls, []);
  assert.equal(oldBrowser.listeners.load, undefined);

  // 5. Data saver is checked when register runs, not only when the script is parsed.
  const saver = boot({ href: BOOK + 'index.html', saveData: true });
  if (saver.listeners.load) saver.listeners.load();
  await settle();
  assert.deepEqual(saver.calls, []);

  const saverReady = boot({ href: BOOK + 'index.html', saveData: true, readyState: 'complete' });
  await settle();
  assert.deepEqual(saverReady.calls, []);

  const turnedOn = boot({ href: BOOK + 'index.html', saveData: false });
  turnedOn.navigator.connection.saveData = true;
  turnedOn.listeners.load();
  await settle();
  assert.deepEqual(turnedOn.calls, []);

  const turnedOff = boot({ href: BOOK + 'index.html', saveData: true });
  turnedOff.navigator.connection.saveData = false;
  turnedOff.listeners.load();
  await settle();
  assert.deepEqual(turnedOff.calls, [BOOK + 'sw.js']);

  // 6. A rejected register call is handled, and the attribute stays unset.
  const before = unhandled.length;
  const seen = [];
  const failed = boot({
    href: BOOK + 'index.html',
    readyState: 'complete',
    serviceWorker: {
      register(url) { seen.push(url); return Promise.reject(new Error('nope')); },
      ready: Promise.resolve(),
    },
  });
  await settle();
  assert.deepEqual(seen, [BOOK + 'sw.js']);
  assert.equal(failed.attrs['data-offline'], undefined);
  assert.equal(unhandled.length, before);

  // 7. The attribute is set only after ready resolves. Case 1 already covers a resolved ready.
  let finishReady;
  const waiting = boot({
    href: BOOK + 'index.html',
    readyState: 'complete',
    serviceWorker: {
      register() { return Promise.resolve(); },
      ready: new Promise((resolve) => { finishReady = resolve; }),
    },
  });
  await settle();
  assert.equal(waiting.attrs['data-offline'], undefined);
  finishReady();
  await settle();
  assert.equal(waiting.attrs['data-offline'], 'ready');

  // 8. The page lists the files of the book folder that it used, after its
  // fonts have loaded, and reports ready only when the worker has replied.
  const posted = [];
  let reply = null;
  let finishFonts;
  const worker = {
    postMessage(message, ports) {
      posted.push(message);
      reply = () => { ports[0].postMessage('stored'); ports[0].close(); };
    },
  };
  const used = boot({
    href: BOOK + 'index.html',
    readyState: 'complete',
    serviceWorker: {
      register() { return Promise.resolve(); },
      ready: Promise.resolve({ active: worker }),
    },
    resources: [
      BOOK + 'final.css',
      BOOK + 'assets/fonts/noto-cjk-korean-serif.otf?v=1#x',
      'https://example.test/cll/1.3.8/xhtml_no_chunks/final.css',
      'https://other.test/cll/1.3.8/xhtml_section_chunks/final.css',
    ],
    fonts: { ready: new Promise((resolve) => { finishFonts = resolve; }) },
  });
  await settle();
  assert.equal(posted.length, 0);
  finishFonts();
  await settle();
  assert.equal(posted.length, 1);
  assert.equal(posted[0].type, 'store-used');
  assert.deepEqual([...posted[0].paths], ['final.css', 'assets/fonts/noto-cjk-korean-serif.otf']);
  assert.equal(used.attrs['data-offline'], undefined);
  reply();
  await new Promise((resolve) => setTimeout(resolve, 20));
  assert.equal(used.attrs['data-offline'], 'ready');

  // 9. A new worker that takes over the page gets the list too.
  const changes = {};
  const sent = [];
  const container = {
    controller: null,
    register() { return Promise.resolve(); },
    ready: new Promise(() => {}),
    addEventListener(name, fn) { changes[name] = fn; },
  };
  boot({
    href: BOOK + 'index.html',
    readyState: 'complete',
    serviceWorker: container,
    resources: [BOOK + 'assets/fonts/noto-cjk-simplified-chinese-serif.otf'],
  });
  await settle();
  assert.equal(typeof changes.controllerchange, 'function');
  container.controller = {
    postMessage(message, ports) { sent.push(message); ports[0].postMessage('stored'); ports[0].close(); },
  };
  changes.controllerchange();
  await settle();
  assert.deepEqual(sent.map((message) => [...message.paths]), [['assets/fonts/noto-cjk-simplified-chinese-serif.otf']]);

  // 9b. On a first visit, the ready worker also takes the page over. The
  // page tells that worker once; a later, different worker hears again.
  const onceChanges = {};
  const once = [];
  let resolveReady;
  const first = {
    postMessage(message, ports) { once.push(['first', [...message.paths]]); ports[0].postMessage('stored'); ports[0].close(); },
  };
  const onceContainer = {
    controller: null,
    register() { return Promise.resolve(); },
    ready: new Promise((resolve) => { resolveReady = resolve; }),
    addEventListener(name, fn) { onceChanges[name] = fn; },
  };
  const onceDoc = boot({
    href: BOOK + 'index.html',
    readyState: 'complete',
    serviceWorker: onceContainer,
    resources: [BOOK + 'assets/fonts/noto-cjk-korean-serif.otf'],
  });
  await settle();
  onceContainer.controller = first;
  onceChanges.controllerchange();
  resolveReady({ active: first });
  await settle();
  await settle();
  assert.deepEqual(once, [['first', ['assets/fonts/noto-cjk-korean-serif.otf']]]);
  assert.equal(onceDoc.attrs['data-offline'], 'ready');
  onceContainer.controller = {
    postMessage(message, ports) { once.push(['second', [...message.paths]]); ports[0].postMessage('stored'); ports[0].close(); },
  };
  onceChanges.controllerchange();
  await settle();
  assert.deepEqual(once.map((item) => item[0]), ['first', 'second']);

  // 10. A font that the browser reused without a request still counts, through
  // the @font-face rules of the families that the page has loaded.
  const reused = [];
  const faces = [{ family: '"noto-cjk-korean-serif"', status: 'loaded' }, { family: 'crisa', status: 'unloaded' }];
  boot({
    href: BOOK + 'index.html',
    readyState: 'complete',
    serviceWorker: {
      register() { return Promise.resolve(); },
      ready: Promise.resolve({
        active: { postMessage(message, ports) { reused.push(message); ports[0].postMessage('stored'); ports[0].close(); } },
      }),
    },
    resources: [],
    fonts: { ready: Promise.resolve(), forEach(fn) { faces.forEach(fn); } },
    styleSheets: [{
      href: BOOK + 'final.css',
      cssRules: [
        new FontFaceRule('"noto-cjk-korean-serif"', 'url("./assets/fonts/noto-cjk-korean-serif.otf")'),
        new FontFaceRule('crisa', 'url(./assets/fonts/crisa-regular.otf)'),
        { style: {}, cssRules: [new FontFaceRule("'noto-cjk-korean-serif'", "url('assets/fonts/other.otf') format('opentype')")] },
      ],
    }],
  });
  await settle();
  await settle();
  assert.deepEqual(reused.map((message) => [...message.paths]),
    [['assets/fonts/noto-cjk-korean-serif.otf', 'assets/fonts/other.otf']]);

  assert.equal(unhandled.length, 0);
  console.log('Offline registration tests passed');
})().catch((error) => { console.error(error); process.exitCode = 1; });
