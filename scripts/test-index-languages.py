#!/usr/bin/env python3
"""Check language boundaries on the labels in the generated HTML and EPUB indexes."""

import argparse
from collections import defaultdict
from importlib import import_module
from itertools import groupby
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET

sys.dont_write_bytecode = True

documents = import_module('check-mathml-output').documents
XML_LANG = '{http://www.w3.org/XML/1998/namespace}lang'
WORD = re.compile(r"[A-Za-z]+(?:['’][A-Za-z]+)*")
CONNECTIVES = frozenset('ek gek gihek gik guhek ijek ijoik jek joigik joik'.split())
CONNECTIVE_NAMES = CONNECTIVES | {stem + 's' for stem in CONNECTIVES}
TECHNICAL_TERMS = frozenset("""
    bridi brivla cmavo cmevla fu'ivla gadri gismu lerfu lujvo mekso
    rafsi selbri selma'o seltau sumtcita sumti tanru tertau veljvo
""".split())
ENGLISH_TECHNICAL_TERMS = TECHNICAL_TERMS | CONNECTIVE_NAMES
SELMAHO = re.compile(r"[A-Z][A-Zh]*")
CVC_RAFSI = re.compile(r"[bcdfgjklmnprstvxz][aeiou][bcdfgjklmnprstvxz]")
LOJBAN_SPELLING = re.compile(r"[abcdefgijklmnoprstuvxyz'’]+")
CONSONANT_ENDING = re.compile(r"(?<![\w'.])[a-z][a-z',]*[bcdfgjklmnprstvxz](?![\w'.])")
PLURAL = re.compile(r"(?:[A-Z][A-Zh]+|selma'o)s$")
# These can be Lojban in a citation and ordinary English in another label.
# Check them in phrases or named contexts, where spelling distinguishes the use.
HOMOGRAPHS = frozenset('A I SE VA a an do go i la me my no se since to'.split())
ENGLISH = frozenset('and as between by compared construct example followed for from in modal of or series tense the with'.split())
LETTER_COUNT = re.compile(r'\b(fourteen|four) "(e)"s\b')
QUOTED = re.compile(r'"([^"]+)"|“([^”]+)”')
LETTERALS = re.compile(r"(?<![\w.])[bcdfgjklmnprstvxz]y\.?(?:\s+[bcdfgjklmnprstvxz]y\.?)+(?!\w)")


def classes(node):
    return node.get('class', '').split()


def runs(node, lang, attribute, explicit_english=False, *, stop_at_reference=True):
    """Read inline text with its language, optionally omitting index references."""
    if attribute in node.attrib:
        lang = node.get(attribute)
        explicit_english = lang == 'en'
    if node.text:
        yield node.text, lang, explicit_english
    for child in node:
        if stop_at_reference and 'indexterm' in classes(child):
            break
        yield from runs(child, lang, attribute, explicit_english, stop_at_reference=stop_at_reference)
        if child.tail:
            yield child.tail, lang, explicit_english


def index_fields(node, inherited, attribute, in_index=False):
    in_index = in_index or 'index' in classes(node)
    if in_index and (node.tag.endswith('}dt') or (node.tag.endswith('}li') and 'dt' in classes(node))):
        yield node, inherited
        return
    language = node.get(attribute, inherited)
    for child in node:
        yield from index_fields(child, language, attribute, in_index)


def labels(path, attribute):
    for kind, name, data in documents(path):
        if kind != 'pages' or b'class="index"' not in data:
            continue
        for node, inherited in index_fields(ET.fromstring(data), None, attribute):
            pieces = list(runs(node, inherited, attribute))
            raw = ''.join(text for text, _, _ in pieces)
            label = raw.strip()
            start = len(raw) - len(raw.lstrip())
            end = start + len(label)
            languages = [lang for text, lang, _ in pieces for _ in text]
            explicit_english = [explicit for text, _, explicit in pieces for _ in text]
            yield name, label, languages[start:end], explicit_english[start:end]


def connective_citation(text, match, quotations):
    start, end = match.span()
    return match[0] in CONNECTIVES and (
        (start, end) in quotations
        or (start > 0 and text[start - 1] == '-' and (start - 1, end) in quotations)
    )


def body_connective_categories(node, lang, attribute):
    pieces = list(runs(node, lang, attribute, stop_at_reference=False))
    text = ''.join(value for value, _, _ in pieces)
    quoted = {m.span(m.lastindex) for m in QUOTED.finditer(text)}
    languages = [language for value, language, _ in pieces for _ in value]
    for match in WORD.finditer(text):
        if match[0].lower() not in CONNECTIVE_NAMES:
            continue
        start, end = match.span()
        if 'jbo' in languages[start:end] and not connective_citation(text, match, quoted):
            yield ' '.join(text[max(0, start - 30):end + 30].split()), match[0]


