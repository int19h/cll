(() => {
  'use strict';

  const root = document.documentElement;
  const key = 'cll-theme';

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

  // This script runs in the head before the browser parses the body.
  restoreTheme();

  document.addEventListener('DOMContentLoaded', () => {
    const contents = document.getElementById('reading-contents');
    if (contents && typeof contents.hidePopover === 'function') {
      contents.addEventListener('toggle', event => {
        if (event.newState !== 'open') return;
        const current = contents.querySelector('[aria-current]');
        if (current) {
          const offset = current.getBoundingClientRect().top - contents.getBoundingClientRect().top;
          contents.scrollTop += offset - (contents.clientHeight - current.offsetHeight) / 2;
        }
      });
      contents.addEventListener('click', event => {
        if (event.target.closest('a[href^="#"]')) contents.hidePopover();
      });
    }

    const buttons = document.querySelectorAll('button[data-theme-choice]');
    if (!buttons.length) return;

    function showChoice() {
      const choice = root.dataset.theme || 'automatic';
      for (const button of buttons) {
        button.setAttribute('aria-pressed', String(button.dataset.themeChoice === choice));
      }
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

    window.addEventListener('pageshow', event => {
      if (event.persisted) {
        restoreTheme();
        showChoice();
      }
    });
    showChoice();
    const controls = typeof HTMLElement.prototype.showPopover === 'function'
      ? '.theme-switch, .reading-settings, .reading-more-themes' : '.theme-switch';
    for (const control of document.querySelectorAll(controls)) {
      control.classList.add('theme-switch-ready');
    }
  });
})();
