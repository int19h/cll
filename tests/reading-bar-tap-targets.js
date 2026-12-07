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