def technical_term(word):
    return (word.lower() in ENGLISH_TECHNICAL_TERMS
            or SELMAHO.fullmatch(word) is not None)


def distinctive_spelling(word):
    # Consonant-final rafsi and names can be English homographs such as "mat" and "Mark".
    return (len(word) >= 3 and word not in HOMOGRAPHS and word not in ENGLISH
            and not technical_term(word) and word[-1] in 'aeiouy')


def vocabulary(path, attribute):
    """Learn distinctive spellings and complete inline citations from the body."""
    words = set()
    phrases = defaultdict(set)
    categories = set()

    def read(node, inherited, page):
        name = node.tag.rsplit('}', 1)[-1]
        if name in {'head', 'nav', 'script', 'style'} or 'index' in classes(node):
            return
        lang = node.get(attribute, inherited)
        if name in {'p', 'h1', 'h2', 'h3', 'h4', 'td'}:
            # Table cells that contain blocks are checked at the block's scope.
            if name != 'td' or not any(child.tag.endswith('}p') for child in node):
                categories.update((page, excerpt, word) for excerpt, word in
                                  body_connective_categories(node, lang, attribute))
        if lang == 'jbo':
            if node.text:
                words.update(WORD.findall(node.text))
            if name in {'span', 'em', 'a'} and node.get(attribute) == 'jbo' and all(
                    descendant.get(attribute, 'jbo') == 'jbo' for descendant in node.iter()):
                tokens = tuple(''.join(node.itertext()).split())
                if (len(tokens) > 1 and all(LOJBAN_SPELLING.fullmatch(token) for token in tokens)
                        and any(technical_term(token) for token in tokens)
                        and any(distinctive_spelling(token) for token in tokens)):
                    phrases[tokens[0]].add(tokens)
        for child in node:
            read(child, lang, page)
            if lang == 'jbo' and child.tail:
                words.update(WORD.findall(child.tail))

    for kind, page, data in documents(path):
        if kind == 'pages':
            read(ET.fromstring(data), None, page)
    words = {word for word in words if distinctive_spelling(word) and LOJBAN_SPELLING.fullmatch(word)}
    return words, phrases, categories


def language_signature(label, languages, start, end, *, keep_spaces=False):
    characters = ((char, lang) for char, lang in zip(label[start:end], languages[start:end])
                  if keep_spaces or not char.isspace())
    return tuple((lang, re.sub(r'\s+', ' ', ''.join(char for char, _ in group)))
                 for lang, group in groupby(characters, lambda pair: pair[1]))


def explicit_citations(label, languages, explicit_english, location, seen, violations):
    quoted = defaultdict(set)
    headword = label.removesuffix(':').rstrip()
    spans = [(0, len(headword))]
    spans.extend(match.span(match.lastindex) for match in QUOTED.finditer(label))
    for index, (start, end) in enumerate(spans):
        citation = ' '.join(label[start:end].split())
        # Normalize whitespace for the key, but keep its language in the reading.
        signature = language_signature(label, languages, start, end, keep_spaces=True)
        if index:
            quoted[citation].add(signature)
        # Explicit English marks a distinct sense of a homograph.
        if not all(explicit_english[start:end]) and (index or not technical_term(citation)):
            # An unquoted technical term may be an English category or a lexical headword.
            seen[citation][signature].add(location)
        if {languages[i] for i in range(start, end) if not label[i].isspace()} == {'jbo'}:
            if any(lang != 'jbo' for lang, _ in signature):
                violations['non-Lojban space inside citation'].add((*location, citation))
    for citation, readings in quoted.items():
        if len(readings) > 1:
            violations['inconsistent quotation within label'].add((*location, citation))


