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
    const controls = document.querySelector('.theme-switch');
    if (!controls) return;
    const buttons = controls.querySelectorAll('button[data-theme-choice]');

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
      });
    }

    window.addEventListener('pageshow', event => {
      if (event.persisted) {
        restoreTheme();
        showChoice();
      }
    });
    showChoice();
    controls.classList.add('theme-switch-ready');
  });
})();
