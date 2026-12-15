/* Registers the offline reader (service worker) of this copy of the book. */
(function () {
  'use strict';
  if (!('serviceWorker' in navigator) || !window.isSecureContext) { return; }
  if (location.protocol !== 'https:' && location.protocol !== 'http:') { return; }
  var script = document.currentScript;
  if (!script || !script.src) { return; }
  // This file is <book folder>/assets/scripts/offline.js.
  var root = new URL('../../', script.src).href;
  // Pages outside the book folder (the comparison pages) load this file
  // too. They must not install the book.
  if (new URL('./', location.href).href !== root) { return; }
  function add(paths, href, base) {
    var url;
    try { url = new URL(href, base); } catch (error) { return; }
    url.search = '';
    url.hash = '';
    if (url.href.indexOf(root) === 0) { paths.push(url.href.slice(root.length)); }
  }
  // The fonts of the @font-face rules whose family this page has loaded.
  // A browser can reuse a font that an earlier page loaded without a new
  // request, so the list of fetched files can lack it.
  function usedFonts(paths) {
    if (!document.fonts || !document.fonts.forEach) { return; }
    var loaded = {};
    document.fonts.forEach(function (face) {
      if (face.status === 'loaded') { loaded[face.family.replace(/["']/g, '')] = true; }
    });
    function scan(rules, base) {
      for (var i = 0; i < rules.length; i += 1) {
        var rule = rules[i];
        if (rule.cssRules) { scan(rule.cssRules, base); }
        if (!rule.style || !window.CSSFontFaceRule || !(rule instanceof CSSFontFaceRule)) { continue; }
        var family = rule.style.getPropertyValue('font-family').replace(/["']/g, '').trim();
        if (!loaded[family]) { continue; }
        var src = rule.style.getPropertyValue('src');
        var pattern = /url\(\s*(["']?)([^"')]+)\1\s*\)/g;
        var match;
        while ((match = pattern.exec(src))) { add(paths, match[2], base); }
      }
    }
    for (var i = 0; i < document.styleSheets.length; i += 1) {
      var sheet = document.styleSheets[i];
      var rules;
      try { rules = sheet.cssRules; } catch (error) { continue; }
      if (rules) { scan(rules, sheet.href || location.href); }
    }
  }
  // The files of the book folder that this page has fetched or uses.
  function usedPaths() {
    var paths = [];
    if (window.performance && performance.getEntriesByType) {
      performance.getEntriesByType('resource').forEach(function (entry) {
        add(paths, entry.name, location.href);
      });
    }
    usedFonts(paths);
    return paths;
  }
  // This page fetched its files before the worker existed, or before a
  // new worker replaced the old one and its saved copy. The new worker did
  // not see those requests. Files that the worker stores only on first use
  // (the Chinese and Korean fonts) would then stay out of the offline copy.
  // Tell the worker which files the page used, and wait until it has
  // stored them, or for 30 seconds at most.
  var told = [];
  function storeUsed(worker) {
    if (!worker || !window.MessageChannel) { return null; }
    // On the first visit, the worker takes the page over as soon as it is
    // ready, so both paths below reach the same worker. Tell it once.
    for (var i = 0; i < told.length; i += 1) {
      if (told[i].worker === worker) { return told[i].done; }
    }
    var entry = { worker: worker, done: null };
    told.push(entry);
    var fonts = document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve();
    entry.done = fonts.then(function () {
      var paths = usedPaths();
      if (!paths.length) { return null; }
      return new Promise(function (resolve) {
        var channel = new MessageChannel();
        var timer;
        function finish() {
          clearTimeout(timer);
          channel.port1.close();
          resolve();
        }
        timer = setTimeout(finish, 30000);
        channel.port1.onmessage = finish;
        worker.postMessage({ type: 'store-used', paths: paths }, [channel.port2]);
      });
    });
    return entry.done;
  }
  function register() {
    // Check at registration time, including a later load event.
    if (navigator.connection && navigator.connection.saveData) { return; }
    if (navigator.serviceWorker.addEventListener) {
      // A new worker takes over this page after an update.
      navigator.serviceWorker.addEventListener('controllerchange', function () {
        var done = storeUsed(navigator.serviceWorker.controller);
        if (done) { done.catch(function () {}); }
      });
    }
    navigator.serviceWorker.register(root + 'sw.js').then(function () {
      return navigator.serviceWorker.ready;
    }).then(function (registration) {
      return storeUsed(registration && registration.active);
    }).then(function () {
      document.documentElement.setAttribute('data-offline', 'ready');
    }).catch(function () {});
  }
  if (document.readyState === 'complete') { register(); }
  else { window.addEventListener('load', register); }
}());
