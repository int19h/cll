#!/usr/bin/env python3
"""Failure behavior of the build helpers (issues #80, #110, #232).

The XHTML post-processors must stop when a tool fails and must not replace a
page with an empty file. cll_build must surface a failed scripts/diff_official.
cll_build -j must refresh dictionary/all_words.xml. The Gemfile must record the
gems the Dockerfiles install.

Run: python3 scripts/test-build-helpers.py
"""
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True

from safe_rmtree import safe_rmtree

ROOT = Path(__file__).resolve().parent.parent
CLEANUP = ROOT / "scripts" / "xhtml_postprocess_cleanup.sh"
UPDATER = ROOT / "scripts" / "update_jbovlaste_xml.sh"

PAGE = """<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>T</title></head><body>
<p>keep this sentence</p>
</body></html>
"""

DICTIONARY = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<dictionary>
  <direction from="lojban" to="English">
    <valsi word="coi">
      <definition>hello, a greeting long enough to pass the updater size check.</definition>
    </valsi>
  </direction>
</dictionary>
"""

OTHER_DICTIONARY = DICTIONARY.replace("hello, a greeting", "goodbye, a farewell")

TOOLS = (
    "bash", "dirname", "basename", "readlink", "realpath", "mkdir", "mktemp",
    "chmod", "mv", "rm", "unlink", "cp", "stat", "diff", "xmllint", "find",
    "grep", "sed", "sort", "date", "cat", "wget",
)


def write_executable(path, text):
    path.write_text(text)
    path.chmod(0o755)


def tool_bin(directory, overrides):
    """A PATH directory of real tools, with named commands replaced."""
    bindir = directory / "bin"
    safe_rmtree(bindir, directory)
    bindir.mkdir()
    names = list(TOOLS)
    for name in overrides:
        if name not in names:
            names.append(name)
    for name in names:
        if name in overrides:
            write_executable(bindir / name, overrides[name])
            continue
        source = shutil.which(name)
        if source:
            os.symlink(source, bindir / name)
    return bindir


def ruby_cat():
    return "#!/bin/bash\ncat \"$2\"\n"


def ruby_fail():
    return "#!/bin/bash\necho 'ruby failed' >&2\nexit 1\n"


def wget_fake():
    return """#!/bin/bash
set -u
printf '%s\\n' "$*" >> "$WGET_LOG"
out=""
prev=""
for arg in "$@"; do
  if [[ "$prev" == "-O" ]]; then
    out=$arg
  fi
  prev=$arg
done
if [[ -n "${WGET_BODY:-}" ]]; then
  cp "$WGET_BODY" "$out"
