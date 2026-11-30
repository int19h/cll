(() => {
  'use strict';

  const dataUrl = document.currentScript.getAttribute('data-words-src');
  const wordLink = 'a.glossterm[href]';
  const narrow = window.matchMedia('(max-width: 512px)');
  const edge = 8;
  const gap = 6;
  let dataRequest;
  let loadedWords;
  let loadingFailed = false;
  let opening;
  let active;
  let leaveTimer;
  let pointer;
  let keyboard = true;
  let restoringFocus = false;

  function loadWords() {
    if (!dataRequest) {
      dataRequest = new Promise(resolve => {
        const script = document.createElement('script');
        script.src = dataUrl;
        script.onload = () => resolve(window.CLL_WORDS);
        script.onerror = () => {
          script.remove();
          resolve(null);
        };
        document.head.append(script);
      }).then(words => {
        loadingFailed = !words;
        if (!words) dataRequest = null;
        loadedWords = words;
        return words;
      });
    }
    return dataRequest;
  }

  function entryLink(target) {
    const link = target?.closest?.(wordLink);
    return link && link.hash.startsWith('#valsi-') ? link : null;
  }

  function part(parent, name, className, text) {
    const element = document.createElement(name);
    if (className) element.className = className;
    if (text) element.textContent = text;
    parent.append(element);
    return element;
  }

  function label(parent, text) {
    return part(parent, 'span', 'word-card-label', text);
  }

  function makeCard(link, entry, touch) {
    const card = document.createElement('span');
    // The fixed-position box is a sibling of the trigger in tab order.
    card.id = 'cll-word-card';
    card.className = 'word-card';
    card.setAttribute('role', 'dialog');
    card.setAttribute('aria-label', `${entry.word}: glossary entry`);
    if (touch) card.classList.add('word-card-touch');
    const bookStyle = getComputedStyle(document.body);
    card.style.fontSize = `${parseFloat(bookStyle.fontSize) * 0.9}px`;
    card.style.fontFamily = bookStyle.fontFamily;

    const header = part(card, 'span', 'word-card-header');
    part(header, 'strong', 'word-card-headword', entry.word).lang = 'jbo';
    if (entry.type || entry.selmaho || entry.rafsi.length) {
      const meta = part(header, 'span', 'word-card-meta');
      const separate = () => {
        if (meta.hasChildNodes()) meta.append(' · ');
      };
      if (entry.type) label(meta, entry.type);
      if (entry.selmaho) {
        separate();
        label(meta, "selma'o ");
        meta.append(entry.selmaho);
      }
      if (entry.rafsi.length) {
        separate();
        label(meta, 'rafsi ');
        part(meta, 'em', null, entry.rafsi.join(' ')).lang = 'jbo';
      }
    }
    part(card, 'span', 'word-card-definition').innerHTML = entry.definition;
    if (entry.glosses.length) {
      const glosses = part(card, 'span', 'word-card-glosses');
      label(glosses, 'glosses ');
      glosses.append(entry.glosses.join('; '));
    }
    if (entry.notes) {
      const notes = part(card, 'span', 'word-card-notes');
      let toggle;
      if (entry.longNotes) {
        // The button comes first in tab order, and appears below the excerpt.
        toggle = part(notes, 'button', 'word-card-more', 'Show all notes');
        toggle.type = 'button';
        toggle.setAttribute('aria-expanded', 'false');
        toggle.setAttribute('aria-controls', 'cll-word-card-notes');
      }
      const content = part(notes, 'span', 'word-card-note-text');
      content.id = 'cll-word-card-notes';
      label(content, 'notes ');
      const text = part(content, 'span');
      text.innerHTML = entry.notes;
      for (const reference of text.querySelectorAll('a[href^="#valsi-"]')) {
        const destination = new URL(link.href);
        destination.hash = reference.hash;
        reference.href = destination.href;
      }
      if (toggle) {
        content.classList.add('word-card-clamped');
        toggle.addEventListener('click', () => {
          const expanded = !content.classList.toggle('word-card-clamped');
          toggle.setAttribute('aria-expanded', String(expanded));
          toggle.textContent = expanded ? 'Show fewer notes' : 'Show all notes';
          position(active);
        });
      }
    }
    const footer = part(card, 'span', 'word-card-footer');
    part(footer, 'a', null, 'Open in the glossary').href = link.href;
    if (entry.examples) {
      const noun = entry.examples === 1 ? 'example' : 'examples';
      part(footer, 'span', null, `${entry.examples} ${noun} there`);
    }
    return card;
  }

  function position(state) {
    const {card, link} = state;
    state.scrollX = window.scrollX;
    state.scrollY = window.scrollY;
    const viewport = document.documentElement;
    const bounds = link.getBoundingClientRect();
    const margin = narrow.matches ? 16 : edge;
    const width = viewport.clientWidth - 2 * margin;
    card.style.maxWidth = `${width}px`;
    card.style.width = narrow.matches ? `${width}px` : '';
    card.style.maxHeight = '';
    const below = viewport.clientHeight - bounds.bottom - gap - edge;
    const above = bounds.top - gap - edge;
    if (state.above === undefined) {
      state.above = card.offsetHeight > below && (card.offsetHeight <= above || above > below);
    }
    card.style.maxHeight = `${Math.max(0, state.above ? above : below)}px`;
    const left = narrow.matches ? margin : Math.max(margin, Math.min(bounds.left, viewport.clientWidth - margin - card.offsetWidth));
    card.style.left = `${left}px`;
    card.style.top = `${state.above ? bounds.top - gap - card.offsetHeight : bounds.bottom + gap}px`;

    const notes = card.querySelector('.word-card-note-text');
    if (notes) {
      const clipped = notes.classList.contains('word-card-clamped');
      const bottom = notes.getBoundingClientRect().bottom;
      for (const link of notes.querySelectorAll('a')) {
        const hidden = clipped && link.getBoundingClientRect().bottom > bottom + 0.5;
        if (hidden) {
          link.tabIndex = -1;
          link.setAttribute('aria-hidden', 'true');
        } else {
          link.removeAttribute('tabindex');
          link.removeAttribute('aria-hidden');
        }
      }
    }
  }

  function cancelOpening() {
    if (opening) {
      clearTimeout(opening.timer);
      cancelAnimationFrame(opening.frame);
    }
    opening = null;
  }

  function closeCard() {
    clearTimeout(leaveTimer);
    if (!active) return;
    const {link, card} = active;
    active = null;
    link.removeAttribute('aria-expanded');
    link.removeAttribute('aria-controls');
    link.classList.remove('word-card-active');
    card.remove();
  }

  function dismiss() {
    cancelOpening();
    closeCard();
  }

  function contains(state, target) {
    return state && (state.link.contains(target) || state.card?.contains(target));
  }

  function open(link, method) {
    if (active?.link === link || (opening?.link === link && opening.method === method)) return;
    cancelOpening();
    const request = {link, method};
    opening = request;
    const data = loadWords();
    const show = async () => {
      const words = await data;
      if (opening !== request) return;
      opening = null;
      const id = link.hash.slice(1);
      if (!words || !Object.hasOwn(words, id) || !link.isConnected) return;
      closeCard();
      const card = makeCard(link, words[id], method === 'touch');
      active = {link, card};
      link.after(card);
      link.classList.add('word-card-active');
      link.setAttribute('aria-expanded', 'true');
      link.setAttribute('aria-controls', card.id);
      position(active);
    };
    if (method === 'hover') {
      request.timer = setTimeout(show, 300);
    } else if (method === 'keyboard') {
      // Tab can scroll the newly focused link into view. Measure on the
      // first frame after that scroll, without the pointer's hover delay.
      request.frame = requestAnimationFrame(() => {
        request.frame = null;
        show();
      });
    } else {
      show();
    }
  }

  document.addEventListener('pointerover', event => {
    if (event.pointerType !== 'mouse') return;
    if (contains(active, event.target)) {
      clearTimeout(leaveTimer);
      return;
    }
    const link = entryLink(event.target);
    if (link && !link.contains(event.relatedTarget)) open(link, 'hover');
  });

  document.addEventListener('pointerout', event => {
    if (event.pointerType !== 'mouse') return;
    if (opening?.method === 'hover' && contains(opening, event.target) && !contains(opening, event.relatedTarget)) {
      cancelOpening();
    }
    if (contains(active, event.target) && !contains(active, event.relatedTarget) &&
        !contains(active, document.activeElement)) {
      clearTimeout(leaveTimer);
      leaveTimer = setTimeout(closeCard, 250);
    }
  });

  document.addEventListener('pointerdown', event => {
    keyboard = false;
    pointer = {link: entryLink(event.target), type: event.pointerType};
    if (event.pointerType === 'touch' && !contains(active, event.target) && !contains(opening, event.target)) dismiss();
  });

  document.addEventListener('click', event => {
    const link = entryLink(event.target);
    if (!link || event.defaultPrevented || !event.detail || pointer?.link !== link || pointer.type !== 'touch') return;
    if (active?.link === link || opening?.link === link) {
      dismiss();
      return;
    }
    if (loadingFailed || (loadedWords && !Object.hasOwn(loadedWords, link.hash.slice(1)))) return;
    event.preventDefault();
    open(link, 'touch');
  });

  document.addEventListener('focusin', event => {
    if (contains(active, event.target)) {
      clearTimeout(leaveTimer);
      return;
    }
    if (!keyboard || restoringFocus) return;
    const link = entryLink(event.target);
    if (link) open(link, 'keyboard');
  });

  document.addEventListener('focusout', event => {
    if (contains(active, event.target) && !contains(active, event.relatedTarget)) closeCard();
    if (opening?.method === 'keyboard' && opening.link === event.target) cancelOpening();
  });

  document.addEventListener('keydown', event => {
    keyboard = true;
    pointer = null;
    if (event.key !== 'Escape' || (!active && !opening)) return;
    const link = (active || opening).link;
    event.preventDefault();
    dismiss();
    restoringFocus = true;
    link.focus({preventScroll: true});
    restoringFocus = false;
  });

  window.addEventListener('scroll', () => {
    if (opening?.frame || (active && window.scrollX === active.scrollX && window.scrollY === active.scrollY)) return;
    dismiss();
  }, {passive: true});
  window.addEventListener('resize', dismiss);
})();
