"""Offline checks for upstream.py. Pass the pinned local tar.gz to test the real tree."""
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


ENGINE = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("upstream", ENGINE / "upstream.py")
upstream = importlib.util.module_from_spec(spec)
spec.loader.exec_module(upstream)
archive = None


class UpstreamTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.src = self.root / "tree"
        self.src.mkdir()

    def test_hash_checked_before_extraction(self):
        bad = self.root / "corrupted.tar.gz"
        bad.write_bytes((archive.read_bytes() if archive else b"fixture") + b"!")
        with self.assertRaisesRegex(SystemExit, "archive SHA-256"):
            upstream.prepare(self.src, bad)
        self.assertEqual(list(self.src.iterdir()), [])

    def test_nonempty_destination_is_never_replaced(self):
        keep = self.src / "unrelated"
        keep.write_bytes(b"keep")
        with self.assertRaisesRegex(SystemExit, "destination must be empty"):
            upstream.prepare(self.src, self.root / "not-read.tar.gz")
        self.assertEqual(keep.read_bytes(), b"keep")

    def test_exact_patch_only(self):
        target = self.src / "file"
        diff = self.root / "fixture.patch"
        data = b"first\nsecond\nlast\n"
        # A matching line elsewhere must never be used as a fallback.
        for case, content, hunk, error in [
            ("exact", data, b"@@ -2 +2 @@", None),
            ("destination offset", data, b"@@ -2 +3 @@", "shifted"),
            ("source offset", data, b"@@ -1 +1 @@", "mismatch"),
            ("moved line", b"inserted\n" + data, b"@@ -2 +2 @@", "mismatch"),
            ("different source", data.replace(b"second", b"Second"), b"@@ -2 +2 @@", "mismatch"),
        ]:
            with self.subTest(case=case), patch.object(upstream, "HERE", self.root):
                target.write_bytes(content)
                diff.write_bytes(b"--- a/file\n+++ b/file\n" + hunk + b"\n-second\n+reviewed\n")
                if error:
                    with self.assertRaisesRegex(SystemExit, error):
                        upstream.patch(self.src, diff.name)
                    self.assertEqual(target.read_bytes(), content)
                else:
                    upstream.patch(self.src, diff.name)
                    self.assertEqual(target.read_bytes(), b"first\nreviewed\nlast\n")

    def test_local_archive_and_tampering(self):
        if archive is None:
            self.skipTest("pass the pinned tar.gz to check the full tree")
        upstream.prepare(self.src, archive)
        controller = self.src / "Source/InputMethodController.swift"
        hook = self.src / "Source/add-phrase-hook.sh"
        self.assertFalse(hook.exists())
        original = controller.read_bytes()
        mode = controller.stat().st_mode & 0o777
        controller.write_bytes(original + b"\n// unreviewed edit\n")
        with self.assertRaisesRegex(SystemExit, "unreviewed patched tree"):
            upstream.verify(self.src)
        controller.write_bytes(original)
        controller.chmod(mode ^ 0o111)
        with self.assertRaisesRegex(SystemExit, "unreviewed patched tree"):
            upstream.verify(self.src)
        controller.chmod(mode)
        # A harmless marker at the retired path tests newly added files.
        # Never run a script or touch a user's phrase directory.
        hook.write_bytes(b"# retired git phrase hook\n")
        with self.assertRaisesRegex(SystemExit, "unreviewed patched tree"):
            upstream.verify(self.src)
        hook.unlink()
        hook.symlink_to(controller)
        with self.assertRaisesRegex(SystemExit, "unexpected link"):
            upstream.verify(self.src)
        hook.unlink()
        upstream.verify(self.src)


if __name__ == "__main__":
    if len(sys.argv) > 2:
        sys.exit("Usage: upstream_test.py [archive]")
    if len(sys.argv) == 2:
        archive = Path(sys.argv[1])
        if not archive.is_file():
            sys.exit("Expected a local McBopomofo tar.gz")
    unittest.main(argv=sys.argv[:1], verbosity=2)
