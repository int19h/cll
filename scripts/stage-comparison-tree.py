#!/usr/bin/env python3
"""Shared input-set resolver and selective source stager for local comparisons.

Modes:
  1. check-overlap: before clearing any output/build path, resolve every
     required input file and folder (including symlink targets) from the new
     tree, an optional old directory, and an optional host CLL_DIFF_TOOLS_DIR,
     and fail if any resolved input equals, lies inside, or contains a path
     scheduled to be cleared. Unrelated links outside the staged input set are
     ignored.
  2. stage: copy only comparison/inner-build inputs from --new-tree into
     --dest, dereferencing required links and skipping non-input/cyclic links
     with a one-line notice.
"""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True

STAGE_ROOTS = (
    '.env',
    'cll_build',
    'Gemfile',
    'Gemfile.lock',
    'package.json',
    'package-lock.json',
    'assets',
    'chapters',
    'dictionary',
    'dtd',
    'scripts',
    'xml',
)
QUIET_SKIP_TOP = {'.git', 'build', 'official', 'orig', 'epub', 'coverage'}
REQUIRED_SINGLE_FILES = {'.env', 'cll_build', 'scripts/Makefile', 'dictionary/all_words.xml'}
TOOLS_FILES = (
    'docbook-diff.py',
    'docbook-diff-gloss.rb',
    'docbook-diff.xsl',
    'docbook-diff-html5.xsl',
    'docbook-diff-style.xsl',
    'site-versions.sh',
    'versions.tsv',
)


def clean_git_env() -> dict:
    env = {
        k: v for k, v in os.environ.items()
        if k not in {
            'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_CONFIG',
            'GIT_CONFIG_PARAMETERS', 'GIT_CONFIG_COUNT',
            'GIT_OBJECT_DIRECTORY', 'GIT_DIR', 'GIT_WORK_TREE',
            'GIT_IMPLICIT_WORK_TREE', 'GIT_GRAFT_FILE', 'GIT_INDEX_FILE',
            'GIT_NO_REPLACE_OBJECTS', 'GIT_REPLACE_REF_BASE', 'GIT_PREFIX',
            'GIT_SHALLOW_FILE', 'GIT_COMMON_DIR',
        }
    }
    return env


def load_tracked_set(src_root: Path):
    if src_root.is_symlink() or (src_root / '.git').is_symlink() or not (src_root / '.git').exists():
        return None, None
    env = clean_git_env()
    src_abs = Path(os.path.abspath(src_root))
    src_expected = (src_abs.parent.resolve() / src_abs.name) if src_abs.name else src_abs.resolve()
    top_res = subprocess.run(
        ['git', '-C', str(src_root), 'rev-parse', '--show-toplevel'],
        env=env, capture_output=True, text=True,
    )
    if top_res.returncode != 0 or top_res.stdout.strip() != str(src_expected):
        return None, None
    ls_res = subprocess.run(
        ['git', '-C', str(src_root), 'ls-files', '-z'],
        env=env, capture_output=True,
    )
    if ls_res.returncode != 0:
        return None, None
    tracked_files = set()
    tracked_dirs = set()
    for raw in ls_res.stdout.split(b'\0'):
        if not raw:
            continue
        rel = raw.decode('utf-8', errors='surrogateescape')
        tracked_files.add(rel)
        parts = rel.split('/')
        for idx in range(1, len(parts)):
            tracked_dirs.add('/'.join(parts[:idx]))
    return tracked_files, tracked_dirs


def is_required_input(rel: str, tracked_files, tracked_dirs) -> bool:
    if rel in STAGE_ROOTS or rel in REQUIRED_SINGLE_FILES:
        return True
    parts = rel.split('/')
    if len(parts) == 2 and parts[0] == 'chapters' and parts[1].endswith('.xml'):
        return True
    if parts[0] in ('xml', 'dtd'):
        return True
    if tracked_files is not None:
        return rel in tracked_files or rel in tracked_dirs
    return True


def is_ancestor_or_same(candidate: Path, active_dirs: set) -> bool:
    return any(candidate == d or candidate in d.parents for d in active_dirs)


