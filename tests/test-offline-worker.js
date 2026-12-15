#!/usr/bin/env node
// The book service worker, run against mock caches and fetch.
// Run: node tests/test-offline-worker.js
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');

const SCOPE = 'https://example.test/cll/1.3.8/xhtml_section_chunks/';
const ORIGIN = 'https://example.test';
const BUILD = '0123456789abcdef';
const CACHE = 'cll-book:/cll/1.3.8/xhtml_section_chunks/:' + BUILD;
const PRECACHE = [
  ['index.html', 'sha256-index'],
  ['final.css', 'sha256-css'],
];
const LAZY = ['assets/fonts/noto-cjk-x.otf'];

const template = fs.readFileSync(path.join(__dirname, '../scripts/sw.template.js'), 'utf8');

function fill(precache, lazy) {
  return template
    .replace('@BUILD@', BUILD)
    .replace('@PRECACHE@', JSON.stringify(precache))
    .replace('@LAZY@', JSON.stringify(lazy));
}

const code = fill(PRECACHE, LAZY);
assert.equal(code.includes('@'), false);
{
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'cll-sw-'));
  const file = path.join(dir, 'sw.js');
  fs.writeFileSync(file, code);
  execFileSync(process.execPath, ['--check', file], { stdio: 'pipe' });
  fs.rmSync(dir, { recursive: true, force: true });
}

function response(fields) {
  return { status: 200, redirected: false, type: 'basic', clone() { return this; }, ...fields };
}

function sri(text) {
  return 'sha256-' + createHash('sha256').update(text).digest('base64');
}

function boot(routes = new Map(), options = {}) {
  const calls = [];
  const stores = new Map();
  const state = { skipped: 0, claimed: 0, openError: null, opens: [], entryLists: 0, putError: null };
  function bucket(name) {
    if (!stores.has(name)) stores.set(name, new Map());
    return stores.get(name);
  }
  const caches = {
    async open(name) {
      state.opens.push(name);
      if (state.openError) throw state.openError;
      bucket(name);
      return {
        async keys() {
          state.entryLists += 1;
          return [...bucket(name).keys()].map((url) => ({ url }));
        },
        async put(url, body) {
          if (state.putError) {
            const error = state.putError;
            state.putError = null;
            throw error;
          }
          bucket(name).set(String(url), body);
        },
        async match(url) { return bucket(name).get(String(url)); },
      };
    },
    async has(name) { return stores.has(name); },
    async keys() { return [...stores.keys()]; },
    async delete(name) { return stores.delete(name); },
  };
  const listeners = {};
  const sandbox = {
    URL, Promise, Set, Map, Array, Error, JSON, Object,
    caches,
    async fetch(input, options) {
      const url = typeof input === 'string' ? input : input.url;
      calls.push({
        url,
        options,
        method: typeof input === 'string' ? 'GET' : input.method,
        redirect: typeof input === 'string' ? 'follow' : input.redirect,
      });
      const made = routes.get(url);
      const result = made ? await made() : response({});
      if (options && options.integrity && result && result.bodyText !== undefined
          && sri(result.bodyText) !== options.integrity) {
        throw new TypeError('Failed to find a valid digest in the integrity attribute');
      }
      return result;
    },
    addEventListener(type, fn) { (listeners[type] ||= []).push(fn); },
    registration: { scope: SCOPE },
    location: { origin: ORIGIN },
    skipWaiting: async () => { state.skipped += 1; },
    clients: { claim: async () => { state.claimed += 1; } },
  };
  sandbox.self = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(fill(options.precache || PRECACHE, options.lazy || LAZY), sandbox);
  return { calls, stores, state, listeners, bucket };
}

async function fire(worker, type, event) {
  let pending = Promise.resolve();
  event.waitUntil = (promise) => { pending = promise; };
  for (const fn of worker.listeners[type]) fn(event);
  await pending;
}

async function respond(worker, request) {
  let handled = false;
  let promise = null;
  let waited = null;
  const event = {
    request,
    respondWith(value) { handled = true; promise = value; },
    waitUntil(value) { waited = value; },
  };
  for (const fn of worker.listeners.fetch) fn(event);
  return { handled, body: promise ? await promise : null, waited };
}

