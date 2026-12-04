#!/usr/bin/env python3
"""Check the column marks in comparisons made with the book's gloss renderer."""
import argparse
import importlib.util
from pathlib import Path


def load(path):
    spec = importlib.util.spec_from_file_location('docbook_diff', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def row_pairs(current, old, new, old_block, new_block):
    old_row, new_row = old_block.el, new_block.el
    if old_block.tag == new_block.tag == 'gloss':
        old_lojban = current.parallel_row(old, old_row)
        new_lojban = current.parallel_row(new, new_row)
        if old_lojban is None or new_lojban is None:
            return []
    elif old_block.tag == new_block.tag == 'jbo':
        old_lojban, new_lojban = old_row, new_row
    else:
        return []
    return [(i, j) for i, j in current.lojban_column_pairs(
        old.row_keys[old_lojban], new.row_keys[new_lojban])
        if i < len(old.row_keys[old_row]) and j < len(new.row_keys[new_row])]


def audit(current, implementation, repo, old_ref, new_ref):
    old_source, new_source = (implementation.Source(ref, repo) for ref in (old_ref, new_ref))
    old_files = implementation.read_chapters(old_source, new_source)
    new_files = implementation.read_chapters(new_source, old_source)
    for _, root in old_files:
        implementation.normalize_legacy_places(root)
    renderer = new_source.read('scripts/gloss-cells.rb')
    implementation.pack_gloss_cells(old_files, renderer)
    implementation.pack_gloss_cells(new_files, renderer)
    old, new = implementation.Book(old_files), implementation.Book(new_files)
    rep = implementation.finalize(old, new)
    implementation.align(old, new)
    differ = implementation.Differ(old, new, rep)
    differ.split_low_similarity()
    differ.plan_moves()
    checks = []
    mixed_groups = set()
    old_blocks = {block.el: block for block in old.blocks}
    new_blocks = {block.el: block for block in new.blocks}
    for before in old.blocks:
        after = before.partner
        if (after is None or before.el not in old.row_keys or after.el not in new.row_keys):
            continue
        if before.tag == after.tag == 'gloss':
            old_lojban = old_blocks.get(current.parallel_row(old, before.el))
            new_lojban = new_blocks.get(current.parallel_row(new, after.el))
            if ((old_lojban is not None or new_lojban is not None)
                    and (old_lojban is None or new_lojban is None or old_lojban.partner is not new_lojban)):
                mixed_groups.add(new.parent[after.el])
        for i, j in row_pairs(current, old, new, before, after):
            old_key, new_key = old.row_keys[before.el][i], new.row_keys[after.el][j]
            if old_key[0] == new_key[0]:
                checks.append((after, i, j, after.el[j], old_key, new_key))
    differ.annotate_new()
    differ.insert_old()
    differ.require_complete()

    errors = {'jbo': 0, 'gloss': 0}
    same_text_new_meaning = 0
    for block, i, j, cell, old_key, new_key in checks:
        flags = {el.get('revisionflag') for el in cell.iter()} | {block.el.get('revisionflag')}
        if not (flags & {'added', 'deleted', 'changed'}):
            continue
        if old_key != new_key:
            same_text_new_meaning += 1
            continue
        errors[block.tag] += 1
        ancestor = block.el
        while ancestor is not None and not ancestor.get(implementation.XML_ID):
            ancestor = new.parent.get(ancestor)
        example = ancestor.get(implementation.XML_ID) if ancestor is not None else '-'
        print(f'  {block.file} {example} {block.tag} {i + 1}->{j + 1}: {new_key[0]!r}')
    print(f'{old_ref}: {len(checks)} identical-text pairs checked; '
          f'{errors["jbo"]} Lojban and {errors["gloss"]} gloss violations; '
          f'{same_text_new_meaning} marked semantic changes with the same plain text; '
          f'{len(mixed_groups)} groups pair glosses without paired Lojban rows')
    return sum(errors.values()) + len(mixed_groups)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', type=Path, required=True, help='CLL book repository')
    parser.add_argument('--implementation', type=Path, help='Comparison script to audit')
    parser.add_argument('new', help='New book revision with scripts/gloss-cells.rb')
    parser.add_argument('old', nargs='*', default=[
        'v1.1-2016-08-26-html', 'baseline/uncll-1.2.16', 'edition/1.3.7'])
    args = parser.parse_args()
    current = load(Path(__file__).with_name('docbook-diff.py'))
    implementation = load(args.implementation) if args.implementation else current
    failures = sum(audit(current, implementation, args.repo.resolve(), old, args.new)
                   for old in args.old)
    return int(failures > 0)


if __name__ == '__main__':
    raise SystemExit(main())
