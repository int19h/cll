const fs = require("fs"),
  path = require("path");
const HtmlDiff = require(path.join(__dirname, "./htmldiff/dist/htmldiff.min.js")).default;
const { addEditBreaks, prefixStyle } = require("./legacy-diff-breaks");

const folderName = process.argv[2] || './build/cll_diffs1'

const oldFileName = `../${folderName}/diff_old_xhtml_no_chunks/index.html`;
const newFileName = `../${folderName}/diff_new_xhtml_no_chunks/index.html`;
const diffFileName =
  `../${folderName}/difference.html`;
const diffPrefixedFileName =
  `../${folderName}/difference_prefixed.html`;
const headPattern = /<head\b[^>]*>[\s\S]*?<\/head>/i;
const emptyHead = "<head></head>";

function getFileContent(pathTo) {
  return fs.readFileSync(path.resolve(__dirname, pathTo), {
    encoding: "utf8"
  });
}

function stripPreviewMetadata(head) {
  // Keep comments and raw script or style text intact. Remove the
  // separator before each preview tag along with the tag itself.
  const tokens = /<!--[\s\S]*?-->|<(script|style)\b[^>]*>[\s\S]*?<\/\1>|\s*(<meta\b(?:[^>"']|"[^"]*"|'[^']*')*>)/gi;
  return head.replace(tokens, (token, _rawElement, meta) => {
    if (!meta) return token;
    const attributes = meta.matchAll(/\s+([^\s="'<>/]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g);
    for (const [, name, doubleQuoted, singleQuoted] of attributes) {
      if (/^(name|property)$/i.test(name) &&
          /^(description|og:.+|twitter:card|theme-color)$/i.test(doubleQuoted ?? singleQuoted)) {
        return "";
      }
    }
    return token;
  });
}

function rebaseAssets(page, sourceFile, outputFile, otherImageDirectory) {
  const prefix = path.relative(path.dirname(outputFile), path.dirname(sourceFile)).split(path.sep).join("/");
  const imageMatches = new Map();
  const url = (value, image = false) => {
    const local = value.trim();
    if (!local || /^(?:[a-z][a-z\d+.-]*:|[\\/#?])/i.test(local)) return value;
    const useNewImage = image && otherImageDirectory && sameImage(local);
    const folder = useNewImage ? path.basename(otherImageDirectory) : prefix;
    return value.replace(local, () => `${folder}/${local}`);
  };

  function sameImage(url) {
    const encoded = url.split(/[?#]/, 1)[0];
    if (!imageMatches.has(encoded)) {
      let equal = false;
      try {
        const filename = decodeURIComponent(encoded);
        const roots = [path.dirname(sourceFile), otherImageDirectory];
        const files = roots.map(root => path.resolve(root, filename));
        if (files.every((file, i) => file.startsWith(roots[i] + path.sep))) {
          const stats = files.map(file => fs.statSync(file, { throwIfNoEntry: false }));
          equal = stats.every(stat => stat?.isFile()) && stats[0].size === stats[1].size &&
            fs.readFileSync(files[0]).equals(fs.readFileSync(files[1]));
        }
      } catch (error) {
        if (!(error instanceof URIError)) throw error;
      }
      imageMatches.set(encoded, equal);
    }
    return imageMatches.get(encoded);
  }

  function srcset(value, image) {
    // A URL token can contain commas, such as a data URL. A trailing comma
    // ends the candidate. Otherwise its descriptors run to the next comma.
    const candidate = /[\s,]*(\S+)/gy;
    const descriptors = /(?:[^,(]|\([^)]*\))*/gy;
    let result = "";
    let end = 0;
    for (let match; (match = candidate.exec(value));) {
      const [, token] = match;
      const start = candidate.lastIndex - token.length;
      const asset = token.replace(/,+$/, "");
      result += value.slice(end, start) + url(asset, image);
      end = start + asset.length;
      if (asset === token) {
        descriptors.lastIndex = end;
        descriptors.exec(value);
        candidate.lastIndex = descriptors.lastIndex;
      }
    }
    return result + value.slice(end);
  }

  function quotedUrl(value) {
    const quotes = /^("|'|&quot;|&apos;|&#(?:34|39|x22|x27);)([\s\S]*)\1$/i.exec(value);
    return quotes ? quotes[1] + url(quotes[2]) + quotes[1] : url(value);
  }

  function cssAssets(css) {
    // Match strings and comments as tokens so that their contents stay intact.
    const tokens = /\/\*[\s\S]*?\*\/|(@import\s+)("[^"]*"|'[^']*')|(\burl\(\s*)("[^"]*"|'[^']*'|[^)]*?)(\s*\))|"[^"]*"|'[^']*'/gi;
    return css.replace(tokens, (token, importStart, importUrl, urlStart, cssUrl, urlEnd) => {
      if (importStart) return importStart + quotedUrl(importUrl);
      if (urlStart) return urlStart + quotedUrl(cssUrl) + urlEnd;
      return token;
    });
  }

  function rebaseTag(tag) {
    const element = /^<([^\s/>]+)/.exec(tag)[1].toLowerCase();
    const attributes = /(\s+)([^\s="'<>/]+)(?:([ \t\r\n]*=[ \t\r\n]*)("[^"]*"|'[^']*'|[^\s"'=<>`]+))?/g;
    return tag.replace(attributes, (attribute, space, originalName, equals, rawValue) => {
      if (rawValue === undefined) return attribute;
      const name = originalName.toLowerCase();
      const quote = /^['"]/.test(rawValue) ? rawValue[0] : "";
      const value = quote ? rawValue.slice(1, -1) : rawValue;
      let rebased;
      if (name === "srcset" || name === "imagesrcset") {
        rebased = srcset(value, element === "img" || element === "source");
      } else if (name === "style") {
        rebased = cssAssets(value);
      } else if (name === "src" || name === "poster" || name === "background" ||
                 (name === "manifest" && element === "html") ||
                 (name === "data" && element === "object") ||
                 (/^(?:xlink:)?href$/.test(name) && /^(?:link|image|use|feimage|script|font-face-uri)$/.test(element))) {
        rebased = url(value, element === "img" && name === "src");
      } else {
        // In particular, anchors stay local and data-words-src is relative
        // to the word-card script, whose src already moves with the book.
        return attribute;
      }
      return space + originalName + equals + quote + rebased + quote;
    });
  }

  const tags = /<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|(<(script|style|textarea|title)(?=[\s/>])(?:[^<>"']|"[^"]*"|'[^']*')*>)([\s\S]*?)(<\/\2\s*>)|(<[a-z](?:[^<>"']|"[^"]*"|'[^']*')*>)/gi;
  return page.replace(tags, (token, opening, element, content, closing, tag) => {
    if (opening) return rebaseTag(opening) + (element.toLowerCase() === "style" ? cssAssets(content) : content) + closing;
    return tag ? rebaseTag(tag) : token;
  });
}

try {
  const output = path.resolve(__dirname, diffFileName);
  const newImageDirectory = path.dirname(path.resolve(__dirname, newFileName));
  const oldPage = rebaseAssets(getFileContent(oldFileName), path.resolve(__dirname, oldFileName), output, newImageDirectory);
  const newPage = rebaseAssets(getFileContent(newFileName), path.resolve(__dirname, newFileName), output);
  // Compare the book text. The new page's head supplies assets and a title,
  // so head changes cannot introduce visible edit labels before the banner.
  const result0 = HtmlDiff.execute(
    oldPage.replace(headPattern, emptyHead),
    newPage.replace(headPattern, emptyHead)
  );
  const head = stripPreviewMetadata(newPage.match(headPattern)?.[0] ?? emptyHead).replace(
    /<head\b[^>]*>/i,
    `$&
  <style>
  ins {
    background-color: #97f295;
  }
  del{
    background-color: #ffb6ba;
  }
  .diff_pre{
    font-size:50%;
  }
  ${prefixStyle}
  </style>
  `
  );
  let result = result0.replace(
    "<body>",
    `<body>
    <div>Only a visual difference file: not for publication, hyperlinks might not work, images and complex formatting might not be displayed!<br/>
    <del>Red blocks</del> denote deletions, <ins>green blocks</ins> denote insertions.
    </div>
  `
  )
    .replace(/<ins class="diffins">/g, `<ins>`)
    .replace(/<del class="diffdel">/g, `<del>`)
    .replace(/<del>&nbsp;<\/del><ins>[ \n\r]*<\/ins>/g, ' ')
    .replace(/<del>[ \n\r]*<\/del><ins>[ \n\r]*<\/ins>/g, '')
    .replace(/<ins> *(.*?) *<\/ins><del> *\1 *<\/del>/gis, '')
    .replace(/<ins>[ \n\r]*<\/ins>/gis, '')
    .replace(/<del>[ \n\r]*<\/del>/gis, '')
    ;
  let result_with_prefixes = result0
    .replace(
      "<body>",
      `
      <body>
    <div>Only a visual difference file: not for publication, hyperlinks might not work, images and complex formatting might not be displayed!<br/>
    <del>Red blocks</del> with the prefix del\` denote deletions, <ins>green blocks</ins> with the prefix ins\` denote insertions.
    </div>`
    )
    .replace(/<ins /g, `<span class="diff_pre">ins\`</span><ins `)
    .replace(/<del /g, `<span class="diff_pre">del\`</span><del `)
    .replace(/<ins class="diffins">/g, `<ins>`)
    .replace(/<del class="diffdel">/g, `<del>`)
    .replace(/<span class="diff_pre">del`<\/span><del>&nbsp;<\/del><span class="diff_pre">ins`<\/span><ins>[ \n\r]*<\/ins>/g, ' ')
    .replace(/<span class="diff_pre">del`<\/span><del>[ \n\r]*<\/del><span class="diff_pre">ins`<\/span><ins>[ \n\r]*<\/ins>/g, '')
    .replace(/<span class="diff_pre">ins`<\/span><ins> *(.*?) *<\/ins>[ \n\r]*<span class="diff_pre">del`<\/span><del> *\1 *<\/del>/gis, '')
    .replace(/<span class="diff_pre">ins`<\/span><ins>[ \n\r]*<\/ins>/gis, '')
    .replace(/<span class="diff_pre">del`<\/span><del>[ \n\r]*<\/del>/gis, '')
    ;

  console.log(`writing ${path.resolve(__dirname, diffFileName)} and ${path.resolve(__dirname, diffPrefixedFileName)}`);
  fs.writeFileSync(path.resolve(__dirname, diffFileName), addEditBreaks(result).replace(emptyHead, () => head), {
    encoding: "utf8"
  });
  fs.writeFileSync(
    path.resolve(__dirname, diffPrefixedFileName),
    addEditBreaks(result_with_prefixes).replace(emptyHead, () => head),
    {
      encoding: "utf8"
    }
  );
} catch (error) { 
  console.error(`diff.js error`, error);
}
