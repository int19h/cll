(() => {
  'use strict';

  const root = document.documentElement;
  const key = 'cll-theme';
  const widthKey = 'cll-width';
  // Text width in em: the default and the range of the slider.
  const widths = {standard: 38, min: 30, max: 57};
  let currentWidth = widths.standard;

  function applyTheme(choice) {
    if (choice === 'light' || choice === 'dark') {
      root.dataset.theme = choice;
    } else {
      delete root.dataset.theme;
    }
  }

  function restoreTheme() {
    try {
      applyTheme(localStorage.getItem(key));
    } catch {
      // The page can still follow the system or accept a choice for this visit.
    }
  }

  function storedWidth() {
    try {
      const width = Number(localStorage.getItem(widthKey));
      if (Number.isInteger(width) && width >= widths.min && width <= widths.max) return width;
      return widths.standard;
    } catch {
      // As for the theme, the setting then lasts for this visit only.
      return currentWidth;
    }
  }

  function applyWidth(width) {
    currentWidth = width;
    if (width === widths.standard) {
      root.style.removeProperty('--cll-measure');
    } else {
      root.style.setProperty('--cll-measure', width + 'em');
    }
  }

  // A change of the text width reflows the column. Browser scroll
  // anchoring does not help, because a change of max-width on an ancestor
  // suppresses it, and on the single page the text would move by up to a
  // chapter. The anchor is the first small element in the text column just
  // under the bar; the bar and its pop-ups do not count.
  function readingAnchor() {
    const bar = document.getElementById('reading-bar');
    const top = Math.max(0, bar ? bar.getBoundingClientRect().bottom : 0) + 1;
    const column = document.body.getBoundingClientRect();
    for (let y = top; y < innerHeight * 2 / 3; y += 12) {
      for (const share of [0.5, 0.25, 0.1]) {
        for (const node of document.elementsFromPoint(column.left + column.width * share, y)) {
          if (node === document.body || node === root) break;
          if (node.closest('#reading-bar, .reading-popover')) continue;
          const box = node.getBoundingClientRect();
          if (box.height < innerHeight / 2) return {node, top: box.top};
        }
      }
    }
    return null;
  }

  // A run of width changes keeps one anchor and the place where it stood
  // when the run started. Each correction aims at that place. A browser can
  // round the scroll position to whole pixels, so a correction measured from
  // the last rounded place would add one rounding error per change. The run
  // goes on only while the anchor is still exactly where the last correction
  // left it. A scroll by the reader, a resize that reflows the text, or any
  // other move of the anchor starts a new run from the place shown now, and
  // so does an anchor that is gone.
  let run = null;
  function keepPlace(change) {
    if (!run || !run.node.isConnected || !run.node.getClientRects().length ||
        run.node.getBoundingClientRect().top !== run.at) {
      run = document.body && scrollY > 0 ? readingAnchor() : null;
    }
    change();
    if (!run) return;
    scrollBy(0, run.node.getBoundingClientRect().top - run.top);
    run.at = run.node.getBoundingClientRect().top;
  }

  // The single-page edition: follow the section the reader is in. Only
  // crossings of the top third of the window call back, so scrolling does
  // no work in between. A section is current while it is the last one in
  // document order that reaches into that band.
  function followReader(contents) {
    const title = document.querySelector('#reading-bar .reading-title');
    const prefix = title?.querySelector('.reading-quiet');
    const bookTitle = title ? [...title.childNodes].filter(node => node !== prefix) : [];
    const entries = [];
    const indexes = new Map();
    for (const link of contents.querySelectorAll('a.reading-entry[href^="#"]')) {
      const target = document.getElementById(decodeURIComponent(link.hash.slice(1)));
      if (!target || indexes.has(target)) continue;
      indexes.set(target, entries.length);
      entries.push({link, target});
    }
    const inside = entries.map(() => false);
    let current = -1;

    function heading(target) {
      const source = target.querySelector('.title');
      if (!source) return null;
      const copy = source.cloneNode(true);
      for (const node of copy.querySelectorAll('[id]')) node.removeAttribute('id');
      for (const link of copy.querySelectorAll('a')) link.replaceWith(...link.childNodes);
      // The bar's title stays on one line: drop the large-text break points.
      for (const node of copy.querySelectorAll('.large-text-break')) node.remove();
      for (const run of copy.querySelectorAll('.large-text-run')) run.replaceWith(...run.childNodes);
      copy.normalize();
      return [...copy.childNodes];
    }

    function show(index) {
      if (index === current) return;
      entries[current]?.link.removeAttribute('aria-current');
      current = index;
      const entry = entries[index];
      entry?.link.setAttribute('aria-current', 'location');
      if (!title) return;
      const nodes = (index > 0 && heading(entry.target)) || bookTitle;
      title.replaceChildren(...(prefix ? [prefix] : []), ...nodes);
    }

    const observer = new IntersectionObserver(records => {
      for (const record of records) inside[indexes.get(record.target)] = record.isIntersecting;
      show(inside.lastIndexOf(true));
    }, {rootMargin: '0px 0px -67% 0px'});
    for (const {target} of entries) observer.observe(target);
  }

  // sance.js adds listen buttons to recorded examples only where Ogg Opus
  // plays. The class lets the example titles keep room for the button from
  // the first paint, and only in those browsers (html-layout.css).
  function markOpus() {
    try {
      if (document.createElement('audio').canPlayType('audio/ogg; codecs="opus"')) root.classList.add('cll-opus');
    } catch {
      // Without the probe the titles keep their normal height.
    }
  }

  // This script runs in the head before the browser parses the body.
  restoreTheme();
  applyWidth(storedWidth());
  markOpus();

  document.addEventListener('DOMContentLoaded', () => {
    const contents = document.getElementById('reading-contents');
    if (contents && typeof contents.hidePopover === 'function') {
      const list = contents.querySelector('ol');
      const follow = contents.dataset.follow === 'location' && 'IntersectionObserver' in window;
      if (follow) followReader(contents);
      // The single page opens the chapter of the current section before
      // the pop-up shows, so the list never draws with it closed.
      if (follow) {
        contents.addEventListener('beforetoggle', event => {
          if (event.newState !== 'open') return;
          const chapter = contents.querySelector('[aria-current]')?.closest('details');
          if (chapter) chapter.open = true;
        });
      }
      contents.addEventListener('toggle', event => {
        if (event.newState !== 'open') return;
        const current = contents.querySelector('[aria-current]');
        if (current && current.getClientRects().length) {
          const offset = current.getBoundingClientRect().top - list.getBoundingClientRect().top;
          list.scrollTop += offset - (list.clientHeight - current.offsetHeight) / 2;
        }
      });
      // Some browsers leave a partly visible row in place when it gets focus.
      // Check after native focus scrolling and adjust only the list.
      list.addEventListener('focusin', ({target}) => {
        if (target === list) return;
        requestAnimationFrame(() => {
          if (document.activeElement !== target) return;
          const row = target.getBoundingClientRect();
          const viewport = list.getBoundingClientRect();
          if (row.top < viewport.top) {
            list.scrollTop += Math.floor(row.top - viewport.top);
          } else if (row.bottom > viewport.bottom) {
            list.scrollTop += Math.ceil(row.bottom - viewport.bottom);
          }
        });
      });
      contents.addEventListener('click', event => {
        if (event.target.closest('a[href^="#"]')) contents.hidePopover();
      });
    }

    // Tint the bar icon of an open pop-up.
    for (const popup of document.querySelectorAll('.reading-popover[popover]')) {
      const toggles = document.querySelectorAll(`#reading-bar [popovertarget="${popup.id}"]`);
      popup.addEventListener('toggle', event => {
        for (const toggle of toggles) toggle.toggleAttribute('data-open', event.newState === 'open');
      });
    }

    // The narrow menu shares the same choices without repeating their SVG
    // markup in every cached page. Its group is hidden without script.
    const moreThemes = document.querySelector('.reading-more-themes');
    if (moreThemes) {
      for (const choice of document.querySelectorAll('#reading-theme [data-theme-choice]')) {
        moreThemes.appendChild(choice.cloneNode(true));
      }
    }
    const buttons = document.querySelectorAll('button[data-theme-choice]');
    if (!buttons.length) return;
    const icons = document.querySelectorAll('[data-theme-icon]');

    function showChoice() {
      const choice = root.dataset.theme || 'automatic';
      for (const button of buttons) {
        button.setAttribute('aria-pressed', String(button.dataset.themeChoice === choice));
      }
      for (const icon of icons) icon.hidden = icon.dataset.themeIcon !== choice;
    }

    for (const button of buttons) {
      button.addEventListener('click', () => {
        const choice = button.dataset.themeChoice;
        applyTheme(choice);
        showChoice();
        try {
          if (choice === 'automatic') {
            localStorage.removeItem(key);
          } else {
            localStorage.setItem(key, choice);
          }
        } catch {
          // Storage can be unavailable, including on some file: pages.
        }
        const menu = button.closest('[popover]');
        if (menu) {
          menu.hidePopover();
          document.querySelector(`[popovertarget="${menu.id}"]`).focus();
        }
      });
    }

    const range = document.getElementById('reading-width-range');
    const value = document.getElementById('reading-width-value');
    const reset = document.querySelector('.reading-width-reset');
    function showWidth(width) {
      const percent = Math.round(width / widths.standard * 100) + '%';
      range.value = String(width);
      range.setAttribute('aria-valuetext', percent);
      value.textContent = percent;
      reset.disabled = width === widths.standard;
    }
    // A width change lays out the whole column again, which takes about a
    // second on the single page. The value shows at once. The page follows
    // at most once per frame, with the latest value, and on the single page
    // only when a drag ends ('change'), not at every step of it.
    const single = document.getElementById('reading-contents')?.dataset.follow === 'location';
    let pendingWidth = null;
    function chooseWidth(width, live = true) {
      if (live && pendingWidth === null) {
        requestAnimationFrame(() => {
          const latest = pendingWidth;
          pendingWidth = null;
          if (latest !== currentWidth) keepPlace(() => applyWidth(latest));
        });
      }
      if (live) pendingWidth = width;
      showWidth(width);
      try {
        if (width === widths.standard) {
          localStorage.removeItem(widthKey);
        } else {
          localStorage.setItem(widthKey, String(width));
        }
      } catch {
        // Storage can be unavailable, including on some file: pages.
      }
    }
    if (range && value && reset) {
      range.addEventListener('input', () => chooseWidth(Number(range.value), !single));
      range.addEventListener('change', () => chooseWidth(Number(range.value)));
      reset.addEventListener('click', () => {
        chooseWidth(widths.standard);
        range.focus();
      });
      showWidth(storedWidth());
    }

    window.addEventListener('pageshow', event => {
      if (event.persisted) {
        restoreTheme();
        showChoice();
        const width = storedWidth();
        if (width !== currentWidth) keepPlace(() => applyWidth(width));
        if (range && value && reset) showWidth(width);
      }
    });
    showChoice();
    document.querySelector('.theme-switch')?.classList.add('theme-switch-ready');
    if (typeof HTMLElement.prototype.showPopover === 'function') {
      for (const control of document.querySelectorAll('.reading-settings, .reading-more-themes')) {
        control.classList.add('reading-theme-ready');
      }
    }
  });
})();
