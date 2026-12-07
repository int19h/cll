const fs = require("fs"),
  path = require("path");
const HtmlDiff = require(path.join(__dirname, "./htmldiff/dist/htmldiff.min.js")).default;

const folderName = process.argv[2] || './build/cll_diffs1'

const oldFileName = `../${folderName}/diff_old_xhtml_no_chunks/index.html`;
const newFileName = `../${folderName}/diff_new_xhtml_no_chunks/index.html`;
const diffFileName =
  `../${folderName}/difference.html`;
const diffPrefixedFileName =
  `../${folderName}/difference_prefixed.html`;
const headPattern = /<head\b[^>]*>[\s\S]*?<\/head>/i;
const emptyHead = "<head></head>";
// Match the markup that docbook2html_config_xhtml.xsl adds only to the book.
// The legacy wrappers put each opening and closing tag on its own line.
const bookOnly = new RegExp([
  String.raw`<meta\b(?=[^>]*\sname=["']color-scheme["'])[^>]*>`,
  String.raw`<script\b(?=[^>]*\ssrc=["'](?:\./)?assets/scripts/theme\.js["'])[^>]*>\s*</script>`,
  String.raw`<link\b(?=[^>]*\shref=["'](?:\./)?assets/css/(?:theme|forced-colors|reading-bar)\.css["'])[^>]*>`,
  String.raw`<style(?:\s+media=["']print["'])?\s*>\s*:root\s*\{\s*color-scheme:\s*light;\s*\}\s*</style>`,
  String.raw`<style id="reading-print"[^>]*>[\s\S]*?</style>`,
  String.raw`<a id="reading-skip"[^>]*>[\s\S]*?</a>`,
  String.raw`<header id="reading-bar"[^>]*>[\s\S]*?</header>`,
  String.raw`<nav id="reading-(?:end|contents)"[^>]*>[\s\S]*?</nav>`,
  // Every pop-up section of the bar shares this class.
  String.raw`<section\b(?=[^>]*\sclass=["']reading-popover[\s"'])[^>]*>[\s\S]*?</section>`,
  String.raw`<h1 class="reading-running-head">[\s\S]*?</h1>`,
  String.raw`<div\b(?=[^>]*\sclass=["']theme-switch["'])[^>]*>[\s\S]*?</div>`,
].map(pattern => String.raw`\s*${pattern}`).join("|"), "gi");
// Older single-page builds put the information link before and after the
// book. Remove its adjacent rules with it, so the change in chrome is not a
// change in book text when a comparison crosses the reading-bar update.
const oldInfo = String.raw`<div class="back-to-info-link">\s*<a\b[^>]*>Book Info Page\s*</a>\s*</div>`;
const rule = String.raw`<hr\s*/?>`;
const oldChrome = new RegExp(String.raw`\s*(?:${oldInfo}\s*${rule}|${rule}\s*${oldInfo})`, "g");

function getFileContent(pathTo) {
  return fs.readFileSync(path.resolve(__dirname, pathTo), {
    encoding: "utf8"
  });
}

function stripBookChrome(page, readingComparison) {
  const content = page.replace(bookOnly, "");
  return (readingComparison ? content.replace(oldChrome, "") : content)
    .replace(/\s*<main id="text" tabindex="-1">([\s\S]*?)\s*<\/main>/g, "$1")
    .replace(/\s*<nav id="reading-full-contents"[^>]*>([\s\S]*?)\s*<\/nav>/g, "$1");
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
try {
  const oldSource = getFileContent(oldFileName);
  const newSource = getFileContent(newFileName);
  const readingComparison = [oldSource, newSource].some(page => page.includes('<header id="reading-bar"'));
  const oldPage = stripBookChrome(oldSource, readingComparison);
  const newPage = stripBookChrome(newSource, readingComparison);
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
  fs.writeFileSync(path.resolve(__dirname, diffFileName), result.replace(emptyHead, () => head), {
    encoding: "utf8"
  });
  fs.writeFileSync(
    path.resolve(__dirname, diffPrefixedFileName),
    result_with_prefixes.replace(emptyHead, () => head),
    {
      encoding: "utf8"
    }
  );
} catch (error) { 
  console.error(`diff.js error`, error);
}
