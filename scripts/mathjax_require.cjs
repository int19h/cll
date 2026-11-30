const fs = require('node:fs');
const path = require('node:path');
const {createRequire} = require('node:module');

module.exports = function mathjaxRequire(directory) {
  if (!directory) throw new Error('Set CLL_MATHJAX_DIR to the pinned MathJax installation.');
  const root = path.resolve(directory);
  const load = createRequire(path.join(root, 'package.json'));
  const resolve = id => {
    const name = id.split('/', 2).join('/');
    const localPackage = fs.realpathSync(path.join(root, 'node_modules', name));
    const file = fs.realpathSync(load.resolve(id));
    if (!file.startsWith(localPackage + path.sep)) {
      throw new Error(`${id} resolved outside the selected MathJax installation: ${file}`);
    }
    return file;
  };
  return {load: id => require(resolve(id)), resolve};
};
