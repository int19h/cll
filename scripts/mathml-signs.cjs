// The glossary converter and the chapter lint both use these operand rules.
const signs = new Set(['+', '−', '±', '∓']);
const rows = new Set([
  'math', 'mmlmath', 'mmlinlinemath', 'mrow', 'inferredMrow', 'mstyle', 'TeXAtom',
  'msqrt', 'mtd', 'mphantom', 'mpadded', 'menclose',
]);
const wrappers = new Set(['mrow', 'inferredMrow', 'mstyle', 'TeXAtom', 'mpadded']);
const embellished = new Set([
  'msub', 'msup', 'msubsup', 'munder', 'mover', 'munderover', 'mmultiscripts', 'mfrac',
]);
const spaces = new Set(['mspace', 'maligngroup', 'malignmark', 'mphantom']);
const postfix = new Set(['!', '!!', '%', '‰', '‱', '°', '′', '″', '‴', '⁗', '‵', '‶', '‷']);
const prefixOperators = /^[¬∀∃∄∑∏∐∫-∳√∛∜]$/u;
const functions = new Set([
  'arcsin', 'arccos', 'arctan', 'arg', 'cos', 'cosh', 'cot', 'coth', 'csc', 'deg',
  'det', 'dim', 'exp', 'gcd', 'hom', 'inf', 'ker', 'lg', 'lim', 'ln', 'log', 'max',
  'min', 'Pr', 'sec', 'sin', 'sinh', 'sup', 'tan', 'tanh',
]);

function visible(node) {
  if (spaces.has(node.kind)) return false;
  if (node.kind === 'mtext') return node.text !== '';
  return !wrappers.has(node.kind) || node.children.some(visible);
}

function core(node) {
  if (embellished.has(node.kind) && node.children.length) {
    const base = core(node.children[0]);
    return node.kind === 'mfrac' && base.kind !== 'mo' ? node : base;
  }
  if (wrappers.has(node.kind)) {
    const children = node.children.filter(visible);
    if (children.length === 1) return core(children[0]);
  }
  return node;
}

function category(node, expectingOperand) {
  const {kind, text, form, namedOperator, separator, fence} = node;
  if (kind === 'mi' && (namedOperator ?? functions.has(text))) return 'prefix';
  if (kind !== 'mo') return 'operand';
  if (signs.has(text)) return 'sign';
  if (fence) return fence;
  if (separator || /^[,;:，；、]$/u.test(text)) return 'operator';
  if (form === 'postfix' || postfix.has(text) || /^[\p{Pe}\p{Pf}]+$/u.test(text)) return 'closing';
  if (form === 'prefix' || namedOperator || text === '\u2061' || prefixOperators.test(text)) return 'prefix';
  if (/^[\p{Ps}\p{Pi}]+$/u.test(text)) return 'opening';
  // An unmarked symmetric fence in operand position still needs something
  // inside it. In |−| the final bar cannot supply an operand for the sign.
  if (form !== 'infix' && (text === '|' || text === '‖')) return expectingOperand ? 'prefix' : 'closing';
  return 'operator';
}

function signForms(root) {
  const result = new Map();
  function visit(node) {
    if (rows.has(node.kind)) {
      const tokens = node.children.filter(visible).map(core);
      let expectingOperand = true;
      const kinds = tokens.map(token => {
        const kind = category(token, expectingOperand);
        expectingOperand = kind !== 'operand' && kind !== 'closing';
        return kind;
      });

      // Look through a chain of signs or prefix operators. A relation,
      // separator, closing fence or the end of a row cannot be an operand.
      let rightOperand = false;
      for (let i = kinds.length - 1; i >= 0; i--) {
        const kind = kinds[i];
        if (kind === 'sign') {
          const left = kinds[i - 1];
          if (rightOperand && left !== 'operand' && left !== 'closing') result.set(tokens[i], 'prefix');

          const symbol = tokens[i].text;
          // Print the conventional increment and decrement spellings tight.
          if (!rightOperand && (left === 'operand' || left === 'closing') &&
              (symbol === '+' || symbol === '−') && tokens[i + 1]?.text === symbol &&
              kinds[i + 1] === 'sign' && [undefined, 'closing', 'operator'].includes(kinds[i + 2])) {
            result.set(tokens[i], 'postfix');
            result.set(tokens[i + 1], 'postfix');
          }
        }
        if (kind !== 'sign' && kind !== 'prefix') rightOperand = kind === 'operand' || kind === 'opening';
      }
    }
    node.children.forEach(visit);
  }
  visit(root);
  return result;
}

if (require.main === module) {
  const fs = require('node:fs');
  const roots = JSON.parse(fs.readFileSync(0, 'utf8'));
  const forms = roots.flatMap(root => Array.from(signForms(root), ([token, form]) => [token.id, form]));
  process.stdout.write(JSON.stringify(forms));
}

module.exports = {signForms};
