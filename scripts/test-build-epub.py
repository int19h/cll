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

sys.dont_write_bytecode = True

import branding_paint
from safe_rmtree import safe_rmtree

SOURCE = Path(__file__).resolve().parent.parent


class CoverRendering(unittest.TestCase):
    def read_var(self, path, name):
        prefix = f'{name}='
        for line in path.read_text(encoding='utf-8').splitlines():
            if line.startswith(prefix):
                value = line.removeprefix(prefix)
                if value.startswith('"'):
                    value = value[1:]
                if value.endswith('"'):
                    value = value[:-1]
                return value
        return ''

    def production_env(self, dotenv=None, **overrides):
        dotenv = dotenv or (SOURCE / '.env')
        author = self.read_var(SOURCE / 'scripts/build_epub.sh', 'export AUTHOR')
        self.assertTrue(author, 'scripts/build_epub.sh defines no AUTHOR')
        env = {
            **os.environ,
            'TITLE': self.read_var(dotenv, 'TITLE'),
            'ZBALERMORNA_TITLE': self.read_var(dotenv, 'ZBALERMORNA_TITLE'),
            'PUBLISHER': self.read_var(dotenv, 'PUBLISHER'),
            'PUBLISHER_DISCLAIMER': self.read_var(dotenv, 'PUBLISHER_DISCLAIMER'),
            'REVISER': self.read_var(dotenv, 'REVISER'),
            'AUTHOR': author,
            'FONTCONFIG_FILE': str(SOURCE / 'epub/cover-fonts.conf'),
        }
        env.update(overrides)
        return env

    def cover_svg(self, english):
        env = self.production_env(TITLE=english)
        svg = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'cover'], env=env)
        return svg, env

    def render_png(self, svg, env, width, height, mode='RGB'):
        from PIL import Image

        png = subprocess.check_output(
            ['rsvg-convert', '--width', str(width), '--height', str(height)], input=svg, env=env)
        return Image.open(BytesIO(png)).convert(mode)

    def cover_png(self, svg, env):
        return self.render_png(svg, env, 1920, 3000)

    def background_png(self, svg, env, width, height):
        root = ET.fromstring(svg)
        for child in list(root):
            if child.tag.endswith('}g'):
                root.remove(child)
        return self.render_png(ET.tostring(root), env, width, height)

    SNAPSHOT = SOURCE / 'scripts/branding-paint-snapshot.txt'

    def assert_generated_paint_snapshot(self, svg_bytes, mode):
        # The one implementation in scripts/branding_paint.py.
        branding_paint.check_generated(
            svg_bytes, mode,
            branding_paint.load_snapshot(self.SNAPSHOT)[mode])

    @staticmethod
    def green_pixels(image, box, green):
        return sum(1 for pixel in image.crop(box).getdata()
                   if all(abs(channel - expected) < 12
                          for channel, expected in zip(pixel[:3], green)))

    def snapshot_colors(self, mode):
        """(field, lower) backdrop colors of a mode, taken from the
        committed snapshot: the fills of its field rect and its lower or
        left path. No palette constant lives in the tests."""
        entries = branding_paint.load_snapshot(self.SNAPSHOT)[mode]

        def fill_of(tag):
            entry = next(e for e in entries if e.startswith(tag + ' '))
            return dict(pair.split('=', 1) for pair in entry.split()[1:])['fill']

        def rgb(value):
            return tuple(int(value[i:i + 2], 16) for i in (1, 3, 5))

        return rgb(fill_of('rect')), rgb(fill_of('path')), fill_of('rect')

    def ink_bounds(self, image):
        from PIL import Image, ImageChops

        background = Image.new('RGB', image.size, image.getpixel((0, 0)))
        return ImageChops.difference(image, background)

    def arc_y(self, background, x):
        for y in range(background.height):
            if background.getpixel((x, y))[1] < 52:
                return y
        self.fail(f'no green-to-black boundary at x={x}')

    def arc_x(self, background, y):
        for x in range(background.width):
            if background.getpixel((x, y))[1] >= 52:
                return x
        self.fail(f'no black-to-green boundary at y={y}')

    def block_boxes(self, svg, env, width, height, background=None):
        from PIL import ImageChops

        background = background or self.background_png(svg, env, width, height)
        count = sum(1 for child in ET.fromstring(svg) if child.tag.endswith('}g'))
        boxes = []
        for index in range(count):
            root = ET.fromstring(svg)
            groups = [child for child in list(root) if child.tag.endswith('}g')]
            for other, group in enumerate(groups):
                if other != index:
                    root.remove(group)
            diff = ImageChops.difference(self.render_png(ET.tostring(root), env, width, height), background)
            boxes.append(diff.getbbox())
        return boxes

    def unscaled_cover_dimensions(self, svg, env):
        from PIL import Image, ImageChops

        neutral = Image.new('RGB', (1920, 3000), (128, 128, 128))
        count = sum(1 for child in ET.fromstring(svg) if child.tag.endswith('}g'))
        dimensions = []
        for index in range(count):
            root = ET.fromstring(svg)
            for child in list(root):
                if child.tag.endswith(('}rect', '}path')):
                    root.remove(child)
            root.insert(0, ET.Element('{http://www.w3.org/2000/svg}rect',
                                      width='1600', height='2500', fill='#808080'))
            groups = [child for child in list(root) if child.tag.endswith('}g')]
            for other, group in enumerate(groups):
                if other != index:
                    root.remove(group)
                else:
                    group.set('transform', 'translate(0 800)')
            box = ImageChops.difference(self.render_png(ET.tostring(root), env, 1920, 3000), neutral).getbbox()
            dimensions.append((box[2] - box[0], box[3] - box[1]))
        return dimensions

    def text_line_boxes(self, svg, env, width, height, group_index, background=None, override_text=None):
        from PIL import ImageChops

        background = background or self.background_png(svg, env, width, height)
        probe = [child for child in ET.fromstring(svg) if child.tag.endswith('}g')][group_index]
        line_count = len(probe.findall('.//{*}text'))
        boxes = []
        for line_index in range(line_count):
            root = ET.fromstring(svg)
            groups = [child for child in list(root) if child.tag.endswith('}g')]
            for other, group in enumerate(groups):
                if other != group_index:
                    root.remove(group)
                else:
                    inner = group.find('{*}g')
                    for k, node in enumerate(list(inner.findall('{*}text'))):
                        if k != line_index:
                            inner.remove(node)
                        elif override_text is not None:
                            for child in list(node):
                                node.remove(child)
                            node.text = override_text
            diff = ImageChops.difference(self.render_png(ET.tostring(root), env, width, height), background)
            boxes.append(diff.getbbox())
        return boxes

    def test_cover_spaces_its_four_ink_blocks_by_rule(self):
        weights = (0.5, 1.0, 4.0 / 3.0, 0.5, 0.5)
        initial_spacing_sum = 1.0 + 1.0 + 4.0 / 3.0 + 1.0 + 1.0
        for english in ('The Contemporary Lojban Language',
                        'The Contemporary Lojban Language in the Modern World'):
            with self.subTest(english=english):
                svg, env = self.cover_svg(english)
                background = self.background_png(svg, env, 1920, 3000)
                boxes = self.block_boxes(svg, env, 1920, 3000, background)
                self.assertEqual(len(boxes), 4, boxes)
                for index, (left, _, right, _) in enumerate(boxes):
                    limit = 2 if index == 3 else 5
                    self.assertLessEqual(abs((left + right) / 2.0 - 960.0), limit, (index, left, right))

                # Check unmerged individual lines of the English title and the credits.
                for group_index in (1, 2):
                    line_boxes = self.text_line_boxes(svg, env, 1920, 3000, group_index, background)
                    self.assertGreaterEqual(len(line_boxes), 2)
                    for left, _, right, _ in line_boxes:
                        self.assertLessEqual(abs((left + right) / 2.0 - 960.0), 10, (group_index, left, right))
                    for upper, lower in zip(line_boxes, line_boxes[1:]):
                        self.assertGreater(lower[1], upper[3], (group_index, line_boxes))

                # Check two-sided block heights and the U+ED84 == outlined "c" height rule.
                unscaled = self.unscaled_cover_dimensions(svg, env)
                uw = [dim[0] for dim in unscaled]
                uh = [dim[1] for dim in unscaled]
                scale0 = min(1.0, 1920 * 0.9 / max(uw), (3000 - initial_spacing_sum * (3000 * 0.075)) / sum(uh))
                unit0 = (3000 - scale0 * sum(uh)) / initial_spacing_sum
                expected_h1 = min(scale0 * uh[1] + unit0, uh[1] * (1920 * 0.9 / uw[1]))
                actual_h = [box[3] - box[1] for box in boxes]
                self.assertLessEqual(abs(actual_h[1] - expected_h1), 4, (actual_h[1], expected_h1))
                self.assertLessEqual(abs(actual_h[2] - scale0 * uh[2]), 3, (actual_h[2], scale0 * uh[2]))
                self.assertLessEqual(abs(actual_h[3] - scale0 * uh[3]), 3, (actual_h[3], scale0 * uh[3]))
                z_box = self.text_line_boxes(svg, env, 1920, 3000, 0, background, override_text='\uED84')[0]
                c_box = self.text_line_boxes(svg, env, 1920, 3000, 1, background, override_text='c')[0]
                self.assertLessEqual(abs((z_box[3] - z_box[1]) - (c_box[3] - c_box[1])), 2, (z_box, c_box))

                # Check two-sided vertical gaps and the circular arc position.
                gaps = [boxes[0][1], *(b[1] - a[3] for a, b in zip(boxes, boxes[1:])), 3000 - boxes[-1][3]]
                expected_unit = (3000 - sum(actual_h)) / sum(weights)
                for gap, weight in zip(gaps, weights):
                    self.assertLessEqual(abs(gap / weight - expected_unit), 4, (gaps, expected_unit))
                peak_y = self.arc_y(background, 960)
                self.assertLessEqual(abs((peak_y - boxes[1][3]) - expected_unit), 4, (peak_y, boxes[1][3]))
                self.assertLessEqual(abs((boxes[2][1] - peak_y) - expected_unit / 3.0), 4, (peak_y, boxes[2][1]))
                for edge_x in (0, 1919):
                    side_y = self.arc_y(background, edge_x)
                    self.assertLessEqual(abs((side_y - peak_y) - 0.12 * 1920), 3, (edge_x, side_y, peak_y))

    def test_cover_renders_dedicated_au_pixels(self):
        from PIL import ImageChops

        # Compare the actual title with an explicit reference for its last word.
        svg, env = self.cover_svg('The Contemporary Lojban Language')
        actual = self.cover_png(svg, env)
        tree = ET.fromstring(svg)
        # Untitled1 is the internal family name of Drakono.
        title, = tree.findall('.//{*}text[@font-family="Untitled1"]')
        prefix, space, _ = title.text.rpartition(' ')
        title.text = prefix + space + '\uED96\uED90\uEDA3\uED90\uEDA9'
        reference = self.cover_png(ET.tostring(tree), env)
        self.assertIsNotNone(self.ink_bounds(reference.crop((0, 0, 1920, 510))).getbbox())
        self.assertIsNone(ImageChops.difference(actual, reference).getbbox())

    def test_social_square_previews_balance_widths_and_four_gap_units(self):
        weights = (1.0, 2.0, 1.0)
        env = self.production_env()
        for mode, size in (('social', 1200), ('social-640', 640)):
            with self.subTest(mode=mode):
                svg = subprocess.check_output(
                    ['ruby', SOURCE / 'scripts/epub_branding.rb', mode], env=env)
                background = self.background_png(svg, env, size, size)
                boxes = self.block_boxes(svg, env, size, size, background)
                self.assertEqual(len(boxes), 2, boxes)
                for left, _, right, _ in boxes:
                    self.assertLessEqual(abs(left - size * 0.1), 2, (left, right))
                    self.assertLessEqual(abs(right - size * 0.9), 2, (left, right))
                ( _, title_top, _, title_bottom), (_, logo_top, _, logo_bottom) = boxes
                gaps = [title_top, logo_top - title_bottom, size - logo_bottom]
                expected_unit = (size - (title_bottom - title_top) - (logo_bottom - logo_top)) / sum(weights)
                self.assertGreaterEqual(expected_unit, size * 0.075 - 2, expected_unit)
                for gap, weight in zip(gaps, weights):
                    self.assertLessEqual(abs(gap / weight - expected_unit), 2, (gaps, expected_unit))
                peak_y = self.arc_y(background, size // 2)
                self.assertLessEqual(abs((peak_y - title_bottom) - expected_unit), 2, (peak_y, title_bottom))
                self.assertLessEqual(abs((logo_top - peak_y) - expected_unit), 2, (logo_top, peak_y))
                for edge_x in (0, size - 1):
                    side_y = self.arc_y(background, edge_x)
                    self.assertLessEqual(abs((side_y - peak_y) - 0.12 * size), 2, (edge_x, side_y, peak_y))

    def test_social_wide_preview_stays_inside_safe_area(self):
        width, height = 1280, 640
        safe = height * 1.91
        cut = (width - safe) / 2.0
        gap = 0.075 * safe
        expected_block_width = 0.35 * safe + gap / 4.0
        expected_logo_left = cut + gap / 2.0
        expected_logo_right = expected_logo_left + expected_block_width
        expected_peak_x = expected_logo_right + gap
        room_left = expected_peak_x + gap
        room_right = width - cut - gap

        env = self.production_env()
        svg = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'social-wide'], env=env)
        root = ET.fromstring(svg)
        titles = root.findall('.//{*}text[@font-family="Untitled1"]')
        self.assertEqual(len(titles), 2)
        font_sizes = [float(node.get('font-size')) for node in titles]
        baselines = [float(node.get('y')) for node in titles]
        self.assertEqual(font_sizes, [147.0, 147.0])
        self.assertEqual(baselines, [0.0, 165.0])
        self.assertAlmostEqual((baselines[1] - baselines[0]) / font_sizes[0], 165.0 / 147.0)

        background = self.background_png(svg, env, width, height)
        boxes = self.block_boxes(svg, env, width, height, background)
        self.assertEqual(len(boxes), 2, boxes)
        (logo_l, logo_t, logo_r, logo_b), (title_l, title_t, title_r, title_b) = boxes
        self.assertLessEqual(abs(logo_l - expected_logo_left), 2, (logo_l, expected_logo_left))
        self.assertLessEqual(abs(logo_r - expected_logo_right), 2, (logo_r, expected_logo_right))
        self.assertLessEqual(abs(logo_t - (height - logo_b)), 2, (logo_t, logo_b))
        self.assertLessEqual(abs(title_l - room_left), 2, (title_l, room_left))
        self.assertLessEqual(abs(title_r - room_right), 2, (title_r, room_right))
        self.assertLessEqual(abs(title_t - (height - title_b)), 2, (title_t, title_b))
        self.assertLessEqual(title_b - title_t, 0.8 * height + 2, (title_t, title_b))

        # Check the vertical arc at mid-height and both top and bottom edges.
        peak_x = self.arc_x(background, height // 2)
        self.assertLessEqual(abs(peak_x - expected_peak_x), 2, (peak_x, expected_peak_x))
        for edge_y in (0, height - 1):
            side_x = self.arc_x(background, edge_y)
            self.assertLessEqual(abs((peak_x - side_x) - 0.12 * height), 2, (edge_y, side_x, peak_x))

        # Check both unmerged title lines and their rendered baseline step.
        line_boxes = self.text_line_boxes(svg, env, width, height, 1, background)
        self.assertEqual(len(line_boxes), 2, line_boxes)
        room_center = (room_left + room_right) / 2.0
        for left, _, right, _ in line_boxes:
            self.assertLessEqual(abs((left + right) / 2.0 - room_center), 5, (left, right))
        self.assertGreater(line_boxes[1][1], line_boxes[0][3], line_boxes)
        ref_boxes = self.text_line_boxes(svg, env, width, height, 1, background, override_text='\uED84')
        unscaled_title = ET.fromstring(svg)
        for child in list(unscaled_title):
            if child.tag.endswith('}g'):
                unscaled_title.remove(child)
        title_group = [child for child in ET.fromstring(svg) if child.tag.endswith('}g')][1]
        title_group.set('transform', 'translate(0 250)')
        unscaled_title.append(title_group)
        unscaled_box = self.block_boxes(ET.tostring(unscaled_title), env, width, height)[0]
        title_scale = (room_right - room_left) / (unscaled_box[2] - unscaled_box[0])
        expected_step = title_scale * 147.0 * (165.0 / 147.0)
        self.assertLessEqual(abs((ref_boxes[1][1] - ref_boxes[0][1]) - expected_step), 2,
                             (ref_boxes, expected_step))

    def test_cover_and_previews_sample_their_backdrop_colors(self):
        env = self.production_env()
        # (mode, width, height, logo block index, which corners are the
        # field color in TL, TR, BL, BR order; the rest are the lower color)
        cases = (
            ('cover', 800, 1250, 3, (True, True, False, False)),
            ('social', 1200, 1200, 1, (True, True, False, False)),
            ('social-640', 640, 640, 1, (True, True, False, False)),
            ('social-wide', 1280, 640, 0, (False, True, False, True)),
        )
        for mode, width, height, logo_index, field_corners in cases:
            with self.subTest(mode=mode):
                green, black, _ = self.snapshot_colors(mode)
                corners = tuple(green if field else black
                                for field in field_corners)
                svg = subprocess.check_output(
                    ['ruby', SOURCE / 'scripts/epub_branding.rb', mode], env=env)
                background = self.background_png(svg, env, width, height)
                sampled = (background.getpixel((4, 4)), background.getpixel((width - 5, 4)),
                           background.getpixel((4, height - 5)),
                           background.getpixel((width - 5, height - 5)))
                self.assertEqual(sampled, corners)
                # The logo sits on the lower color, so no field color may
                # show inside its box. A logo backdrop in the field color
                # (the default that no caller wants) paints patches there.
                boxes = self.block_boxes(svg, env, width, height, background)
                image = self.render_png(svg, env, width, height)
                self.assertEqual(
                    self.green_pixels(image, boxes[logo_index], green), 0)

        # The sampling above is not vacuous: painting the square preview's
        # logo backdrop rects (the rects inside its masked groups) in the
        # field color puts that color inside the logo box.
        green, _, green_hex = self.snapshot_colors('social')
        svg = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'social'], env=env)
        root = ET.fromstring(svg)
        changed = 0
        for group in root.iter():
            if group.tag.endswith('}g') and group.get('mask'):
                for rect in group.findall('{*}rect'):
                    rect.set('fill', green_hex)
                    changed += 1
        self.assertGreater(changed, 0)
        mutated = ET.tostring(root)
        background = self.background_png(mutated, env, 1200, 1200)
        boxes = self.block_boxes(mutated, env, 1200, 1200, background)
        image = self.render_png(mutated, env, 1200, 1200)
        self.assertGreater(self.green_pixels(image, boxes[1], green), 0)

    def assert_readme_cover_matches(self, svg_bytes, env):
        from PIL import ImageChops, ImageFilter, ImageStat

        fresh_svg = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'readme-cover'], env=env)
        # Compare the SVG paints element by element, in order (the one
        # implementation in scripts/branding_paint.py). The pixel
        # comparison below cannot see the three thin logo borders at
        # 432x600 (recoloring the red ring outline to its fill passed it),
        # so a paint-only change must fail here however thin the stroke
        # is. Only the outlined English title paths are normalized; their
        # strokes must all be black.
        branding_paint.check_readme(svg_bytes, fresh_svg)
        committed = self.render_png(svg_bytes, env, 432, 600, mode='RGBA')
        fresh = self.render_png(fresh_svg, env, 432, 600, mode='RGBA')
        # 1600 / 1800 * 432 = 384: the cover occupies x < 384, and the right strip is transparent.
        alpha = committed.getchannel('A')
        self.assertEqual(alpha.crop((0, 0, 383, 600)).getextrema(), (255, 255))
        self.assertEqual(alpha.crop((385, 0, 432, 600)).getextrema(), (0, 0))
        diff = ImageChops.difference(committed, fresh)
        mean_diff = max(ImageStat.Stat(diff).mean)
        interior_diff = max(channel.filter(ImageFilter.MinFilter(3)).getextrema()[1]
                            for channel in diff.split())
        self.assertLess(mean_diff, 1.0, mean_diff)
        self.assertLessEqual(interior_diff, 4, interior_diff)

    def test_readme_cover_matches_fresh_render(self):
        committed_svg = (SOURCE / 'assets/media/readme-cover.svg').read_bytes()
        self.assert_readme_cover_matches(committed_svg, self.production_env())

    def test_generated_paint_snapshots(self):
        env = self.production_env()
        generated = {}
        for mode in ('cover', 'social', 'social-640', 'social-wide'):
            generated[mode] = subprocess.check_output(
                ['ruby', SOURCE / 'scripts/epub_branding.rb', mode], env=env)
        if os.environ.get('CLL_UPDATE_PAINT_SNAPSHOTS'):
            lines = ['## Paint snapshot of the generated cover and previews.',
                     '## Refresh with: CLL_UPDATE_PAINT_SNAPSHOTS=1 '
                     'python3 scripts/test-build-epub.py '
                     'CoverRendering.test_generated_paint_snapshots']
            for mode, svg in generated.items():
                lines.append(f'# {mode}')
                lines.extend(branding_paint.generated_entries(svg, mode))
            self.SNAPSHOT.write_text('\n'.join(lines) + '\n', encoding='utf-8')
            return
        for mode, svg in generated.items():
            with self.subTest(mode=mode):
                self.assert_generated_paint_snapshot(svg, mode)

    def test_paint_snapshot_rejects_paint_changes(self):
        env = self.production_env()
        cover = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'cover'], env=env)
        square = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'social'], env=env)
        wide = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'social-wide'], env=env)
        for mode, svg in (('cover', cover), ('social', square), ('social-wide', wide)):
            self.assert_generated_paint_snapshot(svg, mode)

        def mutated(svg, change):
            root = ET.fromstring(svg)
            control = ET.tostring(root)
            change(root)
            result = ET.tostring(root)
            assert result != control, 'mutation changed nothing'
            return result

        def circles(root):
            return [node for node in root.iter() if node.tag.endswith('}circle')]

        def ring_drawings(scope):
            """The ring pairs of a scope, one pair set per drawing, by
            structure: circles grouped by their parent (the base logo and
            each masked redraw are separate drawings), within each parent
            grouped by center and ordered outer (wider) then inner.
            Strokes and widths are read from the file, never named here."""
            parent = {child: node for node in scope.iter() for child in node}
            by_parent = {}
            for circle in scope.iter():
                if circle.tag.endswith('}circle'):
                    by_parent.setdefault(parent[circle], []).append(circle)
            drawings = []
            for pair_circles in by_parent.values():
                by_center = {}
                for circle in pair_circles:
                    by_center.setdefault(circle.get('cx'), []).append(circle)
                assert len(by_center) == 2, by_center.keys()
                pairs = {}
                for center, pair in by_center.items():
                    pair.sort(key=lambda c: float(c.get('stroke-width')),
                              reverse=True)
                    assert len(pair) == 2, (center, pair)
                    pairs[center] = pair
                drawings.append(pairs)
            assert drawings
            return drawings

        def swap_ring_outlines(root):
            for pairs in ring_drawings(root):
                centers = sorted(pairs, key=float)
                outer = [pairs[center][0].get('stroke') for center in centers]
                for center, stroke in zip(centers, reversed(outer)):
                    pairs[center][0].set('stroke', stroke)

        def swap_rings(root):
            for pairs in ring_drawings(root):
                centers = sorted(pairs, key=float)
                strokes = {center: [c.get('stroke') for c in pairs[center]]
                           for center in centers}
                for center, other in zip(centers, reversed(centers)):
                    for circle, stroke in zip(pairs[center], strokes[other]):
                        circle.set('stroke', stroke)

        def recolor_title_outline(root):
            # The replacement is the current outer ring stroke, taken
            # from the first pair of the first drawing.
            pairs = ring_drawings(root)[0]
            new_color = pairs[sorted(pairs, key=float)[0]][0].get('stroke')
            for group in root.iter():
                if group.tag.endswith('}g') and group.get('stroke') is not None:
                    group.set('stroke', new_color)

        def fill_zbale_text(root):
            # The replacement is the current field color of the file.
            field = next(node for node in root if node.tag.endswith('}rect'))
            root.find('.//{*}text[@font-family="Untitled1"]').set(
                'fill', field.get('fill'))

        def stroke_english_text(root):
            pairs = ring_drawings(root)[0]
            new_color = pairs[sorted(pairs, key=float)[0]][0].get('stroke')
            groups = [child for child in root if child.tag.endswith('}g')]
            groups[1].find('.//{*}text').set('stroke', new_color)

        def swap_credits_fills(root):
            groups = [child for child in root if child.tag.endswith('}g')]
            by, author, _ = groups[2].findall('.//{*}text')
            by.set('fill', author.get('fill'))
            del author.attrib['fill']

        def fill_wide_tspan(root):
            field = next(node for node in root if node.tag.endswith('}rect'))
            root.find('.//{*}tspan').set('fill', field.get('fill'))

        def blue_plus_blue(root):
            region = next(node for node in root.iter()
                          if node.tag.endswith('}g') and node.get('mask'))
            pairs = ring_drawings(region)[0]
            centers = sorted(pairs, key=float)
            strokes = [c.get('stroke') for c in pairs[centers[1]]]
            for circle, stroke in zip(pairs[centers[0]], strokes):
                circle.set('stroke', stroke)

        def fill_one_circle(root):
            field = next(node for node in root if node.tag.endswith('}rect'))
            circles(root)[0].set('fill', field.get('fill'))

        def filter_wide_logo(root):
            groups = [child for child in root if child.tag.endswith('}g')]
            groups[0].set('filter', 'grayscale(1)')

        def filter_square_title_text(root):
            root.find('.//{*}text[@font-family="Untitled1"]').set(
                'filter', 'invert(1)')

        def decorate_square_title_text(root):
            root.find('.//{*}text[@font-family="Untitled1"]').set(
                'text-decoration', 'line-through')

        def widen_square_title_group(root):
            pairs = ring_drawings(root)[0]
            width = pairs[sorted(pairs, key=float)[0]][0].get('stroke-width')
            for group in root.iter():
                if group.tag.endswith('}g') and any(
                        child.tag.endswith('}text') for child in group):
                    group.set('stroke-width', width)
                    return

        built = []
        for name, svg, mode, change in (
                ('cover ring outlines', cover, 'cover', swap_ring_outlines),
                ('wide ring outlines', wide, 'social-wide', swap_ring_outlines),
                ('wide rings', wide, 'social-wide', swap_rings),
                ('cover title outline', cover, 'cover', recolor_title_outline),
                ('cover Zbalermorna text fill', cover, 'cover', fill_zbale_text),
                ('square Zbalermorna text fill', square, 'social', fill_zbale_text),
                ('cover English text stroke', cover, 'cover', stroke_english_text),
                ('credits by/author fill swap', cover, 'cover', swap_credits_fills),
                ('wide tspan fill', wide, 'social-wide', fill_wide_tspan),
                ('wide masked region blue+blue', wide, 'social-wide', blue_plus_blue),
                ('wide circle fill', wide, 'social-wide', fill_one_circle),
                ('wide logo filter', wide, 'social-wide', filter_wide_logo),
                ('square title text filter', square, 'social', filter_square_title_text),
                ('square title text decoration', square, 'social', decorate_square_title_text),
                ('square title group stroke-width', square, 'social', widen_square_title_group)):
            # Build and verify every mutated SVG first: a failing selector
            # or an unchanged input must fail this test here, not count as
            # a rejection inside assertRaises below.
            built.append((name, mutated(svg, change), mode))
        self.assertEqual(len(built), 15)
        for name, changed_svg, mode in built:
            with self.subTest(name=name):
                with self.assertRaises(AssertionError):
                    self.assert_generated_paint_snapshot(changed_svg, mode)

    def test_shell_check_accepts_other_branding(self):
        # A different TITLE and an empty SUBTITL are legitimate branding:
        # after the documented README refresh, the shell check must pass.
        # Its title outline count and width follow the title, so the check
        # must not pin them (both titles below changed them before).
        with tempfile.TemporaryDirectory(prefix='cll-branding-env-') as temporary:
            scratch = Path(temporary) / 'repo'
            for name in ('assets/css', 'assets/fonts/linux-libertine',
                         'assets/fonts/drakono', 'assets/media', 'epub', 'scripts'):
                shutil.copytree(SOURCE / name, scratch / name)
            original_lines = (SOURCE / '.env').read_text(encoding='utf-8').splitlines()
            for title in ('The Modern Lojban Language',
                          'The Contemporary Lojban Handbook'):
                with self.subTest(title=title):
                    lines = []
                    for line in original_lines:
                        key = line.partition('=')[0]
                        if key == 'TITLE':
                            line = f'TITLE={title}'
                        elif key == 'SUBTITL':
                            line = 'SUBTITL=""'
                        lines.append(line)
                    if not any(line.startswith('SUBTITL=') for line in lines):
                        lines.append('SUBTITL=""')
                    dotenv = scratch / '.env'
                    dotenv.write_text('\n'.join(lines) + '\n', encoding='utf-8')
                    env = self.production_env(dotenv=dotenv)
                    env['FONTCONFIG_FILE'] = str(scratch / 'epub/cover-fonts.conf')
                    readme = subprocess.check_output(
                        ['ruby', scratch / 'scripts/epub_branding.rb', 'readme-cover'],
                        env=env)
                    (scratch / 'assets/media/readme-cover.svg').write_bytes(readme)
                    result = subprocess.run(
                        ['bash', 'scripts/check-edition-branding.sh'],
                        cwd=scratch, text=True, capture_output=True)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def readme_ring_paths(self, root):
        """The outlined logo ring paths, by structure: stroked paths that
        are not the English title outlines (by the module's structural
        identification), grouped in document order. No width or color is
        named here."""
        outlines = {id(node) for node in branding_paint._readme_outline_paths(root)}
        return [node for node in root.iter()
                if node.tag.endswith('}path') and node.get('stroke') is not None
                and id(node) not in outlines]

    def test_readme_cover_rejects_thin_border_recolor(self):
        committed_svg = (SOURCE / 'assets/media/readme-cover.svg').read_bytes()
        # The first ring pair (the paths sharing one path data, at the
        # outer and inner widths, redraws included): recolor every outer
        # stroke to the inner stroke of its own pair. The 432x600 pixel
        # comparison alone passes this; the paint comparison must reject
        # it.
        root = ET.fromstring(committed_svg)
        control = ET.tostring(root)
        rings = self.readme_ring_paths(root)
        first_data = rings[0].get('d')
        pair = [node for node in rings if node.get('d') == first_data]
        widths = sorted({float(n.get('stroke-width')) for n in pair},
                        reverse=True)
        self.assertEqual(len(widths), 2)
        inner_stroke = next(n.get('stroke') for n in pair
                            if float(n.get('stroke-width')) == widths[1])
        for node in pair:
            if float(node.get('stroke-width')) == widths[0]:
                node.set('stroke', inner_stroke)
        recolored = ET.tostring(root)
        self.assertNotEqual(recolored, control)
        with self.assertRaises(AssertionError):
            self.assert_readme_cover_matches(recolored, self.production_env())

    def test_readme_cover_rejects_filter_and_outline_opacity(self):
        committed_svg = (SOURCE / 'assets/media/readme-cover.svg').read_bytes()
        for name, change in (
                ('filter on a ring border',
                 lambda root: self.readme_ring_paths(root)[0].set(
                     'filter', 'grayscale(1)')),
                ('opacity on a title outline',
                 lambda root: branding_paint._readme_outline_paths(root)[0].set(
                     'opacity', '0.95'))):
            with self.subTest(name=name):
                root = ET.fromstring(committed_svg)
                control = ET.tostring(root)
                change(root)
                mutated = ET.tostring(root)
                self.assertNotEqual(mutated, control)
                with self.assertRaises(AssertionError):
                    self.assert_readme_cover_matches(
                        mutated, self.production_env())

    def test_design_change_needs_only_data_refresh(self):
        # A deliberate design change to both ring outer widths (each
        # widened by one, derived from the current file): with the
        # snapshot refreshed from the changed drawing (the documented
        # one-liner) and the README regenerated from it, the comparisons
        # pass with no code change. Before the refresh, the changed
        # drawing fails against the committed snapshot.
        env = self.production_env()
        cover = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'cover'], env=env)
        root = ET.fromstring(cover)
        control = ET.tostring(root)
        by_center = {}
        for circle in root.iter():
            if circle.tag.endswith('}circle'):
                by_center.setdefault(circle.get('cx'), []).append(circle)
        new_width = None
        for pair in by_center.values():
            pair.sort(key=lambda c: float(c.get('stroke-width')), reverse=True)
            new_width = '%g' % (float(pair[0].get('stroke-width')) + 1)
            pair[0].set('stroke-width', new_width)
        changed_cover = ET.tostring(root)
        self.assertNotEqual(changed_cover, control)
        expected = branding_paint.load_snapshot(self.SNAPSHOT)['cover']
        with self.assertRaises(AssertionError):
            branding_paint.check_generated(changed_cover, 'cover', expected)
        refreshed = branding_paint.generated_entries(changed_cover, 'cover')
        branding_paint.check_generated(changed_cover, 'cover', refreshed)

        def widen(data):
            document = ET.fromstring(data)
            outer = max(float(node.get('stroke-width'))
                        for node in self.readme_ring_paths(document))
            for node in self.readme_ring_paths(document):
                if float(node.get('stroke-width')) == outer:
                    node.set('stroke-width', '%g' % (outer + 1))
            return ET.tostring(document)

        committed = (SOURCE / 'assets/media/readme-cover.svg').read_bytes()
        fresh = subprocess.check_output(
            ['ruby', SOURCE / 'scripts/epub_branding.rb', 'readme-cover'], env=env)
        self.assertEqual(new_width, '%g' % (
            max(float(n.get('stroke-width'))
                for n in self.readme_ring_paths(ET.fromstring(committed))) + 1))
        branding_paint.check_readme(widen(committed), widen(fresh))

    def test_readme_cover_rejects_stroke_width_change(self):
        committed_svg = (SOURCE / 'assets/media/readme-cover.svg').read_bytes()
        # The first ring path, narrowed by one from its current width.
        # The path must stay in the element-by-element comparison at its
        # real width.
        root = ET.fromstring(committed_svg)
        control = ET.tostring(root)
        first = self.readme_ring_paths(root)[0]
        first.set('stroke-width', '%g' % (float(first.get('stroke-width')) - 1))
        narrowed = ET.tostring(root)
        self.assertNotEqual(narrowed, control)
        with self.assertRaises(AssertionError):
            self.assert_readme_cover_matches(narrowed, self.production_env())

    def test_readme_cover_rejects_stale_branding_and_accepts_refresh(self):
        original_lines = (SOURCE / '.env').read_text(encoding='utf-8').splitlines()

        def write_dotenv(path, **updates):
            path.write_text('\n'.join(
                f'{name}={updates[name]}' if (name := line.partition('=')[0]) in updates else line
                for line in original_lines
            ) + '\n', encoding='utf-8')

        with tempfile.TemporaryDirectory(prefix='cll-readme-branding-') as temporary:
            baseline_values = {'TITLE': 'The Baseline Lojban Language',
                               'REVISER': 'the baseline editors'}
            baseline_dotenv = Path(temporary) / 'baseline.env'
            write_dotenv(baseline_dotenv, **baseline_values)
            baseline_svg = subprocess.check_output(
                ['ruby', SOURCE / 'scripts/epub_branding.rb', 'readme-cover'],
                env=self.production_env(dotenv=baseline_dotenv),
            )
            for key, new_value in (('TITLE', 'The Modern Lojban Language'),
                                   ('REVISER', 'the CLL editors')):
                with self.subTest(key=key):
                    dotenv = Path(temporary) / f'{key}.env'
                    write_dotenv(dotenv, **{**baseline_values, key: new_value})
                    env = self.production_env(dotenv=dotenv)
                    with self.assertRaises(AssertionError):
                        self.assert_readme_cover_matches(baseline_svg, env)
                    refreshed_svg = subprocess.check_output(
                        ['ruby', SOURCE / 'scripts/epub_branding.rb', 'readme-cover'], env=env)
                    self.assert_readme_cover_matches(refreshed_svg, env)

    def test_multiple_logos_use_unique_mask_ids(self):
        from PIL import ImageChops

        env = self.production_env()
        svg = subprocess.check_output(
            ['ruby', '-r', str(SOURCE / 'scripts/epub_branding.rb'), '-e',
             'body = %(<rect width="800" height="400" fill="#{LOWER_BACKGROUND}"/>) + '
             'logo(200, 200, 1, LOWER_BACKGROUND) + logo(600, 200, 1, LOWER_BACKGROUND); '
             'puts svg_document(800, 400, "", body)'],
            env=env,
        )
        root = ET.fromstring(svg)
        ids = [node.get('id') for node in root.iter() if node.get('id') is not None]
        self.assertEqual(len(ids), 6, ids)
        self.assertEqual(len(ids), len(set(ids)), ids)
        image = self.render_png(svg, env, 800, 400)
        left_half = image.crop((0, 0, 400, 400))
        right_half = image.crop((400, 0, 800, 400))
        self.assertIsNotNone(self.ink_bounds(left_half).getbbox())
        self.assertIsNone(ImageChops.difference(left_half, right_half).getbbox())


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
            [self.destination / 'bin/python', '-B', '-E', '-s', SOURCE / 'scripts/epub_fonts.py',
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
                [Path(directory) / 'bin/python', '-B', '-E', '-s', SOURCE / 'scripts/epub_fonts.py',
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

    def check_hidden_glossary_links(self, archive):
        import tinycss2

        from epub_css import selector_text

        def hiding_selectors(rules):
            for rule in rules:
                if rule.type not in ('qualified-rule', 'at-rule') or rule.content is None:
                    continue
                nested = tinycss2.parse_blocks_contents(rule.content, skip_whitespace=True, skip_comments=True)
                if rule.type == 'qualified-rule' and any(
                    item.type == 'declaration' and (item.lower_name, selector_text(item.value).lower()) in {
                        ('display', 'none'), ('visibility', 'hidden'), ('visibility', 'collapse'),
                        ('content-visibility', 'hidden'),
                    } for item in nested
                ):
                    # A comma inside a function is part of the selector.
                    selector = []
                    for token in rule.prelude:
                        if token.type == 'literal' and token.value == ',':
                            yield selector_text(selector)
                            selector = []
                        else:
                            selector.append(token)
                    yield selector_text(selector)
                yield from hiding_selectors(nested)

        hidden_css = set()
        for member in archive.namelist():
            if member.endswith('.css'):
                rules = tinycss2.parse_stylesheet(archive.read(member).decode(), skip_whitespace=True)
                hidden_css.update(hiding_selectors(rules))

        # Breaks, rules and empty definitions cannot contain word links.
        # The release separator is a literal glyph, hidden only in print.
        non_containers = {
            'br.example-break', 'br.table-break', 'div.index dd:empty',
            '.article > .titlepage hr', '.book > .titlepage hr', '.book > .titlepage .release-separator',
        }
        # Semantic HTML exclusions are independent of publication CSS.
        intrinsic = {'[hidden]', '[aria-hidden="true"]', '[inert]', 'template', 'dialog:not([open])'}
        exclusions = subprocess.check_output(
            ['ruby', '-r', str(SOURCE / 'scripts/epub_glossary.rb'), '-e',
             'puts EpubGlossary::HIDDEN_CONTAINERS'], text=True,
        ).strip().split(', ')
        self.assertEqual(hidden_css - non_containers, set(exclusions) - intrinsic,
                         'Review CSS hiding rules and glossary-link exclusions together')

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
        self.assertFalse(any(name.startswith('assets/fonts/drakono/') for name in archive.namelist()))
        identifier = package.find(f'{{*}}metadata/{{*}}identifier[@id="{package.get("unique-identifier")}"]')
        self.assertEqual(identifier.text, 'urn:uuid:b3a48812-3799-4068-aa0c-794b61a9f218')

    def test_reader_assets_survive_and_renderer_sources_do_not(self):
        from fontTools.ttLib import TTFont
        from epub_fonts import CJK_FONTS, CRISA, process as process_fonts

        with tempfile.TemporaryDirectory(prefix='cll-epub-') as temporary:
            root = Path(temporary)
            for relative in (
                '.env', 'scripts/build_epub.sh', 'scripts/safe-rm-tree.sh',
                'scripts/epub_branding.rb',
                'scripts/epub_pages.rb', 'scripts/epub_glossary.rb', 'scripts/epub_diagrams.rb',
                'scripts/glossary_definition.rb', 'scripts/inline_math.rb',
                'scripts/util.rb', 'scripts/epub_css.py', 'scripts/epub_fonts.py',
                'scripts/epub-font-requirements.txt',
                'scripts/install-epub-font-tools.sh',
                'epub/mimetype', 'epub/META-INF/container.xml',
                'epub/content.opf.s1', 'epub/content.opf.s2',
                'epub/content.opf.s3', 'epub/cover.html',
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
            cover_font = root / 'assets/fonts/drakono/unicode-drakono.otf'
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
<a class="xref" href="chapter.html#valsi-bridi">bridi</a>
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
<div class="informalequation">
<math xmlns="http://www.w3.org/1998/Math/MathML" display="block"><mrow>
<mi>x</mi><mo>&#x2062;</mo><mi>x</mi><mo>=</mo><mn>0</mn><mo>, then </mo><mi>y</mi><mo>=</mo><mfrac><mn>1</mn><mn>2</mn></mfrac>
</mrow></math>
</div>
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
<div class="glossdiv" id="glossary-c">
<dl><dt id="valsi-cadzu">cadzu</dt><dd class="glossdef"><p>walks</p></dd></dl>
</div>
<div class="glossdiv" id="glossary-k">
<dl><dt id="valsi-klama">klama</dt><dd class="glossdef">
<p><span class="math-keep"><span class="math-nobreak"><math xmlns="http://www.w3.org/1998/Math/MathML"><mi>x</mi></math></span>-way</span> comes/goes</p>
<p><em lang="jbo">mi klama</em> — I go.<img src="assets/media/chapter-2-diagram.svg.png" alt="Example diagram"/></p></dd>
<dt id="valsi-zasti">zasti</dt><dd class="glossdef"><p>exists</p></dd></dl>
</div>
<p><a class="glossterm" href="#valsi-klama">klama</a></p>
</section></body></html>
''')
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
<li><a href="chapter.html">Chapter <math xmlns="http://www.w3.org/1998/Math/MathML"><mfrac><mrow><mi>x</mi><mo>&#x2061;</mo><mi>y</mi></mrow><mn>2</mn></mfrac></math></a></li>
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

            config.write_text(original_config.replace('../assets/fonts/drakono',
                                                       '../build/epub-xhtml/assets/fonts/drakono'))
            result = package('--cover')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('The EPUB cover expected Untitled1 Regular', result.stdout)
            self.assertFalse((build / 'epub-cover.png').exists())
            config.write_text(original_config)

            cover_font.unlink()
            result = package('--cover')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(f'The EPUB cover needs the bundled font {cover_font}.', result.stdout)
            self.assertFalse((build / 'epub-cover.png').exists())
            shutil.copy2(SOURCE / 'assets/fonts/drakono/unicode-drakono.otf', cover_font)

            result = package('--cover')
            self.assertEqual(result.returncode, 0, result.stdout)
            tool_stamp = build / 'epub-font-tools/.installed'
            self.assertFalse(tool_stamp.exists())
            result = package()
            self.assertEqual(result.returncode, 0, result.stdout)
            prepared_at = tool_stamp.stat().st_mtime_ns
            with zipfile.ZipFile(build / 'cll.epub') as archive:
                self.check_stylesheets(archive)
                self.check_hidden_glossary_links(archive)
                self.assertEqual(archive.read('extra.css').decode(),
                                 '\n.fixture.extra { content: "/*string*/"; '
                                 'background-image: url(resource/*url*/.png); --swatch: red blue; }\n')
                chapter_bytes = archive.read('chapter.html')
                chapter = ET.fromstring(chapter_bytes)
                self.assertEqual(len(chapter.findall('.//{*}ul')), 2)
                equation = chapter.find('.//{*}div[@class="informalequation"]')
                math, = equation.findall('.//{*}math')
                styles = math.findall('./{*}mtable/{*}mtr/{*}mtd/{*}mstyle')
                self.assertEqual([style.get('displaystyle') for style in styles], ['true', 'true'])
                self.assertEqual(styles[0].find('./{*}mrow/{*}mspace').get('depth'), '0.65em')
                self.assertIsNotNone(styles[1].find('./{*}mrow/{*}mfrac'))
                row = styles[0].find('./{*}mrow')
                padding = row.find('./{*}mpadded')
                self.assertEqual(padding.attrib, {'width': '0'})
                times, = padding
                equals = row.find('./{*}mo')
                self.assertEqual(times.text, '\u2062')
                self.assertEqual(times.attrib, {'lspace': '0', 'rspace': '0'})
                self.assertEqual(equals.attrib, {})
                self.assertEqual(chapter.findtext('.//{*}title'), 'Chapter')
                self.assertEqual(chapter.findtext('.//{*}style'),
                                 ' .fixture { content: "/*embedded literal*/"; }')
                self.assertEqual(chapter.find('.//{*}p[@{http://www.w3.org/XML/1998/namespace}lang="zh"]').get('class'),
                                 'fixture lang-zh')
                final_css = archive.read('final.css').decode()
                self.assertIn('p.lang-zh,\nem.lang-zh,\nspan.lang-zh', final_css)
                self.assertIn('div.equation,\ndiv.informalequation {\n  overflow-x: auto;\n}', final_css)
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
                padding = toc.find('.//{*}mfrac/{*}mpadded/{*}mrow/{*}mpadded')
                self.assertEqual(padding.attrib, {'width': '0'})
                application, = padding
                self.assertEqual(application.text, '\u2061')
                self.assertEqual(application.attrib, {'lspace': '0', 'rspace': '0'})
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

            result = package()
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertEqual(tool_stamp.stat().st_mtime_ns, prepared_at)
            self.assertEqual(list(build.glob('*.epub')), [build / 'cll.epub'])

            # The table and ruby ePub files (issue #443) each pack their own
            # pages into their own folder and file, with their own
            # identifier and the title of the main file.
            texts = {'cll.epub': 'Reader text.', 'cll-tables.epub': 'Table text.',
                     'cll-ruby.epub': 'Ruby text.'}
            for edition in ('tables', 'ruby'):
                shutil.copytree(xhtml, build / f'epub-{edition}-xhtml')
                (build / f'epub-{edition}-xhtml/chapter.html').write_text(
                    (xhtml / 'chapter.html').read_text().replace('Reader text.', texts[f'cll-{edition}.epub']))
                result = package(f'--{edition}')
                self.assertEqual(result.returncode, 0, result.stdout)
            self.assertEqual(sorted(build.glob('*.epub')),
                             [build / 'cll-ruby.epub', build / 'cll-tables.epub', build / 'cll.epub'])
            titles = {}
            for name, identifier in (('cll.epub', 'urn:uuid:b3a48812-3799-4068-aa0c-794b61a9f218'),
                                     ('cll-tables.epub', 'urn:uuid:c5f46350-8be8-433e-91df-7251ad631160'),
                                     ('cll-ruby.epub', 'urn:uuid:72ea353d-5b89-40c5-9e99-848f00267d48')):
                with zipfile.ZipFile(build / name) as archive:
                    opf = ET.fromstring(archive.read('content.opf'))
                    found = opf.find(f'{{*}}metadata/{{*}}identifier[@id="{opf.get("unique-identifier")}"]')
                    self.assertEqual(found.text, identifier, name)
                    titles[name] = opf.findtext('{*}metadata/{*}title')
                    chapter = archive.read('chapter.html').decode()
                    for other, text in texts.items():
                        (self.assertIn if other == name else self.assertNotIn)(text, chapter)
            self.assertTrue(titles['cll.epub'])
            self.assertEqual(titles['cll-tables.epub'], titles['cll.epub'])
            self.assertEqual(titles['cll-ruby.epub'], titles['cll.epub'])
            for edition in ('tables', 'ruby'):
                self.assertTrue((build / f'epub-{edition}/content.opf').is_file())
            (build / 'cll-tables.epub').unlink()
            (build / 'cll-ruby.epub').unlink()
            safe_rmtree(build / 'epub-tables-xhtml', root)
            safe_rmtree(build / 'epub-tables', root)
            safe_rmtree(build / 'epub-ruby-xhtml', root)
            safe_rmtree(build / 'epub-ruby', root)
            with zipfile.ZipFile(build / 'cll.epub') as archive:
                self.assertNotIn('word-notes.xhtml', archive.namelist())
                self.assertFalse(any(name.endswith('words-data.js') for name in archive.namelist()))
                chapter = ET.fromstring(archive.read('chapter.html'))
                epub_type = '{http://www.idpf.org/2007/ops}type'
                refs = [link for link in chapter.findall('.//{*}a') if link.get(epub_type) == 'noteref']
                self.assertEqual([link.get('href') for link in refs], ['glossary.html#def-valsi-klama'] * 2)
                for ident in ('hidden-duplicate', 'hidden-only', 'hidden-attribute', 'aria-hidden',
                              'hidden-button', 'hidden-index', 'hidden-display', 'hidden-visibility',
                              'hidden-content', 'inert-link', 'template-link', 'dialog-link'):
                    with self.subTest(hidden=ident):
                        self.assertIsNotNone(chapter.find(f'.//{{*}}span[@id="{ident}"]'))
                self.assertIsNotNone(chapter.find('.//{*}a[@href="glossary.html#valsi-klama"]'))
                glossary = ET.fromstring(archive.read('glossary.html'))
                self.assertIsNotNone(glossary.find('.//{*}a[@href="#def-valsi-klama"]'))
                lists = glossary.findall('.//{*}ul[@class="dl epub-glossary-entries"]')
                self.assertEqual(len(lists), 1)
                self.assertEqual([row[0].get('id') for row in lists[0]],
                                 ['valsi-cadzu', 'valsi-klama', 'valsi-zasti'])
                self.assertIsNotNone(lists[0].find('./{*}li[@id="glossary-k"]/{*}div[@id="valsi-klama"]'))
                self.assertIsNotNone(glossary.find('.//{*}div[@id="glossary-c"]'))
                targets = [node for node in glossary.iter() if node.get(epub_type) == 'footnote']
                self.assertEqual([n.get('id') for n in targets], ['def-valsi-cadzu', 'def-valsi-klama'])
                entry = glossary.find('.//{*}div[@id="valsi-zasti"]/..')
                self.assertEqual(entry.get('class'), 'glossary-entry')
                term, unlinked = entry
                self.assertEqual(term.get('class'), 'dt')
                self.assertEqual(unlinked.get('class'), 'glossdef')
                self.assertEqual(unlinked.findtext('{*}p'), 'exists')
                definition = targets[1]
                self.assertEqual(definition.tag.split('}')[-1], 'div')
                self.assertIsNone(definition.get('class'))
                definition_id = definition.get('id')
                neutral_row = glossary.find(f'.//{{*}}div[@id="{definition_id}"]/..')
                self.assertEqual(neutral_row.get('class'), 'glossdef')
                self.assertIsNone(definition.get('style'))
                self.assertEqual([''.join(p.itertext()).strip() for p in definition],
                                 ['x-way comes/goes', 'mi klama — I go.'])
                diagram = definition.find('.//{*}img')
                self.assertIn('epub-ink-diagram', diagram.get('class', '').split())
                for declaration in ('max-width: 60%', 'max-height: 350px', 'box-sizing: border-box',
                                    'padding: 0.2em', 'background-color: #fff',
                                    'background-image: linear-gradient(#fff, #fff)', 'mix-blend-mode: normal'):
                    self.assertIn(declaration, diagram.get('style', ''))
                for paragraph in definition:
                    self.assertIn('overflow-wrap: anywhere', paragraph.get('style', ''))
                    self.assertIn('text-indent: 0', paragraph.get('style', ''))
                    self.assertIn('text-align: left; text-align-last: left', paragraph.get('style', ''))
                self.assertEqual(unlinked.find('{*}p').get('style'), definition[0].get('style'))
                box = definition.find('.//{*}span[@class="math-nobreak"]')
                self.assertIn('display: inline-block', box.get('style', ''))
                self.assertEqual(box.tail, '-way')
                self.assertIn('white-space: nowrap',
                              definition.find('.//{*}span[@class="math-keep"]').get('style', ''))
                manifest = ET.fromstring(archive.read('content.opf'))
                self.assertEqual(manifest.find('.//{*}item[@href="glossary.html"]').get('properties'), 'mathml')
                self.assertTrue(all(item.get('linear') != 'no' for item in manifest.findall('{*}spine/{*}itemref')))

            chapter_source = xhtml / 'chapter.html'
            original_chapter = chapter_source.read_text()
            chapter_source.write_text(original_chapter.replace('glossary.html#valsi-klama', 'glossary.html#valsi-missing'))
            result = package()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('no glossary definition for glossary.html#valsi-missing', result.stdout)
            chapter_source.write_text(original_chapter)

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
