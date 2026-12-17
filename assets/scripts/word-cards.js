(() => {
  'use strict';

  const script = document.currentScript;
  const scriptUrl = script?.src;
  const dataPath = script?.getAttribute('data-words-src');
  if (!scriptUrl || !dataPath || !window.PointerEvent || !window.matchMedia || !window.requestAnimationFrame ||
      !window.cancelAnimationFrame || !document.elementFromPoint || !Element.prototype.closest ||
      !Element.prototype.after || !Element.prototype.remove || !Element.prototype.scrollIntoView) return;

  const wordLink = 'a.glossterm[href]';
  const narrow = window.matchMedia('(max-width: 512px)');
  const edge = 8;
  const gap = 6;
  const pointerInset = 10; // Clear the rounded corner and the rotated square.
  const clickDelay = 350;
  let dataScript; // Released when the request settles or cards are disabled.
  let words; // Cached for the document's lifetime.
  let waitingTouchLinks; // Cleared when data settles or a reader follows the link.
  let disabled = false; // A failure disables cards until the document unloads.
  let state = {phase: 'idle'}; // A request owns its card and timers until dismissal or replacement.
  let pointer; // After release, keeps the hit record until click or its deadline.
  let keyboard = true; // Input mode changes on a key or a pointer press.
  let keyboardFocus; // Cleared when the reader moves focus away or presses with a pointer.
  let restoringFocus = false; // True only during the synchronous focus restoration.

  function loadWords() {
    if (dataScript || words) return;
    dataScript = document.createElement('script');
    dataScript.src = new URL(dataPath, scriptUrl).href;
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

  // The head line: the headword, then a listen button if the word has a
  // recording and the page plays recordings (sance.js defines CLL_LISTEN).
  function makeHead(entry) {
    const head = document.createElement('span');
    head.className = 'word-card-head';
    const word = document.createElement('b');
    word.lang = 'jbo';
    word.textContent = entry.word;
    head.append(word);
    const listen = window.CLL_LISTEN;
    if (typeof entry.audio === 'string' && entry.audio && typeof listen?.word === 'function') {
      try {
        head.append(listen.word(entry.audio, entry.word));
      } catch (error) {
        console.warn('No listen button in the word card', error);
      }
    }
    return head;
  }

  function makeCard(entry) {
    const card = document.createElement('span');
    // Keep the fixed-position box next to the trigger in the DOM.
    card.id = 'cll-word-card';
    card.className = 'word-card';
    card.lang = document.documentElement.lang;
    card.setAttribute('role', 'dialog');
    card.setAttribute('aria-label', `${entry.word}: glossary entry`);
    const bookStyle = getComputedStyle(document.body);
    card.style.fontSize = bookStyle.fontSize;
    card.style.fontFamily = bookStyle.fontFamily;
    card.innerHTML = entry.definition;
    card.prepend(makeHead(entry));
    const label = document.createElement('span');
    label.id = 'cll-word-card-label';
    label.hidden = true;
    const word = document.createElement('span');
    word.lang = 'jbo';
    word.textContent = entry.word;
    label.append(word, ': glossary entry');
    card.append(label);
    card.setAttribute('aria-labelledby', label.id);
    return card;
  }

  function linkLines(link) {
    return Array.from(link.getClientRects()).filter(line => line.width && line.height);
  }

  function placementGeometry(lines, cardBox) {
    const visual = window.visualViewport;
    return [visual?.offsetLeft, visual?.offsetTop, visual?.width, visual?.height,
      ...[cardBox, ...lines].flatMap(({x, y, width, height}) => [x, y, width, height])];
  }

  function watchPlacement(current) {
    current.frame = requestAnimationFrame(() => dispatch('placement-frame', current));
  }

  function place(state) {
    const {card, link} = state;
    const {scrollTop, scrollLeft} = card;
    const viewport = document.documentElement;
    const visual = window.visualViewport;
    const minX = visual?.offsetLeft ?? 0;
    const minY = visual?.offsetTop ?? 0;
    const viewWidth = Math.min(viewport.clientWidth, visual?.width ?? viewport.clientWidth);
    const maxY = minY + Math.min(viewport.clientHeight, visual?.height ?? viewport.clientHeight);
    const bounds = link.getBoundingClientRect();
    const lines = linkLines(link);
    const phone = narrow.matches;
    const margin = phone ? 16 : edge;
    const width = Math.max(0, viewWidth - 2 * margin);
    card.style.maxWidth = `${width}px`;
    card.style.width = phone ? `${width}px` : '';
    card.style.maxHeight = '';
    const belowStart = Math.max(minY + edge, bounds.bottom + gap);
    const aboveEnd = Math.min(maxY - edge, bounds.top - gap);
    const below = maxY - edge - belowStart;
    const above = aboveEnd - minY - edge;
    if (state.above === undefined) {
      const height = card.getBoundingClientRect().height;
      // Keep the chosen side until the geometry changes.
      state.above = height > below && (height <= above || above > below);
    }
    card.style.maxHeight = `${Math.max(0, state.above ? above : below)}px`;
    const {width: cardWidth, height: cardHeight} = card.getBoundingClientRect();
    const line = state.above ? lines[0] : lines[lines.length - 1];
    const middle = line && (line.left + line.right) / 2;
    let left = phone ? minX + margin : bounds.left;
    // Keep the full-width card centered unless the inset would miss the word.
    if (line) {
      left = Math.min(left, middle - pointerInset);
      if (phone) left = Math.max(left, middle + pointerInset - cardWidth);
    }
    left = Math.max(minX + edge, Math.min(left, minX + viewWidth - edge - cardWidth));
    const top = state.above ? aboveEnd - cardHeight : belowStart;
    card.style.left = `${left}px`;
    card.style.top = `${Math.max(minY + edge, Math.min(top, maxY - edge - cardHeight))}px`;

    const box = card.getBoundingClientRect();
    if (line && line.bottom > minY && line.top < maxY && middle >= minX && middle <= minX + viewWidth &&
        middle >= box.left && middle <= box.right && box.width >= 2 * pointerInset) {
      const x = Math.max(box.left + pointerInset, Math.min(middle, box.right - pointerInset));
      link.style.setProperty('--word-card-pointer-x', `${x}px`);
      link.style.setProperty('--word-card-pointer-y', `${state.above ? box.bottom : box.top}px`);
      link.dataset.wordCardPointer = state.above ? 'bottom' : 'top';
    } else {
      delete link.dataset.wordCardPointer;
    }

    if (card.scrollHeight > card.clientHeight || card.scrollWidth > card.clientWidth) card.tabIndex = 0;
    else card.removeAttribute('tabindex');
    card.scrollTop = scrollTop;
    card.scrollLeft = scrollLeft;
    state.geometry = placementGeometry(lines, box);
  }

  function focusLink(link) {
    restoringFocus = true;
    try {
      link.focus({preventScroll: true});
      keyboardFocus = keyboard && document.activeElement === link ? link : null;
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
    if (owner === 'pointer') return focus !== keyboardFocus || !hasPageFocus(focus);
    return link.contains(focus) || (owner === 'touch' && !hasPageFocus(focus));
  }

  function selectingCard() {
    if (!state.card) return false;
    const selection = document.getSelection?.();
    // Read the live selection so collapsing it ends protection.
    return selection?.rangeCount && !selection.isCollapsed && selection.getRangeAt(0).intersectsNode(state.card);
  }

  function protectedFromPointer() {
    const focus = document.activeElement;
    return state.owner === 'touch' || (focus === keyboardFocus && contains(focus)) || selectingCard() ||
      state.mousePress || (pointer?.inside === state && !pointer.release);
  }

  function clearLeave() {
    clearTimeout(state.leave);
    delete state.leave;
  }

  function syncLeave() {
    if (!state.mouseOutside || protectedFromPointer()) {
      clearLeave();
    } else if (state.phase === 'pending') {
      dismiss();
    } else if (!state.leave) {
      // Ends when the mouse returns, protection resumes, or the timer fires.
      const current = state;
      state.leave = setTimeout(() => dispatch('pointer-left', current), 250);
    }
  }

  function trackMouse(target) {
    if (contains(target)) {
      delete state.mouseOutside;
      clearLeave();
    } else if (state.link) {
      state.mouseOutside = true; // Cleared on return or dismissal.
      syncLeave();
    }
  }

  function endPress(keepActivation = false) {
    delete state.mousePress;
    if (!keepActivation) pointer = null;
    syncLeave();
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
        delete link.dataset.wordCardPointer;
        link.style.removeProperty('--word-card-pointer-x');
        link.style.removeProperty('--word-card-pointer-y');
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
        clearLeave();
        state.owner = owner;
        place(state);
        return true;
      }
    }
    dismiss({restore: owner === 'pointer'});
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
    pending.ready = true; // This request's delay elapsed. Dismissal discards it.
    if (!words) return;
    const {link, owner, offsets} = pending;
    if (!document.contains(link) || !canShow(link, owner) ||
        [...offsets].some(([container, previous]) => moved(container, previous))) {
      dismiss();
      return;
    }
    const id = link.hash.slice(1);
    const entry = Object.prototype.hasOwnProperty.call(words, id) && words[id];
    if (!entry || typeof entry.word !== 'string' || typeof entry.definition !== 'string') {
      disableCards();
      return;
    }
    Object.assign(state, {card: makeCard(entry), phase: 'open'});
    delete state.ready;
    const {card} = state;
    link.after(card);
    if (getComputedStyle(card).position !== 'fixed') {
      disableCards();
      return;
    }
    link.classList.add('word-card-active');
    link.setAttribute('aria-expanded', 'true');
    link.setAttribute('aria-controls', card.id);
    place(state);
    state.offsets = scrollOffsets(link);
    delete state.resumeLink;
    watchPlacement(state);
  }

  function handleClick(event) {
    const action = activationTarget(event.target);
    if (!event.detail || event.pointerId === -1) {
      // Non-pointer activation can have a nonzero click count in Firefox.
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
      if (matches) return;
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
          // Cleared on opening or dismissal. Only a pending direct tap can resume on failure.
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
    if (stayedInCard || state.card?.contains(hit)) return;
    if (press && !contains(hit)) dismiss();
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
      case 'placement-frame': {
        if (state !== event) break;
        // A late layout change can move the word without a scroll or resize event.
        const lines = linkLines(state.link);
        if (!lines.length) {
          dismiss();
          break;
        }
        const geometry = placementGeometry(lines, state.card.getBoundingClientRect());
        if (geometry.length !== state.geometry.length ||
            geometry.some((value, i) => value !== state.geometry[i])) {
          delete state.above;
          place(state);
        }
        watchPlacement(state);
        break;
      }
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
          delete state.mouseOutside;
          clearLeave();
          break;
        }
        const link = entryLink(event.target);
        if (link && !link.contains(event.relatedTarget)) request(link, 'pointer');
        break;
      }
      case 'pointermove': {
        // A native drag can suppress boundary events until after its release.
        if (event.pointerType !== 'mouse' || event.buttons || state.phase !== 'open') break;
        trackMouse(event.target);
        if (!contains(event.target)) request(entryLink(event.target), 'pointer');
        break;
      }
      case 'pointerout': {
        if (event.pointerType !== 'mouse' || !contains(event.target) ||
            contains(event.relatedTarget)) break;
        state.mouseOutside = true; // Cleared on return or dismissal.
        syncLeave();
        break;
      }
      case 'pointer-left':
        if (state === event) {
          clearLeave();
          if (state.mouseOutside && !protectedFromPointer()) dismiss();
        }
        break;
      case 'pointerdown': {
        const target = pointerHit(event);
        const inside = state.card?.contains(target) ? state : null;
        keyboard = false;
        keyboardFocus = null;
        if (inside) clearLeave();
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
        } else if (!pointer && state.card?.contains(event.target)) {
          // Follow a compatibility press without a matching pointerdown.
          keyboard = false;
          keyboardFocus = null;
          state.mousePress = true;
          clearLeave();
        }
        break;
      }
      case 'mouseup':
        if (!event.buttons) endPress(Boolean(pointer?.release));
        break;
      case 'selectstart':
        if (state.card?.contains(event.target)) clearLeave();
        break;
      case 'selectionchange':
        syncLeave();
        break;
      case 'contextmenu':
        if (!contains(event.target) && pointer?.inside !== state) dismiss();
        endPress();
        break;
      case 'dragend': {
        if (!state.card?.contains(event.target) && pointer?.inside !== state && !state.mousePress) break;
        const hit = document.elementFromPoint(event.clientX, event.clientY);
        trackMouse(hit);
        endPress();
        if (!contains(hit)) request(entryLink(hit), 'pointer');
        break;
      }
      case 'lostpointercapture':
        if (pointer?.id === event.pointerId && !pointer.release) endPress();
        break;
      case 'pointerup': {
        const press = pointer;
        if (press?.id !== event.pointerId) break;
        const target = pointerHit(event);
        press.release = {action: activationTarget(target), inside: state.card?.contains(target), target};
        const selection = state;
        setTimeout(() => dispatch('click-expired', {press, selection, target}), clickDelay);
        if (press.type === 'mouse') trackMouse(target);
        endPress(true);
        break;
      }
      case 'click-expired':
        if (pointer !== event.press) break;
        if (event.press.type === 'touch' && state === event.selection &&
            event.press.inside !== state && !contains(event.target)) dismiss();
        endPress();
        break;
      case 'click':
        handleClick(event);
        if (event.detail) endPress();
        break;
      case 'pointercancel':
        if (pointer?.id !== event.pointerId) break;
        if (state === pointer.focused && pointer.inside !== state && !contains(document.activeElement)) dismiss();
        endPress();
        break;
      case 'focusin':
        if (restoringFocus) break;
        keyboardFocus = keyboard ? event.target : null;
        if (contains(event.target)) {
          syncLeave();
          if (state.card?.contains(event.target)) break;
        } else {
          dismiss({restore: false});
        }
        if (keyboard) request(entryLink(event.target), 'keyboard');
        break;
      case 'focusout':
        if (restoringFocus) break;
        if (event.target === keyboardFocus) keyboardFocus = null;
        if (!contains(event.target) || contains(event.relatedTarget)) break;
        // A press on card content can blur the trigger to the body.
        // Other presses can also blur before the browser chooses a click
        // target. A focus move to an outside element still dismisses.
        if (!hasPageFocus(event.relatedTarget) && (state.mousePress || selectingCard() ||
            pointer?.inside === state || pointer?.type === 'touch' ||
            (state.card && pointer?.focusedCard === state.card))) break;
        dismiss({restore: false});
        break;
      case 'keydown':
        keyboard = true;
        endPress();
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
        dismiss();
        break;
      case 'blur':
        dismiss();
        keyboardFocus = null;
        endPress();
        break;
    }
  }

  function enableCards() {
    for (const type of ['pointerover', 'pointerout', 'pointermove', 'pointerdown', 'pointerup', 'pointercancel',
      'lostpointercapture', 'dragend', 'mousedown', 'mouseup', 'selectstart', 'selectionchange',
      'contextmenu', 'focusin', 'focusout', 'keydown']) {
      document.addEventListener(type, event => dispatch(type, event));
    }
    document.addEventListener('click', event => dispatch('click', event), {capture: true});
    window.addEventListener('scroll', event => dispatch('scroll', event), {capture: true, passive: true});
    window.addEventListener('resize', () => dispatch('resize'));
    window.visualViewport?.addEventListener('resize', () => dispatch('resize'));
    window.addEventListener('blur', () => dispatch('blur'));
  }

  function afterLoad() {
    Promise.resolve(document.fonts?.ready).then(enableCards);
  }

  if (document.readyState === 'complete') afterLoad();
  else window.addEventListener('load', afterLoad, {once: true});
})();
