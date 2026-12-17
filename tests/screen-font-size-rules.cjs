// Run in the browser so the inventory uses the same parsed CSS as the book.
function readFontRules() {
  const bookCssLoaded = Array.from(document.styleSheets).some(sheet =>
    sheet.href && new URL(sheet.href).pathname.endsWith('/final.css') && sheet.cssRules.length);
  const styles = [];
  const fixedSize = /(?:\d|\.)(?:px|pt)\b/i;
  const printOnly = media => media.split(',').every(query => /^\s*(?:only\s+)?print\b/i.test(query));
  const sizeProperties = ['font-size', 'font', 'font-size-adjust', 'all'];
  const variablesIn = value => Array.from(value.matchAll(/var\(\s*(--[-\w]+)/g), match => match[1]);

  function visit(rules, source, media = [], supports = []) {
    Array.from(rules).forEach((rule, index) => {
      if (rule.type === CSSRule.PAGE_RULE || rule.media && printOnly(rule.media.mediaText)) return;
      const location = source + '.' + (index + 1);
      const queries = rule.media?.mediaText ? [...media, rule.media.mediaText] : media;
      const features = rule.type === CSSRule.SUPPORTS_RULE ? [...supports, rule.conditionText] : supports;
      if (rule.selectorText && rule.style) {
        const sizes = sizeProperties.map(property => rule.style.getPropertyValue(property)).filter(Boolean);
        const variables = Array.from(rule.style).filter(name => name.startsWith('--'))
          .map(name => [name, rule.style.getPropertyValue(name)]);
        styles.push({selector: rule.selectorText, location, queries, features, sizes, variables});
      }
      if (rule.cssRules) visit(rule.cssRules, location, queries, features);
      if (rule.styleSheet) visit(rule.styleSheet.cssRules, location, queries, features);
    });
  }

  Array.from(document.styleSheets).forEach((sheet, index) => {
    if (sheet.disabled || printOnly(sheet.media.mediaText)) return;
    const source = sheet.href ? new URL(sheet.href).pathname : location.pathname + ' inline stylesheet ' + (index + 1);
    visit(sheet.cssRules, source, sheet.media.mediaText ? [sheet.media.mediaText] : []);
  });

  // Find declarations of variables read by font sizes, including aliases and fallbacks.
  const dependencies = new Set(styles.flatMap(style => style.sizes.flatMap(variablesIn)));
  for (const name of dependencies) {
    for (const style of styles) {
      for (const [variable, value] of style.variables) {
        if (name === variable) for (const dependency of variablesIn(value)) dependencies.add(dependency);
      }
    }
  }

  // Split selector lists without splitting commas inside a function or attribute value.
  function selectorArms(list) {
    const arms = [];
    let start = 0;
    let depth = 0;
    let quote;
    for (let index = 0; index < list.length; index++) {
      const char = list[index];
      if (char === '\\') {
        index++;
      } else if (quote) {
        if (char === quote) quote = undefined;
      } else if (char === '"' || char === "'") {
        quote = char;
      } else if (char === '(' || char === '[') {
        depth++;
      } else if (char === ')' || char === ']') {
        depth--;
      } else if (char === ',' && depth === 0) {
        arms.push(list.slice(start, index).trim());
        start = index + 1;
      }
    }
    arms.push(list.slice(start).trim());
    return arms;
  }

  const declarations = [];
  const rules = [];
  for (const {selector, location, queries, features, sizes, variables} of styles) {
    if (!sizes.length && !variables.some(([name]) => dependencies.has(name))) continue;
    for (const arm of selectorArms(selector)) {
      const suffix = arm.match(/::?(before|after)$/i);
      const target = suffix ? arm.slice(0, suffix.index) || '*' : arm;
      const pseudo = suffix ? '::' + suffix[1].toLowerCase() : '';
      rules.push({label: `${location} ${arm}`, target, pseudo, queries, features});
    }

    if (sizes.some(size => fixedSize.test(size))) {
      declarations.push(`${selector} uses a fixed font size (${sizes.join(', ')})`);
    }
    const widths = queries.filter(query => /\bwidth\b/i.test(query));
    // On a phone, the title page heading fits the column. It is smaller
    // below 512 px, and with a large text size it shrinks with the viewport
    // (issue #479).
    const compactTitle = widths.length === 1 &&
      ['screen and (max-width: 512px)', 'screen and (width < 20em)'].includes(widths[0]) &&
      selector === '.book > .titlepage .title';
    if (widths.length && sizes.length && !compactTitle) {
      declarations.push(`${selector} sets a font size at ${widths.join(' / ')}`);
    }
  }

  // Read inline styles before opening a word card, which derives its inline size from the body.
  for (const node of document.querySelectorAll('[style]')) {
    const size = node.style.fontSize || node.style.getPropertyValue('font');
    if (fixedSize.test(size)) declarations.push(`${node.localName} uses a fixed inline font size (${size})`);
  }

  return {bookCssLoaded, rules, declarations};
}

module.exports = {readFontRules};