(async () => {
  const indexUrl = SCOPE + 'index.html';
  const cssUrl = SCOPE + 'final.css';
  const lazyUrl = SCOPE + LAZY[0];

  // 1. Install fetches each entry once and stores the answer.
  const installed = boot();
  await fire(installed, 'install', {});
  assert.equal(installed.state.skipped, 1);
  assert.equal(installed.calls.length, 2);
  for (const [file, integrity] of PRECACHE) {
    const call = installed.calls.find((item) => item.url === SCOPE + file);
    assert.ok(call, file);
    assert.equal(call.options.cache, 'no-cache');
    assert.equal(call.options.integrity, integrity);
    assert.equal(installed.bucket(CACHE).has(SCOPE + file), true);
  }

  // 2. A 404 rejects the install and does not call skipWaiting.
  const missing = boot(new Map([[cssUrl, () => response({ status: 404 })]]));
  await assert.rejects(() => fire(missing, 'install', {}));
  assert.equal(missing.state.skipped, 0);
  assert.equal(missing.bucket(CACHE).has(cssUrl), false);

  // 3. A redirect rejects the install.
  const redirected = boot(new Map([[indexUrl, () => response({ redirected: true })]]));
  await assert.rejects(() => fire(redirected, 'install', {}));
  assert.equal(redirected.state.skipped, 0);
  assert.equal(redirected.bucket(CACHE).has(indexUrl), false);

  // 4. Install skips a file this cache already holds.
  const partial = boot();
  partial.bucket(CACHE).set(indexUrl, response({ marker: 'kept' }));
  await fire(partial, 'install', {});
  assert.equal(partial.calls.some((item) => item.url === indexUrl), false);
  assert.equal(partial.calls.filter((item) => item.url === cssUrl).length, 1);
  assert.equal(partial.bucket(CACHE).get(indexUrl).marker, 'kept');

  // 5. Activate deletes only this scope's older cache.
  const active = boot();
  const otherScope = 'cll-book:/cll/1.3.8/xhtml_no_chunks/:x';
  active.bucket(CACHE);
  active.bucket(CACHE.replace(BUILD, 'old'));
  active.bucket(otherScope);
  active.bucket('other-project-cache');
  await fire(active, 'activate', {});
  assert.deepEqual(active.stores.has(CACHE.replace(BUILD, 'old')), false);
  assert.equal(active.stores.has(CACHE), true);
  assert.equal(active.stores.has(otherScope), true);
  assert.equal(active.stores.has('other-project-cache'), true);
  assert.equal(active.state.claimed, 1);

  function request(url, init) { return new Request(url, init); }

  // 6. These requests are not handled.
  const fetchWorker = boot();
  const ignored = [
    request(cssUrl, { method: 'POST' }),
    request(cssUrl, { method: 'HEAD' }),
    request(cssUrl, { headers: { Range: 'bytes=0-9' } }),
    request('https://cdn.example/mathjax.js'),
    request('https://example.test/cll/1.3.8/xhtml_no_chunks/index.html'),
    request('https://example.test/cll/1.3.8/xhtml_section_chunks'),
    request('https://example.test/cll/1.3.8/xhtml_section_chunks-evil/index.html'),
    request(SCOPE + 'assets/media/vreji/cabna.mp3'),
  ];
  for (const item of ignored) {
    const result = await respond(fetchWorker, item);
    assert.equal(result.handled, false, item.url + ' ' + item.method);
  }
  assert.equal(fetchWorker.calls.length, 0);
  assert.equal(new Headers({ Range: 'bytes=0-9' }).has('range'), true);

  // 7. The scope URL is the cached index page.
  const cached = boot();
  const indexBody = response({ marker: 'index' });
  cached.bucket(CACHE).set(indexUrl, indexBody);
  const folder = await respond(cached, request(SCOPE));
  assert.equal(folder.handled, true);
  assert.equal(folder.body, indexBody);
  assert.equal(cached.calls.length, 0);
  assert.equal(cached.state.entryLists, 0);

  // 8. A query string still hits the cached file.
  const cssBody = response({ marker: 'css' });
  cached.bucket(CACHE).set(cssUrl, cssBody);
  const queried = await respond(cached, request(cssUrl + '?x=1'));
  assert.equal(queried.body, cssBody);
  assert.equal(cached.calls.length, 0);

  // 9. A lazy file is stored on a 200 and left out on a 404.
  // The cache already holds the precache, as it does after install.
  const lazyHit = boot(new Map([[lazyUrl, () => response({ marker: 'font' })]]));
  lazyHit.bucket(CACHE).set(indexUrl, response({ marker: 'index' }));
  const stored = await respond(lazyHit, request(lazyUrl));
  assert.equal(stored.handled, true);
  assert.equal(stored.body.marker, 'font');
  await stored.waited;
  assert.equal(lazyHit.bucket(CACHE).get(lazyUrl).marker, 'font');

  const lazyMiss = boot(new Map([[lazyUrl, () => response({ status: 404, marker: 'gone' })]]));
  lazyMiss.bucket(CACHE).set(indexUrl, response({ marker: 'index' }));
  const missed = await respond(lazyMiss, request(lazyUrl));
  assert.equal(missed.body.status, 404);
  if (missed.waited) await missed.waited;
  assert.equal(lazyMiss.bucket(CACHE).has(lazyUrl), false);

  // 10. A cache error falls through to the network.
  const broken = boot();
  broken.state.openError = new Error('full');
  broken.bucket(CACHE).set(indexUrl, response({ marker: 'stale' }));
  const fell = await respond(broken, request(indexUrl));
  assert.equal(fell.handled, true);
  assert.equal(fell.body.status, 200);
  assert.equal(broken.calls.length, 1);
  assert.equal(broken.calls[0].url, indexUrl);

  // 11. A precached path missing from a live cache is revalidated and stored.
  const repaired = boot(new Map([[cssUrl, () => response({ marker: 'fresh' })]]));
  repaired.bucket(CACHE).set(indexUrl, response({ marker: 'index' }));
  const fetched = await respond(repaired, request(cssUrl));
  assert.equal(fetched.body.marker, 'fresh');
  assert.equal(repaired.calls[0].options.cache, 'no-cache');
  assert.equal(repaired.calls[0].options.integrity, 'sha256-css');
  assert.equal(repaired.state.entryLists, 1);
  await fetched.waited;
  assert.equal(repaired.bucket(CACHE).get(cssUrl).marker, 'fresh');
  assert.equal(repaired.bucket(CACHE).get(indexUrl).marker, 'index');

  // 11b. Different bytes on repair do not enter this build's cache.
  const oldHtml = 'BUILD-A';
  const newHtml = 'BUILD-B';
  const oldCss = 'css-a';
  const mixed = boot(new Map([
    [indexUrl, () => response({ bodyText: newHtml, marker: newHtml })],
    [cssUrl, () => response({ bodyText: oldCss, marker: oldCss })],
  ]), {
    precache: [['index.html', sri(oldHtml)], ['final.css', sri(oldCss)]],
    lazy: [],
  });
  mixed.bucket(CACHE).set(cssUrl, response({ marker: oldCss }));
  const poisoned = await respond(mixed, request(indexUrl));
  assert.equal(poisoned.body.marker, newHtml);
  assert.equal(mixed.calls[0].options.cache, 'no-cache');
  assert.equal(mixed.calls[0].options.integrity, sri(oldHtml));
  assert.equal(mixed.calls[1].options, undefined);
  if (poisoned.waited) await poisoned.waited;
  assert.equal(mixed.bucket(CACHE).has(indexUrl), false);
  assert.equal(mixed.bucket(CACHE).get(cssUrl).marker, oldCss);

  // 11c. A redirect after a cache miss uses the original request and is not stored.
  // The original navigation has redirect mode "manual", which the browser can follow.
  let redirectCalls = 0;
  const navigation = request(indexUrl, { redirect: 'manual' });
  const redirectedRepair = boot(new Map([
    [indexUrl, () => {
      redirectCalls += 1;
      if (redirectCalls === 1) {
        return response({ redirected: true, bodyText: oldHtml, marker: 'checked-redirect' });
      }
      return response({ type: 'opaqueredirect', status: 0, redirected: false, marker: 'browser-follows' });
    }],
  ]), {
    precache: [['index.html', sri(oldHtml)], ['final.css', sri(oldCss)]],
    lazy: [],
  });
  redirectedRepair.bucket(CACHE).set(cssUrl, response({ marker: oldCss }));
  const redirectedBody = await respond(redirectedRepair, navigation);
  assert.equal(redirectedBody.body.marker, 'browser-follows');
  assert.equal(redirectedBody.body.type, 'opaqueredirect');
  assert.equal(redirectedRepair.calls[0].options.cache, 'no-cache');
  assert.equal(redirectedRepair.calls[0].options.integrity, sri(oldHtml));
  assert.equal(redirectedRepair.calls[0].redirect, 'follow');
  assert.equal(redirectedRepair.calls[1].options, undefined);
  assert.equal(redirectedRepair.calls[1].redirect, 'manual');
  assert.equal(redirectedBody.waited, null);
  assert.equal(redirectedRepair.bucket(CACHE).has(indexUrl), false);
  assert.equal(redirectedRepair.bucket(CACHE).get(cssUrl).marker, oldCss);

  // A non-200 checked response also falls through and is not stored.
  let statusCalls = 0;
  const notFound = boot(new Map([
    [indexUrl, () => {
      statusCalls += 1;
      if (statusCalls === 1) return response({ status: 404, bodyText: oldHtml, marker: 'checked-404' });
      return response({ status: 404, marker: 'plain-404' });
    }],
  ]), {
    precache: [['index.html', sri(oldHtml)], ['final.css', sri(oldCss)]],
    lazy: [],
  });
  notFound.bucket(CACHE).set(cssUrl, response({ marker: oldCss }));
  const missingPage = await respond(notFound, request(indexUrl));
  assert.equal(missingPage.body.marker, 'plain-404');
  assert.equal(notFound.calls[1].options, undefined);
  if (missingPage.waited) await missingPage.waited;
  assert.equal(notFound.bucket(CACHE).has(indexUrl), false);

  // 12. A deleted cache is not opened again, so an old worker cannot recreate it.
  const retired = boot(new Map([[indexUrl, () => response({ marker: 'network' })]]));
  const fromNetwork = await respond(retired, request(indexUrl));
  assert.equal(fromNetwork.body.marker, 'network');
  assert.deepEqual(retired.state.opens, []);
  if (fromNetwork.waited) await fromNetwork.waited;
  assert.equal(retired.stores.has(CACHE), false);

  // 13. Opening a cache that has no entries deletes it and uses the network.
  const emptied = boot(new Map([[indexUrl, () => response({ marker: 'network' })]]));
  emptied.bucket(CACHE);
  const dropped = await respond(emptied, request(indexUrl));
  assert.equal(dropped.body.marker, 'network');
  assert.deepEqual(emptied.state.opens, [CACHE]);
  if (dropped.waited) await dropped.waited;
  assert.equal(emptied.stores.has(CACHE), false);

  // 14. An integrity failure stops the other downloads and does not call skipWaiting.
  const many = Array.from({ length: 12 }, (_, index) => [
    `file-${index}.html`,
    index === 0 ? 'sha256-bad' : `sha256-${index}`,
  ]);
  let releaseHold;
  const hold = new Promise((resolve) => { releaseHold = resolve; });
  const routes = new Map(many.map(([file, integrity]) => {
    const url = SCOPE + file;
    if (integrity === 'sha256-bad') {
      return [url, () => Promise.reject(new TypeError('integrity mismatch'))];
    }
    return [url, () => hold.then(() => response({ marker: file }))];
  }));
  const mismatch = boot(routes, { precache: many, lazy: [] });
  await assert.rejects(() => fire(mismatch, 'install', {}), /integrity mismatch/);
  assert.equal(mismatch.state.skipped, 0);
  const requested = mismatch.calls.map((item) => item.url);
  assert.equal(requested.includes(SCOPE + 'file-0.html'), true);
  assert.equal(requested.includes(SCOPE + 'file-7.html'), true);
  assert.equal(requested.includes(SCOPE + 'file-8.html'), false);
  releaseHold();
  await new Promise((resolve) => setImmediate(resolve));
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(mismatch.calls.some((item) => item.url === SCOPE + 'file-8.html'), false);
  assert.equal(mismatch.bucket(CACHE).size, 0);

  // 15. A failed cache.put sets the stop flag and does not fetch the rest.
  const putFiles = Array.from({ length: 12 }, (_, index) => [`p${index}.html`, `sha256-${index}`]);
  let releasePut;
  const holdPut = new Promise((resolve) => { releasePut = resolve; });
  const putRoutes = new Map(putFiles.map(([file], index) => {
    const url = SCOPE + file;
    if (index === 0) return [url, () => response({ marker: file })];
    return [url, () => holdPut.then(() => response({ marker: file }))];
  }));
  const putFail = boot(putRoutes, { precache: putFiles, lazy: [] });
  putFail.state.putError = new Error('disk full');
  await assert.rejects(() => fire(putFail, 'install', {}), /disk full/);
  assert.equal(putFail.state.skipped, 0);
  assert.equal(putFail.calls.some((item) => item.url === SCOPE + 'p8.html'), false);
  releasePut();
  await new Promise((resolve) => setImmediate(resolve));
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(putFail.calls.some((item) => item.url === SCOPE + 'p8.html'), false);
  assert.equal(putFail.bucket(CACHE).size, 0);

  // 16. A page that loaded before the worker lists the files that it used.
  // The worker stores the lazy ones that it lacks, ignores the rest, and
  // replies once it has finished.
  const used = boot(new Map([[lazyUrl, () => response({ marker: 'font' })]]));
  used.bucket(CACHE).set(indexUrl, response({ marker: 'index' }));
  const replies = [];
  const port = { postMessage(message) { replies.push(message); } };
  await fire(used, 'message', {
    data: { type: 'store-used', paths: ['index.html', LAZY[0], LAZY[0], 'assets/scripts/other.js', 7, '../x'] },
    ports: [port],
  });
  assert.equal(used.bucket(CACHE).get(lazyUrl).marker, 'font');
  assert.deepEqual(used.calls.map((item) => item.url), [lazyUrl]);
  assert.deepEqual(replies, ['stored']);

  // Two lists at once (ready, then the takeover) share one download.
  let release;
  const held = new Promise((resolve) => { release = resolve; });
  const twice = boot(new Map([[lazyUrl, () => held.then(() => response({ marker: 'font' }))]]));
  twice.bucket(CACHE).set(indexUrl, response({ marker: 'index' }));
  const both = [];
  for (let n = 0; n < 2; n += 1) {
    const event = { data: { type: 'store-used', paths: [LAZY[0]] }, ports: [{ postMessage() {} }] };
    event.waitUntil = (promise) => { both.push(promise); };
    for (const fn of twice.listeners.message) fn(event);
  }
  await new Promise((resolve) => setImmediate(resolve));
  release();
  await Promise.all(both);
  assert.equal(twice.calls.length, 1);
  assert.equal(twice.bucket(CACHE).get(lazyUrl).marker, 'font');

  // A file that the cache holds is not fetched again.
  await fire(used, 'message', { data: { type: 'store-used', paths: [LAZY[0]] }, ports: [port] });
  assert.equal(used.calls.length, 1);
  assert.deepEqual(replies, ['stored', 'stored']);

  // A failed or redirected answer is not stored, and the page still gets its reply.
  for (const made of [() => response({ status: 404 }), () => response({ redirected: true }),
    () => { throw new TypeError('offline'); }]) {
    const failed = boot(new Map([[lazyUrl, made]]));
    failed.bucket(CACHE).set(indexUrl, response({ marker: 'index' }));
    const answers = [];
    await fire(failed, 'message', {
      data: { type: 'store-used', paths: [LAZY[0]] },
      ports: [{ postMessage(message) { answers.push(message); } }],
    });
    assert.equal(failed.bucket(CACHE).has(lazyUrl), false);
    assert.deepEqual(answers, ['stored']);
  }

  // Without this build's cache (deleted by a newer worker), nothing is
  // created or fetched.
  const gone = boot();
  const goneReplies = [];
  await fire(gone, 'message', {
    data: { type: 'store-used', paths: [LAZY[0]] },
    ports: [{ postMessage(message) { goneReplies.push(message); } }],
  });
  assert.equal(gone.stores.has(CACHE), false);
  assert.equal(gone.calls.length, 0);
  assert.deepEqual(goneReplies, ['stored']);

  // Other messages are ignored.
  const other = boot();
  other.bucket(CACHE).set(indexUrl, response({ marker: 'index' }));
  for (const fn of other.listeners.message) fn({ data: { type: 'other' }, ports: [], waitUntil() { throw new Error('waited'); } });
  for (const fn of other.listeners.message) fn({ data: null, ports: [], waitUntil() { throw new Error('waited'); } });
  assert.equal(other.calls.length, 0);

  console.log('Offline worker tests passed');
})().catch((error) => { console.error(error); process.exitCode = 1; });