def collect_tree_inputs(src_root: Path, side_label: str) -> list[tuple[str, Path, bool]]:
    """Return (description, resolved_path, is_root) for every required input in src_root."""
    results: list[tuple[str, Path, bool]] = []
    root_real = src_root.resolve(strict=False)
    results.append((f"{side_label} root '{src_root}'", root_real, True))
    if not src_root.is_dir():
        return results

    tracked_files, tracked_dirs = load_tracked_set(src_root)

    def walk_entry(src: Path, rel: str, active_dirs: set) -> None:
        if rel == 'xml/docbook-xsl-1.78.1':
            return
        if src.is_symlink():
            if not is_required_input(rel, tracked_files, tracked_dirs):
                return
            target_real = src.resolve(strict=False)
            results.append((f"{side_label} input '{rel}' -> '{os.readlink(src)}'", target_real, False))
            try:
                st_exists = os.path.exists(src)
            except OSError:
                st_exists = False
            if not st_exists or not os.path.isdir(src):
                return
            if is_ancestor_or_same(target_real, active_dirs):
                return
            next_active = active_dirs | {target_real}
            for child in sorted(target_real.iterdir(), key=lambda p: p.name):
                walk_entry(child, f'{rel}/{child.name}', next_active)
            return

        if src.is_dir():
            real_dir = src.resolve(strict=False)
            results.append((f"{side_label} folder '{rel}'", real_dir, False))
            next_active = active_dirs | {real_dir}
            for child in sorted(src.iterdir(), key=lambda p: p.name):
                walk_entry(child, f'{rel}/{child.name}', next_active)
        elif src.is_file():
            results.append((f"{side_label} file '{rel}'", src.resolve(strict=False), False))

    for top_entry in sorted(src_root.iterdir(), key=lambda p: p.name):
        if top_entry.name not in STAGE_ROOTS:
            continue
        walk_entry(top_entry, top_entry.name, {root_real})

    return results


def paths_overlap(input_path: Path, clear_path: Path, is_new_or_checkout_root: bool) -> str | None:
    if input_path == clear_path:
        return 'is'
    if clear_path in input_path.parents:
        return 'contains'
    if input_path in clear_path.parents:
        if is_new_or_checkout_root:
            allowed_real = (input_path / 'build').resolve(strict=False)
            if allowed_real in clear_path.parents:
                return None
        return 'lies inside'
    return None


def cmd_check_overlap(args: argparse.Namespace) -> int:
    caller = args.caller
    clear_targets: list[tuple[str, Path]] = []
    for raw_c in args.clear:
        p = Path(raw_c)
        parent_real = p.parent.resolve(strict=False)
        # Keep lexical leaf if it is a symlink; also check resolved target if it exists.
        lexical_real = parent_real / p.name if p.name else parent_real
        clear_targets.append((raw_c, lexical_real))

    inputs: list[tuple[str, Path, bool]] = []
    if args.new_tree:
        inputs.extend(collect_tree_inputs(Path(args.new_tree), 'new comparison'))
    if args.old_tree:
        old_p = Path(args.old_tree)
        if old_p.exists() or old_p.is_symlink():
            for desc, rp, _is_root in collect_tree_inputs(old_p, 'old comparison'):
                # An output path must never lie anywhere inside an --only old directory.
                inputs.append((desc, rp, False))
    if args.tools_dir:
        td = Path(args.tools_dir)
        td_real = td.resolve(strict=False)
        inputs.append((f"CLL_DIFF_TOOLS_DIR '{td}'", td_real, False))
        if td.is_dir():
            for tf in TOOLS_FILES:
                cand = td / tf
                if cand.exists() or cand.is_symlink():
                    inputs.append((
                        f"CLL_DIFF_TOOLS_DIR file '{tf}'",
                        cand.resolve(strict=False),
                        False,
                    ))

    for raw_c, clear_real in clear_targets:
        for desc, in_real, is_root in inputs:
            rel_kind = paths_overlap(in_real, clear_real, is_root)
            if rel_kind is not None:
                print(
                    f"{caller}: refusing to clear '{raw_c}' ('{clear_real}'): "
                    f"it {rel_kind} {desc} ('{in_real}')",
                    file=sys.stderr,
                )
                return 1
    return 0


