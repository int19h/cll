// Convert a batch of glossary TeX fragments to inline MathML.
const fs = require('node:fs');
const mathjaxRequire = require('./mathjax_require.cjs');
const operators = require('./mathml-operators.json');

const dependencies = process.env.CLL_MATHJAX_DIR;
const {load} = mathjaxRequire(dependencies);
const {mathjax} = load('@mathjax/src/js/mathjax.js');
const pinnedVersion = require('./weasyprint/package.json').dependencies['@mathjax/src'];
if (mathjax.version !== pinnedVersion) {
  throw new Error(`Glossary math needs MathJax ${pinnedVersion}. Found ${mathjax.version} in ${dependencies}.`);
}
const {TeX} = load('@mathjax/src/js/input/tex.js');
const {STATE} = load('@mathjax/src/js/core/MathItem.js');
const {SerializedMmlVisitor} = load('@mathjax/src/js/core/MmlTree/SerializedMmlVisitor.js');
const {liteAdaptor} = load('@mathjax/src/js/adaptors/liteAdaptor.js');
const {RegisterHTMLHandler} = load('@mathjax/src/js/handlers/html.js');
load('@mathjax/src/js/input/tex/ams/AmsConfiguration.js');

class DocBookMathML extends SerializedMmlVisitor {
  getAttributeList(node) {
    const attributes = super.getAttributeList(node);
    for (const name of Object.keys(attributes)) {
      // Strip MathJax's private attributes to satisfy the DocBook DTD.
      if (name.startsWith('data-')) delete attributes[name];
    }
    return attributes;
  }
}

RegisterHTMLHandler(liteAdaptor());
const document = mathjax.document('', {
  InputJax: new TeX({
    packages: ['base', 'ams'],
    formatError: (_jax, error) => { throw error; },
  }),
});
const visitor = new DocBookMathML();
const rowWrappers = ['math', 'mrow', 'inferredMrow', 'mstyle', 'TeXAtom'];

function checkMath(node, adjacent = '', visible = true) {
  if (node.isKind('merror') || node.attributes?.get('data-mjx-error')) {
    throw new Error('MathJax produced an error node');
  }
  if (node.attributes?.get('class') === 'MathJax_ref' && node.attributes.get('href') === '#') {
    throw new Error('MathJax could not resolve an equation reference');
  }
  if (node.isKind('mspace')) {
    if (node.attributes.get('linebreak') === 'newline') {
      throw new Error('A line break cannot be rendered reliably in inline math');
    }
    return '';
  }
  visible = visible && !node.isKind('mphantom');
  if (node.isToken) {
    if (!visible) return '';
    const text = adjacent + node.getText();
    if (text.includes('???')) throw new Error('MathJax produced a question-mark placeholder');
    return text.slice(-2);
  }

  // Only row wrappers preserve adjacency. Layout elements break the outer
  // run, and each of their operands starts a separate run.
  if (visible && rowWrappers.includes(node.kind)) {
    return node.childNodes.reduce((run, child) => checkMath(child, run), adjacent);
  }
  for (const child of node.childNodes) checkMath(child, '', visible);
  return '';
}

function hasContent(node) {
  return !rowWrappers.includes(node.kind) || node.childNodes.some(hasContent);
}

function visibleChildren(node) {
  return node.childNodes.filter(child => !operators.spaceLike.includes(child.kind));
}

function operatorToken(node) {
  if (!node || node.isKind('mo')) return node;
  if (operators.scripts.includes(node.kind)) return operatorToken(node.childNodes[0]);
  if (operators.singleItemRows.includes(node.kind)) {
    const items = visibleChildren(node);
    if (items.length === 1) return operatorToken(items[0]);
  }
}

function startsOperand(row, index) {
  if (index === 0) return true;
  const previous = operatorToken(row[index - 1]);
  if (!previous) return false;
  const form = previous.attributes.getExplicit('form');
  const symbol = previous.getText().trim();
  if (form === 'prefix') return true;
  if (form === 'postfix' || operators.postfix.includes(symbol) || /^[\p{Pe}\p{Pf}]+$/u.test(symbol)) return false;
  return !operators.symmetricFences.includes(symbol) || form === 'infix' || startsOperand(row, index - 1);
}

function markPrefixOperators(node) {
  if (operators.rows.includes(node.kind)) {
    const row = visibleChildren(node);
    row.slice(0, -1).forEach((item, index) => {
      const sign = operatorToken(item);
      if (!sign || !operators.signs.includes(sign.getText().trim()) || !startsOperand(row, index)) return;
      sign.attributes.set('form', 'prefix');
      sign.attributes.set('lspace', '0');
      sign.attributes.set('rspace', '0');
    });
  }
  node.childNodes.forEach(markPrefixOperators);
}

function toMathML(tex) {
  const node = document.convert(tex, {display: false, end: STATE.COMPILED});
  if (node.attributes.get('display') === 'block') throw new Error('Expected inline TeX, not a display environment');
  if (!hasContent(node)) throw new Error('TeX produced an empty expression');
  checkMath(node);
  markPrefixOperators(node);
  return visitor.visitTree(node);
}

if (require.main === module) {
  try {
    const inputs = JSON.parse(fs.readFileSync(0, 'utf8'));
    const expressions = inputs.map(({word, tex, source = tex}) => {
      try {
        return toMathML(tex);
      } catch (error) {
        throw new Error(`${word}: $${source}$: ${error.message}`);
      }
    });
    process.stdout.write(JSON.stringify(expressions));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}

module.exports = {toMathML};
