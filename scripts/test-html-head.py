#!/usr/bin/env python3
"""Check the HTML head for offline reading, themes, and native math."""
from io import BytesIO
from pathlib import Path
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
XSL = '{http://www.w3.org/1999/XSL/Transform}'
XHTML = '{http://www.w3.org/1999/xhtml}'
MATHML = '{http://www.w3.org/1998/Math/MathML}'
STYLESHEET = ROOT / 'xml/docbook2html_config_xhtml.xsl'


class HtmlHeadTest(unittest.TestCase):
    def test_webfont_contains_math_table(self):
        path = ROOT / 'assets/fonts/libertinus-math/LibertinusMath-Regular.woff2'
        font = BytesIO(path.read_bytes())
        header = font.read(48)
        self.assertEqual(header[:8], b'wOF2OTTO')
        table_count = int.from_bytes(header[12:14], 'big')

        def skip_base128_length():
            for _ in range(5):
                byte = font.read(1)
                if byte and byte[0] < 128:
                    return
            self.fail('Invalid WOFF2 table length')

        # The WOFF2 table directory uses tag 31 for MATH.
        # https://www.w3.org/TR/WOFF2/#table_dir_format
        for _ in range(table_count):
            flags = font.read(1)[0]
            index = flags & 63
            tag = font.read(4) if index == 63 else None
            if index == 31 or tag == b'MATH':
                return
            skip_base128_length()
            null_transform = 3 if index in (10, 11) else 0  # glyf and loca
            if flags >> 6 != null_transform:
                skip_base128_length()
        self.fail('Libertinus Math webfont has no MATH table')

    def test_offline_script_and_native_math(self):
        root = ET.parse(STYLESHEET).getroot()
        head = root.find(f"{XSL}template[@name='user.head.content']")
        self.assertIsNotNone(head)
        scripts = head.findall(f'.//{XHTML}script')
        offline = [node for node in scripts if node.get('src') == 'assets/scripts/offline.js']
        self.assertEqual(len(offline), 1)
        self.assertEqual(offline[0].get('defer'), 'defer')
        self.assertNotIn('mathjax', ET.tostring(head, encoding='unicode').lower())

    def test_theme_assets_and_switch_skip_comparisons(self):
        with tempfile.TemporaryDirectory() as directory:
            wrapper = Path(directory) / 'theme.xsl'
            wrapper.write_text(f'''<xsl:stylesheet version="1.0"
    xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
  <xsl:include href="{STYLESHEET.as_uri()}"/>
  <xsl:param name="show.revisionflag" select="0"/>
  <xsl:param name="reading.bar" select="true()"/>
  <xsl:template match="/">
    <page>
      <xsl:call-template name="user.head.content"/>
      <xsl:call-template name="theme-switch"/>
    </page>
  </xsl:template>
</xsl:stylesheet>''')
            for revisionflag in ('0', '1'):
                result = subprocess.run(
                    ['xsltproc', '--stringparam', 'show.revisionflag', revisionflag, str(wrapper), '-'],
                    input='<book/>', text=True, capture_output=True, check=True)
                page = ET.fromstring(result.stdout)
                theme_meta = page.find(f'{XHTML}meta[@name="color-scheme"]')
                theme_script = page.find(f'{XHTML}script[@src="assets/scripts/theme.js"]')
                theme_style = page.find(f'{XHTML}link[@href="assets/css/theme.css"]')
                forced_style = page.find(f'{XHTML}link[@href="assets/css/forced-colors.css"]')
                fallback = page.find(f'{XHTML}style')
                reading_style = page.find(f'{XHTML}link[@href="assets/css/reading-bar.css"]')
                reading_print = page.find(f'{XHTML}style[@id="reading-print"]')
                switch = page.find(f'{XHTML}div[@class="theme-switch"]')
                if revisionflag == '1':
                    self.assertEqual((theme_meta, theme_script, theme_style, forced_style, fallback, switch,
                                      reading_style, reading_print), (None,) * 8)
                else:
                    self.assertEqual(theme_meta.get('content'), 'light dark')
                    self.assertIsNone(theme_script.get('defer'))
                    self.assertIsNone(theme_script.get('async'))
                    self.assertIsNone(theme_script.get('type'))
                    self.assertEqual(theme_style.get('media'), 'screen')
                    self.assertEqual(forced_style.get('media'), 'screen')
                    self.assertEqual(fallback.attrib, {})
                    self.assertEqual(fallback.text, ':root { color-scheme: light; }')
                    elements = list(page)
                    self.assertLess(elements.index(theme_meta), elements.index(fallback))
                    self.assertLess(elements.index(fallback), elements.index(theme_script))
                    self.assertLess(elements.index(fallback), elements.index(theme_style))
                    self.assertLess(elements.index(theme_style), elements.index(forced_style))
                    self.assertEqual(switch.get('hidden'), 'hidden')
                    self.assertEqual(reading_style.get('media'), 'screen')
                    self.assertEqual(reading_print.get('media'), 'print')

    def test_fraction_thickness_preserves_explicit_values(self):
        source = '<math xmlns="http://www.w3.org/1998/Math/MathML">' \
                 '<mfrac><mn>2</mn><mn>7</mn></mfrac>' \
                 '<mfrac linethickness="0"><mn>3</mn><mn>5</mn></mfrac></math>'
        with tempfile.TemporaryDirectory() as directory:
            wrapper = Path(directory) / 'wrapper.xsl'
            wrapper.write_text(f'''<xsl:stylesheet version="1.0"
    xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
  <xsl:include href="{STYLESHEET.as_uri()}"/>
  <xsl:template match="*">
    <xsl:copy><xsl:copy-of select="@*"/><xsl:apply-templates/></xsl:copy>
  </xsl:template>
</xsl:stylesheet>''')
            result = subprocess.run(['xsltproc', str(wrapper), '-'], input=source,
                                    text=True, capture_output=True, check=True)
        fractions = ET.fromstring(result.stdout).findall(f'{MATHML}mfrac')
        self.assertEqual([node.get('linethickness') for node in fractions], [None, '0'])
        self.assertEqual([''.join(node.itertext()) for node in fractions], ['27', '35'])


if __name__ == '__main__':
    unittest.main()
