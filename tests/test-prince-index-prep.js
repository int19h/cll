#!/usr/bin/env node
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
function target(className, parentNode = null) {
  return { parentNode, getAttribute: name => name === 'class' ? className : null };
}
function span(className, text) {
  const attrs = {class: className};
  return {
    nodeName: 'SPAN', text, setAttribute: (name, value) => { attrs[name] = value; },
    getAttribute: name => attrs[name] ?? null
  };
}
function link(href) { return { nodeName: 'A', getAttribute: name => name === 'href' ? href : null }; }
function textNode(text) { return { nodeName: '#text', nodeType: 3, nodeValue: text }; }
function entry(label, hrefs, spans = []) {
  const term = span('', label.trim().replace(/[:,]$/, ''));
  term.setAttribute('lang', 'jbo');
  const separator = label.slice(term.text.length);
  const nodes = [term, textNode(separator), ...hrefs.map(link), ...spans];
  for (const node of nodes) {
    Object.defineProperty(node, 'nextSibling', {
      get: () => nodes[nodes.indexOf(node) + 1] ?? null
    });
  }
  return {
    nodeName: 'DT', term, childNodes: nodes,
    getElementsByTagName: tag => nodes.filter(node => node.nodeName.toLowerCase() === tag),
    get textContent() { return nodes.map(node => node.nodeValue ?? node.text ?? '').join(''); },
    get lastChild() { return nodes.at(-1); },
    appendChild(node) {
      if (nodes.includes(node)) this.removeChild(node);
      nodes.push(node);
      return node;
    },
    removeChild(node) {
      const at = nodes.indexOf(node);
      assert.notEqual(at, -1);
      nodes.splice(at, 1);
    },
    get nextElementSibling() {
      const siblings = this.parentNode.children;
      return siblings[siblings.indexOf(this) + 1] || null;
    }
  };
}
function index(entries) {
  const list = { children: entries, removeChild: child => list.children.splice(list.children.indexOf(child), 1) };
  for (const row of entries) row.parentNode = list;
  return { list, getElementsByTagName: () => list.children.filter(row => row.nodeName === 'DT') };
}
const hidden = target('extra\tdisplay-none\nother');
const targets = { hidden: target('', hidden), hidden2: target('display-none'), visible: target(''), zero: target('not-display-none') };
const mixed = entry('mixed, ', ['#hidden', '#visible', '#hidden2']);
const onlyHidden = entry('hidden, ', ['#hidden']);
const nextHidden = entry('next hidden, ', ['#hidden2']);
const missing = entry('missing, ', ['#missing']);
const zero = entry('word0, ', ['#zero']);
const first = index([mixed, onlyHidden, nextHidden, missing, zero]);
const secondVisible = entry('second, ', ['#visible']);
const second = index([secondVisible]);
const context = {
  Prince: { addScriptFunc() {} }, window: { addEventListener() {} },
  document: {
    getElementById: id => targets[id] || null, getElementsByClassName: () => [first, second],
    createTextNode: textNode, createElement: () => span('', '')
  }
};
vm.createContext(context);
vm.runInContext(fs.readFileSync(path.join(__dirname, '../scripts/prince_shave_index.js'), 'utf8'), context);
assert.equal(context.hidden_index_target(link('#hidden')), true);
assert.equal(context.hidden_index_target(link('#hidden2')), true);
assert.equal(context.hidden_index_target(link('#visible')), false);
assert.equal(context.hidden_index_target(link('#missing')), false, 'unknown targets reach the final audit');
assert.equal(context.hidden_index_target(link('other.html#hidden')), false);
context.prep_index();
assert.deepEqual(first.list.children, [mixed, missing, zero]);
const pages = row => row.getElementsByTagName('span').find(node => node.getAttribute('class') === 'index-pages');
const counters = row => pages(row).getAttribute('style');
assert.ok(counters(mixed).includes('url(#visible)'));
assert.ok(!counters(mixed).includes('#hidden'));
assert.equal(mixed.childNodes[0], mixed.term);
assert.equal(mixed.term.getAttribute('lang'), 'jbo');
assert.ok(counters(missing).includes('#missing'));
assert.ok(counters(zero).includes('#zero'));
assert.ok(counters(secondVisible).includes('#visible'));

const heading = entry('heading, ', ['#hidden']);
const details = { nodeName: 'DD', textContent: 'visible subentry' };
const nested = index([heading, details]);
context.document.getElementsByClassName = () => [nested];
context.prep_index();
assert.equal(heading.textContent, 'heading');
assert.equal(nested.list.children.length, 2);
const emptyHeading = entry('empty, ', ['#hidden']);
const empty = index([emptyHeading, { nodeName: 'DD', textContent: ' \n' }]);
context.document.getElementsByClassName = () => [empty];
context.prep_index();
assert.equal(empty.list.children.length, 0);

// A see entry, as DocBook XSL writes it: a dt with no page links and an
// empty dd. It is a cross-reference, so it must survive (issue #9).
const see = entry('masses ', [], [span('index-see', '(see groups)')]);
const seeAlso = entry('', [], [span('index-seealso', '(see also groups)')]);
const linkless = entry('nothing ', []);
const crossRefs = index([see, { nodeName: 'DD', textContent: '' }, seeAlso, { nodeName: 'DD', textContent: '' }, linkless, { nodeName: 'DD', textContent: '' }]);
context.document.getElementsByClassName = () => [crossRefs];
context.prep_index();
assert.deepEqual(crossRefs.list.children.filter(row => row.nodeName === 'DT'), [see, seeAlso], 'see entries stay, an empty entry goes');
assert.equal(crossRefs.list.children.length, 4);
assert.equal(pages(see), undefined, 'a see entry without page links is left as written');
const pagesAndSee = entry('groups: ', ['#visible'], [span('index-see', '(see sets)')]);
const hiddenAndSee = entry('hidden see: ', ['#hidden'], [span('index-see', '(see visible)')]);
const seeText = pagesAndSee.lastChild;
context.document.getElementsByClassName = () => [index([pagesAndSee, hiddenAndSee])];
context.prep_index();
assert.ok(counters(pagesAndSee).endsWith('url(#visible), page))'));
assert.equal(pagesAndSee.lastChild, seeText, 'the see span itself goes back into the entry');
assert.equal(pagesAndSee.textContent, 'groups:  (see sets)');
assert.equal(hiddenAndSee.textContent, 'hidden see (see visible)', 'hidden pages go, the see text stays');
console.log('Prince index preparation tests passed');