fi
exit "$WGET_RC"
"""


class PostprocessFailures(unittest.TestCase):
    def run_script(self, script, html_dir, overrides):
        bindir = tool_bin(html_dir, overrides)
        env = os.environ.copy()
        env["PATH"] = str(bindir)
        return subprocess.run(
            ["bash", str(script), str(html_dir)],
            cwd=html_dir,
            env=env,
            capture_output=True,
            text=True,
        )

    def page(self, directory, name="index.html", text=PAGE, mode=0o640):
        path = directory / name
        path.write_text(text)
        path.chmod(mode)
        return path

    def leftovers(self, directory):
        names = []
        for path in directory.rglob("*"):
            if path.is_file() and ".dtd" not in path.parts and path.parent != directory / "bin":
                if path.name != "index.html" and path.name != "notes.txt":
                    if path.suffix not in {".html", ".txt"}:
                        names.append(path.name)
                    elif path.name not in {"index.html", "other.html", "notes.txt"}:
                        names.append(path.name)
        return names

    def test_scripts_parse(self):
        for path in (
            CLEANUP,
            UPDATER,
            ROOT / "scripts" / "diff_official",
            ROOT / "scripts" / "check-build-subdir.sh",
            ROOT / "scripts" / "prepare-docbook-xsl.sh",
            ROOT / "cll_build",
        ):
            subprocess.run(["bash", "-n", str(path)], check=True)

    def test_missing_ruby_keeps_the_page(self):
        # A named entity other than the five XML ones fails the strict parse
        # now that cleanup does not load a DTD. The original page stays.
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            page = self.page(directory, text=PAGE.replace("keep this sentence", "keep &nbsp; this"))
            before = page.read_bytes()
            result = self.run_script(CLEANUP, directory, {})
            self.assertNotEqual(result.returncode, 0, result.stderr)
            self.assertEqual(page.read_bytes(), before)
            self.assertGreater(page.stat().st_size, 0)
            self.assertEqual(self.leftovers(directory), [])

    def test_failed_ruby_keeps_the_page(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            page = self.page(directory)
            before = page.read_bytes()
            result = self.run_script(CLEANUP, directory, {"ruby": ruby_fail()})
            self.assertNotEqual(result.returncode, 0, result.stderr)
            self.assertEqual(page.read_bytes(), before)
            self.assertEqual(self.leftovers(directory), [])

    def test_cleanup_does_not_call_xmllint(self):
        self.assertNotIn("xmllint", CLEANUP.read_text())

    def test_cleanup_succeeds(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            shutil.copytree(ROOT / "dtd", directory / "dtd")
            page = self.page(directory)
            other = self.page(directory, "other.html", PAGE.replace("keep this sentence", "other sentence"))
            notes = self.page(directory, "notes.txt", "leave me\n", mode=0o644)
            notes_before = notes.read_bytes()
            result = self.run_script(CLEANUP, directory, {"ruby": ruby_cat()})
            self.assertEqual(result.returncode, 0, result.stderr)
            text = page.read_text()
            self.assertEqual(text, PAGE)
            self.assertNotIn("manifest=", text)
            self.assertNotIn("xml:lang=", text)
            self.assertIn("keep this sentence", text)
            self.assertIn("other sentence", other.read_text())
            self.assertNotIn("manifest=", other.read_text())
            self.assertEqual(notes.read_bytes(), notes_before)
            self.assertEqual(stat.S_IMODE(page.stat().st_mode), 0o640)
            self.assertGreater(page.stat().st_size, 0)

    def test_directory_argument_is_required(self):
        result = subprocess.run(["bash", str(CLEANUP)], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)


class DictionaryRefresh(unittest.TestCase):
    def setUp(self):
        self.assertGreater(len(DICTIONARY.encode()), 100)
        self.assertNotEqual(DICTIONARY, OTHER_DICTIONARY)

    def stage(self, temporary):
        root = Path(temporary)
        scripts = root / "scripts"
        scripts.mkdir()
        shutil.copy2(UPDATER, scripts / UPDATER.name)
        shutil.copy2(ROOT / "scripts" / "check-build-subdir.sh", scripts / "check-build-subdir.sh")
        (root / "dictionary").mkdir()
        (root / "build").mkdir()
        return root

    def run_updater(self, root, *args, body=None, wget_rc=0):
        bindir = tool_bin(root, {"wget": wget_fake()})
        log = root / "wget.log"
        env = os.environ.copy()
        env["PATH"] = str(bindir)
        env["WGET_LOG"] = str(log)
        env["WGET_RC"] = str(wget_rc)
        env.pop("WGET_BODY", None)
        if body is not None:
            body_path = root / "wget-body.xml"
            body_path.write_text(body)
            env["WGET_BODY"] = str(body_path)
        result = subprocess.run(
            ["bash", str(root / "scripts" / UPDATER.name), *args],
            env=env,
            capture_output=True,
            text=True,
        )
        return result, log

    def test_existing_dictionary_is_reused_until_refresh(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = self.stage(temporary)
            dictionary = root / "dictionary" / "all_words.xml"
            dictionary.write_text(DICTIONARY)
            result, log = self.run_updater(root, str(root / "build"))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(log.exists())
            self.assertIn("cll_build -j", result.stdout)
            self.assertEqual((root / "build" / "jbovlaste.xml").read_text(), DICTIONARY)

    def test_refresh_replaces_the_dictionary_only_after_validation(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = self.stage(temporary)
            dictionary = root / "dictionary" / "all_words.xml"
            dictionary.write_text(DICTIONARY)
            result, log = self.run_updater(
                root, str(root / "build"), "--refresh", body=OTHER_DICTIONARY)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(log.exists())
            self.assertEqual(dictionary.read_text(), OTHER_DICTIONARY)
            self.assertEqual(stat.S_IMODE(dictionary.stat().st_mode), 0o644)
            self.assertEqual((root / "build" / "jbovlaste.xml").read_text(), OTHER_DICTIONARY)
            temps = list((root / "dictionary").glob("all_words.xml.*"))
            self.assertEqual(temps, [])

    def test_missing_dictionary_is_downloaded(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = self.stage(temporary)
            result, log = self.run_updater(root, str(root / "build"), body=DICTIONARY)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(log.exists())
            self.assertEqual((root / "dictionary" / "all_words.xml").read_text(), DICTIONARY)

    def test_failed_download_keeps_the_existing_dictionary(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = self.stage(temporary)
            dictionary = root / "dictionary" / "all_words.xml"
            dictionary.write_text(DICTIONARY)
            before = dictionary.read_bytes()
            result, _log = self.run_updater(
                root, str(root / "build"), "--refresh", body="not saved", wget_rc=1)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("was not changed", result.stderr)
            self.assertEqual(dictionary.read_bytes(), before)
            self.assertEqual(list((root / "dictionary").glob("all_words.xml.*")), [])
            self.assertFalse((root / "build" / "jbovlaste.xml").exists())

    def test_empty_or_invalid_download_keeps_the_existing_dictionary(self):
        cases = {"empty": "", "invalid": "this is not xml\n" * 20}
        for name, body in cases.items():
            with self.subTest(name=name):
                with tempfile.TemporaryDirectory() as temporary:
                    root = self.stage(temporary)
                    dictionary = root / "dictionary" / "all_words.xml"
                    dictionary.write_text(DICTIONARY)
                    before = dictionary.read_bytes()
                    result, _log = self.run_updater(
                        root, str(root / "build"), "--refresh", body=body)
                    self.assertNotEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(dictionary.read_bytes(), before)
                    self.assertEqual(list((root / "dictionary").glob("all_words.xml.*")), [])

    def test_unknown_option_fails_before_download(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = self.stage(temporary)
            result, log = self.run_updater(root, str(root / "build"), "--nope")
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(log.exists())

    def test_usage_without_a_build_directory(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = self.stage(temporary)
            result, _log = self.run_updater(root)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("BUILD_DIR", result.stderr)


class CllBuildStatus(unittest.TestCase):
    def stage(self, temporary, make_rc, diff_rc, update_rc):
        root = Path(temporary)
        shutil.copy2(ROOT / "cll_build", root / "cll_build")
        scripts = root / "scripts"
        scripts.mkdir()
        shutil.copy2(ROOT / "scripts" / "docbook-index-language.rb", scripts)
        shutil.copy2(ROOT / "scripts" / "safe-rm-tree.sh", scripts)
        shutil.copy2(ROOT / "scripts" / "check-build-subdir.sh", scripts)
        shutil.copy2(ROOT / "scripts" / "prepare-docbook-xsl.sh", scripts)
        write_executable(scripts / "record-build-toolchain.sh", "#!/bin/bash\nmkdir -p \"$1\"\n")
        write_executable(scripts / "install-epubcheck.sh", "#!/bin/bash\nexit 0\n")
        write_executable(
            scripts / "diff_official",
            "#!/bin/bash\n{ echo called; [ $# -eq 0 ] || printf 'arg=%s\\n' \"$@\"; } > \"$DIFF_LOG\"\nexit \"$DIFF_RC\"\n",
        )
        write_executable(
            scripts / "update_jbovlaste_xml.sh",
            "#!/bin/bash\nprintf '%s\\n' \"$@\" > \"$UPDATE_LOG\"\nexit \"$UPDATE_RC\"\n",
        )
        chapters = root / "chapters"
        chapters.mkdir()
        (chapters / "01.xml").write_text("<chapter/>\n")
        coverage = root / "coverage"
        coverage.mkdir()
        (coverage / "coverage_small_1.xml").write_text("<chapter/>\n")
        xml = root / "xml"
        xml.mkdir()
        xsl = root / "build" / "xml" / "docbook-xsl-1.78.1"
        xsl.mkdir(parents=True)
        (xsl / "xhtml").mkdir()
        with zipfile.ZipFile(ROOT / "xml" / "docbook-xsl-1.78.1.zip") as archive:
            (xsl / "xhtml" / "autoidx.xsl").write_bytes(
                archive.read("docbook-xsl-1.78.1/xhtml/autoidx.xsl"))
        for number in range(1942):
            (xsl / f"f{number}").touch()
        os.symlink(ROOT / "xml" / "docbook-xsl-1.78.1.zip", xml / "docbook-xsl-1.78.1.zip")
        bindir = root / "bin"
        bindir.mkdir()
        write_executable(
            bindir / "make",
            "#!/bin/bash\n"
            "for arg in \"$@\"; do\n"
            "  if [ \"$arg\" = \"-n\" ]; then\n"
            "    for goal in \"$@\"; do\n"
            "      case \"$goal\" in\n"
            "        all|epub|*cll.epub)\n"
            "          echo \"scripts/run-epubcheck.sh build/cll.tmp.epub\"\n"
            "          exit 0\n"
            "          ;;\n"
            "      esac\n"
            "    done\n"
            "    exit 0\n"
            "  fi\n"
            "done\n"
            "printf '%s\\n' \"$*\" > \"$MAKE_LOG\"\n"
            "exit \"$MAKE_RC\"\n",
        )
        write_executable(bindir / "wget", "#!/bin/bash\necho 'wget should not run' >&2\nexit 99\n")
        env = os.environ.copy()
        env["PATH"] = str(bindir) + os.pathsep + env["PATH"]
        env.update({
            "MAKE_LOG": str(root / "make.log"),
            "MAKE_RC": str(make_rc),
            "DIFF_LOG": str(root / "diff.log"),
            "DIFF_RC": str(diff_rc),
            "UPDATE_LOG": str(root / "update.log"),
            "UPDATE_RC": str(update_rc),
        })
        return root, env

    def run_build(self, root, env, *args):
        return subprocess.run(
            ["bash", str(root / "cll_build"), *args],
            cwd=root,
            env=env,
            capture_output=True,
            text=True,
        )

    def test_diff_failure_is_visible(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=9, update_rc=0)
            result = self.run_build(root, env)
            self.assertEqual(result.returncode, 9, result.stderr)
            self.assertIn("scripts/diff_official failed", result.stderr)
            self.assertIn("status 9", result.stderr)
            self.assertIn("-n", result.stderr)
            self.assertTrue((root / "diff.log").exists())
            self.assertIn("xsl already unpacked", result.stdout)

    def test_skip_flag_does_not_run_the_diff(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=9, update_rc=0)
            result = self.run_build(root, env, "-n")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((root / "diff.log").exists())
            self.assertTrue((root / "make.log").exists())

    def test_make_failure_skips_the_diff(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=4, diff_rc=0, update_rc=0)
            result = self.run_build(root, env)
            self.assertEqual(result.returncode, 4, result.stderr)
            self.assertIn("BUILD FAILED", result.stderr)
            self.assertFalse((root / "diff.log").exists())

    def test_partial_chapter_and_non_html_targets_skip_diff_unless_forced(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=9, update_rc=0)
            for args in (("-t", "chapters/01.xml"), ("-T", "pdf"), ("-T", "epub")):
                result = self.run_build(root, env, *args)
                self.assertEqual(result.returncode, 0, f"{args}: {result.stderr}")
                self.assertFalse((root / "diff.log").exists(), f"{args} ran diff unexpectedly")
            for opt in ("-t", "-s"):
                if (root / "diff.log").exists():
                    (root / "diff.log").unlink()
                abs_chap = str((root / "chapters" / "01.xml").resolve())
                for chap_arg in ("chapters/01.xml", abs_chap):
                    if (root / "diff.log").exists():
                        (root / "diff.log").unlink()
                    forced = self.run_build(root, env, "-d", opt, chap_arg)
                    self.assertEqual(forced.returncode, 9, forced.stderr)
                    self.assertTrue((root / "diff.log").exists())
                    self.assertEqual(
                        (root / "diff.log").read_text().splitlines(),
                        ["called", "arg=--build-opt", f"arg={opt}", "arg=--chapters", f"arg={chap_arg}"],
                    )

    def test_html_targets_and_build_opts_forward_to_diff_official(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            diff_log = root / "diff.log"
            cases = (
                (("-T", "xhtml_nochunks"), ["called"]),
                (("-T", "html_check"), ["called"]),
                (("-T", "build/xhtml_no_chunks"), ["called"]),
                (("-t",), ["called", "arg=--build-opt", "arg=-t"]),
                (("-s",), ["called", "arg=--build-opt", "arg=-s"]),
                (
                    ("-s", "-t", "-T", "xhtml_nochunks"),
                    ["called", "arg=--build-opt", "arg=-s", "arg=--build-opt", "arg=-t"],
                ),
            )
            for args, expected in cases:
                if diff_log.exists():
                    diff_log.unlink()
                result = self.run_build(root, env, *args)
                self.assertEqual(result.returncode, 0, f"{args}: {result.stderr}")
                self.assertTrue(diff_log.exists(), f"{args} did not run diff_official")
                self.assertEqual(diff_log.read_text().splitlines(), expected, f"{args}")

    def test_refresh_flag_fetches_before_make(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            result = self.run_build(root, env, "-j", "-n")
            self.assertEqual(result.returncode, 0, result.stderr)
            log = (root / "update.log").read_text().splitlines()
            self.assertEqual(log, ["build", "--refresh"])
            self.assertTrue((root / "make.log").exists())

    def test_refresh_failure_stops_the_build(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=3)
            result = self.run_build(root, env, "-j", "-n")
            self.assertEqual(result.returncode, 3, result.stderr)
            self.assertFalse((root / "make.log").exists())

    def _without_selected_jar(self, env, root):
        env.pop("EPUBCHECK_JAR", None)
        env["EPUBCHECK_SYSTEM_JAR"] = str(root / "missing-system.jar")
        return env

    def test_epub_target_installs_the_checker_before_the_record(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            order = root / "order.log"
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\nprintf 'install %s\\n' \"$1\" >> \"$ORDER\"\n",
            )
            write_executable(
                root / "scripts" / "record-build-toolchain.sh",
                "#!/bin/bash\nmkdir -p \"$1\"\nprintf 'record\\n' >> \"$ORDER\"\n",
            )
            env["ORDER"] = str(order)
            self._without_selected_jar(env, root)
            result = self.run_build(root, env, "-n", "-T", "epub")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(
                order.read_text().splitlines(),
                ["install build/tools/epubcheck", "record"],
            )
            self.assertTrue((root / "make.log").exists())

    def test_default_target_installs_the_checker_before_the_record(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            order = root / "order.log"
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\nprintf 'install\\n' >> \"$ORDER\"\n",
            )
            write_executable(
                root / "scripts" / "record-build-toolchain.sh",
                "#!/bin/bash\nmkdir -p \"$1\"\nprintf 'record\\n' >> \"$ORDER\"\n",
            )
            env["ORDER"] = str(order)
            self._without_selected_jar(env, root)
            result = self.run_build(root, env, "-n")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(order.read_text().splitlines(), ["install", "record"])

    def test_epub_file_goal_installs_the_checker_before_the_record(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            order = root / "order.log"
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\nprintf 'install %s\\n' \"$1\" >> \"$ORDER\"\n",
            )
            write_executable(
                root / "scripts" / "record-build-toolchain.sh",
                "#!/bin/bash\nmkdir -p \"$1\"\nprintf 'record\\n' >> \"$ORDER\"\n",
            )
            env["ORDER"] = str(order)
            self._without_selected_jar(env, root)
            result = self.run_build(root, env, "-n", "-T", "build/cll.epub")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(
                order.read_text().splitlines(),
                ["install build/tools/epubcheck", "record"],
            )
            self.assertTrue((root / "make.log").exists())

    def test_combined_pdf_and_epub_goals_install_the_checker_before_the_record(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            order = root / "order.log"
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\nprintf 'install %s\\n' \"$1\" >> \"$ORDER\"\n",
            )
            write_executable(
                root / "scripts" / "record-build-toolchain.sh",
                "#!/bin/bash\nmkdir -p \"$1\"\nprintf 'record\\n' >> \"$ORDER\"\n",
            )
            env["ORDER"] = str(order)
            self._without_selected_jar(env, root)
            result = self.run_build(root, env, "-n", "-T", "pdf epub")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(
                order.read_text().splitlines(),
                ["install build/tools/epubcheck", "record"],
            )
            self.assertTrue((root / "make.log").exists())

    def test_dry_run_failure_installs_the_checker_before_the_record(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            order = root / "order.log"
            write_executable(
                root / "bin" / "make",
                "#!/bin/bash\n"
                "for arg in \"$@\"; do\n"
                "  if [ \"$arg\" = \"-n\" ]; then\n"
                "    echo dry-run-failed >&2\n"
                "    exit 2\n"
                "  fi\n"
                "done\n"
                "printf '%s\\n' \"$*\" > \"$MAKE_LOG\"\n"
                "exit \"$MAKE_RC\"\n",
            )
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\nprintf 'install %s\\n' \"$1\" >> \"$ORDER\"\n",
            )
            write_executable(
                root / "scripts" / "record-build-toolchain.sh",
                "#!/bin/bash\nmkdir -p \"$1\"\nprintf 'record\\n' >> \"$ORDER\"\n",
            )
            env["ORDER"] = str(order)
            self._without_selected_jar(env, root)
            result = self.run_build(root, env, "-n", "-T", "pdf")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotIn("dry-run-failed", result.stdout + result.stderr)
            self.assertEqual(
                order.read_text().splitlines(),
                ["install build/tools/epubcheck", "record"],
            )
            self.assertTrue((root / "make.log").exists())

    def test_pdf_target_does_not_install_the_checker(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\necho should-not-install >&2\nexit 9\n",
            )
            self._without_selected_jar(env, root)
            result = self.run_build(root, env, "-n", "-T", "pdf")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotIn("should-not-install", result.stderr)
            self.assertTrue((root / "make.log").exists())

    def test_selected_jar_skips_the_checker_install(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\necho should-not-install >&2\nexit 9\n",
            )
            env["EPUBCHECK_JAR"] = str(root / "chosen.jar")
            env["EPUBCHECK_SYSTEM_JAR"] = str(root / "missing-system.jar")
            result = self.run_build(root, env, "-n", "-T", "epub")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotIn("should-not-install", result.stderr)

    def test_image_jar_skips_the_checker_install(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            image = root / "image-epubcheck.jar"
            image.write_text("image jar\n")
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\necho should-not-install >&2\nexit 9\n",
            )
            env.pop("EPUBCHECK_JAR", None)
            env["EPUBCHECK_SYSTEM_JAR"] = str(image)
            result = self.run_build(root, env, "-n", "-T", "all")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotIn("should-not-install", result.stderr)

    def test_checker_install_failure_stops_before_make(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            write_executable(
                root / "scripts" / "install-epubcheck.sh",
                "#!/bin/bash\necho install failed >&2\nexit 3\n",
            )
            self._without_selected_jar(env, root)
            result = self.run_build(root, env, "-n", "-T", "epub")
            self.assertEqual(result.returncode, 3, result.stdout + result.stderr)
            self.assertFalse((root / "make.log").exists())
            self.assertFalse((root / "build" / "toolchain").exists())

    def test_usage_names_the_dictionary_file(self):
        result = subprocess.run(
            ["bash", str(ROOT / "cll_build"), "-h"],
            cwd=ROOT,
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("dictionary/all_words.xml", result.stdout)
        self.assertNotIn("xml/jbovlaste.xml", result.stdout)

    def test_diff_official_failure_is_nonzero(self):
        with tempfile.TemporaryDirectory() as temporary:
            result = subprocess.run(
                ["bash", str(ROOT / "scripts" / "diff_official")],
                cwd=temporary,
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(result.returncode, 0)

    def test_docbook_xsl_and_coverage_stay_inside_build(self):
        with tempfile.TemporaryDirectory() as temporary:
            root, env = self.stage(temporary, make_rc=0, diff_rc=0, update_rc=0)
            safe_rmtree(root / "build" / "xml", root / "build")
            result = self.run_build(root, env, "-n")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertTrue((root / "build" / "xml" / "docbook-xsl-1.78.1" / "xhtml" / "autoidx.xsl").is_file())
            self.assertFalse((root / "xml" / "docbook-xsl-1.78.1").exists())

            cov = self.run_build(root, env, "-c", "small_1")
            self.assertEqual(cov.returncode, 0, cov.stdout + cov.stderr)
            self.assertTrue((root / "build" / "coverage" / "xml" / "docbook-xsl-1.78.1" / "xhtml" / "autoidx.xsl").is_file())
            self.assertFalse((root / "coverage" / "build").exists())
            self.assertIn("builddir=build/coverage", (root / "make.log").read_text())


class GemPins(unittest.TestCase):
    def test_lockfile_matches_the_docker_pins(self):
        gemfile = (ROOT / "Gemfile").read_text()
        lock = (ROOT / "Gemfile.lock").read_text()
        self.assertIn("gem 'nokogiri', '= 1.18.8'", gemfile)
        self.assertIn("gem 'optimist', '= 3.2.0'", gemfile)
        self.assertIn("gem 'htmlentities', '= 4.3.4'", gemfile)
        self.assertIn("nokogiri (1.18.8-aarch64-linux-gnu)", lock)
        self.assertIn("nokogiri (1.18.8-x86_64-linux-gnu)", lock)
        self.assertIn("optimist (3.2.0)", lock)
        self.assertIn("htmlentities (4.3.4)", lock)
        self.assertNotIn("nokogiri (1.10", lock)
        self.assertNotIn("mini_portile2", lock)
        for platform in ("aarch64-linux", "aarch64-linux-gnu", "x86_64-linux", "x86_64-linux-gnu"):
            self.assertIn(platform, lock)
        self.assertNotIn("2.0.2", lock.split("BUNDLED WITH", 1)[1])
        for name in ("Dockerfile", "Dockerfile.weasyprint", "Dockerfile.context"):
            text = (ROOT / name).read_text()
            self.assertIn(
                "gem install --no-document nokogiri:1.18.8 optimist:3.2.0 htmlentities:4.3.4",
                text,
            )


if __name__ == "__main__":
    unittest.main()
