#!/usr/bin/env python3
"""Comparison pages carry the book's rules for wide content (issue #486)."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('docbook-diff.py')
spec = importlib.util.spec_from_file_location('docbook_diff', SCRIPT)
dd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dd)

HEAD = ('<?xml version="1.0" encoding="UTF-8"?>\n'
        '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
        '<meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />'
        '<title>Book</title>'
        '<link rel="stylesheet" type="text/css" href="final.css" /></head><body>')
TAIL = '</body></html>\n'
LIST = ('<table class="simplelist" border="0" summary="Simple list"><tr>'
        '<td>one</td><td>two</td></tr></table>')
BOX = '<div class="simplelist-scroll">%s</div>' % LIST
# The containers whose content keeps the release's own rules: they scroll
# already, or their column widths depend on unbroken words. Written out
# here so that a change to docbook-diff.py's list fails this test.
PROTECTED = ('table, div.example, div.informaltable, div.table, .simplelist-scroll, '
             '.literallayout > p, pre, .word-card')


def page(body):
    return HEAD + body + TAIL


def body_of(html):
    return html.split('<body>', 1)[1].rsplit('</body>', 1)[0]


class ContainWideContentTests(unittest.TestCase):
    def test_standalone_simplelists_get_a_scroll_box(self):
        body = ('<div class="section"><p>Lead-in:</p>%s<p>Between.</p>'
                '<div class="added">%s</div></div>' % (LIST, LIST))
        self.assertEqual(
            body_of(dd.contain_wide_content(page(body))),
            '<div class="section"><p>Lead-in:</p>%s<p>Between.</p>'
            '<div class="added">%s</div></div>' % (BOX, BOX))

    def test_simplelists_inside_a_box_are_unchanged(self):
        for body in (
                '<div class="example"><div class="example-contents">%s</div></div>' % LIST,
                '<div class="informaltable"><table><tr><td>%s</td></tr></table></div>' % LIST,
                '<div class="table"><div class="table-contents"><table><tr><td>%s</td>'
                '</tr></table></div></div>' % LIST,
                BOX,
                '<div class="deleted">%s</div>' % BOX):
            with self.subTest(body=body):
                self.assertEqual(body_of(dd.contain_wide_content(page(body))), body)

    def test_only_the_outer_list_of_nested_lists_gets_a_box(self):
        nested = '<table class="simplelist"><tr><td>%s</td></tr></table>' % LIST
        self.assertEqual(body_of(dd.contain_wide_content(page(nested))),
                         '<div class="simplelist-scroll">%s</div>' % nested)

    def test_box_ends_close_the_right_element(self):
        # Empty and self-closed divs inside or around a list do not shift
        # the end of the box.
        body = ('<div class="section"><div/><a id="x"/>%s<div class="example"></div>'
                '<p>After<br/>text.</p></div>' % LIST)
        self.assertEqual(
            body_of(dd.contain_wide_content(page(body))),
            '<div class="section"><div/><a id="x"/>%s<div class="example"></div>'
            '<p>After<br/>text.</p></div>' % BOX)

    def test_style_follows_the_release_stylesheet(self):
        html = dd.contain_wide_content(page('<p>Text.</p>'))
        self.assertEqual(html.count('<style id="diff-layout-style">'), 1)
        self.assertLess(html.index('href="final.css"'), html.index('id="diff-layout-style"'))
        self.assertLess(html.index('id="diff-layout-style"'), html.index('</head>'))

    def test_style_rules(self):
        css = dd.LAYOUT_STYLE
        screen = css.split('@media screen {', 1)[1].split('@media print', 1)[0]
        for selector in ('.simplelist-scroll', '.literallayout > p', 'pre'):
            self.assertIn(selector, screen.split('{', 1)[0])
        self.assertIn('overflow-x: auto;', screen)
        boxes = PROTECTED
        self.assertIn('.foreignphrase:not(:is(%s) *) {\n    white-space: inherit;' % boxes, screen)
        self.assertIn('span:is(.added, .deleted):not(:is(%s) *) {\n    overflow-wrap: anywhere;'
                      % boxes, screen)
        self.assertIn('.simplelist-scroll { display: contents; }', css.split('@media print', 1)[1])
        self.assertNotIn('<', css[len('<style id="diff-layout-style">'):-len('</style>')])


class FinishTests(unittest.TestCase):
    def test_both_pages_get_the_boxes_and_markers_stay_outside(self):
        body = ('<div class="book"><div class="section"><p>Lead-in:</p>'
                '<div class="added">%s</div>%s</div></div>' % (LIST, LIST))
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / 'index.html').write_text(page(body), encoding='utf-8')
            subprocess.run([sys.executable, str(SCRIPT), 'finish', str(root / 'index.html'),
                            str(root / 'out'), '--old-label', 'Old', '--new-label', 'New'],
                           check=True, capture_output=True, text=True)
            plain = (root / 'out' / 'difference.html').read_text(encoding='utf-8')
            prefixed = (root / 'out' / 'difference_prefixed.html').read_text(encoding='utf-8')
        for html in (plain, prefixed):
            self.assertEqual(html.count(BOX), 2)
            self.assertEqual(html.count('<div class="simplelist-scroll">'), 2)
            self.assertEqual(html.count('<style id="diff-layout-style">'), 1)
        self.assertIn('<div class="added"><div class="simplelist-scroll">' + LIST, plain)
        self.assertIn('<div class="added"><span class="diffmark">[+]</span>'
                      '<div class="simplelist-scroll">' + LIST, prefixed)


if __name__ == '__main__':
    unittest.main()
