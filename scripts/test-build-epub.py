#!/usr/bin/env python3
"""Exercise the real ePub packager with a small book and print-only assets."""
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile

from safe_rmtree import safe_rmtree

SOURCE = Path(__file__).resolve().parent.parent


class CoverRendering(unittest.TestCase):
    def cover_svg(self, english):
        key = 'ZBALERMORNA_TITLE='
        title = next(line.removeprefix(key).strip('"') for line in
                     (SOURCE / '.env').read_text().splitlines() if line.startswith(key))
        env = {**os.environ, 'TITLE': english, 'ZBALERMORNA_TITLE': title,
               'AUTHOR': 'John Woldemar Cowan', 'REVISER': 'the Lojban community',
               'FONTCONFIG_FILE': str(SOURCE / 'epub/cover-fonts.conf')}
        svg = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'cover'], env=env)
        return svg, env

    def cover_png(self, svg, env):
        from PIL import Image

        png = subprocess.check_output(
            ['rsvg-convert', '--width', '1920', '--height', '3000'], input=svg, env=env)
        return Image.open(BytesIO(png)).convert('RGB')

    def ink_bounds(self, image):
        from PIL import Image, ImageChops

        background = Image.new('RGB', image.size, image.getpixel((0, 0)))
        return ImageChops.difference(image, background)

    def gaps(self, image):
        bounds = self.ink_bounds(image)
        rows = [y for y in range(image.height) if bounds.crop((0, y, image.width, y+1)).getbbox()]
        inside = sorted((b-a-1 for a, b in zip(rows, rows[1:]) if b > a+1), reverse=True)
        return [rows[0], *inside[:3], image.height - 1 - rows[-1]]

    def test_cover_spaces_its_four_ink_blocks_evenly(self):
        for english in ('The Contemporary Lojban Language',
                        'The Contemporary Lojban Language in the Modern World'):
            with self.subTest(english=english):
                svg, env = self.cover_svg(english)
                gaps = self.gaps(self.cover_png(svg, env))
                self.assertEqual(len(gaps), 5)
                self.assertGreater(min(gaps), 180, gaps)
                self.assertLessEqual(max(gaps)-min(gaps), 3, gaps)

    def test_cover_renders_dedicated_au_pixels(self):
        from PIL import ImageChops

        # Compare the actual title with an explicit reference for its last word.
        svg, env = self.cover_svg('The Contemporary Lojban Language')
        actual = self.cover_png(svg, env)
        tree = ET.fromstring(svg)
        title, = tree.findall('.//{*}text[@font-family="Vrude"]')
        prefix, space, _ = title.text.rpartition(' ')
        title.text = prefix + space + '\uED96\uED90\uEDA3\uED90\uEDA9'
        reference = self.cover_png(ET.tostring(tree), env)
        self.assertIsNotNone(self.ink_bounds(reference.crop((0, 0, 1920, 510))).getbbox())
        self.assertIsNone(ImageChops.difference(actual, reference).getbbox())


class FontToolInstaller(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='cll-epub-installer-')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.destination = self.root / 'build/epub-font-tools'
        self.env = {name: value for name, value in os.environ.items() if not name.startswith('PIP_')}

    def install(self, destination=None, **settings):
        return subprocess.run(
            ['bash', SOURCE / 'scripts/install-epub-font-tools.sh', destination or self.destination],
            env={**self.env, **settings}, text=True, capture_output=True,
        )

    def check_tools(self):
        return subprocess.run(
            [self.destination / 'bin/python', '-E', '-s', SOURCE / 'scripts/epub_fonts.py',
             '--check-tools'],
            text=True, capture_output=True,
        )

    def install_successfully(self):
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.check_tools().returncode, 0)

    def test_ignores_pip_target_settings(self):
        for setting in ('PIP_CONFIG_FILE', 'PIP_TARGET'):
            with self.subTest(setting=setting):
                target = self.root / f'{setting}-outside'
                config = self.root / 'pip.conf'
                config.write_text(f'[install]\ntarget = {target}\n')
                value = config if setting == 'PIP_CONFIG_FILE' else target
                actual_build = self.root / f'{setting}-build'
                actual_build.mkdir()
                build = self.root / setting
                build.symlink_to(actual_build, target_is_directory=True)
                result = self.install(build / 'epub-font-tools', **{setting: str(value)})
                self.assertFalse(target.exists(), f'pip wrote outside the build folder: {target}')
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertTrue((actual_build / 'epub-font-tools/.installed').is_file())

    def test_rejects_symlinked_tools_folder(self):
        outside = self.root / 'outside'
        outside.mkdir()
        self.destination.parent.mkdir()
        self.destination.symlink_to(outside, target_is_directory=True)

        result = self.install()
        self.assertEqual(list(outside.iterdir()), [], 'installer wrote through the tools symlink')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('EPUB font tools must stay in', result.stderr)

    def test_rejects_external_fallback_with_stale_metadata(self):
        self.install_successfully()
        site_packages = Path(subprocess.check_output(
            [self.destination / 'bin/python', '-c', 'import sysconfig; print(sysconfig.get_path("purelib"))'],
            text=True,
        ).strip())
        fallback = self.root / 'fallback'
        fallback.mkdir()
        (site_packages / 'fontTools').rename(fallback / 'fontTools')
        # Make the fallback reproducible on hosts without a distro FontTools.
        (site_packages / 'external-fonttools.pth').write_text(f'{fallback}\n')
        self.assertTrue(list(site_packages.glob('fonttools-*.dist-info')))

        result = self.check_tools()
        self.assertNotEqual(result.returncode, 0, 'accepted an external fontTools import')
        self.assertIn('fontTools loads outside', result.stderr)
        self.install_successfully()
        self.assertTrue((site_packages / 'fontTools/__init__.py').is_file())
        self.assertFalse((site_packages / 'external-fonttools.pth').exists())

    def test_repairs_missing_base_reader(self):
        self.install_successfully()
        reader = Path(subprocess.check_output(
            [self.destination / 'bin/python', '-c',
             'from fontTools.ttLib.tables import B_A_S_E_; print(B_A_S_E_.__file__)'],
            text=True,
        ).strip())
        reader.unlink()

        result = self.check_tools()
        self.assertNotEqual(result.returncode, 0, 'accepted a missing BASE table reader')
        self.assertIn('cannot load the BASE table', result.stderr)
        self.install_successfully()
        self.assertTrue(reader.is_file())

    def test_repairs_dead_interpreter_link(self):
        self.install_successfully()
        entry = self.destination / 'bin/python'
        while entry.is_symlink() and entry.readlink().parent == Path('.'):
            entry = entry.parent / entry.readlink()
        entry.unlink()
        entry.symlink_to(self.root / 'missing-python')
        self.assertFalse((self.destination / 'bin/python').exists())

        self.install_successfully()


