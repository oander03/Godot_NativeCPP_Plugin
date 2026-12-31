"""Offline safety checks. Run with Python 3.9 or newer."""
from pathlib import Path
from types import SimpleNamespace
import io
import os
import stat
import sys
import tempfile
import unittest
from unittest.mock import patch
import json
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import setup as installer


class SetupTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.zip = self.root / "test.zip"
        self.stage = self.root / "stage"
        self.stage.mkdir()
        self.opt = SimpleNamespace(job=self.root, cache=self.root, offline=True, project=self.root)
        self.job = installer.Job(self.opt, io.StringIO())
        (self.root / "project.godot").write_text("config_version=5\n")

    def test_live_output_while_child_is_running(self):
        # The child cannot finish until its stdout AND stderr have been published.
        script = """
import pathlib, sys, time
print('start build', flush=True)
print('compiler diagnostic', file=sys.stderr, flush=True)
for _ in range(100):
    data = b''.join(p.read_bytes() for p in sorted(pathlib.Path('.').glob('terminal-*.txt')))
    if b'compiler diagnostic' in data and b'start build' in data:
        break
    time.sleep(0.03)
else:
    sys.exit(9)
print('finished', flush=True)
"""
        path = self.root / "output.log"
        with path.open("w", encoding="utf-8") as log:
            job = installer.Job(self.opt, log)
            job.run([sys.executable, "-u", "-c", script], self.root, timeout=10)
        batches = sorted(self.root.glob("terminal-*.txt"))
        self.assertGreaterEqual(len(batches), 2)
        self.assertEqual(b"".join(p.read_bytes() for p in batches), path.read_bytes())

    def test_progress_files_are_immutable(self):
        self.job.begin("scons")
        first = self.root / "step-0.json"
        with first.open("rb") as reader:
            self.job.event("Unpacking")
            self.assertEqual(json.load(reader)[1], "Checking")
        self.assertEqual(json.loads((self.root / "step-1.json").read_text())[1], "Unpacking")
        self.assertFalse(list(self.root.glob("*.part")))

    def test_progress_error_does_not_abort_install(self):
        with patch.object(installer, "publish_file", side_effect=PermissionError("busy")):
            self.job.begin("scons")
        self.job.verified()
        self.assertEqual(json.loads((self.root / "step-0.json").read_text())[1], "Verified")

    def test_retry_transient_lock(self):
        with patch.object(installer.time, "sleep"):
            with patch.object(Path, "replace", side_effect=[PermissionError("locked"), None]) as op:
                installer.publish_file(self.root / "result", b"ok")
                self.assertEqual(op.call_count, 2)

    def test_cached_wheel_after_interruption(self):
        path = self.root / "test.whl"
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("SCons/__main__.py", "ok")
        package = {"url": "https://example.org/test.whl", "sha256": installer.digest(path)}
        with patch.dict(installer.PACKAGES, {"scons": package}):
            dest = self.root / "scons"
            self.job.begin("scons")
            self.job.install("scons", dest, ["SCons/__main__.py"])
            self.assertEqual(self.job.origin, "From cache")
            self.assertEqual((dest / "SCons/__main__.py").read_text(), "ok")

    def test_traversal(self):
        for name in ["../escape", "sub/../../escape", "C:/escape", "/escape", "..\\escape"]:
            with self.subTest(name=name):
                with zipfile.ZipFile(self.zip, "w") as z:
                    z.writestr(name, b"x")
                with self.assertRaises(ValueError):
                    installer.extract(self.zip, self.stage, self.job.check)
        self.assertFalse((self.root / "escape").exists())

    def test_symlink_archive(self):
        entry = zipfile.ZipInfo("file")
        entry.external_attr = (stat.S_IFLNK | 0o777) << 16
        with zipfile.ZipFile(self.zip, "w") as z:
            z.writestr(entry, "../outside")
        with self.assertRaises(ValueError):
            installer.extract(self.zip, self.stage, self.job.check)

    def test_normal_archive(self):
        with zipfile.ZipFile(self.zip, "w") as z:
            z.writestr("sub/LICENSE", b"ok")
        installer.extract(self.zip, self.stage, self.job.check)
        self.assertEqual((self.stage / "sub/LICENSE").read_bytes(), b"ok")

    def test_windows_sdk_depth(self):
        wrapper = installer.PACKAGES["sdk"]["folder"]
        example = "test/project/bin/libgdexample.macos.template_debug.framework/Resources/"
        with zipfile.ZipFile(self.zip, "w") as z:
            z.writestr(wrapper + "/" + example, b"")
            z.writestr(wrapper + "/gdextension/extension_api.json", b"api")
            z.writestr(wrapper + "/LICENSE.md", b"license")
        project = self.root / ("p" * max(1, 80 - len(str(self.root)) - 1))
        dest = project / ".cpp-abcdefgh/native_game/tmpabcdefgh/unpack"
        dest.mkdir(parents=True)
        installer.extract(self.zip, dest, self.job.check, sdk_root=wrapper)
        self.assertFalse((dest / wrapper).exists())
        self.assertFalse((dest / "test").exists())
        self.assertTrue((dest / "LICENSE.md").is_file())
        self.assertEqual((dest / "gdextension/extension_api.json").read_bytes(), b"api")

    def test_offline_missing(self):
        with self.assertRaises(FileNotFoundError):
            self.job.archive("sdk")

    def test_bad_checksum(self):
        (self.root / (installer.PACKAGES["sdk"]["folder"] + ".zip")).write_bytes(b"corrupt")
        with self.assertRaisesRegex(ValueError, "Checksum"):
            self.job.archive("sdk")

    def test_cancel_before_process(self):
        (self.root / "cancel").touch()
        with self.assertRaises(InterruptedError):
            self.job.run(["never-start-this"], self.root)

    def test_unknown_project(self):
        dest = self.root / "native_game"
        dest.mkdir()
        (dest / "SConstruct").write_text("keep")
        with self.assertRaisesRegex(ValueError, "Existing"):
            self.job.execute()
        self.assertEqual((dest / "SConstruct").read_text(), "keep")

    @unittest.skipIf(os.name == "nt", "Creating Windows symlinks needs extra privileges")
    def test_linked_destination(self):
        (self.root / "native_game").symlink_to(self.stage, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "linked"):
            self.job.execute()

    def test_api_mismatch(self):
        sdk = self.stage / "godot-cpp"
        (sdk / "gdextension").mkdir(parents=True)
        (sdk / "SConstruct").touch()
        (sdk / "gdextension/extension_api.json").write_text("{}")
        with self.assertRaisesRegex(ValueError, "API mismatch"):
            self.job.build(self.stage)


if __name__ == "__main__":
    unittest.main(verbosity=2)
