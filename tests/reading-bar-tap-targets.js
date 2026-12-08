// Shared by the Chromium touch and native WebKit tests.
(part) => {
  const {offsetLeft, width: visibleWidth} = window.visualViewport;
  const rightEdge = offsetLeft + visibleWidth;
  if (part === 'menu') {
    const menu = document.querySelector('.reading-popover:popover-open');
    if (!menu) return null;
    const {left, right} = menu.getBoundingClientRect();
    return {id: menu.id, clipped: left < offsetLeft - 0.5 || right > rightEdge + 0.5};
  }
  if (part === 'width') {
    // The width pop-up has two rows: the label, its value and Reset, then
    // the slider. With large text Reset may wrap under, at the right.
    const menu = document.getElementById('reading-width');
    menu.showPopover();
    const box = node => node.getBoundingClientRect();
    const head = menu.querySelector('.reading-width-head');
    const label = menu.querySelector('#reading-width-label');
    const value = menu.querySelector('#reading-width-value');
    const reset = menu.querySelector('.reading-width-reset');
    const row = menu.querySelector('.reading-width-row');
    const [h, l, v, r, s, m] = [head, label, value, reset, row, menu].map(box);
    const em = parseFloat(getComputedStyle(label).fontSize);
    const found = [];
    if ([...menu.children].join() !== [head, row].join()) found.push('width pop-up rows: ' + menu.children.length);
    if (label.getClientRects().length !== 1 || value.getClientRects().length !== 1) found.push('width label or value wraps');
    const gap = v.left - l.right;
    if (gap < 0 || gap > em) found.push('width value is ' + gap.toFixed(1) + 'px after its label');
    if (Math.abs(v.bottom - l.bottom) > 0.25 * em) found.push('width value is off the label line');
    if (Math.abs(r.right - h.right) > 0.5) found.push('Reset is not at the right end');
    const sameLine = r.top < l.bottom;
    if (sameLine && r.left < v.right - 0.5) found.push('Reset overlaps the width value');
    if (!sameLine && r.top < l.bottom - 0.5) found.push('Reset is not under the label');
    if (s.top < r.bottom - 0.5 || s.top < l.bottom - 0.5) found.push('the slider row is not below the top row');
    if (menu.scrollWidth > menu.clientWidth + 0.5) found.push('the width pop-up overflows');
    if (m.left < offsetLeft - 0.5 || m.right > rightEdge + 0.5) found.push('the width pop-up is outside the visible viewport');
    menu.hidePopover();
    return {issues: found, wrapped: !sameLine};
  }
  const controls = [...document.querySelectorAll('#reading-bar .reading-icon')]
    .filter(control => control.getBoundingClientRect().width > 0);
  const boxes = controls.map(control => control.getBoundingClientRect());
  const issues = [];
  const actions = [];
  const viewport = document.documentElement.clientWidth;
  controls.forEach((control, index) => {
    const name = control.getAttribute('aria-label') || 'Unavailable';
    const box = boxes[index];
    if (box.left < offsetLeft - 0.5 || box.right > rightEdge + 0.5) {
      issues.push(name + ' is outside the visible viewport');
    }
    for (const [offset, other] of boxes.slice(index + 1).entries()) {
      const overlap = Math.min(box.right, other.right) - Math.max(box.left, other.left);
      if (overlap > 0.5) {
        const otherName = controls[index + offset + 1].getAttribute('aria-label') || 'Unavailable';
        issues.push(name + ' overlaps ' + otherName + ' by ' + overlap.toFixed(1) + 'px');
      }
    }

    const glyph = [...control.querySelectorAll('svg')].find(svg => svg.getBoundingClientRect().width);
    const rect = glyph.getBoundingClientRect();
    const x = Math.round(rect.left + rect.width / 2);
    const y = Math.round(rect.top + rect.height / 2);
    const hit = document.elementFromPoint(x, y)?.closest('.reading-icon');
    if (hit !== control) issues.push(name + ' glyph hits ' + (hit?.getAttribute('aria-label') ?? 'no control'));
    const target = control.getAttribute('popovertarget');
    const href = control.href;
    if (target || href) actions.push({name, x, y, target, href});
  });
  const sample = document.createElement('span');
  sample.style.fontSize = 'medium';
  document.body.append(sample);
  const font = getComputedStyle(sample).fontSize;
  sample.remove();
  return {font, viewport, issues, actions};
}