class FontSubsets(unittest.TestCase):
    def test_empty_interpreter_reports_pins_before_importing(self):
        with tempfile.TemporaryDirectory(prefix='cll-epub-empty-') as directory:
            subprocess.run([sys.executable, '-m', 'venv', '--without-pip', directory], check=True)
            result = subprocess.run(
                [Path(directory) / 'bin/python', '-E', '-s', SOURCE / 'scripts/epub_fonts.py',
                 directory, SOURCE],
                text=True, capture_output=True,
            )
            self.assertEqual(result.returncode, 1, result.stderr)
            for line in (SOURCE / 'scripts/epub-font-requirements.txt').read_text().splitlines():
                name, pinned = line.split()[0].split('==')
                self.assertIn(f'{name} {pinned} is required (found missing)', result.stderr)
            self.assertIn('scripts/install-epub-font-tools.sh build/epub-font-tools', result.stderr)
            self.assertNotIn('Traceback', result.stderr)

    def test_generated_text_layout_and_subset_hashes(self):
        from fontTools.ttLib import TTFont
        from epub_fonts import CJK_FONTS, process as process_fonts

        with tempfile.TemporaryDirectory(prefix='cll-epub-fonts-') as directory:
            package = Path(directory)
            for path in CJK_FONTS.values():
                output = package / path
                output.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(SOURCE / path, output)
            (package / 'final.css').write_text(r"""
@font-face { font-family: ko; src: url(assets/fonts/noto-cjk-korean-serif.otf); }
@font-face { font-family: zh; src: url("assets/fonts/noto-cjk-simplified-chinese-serif.otf"); }
@media screen { p[lang="zh"]::before { content: "\300C" attr(data-label); } }
""", encoding='utf-8')
            (package / 'index.xhtml').write_text(r"""
<html xmlns="http://www.w3.org/1999/xhtml">
<head><style>p[lang="zh"] { quotes: "\300D" "\300E"; }
p[lang="zh"]::after { content: var(--marker, "\300F") leader("\3010"); }
</style></head>
<body><p lang="zh" data-label="&#x3011;" style="--marker: '\3014'">礼&#xFE00;</p>
<p lang="ko">자모</p></body></html>
""", encoding='utf-8')

            process_fonts(package, SOURCE)
            expected_hashes = {
                'ko': '47042ce03c546d572246677b5d46b16355b94b3cae58affa38ca29d3194b41e4',
                'zh': '14ff1fa96b16e0c6945308b2601b231a7f5616df7e95da799b956456009209a1',
            }
            digests = {language: sha256((package / path).read_bytes()).hexdigest()
                       for language, path in CJK_FONTS.items()}
            chinese = package / CJK_FONTS['zh']
            pristine = chinese.read_bytes()
            with TTFont(chinese) as font:
                for point in (0x300C, 0x300D, 0x300E, 0x300F, 0x3010, 0x3011, 0x3014):
                    self.assertIn(point, font.getBestCmap(), f'CSS-only U+{point:04X}')
                uvs, = [table for table in font['cmap'].tables if table.format == 14]
                self.assertIn((0x793C, 'cid59789'), uvs.uvsDict[0xFE00])

            # Each edit leaves the other checks able to pass.
            for tag in ('BASE', 'GSUB', 'cmap', 'coordinate', 'variation'):
                with self.subTest(tag=tag), TTFont(BytesIO(pristine)) as font:
                    if tag == 'coordinate':
                        base = font['BASE'].table.HorizAxis.BaseScriptList.BaseScriptRecord[0]
                        base.BaseScript.BaseValues.BaseCoord[2].Coordinate += 1
                        message = 'changed baseline coordinates'
                    elif tag == 'variation':
                        font['cmap'].tables = [t for t in font['cmap'].tables if t.format != 14]
                        message = 'changed Unicode variation mappings'
                    elif tag == 'cmap':
                        for table in font['cmap'].tables:
                            if table.isUnicode():
                                table.cmap.pop(0x300C, None)
                        message = r'missing glyphs for U\+300C'
                    else:
                        del font[tag]
                        message = f'missing layout tables: {tag}'
                    font.save(chinese)
                    with self.assertRaisesRegex(ValueError, message):
                        process_fonts(package, SOURCE, check=True)
            self.assertEqual(digests, expected_hashes)


