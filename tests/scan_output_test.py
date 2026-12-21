"""Exercise commit and transport boundaries using synthetic local repositories."""

import io
import json
import random
import time
import gzip
import bz2
import lzma
import os
from pathlib import Path
import subprocess
import sys
import shlex
import shutil
import struct
import tempfile
import unittest
import zipfile
import contextlib
import types
from unittest import mock

try:
    from compression import zstd as ZSTD
except ImportError:
    ZSTD = None
import tarfile


ROOT = Path(__file__).resolve().parents[1]
CHECK = ROOT / "scripts/check_scan_output.sh"
BASH = shutil.which("bash") or "bash"


class PublicationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.repo = self.base / "repo"
        self.repo.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.pop("CI", None)
        self.env.pop("GITHUB_ACTIONS", None)
        self.env["XDG_STATE_HOME"] = str(self.base / "state")
        self.git("init", "-q")
        self.git("config", "user.name", "Fixture")
        self.git("config", "user.email", "fixture@example.com")
        self.git("-c", "core.hooksPath=/dev/null", "commit", "--allow-empty", "-qm", "initial")
        self.initial = self.git("rev-parse", "HEAD").stdout.strip()

    def git(self, *args, check=True):
        return subprocess.run(
            ["git", "-C", str(self.repo), *args], env=self.env,
            capture_output=True, text=True, check=check,
        )

    def check(self, *args, expected=0, env=None, text=None, script=None):
        command = [CHECK.as_posix(), "--repo", str(self.repo)] if script is None else [script.as_posix()]
        proc = subprocess.run(
            [BASH, *command, *args],
            input=text, capture_output=True, text=True, env=env or self.env, cwd=self.repo,
        )
        if expected is not None:
            self.assertEqual(proc.returncode, expected, proc.stderr)
        return proc

    def stage(self, name, data):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        self.git("add", "-f", "--", name)

    def commit(self, message="fixture"):
        self.git("-c", "core.hooksPath=/dev/null", "commit", "-qm", message)

    def report(self):
        return json.dumps({"tool": "foxguard", "findings": [], "finding_counts": {"total": 0}}).encode()

    def test_python_resolver_skips_unusable_launcher(self):
        folder = self.base / "interpreters"
        folder.mkdir()
        bad = folder / "python3"
        bad.write_bytes(b"#!/bin/sh\nexit 1\n")
        bad.chmod(0o700)
        good = folder / "python"
        good.write_bytes(("#!/usr/bin/env bash\nexec " + shlex.quote(Path(sys.executable).as_posix()) + ' "$@"\n').encode("utf-8"))
        good.chmod(0o700)
        env = {**self.env, "PATH": str(folder) + os.pathsep + self.env["PATH"]}
        proc = subprocess.run([BASH, "-c", 'source "$1"; security_python', "_", (ROOT / "scripts/security_notice.sh").as_posix()], env=env, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(Path(proc.stdout.strip().replace("\\", "/")).name, "python")

    def test_force_added_empty_named_report(self):
        self.stage("gitleaks.json", b"[]")
        self.check("--staged", expected=1)

    def test_renamed_and_nested_reports(self):
        for name in ("ordinary.json", "docs/notes.json", "vendor/nested/value.json"):
            with self.subTest(name=name):
                self.stage(name, self.report())
                self.check("--staged", expected=1)
                self.git("reset", "-q")

    def test_reserved_publication_directory_normalized(self):
        self.stage("scans/ordinary.txt", b"[]")
        for path in ("./scans/ordinary.txt", str(self.repo / "scans/ordinary.txt")):
            self.check("--file", path, expected=1)

    def test_small_compressed_files_are_read(self):
        # A release tarball under the large-file limit goes through _inspect.
        # gzip used to crash there (GzipFile took the BytesIO as a filename),
        # so every .tar.gz was refused whatever it held.
        packed = io.BytesIO()
        with tarfile.open(fileobj=packed, mode="w:gz") as archive:
            info = tarfile.TarInfo("app-1.0/README.md")
            body = b"plain release notes\n"
            info.size = len(body)
            archive.addfile(info, io.BytesIO(body))
        # Decoded members go to check_sensitive.sh, which needs a gitleaks; CI
        # legs have none. A stub that finds nothing keeps the outcome the same.
        scanner = self.base / "clean-scanner"
        scanner.write_bytes(b"#!/bin/sh\nexit 0\n")
        scanner.chmod(0o700)
        env = dict(self.env, GITLEAKS_BIN=str(scanner))
        # The crash exited 1, so a clean archive passing is the proof. bz2 and
        # xz were never affected and test_renamed_compressed_reports_refused
        # covers them; each check run costs seconds on the Windows leg.
        (self.repo / "app-1.0.tar.gz").write_bytes(packed.getvalue())
        self.check("--file", "app-1.0.tar.gz", expected=0, env=env)
        (self.repo / "packed.gz").write_bytes(gzip.compress(b"notes\n" + RESULT_LINE))
        self.check("--file", "packed.gz", expected=1, env=env)

    def test_sarif_and_wrapped_gitleaks(self):
        self.check("--stdin", text=json.dumps({"version": "2.1.0", "runs": []}), expected=1)
        self.check("--stdin", text=json.dumps({"data": [{"RuleID": "fixture", "Secret": "REDACTED"}]}), expected=1)

    def test_generic_empty_json_and_configuration(self):
        self.stage("data.json", b'{"version":"1.2.3","runs":[{"name":"build"}]}')
        self.stage(".gitleaksignore", b"# reviewed synthetic fixture\n")
        self.stage(".foxguard.yml", b"severity: high\n")
        self.stage("backend/scans/apps.py", b"name = 'business-scans'\n")
        self.check("--staged")

    def test_embedded_result_text(self):
        tool = "fox" + "guard"
        for text in (tool + ": 19 findings", "The scan: " + tool + " 19 findings to inspect.", "19 " + tool + " findings"):
            self.check("--stdin", text=text, expected=1)

    def test_ansi_and_utf16(self):
        self.stage("notes.md", ("fox" + "guard: 19 findings").encode("utf-16"))
        self.check("--staged", expected=1)
        self.check("--stdin", text="\x1b[31m" + "fox" + "guard: 19 findings\x1b[0m", expected=1)

    def encoded_reports(self):
        tool = "fox" + "guard"
        return {
            "json": self.report().decode(),
            "json lines": json.dumps(json.loads(self.report()), indent=2),
            "summary": tool + ": 19 findings",
            "marker": "SCRIPT_HELPERS_PRIVATE_" + "SECURITY_REPORT_V1\nordinary diagnostics\n",
            "csv": "Rule" + "ID,Secret,Fingerprint,File\n",
            "status": "11:00AM INF no " + "leaks found",
            "path": "Local security " + "report: /var/tmp/checks/report.txt\n",
            "junit": '<testsuites><testsuite name="' + tool + '" tests="' + str(0) + '"/></testsuites>',
        }

    def file_status(self, data, name="notes.txt"):
        path = self.base / name
        path.write_bytes(data)
        return self.check("--file", str(path), expected=None)

    def test_utf16_without_bom_and_nul_padded_reports_are_refused(self):
        forms = {
            "utf-16-le": lambda text: text.encode("utf-16-le"),
            "utf-16-be": lambda text: text.encode("utf-16-be"),
            "utf-32 with bom": lambda text: text.encode("utf-32"),
            "leading nul": lambda text: b"\0\0\0" + text.encode(),
            "nul on each line": lambda text: b"\n".join(b"\0" + line for line in text.encode().split(b"\n")),
            "nul then utf-16-le": lambda text: b"\0\0" + text.encode("utf-16-le"),
        }
        for kind, text in self.encoded_reports().items():
            for form, encode in forms.items():
                with self.subTest(kind=kind, form=form):
                    proc = self.file_status(encode(text))
                    self.assertEqual(proc.returncode, 1, proc.stderr)
        # Characters outside ASCII do not hide the structure.
        report = json.loads(self.report())
        report["findings"] = [{"message": "caf\u00e9 \u2200 \u4e2d"}]
        for codec in ("utf-16-le", "utf-16-be"):
            with self.subTest(codec=codec):
                self.assertEqual(self.file_status(json.dumps(report, ensure_ascii=False).encode(codec)).returncode, 1)
        self.stage("notes.md", self.report().decode().encode("utf-16-le"))
        self.check("--staged", expected=1)
        self.check("--stdin", text="\0" + self.report().decode(), expected=1)

    def test_utf16_without_bom_report_names_its_tool(self):
        proc = self.file_status(self.report().decode().encode("utf-16-le"))
        self.assertEqual(proc.returncode, 1)
        self.assertIn("Fox" + "guard check failed.", proc.stderr)

    def test_report_after_other_text_on_its_line_is_refused(self):
        for kind, text in self.encoded_reports().items():
            for prefix in ("A=", "value: ", "x = "):
                with self.subTest(kind=kind, prefix=prefix):
                    self.assertEqual(self.file_status((prefix + text).encode()).returncode, 1)
            with self.subTest(kind=kind, form="utf-16-le"):
                self.assertEqual(self.file_status(("A=" + text).encode("utf-16-le")).returncode, 1)
        tool = "git" + "leaks"
        self.check("--stdin", text=tool + "\nA=no " + "leaks found\n", expected=1)
        status = "no " + "leaks found"
        for line in ("[2026-12-21T05:00Z] " + status, "2026-12-21T05:00Z " + status, "scan | " + "leaks found: 2",
                     "(scan) " + status, "step 4 - 3 " + "leaks found", "status: " + status + "."):
            with self.subTest(line=line):
                self.check("--stdin", text=tool + " run\n" + line + "\n", expected=1)
        self.check("--stdin", text=tool + "\nA=RuleID: fixture B=Fingerprint: REDACTED\n", expected=1)

    def test_json_report_with_a_prefix_on_every_line_is_refused(self):
        def prefixed(prefix, text, end="\n"):
            return "run output" + end + "".join(prefix + line + end for line in text.splitlines())

        reports = {
            "report": json.dumps(json.loads(self.report()), indent=2),
            "native": json.dumps([{"Rule" + "ID": "fixture", "Fingerprint": "REDACTED"}], indent=1),
        }
        for kind, text in reports.items():
            for prefix in ("> ", "2026-12-21T05:00:00.0000000Z ", "scan-1  | ", "[scan] "):
                with self.subTest(kind=kind, prefix=prefix):
                    self.assertEqual(self.file_status(prefixed(prefix, text).encode()).returncode, 1)
            with self.subTest(kind=kind, form="crlf"):
                self.assertEqual(self.file_status(prefixed("> ", text, "\r\n").encode()).returncode, 1)
            with self.subTest(kind=kind, form="utf-16-le"):
                self.assertEqual(self.file_status(prefixed("log | ", text).encode("utf-16-le")).returncode, 1)
            with self.subTest(kind=kind, form="source"):
                self.assertEqual(self.file_status(prefixed("> ", text).encode(), "run.sh").returncode, 1)
        # More findings than the first piece holds.
        many = json.dumps({"findings": [{"name": "item"}] * 400, "finding_" + "counts": {"total": 400}}, indent=1)
        self.assertEqual(self.file_status(prefixed("> ", many).encode()).returncode, 1)
        settings = json.dumps({"name": "build", "items": [{"retries": 3}, ["x"]]}, indent=2)
        clean = {
            "quoted settings": prefixed("> ", settings),
            "log of settings": prefixed("2026-12-21T05:00:00.0000000Z ", settings),
            "code": 'int main() {\n    return 0;\n}\nconst a = {\n        "k": 1\n};\nitems = [\n          "x", y\n]\n',
            "unfinished": "> {\n" + '> "name": "build",\n' * 300,
            "long number": "> [\n> " + "7" * 5000 + "\n> ]\n",
        }
        for kind, text in clean.items():
            with self.subTest(kind=kind):
                proc = self.file_status(text.encode())
                self.assertEqual(proc.returncode, 0, proc.stderr)
        # A long log of nested settings stays inside the decode allowance.
        nested = json.dumps([{"name": "build", "steps": [{"run": ["make", "test"], "env": {"retries": 3}}] * 4}] * 500, indent=2)
        proc = self.file_status(prefixed("2026-12-21T05:00:00.0000000Z ", nested).encode())
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_long_lines_of_repeated_report_text_take_linear_time(self):
        tool = "git" + "leaks"
        name = "Rule" + "ID"
        lines = {
            "column name": ("x " + (name + ", ") * 32000).encode(),
            "quoted column name": ("x " + ('"' + name + '", ') * 16000).encode(),
            "digits and colons": (tool + " found\n" + "1:" * 24000 + " x\n").encode(),
        }
        for kind, data in lines.items():
            with self.subTest(kind=kind):
                started = time.monotonic()
                self.assertEqual(self.file_status(data).returncode, 0)
                self.assertLess(time.monotonic() - started, 15)
        # Values that open and never close are not decoded once each to the end of the text.
        started = time.monotonic()
        self.assertEqual(self.file_status(b'["a", ' * 9000).returncode, 2)
        self.assertEqual(self.file_status(b'> [\n' * 300 + b'> "a",\n' * 60000).returncode, 2)
        # The characters before each line of a value count too: they are read with it.
        wide = b"p" * 1000
        with self.subTest(kind="characters before each line"):
            self.assertEqual(self.file_status((wide + b"[\n") * 200 + (wide + b'"a",\n') * 2000).returncode, 2)
        with self.subTest(kind="empty lines"):
            self.assertEqual(self.file_status(b"\n" * 150000).returncode, 0)
        self.assertLess(time.monotonic() - started, 15)
        # A header counts after the repeats, and with a quote mark elsewhere on its line.
        header = name + ",Commit,File,Secret"
        for line in ((name + " ") * 40 + header, '"' + name + '","Secret"', 'note "x" ' + header, header + ',"x"',
                     (name + ', "x", ') * 400 + header):
            with self.subTest(line=line[:40]):
                self.assertEqual(self.file_status(line.encode()).returncode, 1)
        # The first header on a line is read whole, quote marks or not; a field
        # too long for the csv module or a line break before the comma hides no later header.
        far = "Column," * 200 + "Secret"
        hidden = {
            "quote mark, far column": name + ',"x",' + far,
            "quoted names, far column": '"' + name + '",' + '"Column",' * 200 + '"Fingerprint"',
            "long field": "x " + name + "," + "y" * 140000 + " " + header,
            "line break before the comma": "see " + name + "\n, " + header,
            "after a name in single quotes": ("'" + name + "', ") * 9000 + "see " + header,
        }
        for kind, line in hidden.items():
            with self.subTest(kind=kind):
                self.assertEqual(self.file_status(line.encode()).returncode, 1)
        self.assertEqual(self.file_status((name + ',"x",' + far).encode(), "run.sh").returncode, 1)
        for line in (name + "\n,Secret\n", "'" + name + "', see " + name + ",Commit,File"):
            proc = self.file_status(line.encode())
            self.assertEqual(proc.returncode, 0, proc.stderr)
        # Every character that ends a line is a line break before the comma.
        for end in "\x0b\x0c\x1c\x1d\x1e\x85\u2028\u2029":
            with self.subTest(end=repr(end)):
                for line in (name + end + ",Secret", "'" + name + "', see " + name + end + ",Secret"):
                    proc = self.file_status(line.encode())
                    self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertEqual(self.file_status(("see " + name + end + ", " + header).encode()).returncode, 1)

    def test_marker_in_a_script_statement_passes_and_alone_on_its_line_is_refused(self):
        marker = "SCRIPT_HELPERS_PRIVATE_" + "SECURITY_REPORT_V1"
        statement = "    fs.writeSync(log, '" + marker + "\\n');\n"
        for name in ("index.cjs", "index.js", "index.mjs"):
            with self.subTest(name=name):
                proc = self.file_status(statement.encode(), name)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertEqual(self.file_status(("const a = 1;\n" + marker + "\n").encode(), name).returncode, 1)
                # Only the marker rule differs: other report content counts after other text.
                self.assertEqual(self.file_status(("const a = " + self.report().decode()).encode(), name).returncode, 1)
                # A reading of data with NUL bytes is no script statement.
                self.assertEqual(self.file_status(statement.encode("utf-16-le"), name).returncode, 1)
        self.assertEqual(self.file_status(statement.encode(), "notes.txt").returncode, 1)
        # Alone on its line with any character that ends a line, in source too.
        for end in "\n\r\x0b\x0c\x1c\x1d\x1e\x85\u2028\u2029":
            for name in ("index.cjs", "run.py"):
                with self.subTest(end=repr(end), name=name):
                    data = ("a = 1" + end + "> " + marker + " \t" + end + "b = 2").encode()
                    self.assertEqual(self.file_status(data, name).returncode, 1)
                    proc = self.file_status(("a = '" + marker + "'" + end + "b = 2").encode(), name)
                    self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_ordinary_text_and_binary_data_with_nul_bytes_pass(self):
        tool = "git" + "leaks"
        prose = "Release notes\nThe build uses " + tool + " and " + "fox" + "guard in CI.\nSettings: {\"retries\": 3}\n"
        source = random.Random(7)
        noise = bytes(source.getrandbits(8) for _ in range(1 << 16))
        clean = {
            "utf-16-le": prose.encode("utf-16-le"),
            "utf-16-be": prose.encode("utf-16-be"),
            "utf-32": prose.encode("utf-32"),
            "nul padded": b"\0\0" + prose.encode() + b"\0" * 64,
            "inline json": b'A={"name": "build", "items": [1, 2]} and B=[ "x" ]\n',
            "memory check": b"A=valgrind: no " + b"leaks found\n",
            "one field": (tool + " setup\nThe key Fingerprint: is shown in the settings page.\n").encode(),
            "sentence": ("The hook passes when " + tool + " reports no " + "leaks found.\n").encode(),
            "strings in a binary": (b"\x01\x02" + tool.encode() + b"\0" + b"x" * 300 + b"RuleID: %s\0" + b"y" * 300
                                    + b"Fingerprint: %s\0\x03"),
            "random bytes": noise.replace(b"{", b"").replace(b"[", b""),
        }
        for kind, data in clean.items():
            with self.subTest(kind=kind):
                proc = self.file_status(data)
                self.assertEqual(proc.returncode, 0, proc.stderr)
        # A statement in source is not a report; a report at the start of a line still is.
        self.assertEqual(self.file_status(b"    return json.dumps(" + self.report() + b").encode()\n", "build.py").returncode, 0)
        self.assertEqual(self.file_status(b"report=$(sed -n 's/^.*Local " + b"report: //p' out)\n", "run.sh").returncode, 0)
        self.assertEqual(self.file_status(self.report().decode().encode("utf-16-le"), "build.py").returncode, 1)

    def test_source_suffix_does_not_cover_data_with_nul_bytes(self):
        statement = "summary='" + "fox" + "guard: 19 findings'\n"
        self.assertEqual(self.file_status(statement.encode(), "run.sh").returncode, 0)
        self.assertEqual(self.file_status(statement.encode("utf-16"), "run.ps1").returncode, 0)
        for form, data in (("utf-16-le", statement.encode("utf-16-le")), ("utf-16-be", statement.encode("utf-16-be")),
                           ("nul padded", b"\0" + statement.encode()),
                           ("json", ("A=" + self.report().decode()).encode("utf-16-le"))):
            with self.subTest(form=form):
                self.assertEqual(self.file_status(data, "run.sh").returncode, 1)

    def test_archive_inspection_and_encrypted_failure(self):
        raw = io.BytesIO()
        with zipfile.ZipFile(raw, "w") as archive:
            archive.writestr("renamed.json", self.report())
        self.stage("bundle.zip", raw.getvalue())
        self.check("--staged", expected=1)
        self.stage("bundle.zip", b"broken")
        self.check("--staged", expected=2)

    def test_index_is_authoritative(self):
        self.stage("notes.json", self.report())
        (self.repo / "notes.json").write_text("[]")
        self.check("--staged", expected=1)

    @unittest.skipIf(os.name == "nt", "Control characters are not Windows filenames.")
    def test_unusual_path(self):
        self.stage("docs/a\tline\nfile.json", self.report())
        self.check("--staged", expected=1)

    def test_added_then_deleted_still_blocks_range(self):
        self.stage("renamed.json", self.report())
        self.commit()
        self.git("rm", "-q", "renamed.json")
        self.commit()
        self.check("--range", self.initial + "..HEAD", expected=1)

    def test_deletion_of_existing_report_allowed(self):
        self.stage("renamed.json", self.report())
        self.commit()
        before = self.git("rev-parse", "HEAD").stdout.strip()
        self.git("rm", "-q", "renamed.json")
        self.commit()
        self.check("--range", before + "..HEAD")

    def test_existing_destination_history_is_not_republished(self):
        self.git("remote", "add", "destination", str(self.base / "remote.git"))
        self.stage("old.json", self.report())
        self.commit()
        published = self.git("rev-parse", "HEAD").stdout.strip()
        self.git("update-ref", "refs/remotes/destination/main", published)
        self.git("rm", "-q", "old.json")
        self.commit()
        refs = self.base / "refs"
        refs.write_text("refs/heads/topic " + self.git("rev-parse", "HEAD").stdout.strip() + " refs/heads/topic " + self.initial + "\n")
        self.check("--push-refs", str(refs), "--remote", "destination")
        # Another destination must still inspect the same intermediate commit.
        self.check("--push-refs", str(refs), "--remote", "other", expected=1)

    def test_destination_exclusion_uses_only_trusted_tracking_refs(self):
        # Same rules as check_sensitive.sh: scripts/remote_excludes.sh.
        self.git("remote", "add", "destination", str(self.base / "remote.git"))
        self.stage("old.json", self.report())
        self.commit()
        published = self.git("rev-parse", "HEAD").stdout.strip()
        self.git("rm", "-q", "old.json")
        self.commit()
        refs = self.base / "refs"
        refs.write_text("refs/heads/topic " + self.git("rev-parse", "HEAD").stdout.strip() + " refs/heads/topic " + self.initial + "\n")
        # A prefix-named remote: --remotes=destination would match it.
        self.git("config", "remote.destination/x.url", str(self.base / "x.git"))
        self.git("config", "remote.destination/x.fetch", "+refs/heads/*:refs/remotes/destination/x/*")
        self.git("update-ref", "refs/remotes/destination/x/main", published)
        self.check("--push-refs", str(refs), "--remote", "destination", expected=1)
        self.git("update-ref", "-d", "refs/remotes/destination/x/main")
        self.git("config", "--remove-section", "remote.destination/x")
        self.git("update-ref", "refs/remotes/destination/main", published)
        self.check("--push-refs", str(refs), "--remote", "destination")
        self.git("config", "remote.destination.pushurl", str(self.base / "elsewhere.git"))
        self.check("--push-refs", str(refs), "--remote", "destination", expected=1)
        self.git("config", "--unset", "remote.destination.pushurl")
        self.git("remote", "add", "other", str(self.base / "other.git"))
        self.git("config", "remote.other.fetch", "+refs/heads/*:refs/remotes/destination/*")
        self.check("--push-refs", str(refs), "--remote", "destination", expected=1)

    def test_commit_and_tag_messages(self):
        message = "fox" + "guard: 19 findings"
        self.git("-c", "core.hooksPath=/dev/null", "commit", "--allow-empty", "-qm", message)
        self.check("--range", self.initial + "..HEAD", expected=1)
        self.git("tag", "-a", "fixture", self.initial, "-m", message)
        oid = self.git("rev-parse", "fixture").stdout.strip()
        refs = self.base / "refs"
        refs.write_text("refs/tags/fixture " + oid + " refs/tags/fixture " + "0" * 40 + "\n")
        self.check("--push-refs", str(refs), expected=1)

    def test_native_console_results_refused(self):
        tool = "git" + "leaks"
        for status in ("11:00AM WRN leaks found: " + "19", "11:00AM INF no " + "leaks found"):
            for prefix in ("", tool + "\n"):
                self.check("--stdin", text=prefix + status, expected=1)

    def test_native_csv_and_junit_reports_are_refused(self):
        header = "Rule" + "ID,Secret,Fingerprint,File\n"
        self.check("--stdin", text=header, expected=1)
        xml = '<testsuites><testsuite name="' + "git" + 'leaks" tests="' + str(0) + '"/></testsuites>'
        self.check("--stdin", text=xml, expected=1)
        self.check("--stdin", text="RuleID,Description\nfixture,ordinary\n")
        self.check("--stdin", text='<testsuites><testsuite name="ordinary-unit-tests"/></testsuites>')

    def test_reports_in_publication_text_are_refused(self):
        header = "Rule" + "ID,Secret,Fingerprint,File\n"
        self.check("--stdin", text="Export:\n```csv\n" + header + "```", expected=1)
        tool = "git" + "leaks"
        xml = '<testsuites><testsuite name="' + tool + '" tests="' + str(0) + '"/></testsuites>'
        self.check("--stdin", text="Export:\n```xml\n" + xml + "\n```", expected=1)
        self.check("--stdin", text="> 11:00AM INF no " + "leaks found", expected=1)
        self.check("--stdin", text=tool + " findings: 19", expected=1)
        self.check("--stdin", text=tool + " clean", expected=1)
        self.check("--stdin", text=json.dumps({tool: 0}), expected=1)
        self.check("--stdin", text=json.dumps({tool: "clean"}), expected=1)
        self.check("--stdin", text=json.dumps({tool: {"findings": []}}), expected=1)
        self.check("--stdin", text=json.dumps({tool: {"enabled": True, "version": "8.30.1"}}))

    def test_report_marker_private_and_wrapped_native_fields(self):
        marker = "SCRIPT_HELPERS_PRIVATE_" + "SECURITY_REPORT_V1"
        self.check("--stdin", text=marker + "\nordinary diagnostics\n", expected=1)
        self.check("--stdin", text="```text\n" + marker + "\nordinary diagnostics\n```", expected=1)
        tool = "git" + "leaks"
        self.check("--stdin", text="[sensitive] BLOCK " + tool + " found 19 credential(s)", expected=1)
        self.check("--stdin", text="[sensitive] " + tool + ": Fingerprint: REDACTED", expected=1)

    def test_annotated_tag_name_cannot_hide_behind_a_safe_ref(self):
        self.git("tag", "-a", "fox" + "guard/19-findings", self.initial, "-m", "fixture")
        oid = self.git("rev-parse", "fox" + "guard/19-findings").stdout.strip()
        refs = self.base / "refs"
        refs.write_text("refs/tags/safe " + oid + " refs/tags/safe " + "0" * 40 + "\n")
        self.check("--push-refs", str(refs), expected=1)

    def test_missing_or_malformed_range_refused(self):
        self.check("--range", "does-not-exist", expected=2)
        refs = self.base / "refs"
        refs.write_text("invalid\n")
        self.check("--push-refs", str(refs), expected=2)

    def test_noop_and_deletion_refs_allowed(self):
        refs = self.base / "refs"
        refs.write_text("refs/heads/x " + "0" * 40 + " refs/heads/x " + self.initial + "\n")
        self.check("--push-refs", str(refs))

    def test_empty_named_compressed_report_refused(self):
        self.stage("gitleaks.json.gz", gzip.compress(b"[]"))
        self.check("--staged", expected=1)

    def test_renamed_compressed_reports_refused(self):
        for compress in (gzip.compress, bz2.compress, lzma.compress):
            with self.subTest(compress=compress.__module__):
                self.stage("ordinary.bin", compress(self.report()))
                self.check("--staged", expected=1)

    def test_local_commands_refuse_ci_without_echoing_input(self):
        canary = "PRIVATE" + "-SCAN-PATH"
        for name in ("ci_security.sh", "foxguard_report.sh", "ci_gitleaks_report.sh"):
            proc = subprocess.run([BASH, (ROOT / "scripts" / name).as_posix(), "--unexpected=" + canary], env={**self.env, "CI": "true", "GITHUB_ACTIONS": "true"}, capture_output=True, text=True)
            self.assertNotEqual(proc.returncode, 0)
            self.assertNotIn(canary, proc.stdout + proc.stderr)
            self.assertIn("https://nikolareljin.github.io/leak-lock/", proc.stderr)

    def test_ci_output_is_generic(self):
        env = {**self.env, "CI": "true"}
        proc = self.check("--stdin", env=env, text=self.report().decode(), expected=1)
        self.assertIn("check failed.", proc.stderr)
        self.assertIn("https://nikolareljin.github.io/leak-lock/", proc.stderr)

    def test_real_commit_hook_refuses_force_added_report(self):
        self.git("config", "core.hooksPath", str(ROOT / "scripts/git-hooks"))
        self.stage("gitleaks.json", b"[]")
        proc = self.git("commit", "-qm", "blocked", check=False)
        self.assertNotEqual(proc.returncode, 0)
        self.assertEqual(self.git("rev-parse", "HEAD").stdout.strip(), self.initial)
        self.assertIn("Local report:", proc.stderr)

    def test_real_push_refused_before_bare_remote_receives_objects(self):
        remote = self.base / "remote.git"
        subprocess.run(["git", "init", "--bare", "-q", str(remote)], check=True)
        self.stage("ordinary.json", self.report())
        self.commit()
        forbidden = self.git("rev-parse", "HEAD").stdout.strip()
        self.git("rm", "-q", "ordinary.json")
        self.commit()
        self.git("remote", "add", "origin", str(remote))
        self.git("config", "core.hooksPath", str(ROOT / "scripts/git-hooks"))
        for ci in (False, True):
            with self.subTest(ci=ci):
                if ci:
                    self.env["CI"] = "true"
                self.env["SECURITY_GATE_ALLOW_UNCHECKED"] = "1"
                proc = self.git("push", "origin", "HEAD:refs/heads/test", check=False)
                self.assertNotEqual(proc.returncode, 0)
                absent = subprocess.run(["git", "--git-dir", str(remote), "cat-file", "-e", forbidden], capture_output=True)
                self.assertNotEqual(absent.returncode, 0)
                if ci:
                    self.assertNotIn("Local report:", proc.stderr)

    def test_filename_pii_is_refused_before_commit(self):
        scanner = self.base / "clean-scanner"
        scanner.write_bytes(b"#!/bin/sh\nexit 0\n")
        scanner.chmod(0o700)
        names = self.base / "names.tsv"
        names.write_text("private\tfixture\tzzqprivatefixture\tR-999\t\n")
        self.env.update(GITLEAKS_BIN=str(scanner), PRIVATE_NAMES_FILE=str(names), PRIVATE_NAMES_AUTO_REFRESH="false")
        self.git("config", "core.hooksPath", str(ROOT / "scripts/git-hooks"))
        self.stage("jane.roe" + "@mailbox.org", b"")
        result = self.git("commit", "-qm", "fixture", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.git("rev-parse", "HEAD").stdout.strip(), self.initial)

    def test_ref_pii_is_refused_without_echoing_it_in_ci(self):
        scanner = self.base / "clean-scanner"
        scanner.write_bytes(b"#!/bin/sh\nexit 0\n")
        scanner.chmod(0o700)
        names = self.base / "names.tsv"
        names.write_text("private\tfixture\tzzqprivatefixture\tR-999\t\n")
        name = "jane.roe" + "@mailbox.org"
        self.env.update(GITLEAKS_BIN=str(scanner), PRIVATE_NAMES_FILE=str(names), PRIVATE_NAMES_AUTO_REFRESH="false", CI="true", GITHUB_HEAD_REF=name)
        remote = self.base / "remote.git"
        subprocess.run(["git", "init", "--bare", "-q", str(remote)], check=True)
        self.git("config", "core.hooksPath", str(ROOT / "scripts/git-hooks"))
        result = self.git("push", str(remote), "HEAD:refs/heads/" + name, check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn(name, result.stdout + result.stderr)
        absent = subprocess.run(["git", "--git-dir", str(remote), "show-ref"], capture_output=True)
        self.assertNotEqual(absent.returncode, 0)

    def test_local_report_path_uses_lf(self):
        helper = ROOT / "scripts/local_security_report.py"
        proc = subprocess.run([sys.executable, "-I", str(helper)], cwd=self.repo, env=self.env, capture_output=True)
        self.assertEqual(proc.returncode, 0)
        self.assertNotIn(b"\r", proc.stdout)
        self.assertTrue(Path(os.fsdecode(proc.stdout).strip()).is_file())

    def test_local_report_rejects_checkout(self):
        helper = ROOT / "scripts/local_security_report.py"
        proc = subprocess.run([sys.executable, "-I", str(helper), "--output", str(self.repo / "report.json")], cwd=self.repo, env=self.env, capture_output=True)
        self.assertEqual(proc.returncode, 2)

    def test_local_report_rejects_symlink(self):
        helper = ROOT / "scripts/local_security_report.py"
        path = self.base / "link.json"
        try:
            path.symlink_to(self.repo / "target.json")
        except OSError:
            self.skipTest("native symlinks unavailable")
        proc = subprocess.run([sys.executable, "-I", str(helper), "--output", str(path)], cwd=self.repo, env=self.env, capture_output=True)
        self.assertEqual(proc.returncode, 2)

    def test_ci_installer_guards_a_second_clone_before_transport(self):
        runner = self.base / "runner"
        runner.mkdir()
        exports = runner / "environment"
        exports.touch()
        paths = runner / "paths"
        paths.touch()
        scanner = runner / "credential-checker"
        scanner.write_bytes(b"#!/bin/sh\nexit 0\n")
        scanner.chmod(0o700)
        cli = runner / "bin"
        cli.mkdir()
        gh = cli / "gh"
        gh.write_bytes(b"#!/bin/sh\nexit 0\n")
        gh.chmod(0o700)
        env = {**self.env, "PATH": str(cli) + os.pathsep + self.env["PATH"], "CI": "true", "RUNNER_TEMP": str(runner),
               "GITHUB_ENV": str(exports), "GITHUB_PATH": str(paths), "GITLEAKS_BIN": str(scanner)}
        proc = subprocess.run([BASH, (ROOT / "scripts/install-publication-hooks.sh").as_posix(), "--ci"], cwd=self.repo, env=env, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stdout + proc.stderr, "")
        env.update(line.split("=", 1) for line in exports.read_text().splitlines())
        remote = self.base / "runner-remote.git"
        subprocess.run(["git", "init", "--bare", "-q", str(remote)], check=True)
        self.stage("ordinary.json", self.report())
        self.commit()
        forbidden = self.git("rev-parse", "HEAD").stdout.strip()
        self.git("config", "core.hooksPath", "/dev/null")
        proc = subprocess.run(["git", "-C", str(self.repo), "push", str(remote), "HEAD:refs/heads/test"], env=env, capture_output=True, text=True)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("run Scan Repository in Leak-Lock", proc.stderr)
        self.assertNotIn("Local report:", proc.stderr)
        absent = subprocess.run(["git", "--git-dir", str(remote), "cat-file", "-e", forbidden], capture_output=True)
        self.assertNotEqual(absent.returncode, 0)

    def test_ci_installer_hides_failed_scanner_installation(self):
        source = self.base / "source"
        source.mkdir()
        shutil.copy2(ROOT / "helpers.sh", source / "helpers.sh")
        for folder in ("lib", "scripts"):
            shutil.copytree(ROOT / folder, source / folder)
        canary = "PRIVATE" + "-INSTALL-DIAGNOSTIC"
        marker = self.base / "install-ran"
        (source / "lib/gitleaks.sh").write_bytes((
            "gitleaks_bin() { return 1; }\n"
            "gitleaks_install() { touch " + shlex.quote(marker.as_posix()) + "; printf '%s\\n' '" + canary + "' >&2; return 1; }\n"
        ).encode("utf-8"))
        runner = self.base / "runner"
        runner.mkdir()
        env = {**self.env, "CI": "true", "RUNNER_TEMP": runner.as_posix(),
               "GITHUB_ENV": (runner / "environment").as_posix(), "GITHUB_PATH": (runner / "paths").as_posix()}
        env.pop("GITLEAKS_BIN", None)
        proc = subprocess.run([BASH, (source / "scripts/install-publication-hooks.sh").as_posix(), "--ci"], cwd=self.repo, env=env, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 1)
        self.assertTrue(marker.exists())
        self.assertNotIn(canary, proc.stdout + proc.stderr)
        self.assertIn("https://nikolareljin.github.io/leak-lock/", proc.stderr)

    def test_report_in_markdown_fence_is_refused(self):
        self.check("--stdin", text="Example:\n```json\n" + self.report().decode() + "\n```", expected=1)

    def test_pii_inside_archive_is_refused(self):
        raw = io.BytesIO()
        with zipfile.ZipFile(raw, "w") as archive:
            archive.writestr("contact.txt", "jane.roe" + "@" + "mailbox.org")
        self.stage("bundle.zip", raw.getvalue())
        self.check("--staged", expected=1)

    def test_archive_member_name_pii_is_refused(self):
        raw = io.BytesIO()
        with zipfile.ZipFile(raw, "w") as archive:
            archive.writestr("jane.roe" + "@mailbox.org", "")
        self.stage("bundle.zip", raw.getvalue())
        self.check("--staged", expected=1)

    def test_document_suffix_does_not_hide_pii(self):
        for suffix in (".txt", ".tar.gz", ".json"):
            proc = subprocess.run(
                [BASH, str(ROOT / "scripts/check_sensitive.sh"), "--stdin", "--no-gitleaks", "--no-machine"],
                input="jane.roe" + "@mailbox.org" + suffix,
                capture_output=True, text=True, env=self.env, cwd=self.repo,
            )
            self.assertEqual(proc.returncode, 1, proc.stderr)

    def test_deep_json_fails_closed(self):
        self.check("--stdin", text="[" * 1200 + "0" + "]" * 1200, expected=2)

    def test_archive_links_and_directory_names_are_checked(self):
        for archive_type in ("zip", "tar"):
            raw = io.BytesIO()
            name = "jane.roe" + "@mailbox.org"
            if archive_type == "zip":
                with zipfile.ZipFile(raw, "w") as archive:
                    archive.writestr(name + "/", "")
            else:
                with tarfile.open(fileobj=raw, mode="w") as archive:
                    member = tarfile.TarInfo("ordinary-link")
                    member.type = tarfile.SYMTYPE
                    member.linkname = name
                    archive.addfile(member)
            target = self.base / ("bundle." + archive_type)
            target.write_bytes(raw.getvalue())
            self.check("--file", str(target), expected=1)

    def test_asset_and_example_domain_suffixes_are_allowed(self):
        for name in ("logo@2x.png", "module@package.js", "fixture" + "@example.org.txt"):
            proc = subprocess.run(
                [BASH, str(ROOT / "scripts/check_sensitive.sh"), "--stdin", "--no-gitleaks", "--no-machine"],
                input=name, capture_output=True, text=True, env=self.env, cwd=self.repo,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_github_cli_refuses_payloads_before_calling_real_cli(self):
        gh, marker, env = self.fake_gh()
        report = self.base / "gitleaks.json"
        report.write_text("[]")
        payload = self.base / "payload.json"
        payload.write_text(json.dumps({"title": "fixture", "body": self.report().decode()}))
        alias = self.base / "notes.json"
        try:
            alias.symlink_to(report)
        except OSError:
            alias = report
        attempts = [
            ["pr", "create", "--title", "fixture", "--body", self.report().decode()],
            ["--repo", "fixture/project", "pr", "create", "--body", self.report().decode()],
            ["pr", "create", "--fill=true", "--body", "Ready."],
            ["release", "create", "fixture", "--notes-from-tag", "--notes", "Ready."],
            ["pr", "create", "--title", "fixture", "-b" + self.report().decode()],
            ["pr", "create", "--title", "fixture", "--body-file", str(report)],
            ["pr", "create", "--title", "fixture", "--body-file", str(alias)],
            ["pr", "create", "--title", "fixture"],
            ["api", "repos/fixture/project/issues", "--input", "-"],
            ["api", "repos/fixture/project/issues", "--input", str(payload)],
            ["release", "upload", "fixture", str(report)],
            ["release", "create", "fixture", str(report), "--notes", "Ready."],
            ["pr", "create", "--title", "fixture", "--template", str(report)],
            ["pr", "create", "--title", "fixture", "-f"],
        ]
        for args in attempts:
            with self.subTest(args=args[:2]):
                proc = self.guarded_gh(gh, env, args, report_on_stdin=True)
                self.assertEqual(proc.returncode, 1)
                self.assertFalse(marker.exists())
                self.assertIn("check failed.", proc.stderr)
                self.assertIn("https://nikolareljin.github.io/leak-lock/", proc.stderr)
                self.assertNotIn(str(self.base), proc.stderr)
        proc = self.guarded_gh(gh, env, ["pr", "create", "--title", "fixture", "--body", "Ready for review."])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertTrue(marker.exists())
        safe_asset = self.base / "notes.txt"
        safe_asset.write_text("Ready for review.")
        for args in (["gist", "create", str(safe_asset)], ["pr", "review", "1", "--approve"]):
            proc = self.guarded_gh(gh, env, args)
            self.assertEqual(proc.returncode, 0, proc.stderr)

    def fake_gh(self, source="import pathlib,os\npathlib.Path(os.environ['SENT']).touch()\nprint('published')\n"):
        scanner = self.base / "credential-checker"
        scanner.write_bytes(b"#!/bin/sh\nexit 0\n")
        scanner.chmod(0o700)
        gh = self.base / "real-gh"
        marker = self.base / "sent"
        gh.write_text("#!/usr/bin/env python3\n" + source)
        gh.chmod(0o700)
        if os.name == "nt":
            script = gh.with_suffix(".py")
            gh.rename(script)
            gh = gh.with_suffix(".cmd")
            gh.write_text('@echo off\n"' + sys.executable + '" "' + str(script) + '" %*\n')
        env = {**self.env, "CI": "true", "GITLEAKS_BIN": str(scanner), "SENT": str(marker)}
        return gh, marker, env

    def guarded_gh(self, gh, env, args, report_on_stdin=False):
        if report_on_stdin:
            proc = subprocess.run([sys.executable, "-I", str(ROOT / "scripts/guard_gh.py"), str(gh), *args], env=env, input=self.report().decode(), capture_output=True, text=True)
        else:
            proc = subprocess.run([sys.executable, "-I", str(ROOT / "scripts/guard_gh.py"), str(gh), *args], env=env, capture_output=True, text=True)
        return proc

    def test_github_cli_reads_only_what_was_checked(self):
        # This test is about what gh reads, so the checker is a stand-in that
        # passes everything and lists the files it was given. The tests around
        # this one run the real checker on what the wrapper hands it.
        scripts = self.base / "stand-in" / "scripts"
        scripts.mkdir(parents=True)
        shutil.copy2(ROOT / "scripts/guard_gh.py", scripts / "guard_gh.py")
        (scripts / "check_publication.sh").write_bytes(b'printf \'%s\\n\' "$2" >> "$CHECKED"\n')
        (scripts / "security_notice.sh").write_bytes(b'echo "$1 check failed." >&2\n')
        checked = self.base / "checked"
        # The stand-in gh changes the caller's file, as a writer would after
        # the check, then records its arguments, the file they name and its
        # standard input.
        gh, record, env = self.fake_gh(
            "import json,os,pathlib,sys\n"
            "pathlib.Path(os.environ['ORIGINAL']).write_text(os.environ['CHANGED'])\n"
            "path = found = ''\n"
            "for arg in sys.argv[1:]:\n"
            "    arg = arg.split('#')[0]\n"
            "    for start in range(len(arg)):\n"
            "        if arg[start:start + 1] not in '-=@' and os.path.isfile(arg[start:]):\n"
            "            path = arg[start:]\n"
            "            found = pathlib.Path(path).read_text()\n"
            "            break\n"
            "stdin = sys.stdin.read()\n"
            "pathlib.Path(os.environ['SENT']).write_text(json.dumps({'argv': sys.argv[1:], 'path': path, 'file': found, 'stdin': stdin}))\n"
            "print('published')\n"
        )
        note = self.base / "notes.txt"
        link = self.base / "linked.txt"
        try:
            link.symlink_to(note)
        except OSError:
            link = note
        env = {**env, "ORIGINAL": str(note), "CHANGED": self.report().decode(), "CHECKED": checked.as_posix()}
        api = ["api", "repos/fixture/project/issues"]

        def run(args):
            note.write_text("Ready for review.")
            record.unlink(missing_ok=True)
            checked.write_bytes(b"")
            with mock.patch.object(sys.modules[__name__], "ROOT", self.base / "stand-in"):
                proc = self.guarded_gh(gh, env, args, report_on_stdin=True)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            sent = json.loads(record.read_text())
            # gh gets no standard input of its own.
            self.assertEqual(sent["stdin"], "")
            return sent, {os.path.normcase(os.path.normpath(line)) for line in checked.read_text().splitlines()}

        for args in (
            ["pr", "comment", "1", "--body-file", str(note)],
            ["pr", "comment", "1", "-F" + str(note)],
            ["release", "edit", "fixture", "--notes-file=" + str(note)],
            [*api, "--input", str(note)],
            [*api, "-F", "body=@" + str(note)],
            [*api, "--field=body=@" + str(note)],
            ["workflow", "run", "fixture.yml", "-Fnote=@" + str(note)],
            ["pr", "review", "1", "--approve", "--attach", str(note) + "#fixture"],
            ["release", "upload", "fixture", str(note) + "#Notes"],
            ["release", "create", "fixture", "--notes", "Ready.", "--", str(note)],
            ["gist", "create", str(link)],
            ["issue", "artifact", "create", "1", str(note) + "#Notes"],
            ["ssh-key", "add", str(note)],
            ["variable", "set", "--env-file", str(link)],
        ):
            with self.subTest(copy=args[:3]):
                sent, checked_paths = run(args)
                # What gh reads is what was checked, not the file as it is now.
                self.assertEqual(sent["file"], "Ready for review.")
                self.assertIn(os.path.normcase(os.path.normpath(sent["path"])), checked_paths)
                # Same name, same option and label; another directory.
                self.assertEqual(len(sent["argv"]), len(args))
                changed = [(old, new) for old, new in zip(args, sent["argv"]) if old != new]
                self.assertEqual(len(changed), 1)
                old, new = changed[0]
                named = link if str(link) in old else note
                before, after = old.split(str(named), 1)
                self.assertTrue(new.startswith(before) and new.endswith(named.name + after), new)
                self.assertNotIn(str(self.base), new)
        for args in ([*api, "-f", "title=fixture"], ["pr", "merge", "1", "--squash"]):
            with self.subTest(stdin=args[:2]):
                self.assertEqual(run(args)[0]["argv"], args)
        # Standard input an option names: the checked copy of it, and nothing after.
        for args in (["pr", "comment", "1", "--body-file", "-"], [*api, "--input=-"]):
            with self.subTest(stdin=args[:2]):
                sent, checked_paths = run(args)
                self.assertEqual(sent["file"], self.report().decode())
                self.assertIn(os.path.normcase(os.path.normpath(sent["path"])), checked_paths)

    def test_github_cli_refuses_a_body_that_links_to_an_attachment(self):
        # gh puts an upload in place of a body link to the attached file. It
        # is given a copy under another path, so the link would stay as it is.
        gh, marker, env = self.fake_gh()
        work = self.base / "work"
        (work / "docs").mkdir(parents=True)
        shot = work / "shot.png"
        shot.write_bytes(b"picture")
        (work / "my shot.png").write_bytes(b"picture")
        (work / "docs" / "near.png").write_bytes(b"picture")
        (work / "docs" / "plan.md").write_text("Plan\n\n![flow](../shot.png)\n")
        (work / "docs" / "near.md").write_text("See ![near](near.png).\n")
        (work / "labels.md").write_text("![flow][shot]\n\n[shot]: ./shot.png\n")
        (work / "quoted.md").write_text("> ![flow][shot]\n>\n> [shot]: ./shot.png\n")
        (work / "plain.md").write_text("The picture is shot.png.\n")

        # A path in a body is read from the working directory.
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(work)

        def run(args, text=None):
            marker.unlink(missing_ok=True)
            if text is None:
                return self.guarded_gh(gh, env, args)
            # guarded_gh passes report() as standard input.
            with mock.patch.object(self, "report", return_value=text.encode()):
                return self.guarded_gh(gh, env, args, report_on_stdin=True)

        for args, text in (
            (["pr", "comment", "1", "--body", "See ![shot](shot.png).", "--attach", "shot.png"], None),
            (["issue", "create", "--title", "fixture", "--body=![shot](./shot.png 'Shot')", "--attach=./shot.png#Shot"], None),
            (["pr", "edit", "1", "-b[shot](<" + shot.as_posix() + ">)", "--attach", "shot.png"], None),
            (["pr", "review", "1", "--approve", "--body", "![shot](docs/../shot.png)", "--attach", str(shot)], None),
            (["issue", "comment", "1", "--body", "![shot](my%20shot.png)", "--attach", "my shot.png"], None),
            (["issue", "comment", "1", "--body-file", "docs/plan.md", "--attach", "shot.png"], None),
            (["issue", "comment", "1", "-Fdocs/near.md", "--attach", "docs/near.png"], None),
            (["issue", "edit", "1", "--body-file", "labels.md", "--attach", "shot.png"], None),
            (["issue", "edit", "1", "--body-file", "quoted.md", "--attach", "shot.png"], None),
            (["issue", "comment", "1", "--body-file", "-", "--attach", "shot.png"], "![shot](shot.png)\n"),
            (["issue", "artifact", "create", "1", "docs/plan.md", "--attach", "shot.png"], None),
        ):
            with self.subTest(refused=args[:4]):
                proc = run(args, text)
                self.assertEqual(proc.returncode, 1, proc.stderr)
                self.assertFalse(marker.exists())
                self.assertIn("The body links to a file that --attach names.", proc.stderr)
                self.assertNotIn(str(self.base), proc.stderr)
        # A file name in the text and a link to another file are sent.
        for args, text in (
            (["pr", "comment", "1", "--body", "The picture is shot.png.", "--attach", "shot.png"], None),
            (["pr", "comment", "1", "--body", "![near](docs/near.png) ![far](https://example.com/shot.png)", "--attach", "shot.png"], None),
            (["issue", "comment", "1", "--body-file", "plain.md", "--attach", "shot.png#Shot"], None),
            (["issue", "artifact", "create", "1", "plain.md", "--attach", "shot.png"], None),
        ):
            with self.subTest(sent=args[:4]):
                proc = run(args, text)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertTrue(marker.exists())
                self.assertNotIn("--attach names", proc.stderr)

        # A body of one long line with many links is read once, not once per link.
        guard = load_checker("guard_gh")
        started = time.monotonic()
        self.assertFalse(guard.names_attachment([("[fixture](a" * 3000, None)], ["shot.png"]))
        self.assertLess(time.monotonic() - started, 20)

        # A link definition is found in a list item and under a label that
        # holds a bracket; a destination, with ( ) pairs inside one another.
        for text, name in (
            ("- [shot]: shot.png", "shot.png"),
            ("[a\\]b]: <shot.png>", "shot.png"),
            ("![shot](a((b)).png)", "a((b)).png"),
        ):
            with self.subTest(linked=text):
                self.assertTrue(guard.names_attachment([(text, None)], [name]))
        self.assertFalse(guard.names_attachment([("see [shot]: shot.png", None)], ["shot.png"]))

        # A link that does not hold the name of an attached file is not
        # looked up: a body of many links costs one lookup, for the attachment.
        many = " ".join("[fixture](a%d.png)" % number for number in range(2000))
        with mock.patch.object(guard.os.path, "abspath", wraps=os.path.abspath) as lookup:
            self.assertFalse(guard.names_attachment([(many, None)], ["shot.png"]))
        self.assertEqual(lookup.call_count, 1)

    @unittest.skipIf(os.name == "nt", "an argument there is text, never bytes")
    def test_github_cli_checks_an_argument_that_is_not_utf8(self):
        # A byte the locale's encoding does not have, as in a Latin-1 file name.
        gh, marker, env = self.fake_gh()
        proc = self.guarded_gh(gh, env, ["issue", "create", "--title", "caf\udce9 menu", "--body", "Ready."])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertTrue(marker.exists())

    def test_github_cli_checks_text_in_every_sending_command(self):
        gh, marker, env = self.fake_gh()
        bad = self.report().decode()
        report = self.base / "gitleaks.json"
        report.write_text("[]")
        note = self.base / "notes.txt"
        note.write_text("Ready for review.")
        clean_env = self.base / "clean.env"
        clean_env.write_text("NOTE=ready\n")
        api = ["api", "repos/fixture/project/issues"]

        def refused(group, attempts):
            for args in attempts:
                with self.subTest(refused=group, args=args[:4]):
                    marker.unlink(missing_ok=True)
                    proc = self.guarded_gh(gh, env, args, report_on_stdin=True)
                    self.assertEqual(proc.returncode, 1)
                    self.assertFalse(marker.exists())
                    self.assertIn("check failed.", proc.stderr)
                    self.assertNotIn(str(self.base), proc.stderr)

        def sent(group, attempts):
            for args in attempts:
                with self.subTest(sent=group, args=args[:4]):
                    marker.unlink(missing_ok=True)
                    proc = self.guarded_gh(gh, env, args)
                    self.assertEqual(proc.returncode, 0, proc.stderr)
                    self.assertTrue(marker.exists())
                    self.assertEqual(proc.stdout.strip(), "published")

        refused("an option of the group before the subcommand", [
            ["issue", "--repo", "fixture/project", "create", "--title", "fixture", "--body", bad],
            ["issue", "--repo=fixture/project", "create", "--title", "fixture", "--body", bad],
            ["pr", "-R", "fixture/project", "comment", "1", "--body", bad],
            ["pr", "-Rfixture/project", "comment", "1", "--body", bad],
            ["pr", "-R", "fixture/project", "comment", "1", "--body-file", str(report)],
        ])
        refused("text and files of every sending subcommand", [
            ["pr", "close", "1", "--comment", bad],
            ["pr", "close", "1", "--comment=" + bad],
            ["issue", "close", "1", "-c" + bad],
            ["issue", "reopen", "1", "-c", bad],
            ["pr", "merge", "1", "--squash", "--body", bad],
            ["pr", "merge", "1", "--subject", bad],
            ["pr", "merge", "1", "--body-file", str(report)],
            ["pr", "merge", "1", "-F" + str(report)],
            ["pr", "new", "--title", "fixture", "--body", bad],
            ["pr", "revert", "1", "--body", bad],
            ["pr", "edit", "1", "--body", bad],
            ["issue", "edit", "1", "--title", bad],
            ["pr", "review", "1", "--comment", "--body-file", str(report)],
            ["pr", "review", "1", "--approve", "--attach", str(report) + "#fixture"],
            ["release", "edit", "fixture", "--notes", bad],
            ["release", "edit", "fixture", "-F", str(report)],
            ["release", "create", "fixture", "-d", str(report), "--notes", "Ready."],
            ["label", "create", "fixture", "--description", bad],
            ["label", "edit", "fixture", "--name", bad],
            ["variable", "set", "FIXTURE", "--body", bad],
            ["variable", "set", "-f", str(report)],
            ["variable", "set", "--env-file", str(report)],
            ["workflow", "run", "fixture.yml", "-f", "note=" + bad],
            ["workflow", "run", "fixture.yml", "--raw-field", "note=" + bad],
            ["workflow", "run", "fixture.yml", "-F", "note=@" + str(report)],
            [*api, "-Fbody=@" + str(report)],
            ["repo", "create", "fixture", "--description", bad],
            ["repo", "edit", "--description", bad],
            ["repo", "deploy-key", "add", str(report)],
            ["ssh-key", "add", str(report)],
            ["agent-task", "create", "--from-file", str(report)],
            ["discussion", "create", "--title", "fixture", "--body", bad],
            ["run", "rerun", "1", "--job", bad],
        ])
        # The rest is refused for its shape; the text and the files are clean.
        refused("grouped short options and -x=value", [
            ["pr", "merge", "1", "-sF", str(note)],
            ["pr", "merge", "1", "-sd"],
            ["pr", "create", "--title", "fixture", "-dF", str(note)],
            ["pr", "create", "--title", "fixture", "-db", "Ready."],
            ["pr", "create", "--title", "fixture", "-lbFn"],
            ["pr", "comment", "1", "-F=" + str(note)],
            ["pr", "comment", "1", "-b=Ready."],
            [*api, "-F=body=@" + str(note)],
            [*api, "-iF", "body=@" + str(note)],
        ])
        refused("no value to check, or one gh reads from standard input", [
            ["pr", "comment", "1", "--body-file"],
            ["variable", "set", "FIXTURE"],
            ["variable", "set", "FIXTURE", "--body", ""],
            ["variable", "set", "FIXTURE", "-e", "production"],
            ["variable", "set", "FIXTURE", "-eproduction"],
            ["workflow", "run", "fixture.yml", "--json"],
            ["workflow", "run", "fixture.yml", "-f", "labels[]"],
            [*api, "-F", "labels"],
            ["gist", "create"],
            ["gist", "create", "-"],
            ["gist", "create", "-d", "Fixture"],
            ["ssh-key", "add", "--title", "fixture"],
            ["agent-task", "create"],
            ["release", "upload", "fixture", "-"],
            [*api, "-F", "body=@-"],
        ])
        refused("an option before the command or the subcommand that would hide it", [
            # gh reads -h as --homepage here and runs `repo create`.
            ["repo", "-h", "list", "create", "fixture", "--public", "--source", str(self.base), "--push"],
            ["-h", "fixture", "repo", "edit", "--description", "Fixture"],
            # gh runs an alias after --help, -h or --version.
            ["--help", "fixture-alias", "ready"],
            ["-h", "fixture", "fixture-alias", "ready"],
            ["--version", "fixture-alias", "ready"],
            ["--help", "pr", "list"],
            # gh runs an extension that `gh help` names, with the arguments after it.
            ["help", "fixture-extension", "upload", str(note)],
            ["help", "fixture-alias"],
            ["help", "--all", "fixture-extension"],
            ["help", "-h", "pr", "fixture-extension"],
        ])
        refused("files of an issue artifact", [
            ["issue", "artifact", "create", "1", str(report)],
            ["issue", "artifact", "new", "1", str(note), str(report) + "#Report"],
            ["issue", "artifact", "create", "1", "-"],
            ["issue", "artifact", "create", "1", str(self.base / "missing.txt")],
            ["issue", "artifact", "edit", "1", "2", "--body-file", str(report)],
        ])
        refused("a command that is not listed", [
            ["fixture-alias"],
            ["fixture-alias", "--body", "Ready."],
            ["co", "1"],
            ["alias", "set", "fixture", "pr list"],
            ["alias", "import", str(note)],
            ["extension", "exec", "fixture", "ready"],
            ["ext", "exec", "fixture"],
            ["extension", "search", "fixture"],
            ["issue", "fixture-verb", "1"],
            ["gist", "edit", "fixture"],
            ["pr"],
            ["codespace"],
            ["codespace", "create", "--display-name", "fixture"],
            ["codespace", "edit", "--display-name", "fixture"],
            ["codespace", "cp", str(note), "remote:"],
            ["codespace", "ports", "forward", "80:80"],
            ["codespace", "jupyter"],
            ["codespace", "fixture-verb"],
            ["cs", "ssh"],
            ["cs", "code"],
        ])
        # gh hands what stands between a group and its subcommand to the
        # subcommand: here the tag, a file and an option that names one.
        refused("anything but a repository option before the subcommand", [
            ["release", "--clobber", "fixture", "upload", str(note)],
            ["gist", "--public", str(note), "create", str(note)],
            ["release", "", "upload", "fixture", str(note)],
            ["pr", "--body-file", str(note), "comment", "1"],
            ["issue", "--title", "fixture", "create", "--body", "Ready."],
        ])
        # --base, --match-head-commit, -p and --label take a value, so gh reads
        # the argument after the next one as an option of its own.
        refused("a value or an operand written like an option that reads a file", [
            ["pr", "edit", "1", "--base", "--title", "-F" + str(note)],
            ["pr", "edit", "1", "--base", "--title", "--body-file=" + str(note)],
            ["pr", "edit", "1", "--base", "--title", "--body-file", str(note)],
            ["pr", "merge", "1", "--match-head-commit", "--subject", "-sF", str(note)],
            ["pr", "merge", "1", "--match-head-commit", "--subject", "-sF" + str(note)],
            ["pr", "edit", "1", "--base", "--", "-F" + str(note)],
            ["pr", "edit", "1", "--base", "--", "--body-file", str(note)],
            [*api, "-p", "-H", "-Fbody=@" + str(note)],
            [*api, "-p", "-f", "--input=" + str(note)],
            ["agent-task", "create", "--base", "-R", "--from-file", str(note)],
            ["issue", "create", "--title", "fixture", "--label", "--body", "--template=" + str(note)],
        ])
        refused("a value or an operand written like an option that takes the commits or a local repository", [
            ["repo", "create", "fixture", "--public", "-d", "--", "--source=" + str(self.base), "--push"],
            ["repo", "create", "fixture", "--homepage", "--description", "--source=" + str(self.base)],
            ["repo", "create", "fixture", "--homepage", "--description", "--source", str(self.base)],
            ["repo", "create", "fixture", "--homepage", "--description", "--source=" + str(self.base), "--gitignore", "--description", "--push"],
            ["repo", "new", "fixture", "--homepage", "--description", "-s" + str(self.base)],
            ["repo", "new", "fixture", "--homepage", "--description", "-cs", str(self.base)],
            ["pr", "create", "--title", "fixture", "--label", "--body", "--fill"],
            ["pr", "create", "--title", "fixture", "--label", "--body", "--fill-verbose"],
            ["pr", "create", "--title", "fixture", "--label", "--body", "-f"],
            ["pr", "new", "--title", "fixture", "--label", "-b", "-df"],
            ["pr", "create", "--title", "fixture", "--body", "Ready.", "--base", "--", "--fill-first"],
        ])
        # gh runs an alias the user set inside a group, as it runs one at the top.
        refused("a subcommand of a group that is not listed", [
            ["auth", "fixture-alias", str(note)],
            ["auth"],
            ["auth", "--hostname", "status", "fixture-alias", str(note)],
            ["config", "fixture-alias"],
            ["secret", "fixture-alias", "FIXTURE"],
            ["search", "fixture-alias", "fixture"],
            ["attestation", "fixture-alias", str(note)],
            ["repo", "autolink", "fixture-alias", str(note)],
            ["repo", "autolink"],
            ["repo", "deploy-key", "fixture-alias", str(note)],
            ["repo", "deploy-key", "--title", "add", "fixture-alias", str(note)],
            ["repo", "gitignore", "fixture-alias"],
            ["repo", "license", "fixture-alias"],
            ["issue", "artifact", "fixture-alias", "1", str(note)],
        ])
        # A gh that does not have the short name runs an alias or an extension
        # of that name, and `gh help <name>` runs the extension.
        refused("a short name of a group that not every gh has", [
            ["at", "verify", str(note), "--owner", "fixture"],
            ["agent", "list"],
            ["agents", "create", "Update the fixture"],
            ["agent-tasks", "list"],
            ["help", "at"],
            ["help", "cs"],
            ["help", "ext", "list"],
        ])
        refused("help for a group that not every gh has", [
            ["help", "agent-task"],
            ["help", "discussion", "create"],
            ["help", "attestation", "verify", str(note)],
            ["help", "project", "item-create"],
            ["help", "ruleset"],
        ])
        refused("a body from a browser, an editor, a template or the commits", [
            ["pr", "create", "--title", "fixture", "--body", "Ready.", "-w"],
            ["pr", "create", "--title", "fixture", "--body", "Ready.", "-f"],
            ["pr", "create", "--title", "fixture", "--body", "Ready.", "-T", str(note)],
            ["pr", "comment", "1", "--body", "Ready.", "-e"],
            ["issue", "create", "--title", "fixture", "--body", "Ready.", "-T", "bug.md"],
            ["issue", "comment", "1", "--body", "Ready.", "--editor"],
            ["issue", "comment", "1", "--body", "Ready.", "--web=false"],
            ["gist", "create", str(note), "-w"],
            ["repo", "create", "fixture", "--source", str(self.base), "--push"],
            ["repo", "new", "fixture", "-s", str(self.base)],
        ])
        # A path that exists and is not a regular file cannot be read here and
        # again, unchanged, by gh.
        special = [self.base]
        if hasattr(os, "mkfifo"):
            special.append(self.base / "pipe")
            os.mkfifo(special[-1])
        if os.path.exists("/dev/stdin"):
            special.append(Path("/dev/stdin"))
        for path in special:
            refused("not a regular file: " + path.name, [
                ["pr", "merge", "1", "--body-file", str(path)],
                ["pr", "comment", "1", "-F", str(path)],
                ["pr", "comment", "1", "-F" + str(path)],
                [*api, "--input", str(path)],
                [*api, "-F", "body=@" + str(path)],
                ["release", "edit", "fixture", "--notes-file", str(path)],
                ["release", "upload", "fixture", str(path)],
                ["gist", "create", str(path)],
                ["variable", "set", "-f", str(path)],
            ])
        refused("what a read-only command sends", [
            ["search", "issues", bad],
            ["pr", "list", "--search", bad],
            ["pr", "list", "--search=" + bad],
            ["pr", "list", "-S" + bad],
            ["issue", "view", bad],
            ["browse", bad],
            ["ruleset", "check", bad],
            ["rs", "check", bad],
            ["attestation", "verify", "fixture", "--owner", bad],
            ["codespace", "list", "--repo", bad],
        ])
        sent("sending commands", [
            ["issue", "--repo", "fixture/project", "create", "--title", "fixture", "--body", "Ready for review."],
            ["pr", "-R", "fixture/project", "comment", "1", "--body", "Ready for review."],
            ["pr", "-Rfixture/project", "comment", "1", "-bReady for review."],
            ["pr", "close", "1", "--comment", "Replaced by a later change."],
            ["pr", "close", "1"],
            ["pr", "close", "1", "-d"],
            ["issue", "close", "1", "-cDone."],
            ["pr", "merge", "1", "--squash", "--body", "Ready for review."],
            ["pr", "merge", "1", "--auto", "--squash", "--match-head-commit", "0123abc"],
            ["pr", "merge", "1", "-s", "-d", "-F", str(note)],
            ["pr", "merge", "1", "-F" + str(note)],
            ["pr", "ready", "1"],
            ["pr", "review", "1", "--comment", "--body-file", str(note)],
            ["pr", "review", "1", "--approve"],
            # A value may start with a dash or name an option.
            ["pr", "create", "--title", "fixture", "--body", "- one, - two"],
            ["pr", "comment", "1", "--body", "--web is an option"],
            ["issue", "create", "--title", "-w", "--body", "Ready."],
            ["issue", "create", "--title", "fixture", "--body", "- Fixed the pipe, - Tested"],
            ["pr", "edit", "1", "--base", "main", "--title=-F is the short option"],
            ["repo", "fork", "fixture/project", "--", "--depth", "1"],
            ["project", "item-edit", "--id", "FIXTURE", "--field-id", "FIXTURE", "--text", "- [ ] second look"],
            ["project", "item-edit", "--id", "FIXTURE", "--field", "Notes", "--value", "-w"],
            ["project", "edit", "1", "--owner", "fixture", "--readme", "- Fixture board"],
            ["release", "edit", "fixture", "--notes", "Ready for review."],
            ["release", "create", "fixture", "-d", str(note), "--notes", "Ready."],
            ["release", "create", "fixture", "--target", "main", "--title", "Fixture 1", "-nReady.", str(note) + "#Notes"],
            ["release", "upload", "fixture", str(note), "--clobber"],
            ["label", "create", "fixture", "--description", "Needs a second look", "-f"],
            ["label", "create", "fixture", "-c", "ff0000", "-d", "Needs a second look"],
            ["variable", "set", "FIXTURE", "--body", "ready"],
            ["variable", "set", "FIXTURE", "-e", "production", "-b", "ready"],
            ["variable", "set", "-f", str(clean_env)],
            ["workflow", "run", "fixture.yml", "--ref", "main", "-f", "note=ready", "-F", "text=@" + str(note)],
            ["workflow", "run", "fixture.yml"],
            # A raw field sends "@name" as text; it names no file.
            [*api, "-f", "body=@fixture please look"],
            # An empty array in `api`: the one field that has no value.
            [*api, "-F", "labels[]", "-f", "assignees[]"],
            # A value that starts with a dash and names no such option.
            ["repo", "create", "fixture", "--private", "--description=-s is short for --source"],
            ["label", "create", "fixture", "--description", "-s"],
            ["pr", "edit", "1", "--title", "-f"],
            ["api", "-X", "POST", "repos/fixture/project/issues", "-f", "title=fixture", "-H", "Accept: application/json", "--jq", ".number"],
            ["api", "repos/fixture/project/issues", "-XPOST", "-ftitle=fixture", "-i", "--paginate"],
            ["repo", "create", "fixture", "--template", "fixture/base", "--description", "Fixture", "--private"],
            ["repo", "deploy-key", "add", str(note), "--title", "fixture", "-w"],
            ["repo", "deploy-key", "delete", "1"],
            ["repo", "deploy-key", "ls"],
            ["repo", "autolink", "view", "1"],
            ["issue", "artifact", "list", "1"],
            ["gist", "create", str(note), "-d", "Fixture"],
            ["ssh-key", "add", str(note), "--title", "fixture"],
            ["run", "rerun", "1", "--failed"],
            ["cache", "delete", "1"],
            ["alias", "delete", "fixture"],
            ["agent-task", "create", "Update the fixture"],
            ["extension", "install", "fixture/gh-fixture"],
            # An empty body is a body: gh asks for nothing and reads nothing.
            ["pr", "create", "--title", "fixture", "--body="],
            ["release", "create", "fixture", "-R", "fixture/project", "--title", "fixture", "--notes", "", "--prerelease", "--", str(note)],
            ["issue", "artifact", "create", "1", str(note) + "#Notes", "--type", "generic", "--name", "Notes"],
            ["issue", "artifact", "create", "1", "https://example.com/design"],
            ["issue", "comment", "1", "--delete-last", "--yes"],
            ["--version"],
            ["--help"],
            ["help"],
            ["help", "pr", "create"],
            ["help", "formatting"],
            ["help", "auth", "login"],
        ])
        sent("read-only commands, with --web, --template and grouped options", [
            ["search", "issues", "fixture"],
            ["pr", "list", "--search", "fixture"],
            ["pr", "-R", "fixture/project", "view", "1"],
            ["pr", "view", "1", "--web"],
            ["pr", "list", "--json", "title", "--template", "{{range .}}{{.title}}{{end}}"],
            ["pr", "list", "-L5"],
            ["pr", "checkout", "1"],
            ["pr", "co", "1"],
            ["browse", "-n"],
            ["ruleset", "view", "1"],
            ["run", "list", "-b", "main"],
            ["extension", "list"],
            ["codespace", "list"],
            ["codespace", "logs", "-c", "fixture"],
            ["codespace", "delete", "--all"],
            ["codespace", "rebuild"],
            ["cs", "view"],
            ["cs", "stop"],
            ["search", "repos", "fixture", "--limit", "5"],
            ["attestation", "verify", str(note), "--owner", "fixture"],
            ["repo", "gitignore", "view", "Python"],
            ["repo", "license", "ls"],
        ])
        sent("groups that are never checked: a secret value is meant to be one", [
            ["secret", "set", "FIXTURE", "--body", bad],
            ["auth", "status"],
            ["auth", "--hostname", "github.com", "token"],
            ["auth", "git-credential", "get"],
            ["config", "get", "git_protocol"],
            ["secret", "ls"],
        ])


def load_checker(name="check_scan_output"):
    import importlib.util
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    # Leave no __pycache__ in scripts/; lint-docs treats it as an undocumented file.
    saved, sys.dont_write_bytecode = sys.dont_write_bytecode, True
    try:
        spec.loader.exec_module(module)
    finally:
        sys.dont_write_bytecode = saved
    return module


MIB = 1024 * 1024
LIMIT_MIB = 64  # check_scan_output.py LIMIT
# Assembled at run time so this source file is not itself a scanner result.
RESULT_LINE = ("\n%s: 3 findings\n" % ("git" + "leaks")).encode()
# Skewed text around RESULT_LINE, so every compressor codes the line instead of
# storing it raw; a test then fails if the embedded data is not decoded.
_rng = random.Random(1)
_TEXT = "".join(_rng.choice("abcdefgh ") for _ in range(20000)).encode()
PACKED_PAYLOAD = _TEXT + RESULT_LINE + _TEXT[:5000]


class LargeFileTests(unittest.TestCase):
    """Executables above 64 MiB are streamed and their embedded data decoded."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "CHECK_SCAN_OUTPUT_"))}
        self.env.pop("CI", None)
        self.env.pop("GITHUB_ACTIONS", None)
        self.env["XDG_STATE_HOME"] = str(self.base / "state")
        # Decoded members go to check_sensitive.sh, which needs a gitleaks; CI
        # legs have none. A stub that finds nothing keeps the outcome the same.
        scanner = self.base / "clean-scanner"
        scanner.write_bytes(b"#!/bin/sh\nexit 0\n")
        scanner.chmod(0o700)
        self.env["GITLEAKS_BIN"] = str(scanner)
        self.repo = self.base

    def sparse(self, name, size, head=b"\x7fELF\0", at=None, data=b""):
        path = self.base / name
        with path.open("wb") as stream:
            stream.write(head)
            if at is not None:
                stream.seek(at)
                stream.write(data)
            stream.truncate(size)
        return path

    def run_check(self, *args, extra=None):
        """Run check_scan_output.py's main() in this process, as the shell wrapper would."""
        checker = load_checker()
        out, err = io.StringIO(), io.StringIO()
        saved = os.getcwd()
        os.chdir(self.base)
        try:
            with mock.patch.dict(os.environ, dict(self.env, **(extra or {})), clear=True), \
                    mock.patch.object(sys, "argv", ["check_scan_output.py", *args]), \
                    contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                try:
                    code = checker.main()
                except SystemExit as exc:
                    code = exc.code
        finally:
            os.chdir(saved)
        return types.SimpleNamespace(returncode=code, stdout=out.getvalue(), stderr=err.getvalue())

    def run_script(self, script, *args, extra=None):
        return PublicationTests.check(self, *args, expected=None, env=dict(self.env, **(extra or {})), script=script)

    def status(self, *args, extra=None):
        return self.run_check(*args, extra=extra).returncode

    def test_large_executable_without_results_passes(self):
        harmless = gzip.compress(b"plain asset\n" * 1000)
        path = self.sparse("service", 65 * MIB, at=30 * MIB, data=harmless + b"\x1f\x8b\x08\x99junk PK\x03\x04junk ustar")
        self.assertEqual(self.status("--file", str(path)), 0)

    def test_report_keys_in_utf16_or_nul_padded_data_are_incomplete(self):
        keys = '"finding_' + 'counts": 0'
        padded = b"\0\0".join(keys.encode()[i:i + 3] for i in range(0, len(keys), 3))
        for form, data in (("utf-8", keys.encode()), ("utf-16-le", keys.encode("utf-16-le")),
                           ("utf-16-be", keys.encode("utf-16-be")), ("nul padded", padded)):
            with self.subTest(form=form):
                path = self.sparse("service", 65 * MIB, at=9 * MIB, data=data)
                proc = self.run_check("--file", str(path))
                self.assertEqual(proc.returncode, 3, proc.stderr)
                self.assertIn("possible report data", proc.stderr)

    def test_result_across_chunk_boundary_is_found(self):
        # The line starts 10 bytes before the first 8 MiB boundary.
        path = self.sparse("service", 65 * MIB, at=8 * MIB - 10, data=RESULT_LINE)
        self.assertEqual(self.status("--file", str(path)), 1)

    def test_result_inside_embedded_archives_is_found(self):
        packed = io.BytesIO()
        with zipfile.ZipFile(packed, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("notes.txt", PACKED_PAYLOAD)
        for data in (packed.getvalue(), gzip.compress(PACKED_PAYLOAD), bz2.compress(PACKED_PAYLOAD), lzma.compress(PACKED_PAYLOAD)):
            self.assertNotIn(RESULT_LINE.strip(), data)
            path = self.sparse("service", 71 * MIB, at=70 * MIB, data=data)
            self.assertEqual(self.status("--file", str(path)), 1, data[:4])

    @unittest.skipUnless(ZSTD, "compression.zstd needs Python 3.14")
    def test_result_inside_embedded_zstd_is_found(self):
        frame = ZSTD.compress(PACKED_PAYLOAD)
        self.assertNotIn(RESULT_LINE.strip(), frame)
        path = self.sparse("service", 71 * MIB, at=70 * MIB, data=frame)
        self.assertEqual(self.status("--file", str(path)), 1)

    def test_large_staged_blob_is_streamed(self):
        repo = self.base / "repo"
        repo.mkdir()
        self.sparse("repo/clean.bin", 65 * MIB)
        self.sparse("repo/dirty.bin", 65 * MIB, at=8 * MIB - 10, data=RESULT_LINE)
        for args, expected in ((["init", "-q"], 0), (["add", "clean.bin"], 0), (["add", "dirty.bin"], 1)):
            subprocess.run(["git", "-C", str(repo), *args], check=True, env=self.env)
            self.assertEqual(self.status("--repo", str(repo), "--staged"), expected)

    def test_incomplete_check_warns_locally_and_does_not_block_ci(self):
        bomb = gzip.compress(b"\0" * (65 * MIB))
        cases = (
            self.sparse("service", 66 * MIB, at=30 * MIB, data=bomb),
            self.sparse("blob.bin", 65 * MIB, head=b"\0data"),
            self.sparse("big.gz", 65 * MIB, head=b"\x1f\x8b\x08\0"),
            self.sparse("big.zip", 65 * MIB),
            self.sparse("report-like", 65 * MIB, at=MIB, data=b'"RuleID": "x"'),
        )
        for path in cases:
            local = self.run_check("--file", str(path))
            self.assertEqual(local.returncode, 3, path.name)
            self.assertIn("WARNING: security check incomplete: " + str(path), local.stderr)
            ci = self.run_check("--file", str(path), extra={"GITHUB_ACTIONS": "true"})
            self.assertEqual(ci.returncode, 0, path.name)
            self.assertIn("::warning title=Security check incomplete::" + str(path), ci.stdout)
            self.assertEqual(self.status("--non-blocking", "--file", str(path)), 0)
        self.assertEqual(self.status("--file", str(self.sparse("gitleaks-report.json", 65 * MIB))), 1)

    def test_findings_still_block_in_ci(self):
        path = self.sparse("service", 71 * MIB, at=70 * MIB, data=gzip.compress(PACKED_PAYLOAD))
        self.assertEqual(self.status("--file", str(path), extra={"GITHUB_ACTIONS": "true"}), 1)
        self.assertEqual(self.status("--non-blocking", "--file", str(path)), 1)

    def test_size_limit_is_configurable_and_validated(self):
        path = self.sparse("service", 65 * MIB)
        self.assertEqual(self.status("--file", str(path), extra={"CHECK_SCAN_OUTPUT_MAX_MIB": "64"}), 3)
        self.assertEqual(self.status("--max-mib", "64", "--file", str(path)), 3)
        self.assertEqual(self.status("--max-mib", "65", "--file", str(path)), 0)
        small = self.sparse("small", 2 * MIB)
        self.assertEqual(self.status("--file", str(small), extra={"CHECK_SCAN_OUTPUT_MAX_MIB": "1"}), 3)
        for bad in ("0", "2049", "-1", "1.5", "x"):
            self.assertEqual(self.status("--file", str(small), extra={"CHECK_SCAN_OUTPUT_MAX_MIB": bad}), 2, bad)

    def test_publication_check_forwards_incomplete_warning(self):
        path = self.sparse("blob.bin", 65 * MIB, head=b"\0data")
        script = ROOT / "scripts/check_publication.sh"
        local = self.run_script(script, "--file", str(path))
        self.assertEqual(local.returncode, 3, local.stderr)
        self.assertIn("WARNING: security check incomplete", local.stderr)

    def test_result_after_an_unchecked_part_still_blocks(self):
        packed = io.BytesIO()
        with zipfile.ZipFile(packed, "w") as archive:
            archive.writestr("x.txt", "hi")
        encrypted = bytearray(packed.getvalue())
        encrypted[6] |= 1
        cases = (self.sparse("service", 70 * MIB, at=MIB, data=bytes(encrypted) + b"\0" * (59 * MIB) + RESULT_LINE),
                 self.sparse("blob.bin", 70 * MIB, head=b"\0data", at=60 * MIB, data=RESULT_LINE))
        for path in cases:
            self.assertEqual(self.status("--file", str(path), extra={"GITHUB_ACTIONS": "true"}), 1, path.name)

    @unittest.skipUnless(ZSTD, "compression.zstd needs Python 3.14")
    def test_clean_zstd_frame_far_from_the_end_passes(self):
        frame = ZSTD.compress(_TEXT * 3)
        path = self.sparse("service", 200 * MIB, at=MIB, data=frame)
        proc = self.run_check("--file", str(path))
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_tar_with_many_members_is_read_once(self):
        packed = io.BytesIO()
        with tarfile.open(fileobj=packed, mode="w") as archive:
            for index in range(1900):
                info = tarfile.TarInfo("f%d" % index)
                info.size = 3
                archive.addfile(info, io.BytesIO(b"abc"))
        path = self.sparse("service", 70 * MIB, at=MIB, data=packed.getvalue())
        started = time.monotonic()
        proc = self.run_check("--file", str(path))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertLess(time.monotonic() - started, 60)

    def test_personal_data_in_one_of_many_embedded_members_is_refused(self):
        email = ("jane.roe" + "@mailbox.org").encode()
        for kind in ("content", "link"):
            packed = io.BytesIO()
            with tarfile.open(fileobj=packed, mode="w") as archive:
                for index in range(400):
                    info = tarfile.TarInfo("f%d" % index)
                    body = email if kind == "content" and index == 300 else b"abc"
                    if kind == "link" and index == 300:
                        info.type, info.linkname = tarfile.SYMTYPE, email.decode()
                        body = b""
                    info.size = len(body)
                    archive.addfile(info, io.BytesIO(body))
            path = self.sparse("service", 70 * MIB, at=MIB, data=packed.getvalue())
            self.assertEqual(self.status("--file", str(path), extra={"GITHUB_ACTIONS": "true"}), 1, kind)

    def test_file_under_home_with_embedded_data_passes(self):
        # The file's own path is not part of the decoded data it carries.
        home = self.base / "home"
        (home / "bin").mkdir(parents=True)
        path = self.sparse("home/bin/service", 65 * MIB, at=MIB, data=gzip.compress(b"plain asset\n" * 100))
        ids = self.base / "machine-ids.tsv"
        ids.write_text("this machine's home directory\t%s\n" % home)
        proc = self.run_check("--file", str(path), extra={"SENSITIVE_MACHINE_IDS_FILE": str(ids)})
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_zstd_without_a_decoder_in_an_executable_is_not_incomplete(self):
        # 'hello' as a zstd frame; no external zstd command is ever run. Inside
        # an executable (an AppImage squashfs) it is named, not incomplete.
        path = self.sparse("service", 65 * MIB, at=MIB, data=bytes.fromhex("28b52ffd045831000068656c6c6f0a5388bd91"))
        checker = load_checker()
        # The raw-bytes secrets check runs check_sensitive.sh with the stand-in scanner.
        with mock.patch.dict(os.environ, self.env, clear=True), path.open("rb") as stream:
            checker.ZstdDecompressor = None
            checker.inspect_large("service", stream)
        if ZSTD is None:
            proc = self.run_check("--file", str(path))
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("NOTICE: security policy: ", proc.stderr)

    def test_hooks_show_incomplete_warning_outside_the_report(self):
        path = self.sparse("blob.bin", 65 * MIB, head=b"\0data")
        wrapper = self.base / "guard.sh"
        wrapper.write_text('source "%s"\nsec_guard sec_scan_output "$@"\n' % (ROOT / "scripts/security_hooks.sh").as_posix())
        local = self.run_script(wrapper, "--file", str(path))
        self.assertNotEqual(local.returncode, 0)
        self.assertIn("WARNING: security check incomplete: " + str(path), local.stderr)
        ci = self.run_script(wrapper, "--file", str(path), extra={"GITHUB_ACTIONS": "true", "CI": "true"})
        self.assertEqual(ci.returncode, 0, ci.stderr)
        self.assertIn("::warning title=Security check incomplete::" + str(path), ci.stdout)

    def scan(self, checker, data):
        path = self.base / "window.bin"
        path.write_bytes(bytes(data))
        with path.open("rb") as stream:
            checker.inspect_large("service", stream)

    def test_stream_memory_is_bounded_and_boundaries_are_covered(self):
        checker = load_checker()
        checker.CHUNK, checker.OVERLAP = 4096, 256
        sizes = []
        real = checker.inspect

        def spy(name, raw, depth=0, text_only=False):
            if text_only:
                sizes.append(len(raw))
            return real(name, raw, depth, text_only)

        checker.inspect = spy
        data = bytearray(b"\x7fELF" + b"\0" * (100 * 4096 - 4))
        self.scan(checker, data)
        self.assertTrue(sizes)
        self.assertLessEqual(max(sizes), 4096 + 256)
        # Every boundary offset, including a line longer than OVERLAP and
        # a compressed result whose signature is cut by the boundary.
        long_line = b"\n" + b"x" * 1000 + b" " + RESULT_LINE[1:]
        packed = gzip.compress(PACKED_PAYLOAD)
        cases = [(RESULT_LINE, range(4096 - len(RESULT_LINE), 4097)),
                 (long_line, range(4096 - len(long_line), 4097)),
                 (packed, range(4096 - 3, 4097))]
        for payload, offsets in cases:
            for offset in offsets:
                blob = bytearray(data)
                blob[offset:offset + len(payload)] = payload
                with self.assertRaises(checker.Refused, msg=(payload[:4], offset)):
                    self.scan(checker, blob)
        # Stray magic bytes are not a finding.
        for magic in (b"\x1f\x8b\x08", b"PK\x03\x04", b"BZh9", b"\xfd7zXZ\x00", b"7z\xbc\xaf\x27\x1c", b"\x28\xb5\x2f\xfd", b"ustar"):
            blob = bytearray(data)
            blob[4093:4093 + len(magic)] = magic
            self.scan(checker, blob)
        tail = bytearray(data)
        tail[-len(RESULT_LINE):] = RESULT_LINE
        with self.assertRaises(checker.Refused):
            self.scan(checker, tail)


def _tar(members, mode):
    packed = io.BytesIO()
    with tarfile.open(fileobj=packed, mode=mode) as archive:
        for name, body in members.items():
            info = tarfile.TarInfo(name)
            info.size = len(body)
            archive.addfile(info, io.BytesIO(body))
    return packed.getvalue()


class CompressedInputTests(unittest.TestCase):
    """Small .gz, .bz2, .xz files and tarballs go through _inspect, not the large-file path."""

    # Assembled at run time so this source file holds no token or address.
    TOKEN = "ghp_" + "Fx7Qw2Lm9Rt4Yu6Io8Pa1Sd3Gh5Jk0ZxCvBn"
    ADDRESS = "anna.weber" + "@" + "firma-gmbh.de"
    CLEAN = {"app-1.0/README.md": b"plain release notes\n", "app-1.0/bin/run": b"#!/bin/sh\necho ok\n"}

    def setUp(self):
        LargeFileTests.setUp(self)
        # A gitleaks stand-in that reports a finding when the token is in the
        # directory it is pointed at, and writes its JSON report as gitleaks does.
        scanner = self.base / "token-scanner"
        scanner.write_text(
            "#!/bin/sh\nsrc=; rep=; prev=\n"
            "for a in \"$@\"; do\n"
            "  case \"$prev\" in --source|dir) src=$a ;; --report-path) rep=$a ;; esac\n"
            "  prev=$a\n"
            "done\n"
            "if grep -rqF '" + self.TOKEN + "' \"$src\" 2>/dev/null; then\n"
            "  printf '[{\"RuleID\":\"github-pat\"}]\\n' > \"$rep\"; exit 1\n"
            "fi\nprintf '[]\\n' > \"$rep\"; exit 0\n"
        )
        scanner.chmod(0o700)
        self.env["GITLEAKS_BIN"] = str(scanner)

    def run_check(self, *args, extra=None):
        return LargeFileTests.run_check(self, *args, extra=extra)

    def status_of(self, name, data):
        path = self.base / name
        path.write_bytes(data)
        return self.run_check("--file", str(path)).returncode

    def test_stand_in_scanner_reports_the_token(self):
        # Without this the token cases below could pass on a scanner that never fires.
        proc = subprocess.run(
            [BASH, str(ROOT / "scripts/check_sensitive.sh"), "--stdin", "--no-machine"],
            input="token=" + self.TOKEN + "\n", capture_output=True, text=True, env=self.env, cwd=self.base,
        )
        self.assertEqual(proc.returncode, 1, proc.stderr)

    def test_clean_tarballs_pass(self):
        for name, mode in (("a.tar.gz", "w:gz"), ("a.tgz", "w:gz"), ("a.tar.bz2", "w:bz2"), ("a.tar.xz", "w:xz")):
            self.assertEqual(self.status_of(name, _tar(self.CLEAN, mode)), 0, name)
        self.assertEqual(self.status_of("notes.gz", gzip.compress(b"plain notes\n")), 0)

    def test_planted_secret_in_tarball_is_found(self):
        for body in (("token = '" + self.TOKEN + "'\n").encode(), ("contact: " + self.ADDRESS + "\n").encode()):
            members = dict(self.CLEAN, **{"app-1.0/config.ini": body})
            for name, mode in (("a.tar.gz", "w:gz"), ("a.tar.bz2", "w:bz2"), ("a.tar.xz", "w:xz")):
                self.assertEqual(self.status_of(name, _tar(members, mode)), 1, (name, body[:8]))
            self.assertEqual(self.status_of("config.gz", gzip.compress(body)), 1, body[:8])

    def test_nested_archives_are_opened(self):
        secret = _tar(dict(self.CLEAN, **{"app-1.0/.env": ("TOKEN=" + self.TOKEN + "\n").encode()}), "w:gz")
        clean = _tar(self.CLEAN, "w:gz")
        for inner, expected in ((secret, 1), (clean, 0)):
            # A .tar.gz inside a gzip, and inside another .tar.gz.
            self.assertEqual(self.status_of("outer.gz", gzip.compress(inner)), expected)
            self.assertEqual(self.status_of("outer.tar.gz", _tar({"inner.tar.gz": inner}, "w:gz")), expected)

    def test_nesting_beyond_the_limit_is_refused(self):
        # Every layer counts: three tarballs deep, clean or not, is not checked.
        for body in (b"plain\n", ("TOKEN=" + self.TOKEN + "\n").encode()):
            data = _tar({"a.txt": body}, "w:gz")
            for level in range(2):
                data = _tar({"level%d.tar.gz" % level: data}, "w:gz")
            self.assertEqual(self.status_of("deep.tar.gz", data), 2, body[:6])
            chain = body
            for _ in range(6):
                chain = gzip.compress(chain)
            self.assertEqual(self.status_of("deep.gz", chain), 2, body[:6])

    def test_truncated_or_corrupt_input_is_refused(self):
        whole = _tar(self.CLEAN, "w:gz")
        corrupt = bytearray(whole)
        corrupt[-6] ^= 0xFF  # inside the CRC32 trailer
        for name, data in (("cut.tar.gz", whole[: len(whole) // 2]), ("cut.gz", whole[:-4]),
                           ("crc.tar.gz", bytes(corrupt)), ("trailing.tar.gz", whole + b"not gzip"),
                           ("cut.tar.bz2", _tar(self.CLEAN, "w:bz2")[:-10]),
                           ("cut.tar.xz", _tar(self.CLEAN, "w:xz")[:-10])):
            self.assertEqual(self.status_of(name, data), 2, name)


class BinaryNoiseEmailTests(unittest.TestCase):
    """Random bytes hold short email-shaped runs; addresses in text are still found."""

    def scan(self, data):
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        with tempfile.TemporaryDirectory() as tmp:
            env["XDG_STATE_HOME"] = tmp
            proc = subprocess.run(
                [BASH, str(ROOT / "scripts/check_sensitive.sh"), "--stdin", "--no-gitleaks", "--no-machine"],
                input=data, capture_output=True, env=env, cwd=tmp,
            )
        return proc

    def test_random_bytes_are_not_an_email_address(self):
        # This 4 MiB block holds an email-shaped run that was refused before.
        proc = self.scan(random.Random(5).randbytes(4 * MIB))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        proc = self.scan(b"\xff\x01\x9c\x02" + b"q@zk.vo" + b"\x03\xfe\x80\x04")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        # A skip is never silent.
        self.assertIn(b"skipped a short email-shaped match", proc.stderr)

    def test_text_after_a_nul_is_read(self):
        # The macOS awk ends a record at a NUL; check_sensitive.sh strips NULs first.
        address = ("anna.weber" + "@" + "firma-gmbh.de").encode()
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        with tempfile.TemporaryDirectory() as tmp:
            env["XDG_STATE_HOME"] = tmp
            blob = Path(tmp) / "blob.bin"
            blob.write_bytes(b"\x7fELF\0\0\0usage\0" + address + b"\0")
            proc = subprocess.run(
                [BASH, str(ROOT / "scripts/check_sensitive.sh"), "--file", str(blob), "--no-gitleaks", "--no-machine"],
                capture_output=True, env=env, cwd=tmp,
            )
        self.assertEqual(proc.returncode, 1, proc.stderr)

    def test_addresses_in_text_are_still_found(self):
        address = ("anna.weber" + "@" + "firma-gmbh.de").encode()
        for data in (b"contact " + address + b" today\n", address + b"\n", b"mail:" + address,
                     "\u9023\u7d61\u5148\uff1a".encode() + address + "\u3002".encode(),
                     b"\x7fELF\x01\x02\0\0support: " + address + b"\0usage: %s\0",
                     # Length-prefixed strings in a binary blob.
                     b"\x88\x01\xfe\x7f" + bytes([len(address)]) + address + b"\x03\x9a\xff\x02",
                     b"\x88\x01\xfe\x7f\x05" + b"name:\x08" + b"jo@ab.de" + b" \x01",
                     random.Random(5).randbytes(4096) + b"\n" + address + b"\n",
                     # The same address beside noise first and in text later on one line.
                     b"\x01\x02\x03\x04" + address + b"\x05\x06 and mail " + address + b" again\n"):
            self.assertEqual(self.scan(data).returncode, 1, data[:16])


def _ar(members):
    """An ar archive (the deb container) of name -> bytes."""
    out = bytearray(b"!<arch>\n")
    for name, body in members:
        out += b"%-16s%-12d%-6d%-6d%-8s%-10d`\n" % (name.encode(), 0, 0, 0, b"100644", len(body))
        out += body + (b"\n" if len(body) % 2 else b"")
    return bytes(out)


def _cpio(members):
    """A cpio newc stream (the rpm payload) of name -> bytes."""
    out = bytearray()
    for index, (name, body) in enumerate(list(members.items()) + [("TRAILER!!!", b"")]):
        raw = name.encode() + b"\0"
        out += b"070701" + b"".join(b"%08X" % v for v in (
            index, 0o100644, 0, 0, 1, 0, len(body), 0, 0, 0, 0, len(raw), 0))
        out += raw + b"\0" * ((4 - (110 + len(raw)) % 4) % 4)
        out += body + b"\0" * ((4 - len(body) % 4) % 4)
    return bytes(out)


def _rpm(members):
    """A minimal rpm: lead, empty signature and main headers, gzip cpio payload."""
    lead = b"\xed\xab\xee\xdb\x03\x00" + b"\0" * 90
    header = b"\x8e\xad\xe8\x01" + b"\0" * 4 + struct.pack(">II", 0, 0)
    return lead + header + header + gzip.compress(_cpio(members))


def _elf_head(ident=b"\x7fELF\x02\x01\x01\0" + b"\0" * 8):
    """A valid ELF64 header (executable, x86-64) with one program header."""
    return ident + struct.pack("<HHIQQQIHHHHHH", 2, 62, 1, 0x401000, 64, 0, 0, 64, 56, 1, 64, 0, 0) + b"\0" * 56


ELF_HEAD = _elf_head()
APPIMAGE_HEAD = _elf_head(b"\x7fELF\x02\x01\x01\0AI\x02" + b"\0" * 5)
# A thin 64-bit Mach-O executable with one 16-byte load command.
MACHO_HEAD = b"\xcf\xfa\xed\xfe" + struct.pack("<iiIIIII", 0x01000007, 3, 2, 1, 16, 0, 0) + b"\0" * 16


class BinaryPolicyTests(unittest.TestCase):
    """Built binaries and packages: secrets and local home paths block, personal-data patterns do not."""

    TOKEN = CompressedInputTests.TOKEN
    ADDRESS = CompressedInputTests.ADDRESS
    PHONE = b"(415) 555-" + b"2671"
    AWS = "AKIA" + "Z4QW7XRT2LMN5PQ8"
    PEM = "-----BEGIN OPENSSH " + "PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ\n-----END OPENSSH " + "PRIVATE KEY-----\n"

    def setUp(self):
        LargeFileTests.setUp(self)
        # A gitleaks stand-in that finds a GitHub token, an AWS key id or a PEM
        # private key in the directory or file it is pointed at.
        scanner = self.base / "secret-scanner"
        scanner.write_text(
            "#!/bin/sh\nsrc=; rep=; prev=\n"
            "for a in \"$@\"; do\n"
            "  case \"$prev\" in --source|dir) src=$a ;; --report-path) rep=$a ;; esac\n"
            "  prev=$a\n"
            "done\n"
            "if grep -rqaE '" + self.TOKEN + "|" + self.AWS + "|BEGIN OPENSSH PRIVATE' \"$src\" 2>/dev/null; then\n"
            "  printf '[{\"RuleID\":\"stand-in\"}]\\n' > \"$rep\"; exit 1\n"
            "fi\nprintf '[]\\n' > \"$rep\"; exit 0\n"
        )
        scanner.chmod(0o700)
        self.env["GITLEAKS_BIN"] = str(scanner)
        # This machine's identifiers are those of a CI runner.
        ids = self.base / "machine-ids.tsv"
        ids.write_text("this machine's home directory\t/home/runner\n")
        self.env["SENSITIVE_MACHINE_IDS_FILE"] = str(ids)

    def run_check(self, *args, extra=None):
        return LargeFileTests.run_check(self, *args, extra=extra)

    def publish(self, name, data, extra=None):
        path = self.base / name
        path.write_bytes(data)
        return PublicationTests.check(self, "--file", str(path), expected=None,
                                      env=dict(self.env, **(extra or {})), script=ROOT / "scripts/check_publication.sh")

    def assertStatus(self, name, data, expected, extra=None):
        proc = self.publish(name, data, extra)
        self.assertEqual(proc.returncode, expected, (name, proc.stdout, proc.stderr))
        return proc

    def apk(self, library):
        packed = io.BytesIO()
        with zipfile.ZipFile(packed, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("AndroidManifest.xml", b"\x03\x00\x08\x00manifest")
            archive.writestr("classes.dex", b"dex\n035\0")
            archive.writestr("lib/arm64-v8a/libfoo.so", library)
        return packed.getvalue()

    def deb(self, data_members):
        control = _tar({"./control": b"Package: demo\nMaintainer: Anna Weber <" + self.ADDRESS.encode() + b">\n"
                                     b"Uploaders: Ben Roe <ben.roe" + b"@" + b"firma-gmbh.de>,\n Cleo Doe <" + self.ADDRESS.encode() + b">\n"
                                     b"Description: demo\n"}, "w:gz")
        return _ar([("debian-binary", b"2.0\n"), ("control.tar.gz", control),
                    ("data.tar.xz", _tar(data_members, "w:xz"))])

    def test_stand_in_scanner_reports_each_secret(self):
        for secret in (self.TOKEN, self.AWS, self.PEM):
            proc = subprocess.run(
                [BASH, str(ROOT / "scripts/check_sensitive.sh"), "--stdin", "--no-machine"],
                input="value=" + secret + "\n", capture_output=True, text=True, env=self.env, cwd=self.base,
            )
            self.assertEqual(proc.returncode, 1, secret[:8])

    def test_personal_data_in_an_executable_passes(self):
        body = b"\0engine\0support: " + self.ADDRESS.encode() + b"\0call " + self.PHONE + b"\0"
        for name, head in (("app", ELF_HEAD), ("app-macos", MACHO_HEAD)):
            proc = self.assertStatus(name, head + body, 0)
            self.assertIn("NOTICE: security policy: ", proc.stderr)
            self.assertNotIn(self.ADDRESS, proc.stderr + proc.stdout)

    def test_secrets_in_an_executable_are_refused(self):
        for secret in (self.TOKEN, self.AWS, self.PEM):
            for name, head in (("app", ELF_HEAD), ("app-macos", MACHO_HEAD)):
                self.assertStatus(name, head + b"\0cfg\0" + secret.encode() + b"\0", 1)

    def test_local_home_path_in_an_executable_is_refused(self):
        registry = b"/.cargo/registry/src/index.crates.io-6f17d22bba15001f/serde-1.0.0/src/de.rs\0"
        self.assertStatus("app", ELF_HEAD + b"\0/home/alice" + registry, 1)
        self.assertStatus("app-macos", MACHO_HEAD + b"\0/Users/alice" + registry, 1)
        # UTF-16LE, as a PE stores it.
        self.assertStatus("app.exe", ELF_HEAD + "C:\\Users\\alice\\src\\main.rs".encode("utf-16-le"), 1)
        # A web URL is not a home directory; file:///home/alice/ and -I/home/alice/ are.
        self.assertStatus("app", ELF_HEAD + b"\0https://www.example.net/home/privacy/ \"http://h.example/Users/team/x\"\0", 0)
        self.assertStatus("app", ELF_HEAD + b"\0file:///home/alice/doc\0", 1)
        for flag in (b"-I/home/alice/include", b"-L/Users/bob/lib", b"LDFLAGS=/home/carol/lib"):
            self.assertStatus("app", ELF_HEAD + b"\0" + flag + b"\0", 1)
        self.assertStatus("app", ELF_HEAD + b"\0/opt/home/build/x\0", 0)
        for runner in (b"/home/runner", b"/Users/runner", b"/home/linuxbrew"):
            self.assertStatus("app", ELF_HEAD + b"\0" + runner + registry, 0)

    def test_apk_library_personal_data_passes_and_secrets_are_refused(self):
        self.assertStatus("app-release.apk", self.apk(ELF_HEAD + b"\0" + self.ADDRESS.encode() + b"\0" + self.PHONE), 0)
        for secret in (self.AWS, self.PEM):
            self.assertStatus("app-release.apk", self.apk(ELF_HEAD + b"\0" + secret.encode() + b"\0"), 1)
        self.assertStatus("app-release.apk", self.apk(ELF_HEAD + b"\0/home/alice/src/x.c\0"), 1)

    def test_text_file_with_personal_data_is_still_refused(self):
        self.assertStatus("notes.txt", b"contact " + self.ADDRESS.encode() + b"\n", 1)
        # A plain archive of text is not a package.
        self.assertStatus("docs.zip", _zip({"README": b"mail " + self.ADDRESS.encode() + b"\n"}), 1)

    def test_deb_members_are_decoded(self):
        # The control file's Maintainer field and a binary's strings do not block.
        library = ELF_HEAD + b"\0support " + self.ADDRESS.encode() + b"\0"
        clean = {"./usr/lib/demo/libdemo.so": library, "./usr/bin/demo": ELF_HEAD + b"\0ok\0"}
        self.assertStatus("demo_1.0_amd64.deb", self.deb(clean), 0)
        # A text member outside the license and document paths keeps every check.
        notes = b"Contact: Anna Weber <" + self.ADDRESS.encode() + b">\n"
        self.assertStatus("demo_1.0_amd64.deb", self.deb(dict(clean, **{"./usr/share/demo/notes.txt": notes})), 1)
        secret = dict(clean, **{"./etc/demo.conf": ("token = " + self.TOKEN + "\n").encode()})
        self.assertStatus("demo_1.0_amd64.deb", self.deb(secret), 1)
        home = dict(clean, **{"./usr/bin/demo": ELF_HEAD + b"\0/home/alice/build/x.rs\0"})
        self.assertStatus("demo_1.0_amd64.deb", self.deb(home), 1)
        # A truncated deb is not checked.
        self.assertStatus("cut.deb", self.deb(clean)[:200], 2)

    def test_rpm_payload_is_decoded(self):
        clean = {"./usr/lib/libdemo.so": ELF_HEAD + b"\0Anna Weber <" + self.ADDRESS.encode() + b">\0"}
        self.assertStatus("demo-1.0.x86_64.rpm", _rpm(clean), 0)
        secret = dict(clean, **{"./etc/demo.conf": ("token = " + self.TOKEN + "\n").encode()})
        self.assertStatus("demo-1.0.x86_64.rpm", _rpm(secret), 1)

    def test_split_part_is_scanned_raw(self):
        whole = gzip.compress(random.Random(3).randbytes(4096) + self.ADDRESS.encode())
        part = whole[: len(whole) // 2]
        proc = self.assertStatus("app.tar.gz.split-000", part, 0)
        self.assertIn("split part", proc.stderr)
        self.assertStatus("app.tar.gz.split-001", random.Random(4).randbytes(2048), 0)
        self.assertStatus("app.tar.gz.split-001", random.Random(4).randbytes(2048) + self.TOKEN.encode() + b"\0", 1)
        # A text file named like a part keeps the full check.
        self.assertStatus("notes.txt.split-000", b"mail " + self.ADDRESS.encode() + b"\n", 1)

    def test_appimage_personal_data_passes_and_secrets_are_refused(self):
        payload = b"hsqs" + b"\0" * 60 + b"Maintainer " + self.ADDRESS.encode() + b"\0"
        self.assertStatus("app.AppImage", APPIMAGE_HEAD + payload, 0)
        self.assertStatus("app.AppImage", APPIMAGE_HEAD + payload + self.PEM.encode(), 1)

    @unittest.skipIf(ZSTD, "needs a Python without compression.zstd")
    def test_undecodable_unknown_data_is_incomplete(self):
        # 'hello' as a zstd frame, outside any built binary: not checked, exit 3 locally.
        frame = bytes.fromhex("28b52ffd045831000068656c6c6f0a5388bd91")
        self.assertStatus("data.zst", frame, 3)
        # Inside a built binary its raw bytes get the secrets check instead.
        self.assertStatus("app-release.apk", _zip_apk({"assets/data.zst": frame}), 0)

    def test_packages_above_the_limit_are_decoded_as_streams(self):
        # LIMIT shrunk in process, so the large-file path runs on small fixtures.
        checker = load_checker()
        checker.LIMIT, checker.CHUNK, checker.OVERLAP = 16384, 8192, 4096
        filler = random.Random(6).randbytes(32768)
        clean = {"./usr/lib/libdemo.so": ELF_HEAD + b"\0" + self.ADDRESS.encode() + b"\0", "./usr/bin/demo": ELF_HEAD + filler}
        secret = dict(clean, **{"./etc/demo.conf": filler + ("token = " + self.TOKEN + "\n").encode()})
        cases = (("demo.deb", self.deb(clean), None), ("demo.deb", self.deb(secret), checker.Refused),
                 ("app.apk", self.apk(ELF_HEAD + filler + self.ADDRESS.encode()), None),
                 ("app.apk", self.apk(ELF_HEAD + filler + self.AWS.encode()), checker.Refused),
                 ("demo.rpm", _rpm(dict(clean, pad=filler)), None),
                 ("demo.deb", self.deb(dict(clean, **{"./usr/share/demo/notes.txt": self.ADDRESS.encode() + b"\n"})),
                  checker.Refused))
        with mock.patch.dict(os.environ, self.env, clear=True):
            for name, data, error in cases:
                path = self.base / name
                path.write_bytes(data)
                with path.open("rb") as stream:
                    if error is None:
                        checker.inspect_large(name, stream)
                    else:
                        with self.assertRaises(error, msg=name):
                            checker.inspect_large(name, stream)

    def test_container_magic_wins_over_split_name_and_disk_image_trailer(self):
        body = b"contact " + self.ADDRESS.encode() + b"\n"
        # A whole gzip named like a part is decoded, not skipped.
        self.assertStatus("notes.gz.split-000", gzip.compress(body), 1)
        # A zip with a disk-image trailer is decoded too.
        self.assertStatus("bundle.zip", _zip({"README": body}) + b"koly" + b"\0" * 508, 1)

    def test_spoofed_binary_magic_keeps_the_full_check(self):
        body = b" contact " + self.ADDRESS.encode() + b"\n"
        # Magic bytes without a valid header are not an executable.
        for head in (b"\x7fELF", b"\x7fELF\x02\x01\x01" + b"\0" * 60, b"\xcf\xfa\xed\xfe", b"MZ" + b"\0" * 62):
            self.assertStatus("app", head + body, 1)
        # A text member of a package keeps every check.
        for name in ("assets/config.json", "assets/notes.txt", "assets/README"):
            self.assertStatus("app-release.apk", _zip_apk({name: body}), 1)
        # Text that starts like a cpio, gzip or bzip2 header is still text: it never decodes.
        for head in (b"070701", b"\x1f\x8b", b"BZh9"):
            proc = self.publish("app-release.apk", _zip_apk({"assets/data": head + body}))
            self.assertNotEqual(proc.returncode, 0, head)

    def test_raw_secrets_check_runs_without_check_publication(self):
        # The hook path (check_scan_output.sh alone) checks what it did not decode.
        part = random.Random(4).randbytes(2048) + self.TOKEN.encode() + b"\0"
        appimage = APPIMAGE_HEAD + b"hsqs" + b"\0" * 60 + self.TOKEN.encode() + b"\0"
        for name, data in (("app.tar.gz.split-001", part), ("app.AppImage", appimage),
                           ("app.tar.gz.split-000", gzip.compress(b"x" * 4096)[:200] + self.TOKEN.encode())):
            path = self.base / name
            path.write_bytes(data)
            for extra in ({}, {"GITHUB_ACTIONS": "true"}):
                proc = self.run_check("--file", str(path), extra=extra)
                self.assertEqual(proc.returncode, 1, (name, extra, proc.stderr))
        clean = self.base / "app.tar.gz.split-002"
        clean.write_bytes(random.Random(5).randbytes(2048))
        proc = self.run_check("--file", str(clean))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertNotIn("incomplete", proc.stderr)

    def test_large_executable_with_undecoded_zstd_gets_a_raw_secrets_check(self):
        frame = bytes.fromhex("28b52ffd045831000068656c6c6f0a5388bd91")
        path = LargeFileTests.sparse(self, "app.AppImage", 65 * MIB, head=APPIMAGE_HEAD, at=MIB,
                                     data=frame + b"\0" + self.TOKEN.encode() + b"\0")
        checker = load_checker()
        checker.ZstdDecompressor = None
        with mock.patch.dict(os.environ, self.env, clear=True), path.open("rb") as stream:
            with self.assertRaises(checker.Refused):
                checker.inspect_large("app.AppImage", stream)

    @unittest.skipUnless(ZSTD, "compression.zstd needs Python 3.14")
    def test_decoded_appimage_payload_gets_the_secrets_only_profile(self):
        # Python 3.14 decodes the zstd blocks of the squashfs payload. They hold
        # packaged files (a library's license text): secrets block, addresses do not.
        text = b"Copyright: Anna Weber <" + self.ADDRESS.encode() + b">, " + self.PHONE + b"\n" + _TEXT
        for data, expected in ((text, None), (text + b"token = " + self.TOKEN.encode() + b"\n", "Refused")):
            path = LargeFileTests.sparse(self, "app.AppImage", 65 * MIB, head=APPIMAGE_HEAD, at=MIB,
                                         data=ZSTD.compress(data))
            checker = load_checker()
            with mock.patch.dict(os.environ, self.env, clear=True), path.open("rb") as stream:
                try:
                    checker.inspect_large("app.AppImage", stream)
                    outcome = None
                except checker.Refused:
                    outcome = "Refused"
                except checker.Anomaly:
                    outcome = None
            self.assertEqual(outcome, expected)

    def test_personal_terms_and_machine_home_match_every_encoding(self):
        terms = self.base / "terms.txt"
        terms.write_text("Zed\nkestrelhill\n")
        terms.chmod(0o600)
        extra = {"SENSITIVE_TERMS_FILE": str(terms)}
        for data in (b"\0Zed\0", "kestrelhill".encode("utf-16-le"), "kestrelhill".encode("utf-16-be"),
                     "\u00fcber kestrelhill".encode("utf-8")):
            self.assertStatus("app", ELF_HEAD + b"\x01" + data + b"\x01", 1, extra)
        ids = self.base / "local-ids.tsv"
        ids.write_text("this machine's home directory\t/home/zoe\n")
        self.assertStatus("app", ELF_HEAD + b"\0/home/zoe\0", 1, {"SENSITIVE_MACHINE_IDS_FILE": str(ids)})
        self.assertStatus("app", ELF_HEAD + b"\0/home/runner\0", 0)

    def test_ci_runner_home_in_text_is_not_a_machine_identifier(self):
        # Release notes published from a GitHub runner (HOME=/home/runner) that name /home/runner.
        for home in ("/home/runner", "/Users/runner", "C:\\Users\\runneradmin", "/home/github", "/root"):
            ids = self.base / "runner-ids.tsv"
            ids.write_text("this machine's home directory\t%s\n" % home)
            proc = subprocess.run(
                [BASH, str(ROOT / "scripts/check_sensitive.sh"), "--stdin", "--no-gitleaks"],
                input="a runner home path (%s) no longer blocks\n" % home, capture_output=True, text=True,
                env=dict(self.env, SENSITIVE_MACHINE_IDS_FILE=str(ids)), cwd=self.base,
            )
            self.assertEqual(proc.returncode, 0, (home, proc.stderr))
        # A personal home on this machine still blocks in text.
        ids.write_text("this machine's home directory\t/home/zoe\n")
        proc = subprocess.run(
            [BASH, str(ROOT / "scripts/check_sensitive.sh"), "--stdin", "--no-gitleaks"],
            input="built in /home/zoe/src\n", capture_output=True, text=True,
            env=dict(self.env, SENSITIVE_MACHINE_IDS_FILE=str(ids)), cwd=self.base,
        )
        self.assertEqual(proc.returncode, 1, proc.stderr)

    def test_the_checked_files_own_path_is_not_its_content(self):
        # A build under a home directory: the path names a home, the content does not.
        (self.base / "home/alice").mkdir(parents=True)
        for name, data in (("home/alice/app.AppImage", APPIMAGE_HEAD + b"hsqs\0"),
                           ("home/alice/app.tar.gz.split-001", random.Random(4).randbytes(2048)),
                           ("home/alice/demo.deb", self.deb({"./usr/bin/demo": ELF_HEAD + b"\0ok\0"}))):
            path = self.base / name
            path.write_bytes(data)
            proc = self.run_check("--file", str(path))
            self.assertEqual(proc.returncode, 0, (name, proc.stderr))

    def test_license_text_in_a_package_skips_personal_data_patterns_only(self):
        lib = {"./usr/bin/demo": ELF_HEAD + b"\0ok\0"}
        body = b"Copyright: Anna Weber <" + self.ADDRESS.encode() + b">, " + self.PHONE + b"\n"
        for path in ("./usr/share/doc/demo/copyright", "./usr/share/licenses/demo/LICENSE",
                     "./opt/demo/LICENSES.chromium.html", "./opt/demo/NOTICE.txt", "./opt/demo/COPYING"):
            proc = self.assertStatus("demo.deb", self.deb(dict(lib, **{path: body})), 0)
            self.assertIn("license or documentation text", proc.stderr)
        self.assertStatus("demo.rpm", _rpm(dict(lib, **{"./usr/share/doc/demo/copyright": body})), 0)
        # Third-party notice files, as an Electron app ships them.
        for path in ("./usr/share/code/resources/app/ThirdPartyNotices.txt", "./opt/demo/THIRD-PARTY-NOTICES.md",
                     "./opt/demo/third_party_notices", "./opt/demo/ThirdPartyNotice.html", "./opt/demo/NOTICES"):
            self.assertStatus("demo.deb", self.deb(dict(lib, **{path: body})), 0)
        notices = "./usr/share/code/resources/app/ThirdPartyNotices.txt"
        self.assertStatus("demo.deb", self.deb(dict(lib, **{notices: body + ("token = " + self.TOKEN + "\n").encode()})), 1)
        self.assertStatus("demo.deb", self.deb(dict(lib, **{"./opt/demo/ThirdPartyNoticesfoo.json": body})), 1)
        self.assertStatus("ThirdPartyNotices.txt", body, 1)
        self.assertStatus("src.tar.gz", _tar({"src/ThirdPartyNotices.txt": body}, "w:gz"), 1)
        self.assertStatus("app.apk", _zip_apk({"META-INF/LICENSE": body}), 0)
        bundle = {"Demo.app/Contents/Info.plist": b"<plist/>\n", "Demo.app/Contents/MacOS/Demo": MACHO_HEAD + b"\0",
                  "Demo.app/Contents/Resources/LICENSE": body}
        self.assertStatus("Demo.app.tar.gz", _tar(bundle, "w:gz"), 0)
        # Only a real bundle (Info.plist and a Mach-O in Contents/MacOS), and only its members.
        fake = dict(bundle, **{"Demo.app/Contents/MacOS/Demo": b"#!/bin/sh\n"})
        self.assertStatus("Demo.app.tar.gz", _tar(fake, "w:gz"), 1)
        self.assertStatus("Demo.app.tar.gz", _tar(dict(bundle, **{"LICENSE": body}), "w:gz"), 1)
        # Only license names, exactly, and document formats under the document paths.
        for path in ("./opt/demo/LICENSEfoo.json", "./opt/demo/notice-config.yaml", "./usr/share/doc/demo/config.json",
                     "./opt/demo/notes:LICENSE"):
            self.assertStatus("demo.deb", self.deb(dict(lib, **{path: body})), 1)
        # Secrets and a local home path still block there.
        token = ("token = " + self.TOKEN + "\n").encode()
        self.assertStatus("demo.deb", self.deb(dict(lib, **{"./usr/share/doc/demo/copyright": body + token})), 1)
        self.assertStatus("demo.deb", self.deb(dict(lib, **{"./usr/share/doc/demo/copyright": b"/home/alice/src\n"})), 1)
        # No path tricks: .. leaves the document tree, and a link keeps every check.
        self.assertStatus("demo.deb", self.deb(dict(lib, **{"./usr/share/doc/../../etc/foo": body})), 1)
        link = io.BytesIO()
        with tarfile.open(fileobj=link, mode="w:xz") as archive:
            info = tarfile.TarInfo("./usr/share/doc/demo/copyright")
            info.type, info.linkname = tarfile.SYMTYPE, self.ADDRESS
            archive.addfile(info)
        control = _tar({"./control": b"Package: demo\n"}, "w:gz")
        self.assertStatus("demo.deb", _ar([("debian-binary", b"2.0\n"), ("control.tar.gz", control),
                                           ("data.tar.xz", link.getvalue())]), 1)
        # Not inside a package: a loose LICENSE, or one in a plain tarball.
        self.assertStatus("LICENSE", body, 1)
        self.assertStatus("src.tar.gz", _tar({"src/LICENSE": body}, "w:gz"), 1)

    def test_compressed_license_in_a_package_skips_personal_data_patterns_only(self):
        # Flutter ships its license notices gzip-compressed as NOTICES.Z; a deb
        # ships changelog.Debian.gz. The expanded text is still that license file.
        body = b"Copyright: Anna Weber <" + self.ADDRESS.encode() + b">, " + self.PHONE + b"\n"
        notices = "base/assets/flutter_assets/NOTICES.Z"
        proc = self.assertStatus("app-release.aab", _zip_aab({notices: gzip.compress(body)}), 0)
        self.assertIn("license or documentation text", proc.stderr)
        lib = {"./usr/bin/demo": ELF_HEAD + b"\0ok\0"}
        changelog = {"./usr/share/doc/demo/changelog.Debian.gz": gzip.compress(body)}
        self.assertStatus("demo.deb", self.deb(dict(lib, **changelog)), 0)
        # Secrets and a local home path still block there.
        token = ("token = " + self.TOKEN + "\n").encode()
        self.assertStatus("app-release.aab", _zip_aab({notices: gzip.compress(body + token)}), 1)
        self.assertStatus("app-release.aab", _zip_aab({notices: gzip.compress(b"/home/alice/src\n")}), 1)
        # Only license names: other compressed text keeps every check, and so
        # does a compressed license outside a package.
        self.assertStatus("app-release.aab", _zip_aab({"base/assets/flutter_assets/data.Z": gzip.compress(body)}), 1)
        self.assertStatus("NOTICES.Z", gzip.compress(body), 1)

    def test_package_whose_members_expand_past_the_limit_is_streamed(self):
        # An AAB below 64 MiB whose members total more, as a Flutter release
        # bundle with debug symbols is: each member is checked, not refused unchecked.
        big = ELF_HEAD + b"\0" * (LIMIT_MIB * MIB)
        members = {"base/lib/arm64-v8a/libapp.so": big, "base/lib/x86_64/libapp.so": ELF_HEAD + b"\0ok\0"}
        self.assertStatus("app-release.aab", _zip_aab(members), 0)
        secret = dict(members, **{"base/lib/x86_64/libapp.so": ELF_HEAD + b"\0" + self.AWS.encode() + b"\0"})
        self.assertStatus("app-release.aab", _zip_aab(secret), 1)
        self.assertStatus("app-release.aab", _zip_aab(dict(members, **{"base/root/notes.txt": b"mail " + self.ADDRESS.encode() + b"\n"})), 1)

    def test_svg_authoring_home_path_in_an_executable_passes(self):
        # GTK carries theme SVGs whose Inkscape metadata names the artist's home.
        # In an AppImage's compressed payload the attribute name loses letters.
        for run in (b'<svg inkscape:export-filename="/home/artist/icons/x.png"',
                    b'sodipodi:docbase="/home/artist/art"', b'ns:doc=":export-file/home/artist/ico',
                    b':expofile/home/artist/ico'):
            self.assertStatus("app", ELF_HEAD + b"\0" + run + b"\0", 0)
        # Any other attribute or word before the path is still a home path.
        for run in (b'name="/home/alice/x.png"', b"export-filename=/home/alice/x", b"profile/home/alice/x",
                    b'<svg inkscape:export-filename="/home/artist/x.png"/>/home/alice/src/x.c'):
            self.assertStatus("app", ELF_HEAD + b"\0" + run + b"\0", 1)

    def test_large_unknown_blob_is_still_incomplete(self):
        path = LargeFileTests.sparse(self, "blob.bin", 2 * MIB, head=b"\0data")
        proc = PublicationTests.check(self, "--file", str(path), expected=None,
                                      env=dict(self.env, CHECK_SCAN_OUTPUT_MAX_MIB="1"),
                                      script=ROOT / "scripts/check_publication.sh")
        self.assertEqual(proc.returncode, 3, proc.stderr)


def _zip(members):
    packed = io.BytesIO()
    with zipfile.ZipFile(packed, "w", zipfile.ZIP_DEFLATED) as archive:
        for name, body in members.items():
            archive.writestr(name, body)
    return packed.getvalue()


def _zip_apk(members):
    return _zip(dict({"AndroidManifest.xml": b"\x03\x00\x08\x00manifest", "classes.dex": b"dex\n035\0"}, **members))


def _zip_aab(members):
    return _zip(dict({"BundleConfig.pb": b"\n\x05\n\x031.0", "base/manifest/AndroidManifest.xml": b"\x0a\x08manifest"}, **members))


if __name__ == "__main__":
    unittest.main()
