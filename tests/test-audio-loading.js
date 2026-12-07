#!/usr/bin/env node
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

class Element extends EventTarget {
  constructor(text = '') {
    super();
    this.innerText = text;
    this.children = [];
    this.parentNode = null;
    this.style = {};
    this.attributes = new Map();
  }
  appendChild(child) { child.parentNode = this; this.children.push(child); return child; }
  append(child) { this.appendChild(child); }
  getAttribute(name) { return this.attributes.get(name) ?? null; }
  hasAttribute(name) { return this.attributes.has(name); }
  setAttributeNS(_namespace, name, value) { this.attributes.set(name, value); }
  get lang() { return this.getAttribute('lang') || ''; }
  set lang(value) { this.attributes.set('lang', value); }
  closest(selector) {
    for (let node = this; node; node = node.parentNode) if (node.selector === selector) return node;
    return null;
  }
  replaceWith(other) {
    const parent = this.parentNode;
    parent.children[parent.children.indexOf(this)] = other;
    other.parentNode = parent;
    this.parentNode = null;
  }
  remove() { this.parentNode.children = this.parentNode.children.filter(child => child !== this); this.parentNode = null; }
}
function setup(fetchImpl = async () => ({ status: 200 })) {
  const audios = [], timers = new Map(), requests = [];
  let nextTimer = 0, ready;
  class Audio extends Element {
    constructor(src) { super(); this.src = src; this.plays = 0; audios.push(this); }
    play() { this.plays++; }
  }
  const box = new Element();
  const words = ['badri', 'bajra'].map(text => {
    const link = box.appendChild(new Element());
    link.selector = 'a.glossterm';
    return link.appendChild(new Element(text));
  });
  const exampleParent = new Element();
  const example = exampleParent.appendChild(new Element('Example\u00a01.\u00a0'));
  const termParent = new Element();
  const term = termParent.appendChild(new Element('klama'));
  term.lang = 'en';
  term.setAttributeNS('http://www.w3.org/XML/1998/namespace', 'xml:lang', 'en');
  const context = {
    encodeURIComponent, Audio, AbortController,
    setTimeout: callback => { timers.set(++nextTimer, callback); return nextTimer; },
    clearTimeout: id => timers.delete(id),
    fetch: (url, options) => { requests.push(url); return fetchImpl(url, options); },
    document: {
      location: { href: 'http://localhost/chapter.html' },
      createElement: () => new Element(),
      addEventListener: (name, callback) => { ready = callback; },
      querySelectorAll: selector => selector === 'em.glossterm' ? words
        : selector === '.example > .example-title' ? [example] : [term]
    }
  };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../assets/scripts/sance-next.js'), 'utf8'), context);
  return { context, audios, timers, requests, box, words, example, term, termParent, ready: () => ready() };
}
const flush = () => new Promise(setImmediate);
async function settles(promise) {
  await Promise.race([promise, new Promise((_, reject) => setTimeout(() => reject(new Error('audio operation did not settle')), 100))]);
}
(async () => {
  // A successful HEAD followed by a media error must settle.
  const failed = setup();
  const operation = failed.context.processNode('/bad.mp3', failed.words[0], 'badri', () => assert.fail('failed media gets no control'));
  await flush();
  failed.audios[0].dispatchEvent(new Event('error'));
  await settles(operation);
  assert.equal(failed.timers.size, 0);

  // Preserve both links and bind each button to its own Audio object.
  const shared = setup();
  for (const word of shared.words) {
    shared.context.funcContentGloss(shared.context.pronunciationGroup(word), new shared.context.Audio());
  }
  assert.equal(shared.box.children.length, 2);
  const buttons = shared.box.children.map((group, index) => {
    assert.equal(group.style.whiteSpace, 'nowrap');
    const [link, audio, button] = group.children;
    assert.equal(link, shared.words[index].parentNode);
    assert.equal(audio, shared.audios[index]);
    assert.equal(button.className, 'tutci');
    return button;
  });
  buttons[1].dispatchEvent(new Event('click'));
  assert.equal(shared.audios[0].plays, 0);
  assert.equal(shared.audios[1].plays, 1);

  // Timeout includes a HEAD request that never responds, and late success is inert.
  let respond;
  const timeout = setup(() => new Promise(resolve => { respond = resolve; }));
  const timed = timeout.context.processNode('/slow.mp3', timeout.words[0], 'slow', () => assert.fail('late result'));
  for (const callback of [...timeout.timers.values()]) callback();
  await settles(timed);
  respond({ status: 200 });
  await flush();
  assert.equal(timeout.audios.length, 0);

  const stalled = setup();
  const waiting = stalled.context.processNode('/stall.mp3', stalled.words[0], 'stall', () => assert.fail('late media event'));
  await flush();
  for (const callback of [...stalled.timers.values()]) callback();
  await settles(waiting);
  stalled.audios[0].dispatchEvent(new Event('canplaythrough'));

  for (const fetchImpl of [async () => ({ status: 404 }), async () => { throw new Error('network'); }]) {
    const missing = setup(fetchImpl);
    await settles(missing.context.processNode('/missing', missing.words[0], 'missing', () => assert.fail('missing media')));
  }

  // The complete loader starts unrelated files and reaches guibutton controls.
  const complete = setup();
  const loading = complete.ready();
  await flush();
  assert.equal(complete.requests.length, 3);
  const pendingGroup = complete.words[1].parentNode.parentNode;
  assert.equal(pendingGroup.parentNode, complete.box);
  assert.equal(pendingGroup.children.length, 1);
  assert.equal(pendingGroup.style.whiteSpace, undefined);
  complete.audios[0].dispatchEvent(new Event('error'));
  complete.audios[1].dispatchEvent(new Event('canplaythrough'));
  complete.audios[1].dispatchEvent(new Event('canplaythrough'));
  complete.audios[2].dispatchEvent(new Event('canplaythrough'));
  await settles(loading);
  assert.equal(complete.term.parentNode, null);
  assert.equal(complete.termParent.style.whiteSpace, 'nowrap');
  const [control] = complete.termParent.children;
  assert.equal(control.lang, 'en');
  assert.equal(control.getAttribute('xml:lang'), 'en');
  control.dispatchEvent(new Event('click'));
  assert.equal(complete.audios.at(-1).src, './assets/media/vreji/klama.mp3');
  assert.equal(complete.audios.at(-1).plays, 1);
  assert.equal(complete.words[1].parentNode.parentNode, pendingGroup);
  assert.equal(pendingGroup.children[2].className, 'tutci');
  assert.equal(complete.example.children.length, 2);
  assert.equal(complete.example.children[1].className, 'tutci tutci-mupli');
  assert.equal(complete.timers.size, 0);
  console.log('Audio loading tests passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