def cmd_stage(args: argparse.Namespace) -> int:
    src_root = Path(args.new_tree)
    dst_root = Path(args.dest)
    newlabel = args.label
    emit_notice = args.emit_notice == 'yes'
    caller = args.caller

    if dst_root.is_symlink():
        print(f'{caller}: staged source tree must not be a symbolic link: {dst_root}', file=sys.stderr)
        return 1

    tracked_files, tracked_dirs = load_tracked_set(src_root)
    skipped: list[str] = []

    def copy_entry(src: Path, dst: Path, rel: str, active_dirs: set) -> None:
        if rel == 'xml/docbook-xsl-1.78.1':
            return
        if src.is_symlink():
            raw_target = os.readlink(src)
            required = is_required_input(rel, tracked_files, tracked_dirs)
            try:
                os.stat(src)
            except OSError as exc:
                if required:
                    sys.exit(
                        f"{caller}: cannot stage broken symbolic link "
                        f"'{rel}' -> '{raw_target}' in {src_root}: {exc.strerror}"
                    )
                skipped.append(f'{rel} -> {raw_target}')
                return

            target_real = src.resolve()
            if os.path.isdir(src):
                if is_ancestor_or_same(target_real, active_dirs):
                    if rel in STAGE_ROOTS or (
                        rel.startswith('chapters/') and rel.count('/') == 1 and rel.endswith('.xml')
                    ):
                        sys.exit(
                            f"{caller}: cannot stage cyclic symbolic link "
                            f"'{rel}' -> '{raw_target}' in {src_root}"
                        )
                    skipped.append(f'{rel} -> {raw_target}')
                    return
                if not required:
                    skipped.append(f'{rel} -> {raw_target}')
                    return
                dst.mkdir(parents=True, exist_ok=True)
                next_active = active_dirs | {target_real}
                for child in sorted(target_real.iterdir(), key=lambda p: p.name):
                    copy_entry(child, dst / child.name, f'{rel}/{child.name}', next_active)
                return

            if not required:
                skipped.append(f'{rel} -> {raw_target}')
                return
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst, follow_symlinks=True)
            return

        if src.is_dir():
            real_dir = src.resolve()
            dst.mkdir(parents=True, exist_ok=True)
            next_active = active_dirs | {real_dir}
            for child in sorted(src.iterdir(), key=lambda p: p.name):
                copy_entry(child, dst / child.name, f'{rel}/{child.name}', next_active)
        elif src.is_file():
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst, follow_symlinks=True)

    src_real = src_root.resolve()
    for top_entry in sorted(src_root.iterdir(), key=lambda p: p.name):
        name = top_entry.name
        if name not in STAGE_ROOTS:
            if top_entry.is_symlink() and name not in QUIET_SKIP_TOP:
                skipped.append(f'{name} -> {os.readlink(top_entry)}')
            continue
        copy_entry(top_entry, dst_root / name, name, {src_real})

    if skipped and emit_notice:
        joined = ', '.join(skipped)
        print(f'==> [{newlabel}] skipping symbolic link(s) outside comparison inputs: {joined}')
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest='mode', required=True)

    ov = sub.add_parser('check-overlap')
    ov.add_argument('--caller', default='scripts/diff_official')
    ov.add_argument('--new-tree')
    ov.add_argument('--old-tree')
    ov.add_argument('--tools-dir')
    ov.add_argument('--clear', action='append', default=[])

    st = sub.add_parser('stage')
    st.add_argument('--caller', default='scripts/diff_official')
    st.add_argument('--new-tree', required=True)
    st.add_argument('--dest', required=True)
    st.add_argument('--label', required=True)
    st.add_argument('--emit-notice', choices=('yes', 'no'), default='yes')

    args = ap.parse_args()
    if args.mode == 'check-overlap':
        return cmd_check_overlap(args)
    return cmd_stage(args)


if __name__ == '__main__':
    sys.exit(main())
