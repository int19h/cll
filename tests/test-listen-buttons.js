#!/usr/bin/env node
// Unit test of assets/scripts/sance-next.js, the listen buttons of the HTML
// book, with a small stand-in for the DOM. tests/browser-listen.cjs checks
// the same buttons in real browsers.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

class Element extends EventTarget {
  constructor(tag, attributes = {}, text = '') {
    super();
    this.localName = tag;
    this.attributes = new Map(Object.entries(attributes));
    this.children = [];
    this.parentNode = null;
    this.text = text;
    this.style = {};
    this.disabled = false;
  }
  get className() { return this.getAttribute('class') || ''; }
  set className(value) { this.attributes.set('class', value); }
  get lang() { return this.getAttribute('lang') || ''; }
  set lang(value) { this.attributes.set('lang', value); }
  get title() { return this.getAttribute('title') || ''; }
  set title(value) { this.attributes.set('title', value); }
  get textContent() { return this.text + this.children.map(child => child.textContent).join(''); }
  getAttribute(name) { return this.attributes.has(name) ? this.attributes.get(name) : null; }
  setAttribute(name, value) { this.attributes.set(name, String(value)); }
  setAttributeNS(_namespace, name, value) { this.setAttribute(name, value); }
  hasAttribute(name) { return this.attributes.has(name); }
  appendChild(child) {
    if (child.parentNode) child.parentNode.removeChild(child);
    child.parentNode = this;
    this.children.push(child);
    return child;
  }
  removeChild(child) {
    this.children = this.children.filter(other => other !== child);
    child.parentNode = null;
    return child;
  }
  matches(compound) {
    const match = /^([a-z]*)((?:\.[a-z-]+)*)(?:\[([a-z-]+)\])?$/.exec(compound);
    assert(match, `unsupported selector ${compound}`);
    const [, tag, classes, attribute] = match;
    const own = this.className.split(/\s+/);
    return (!tag || tag === this.localName) &&
      classes.split('.').filter(Boolean).every(name => own.includes(name)) &&
      (!attribute || this.hasAttribute(attribute));
  }
  descendants() { return this.children.flatMap(child => [child, ...child.descendants()]); }
  // Enough of querySelectorAll for the script: "A", "A > B", ":scope > B".
  querySelectorAll(selector) {
    const parts = selector.split('>').map(part => part.trim());
    if (parts[0] === ':scope') return this.children.filter(child => child.matches(parts[1]));
    return this.descendants().filter(node => node.matches(parts.at(-1)) &&
      (parts.length === 1 || (node.parentNode && node.parentNode.matches(parts[0]))));
  }
  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
  contains(node) {
    for (let current = node; current; current = current.parentNode) if (current === this) return true;
    return false;
  }
  click() { this.dispatchEvent(new Event('click')); }
}

const unavailable = button => button.getAttribute('aria-disabled') === 'true';

function setup({opus = true, readyState = 'loading'} = {}) {
  const audios = [];
  const control = {start: () => Promise.resolve()};
  const body = new Element('body');
  const example = (name, number) => {
    const div = body.appendChild(new Element('div', name ? {class: 'example', 'data-audio': name} : {class: 'example'}));
    div.appendChild(new Element('div', {class: 'example-title'}, `Example ${number}. `));
    return div;
  };
  const recorded = example('4.1.ogg', '4.1');
  const shifted = example('6.65.ogg', '6.60');
  const silent = example(null, '2.1');
  const entry = body.appendChild(new Element('dt', {id: 'valsi-kaha'}));
  const term = entry.appendChild(new Element('span', {class: 'glossterm', lang: 'jbo'}, "ka'a"));
  term.appendChild(new Element('span', {class: 'guibutton', lang: 'en'}, 'kaha'));

  class Audio extends EventTarget {
    constructor(src) {
      super();
      this.src = src;
      this.plays = 0;
      this.paused = true;
      audios.push(this);
    }
    play() { this.plays++; this.paused = false; return control.start(); }
    pause() { this.paused = true; }
  }
  const document = {
    readyState,
    listeners: [],
    addEventListener(type, listener) { if (type === 'DOMContentLoaded') this.listeners.push(listener); },
    createElement(tag) {
      const element = new Element(tag);
      if (tag === 'audio') element.canPlayType = type => (opus && type.includes('opus') ? 'maybe' : '');
      return element;
    },
    createElementNS: (_namespace, tag) => new Element(tag),
    querySelectorAll: selector => body.querySelectorAll(selector),
    contains: node => body.contains(node),
  };
  const window = {};
  const context = {window, document, Audio, encodeURIComponent, console};
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../assets/scripts/sance-next.js'), 'utf8'), context);
  return {
    window, document, audios, body, recorded, shifted, silent, term, control,
    load() { for (const listener of document.listeners) listener(); },
  };
}

