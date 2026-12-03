const protectedText = /<!--[\s\S]*?-->|<(script|style|textarea|title)\b[^>]*>[\s\S]*?<\/\1\s*>/.source;
const prefix = '<span class="diff_pre">(?:del|ins)`</span>';
// The legacy differ can emit unmatched inline closing tags between edits.
const inlineClosings = /(?:<\/(?:a|abbr|b|bdi|bdo|cite|code|dfn|em|i|kbd|mark|q|s|samp|small|span|strong|sub|sup|time|u|var)\s*>|<!--[\s\S]*?-->)*?/.source;
const adjacent = new RegExp(`${protectedText}|<\\/(del|ins)>${inlineClosings}(?=(?:${prefix})?<(del|ins)(?=[\\s>]))`, "gi");
const space = "[ \\t\\r\\n\\f]";
const leadingSpace = new RegExp(`${protectedText}|(${prefix}<(?:del|ins)(?=[\\s>])[^>]*>)(${space}+)(?!${space}|<\\/(?:del|ins)\\s*>)`, "gi");
const prefixStyle = '.diff_pre::after { content: "\\2060"; }';

function addEditBreaks(html) {
  return html
    .replace(adjacent, (token, _raw, first, second) => {
      // Put the break before the next edit's label, if there is one.
      return first && first.toLowerCase() !== second.toLowerCase() ? `${token}<wbr />` : token;
    })
    .replace(leadingSpace, (token, _raw, start, space) => {
      // The prefix's word joiner must touch the start of the edited text.
      return space ? space + start : token;
    });
}

module.exports = { addEditBreaks, prefixStyle };