class EpubAssets(unittest.TestCase):
    def check_stylesheets(self, archive):
        from epub_css import check_css

        for name in archive.namelist():
            with self.subTest(member=name):
                if name.endswith('.css'):
                    check_css(archive.read(name).decode(), name)
                elif name.endswith(('.html', '.xhtml', '.svg')):
                    document = ET.fromstring(archive.read(name))
                    for style in document.iterfind('.//{*}style'):
                        check_css(style.text or '', f'{name}: <style>')
                    for node in document.iter():
                        if 'style' in node.attrib:
                            check_css(node.get('style'), f'{name}: style attribute', inline=True)

    def test_css_guard_rejects_comments_and_unknown_attribute_selectors(self):
        from epub_css import check_css

        for css in ('/* stylesheet */ p {}', '@media print { p { /* declaration */ color: black } }'):
            with self.subTest(css=css), self.assertRaisesRegex(ValueError, 'CSS comment'):
                check_css(css, 'fixture')
        for css in (
            'p[lang="zh"] { font-family: noto }',
            '.epub-word-note-notes a[lang="jbo"] { font-style: italic }',
            '@media screen { p:is([hidden], .private) { color: red } }',
            ':root[data-readiumcss="yes"] [unreviewed] { color: red }',
            '@supports selector(p[data-extra]) { p { color: red } }',
        ):
            with self.subTest(css=css), self.assertRaisesRegex(ValueError, 'unsupported attribute selector'):
                check_css(css, 'fixture')
        check_css('p { grid-template-columns: [first] 1fr; content: "[lang=zh] /*literal*/"; }', 'fixture')

    def test_comments_inside_chinese_font_selectors(self):
        from epub_css import edit_css

        selectors = ['p[lang="zh"]', 'em[lang="zh"]', 'span[lang="zh"]']
        declaration = ' { font-family: "noto-cjk-simplified-chinese-serif"; } '
        expected = 'p.lang-zh, em.lang-zh, span.lang-zh' + declaration
        for index, selector in enumerate(selectors):
            with self.subTest(selector=selector):
                stylesheet = selectors.copy()
                stylesheet[index] = selector.replace('lang=', 'lang/**/=')
                self.assertEqual(edit_css(', '.join(stylesheet) + declaration, chinese_font=True),
                                 expected)

    def check_cover(self, archive):
        package = ET.fromstring(archive.read('content.opf'))
        cover_items = [item for item in package.findall('{*}manifest/{*}item')
                       if 'cover-image' in item.get('properties', '').split()]
        self.assertEqual(len(cover_items), 1)
        cover = cover_items[0]
        legacy = package.find('{*}metadata/{*}meta[@name="cover"]')
        self.assertEqual(legacy.get('content'), cover.get('id'))
        self.assertEqual(cover.get('media-type'), 'image/png')
        path = 'assets/media/cover.png'
        self.assertEqual(cover.get('href'), path)
        image = ET.fromstring(archive.read('cover.html')).find('.//{*}img')
        self.assertEqual(image.get('src'), path)
        self.assertNotIn('epub-ink-diagram', image.get('class', '').split())
        data = archive.read(path)
        self.assertEqual(data[:8], b'\x89PNG\r\n\x1a\n')
        self.assertEqual(data[12:16], b'IHDR')
        self.assertEqual(struct.unpack('>II', data[16:24]), (1920, 3000))
        self.assertNotIn('assets/media/cover.svg', archive.namelist())
        self.assertFalse(any(name.startswith('assets/fonts/vrude/') for name in archive.namelist()))
        identifier = package.find(f'{{*}}metadata/{{*}}identifier[@id="{package.get("unique-identifier")}"]')
        self.assertEqual(identifier.text, 'urn:uuid:b3a48812-3799-4068-aa0c-794b61a9f218')

    def test_reader_assets_survive_and_renderer_sources_do_not(self):
        from fontTools.ttLib import TTFont
        from epub_css import edit_css
        from epub_fonts import CJK_FONTS, CRISA, process as process_fonts

        with tempfile.TemporaryDirectory(prefix='cll-epub-') as temporary:
            root = Path(temporary)
            for relative in (
                '.env', 'scripts/build_epub.sh', 'scripts/safe-rm-tree.sh',
                'scripts/epub_branding.rb',
                'scripts/epub_pages.rb', 'scripts/epub_word_cards.rb', 'scripts/epub_diagrams.rb',
                'scripts/util.rb', 'scripts/epub_css.py', 'scripts/epub_fonts.py',
                'scripts/epub-font-requirements.txt',
                'scripts/install-epub-font-tools.sh',
                'epub/mimetype', 'epub/META-INF/container.xml',
                'epub/content.opf.s1', 'epub/content.opf.s2',
                'epub/content.opf.s3', 'epub/cover.html', 'epub/word-notes.css',
                'epub/cover-fonts.conf', 'epub/diagrams.css', 'epub/reading-colors.css',
                'epub/typography.css',
            ):
                target = root / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(SOURCE / relative, target)
            typography = root / 'epub/typography.css'
            typography_input = b'/* typography fixture comment */\n' + typography.read_bytes()
            typography.write_bytes(typography_input)
            build = root / 'build'
            xhtml = build / 'epub-xhtml'
            shutil.copytree(SOURCE / 'assets', xhtml / 'assets')
            shutil.copytree(SOURCE / 'assets/fonts', root / 'assets/fonts')
            bundled_fonts = root / 'assets/fonts/linux-libertine'
            cover_font = root / 'assets/fonts/vrude/vrude-regular.otf'
            # Use the same producer exclusions as scripts/Makefile's ePub target.
            for excluded in ('css', 'scripts', 'media/examples', 'media/vreji'):
                safe_rmtree(xhtml / 'assets' / excluded, root)
            shared_css = b''.join((SOURCE / 'assets/css' / name).read_bytes() for name in (
                'master.css', 'reading.css', 'print-epub-math-font.css',
            ))
            (xhtml / 'final.css').write_bytes(shared_css)
            extra_css = ('/* extra stylesheet */\n'
                         '.fixture/**/.extra { content: "/*string*/"; '
                         'background-image: url(resource/*url*/.png); --swatch: red/**/blue; }\n')
            (xhtml / 'extra.css').write_text(extra_css)
            extra_types = {
                'sample.gif': 'image/gif',
                'sample.jpg': 'image/jpeg', 'sample.jpeg': 'image/jpeg',
                'sample.webp': 'image/webp', 'sample.js': 'text/javascript',
                'sample.avif': 'image/avif', 'sample.jxl': 'image/jxl',
                'sample.ncx': 'application/x-dtbncx+xml',
            }
            unused_fonts = ('sample.ttf', 'sample.woff', 'sample.woff2')
            for filename in (*extra_types, *unused_fonts):
                (xhtml / filename).touch()
            (xhtml / 'math.xhtml').write_text('''<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>Math fixture</title></head>
<body><math xmlns="http://www.w3.org/1998/Math/MathML"><mi>x</mi></math></body></html>
''')
            # Content pages are rewritten to the ePub contract. Title and link stay.
            (xhtml / 'index.html').write_text('''<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<title>Fixture</title>
<link rel="stylesheet" href="final.css" type="text/css" />
</head>
<body>
<dl class="toc">
<dt><span class="chapter"><a href="chapter.html">Chapter</a></span></dt>
</dl>
</body>
</html>
''')
            (xhtml / 'chapter.html').write_text('''<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<title>Chapter</title>
<link rel="stylesheet" href="final.css" type="text/css" />
<link rel="stylesheet" href="extra.css" type="text/css" />
<style>/* embedded */ .fixture { content: "/*embedded literal*/"; }</style>
<script src="gone.js"></script>
</head>
<body>
<h1 class="title"><a id="chapter"></a>Chapter <a id="c1"></a></h1>
<p summary="drop"><a id="indexterm"></a>Reader text.</p>
<p class="fixture" xml:lang="zh"><span>龟。</span></p>
<p lang="ko">한</p>
<p lang="zlm">&#xED90;&#xEDA0;&#xEDA4;</p>
<p>Reader content.
<a class="glossterm" href="glossary.html#valsi-klama">klama</a>
<a class="glossterm" aria-hidden="false" href="glossary.html#valsi-klama">klama</a>
<a class="glossterm" href="chapter.html#valsi-bridi">bridi</a>
<a href="glossary.html#valsi-klama">Read the glossary</a>
</p>
<div class="display-none supplemental">
<p><a id="hidden-duplicate" class="glossterm" href="glossary.html#valsi-klama">klama</a></p>
<p><a id="hidden-only" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></p>
</div>
<p hidden="hidden"><a id="hidden-attribute" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></p>
<p><a id="aria-hidden" aria-hidden="true" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></p>
<div class="guibutton"><a id="hidden-button" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></div>
<div class="whole-index"><h3><a id="hidden-index" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></h3></div>
<p style="color:black; DISPLAY: /* hidden */ none !important"><a id="hidden-display" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></p>
<p style="visibility: collapse"><a id="hidden-visibility" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></p>
<p style="content-visibility: hidden"><a id="hidden-content" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></p>
<p inert="inert"><a id="inert-link" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></p>
<template><a id="template-link" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></template>
<dialog><a id="dialog-link" class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></dialog>
<dl><dt id="valsi-bridi">First</dt><dd></dd></dl>
<dl><dt>Second</dt><dd>Two</dd></dl>
<table><tr><td><img src="assets/media/chapter-2-diagram.svg.png" class="in-table" alt="Diagram"/></td></tr></table>
<img src="assets/media/logo.png" alt="Logo"/>
</body>
</html>
''')
            (xhtml / 'last-index.html').write_text('''<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Index</title></head>
<body>
<p><a class="glossterm" href="glossary.html#valsi-klama">klama</a>
<a class="glossterm" href="glossary.html#valsi-cadzu">cadzu</a></p>
<p hidden="hidden"><a class="glossterm" href="glossary.html#valsi-zasti">zasti</a></p>
</body></html>
''')
            (xhtml / 'glossary.html').write_text('''<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Glossary</title></head>
<body><section class="glossary"><h1>Glossary</h1>
<p id="valsi-cadzu">cadzu</p><p id="valsi-klama">klama</p><p id="valsi-zasti">zasti</p>
<p><a class="glossterm" href="#valsi-klama">klama</a></p>
</section></body></html>
''')
            math = '<math xmlns="http://www.w3.org/1998/Math/MathML"><mi>x</mi></math>'
            cards = {'valsi-cadzu': {'word': 'cadzu', 'definition': 'walks', 'rafsi': ['dzu']}, 'valsi-klama': {
                'word': 'klama', 'type': 'gismu', 'rafsi': ['kla'],
                'definition': '<span class="math-keep"><span class="math-nobreak">' + math + '</span>-way</span> comes/goes',
                'glosses': 'come & go',
                'notes': 'See <a href="#valsi-cadzu" lang="jbo">cadzu</a>.'
                         '<span lang="zh">龘</span>'
                         '<img src="./assets/media/chapter-tour.png" alt="Diagram"/>',
            }}
            data_path = build / 'words-data.js'
            data_path.write_text(f'window.CLL_WORDS = {json.dumps(cards)};\n')
            (build / 'cll.xml').write_text('''<book xmlns="http://docbook.org/ns/docbook">
<info><releaseinfo>fixture-version</releaseinfo></info></book>''')
            # The stylesheets write these. The packager copies the navigation
            # document and builds the spine from the page list (issue #208).
            nav = build / 'epub-nav'
            nav.mkdir()
            toc_bytes = b'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>Fixture</title></head>
