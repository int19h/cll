(() => {
  'use strict';

  const dataUrl = document.currentScript.getAttribute('data-words-src');
  const wordLink = 'a.glossterm[href]';
  const narrow = window.matchMedia('(max-width: 512px)');
  const edge = 8;
  const gap = 6;
  const touchClickDelay = 350;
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
    card.lang = document.documentElement.lang;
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
      if (entry.type) {
        const type = label(meta);
        type.innerHTML = entry.type;
      }
      if (entry.selmaho) {
        separate();
        label(meta, "selma'o ").lang = 'jbo';
        part(meta, 'span', null, entry.selmaho).lang = 'jbo';
      }
      if (entry.rafsi.length) {
        separate();
        label(meta, 'rafsi ').lang = 'jbo';
        part(meta, 'em', null, entry.rafsi.join(' ')).lang = 'jbo';
      }
    }
    part(card, 'span', 'word-card-definition').innerHTML = entry.definition;
    if (entry.glosses) {
      const glosses = part(card, 'span', 'word-card-glosses');
      label(glosses, 'glosses ');
      part(glosses, 'span').innerHTML = entry.glosses;
    }
    let toggle;
    let noteText;
    const references = new Map();
    if (entry.notes) {
      const notes = part(card, 'span', 'word-card-notes');
      if (entry.longNotes) {
        // The button comes first in tab order, and appears below the excerpt.
        toggle = part(notes, 'button', 'word-card-more', 'Show all notes');
        toggle.type = 'button';
        toggle.setAttribute('aria-expanded', 'false');
        toggle.setAttribute('aria-controls', 'cll-word-card-notes');
      }
      noteText = part(notes, 'span', 'word-card-note-text');
      noteText.id = 'cll-word-card-notes';
      label(noteText, 'notes ');
      const text = part(noteText, 'span');
      text.innerHTML = entry.notes;
      for (const reference of text.querySelectorAll('a[href^="#valsi-"]')) {
        const destination = new URL(link.href);
        destination.hash = reference.hash;
        reference.href = destination.href;
        references.set(reference, reference.href);
      }
      if (toggle) {
        noteText.classList.add('word-card-clamped');
        toggle.addEventListener('click', () => {
          const expanded = !noteText.classList.toggle('word-card-clamped');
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
    return {card, link, noteText, toggle, references};
  }

  function position(state) {
    const {card, link, noteText, toggle, references} = state;
    const viewport = document.documentElement;
    const bounds = link.getBoundingClientRect();
    const margin = narrow.matches ? 16 : edge;
    const width = viewport.clientWidth - 2 * margin;
    card.style.maxWidth = `${width}px`;
    card.style.width = narrow.matches ? `${width}px` : '';
    card.style.maxHeight = '';
    const belowStart = Math.max(edge, bounds.bottom + gap);
    const aboveEnd = Math.min(viewport.clientHeight - edge, bounds.top - gap);
    const below = viewport.clientHeight - edge - belowStart;
    const above = aboveEnd - edge;
    if (state.above === undefined) {
      const height = card.getBoundingClientRect().height;
      state.above = height > below && (height <= above || above > below);
    }
    card.style.maxHeight = `${Math.max(0, state.above ? above : below)}px`;
    const {width: cardWidth, height: cardHeight} = card.getBoundingClientRect();
    const left = narrow.matches ? margin : Math.max(margin, Math.min(bounds.left, viewport.clientWidth - margin - cardWidth));
    const oppositeEdge = viewport.clientHeight - edge - cardHeight;
    card.style.left = `${left}px`;
    card.style.top = state.above ? '' : `${Math.max(edge, Math.min(belowStart, oppositeEdge))}px`;
    card.style.bottom = state.above ? `${Math.max(edge, Math.min(viewport.clientHeight - aboveEnd, oppositeEdge))}px` : '';

    if (toggle) {
      const clipped = noteText.classList.contains('word-card-clamped');
      const bottom = noteText.getBoundingClientRect().bottom;
      const hidden = new Set(clipped ? [...references.keys()].filter(reference =>
        reference.getBoundingClientRect().bottom > bottom + 0.5) : []);
      for (const [reference, href] of references) {
        // An offscreen reference is plain text in the collapsed note. The
        // complete sentence stays available to assistive technology.
        if (hidden.has(reference)) {
          if (reference === document.activeElement) toggle.focus({preventScroll: true});
          reference.removeAttribute('href');
        } else {
          reference.href = href;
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

  function focusLink(link) {
    restoringFocus = true;
    link.focus({preventScroll: true});
    restoringFocus = false;
  }

  function closeCard({restore = true, focusTrigger = false} = {}) {
    clearTimeout(leaveTimer);
    if (!active) return;
    const {link, card} = active;
    const focus = document.activeElement;
    const restoreFocus = focusTrigger || (restore && (card.contains(focus) ||
      (pointer?.focusedCard === card && (focus === document.body || !focus))));
    active = null;
    link.removeAttribute('aria-expanded');
    link.removeAttribute('aria-controls');
    link.classList.remove('word-card-active');
    if (restoreFocus) focusLink(link);
    card.remove();
  }

  function dismiss() {
    cancelOpening();
    closeCard();
  }

  function contains(state, target) {
    return state && (state.link.contains(target) || state.card?.contains(target));
  }

  function protectedFromHover(state) {
    if (!state) return false;
    const focus = document.activeElement;
    // A touch card stays open until an explicit dismissal or focus change.
    // Keyboard ownership lasts through the Tab from trigger to controls.
    return state.method === 'touch' || state.card?.contains(focus) ||
      (state.method === 'keyboard' && keyboard && contains(state, focus));
  }

  function canOpen(link, method) {
    if (method === 'hover') return !protectedFromHover(active) && !protectedFromHover(opening);
    if (method === 'keyboard') return link.contains(document.activeElement);
    return true;
  }

  function open(link, method) {
    if (!canOpen(link, method)) return;
    if (active?.link === link) {
      if (method !== 'hover') {
        cancelOpening();
        clearTimeout(leaveTimer);
        active.method = method;
        active.card.classList.toggle('word-card-touch', method === 'touch');
      }
      return;
    }
    if (opening?.link === link && opening.method === method) return;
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
      if (!canOpen(link, method)) return;
      closeCard();
      active = makeCard(link, words[id], method === 'touch');
      active.method = method;
      const {card} = active;
      link.after(card);
      link.classList.add('word-card-active');
      link.setAttribute('aria-expanded', 'true');
      link.setAttribute('aria-controls', card.id);
      position(active);
      // Ignore scroll events queued while the browser brought a newly
      // focused trigger into view.
      active.scrollOffsets = new Map([[document, scrollOffset(document)]]);
      for (let ancestor = link.parentElement; ancestor; ancestor = ancestor.parentElement) {
        active.scrollOffsets.set(ancestor, scrollOffset(ancestor));
      }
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
        !protectedFromHover(active)) {
      clearTimeout(leaveTimer);
      leaveTimer = setTimeout(() => {
        if (!protectedFromHover(active)) closeCard();
      }, 250);
    }
  });

  document.addEventListener('pointerdown', event => {
    keyboard = false;
    pointer = {
      id: event.pointerId, type: event.pointerType,
      focusedCard: active?.card.contains(document.activeElement) ? active.card : null,
    };
  });

  document.addEventListener('pointerup', event => {
    const press = pointer;
    if (press?.id !== event.pointerId || press.type !== 'touch') return;
    const target = event.target;
    // WebKit can deliver a mouse-typed click to a nearby link. Keep the
    // touch sequence alive through the compatibility click interval.
    // If there is no click, use the release target for outside dismissal.
    setTimeout(() => {
      if (pointer !== press) return;
      if (!contains(active, target) && !contains(opening, target)) dismiss();
      pointer = null;
    }, touchClickDelay);
  });

  document.addEventListener('click', event => {
    const press = event.detail ? pointer : null;
    if (!press) return;
    const link = entryLink(event.target);
    if (press.type === 'touch') {
      if (link && !event.defaultPrevented) {
        const secondTap = [active, opening].some(state => state?.link === link && state.method === 'touch');
        if (secondTap) dismiss();
        else if (!loadingFailed && (!loadedWords || Object.hasOwn(loadedWords, link.hash.slice(1)))) {
          event.preventDefault();
          open(link, 'touch');
        }
      } else if (!contains(active, event.target) && !contains(opening, event.target)) {
        dismiss();
      }
    } else if ([active, opening].some(state => state?.method === 'touch') &&
        !contains(active, event.target) && !contains(opening, event.target)) {
      dismiss();
    } else if (press.focusedCard && active?.card === press.focusedCard &&
        !contains(active, event.target) && !contains(active, document.activeElement)) {
      closeCard();
    }
    pointer = null;
  });

  document.addEventListener('pointercancel', event => {
    if (pointer?.id !== event.pointerId) return;
    if (pointer?.focusedCard && active?.card === pointer.focusedCard &&
        !contains(active, document.activeElement)) closeCard();
    pointer = null;
  });

  document.addEventListener('focusin', event => {
    if (contains(active, event.target)) clearTimeout(leaveTimer);
    if (!keyboard || restoringFocus) return;
    const link = entryLink(event.target);
    if (link) open(link, 'keyboard');
  });

  document.addEventListener('focusout', event => {
    if (contains(active, event.target) && !contains(active, event.relatedTarget)) {
      // A pointer on inert text can clear focus before the click. Handle
      // that dismissal after the browser has chosen its focus target.
      const destination = event.relatedTarget;
      const pointerMayStillClick = pointer?.type === 'touch' || pointer?.focusedCard === active.card;
      if ((destination && destination !== document.body) || !pointerMayStillClick) closeCard({restore: false});
    }
    if (opening?.method === 'keyboard' && opening.link === event.target) cancelOpening();
  });

  document.addEventListener('keydown', event => {
    keyboard = true;
    pointer = null;
    if (event.key !== 'Escape' || (!active && !opening)) return;
    const link = opening?.link;
    event.preventDefault();
    cancelOpening();
    if (active) closeCard({focusTrigger: true});
    else focusLink(link);
  });

  function scrollOffset(container) {
    return container === document ? [window.scrollX, window.scrollY] : [container.scrollLeft, container.scrollTop];
  }

  window.addEventListener('scroll', event => {
    const container = event.target === window ? document : event.target;
    if (opening && !opening.frame && container.contains?.(opening.link)) cancelOpening();
    if (!active || !container.contains?.(active.link)) return;
    const previous = active.scrollOffsets.get(container);
    if (!previous || scrollOffset(container).some((offset, index) => offset !== previous[index])) closeCard();
  }, {capture: true, passive: true});
  window.addEventListener('resize', dismiss);
})();
