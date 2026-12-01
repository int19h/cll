// Convert a batch of glossary TeX fragments to inline MathML.
const fs = require('node:fs');
const mathjaxRequire = require('./mathjax_require.cjs');
const {signForms} = require('./mathml-signs.cjs');

const dependencies = process.env.CLL_MATHJAX_DIR;
const {load} = mathjaxRequire(dependencies);
const {mathjax} = load('@mathjax/src/js/mathjax.js');
const pinnedVersion = require('./weasyprint/package.json').dependencies['@mathjax/src'];
if (mathjax.version !== pinnedVersion) {
  throw new Error(`Glossary math needs MathJax ${pinnedVersion}. Found ${mathjax.version} in ${dependencies}.`);
}
const {TeX} = load('@mathjax/src/js/input/tex.js');
const {STATE} = load('@mathjax/src/js/core/MathItem.js');
const {TEXCLASS} = load('@mathjax/src/js/core/MmlTree/MmlNode.js');
const {SerializedMmlVisitor} = load('@mathjax/src/js/core/MmlTree/SerializedMmlVisitor.js');
const {liteAdaptor} = load('@mathjax/src/js/adaptors/liteAdaptor.js');
const {RegisterHTMLHandler} = load('@mathjax/src/js/handlers/html.js');
load('@mathjax/src/js/input/tex/ams/AmsConfiguration.js');

// Geometry and operator presentation for the base and AMS TeX packages.
const presentationAttributes = new Set([
  'accent', 'accentunder', 'align', 'alignmentscope', 'bevelled', 'columnalign',
  'columnlines', 'columnspacing', 'columnspan', 'columnwidth', 'denomalign',
  'depth', 'displaystyle', 'equalcolumns', 'equalrows', 'fence', 'form',
  'frame', 'framespacing', 'groupalign', 'height', 'indentshift', 'largeop',
  'linebreak', 'linebreakmultchar', 'linebreakstyle', 'linethickness',
  'lspace', 'mathsize', 'mathvariant', 'maxsize', 'minlabelspacing', 'minsize',
  'movablelimits', 'notation', 'numalign', 'rowalign', 'rowlines', 'rowspacing',
  'rowspan', 'rspace', 'scriptlevel', 'scriptminsize', 'scriptsizemultiplier',
  'separator', 'side', 'stretchy', 'subscriptshift', 'superscriptshift',
  'symmetric', 'voffset', 'width',
]);

class DocBookMathML extends SerializedMmlVisitor {
  getAttributeList(node) {
    const attributes = super.getAttributeList(node);
    for (const name of Object.keys(attributes)) {
      // Both DocBook and the cards consume this output. Keep layout
      // attributes and the root namespace, independent of the TeX source.
      if (name === 'xmlns' && node.kind === 'math' &&
          attributes[name] === 'http://www.w3.org/1998/Math/MathML') continue;
      if (!presentationAttributes.has(name)) delete attributes[name];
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
  if (['newline', 'indentingnewline'].includes(node.attributes?.get('linebreak'))) {
    throw new Error('A line break cannot be rendered reliably in inline math');
  }
  if (node.isKind('mspace')) return '';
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

function describeNode(node) {
  const texClass = node.getProperty('texClass');
  return {
    node,
    kind: node.kind,
    text: node.isToken ? node.getText().trim() : '',
    form: node.attributes?.getExplicit('form'),
    separator: node.attributes?.getExplicit('separator') === true,
    namedOperator: texClass === TEXCLASS.OP,
    fence: texClass === TEXCLASS.OPEN ? 'opening' : texClass === TEXCLASS.CLOSE ? 'closing' : undefined,
    children: node.isToken ? [] : node.childNodes.map(describeNode),
  };
}

function markSigns(root) {
  for (const [{node}, form] of signForms(describeNode(root))) {
    node.attributes.set('form', form);
    node.attributes.set('lspace', '0');
    node.attributes.set('rspace', '0');
  }
}

function toMathML(tex) {
  const node = document.convert(tex, {display: false, end: STATE.COMPILED});
  if (node.attributes.get('display') === 'block') throw new Error('Expected inline TeX, not a display environment');
  if (!hasContent(node)) throw new Error('TeX produced an empty expression');
  checkMath(node);
  markSigns(node);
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