<body class="epub"><nav id="toc" epub:type="toc"><ol>
<li><a href="index.html">Contents <span lang="zh">&#x9EA4;</span></a></li>
<li><a href="chapter.html">Chapter <math xmlns="http://www.w3.org/1998/Math/MathML"><msub><mi>x</mi><mn>1</mn></msub></math></a></li>
</ol></nav></body>
</html>
'''
            (nav / 'toc.xhtml').write_bytes(toc_bytes)
            (nav / 'spine.txt').write_text('index.html\nchapter.html\nglossary.html\nlast-index.html\n')

            def package(*options):
                env = os.environ.copy()
                env.pop('CLL_EPUB_FONT_PYTHON', None)
                env['CLL_EPUB_BUILD_DIR'] = str(build)
                return subprocess.run(
                    ['bash', str(root / 'scripts/build_epub.sh'), str(root), *options],
                    cwd=root, env=env,
                    text=True, stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                )

            # A different copy of the same faces is still the wrong font path.
            config = root / 'epub/cover-fonts.conf'
            original_config = config.read_text()
            config.write_text(original_config.replace('../assets/fonts/', '../build/epub-xhtml/assets/fonts/'))
            result = package('--cover')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('but Fontconfig resolved:', result.stdout)
            self.assertFalse((build / 'epub-cover.png').exists())
            config.write_text(original_config)

            for face in ('R', 'RB', 'RI', 'RBI'):
                font = bundled_fonts / f'LinLibertine_{face}.otf'
                font.unlink()
                result = package('--cover')
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(f'The EPUB cover needs the bundled font {font}.', result.stdout)
                self.assertFalse((build / 'epub-cover.png').exists())
                shutil.copy2(SOURCE / 'assets/fonts/linux-libertine' / font.name, font)

            config.write_text(original_config.replace('../assets/fonts/vrude',
                                                       '../build/epub-xhtml/assets/fonts/vrude'))
            result = package('--cover')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('The EPUB cover expected Vrude Regular', result.stdout)
            self.assertFalse((build / 'epub-cover.png').exists())
            config.write_text(original_config)

            cover_font.unlink()
            result = package('--cover')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(f'The EPUB cover needs the bundled font {cover_font}.', result.stdout)
            self.assertFalse((build / 'epub-cover.png').exists())
            shutil.copy2(SOURCE / 'assets/fonts/vrude/vrude-regular.otf', cover_font)

            result = package('--cover')
            self.assertEqual(result.returncode, 0, result.stdout)
            tool_stamp = build / 'epub-font-tools/.installed'
            self.assertFalse(tool_stamp.exists())
            result = package()
            self.assertEqual(result.returncode, 0, result.stdout)
            prepared_at = tool_stamp.stat().st_mtime_ns
            with zipfile.ZipFile(build / 'cll.epub') as archive:
                self.check_stylesheets(archive)
                self.assertEqual(archive.read('extra.css').decode(),
                                 '\n.fixture.extra { content: "/*string*/"; '
                                 'background-image: url(resource/*url*/.png); --swatch: red blue; }\n')
                chapter_bytes = archive.read('chapter.html')
                chapter = ET.fromstring(chapter_bytes)
                self.assertEqual(len(chapter.findall('.//{*}ul')), 2)
                self.assertEqual(chapter.findtext('.//{*}title'), 'Chapter')
                self.assertEqual(chapter.findtext('.//{*}style'),
                                 ' .fixture { content: "/*embedded literal*/"; }')
                self.assertEqual(chapter.find('.//{*}p[@{http://www.w3.org/XML/1998/namespace}lang="zh"]').get('class'),
                                 'fixture lang-zh')
                self.assertIn('p.lang-zh,\nem.lang-zh,\nspan.lang-zh', archive.read('final.css').decode())
                self.assertEqual(chapter.find('.//{*}table//{*}img').get('class').split(),
                                 ['in-table', 'epub-ink-diagram', 'epub-predication-diagram'])
                self.assertIsNone(chapter.find('.//{*}img[@src="assets/media/logo.png"]').get('class'))
                link = chapter.find('.//{*}link')
                self.assertIsNotNone(link)
                self.assertEqual(link.get('href'), 'final.css')
                self.assertIsNone(chapter.find('.//{*}meta'))
                chapter_text = chapter_bytes.decode()
                self.assertTrue(chapter_text.startswith('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'))
                self.assertNotIn('http-equiv', chapter_text)
                self.assertNotIn('<script', chapter_text)
                self.assertIn('summary="drop"', chapter_text)
                self.assertIn('<li id="valsi-bridi" class="dt">First</li>', chapter_text)
                self.assertIn('<li class="dd"></li>', chapter_text)
                self.assertNotIn('<dl', chapter_text)
                self.assertNotIn('<dt', chapter_text)
                self.assertNotIn('<dd', chapter_text)
                index_text = archive.read('index.html').decode()
                self.assertIn('<title>Fixture</title>', index_text)
                self.assertIn('href="final.css"', index_text)
                self.assertTrue(index_text.startswith('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE html>\n'))
                self.assertNotIn('http-equiv', index_text)
                self.assertIn('<ul class="dl toc">', index_text)
                self.assertIn('<li class="dt">', index_text)
                self.assertNotIn('<dl', index_text)
                toc = ET.fromstring(archive.read('toc.xhtml'))
                self.assertEqual(toc.find('.//{*}span[@lang="zh"]').get('class'), 'lang-zh')
                self.assertEqual(toc.findtext('.//{*}span[@lang="zh"]'), '麤')
                manifest = ET.fromstring(archive.read('content.opf'))
                refs = [item.get('idref') for item in manifest.findall('{*}spine/{*}itemref')]
                self.assertEqual(refs, ['cover', 'indexhtml', 'chapterhtml', 'glossaryhtml', 'lastindexhtml'])
                self.assertNotIn('word-notes.xhtml', archive.namelist())
                names = set(archive.namelist())
                self.assertIn('chapter.html', names)
                self.assertIn('assets/media/logo.png', names)
                self.assertEqual(archive.read('assets/media/logo.png'),
                                 (SOURCE / 'assets/media/logo.png').read_bytes())
                pictures = list((SOURCE / 'assets/media').glob('chapter-*.png'))
                self.assertEqual(len(pictures), 22)  # 21 pictures and the diagram
                for picture in pictures:
                    name = 'assets/media/' + picture.name
                    self.assertIn(name, names)
                    self.assertEqual(archive.read(name), picture.read_bytes())
                self.assertFalse(any(n.startswith('assets/media/chapter-')
                                     and n.endswith(('.gif', '.svg')) for n in names))
                self.assertFalse(any(n.startswith('assets/media/chapter-')
                                     and n.endswith('.svg.png')
                                     and n != 'assets/media/chapter-2-diagram.svg.png'
                                     for n in names))
                self.assertFalse(any(n.startswith('assets/context/') for n in names))
                items = manifest.findall('{*}manifest/{*}item')
                by_href = {item.get('href'): item for item in items}
                core_types = {
                    **extra_types, 'index.html': 'application/xhtml+xml',
                    'math.xhtml': 'application/xhtml+xml', 'toc.xhtml': 'application/xhtml+xml',
                    'assets/media/logo.png': 'image/png',
                    'final.css': 'text/css',
                }
                for filename, expected_type in core_types.items():
                    self.assertEqual(by_href[filename].get('media-type'), expected_type, filename)
                self.assertEqual(by_href['math.xhtml'].get('properties'), 'mathml')
                self.assertEqual(by_href['toc.xhtml'].get('properties'), 'nav mathml')
                otf_files = [name for name in names if name.endswith('.otf')]
                math_font = Path('assets/fonts/libertinus-math/LibertinusMath-Regular.otf')
                self.assertIn(math_font.as_posix(), otf_files)
                self.assertNotIn('assets/fonts/libertinus-math/LibertinusMath-Regular.woff2', names)
                self.assertTrue(set(unused_fonts).isdisjoint(names))
                fonts = build / 'epub'
                process_fonts(fonts, root, check=True)
                for language, glyph in (('zh', '龟'), ('ko', '한')):
                    path = CJK_FONTS[language]
                    data = archive.read(path.as_posix())
                    self.assertLess(len(data), (root / path).stat().st_size // 10)
                    with TTFont(BytesIO(data)) as font, TTFont(root / path) as original:
                        self.assertIn(ord(glyph), font.getBestCmap())
                        if language == 'zh':
                            self.assertIn(0x9EA4, font.getBestCmap())  # Navigation only.
                            self.assertNotIn(ord('龘'), font.getBestCmap())
                        self.assertEqual(font['name'].compile(font), original['name'].compile(original))
                for path, table in ((CRISA, 'GSUB'), (math_font, 'MATH')):
                    data = archive.read(path.as_posix())
                    self.assertEqual(data, (root / path).read_bytes())
                    with TTFont(BytesIO(data)) as font:
                        self.assertIn(table, font)
                for filename in otf_files:
                    self.assertEqual(by_href[filename].get('media-type'), 'font/otf', filename)
                self.assertTrue(any(i.get('href') == 'assets/media/logo.png' for i in items))
                self.assertFalse(any('context/' in i.get('href', '') for i in items))
                self.assertFalse(any(name == 'sw.js' or name.endswith('/sw.js')
                                     or name == 'offline.js' or name.endswith('/offline.js')
                                     for name in names))
                self.check_cover(archive)
                self.assertEqual(archive.read('assets/media/cover.png'), (build / 'epub-cover.png').read_bytes())

            unused = fonts / unused_fonts[0]
            unused.touch()
            with self.assertRaisesRegex(ValueError, 'Fonts without a CSS reference: sample.ttf'):
                process_fonts(fonts, root, check=True)
            unused.unlink()
            chinese = fonts / CJK_FONTS['zh']
            with TTFont(chinese) as font:
                for table in font['cmap'].tables:
                    if table.isUnicode() and hasattr(table, 'cmap'):
                        table.cmap.pop(ord('龟'), None)
                font.save(chinese)
            with self.assertRaisesRegex(ValueError, r'missing glyphs for U\+9F9F'):
                process_fonts(fonts, root, check=True)

            basic = (build / 'cll.epub').read_bytes()
            result = package('--word-cards')
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertEqual(tool_stamp.stat().st_mtime_ns, prepared_at)
            self.assertEqual((build / 'cll.epub').read_bytes(), basic)
            with zipfile.ZipFile(build / 'cll-rich.epub') as rich, zipfile.ZipFile(build / 'cll.epub') as plain:
                self.assertEqual(rich.read('glossary.html'), plain.read('glossary.html'))
                self.assertEqual(rich.read('toc.xhtml'), plain.read('toc.xhtml'))
                expected = shared_css.replace(b'img[src$="/chapter-2-diagram.svg.png"]',
                                              b'img.epub-predication-diagram')
                self.check_stylesheets(rich)
                self.assertEqual(plain.read('final.css'), edit_css(
                    (expected + (SOURCE / 'epub/reading-colors.css').read_bytes() +
                     (SOURCE / 'epub/diagrams.css').read_bytes() +
                     typography_input).decode(), chinese_font=True).encode())
                self.assertNotIn(b'typography fixture comment', plain.read('final.css'))
                self.assertEqual((xhtml / 'final.css').read_bytes(), shared_css)
                self.assertEqual(rich.read('final.css'), plain.read('final.css') +
                                 edit_css((SOURCE / 'epub/word-notes.css').read_text()).encode())
                self.assertIn(b'.epub-word-note-notes a.lang-jbo', rich.read('final.css'))
                self.assertFalse(any(name.endswith('words-data.js') for name in rich.namelist()))
                chapter = ET.fromstring(rich.read('chapter.html'))
                self.assertNotIn('龘', ''.join(chapter.itertext()))
                epub_type = '{http://www.idpf.org/2007/ops}type'
                note_id = 'word-card-valsi-klama'
                refs = [link for link in chapter.findall('.//{*}a') if link.get(epub_type) == 'noteref']
                self.assertEqual([link.get('href') for link in refs], [f'word-notes.xhtml#{note_id}'] * 2)
                for ident in ('hidden-duplicate', 'hidden-only', 'hidden-attribute', 'aria-hidden',
                              'hidden-button', 'hidden-index', 'hidden-display', 'hidden-visibility',
                              'hidden-content', 'inert-link', 'template-link', 'dialog-link'):
                    with self.subTest(hidden=ident):
                        original = ET.fromstring(plain.read('chapter.html')).find(f'.//{{*}}a[@id="{ident}"]')
                        link = chapter.find(f'.//{{*}}a[@id="{ident}"]')
                        self.assertEqual(link.attrib, original.attrib)
                self.assertEqual(len(chapter.findall('.//{*}a[@href="chapter.html#valsi-bridi"]')), 1)
                notes_file = 'word-notes.xhtml'
                self.assertNotIn(notes_file, rich.read('toc.xhtml').decode())
                self.assertNotIn(notes_file, rich.read('index.html').decode())
                notes_page = ET.fromstring(rich.read(notes_file))
                self.assertIn('龘', ''.join(notes_page.itertext()))
                with TTFont(BytesIO(rich.read(CJK_FONTS['zh'].as_posix()))) as font:
                    self.assertIn(ord('龘'), font.getBestCmap())
                section = notes_page.find('.//{*}section')
                self.assertEqual(section.get(epub_type), 'endnotes')
                self.assertEqual(section.get('role'), 'doc-endnotes')
                self.assertEqual(section.findtext('{*}h1'), 'Word notes')
                notes = section.findall('{*}aside')
                self.assertEqual([note.get('id') for note in notes],
                                 ['word-card-valsi-cadzu', note_id])
                self.assertTrue(all(note.get(epub_type) == 'footnote' for note in notes))

                destinations = {f"{notes_file}#{note.get('id')}" for note in notes}
                incoming = []
                for file in rich.namelist():
                    if not file.endswith(('.html', '.xhtml')) or file == notes_file:
                        continue
                    page = ET.fromstring(rich.read(file))
                    self.assertFalse(page.findall('.//{*}aside[@class="epub-word-note"]'), file)
                    incoming.extend(link.get('href') for link in page.findall('.//{*}a')
                                    if link.get(epub_type) == 'noteref')
                self.assertEqual(set(incoming), destinations)
                self.assertEqual(incoming.count(f'{notes_file}#{note_id}'), 3)
                self.assertEqual(incoming.count(f'{notes_file}#word-card-valsi-cadzu'), 1)
                last_index = ET.fromstring(rich.read('last-index.html'))
                self.assertIsNotNone(last_index.find('.//{*}a[@href="glossary.html#valsi-zasti"]'))
                note = section.find(f'{{*}}aside[@id="{note_id}"]')
                self.assertEqual(note.get(epub_type), 'footnote')
                self.assertEqual(note.findtext('.//{*}strong[@class="epub-word-note-headword"]'), 'klama')
                self.assertEqual(note.findtext('.//{*}span[@class="epub-word-note-label epub-word-note-type"]'), 'gismu')
                self.assertEqual(note.findtext('.//{*}em[@class="epub-word-note-value"]'), 'kla')
                self.assertEqual([label.text for label in note.findall('.//{*}strong[@class="epub-word-note-label"]')],
                                 ['Glosses', 'Notes'])
                labels = [node for node in note.iter()
                          if 'epub-word-note-label' in node.get('class', '').split()]
                self.assertEqual(len(labels), 4)
                for label in labels:
                    self.assertIn('font-variant: small-caps', label.get('style', ''))
                    self.assertIn('font-weight: normal', label.get('style', ''))
                for field in note.findall('./{*}p'):
                    self.assertIn('overflow-wrap: anywhere', field.get('style', ''))
                for name in ('glosses', 'notes'):
                    field = note.find(f'./{{*}}p[@class="epub-word-note-{name}"]')
                    declarations = field.get('style', '').split('; ')
                    self.assertIn('display: grid', declarations)
                    self.assertIn('grid-template-columns: 3.6em minmax(0, 1fr)', declarations)
                    self.assertIn('column-gap: 0.6em', declarations)
                    self.assertIn('align-items: baseline', declarations)
                for name in ('notes', 'footer'):
                    field = note.find(f'./{{*}}p[@class="epub-word-note-{name}"]')
                    self.assertIn('padding-top: 0.35em', field.get('style', ''))
                    self.assertIn('border-top: 1px dotted', field.get('style', ''))
                for link in note.findall('.//{*}a'):
                    expected_style = 'color: inherit; font-style: italic' if link.get('lang') == 'jbo' else 'color: inherit'
                    self.assertEqual(link.get('style'), expected_style)
                    self.assertEqual('lang-jbo' in link.get('class', '').split(), link.get('lang') == 'jbo')
                wrapper = note.find('.//{*}span[@class="math-nobreak"]')
                self.assertEqual(wrapper.get('style'), 'display: inline-block; text-indent: 0; white-space: nowrap')
                group = note.find('.//{*}span[@class="math-keep"]')
                self.assertEqual(group.get('style'), 'white-space: nowrap')
                self.assertEqual(wrapper.tail, '-way')
                self.assertIsNotNone(note.find('.//{*}span[@class="epub-word-note-meta"]'))
                self.assertIn('rafsi kla', ''.join(note.itertext()))
                self.assertIn('come & go', ''.join(note.itertext()))
                image = note.find('.//{*}img')
                self.assertEqual(image.get('class'), 'epub-ink-diagram')
                self.assertIn('background-color: #fff', image.get('style', ''))
                self.assertIn('background-image: linear-gradient(#fff, #fff)', image.get('style', ''))
                self.assertIsNotNone(note.find('.//{http://www.w3.org/1998/Math/MathML}math'))
                self.assertIsNotNone(note.find('.//{*}a[@href="glossary.html#valsi-cadzu"]'))
                self.assertIsNotNone(note.find('.//{*}a[@href="glossary.html#valsi-klama"]'))
                manifest = ET.fromstring(rich.read('content.opf'))
                item = manifest.find('.//{*}item[@href="word-notes.xhtml"]')
                self.assertEqual(item.get('media-type'), 'application/xhtml+xml')
                self.assertEqual(item.get('properties'), 'mathml')
                itemrefs = manifest.findall('{*}spine/{*}itemref')
                self.assertEqual([ref.get('idref') for ref in itemrefs],
                                 ['cover', 'indexhtml', 'chapterhtml', 'glossaryhtml', 'lastindexhtml', item.get('id')])
                self.assertEqual(itemrefs[-1].get('linear'), 'no')
                self.check_cover(rich)
                self.assertEqual(rich.read('assets/media/cover.png'), plain.read('assets/media/cover.png'))

            # This is the exact table generate_glossary.rb -t --word-cards emits.
            data_path.write_text('window.CLL_WORDS = {};\n')
            result = package('--word-cards', '-t')
            self.assertEqual(result.returncode, 0, result.stdout)
            with zipfile.ZipFile(build / 'cll-rich.epub') as fast, zipfile.ZipFile(build / 'cll.epub') as plain:
                self.assertEqual(fast.read('chapter.html'), plain.read('chapter.html'))
                self.assertEqual(fast.read('glossary.html'), plain.read('glossary.html'))
                self.assertEqual(fast.read('final.css'), plain.read('final.css'))
                self.assertNotIn('word-notes.xhtml', fast.namelist())
                self.check_cover(fast)

            # Only fast mode tolerates missing cards for a visible glossary link.
            result = package('--word-cards')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('no word card for glossary entry valsi-klama', result.stdout)

            # A page named by the stylesheet list must be in the package.
            (nav / 'spine.txt').write_text('index.html\nchapter.html\nmissing.html\n')
            result = package()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Spine file missing.html is not in the package', result.stdout)

            # The last spine line counts even when the file has no final newline.
            (nav / 'spine.txt').write_text('index.html\nchapter.html')
            result = package()
            self.assertEqual(result.returncode, 0, result.stdout)
            with zipfile.ZipFile(build / 'cll.epub') as archive:
                manifest = ET.fromstring(archive.read('content.opf'))
                refs = [item.get('idref') for item in manifest.findall('{*}spine/{*}itemref')]
                self.assertEqual(refs, ['cover', 'indexhtml', 'chapterhtml'])

            (nav / 'toc.xhtml').unlink()
            result = package()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('toc.xhtml is missing', result.stdout)
            (nav / 'toc.xhtml').write_bytes(toc_bytes)

            (nav / 'spine.txt').unlink()
            result = package()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('spine.txt is missing', result.stdout)
            (nav / 'spine.txt').write_text('index.html\nchapter.html\nglossary.html\nlast-index.html\n')

            # Unknown reader assets must still fail instead of disappearing.
            (xhtml / 'assets/media/unknown.bin').write_bytes(b'unknown')
            result = package()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('No type found for assets/media/unknown.bin', result.stdout)


if __name__ == '__main__':
    unittest.main()
