#!/usr/bin/env python3
"""Negative and positive fixture tests for scripts/check-gfm.py."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().with_name("check-gfm.py")


def build_minimal_fixture(root: Path, chapter_body: str, inline_math: list[str]) -> Path:
    (root / "README.md").write_text(
        "# Test Book\n\n<a name=\"reading-key\"></a>\n\n## Reading this edition\n\nKey.\n",
        encoding="utf-8",
    )
    (root / "01.md").write_text(
        "<a name=\"chapter-test\"></a>\n\n"
        "# Chapter 1. Testing\n\n"
        "Test Book · [Contents](README.md) · [Reading key](README.md#reading-key)\n\n"
        f"{chapter_body}\n",
        encoding="utf-8",
    )
    (root / "21.md").write_text(
        "<a name=\"chapter-grammar\"></a>\n\n"
        "# Chapter 21. Grammar\n\n"
        "Test Book · [Contents](README.md) · [Reading key](README.md#reading-key)\n\n"
        "<a name=\"cll_bnf-0\"></a>\n\n"
        "| Name | Rules that refer to it |\n"
        "| --- | --- |\n"
        "| `text` | [0](#cll_bnf-0) |\n",
        encoding="utf-8",
    )
    manifest = {
        "alignments": [],
        "counts": {
            "01": {"examples": 0, "tables": 0, "sections": 0, "bridgeheads": 0},
            "21": {"examples": 0, "tables": 0, "sections": 0, "bridgeheads": 0},
        },
        "inline_math": inline_math,
        "files": [
            {"name": "README.md", "bytes": (root / "README.md").stat().st_size},
            {"name": "01.md", "bytes": (root / "01.md").stat().st_size},
            {"name": "21.md", "bytes": (root / "21.md").stat().st_size},
        ],
    }
    manifest_path = root / "manifest.json"
    manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
    return manifest_path


def run_check(chapter_body: str, inline_math: list[str]) -> subprocess.CompletedProcess[str]:
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        manifest_path = build_minimal_fixture(root, chapter_body, inline_math)
        return subprocess.run(
            [sys.executable, str(SCRIPT), str(root), str(manifest_path)],
            text=True,
            capture_output=True,
        )


class CheckGfmMathTests(unittest.TestCase):
    def test_valid_backtick_inline_and_display_math_pass(self):
        body = (
            "> “$`2 + 2`$” and $`35\\%`$ and $`\\mathrm{sum}(1,2,3) = 6`$ "
            "and $`300{,}000{,}000 = 3 \\times 10 \\mathbin{\\char94} 8`$.\n\n"
            "| word | math |\n"
            "| --- | --- |\n"
            "| `cu'a` | $`{\\vert}a{\\vert}`$ |\n\n"
            "```math\n"
            "(1000 \\ast L) - V\n"
            "```"
        )
        inline = [
            "$`2 + 2`$",
            "$`35\\%`$",
            "$`\\mathrm{sum}(1,2,3) = 6`$",
            "$`300{,}000{,}000 = 3 \\times 10 \\mathbin{\\char94} 8`$",
            "$`{\\vert}a{\\vert}`$",
        ]
        res = run_check(body, inline)
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        self.assertIn("check-gfm: 3 files OK", res.stdout)

    def test_rejects_plain_dollar_inline_math_delimiters(self):
        res = run_check("> “$2 + 2$” and $35\\%$", ["$2 + 2$", "$35\\%$"])
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("does not use GitHub $`...`$ delimiters", res.stdout)
        self.assertIn("bare '$' outside code or $`...`$ math", res.stdout)

    def test_rejects_disallowed_tex_command_operatorname(self):
        res = run_check("> $`\\operatorname{sum}(1,2,3) = 6`$", ["$`\\operatorname{sum}(1,2,3) = 6`$"])
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("TeX command '\\\\operatorname' is not in ALLOWED_TEX_COMMANDS", res.stdout)

    def test_rejects_caret_inside_text_box(self):
        res = run_check("> $`10 \\mathbin{\\text{^}} 8`$", ["$`10 \\mathbin{\\text{^}} 8`$"])
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("TeX text box '\\\\text{^}' contains math-only or special character", res.stdout)

    def test_rejects_unescaped_percent_comment_in_tex(self):
        res = run_check("> $`35%`$", ["$`35%`$"])
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("unescaped '%' comment in TeX", res.stdout)

    def test_rejects_raw_pipe_splitting_table_cell_inside_inline_math(self):
        body = (
            "| word | math |\n"
            "| --- | --- |\n"
            "| `cu'a` | $`|a|`$ |"
        )
        res = run_check(body, ["$`|a|`$"])
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("disagrees with raw $`...`$ inline math", res.stdout)


if __name__ == "__main__":
    unittest.main()
