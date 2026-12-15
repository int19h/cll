function encodeValsiForWeb(v) {
	return encodeURIComponent(v).replace(/'/g, 'h')
}

const AUDIO_LOAD_TIMEOUT_MS = 10000;

async function processNode(urli, Node, text, func) {
	return new Promise(resolve => {
		const controller = new AbortController();
		let sance;
		let settled = false;
		const timer = setTimeout(finish, AUDIO_LOAD_TIMEOUT_MS);

		function finish() {
			if (settled) return;
			settled = true;
			clearTimeout(timer);
			controller.abort();
			if (sance) {
				sance.removeEventListener('canplaythrough', ready);
				sance.removeEventListener('error', finish);
				sance.removeEventListener('abort', finish);
			}
			resolve();
		}

		function ready() {
			if (settled) return;
			try {
				func(Node, sance, text);
			} finally {
				finish();
			}
		}

		fetch(urli, { method: 'HEAD', signal: controller.signal }).then(res => {
			if (settled) return;
			if (res.status !== 200) {
				finish();
				return;
			}
			sance = new Audio();
			sance.id = 'sance_' + encodeValsiForWeb(text);
			sance.addEventListener('canplaythrough', ready);
			sance.addEventListener('error', finish);
			sance.addEventListener('abort', finish);
			sance.src = urli;
		}).catch(finish);
	});
}

function appendAudioControl(parent, sance, className) {
	const button = document.createElement('button');
	button.type = 'button';
	button.className = className;
	button.textContent = '▶';
	button.addEventListener('click', () => sance.play());
	parent.appendChild(sance);
	parent.appendChild(button);
}

function pronunciationGroup(Node) {
	const word = Node.closest('a.glossterm') || Node;
	const group = document.createElement('span');
	word.replaceWith(group);
	group.appendChild(word);
	return group;
}

function funcContentGloss(group, sance) {
	group.style.whiteSpace = 'nowrap';
	appendAudioControl(group, sance, 'tutci');
}

function funcExample(Node, sance, text) {
	appendAudioControl(Node, sance, 'tutci tutci-mupli');
	return Node;
}

document.addEventListener("DOMContentLoaded", async function () {
	const loads = [];
	// A word in the cell of an interlinear example keeps the width that the
	// build measured, so it gets no button.
	var words = document.querySelectorAll("em.glossterm");
	words = Array.from(words).filter(word => !word.closest('.ix'))
	for (var i = 0; i < words.length; i++) {
		var Node = words[i]
		var text = Node.innerText;
		// Group the word before loading audio so a late response never
		// detaches a link the reader may already have focused.
		const group = pronunciationGroup(Node);
		loads.push(processNode(document.location.href.replace(/\/[^\/]+$/, '/') + "assets/media/vreji/" + encodeValsiForWeb(text) + ".mp3", group, text, funcContentGloss));
	}

	var examples = Array.from(document.querySelectorAll(".example > .example-title"));
	for (var i = 0; i < examples.length; i++) {
		var Node = examples[i]
		var text = Node.innerText.trim().replace(/ *Example (.*?)\. *$/, '$1');
		loads.push(processNode(document.location.href.replace(/\/[^\/]+$/, '/') + "assets/media/examples/" + text + ".ogg", Node, text, funcExample));
	}

	var terms = Array.from(document.querySelectorAll(".guibutton")).filter(marker => !marker.closest('.ix'));
	for (const marker of terms) {
		const slug = encodeValsiForWeb(marker.innerText);
		const button = document.createElement('button');
		button.type = 'button';
		button.className = 'tutci';
		button.textContent = '▶';
		const xml = 'http://www.w3.org/XML/1998/namespace';
		if (marker.hasAttribute('lang')) button.lang = marker.lang;
		const xmlLanguage = marker.getAttribute('xml:lang');
		if (xmlLanguage !== null) button.setAttributeNS(xml, 'xml:lang', xmlLanguage);
		button.addEventListener('click', () => new Audio('./assets/media/vreji/' + slug + '.mp3').play());
		marker.parentNode.style.whiteSpace = 'nowrap';
		marker.parentNode.append(button);
		marker.remove();
	}
	await Promise.all(loads);
});