def check(path, attribute):
    entries = [(name, label, languages, explicit, list(WORD.finditer(label)))
               for name, label, languages, explicit in labels(path, attribute)]
    assert entries, f'{path}: generated index labels are missing'
    body_vocabulary, body_phrases, body_categories = vocabulary(path, attribute)
    single = set()
    phrases = defaultdict(set)
    for _, label, languages, _, words in entries:
        for tagged, group in groupby(words, lambda word: set(languages[word.start():word.end()]) == {'jbo'}):
            if not tagged:
                continue
            matches = list(group)
            for i, word in enumerate(matches):
                spelling = word[0]
                if distinctive_spelling(spelling) and not PLURAL.fullmatch(spelling):
                    single.add(spelling)
                for j in range(i + 1, len(matches)):
                    previous, following = matches[j - 1:j+1]
                    if not label[previous.end():following.start()].isspace() or following[0] in ENGLISH:
                        break
                    phrase = tuple(m[0] for m in matches[i:j+1])
                    if spelling not in ENGLISH and not all(map(technical_term, phrase)):
                        phrases[spelling].add(phrase)

    seen = defaultdict(lambda: defaultdict(set))
    citations = defaultdict(lambda: defaultdict(set))
    violations = defaultdict(set)
    if body_categories:
        violations['English connective name in the body'].update(body_categories)
    for name, label, languages, explicit, words in entries:
        location = (name, label)
        quoted = [m.span(m.lastindex) for m in QUOTED.finditer(label)]
        headword = label.rstrip(': ')
        explicit_citations(label, languages, explicit, location, citations, violations)
        letterals = [m.span() for m in LETTERALS.finditer(label)
                     if set(languages[m.start():m.end()]) == {'jbo'}]
        for match in CONSONANT_ENDING.finditer(label):
            start, end = match.span()
            cited_rafsi = (CVC_RAFSI.fullmatch(match[0])
                           and ((start, end) in quoted or headword == match[0]
                                or re.search(r"\brafsi\s+$", label[:start])))
            if (set(languages[start:end]) == {'jbo'} and not cited_rafsi
                    and not technical_term(match[0])):
                violations['undotted consonant ending'].add((*location, match[0]))
        spellings = [m[0] for m in words]
        for i, match in enumerate(words):
            token = match[0]
            start, end = match.span()
            tagged = set(languages[start:end])
            stem = token[:-1]
            if token.lower() in CONNECTIVE_NAMES:
                citation = headword == '-' + token or connective_citation(label, match, quoted)
                if citation and tagged != {'jbo'} and not all(explicit[start:end]):
                    violations['untagged connective citation'].add((*location, token))
                elif 'jbo' in tagged and not citation:
                    violations['English connective name'].add((*location, token))
            letteral = token == 'by' and (label[end:end + 1] == '.' or
                                         any(left <= start < right for left, right in letterals))
            if token in ENGLISH and 'jbo' in tagged and not letteral:
                violations['English word'].add((*location, token))
            if PLURAL.fullmatch(token):
                if languages[end - 1] == 'jbo':
                    violations['English plural ending'].add((*location, token))
                if stem in single:
                    if set(languages[start:end - 1]) != {'jbo'}:
                        violations['missing Lojban stem'].add((*location, token))
            if token in body_vocabulary and tagged & {'en', None} and not all(explicit[start:end]):
                violations['Lojban spelling from the body'].add((*location, token))
            if token in single:
                seen[token][language_signature(label, languages, start, end)].add(location)
            if label[end:].startswith('-series'):
                series_end = end + len('-series')
                seen[label[start:series_end]][language_signature(label, languages, start, series_end)].add(location)
                if tagged != {'jbo'}:
                    violations['missing series stem'].add((*location, label[start:series_end]))
            for phrase in phrases[token] | body_phrases[token]:
                j = i + len(phrase)
                if tuple(spellings[i:j]) == phrase and all(
                        label[a.end():b.start()].isspace() for a, b in zip(words[i:j], words[i + 1:j])):
                    finish = words[j - 1].end()
                    citation = ' '.join(phrase)
                    if phrase in phrases[token]:
                        seen[citation][language_signature(label, languages, start, finish)].add(location)
                    if phrase in body_phrases[token] and (
                            (start, finish) in quoted or label[start:finish] == headword
                            or any(lang == 'jbo' for lang in languages[start:finish])):
                        if any(lang in {'en', None} and not marked
                               for lang, marked in zip(languages[start:finish], explicit[start:finish])):
                            violations['incomplete citation from the body'].add((*location, citation))
        for m in LETTER_COUNT.finditer(label):
            expected = 'en' if m[1] == 'fourteen' else 'jbo'
            if languages[m.start(2)] != expected:
                violations['letter count'].add((*location, m[0]))

    conflicts = {citation: readings for citation, readings in seen.items() if len(readings) > 1}
    conflicts.update({citation: readings for citation, readings in citations.items()
                      if len(readings) > 1 and any(lang == 'jbo' for reading in readings for lang, _ in reading)})
    print(f'{path} ({attribute}): {len(entries)} labels, {len(conflicts)} inconsistent citations, '
          f'{sum(map(len, violations.values()))} boundary violations')
    for citation, readings in sorted(conflicts.items()):
        print(f'  {citation!r}')
        for signature, examples in sorted(readings.items(), key=lambda pair: repr(pair[0])):
            count = len(examples)
            name, label = min(examples)
            print(f'    {signature}: {count} labels, e.g. {name}: {label}')
    for reason, examples in sorted(violations.items()):
        print(f'  {reason}: {len(examples)}')
        for name, label, token in sorted(examples):
            print(f'    {name}: {label} [{token}]')
    return not conflicts and not violations


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, nargs='+')
    args = parser.parse_args()
    results = [check(output, attribute) for output in args.output for attribute in ('lang', XML_LANG)]
    raise SystemExit(not all(results))
