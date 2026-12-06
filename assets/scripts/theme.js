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
      const list = contents.querySelector('ol');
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

    window.addEventListener('pageshow', event => {
      if (event.persisted) {
        restoreTheme();
        showChoice();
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
