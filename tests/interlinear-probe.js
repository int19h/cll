// The measuring script of the reader probe for interlinear examples (spec
// test 7c). tests/make-interlinear-probe.py adds it to some pages of a copy
// of the built ePub. A reader that runs scripts runs it, and it writes its
// result into a pre element at the top of the page:
//   tables N, faulty M
//   up to five faults
// It measures every box (table.ix). In each line of a word row, all cells
// start at the same top, within 0.02em. A cell continues the line of the
// cell before it if it starts at their shared border. Where the rows of a box lie over
// each other (paired), the cells of a column in every word row start at
// the top of the cell in the first row, so each wrapped line of a gloss row
// starts where the line of its Lojban row starts, and no gloss text starts
// above the end of the Lojban text over it.
// The script is plain ES5, as some readers run old engines.
(function () {
  var TOLERANCE = 0.02;
  // How far, in em, a cell may start from the shared border with the cell
  // before it and still continue its line.
  var ADJACENT = 0.25;
  function cellsOf(row) {
    var out = [];
    for (var i = 0; i < row.children.length; i++) {
      var cell = row.children[i];
      if (/(^| )k( |$)/.test(cell.className) && !/(^| )kr( |$)/.test(cell.className)) out.push(cell);
    }
    return out;
  }
  function rowsOf(box) {
    var body = box.querySelector('tbody') || box, out = [];
    for (var i = 0; i < body.children.length; i++) {
      if (/(^| )r( |$)/.test(body.children[i].className)) out.push(body.children[i]);
    }
    return out;
  }
  function textOf(cell) {
    for (var i = 0; i < cell.children.length; i++) {
      if (/(^| )c( |$)/.test(cell.children[i].className)) return cell.children[i];
    }
    return null;
  }
  function label(box) {
    return box.textContent.replace(/\s+/g, ' ').replace(/^ /, '').slice(0, 30);
  }
  function measure() {
    var boxes = document.querySelectorAll('table.ix'), faulty = 0, faults = [];
    for (var b = 0; b < boxes.length; b++) {
      var box = boxes[b], em = parseFloat(getComputedStyle(box).fontSize), tol = TOLERANCE * em, found = [];
      var rows = rowsOf(box), cells = [];
      for (var r = 0; r < rows.length; r++) cells.push(cellsOf(rows[r]));
      // In each line of a row, the cells start at one top. The script finds
      // the lines by the horizontal order of the cells, not by the top that
      // it tests. Neighbour cells of one line share a border: each cell
      // starts 1px before the end of the cell before it. Any other cell
      // starts a new line: a line of one cell, the top of a new page column
      // or a new page. Cells of one line also overlap vertically, so a cell
      // at the end of a column with no gap after it starts a new line too.
      for (r = 0; r < cells.length; r++) {
        var top = null, prev = null;
        for (var i = 0; i < cells[r].length; i++) {
          var q = cells[r][i].getBoundingClientRect();
          if (prev && !(Math.abs(prev.right - q.left - 1) <= ADJACENT * em && q.top < prev.bottom && q.bottom > prev.top)) top = null;
          prev = q;
          if (top === null) top = q.top;
          else if (Math.abs(q.top - top) > tol) found.push('row ' + (r + 1) + ', cell ' + (i + 1) + ' is ' + ((q.top - top) / em).toFixed(2) + 'em below its line');
        }
      }
      // Paired: the rows lie over each other.
      if (rows.length > 1 && Math.abs(rows[1].getBoundingClientRect().top - rows[0].getBoundingClientRect().top) < 0.5 * em) {
        for (r = 1; r < cells.length; r++) {
          for (i = 0; i < cells[r].length && i < cells[0].length; i++) {
            var a = cells[0][i].getBoundingClientRect(), c = cells[r][i].getBoundingClientRect();
            if (Math.abs(c.top - a.top) > tol) found.push('row ' + (r + 1) + ', column ' + (i + 1) + ' starts ' + ((c.top - a.top) / em).toFixed(2) + 'em off its column');
            var over = textOf(cells[r - 1][i]), under = textOf(cells[r][i]);
            if (over && under && under.getBoundingClientRect().top < over.getBoundingClientRect().bottom - tol) {
              found.push('row ' + (r + 1) + ', column ' + (i + 1) + ': the text starts above the end of the text over it');
            }
          }
        }
      }
      if (found.length) {
        faulty++;
        for (i = 0; i < found.length && faults.length < 5; i++) faults.push(label(box) + ': ' + found[i]);
      }
    }
    var pre = document.createElement('pre');
    pre.className = 'interlinear-probe';
    pre.setAttribute('style', 'white-space: pre-wrap; font-size: 9px; line-height: 1.25; font-family: monospace; text-align: left;');
    pre.textContent = ['tables ' + boxes.length + ', faulty ' + faulty].concat(faults).join('\n');
    document.body.insertBefore(pre, document.body.firstChild);
  }
  // Readers lay out the page and load the fonts after the load event.
  window.addEventListener('load', function () { setTimeout(measure, 1500); });
})();
