#!/usr/bin/env python3
"""Test that the pop-up parity check preserves word boundaries."""
from pathlib import Path
import runpy
import unittest
import xml.etree.ElementTree as ET

paragraphs = runpy.run_path(Path(__file__).with_name('check-glossary-popups.py'))['paragraphs']


class ParagraphText(unittest.TestCase):
    def test_prose(self):
        normal = ET.fromstring('<div><p> a \t word <em>from</em> origin. </p></div>')
        joined = ET.fromstring('<div><p>a word <em>from</em>origin.</p></div>')
        self.assertEqual(paragraphs(normal), ['a word from origin.'])
        self.assertNotEqual(paragraphs(normal), paragraphs(joined))

    def test_math_indentation(self):
        formula = '<math xmlns="http://www.w3.org/1998/Math/MathML"><msub>\n <mi>x</mi> <mn>1</mn></msub></math>'
        tight = formula.replace('>\n <', '><').replace('> <', '><')
        markup = '<div><p>From {} origin.</p></div>'
        text = lambda math: paragraphs(ET.fromstring(markup.format(math)))
        self.assertEqual(text(formula), ['From x1 origin.'])
        self.assertEqual(text(formula), text(tight))


if __name__ == '__main__':
    unittest.main()
