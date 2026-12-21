// The theme choice of the start page. It uses the same storage key and the
// same values as the online book (assets/scripts/theme.js), so one choice
// serves both. Without script, the page follows the system.
(() => {
  'use strict';

  const root = document.documentElement;
  const key = 'cll-theme';
  const toggle = document.getElementById('theme-toggle');
  const menu = document.getElementById('theme-menu');
  if (!toggle || !menu || !CSS.supports('color', 'light-dark(white, black)')) return;

  const buttons = menu.querySelectorAll('button[data-theme-choice]');
  const icons = toggle.querySelectorAll('[data-theme-icon]');

  function apply(choice) {
    if (choice === 'light' || choice === 'dark') {
      root.dataset.theme = choice;
    } else {
      delete root.dataset.theme;
    }
  }

  function restore() {
    try {
      apply(localStorage.getItem(key));
    } catch {
      // The page can still follow the system or accept a choice for this visit.
    }
  }

  function show() {
    const choice = root.dataset.theme || 'automatic';
    for (const button of buttons) {
      button.setAttribute('aria-pressed', String(button.dataset.themeChoice === choice));
    }
    for (const icon of icons) icon.hidden = icon.dataset.themeIcon !== choice;
  }

  for (const button of buttons) {
    button.addEventListener('click', () => {
      const choice = button.dataset.themeChoice;
      apply(choice);
      show();
      try {
        if (choice === 'automatic') {
          localStorage.removeItem(key);
        } else {
          localStorage.setItem(key, choice);
        }
      } catch {
        // The choice then lasts for this visit only.
      }
      if (menu.matches(':popover-open')) menu.hidePopover();
      toggle.focus();
    });
  }

  menu.addEventListener('toggle', event => {
    toggle.toggleAttribute('data-open', event.newState === 'open');
  });

  window.addEventListener('pageshow', event => {
    if (event.persisted) {
      const before = root.dataset.theme || null;
      restore();
      show();
      // Force Firefox to repaint the themed SVGs when a back/forward cache
      // restore changed the theme: the divider, the GitHub icon and the tile arrows.
      if ((root.dataset.theme || null) !== before) {
        for (const svg of document.querySelectorAll('.arc, .i-github, .tile .sign')) {
          svg.replaceWith(svg.cloneNode(true));
        }
      }
    }
  });

  show();
  toggle.hidden = false;
})();
