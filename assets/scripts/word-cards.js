(() => {
  'use strict';

  const dataUrl = document.currentScript?.getAttribute('data-words-src');
  if (!dataUrl || !window.PointerEvent || !window.matchMedia || !window.requestAnimationFrame ||
      !window.cancelAnimationFrame || !document.elementFromPoint || !Element.prototype.closest ||
      !Element.prototype.after || !Element.prototype.remove || !Element.prototype.scrollIntoView) return;

  const wordLink = 'a.glossterm[href]';
  const narrow = window.matchMedia('(max-width: 512px)');
  const edge = 8;
  const gap = 6;
  const touchClickDelay = 350;
  let dataScript;
  let words;
  let waitingTouchLinks;
  let disabled = false;
  let state = {phase: 'idle'};
  let pointer;
  let keyboard = true;
  let restoringFocus = false;

  function loadWords() {
    if (dataScript || words) return;
    dataScript = document.createElement('script');
    dataScript.src = dataUrl;
    dataScript.onload = () => dispatch('data-loaded');
    dataScript.onerror = () => dispatch('data-failed');
    window.addEventListener('error', dataExecutionError);
    document.head.append(dataScript);
  }

  function dataExecutionError(event) {
    // A script can assign the global and then throw, before its load event.
    if (event.filename && event.filename === dataScript?.src) dispatch('data-failed');
  }

  function releaseDataScript(remove = false) {
    window.removeEventListener('error', dataExecutionError);
    const script = dataScript;
    dataScript = null;
    if (remove) script?.remove();
  }

  function disableCards(resume = true) {
    if (disabled) return;
    disabled = true;
    const link = resume && state.resumeLink;
    try {
      dismiss();
    } finally {
      pointer = null;
      waitingTouchLinks = null;
      releaseDataScript(true);
      // Only a direct tap that is still waiting for its card can resume.
      if (link && document.contains(link)) link.click();
    }
  }

  function entryLink(target) {
    const link = target?.closest?.(wordLink);
    return link && link.hash.startsWith('#valsi-') ? link : null;
  }

  function activationTarget(target) {
    return target?.closest?.('a[href], button');
  }

  function pointerHit(event) {
    // Touch adjustment and implicit capture can both redirect pointer events.
    if ((event.isTrusted && event.pointerType === 'touch') ||
        event.target.hasPointerCapture?.(event.pointerId)) {
      return document.elementFromPoint(event.clientX, event.clientY);
    }
    return event.target;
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
      if (entry.type) label(meta, entry.type);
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
      part(glosses, 'span', null, entry.glosses);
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

  function focusLink(link) {
    restoringFocus = true;
    try {
      link.focus({preventScroll: true});
    } finally {
      restoringFocus = false;
    }
  }

  function contains(target) {
    return state.link?.contains(target) || state.card?.contains(target);
  }

  function hasPageFocus(focus) {
    return focus && focus !== document.body && focus !== document.documentElement;
  }

  function canShow(link, owner) {
    const focus = document.activeElement;
    return link.contains(focus) || (owner !== 'keyboard' && !hasPageFocus(focus));
  }

  function retainCard(target) {
    if (!state.card?.contains(target)) return false;
    // A press or text selection inside the card is an active interaction.
    // Focus can move to the body, and a drag can end outside the card.
    state.interacting = true;
    clearTimeout(state.leave);
    return true;
  }

  function protectedFromPointer() {
    const focus = document.activeElement;
    return state.interacting || state.owner === 'touch' || state.card?.contains(focus) ||
      (state.owner === 'keyboard' && keyboard && contains(focus));
  }

  function dismiss({restore = true, focusTrigger = false} = {}) {
    if (state.phase === 'idle') return;
    const {link, card, timer, frame, leave} = state;
    const focus = document.activeElement;
    const restoreFocus = focusTrigger || (restore && card &&
      (card.contains(focus) || (pointer?.focusedCard === card && !hasPageFocus(focus))));
    state = {phase: 'idle'};
    clearTimeout(timer);
    cancelAnimationFrame(frame);
    clearTimeout(leave);
    try {
      if (card) {
        link.removeAttribute('aria-expanded');
        link.removeAttribute('aria-controls');
        link.classList.remove('word-card-active');
      }
      if (restoreFocus) focusLink(link);
    } finally {
      card?.remove();
    }
  }

  function scrollOffset(container) {
    return container === document ? [window.scrollX, window.scrollY] : [container.scrollLeft, container.scrollTop];
  }

  function scrollOffsets(link) {
    const offsets = new Map([[document, scrollOffset(document)]]);
    for (let ancestor = link.parentElement; ancestor; ancestor = ancestor.parentElement) {
      offsets.set(ancestor, scrollOffset(ancestor));
    }
    return offsets;
  }

  function moved(container, previous) {
    return !previous || scrollOffset(container).some((offset, index) => offset !== previous[index]);
  }

  function request(link, owner) {
    if (!link || !canShow(link, owner) || (owner === 'pointer' && protectedFromPointer())) return false;
    if (state.link === link) {
      if (state.owner === owner || owner === 'pointer') return true;
      if (state.phase === 'open') {
        clearTimeout(state.leave);
        state.owner = owner;
        state.card.classList.toggle('word-card-touch', owner === 'touch');
        return true;
      }
    }
    dismiss({restore: false});
    if (owner === 'keyboard') {
      // Finish the focus reveal before recording offsets. Scrolling after
      // this point dismisses a pending card as well as a visible one.
      link.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'});
    }
    const pending = {phase: 'pending', owner, link, offsets: scrollOffsets(link)};
    state = pending;
    loadWords();
    const ready = () => dispatch('ready', pending);
    if (owner === 'pointer') {
      pending.timer = setTimeout(ready, 300);
    } else if (owner === 'keyboard') {
      pending.frame = requestAnimationFrame(ready);
    } else {
      show(pending);
    }
    return state === pending;
  }

  function show(pending) {
    if (state !== pending) return;
    pending.ready = true;
    if (!words) return;
    const {link, owner, offsets} = pending;
    if (!document.contains(link) || !canShow(link, owner) ||
        [...offsets].some(([container, previous]) => moved(container, previous))) {
      dismiss();
      return;
    }
    const id = link.hash.slice(1);
    const entry = Object.prototype.hasOwnProperty.call(words, id) && words[id];
    if (!entry || typeof entry.word !== 'string' || typeof entry.definition !== 'string' ||
        !Array.isArray(entry.rafsi)) {
      disableCards();
      return;
    }
    Object.assign(state, makeCard(link, entry, owner === 'touch'), {phase: 'open'});
    const {card} = state;
    link.after(card);
    if (getComputedStyle(card).position !== 'fixed') {
      disableCards();
      return;
    }
    link.classList.add('word-card-active');
    link.setAttribute('aria-expanded', 'true');
    link.setAttribute('aria-controls', card.id);
    position(state);
    state.offsets = scrollOffsets(link);
    delete state.resumeLink;
  }

  function handleClick(event) {
    const action = activationTarget(event.target);
    if (!event.detail || event.pointerId === -1) {
      // Non-pointer activation can have a nonzero click count in Firefox.
      if (action && action === state.toggle && !event.defaultPrevented) toggleNotes();
      return;
    }

    const press = pointer;
    const release = press?.release;
    const matches = action && action === press?.action && action === release?.action;
    const link = entryLink(action);
    const cardAction = state.card?.contains(action);
    const touch = press?.type === 'touch';
    const stayedInCard = press?.inside === state;

    if (cardAction) {
      if (matches) {
        if (action === state.toggle && !event.defaultPrevented) toggleNotes();
        return;
      }
      event.preventDefault();
    } else if (link && (touch || !matches)) {
      if (touch && matches && press.openTouchCard === state && state.link === link && !event.defaultPrevented) {
        dismiss();
        return;
      }
      if (touch && matches && waitingTouchLinks?.has(link) && !event.defaultPrevented) {
        // A reader tapping again can follow the link even if the request hangs.
        disableCards(false);
        return;
      }

      // An adjusted hit from inert book text can identify a first tap. It
      // cannot follow the link or steal a press from the card or another control.
      const canOpen = release && !press.inside && !release.inside &&
        (!press.action || press.action === link) && (!release.action || release.action === link);
      if (touch && !event.defaultPrevented && canOpen) {
        const focus = document.activeElement;
        if (!link.contains(focus) && (hasPageFocus(focus) || press.focusedCard)) focusLink(link);
        if (request(link, 'touch')) {
          if (!words) {
            waitingTouchLinks ??= new Set();
            waitingTouchLinks.add(link);
          }
          if (matches && state.phase === 'pending') state.resumeLink = link;
          event.preventDefault();
        } else if (!matches && !disabled) {
          event.preventDefault();
        }
        return;
      }
      event.preventDefault();
    } else if (touch && press.inside && action) {
      event.preventDefault();
      // Underlying book controls can have their own click listeners.
      event.stopPropagation();
    }

    const hit = release ? release.target : event.target;
    if (stayedInCard || retainCard(hit)) return;
    if (press && !contains(hit)) dismiss();
  }

  function toggleNotes() {
    const {toggle, noteText} = state;
    const expanded = !noteText.classList.toggle('word-card-clamped');
    toggle.setAttribute('aria-expanded', String(expanded));
    toggle.textContent = expanded ? 'Show fewer notes' : 'Show all notes';
    position(state);
  }

  // Only this dispatcher can start, promote, open or dismiss a card.
  // The pending record also identifies its async completions.
  function dispatch(type, event) {
    if (disabled) return;
    try {
      transition(type, event);
    } catch (error) {
      console.warn('Word cards disabled', error);
      disableCards();
    }
  }

  function transition(type, event) {
    switch (type) {
      case 'ready':
        show(event);
        break;
      case 'data-loaded': {
        const entries = window.CLL_WORDS;
        if (!entries || typeof entries !== 'object' || Array.isArray(entries)) {
          disableCards();
          break;
        }
        releaseDataScript();
        words = entries;
        waitingTouchLinks = null;
        if (state.phase === 'pending' && state.ready) show(state);
        break;
      }
      case 'data-failed':
        disableCards();
        break;
      case 'pointerover': {
        if (event.pointerType !== 'mouse') break;
        if (contains(event.target)) {
          clearTimeout(state.leave);
          break;
        }
        const link = entryLink(event.target);
        if (link && !link.contains(event.relatedTarget)) request(link, 'pointer');
        break;
      }
      case 'pointerout': {
        if (event.pointerType !== 'mouse' || !contains(event.target) ||
            contains(event.relatedTarget) || protectedFromPointer()) break;
        if (state.phase === 'pending') {
          dismiss();
        } else {
          clearTimeout(state.leave);
          const current = state;
          state.leave = setTimeout(() => dispatch('pointer-left', current), 250);
        }
        break;
      }
      case 'pointer-left':
        if (state === event && !protectedFromPointer()) dismiss();
        break;
      case 'pointerdown': {
        const target = pointerHit(event);
        const inside = retainCard(target) ? state : null;
        if (!inside) keyboard = false;
        pointer = {
          id: event.pointerId, type: event.pointerType, inside,
          action: activationTarget(target),
          openTouchCard: state.phase === 'open' && state.owner === 'touch' ? state : null,
          focused: contains(document.activeElement) ? state : null,
          focusedCard: state.card?.contains(document.activeElement) ? state.card : null,
        };
        break;
      }
      case 'mousedown': {
        // WebKit's compatibility event can focus a different control before
        // it delivers the click. Keep focus with the real press in that case.
        const action = activationTarget(event.target);
        if (pointer?.type === 'touch' && action &&
            (action !== pointer.action || (pointer.release && action !== pointer.release.action)) &&
            (entryLink(action) || state.card?.contains(action) || pointer.inside)) {
          event.preventDefault();
        } else {
          retainCard(event.target);
        }
        break;
      }
      case 'selectstart':
        retainCard(event.target);
        break;
      case 'selectionchange':
        retainCard(document.getSelection()?.anchorNode);
        break;
      case 'contextmenu':
        if (!retainCard(event.target) && !contains(event.target) && pointer?.inside !== state) dismiss();
        break;
      case 'pointerup': {
        const press = pointer;
        if (press?.id !== event.pointerId) break;
        const target = pointerHit(event);
        press.release = {action: activationTarget(target), inside: state.card?.contains(target), target};
        if (press.type !== 'touch') break;
        const selection = state;
        setTimeout(() => dispatch('touch-release', {press, selection, target}), touchClickDelay);
        break;
      }
      case 'touch-release':
        if (pointer !== event.press) break;
        if (state === event.selection && event.press.inside !== state && !contains(event.target)) dismiss();
        pointer = null;
        break;
      case 'click':
        handleClick(event);
        if (event.detail) pointer = null;
        break;
      case 'pointercancel':
        if (pointer?.id !== event.pointerId) break;
        if (state === pointer.focused && pointer.inside !== state && !contains(document.activeElement)) dismiss();
        pointer = null;
        break;
      case 'focusin':
        if (restoringFocus) break;
        if (contains(event.target)) {
          clearTimeout(state.leave);
          if (state.card?.contains(event.target)) break;
        } else {
          dismiss({restore: false});
        }
        if (keyboard) request(entryLink(event.target), 'keyboard');
        break;
      case 'focusout':
        if (restoringFocus || !contains(event.target) || contains(event.relatedTarget)) break;
        // A press on card content can blur the trigger to the body.
        // Other presses can also blur before the browser chooses a click
        // target. A focus move to an outside element still dismisses.
        if (!hasPageFocus(event.relatedTarget) && (state.interacting || pointer?.type === 'touch' ||
            (state.card && pointer?.focusedCard === state.card))) break;
        dismiss({restore: false});
        break;
      case 'keydown':
        keyboard = true;
        pointer = null;
        if (event.key !== 'Escape' || state.phase === 'idle') break;
        event.preventDefault();
        dismiss({focusTrigger: true});
        break;
      case 'scroll': {
        const container = event.target === window ? document : event.target;
        if (state.link && container.contains?.(state.link) &&
            moved(container, state.offsets.get(container))) dismiss();
        break;
      }
      case 'resize':
      case 'blur':
        dismiss();
        break;
    }
  }

  for (const type of ['pointerover', 'pointerout', 'pointerdown', 'pointerup', 'pointercancel',
    'mousedown', 'selectstart', 'selectionchange', 'contextmenu', 'focusin', 'focusout', 'keydown']) {
    document.addEventListener(type, event => dispatch(type, event));
  }
  document.addEventListener('click', event => dispatch('click', event), {capture: true});
  window.addEventListener('scroll', event => dispatch('scroll', event), {capture: true, passive: true});
  window.addEventListener('resize', () => dispatch('resize'));
  window.addEventListener('blur', () => dispatch('blur'));
})();