const settle = () => new Promise(setImmediate);
const pressed = button => button.getAttribute('aria-pressed');
const listenButtons = node => node.descendants().filter(child => child.localName === 'button');

(async () => {
  // The buttons appear at load, and no recording is requested before a press.
  const page = setup();
  assert.equal(listenButtons(page.body).length, 0, 'no button before the document is parsed');
  page.load();
  assert.equal(page.audios.length, 0, 'the load requested a recording');
  const [exampleButton] = listenButtons(page.recorded);
  assert(exampleButton, 'the recorded example has no button');
  const tools = exampleButton.parentNode;
  assert.equal(tools.className, 'example-tools');
  assert.equal(tools.parentNode, page.recorded.children[0], 'the tools are not in the title line');
  assert.equal(listenButtons(page.silent).length, 0, 'an example without a recording has a button');
  assert.equal(exampleButton.getAttribute('aria-label'), 'Listen to Example 4.1');
  assert.equal(exampleButton.title, 'Listen to Example 4.1');
  assert.equal(exampleButton.type, 'button');
  assert.equal(exampleButton.lang, 'en');
  assert.equal(exampleButton.getAttribute('xml:lang'), 'en');
  assert.equal(pressed(exampleButton), 'false');
  assert.equal(exampleButton.children[0].localName, 'svg');
  assert.equal(exampleButton.children[0].getAttribute('aria-hidden'), 'true');

  // When an example's printed number differs from its recording filename, the
  // button takes its accessible name from the printed title and plays the file
  // named in data-audio.
  const [shiftedButton] = listenButtons(page.shifted);
  assert(shiftedButton, 'the shifted recorded example has no button');
  assert.equal(shiftedButton.getAttribute('aria-label'), 'Listen to Example 6.60');
  assert.equal(shiftedButton.title, 'Listen to Example 6.60');
  shiftedButton.click();
  assert.equal(page.audios.at(-1).src, 'assets/media/examples/6.65.ogg');
  page.audios.at(-1).dispatchEvent(new Event('ended'));
  page.audios.length = 0;

  // The glossary marker becomes a button after the headword.
  const [termButton] = listenButtons(page.term);
  assert.equal(page.term.querySelectorAll('.guibutton').length, 0, 'the marker stayed');
  assert.equal(termButton.getAttribute('aria-label'), "Listen to ka'a");
  assert.equal(termButton.className, 'cll-tool cll-tool-inline cll-listen');
  assert.equal(page.term.style.whiteSpace, 'nowrap');

  // A press plays, a second press stops, and the end of a recording resets.
  exampleButton.click();
  assert.equal(page.audios.length, 1);
  assert.equal(page.audios[0].src, 'assets/media/examples/4.1.ogg');
  assert.equal(page.audios[0].plays, 1);
  assert.equal(pressed(exampleButton), 'true');
  exampleButton.click();
  assert(page.audios[0].paused);
  assert.equal(pressed(exampleButton), 'false');
  assert.equal(page.audios.length, 1, 'the stop press started a recording');
  exampleButton.click();
  assert.equal(page.audios.length, 2);
  page.audios[1].dispatchEvent(new Event('ended'));
  assert.equal(pressed(exampleButton), 'false');

  // A pause from elsewhere, such as the system media controls, resets the
  // button, and the next press starts the recording again.
  exampleButton.click();
  assert.equal(pressed(exampleButton), 'true');
  page.audios.at(-1).paused = true;
  page.audios.at(-1).dispatchEvent(new Event('pause'));
  assert.equal(pressed(exampleButton), 'false', 'a pause left the button pressed');
  const audiosBefore = page.audios.length;
  exampleButton.click();
  assert.equal(page.audios.length, audiosBefore + 1, 'the press after a pause did not play');
  page.audios.at(-1).dispatchEvent(new Event('ended'));

  // A click that another handler canceled does nothing. word-cards.js
  // cancels a click that the browser moved onto the button from a tap on
  // the card text. It neither starts nor stops a recording.
  const canceledClick = () => {
    const event = new Event('click', {cancelable: true});
    event.preventDefault();
    return event;
  };
  const before = page.audios.length;
  exampleButton.dispatchEvent(canceledClick());
  assert.equal(page.audios.length, before, 'a canceled click started a recording');
  assert.equal(pressed(exampleButton), 'false', 'a canceled click pressed the button');
  exampleButton.click();
  exampleButton.dispatchEvent(canceledClick());
  assert.equal(pressed(exampleButton), 'true', 'a canceled click stopped the recording');
  assert(!page.audios.at(-1).paused, 'a canceled click paused the recording');
  page.audios.at(-1).dispatchEvent(new Event('ended'));

  // A press on another button stops the first recording.
  exampleButton.click();
  const exampleAudio = page.audios.at(-1);
  termButton.click();
  assert(exampleAudio.paused, 'the first recording still plays');
  assert.equal(pressed(exampleButton), 'false');
  assert.equal(pressed(termButton), 'true');
  assert.equal(page.audios.at(-1).src, 'assets/media/vreji/kaha.mp3');

  // A word card button for the playing word shows the state, and a card that
  // closes does not stop the recording.
  const card = page.body.appendChild(new Element('span', {class: 'word-card'}));
  const cardButton = page.window.CLL_LISTEN.word('kaha.mp3', "ka'a");
  card.appendChild(cardButton);
  assert.equal(cardButton.getAttribute('aria-label'), "Listen to ka'a");
  assert.equal(cardButton.className, 'cll-tool cll-listen');
  assert.equal(pressed(cardButton), 'true');
  page.body.removeChild(card);
  assert(!page.audios.at(-1).paused, 'closing the card stopped the recording');
  page.audios.at(-1).dispatchEvent(new Event('ended'));
  assert.equal(pressed(termButton), 'false');

  // A refused start leaves the recording available. A stop before the
  // start resolves is not a failure. An unsupported format is one.
  for (const [name, disables] of [['NotAllowedError', false], ['AbortError', false], ['NotSupportedError', true]]) {
    const refused = setup();
    refused.load();
    const [button] = listenButtons(refused.recorded);
    refused.control.start = () => Promise.reject(Object.assign(new Error(name), {name}));
    button.click();
    assert.equal(pressed(button), 'true');
    await settle();
    assert.equal(unavailable(button), disables, `${name} must ${disables ? '' : 'not '}disable the button`);
    assert.equal(pressed(button), 'false', `${name} left the button pressed`);
  }

  // A recording that does not load disables its buttons, also later ones.
  const broken = setup();
  broken.load();
  const [brokenButton] = listenButtons(broken.term);
  brokenButton.click();
  broken.audios[0].dispatchEvent(new Event('error'));
  assert.equal(unavailable(brokenButton), true);
  // The button keeps its focus: it is not disabled for the browser.
  assert.equal(brokenButton.disabled, false, 'the disabled property moves focus away');
  assert.equal(brokenButton.title, 'Recording not available');
  assert.equal(pressed(brokenButton), 'false');
  const lateButton = broken.window.CLL_LISTEN.word('kaha.mp3', "ka'a");
  assert.equal(unavailable(lateButton), true);
  assert.equal(lateButton.disabled, false);
  lateButton.click();
  brokenButton.click();
  assert.equal(brokenButton.title, 'Recording not available');
  assert.equal(broken.audios.length, 1, 'a disabled button requested the recording');

  // A browser without Ogg Opus gets no example buttons, but glossary buttons.
  const noOpus = setup({opus: false});
  noOpus.load();
  assert.equal(listenButtons(noOpus.recorded).length, 0);
  assert.equal(listenButtons(noOpus.term).length, 1);

  // The script also starts when the document is already parsed.
  const late = setup({readyState: 'interactive'});
  assert.equal(late.document.listeners.length, 0);
  assert.equal(listenButtons(late.recorded).length, 1);
  // The copy button of issue #484 shares the frame and comes first.
  const shared = setup();
  const sharedTools = shared.recorded.children[0].appendChild(new Element('span', {class: 'example-tools'}));
  const copy = sharedTools.appendChild(new Element('button', {class: 'cll-tool cll-copy'}));
  shared.load();
  assert.equal(shared.recorded.querySelectorAll('.example-title > .example-tools').length, 1);
  assert.deepEqual(sharedTools.children.map(child => child.className), [copy.className, 'cll-tool cll-listen']);
  console.log('Listen button tests passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
