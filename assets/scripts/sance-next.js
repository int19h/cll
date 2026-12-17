// Listen buttons for the recordings of examples and glossary words.
//
// The build marks what has a recording: a data-audio attribute on a
// numbered example, a span.guibutton marker in a glossary entry, and an
// audio field in the word card data. The buttons appear at load. A
// recording is requested only when a reader presses its button.
// word-cards.js calls window.CLL_LISTEN to add a button to a word card.
(function () {
	'use strict';

	var SVG = 'http://www.w3.org/2000/svg';
	var XML = 'http://www.w3.org/XML/1998/namespace';
	var EXAMPLES = 'assets/media/examples/';
	var WORDS = 'assets/media/vreji/';
	// The head in profile with two sound arcs, on the 20-unit icon grid.
	var ICON = [
		'M4.6 18v-2.6c0-.9-.3-1.6-.9-2.4C2.7 11.6 2 10 2 8.1 2 4.9 4.6 2.3 7.8 2.3c2.7 0 4.5 1.8 4.6 4.2 0 .6-.1 1.1-.2 1.6l1.5 2.4c.2.3 0 .7-.4.7h-.9v1.1h-1.1m1.1 0v1.3c0 1-.7 1.7-1.7 1.7-.9 0-1.4.6-1.4 1.5V18',
		'M15.7 10.3a3 3 0 0 1 0 3.8',
		'M17.5 8.6a5.4 5.4 0 0 1 0 7.2'
	];
	var UNAVAILABLE = 'Recording not available';

	// The recording that plays now: {src, audio, buttons}. Only one plays.
	var current = null;
	// Each source that failed to load. Its buttons stay disabled (aria-disabled).
	var failed = {};
	// Every button for each source, so that a failure reaches all of them.
	var buttons = {};

	function icon() {
		var svg = document.createElementNS(SVG, 'svg');
		svg.setAttribute('viewBox', '0 0 20 20');
		svg.setAttribute('aria-hidden', 'true');
		svg.setAttribute('focusable', 'false');
		for (var i = 0; i < ICON.length; i++) {
			var path = document.createElementNS(SVG, 'path');
			path.setAttribute('d', ICON[i]);
			svg.appendChild(path);
		}
		return svg;
	}

	function setPressed(button, pressed) {
		button.setAttribute('aria-pressed', pressed ? 'true' : 'false');
	}

	// A failed button stays focusable: the disabled property would move
	// keyboard focus to the body and close an open word card.
	function disable(button) {
		setPressed(button, false);
		button.setAttribute('aria-disabled', 'true');
		button.title = UNAVAILABLE;
	}

	function isDisabled(button) {
		return button.getAttribute('aria-disabled') === 'true';
	}

	function stop(playing) {
		if (current === playing) current = null;
		for (var i = 0; i < playing.buttons.length; i++) setPressed(playing.buttons[i], false);
		try {
			playing.audio.pause();
		} catch (error) {
			// A media element that cannot pause has nothing to stop.
		}
	}

	function fail(src) {
		failed[src] = true;
		if (current && current.src === src) stop(current);
		var list = buttons[src] || [];
		for (var i = 0; i < list.length; i++) disable(list[i]);
	}

	function play(src, button) {
		if (current) {
			var same = current.src === src;
			stop(current);
			// A second press on a playing recording stops it.
			if (same) return;
		}
		var audio = new Audio(src);
		var playing = {src: src, audio: audio, buttons: [button]};
		current = playing;
		var others = buttons[src] || [];
		for (var i = 0; i < others.length; i++) {
			if (others[i] !== button && document.contains(others[i])) playing.buttons.push(others[i]);
		}
		for (var j = 0; j < playing.buttons.length; j++) setPressed(playing.buttons[j], true);
		audio.addEventListener('ended', function () {
			if (current === playing) stop(playing);
		});
		// Another program, such as the system media controls, can pause it.
		audio.addEventListener('pause', function () {
			if (current === playing) stop(playing);
		});
		audio.addEventListener('error', function () {
			if (current === playing) fail(src);
		});
		var started;
		try {
			started = audio.play();
		} catch (error) {
			fail(src);
			return;
		}
		if (started && typeof started.then === 'function') {
			started.then(null, function (error) {
				if (current !== playing) return;
				// A stop before the start rejects with AbortError. A browser
				// that refuses to play now leaves the recording available.
				if (error && (error.name === 'AbortError' || error.name === 'NotAllowedError')) stop(playing);
				else fail(src);
			});
		}
	}

	function makeButton(src, label, inline) {
		var button = document.createElement('button');
		button.type = 'button';
		button.className = inline ? 'cll-tool cll-tool-inline cll-listen' : 'cll-tool cll-listen';
		button.lang = 'en';
		button.setAttributeNS(XML, 'xml:lang', 'en');
		button.setAttribute('aria-label', label);
		button.title = label;
		setPressed(button, false);
		button.appendChild(icon());
		// Forget the buttons of closed word cards.
		var known = (buttons[src] || []).filter(function (other) { return document.contains(other); });
		known.push(button);
		buttons[src] = known;
		if (failed[src]) {
			disable(button);
		} else if (current && current.src === src) {
			// A card that opens again while its word plays shows the state.
			current.buttons.push(button);
			setPressed(button, true);
		}
		button.addEventListener('click', function (event) {
			// word-cards.js cancels a click that the browser moved onto the
			// button from a tap elsewhere in the card. Respect that, and any
			// other handler that canceled the click first.
			if (event.defaultPrevented || isDisabled(button)) return;
			play(src, button);
		});
		return button;
	}

	function wordButton(name, word, inline) {
		return makeButton(WORDS + encodeURIComponent(name), 'Listen to ' + word, inline);
	}

	function exampleTools(title) {
		var tools = title.querySelector(':scope > .example-tools');
		if (!tools) {
			tools = document.createElement('span');
			tools.className = 'example-tools';
			title.appendChild(tools);
		}
		return tools;
	}

	function canPlayOpus() {
		var probe = document.createElement('audio');
		return Boolean(probe.canPlayType && probe.canPlayType('audio/ogg; codecs="opus"'));
	}

	function addExampleButtons() {
		// A browser without Ogg Opus gets no example buttons, as before.
		if (!canPlayOpus()) return;
		var examples = document.querySelectorAll('div.example[data-audio]');
		for (var i = 0; i < examples.length; i++) {
			var example = examples[i];
			var title = example.querySelector(':scope > .example-title');
			var name = example.getAttribute('data-audio');
			if (!title || !/^[^/\\]+\.ogg$/.test(name || '')) continue;
			var titleMatch = /^Example\s+([0-9A-Z]+\.[0-9]+)\.(?:\s|$)/.exec((title.textContent || '').trim());
			if (!titleMatch) continue;
			var label = 'Listen to Example ' + titleMatch[1];
			exampleTools(title).appendChild(makeButton(EXAMPLES + encodeURIComponent(name), label, false));
		}
	}

	function addGlossaryButtons() {
		var markers = document.querySelectorAll('.glossterm > .guibutton');
		for (var i = 0; i < markers.length; i++) {
			var marker = markers[i];
			// A word in the cell of an interlinear example keeps the width that
			// the build measured, so it gets no button.
			if (marker.closest && marker.closest('.ix')) continue;
			var term = marker.parentNode;
			var name = marker.textContent.trim();
			marker.parentNode.removeChild(marker);
			var word = term.textContent.replace(/\s+/g, ' ').trim();
			if (!name || !word) continue;
			// Keep the button on the line of the headword.
			term.style.whiteSpace = 'nowrap';
			term.appendChild(wordButton(name + '.mp3', word, true));
		}
	}

	window.CLL_LISTEN = {
		// A button for a word card. name is the file name from the card data.
		word: function (name, word) {
			return wordButton(name, word, false);
		}
	};

	function start() {
		addExampleButtons();
		addGlossaryButtons();
	}

	if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
	else start();
})();
