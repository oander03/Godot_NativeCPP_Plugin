"""Offline safety checks. Run with Python 3.9 or newer."""
from pathlib import Path
from types import SimpleNamespace
import io
import os
import shutil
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

    def starter(self):
        shutil.copytree(installer.TEMPLATE, self.stage, dirs_exist_ok=True)
        api = self.root / "gdextension/extension_api.json"
        api.parent.mkdir()
        api.write_text(json.dumps({"classes": [{"name": "Node2D", "inherits": "Node"},
                                                {"name": "Area2D", "inherits": "Node2D"}]}))

    def test_class_scaffold_preserves_source_and_registration_on_retry(self):
        self.starter()
        installer.scaffold_class(self.stage, "MyPlayer", "Area2D", self.root)
        src = self.stage / "src"
        self.assertIn("classes/area2d.hpp", (src / "my_player.h").read_text())
        (src / "my_player.cpp").write_text("// manual edits")
        installer.scaffold_class(self.stage, "MyPlayer", "Area2D", self.root)
        installer.scaffold_class(self.stage, "Collectible", "Area2D", self.root)
        self.assertEqual((src / "my_player.cpp").read_text(), "// manual edits")
        self.assertEqual((src / "register_types.cpp").read_text().count("GDREGISTER_CLASS(MyPlayer);"), 1)
        self.assertEqual(json.loads((self.stage / "build_profile.json").read_text())["enabled_classes"].count("Area2D"), 1)

    def test_class_scaffold_rejects_conflicts(self):
        self.starter()
        header = self.stage / "src/my_player.h"
        header.write_text("// keep this")
        for name, base in [("MyPlayer", "Node"), ("Bad/Path", "Node"), ("Area2D", "Node"),
                           ("CppHello", "Node"), ("Controller", "Object")]:
            with self.subTest(name=name), self.assertRaises(ValueError):
                installer.scaffold_class(self.stage, name, base, self.root)
        self.assertEqual(header.read_text(), "// keep this")
        self.assertFalse((self.stage / "classes.json").exists())

    def test_class_scaffold_rolls_back_partial_registration(self):
        self.starter()
        registry = self.stage / "src/register_types.cpp"
        before = registry.read_bytes()
        replace = Path.replace

        def fail_profile(path, dest):
            if dest.name == "build_profile.json":
                raise PermissionError("profile locked")
            return replace(path, dest)

        with patch.object(Path, "replace", fail_profile), self.assertRaises(PermissionError):
            installer.scaffold_class(self.stage, "MyPlayer", "Area2D", self.root)
        self.assertEqual(registry.read_bytes(), before)
        self.assertFalse(list((self.stage / "src").glob("my_player.*")))
        self.assertFalse((self.stage / "classes.json").exists())

    def test_package_versions_are_local_to_one_job(self):
        args = ["setup.py", "--project", str(self.root), "--job", str(self.root),
                "--cache", str(self.root), "--godot", "godot"]
        with patch.object(sys, "argv", args + ["--sdk-version", "4.4.1", "--scons-version", "4.8.1"]):
            older = installer.parse_options()
        with patch.object(sys, "argv", args):
            default = installer.parse_options()
        self.assertEqual(older.packages["sdk"]["project_folder"], "godot-cpp-4.4.1")
        self.assertEqual(older.packages["scons"]["label"], "SCons 4.8.1")
        self.assertEqual(default.packages, json.loads((installer.HERE / "packages.json").read_text()))
        self.assertEqual(older.packages["sdk"]["required"], default.packages["sdk"]["required"])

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
        package = {"url": "https://files.pythonhosted.org/packages/test.whl", "sha256": installer.digest(path)}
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

    def test_download_policy(self):
        for url in ("http://files.pythonhosted.org/packages/file.whl",
                    "https://files.pythonhosted.org.example.org/packages/file.whl"):
            with self.assertRaisesRegex(ValueError, "source"):
                installer.validate_source("scons", dict(installer.PACKAGES["scons"], url=url))
        with self.assertRaisesRegex(ValueError, "redirect"):
            installer.SecureRedirect().redirect_request(None, None, 302, "", {}, "https://example.org/file")
        with self.assertRaisesRegex(ValueError, "archive_root"):
            installer.validate_source("compiler", dict(installer.PACKAGES["compiler"], archive_root="../escape"))

    def test_legacy_archive_requires_matching_digest(self):
        previous = self.root / "old"
        previous.mkdir()
        self.opt.previous_cache = [previous]
        old = previous / "test.whl"
        old.write_bytes(b"old")
        pkg = {"url": "https://files.pythonhosted.org/packages/test.whl",
               "sha256": installer.hashlib.sha256(b"approved").hexdigest()}
        with patch.dict(installer.PACKAGES, {"scons": pkg}):
            with self.assertRaises(FileNotFoundError):
                self.job.archive("scons")
            self.assertFalse((self.root / old.name).exists())
            old.write_bytes(b"approved")
            self.assertEqual(self.job.archive("scons").read_bytes(), old.read_bytes())
            self.assertEqual(self.job.origin, "From cache")

    def test_reserved_windows_names(self):
        for name in ("NUL.txt", "aux", "bin/COM1.dll", "bin/bad.", "bin/name:stream"):
            with self.subTest(name=name), zipfile.ZipFile(self.zip, "w") as z:
                z.writestr(name, b"payload")
            with self.assertRaisesRegex(ValueError, "Unsafe"):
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

    def test_sdk_missing_header_preserves_project(self):
        sdk = self.stage / "godot-cpp"
        for item in installer.PACKAGES["sdk"]["required"]:
            if not item.endswith("gdextension_interface.h"):
                (sdk / item).parent.mkdir(parents=True, exist_ok=True)
                (sdk / item).write_bytes(b"keep")
        with self.assertRaisesRegex(ValueError, "gdextension_interface.h"):
            self.job.build(self.stage)
        self.assertEqual((sdk / "SConstruct").read_bytes(), b"keep")

    def test_partial_cache_preserved_without_wheel(self):
        dest = self.root / "scons"
        dest.mkdir()
        (dest / "old").write_bytes(b"original")
        with self.assertRaises(FileNotFoundError):
            self.job.install("scons", dest, ["missing"])
        self.assertEqual((dest / "old").read_bytes(), b"original")

    def test_empty_module_repaired_from_local_wheel(self):
        dest = self.root / "scons"
        dest.mkdir()
        (dest / "entry").touch()
        with zipfile.ZipFile(self.zip, "w") as z:
            z.writestr("entry", b"restored")
        pkg = {"url": "https://files.pythonhosted.org/packages/test.zip", "sha256": installer.digest(self.zip)}
        with patch.dict(installer.PACKAGES, {"scons": pkg}):
            self.job.begin("scons")
            self.job.install("scons", dest, ["entry"])
        self.assertEqual((dest / "entry").read_bytes(), b"restored")
        self.assertTrue(next(self.root.glob("scons.backup-*/entry")).is_file())

    def test_wrong_scons_version(self):
        (self.stage / "SCons").mkdir()
        (self.stage / "SCons/__init__.py").write_text('__version__="4.8.0"')
        (self.stage / "SCons/Script.py").write_text("# stub")
        with self.assertRaisesRegex(ValueError, "Expected SCons"):
            self.job.check_scons(self.stage)

    def test_bad_download_does_not_replace_existing_archive(self):
        self.opt.offline = False
        self.zip.write_bytes(b"old")
        pkg = {"url": "https://files.pythonhosted.org/packages/test.zip", "sha256": "0" * 64}
        response = io.BytesIO(b"bad")
        response.status, response.headers = 200, {}
        with patch.dict(installer.PACKAGES, {"scons": pkg}), patch.object(installer.urllib.request, "build_opener") as opener:
            opener.return_value.open.return_value = response
            with self.assertRaisesRegex(ValueError, "discarded"):
                self.job.archive("scons")
        self.assertEqual(self.zip.read_bytes(), b"old")
        self.assertFalse(list(self.root.glob("*.part")))

    def test_bad_cache_replaced_only_after_verification(self):
        self.opt.offline = False
        self.zip.write_bytes(b"old")
        pkg = {"url": "https://files.pythonhosted.org/packages/test.zip", "sha256": installer.hashlib.sha256(b"new").hexdigest()}
        response = io.BytesIO(b"new")
        response.status, response.headers = 200, {"Content-Length": "3"}
        with patch.dict(installer.PACKAGES, {"scons": pkg}), patch.object(installer.urllib.request, "build_opener") as opener:
            opener.return_value.open.return_value = response
            self.assertEqual(self.job.archive("scons").read_bytes(), b"new")

    def test_broken_custom_compiler_never_falls_back(self):
        self.opt.compiler = self.stage
        with self.assertRaisesRegex(ValueError, "Custom compiler failed"):
            self.job.compiler()

    @unittest.skipIf(os.name == "nt", "Linux executable fixtures")
    def test_link_failure_falls_back_once(self):
        self.opt.compiler = None
        good = self.root / "valid bin"
        good.mkdir()
        for folder in [self.stage, good]:
            for tool in ("g++", "gcc", "ar"):
                binary = folder / tool
                binary.write_text("#!/bin/sh\necho x86_64-linux-gnu\n")
                binary.chmod(0o755)
        self.job.env["PATH"] = f'{self.stage}:{self.stage}:"{good}"'
        def fake_link(args, directory, timeout):
            if Path(args[0]).parent == self.stage:
                raise RuntimeError("cannot link")
            (directory / args[-1]).touch()
        with patch.object(self.job, "run", side_effect=fake_link) as link:
            self.assertEqual(self.job.compiler(), good)
            self.assertEqual(link.call_count, 2)
        self.assertEqual(self.job.env["PATH"].split(":")[0], str(good))

    def test_transient_log_lock_preserves_offset(self):
        path = self.root / "output.log"
        path.write_bytes(b"hello\n")
        with patch.object(Path, "open", side_effect=PermissionError("locked")):
            self.job.publish()
        self.assertEqual(self.job.offset, 0)
        self.job.publish()
        self.assertEqual((self.root / "terminal-0.txt").read_bytes(), b"hello\n")

    def test_windows_cache_fallback_with_mixed_targets(self):
        cached = self.root / installer.PACKAGES["compiler"]["folder"] / "bin"
        cached.mkdir(parents=True)
        for folder in (self.stage, cached):
            for name in ("g++.exe", "gcc.exe", "ar.exe"):
                (folder / name).write_bytes(b"fixture")
                (folder / name).chmod(0o755)
        self.opt.compiler = None
        self.job.env["PATH"] = str(self.stage)
        self.job.begin("compiler")
        def machine(args, **kwargs):
            if Path(args[0]) == self.stage / "gcc.exe":
                return b"i686-w64-mingw32"
            return b"x86_64-w64-windows-gnu"
        def link(args, directory, timeout):
            self.assertIn("-shared", args)
            (directory / args[-1]).write_bytes(b"linked")
        with patch.object(installer, "WIN", True), patch.object(installer.subprocess, "check_output", side_effect=machine), \
                patch.object(installer.subprocess, "run"), patch.object(self.job, "run", side_effect=link):
            self.assertEqual(self.job.compiler(), cached)
            self.assertEqual(self.job.origin, "Cache")

    def test_repair_rollback_on_promotion_failure(self):
        dest = self.root / "scons"
        dest.mkdir()
        (dest / "original").write_text("keep")
        with zipfile.ZipFile(self.zip, "w") as z:
            z.writestr("entry", b"valid")
        pkg = {"url": "https://files.pythonhosted.org/packages/test.zip", "sha256": installer.digest(self.zip)}
        rename = Path.rename
        def fail_promotion(source, target):
            if source.name == "unpack":
                raise OSError("simulated rename failure")
            return rename(source, target)
        with patch.dict(installer.PACKAGES, {"scons": pkg}), patch.object(Path, "rename", fail_promotion):
            with self.assertRaisesRegex(OSError, "simulated"):
                self.job.install("scons", dest, ["entry"])
        self.assertEqual((dest / "original").read_text(), "keep")

    def test_selected_folder_never_replaced(self):
        dest = self.root / "Shared tools"
        dest.mkdir()
        (dest / "keep").write_bytes(b"personal file")
        self.opt.install = ["scons"]
        with self.assertRaisesRegex(ValueError, "No files changed"):
            self.job.chosen_install("scons", dest, ["SCons/__main__.py"])
        self.assertEqual((dest / "keep").read_bytes(), b"personal file")

    def test_missing_choice_requires_new_consent(self):
        with patch.object(self.job, "archive") as fetch:
            with self.assertRaises(FileNotFoundError):
                self.job.chosen_install("sdk", self.root / "deleted", ["SConstruct"])
            fetch.assert_not_called()

    def test_old_stage_only_removes_duplicate(self):
        old = self.root / ".staging" / installer.LIB
        installed = self.root / "bin" / installer.LIB
        old.parent.mkdir()
        installed.parent.mkdir()
        installed.write_bytes(b"installed")
        old.write_bytes(b"other")
        installer.remove_old_stage(self.root)
        self.assertTrue(old.exists())
        keep = old.parent / "mine"
        keep.write_bytes(b"keep")
        old.write_bytes(installed.read_bytes())
        installer.remove_old_stage(self.root)
        self.assertFalse(old.exists())
        self.assertEqual(keep.read_bytes(), b"keep")

    def test_external_sdk_preserves_build_script(self):
        file = self.stage / "SConstruct"
        original = (installer.TEMPLATE / "SConstruct").read_bytes()
        file.write_bytes(original)
        folder = self.root / "SDK with spaces"
        with self.job.build_script(self.stage, folder) as flags:
            script = self.stage / flags[1]
            self.assertIn((folder / "SConstruct").as_posix(), script.read_text())
        self.assertFalse(script.exists())
        self.assertEqual(file.read_bytes(), original)

    def test_compiler_update_replaces_only_selected_root_and_rolls_back(self):
        self.opt.only = "compiler"
        self.job.packages = {"compiler": {"expected": "GCC 16.2.0", "folder": "gcc-16.2.0"}}
        selected = self.stage / "selected"
        other = self.stage / "other"

        def populate(root, content):
            (root / "bin").mkdir(parents=True)
            (root / "x86_64-w64-mingw32").mkdir()
            for name in installer.COMPILER_FILES:
                (root / name).write_bytes(content)

        populate(selected, b"old")
        populate(other, b"other")
        folder = selected / "bin"
        with patch.object(installer, "WIN", True), patch.object(self.job, "install",
                side_effect=lambda name, dest, required: populate(dest, b"new")):
            self.job.origin = "Cache"
            extra = selected / "project.godot"
            extra.touch()
            with self.assertRaisesRegex(ValueError, "unknown files"):
                self.job.replace_compiler(folder, lambda *_: True)
            extra.unlink()
            with self.assertRaisesRegex(ValueError, "final location"):
                self.job.replace_compiler(folder, lambda path, origin: path != selected.with_name("gcc-16.2.0") / "bin")
            self.assertEqual((folder / "g++.exe").read_bytes(), b"old")
            updated = self.job.replace_compiler(folder, lambda *_: True)
        self.assertEqual(updated, selected.with_name("gcc-16.2.0") / "bin")
        self.assertFalse(selected.exists())
        self.assertEqual((updated / "g++.exe").read_bytes(), b"new")
        self.assertEqual((other / "bin/g++.exe").read_bytes(), b"other")
        self.assertEqual(set(self.stage.iterdir()), {updated.parent, other})

    def test_replacement_uses_numbered_cache_name_and_skips_other_copies(self):
        old = self.root / "gcc-16.1.0"
        old.mkdir()
        (old / "version").write_text("old")
        for name in ("gcc-16.2.0", "gcc-16.2.0-2"):
            (self.root / name).mkdir()
        self.job.packages = {"compiler": {"folder": "gcc-16.2.0"}}

        def install(name, dest, required):
            dest.mkdir()
            (dest / "version").write_text("new")

        with patch.object(self.job, "install", side_effect=install):
            updated = self.job.replace_installation("compiler", old, [], lambda: "old", lambda _: True)
        self.assertEqual(updated.name, "gcc-16.2.0-3")
        self.assertEqual((updated / "version").read_text(), "new")
        self.assertFalse(old.exists())
        self.assertTrue((self.root / "gcc-16.2.0-2").is_dir())

    def test_replacement_falls_back_when_only_root_rename_is_denied(self):
        old = self.stage / "compiler"
        old.mkdir()
        (old / "version").write_text("old")
        self.job.packages = {"compiler": {"folder": "gcc-16.2.0"}}
        rename = Path.rename

        def install(name, dest, required):
            dest.mkdir()
            (dest / "version").write_text("new")

        def deny_root(path, dest):
            if path == old:
                raise PermissionError("Windows denied root rename")
            return rename(path, dest)

        dest = old.with_name("gcc-16.2.0")
        with patch.object(self.job, "install", side_effect=install), patch.object(Path, "rename", deny_root):
            with self.assertRaisesRegex(ValueError, "final location"):
                self.job.replace_installation("compiler", old, [], lambda: "old", lambda path: path != dest)
            self.assertEqual((old / "version").read_text(), "old")
            self.assertFalse(dest.exists())
            updated = self.job.replace_installation("compiler", old, [], lambda: "old", lambda _: True)
        self.assertEqual(updated, dest)
        self.assertEqual((updated / "version").read_text(), "new")
        self.assertEqual(list(self.stage.iterdir()), [updated])

    def test_selected_compiler_install(self):
        dest = self.root / "custom tools"
        self.opt.install = ["compiler"]
        self.job.begin("compiler")
        folder = installer.PACKAGES["compiler"]["folder"]
        with zipfile.ZipFile(self.zip, "w") as archive:
            archive.writestr(folder + "/bin/g++.exe", b"fixture")
        with patch.object(self.job, "archive", return_value=self.zip):
            self.job.chosen_install("compiler", dest, ["bin/g++.exe"])
        self.assertTrue((dest / "bin/g++.exe").is_file())
        self.assertTrue((dest / ".gdignore").is_file())

    def test_api_mismatch(self):
        sdk = self.stage / "godot-cpp"
        for item in installer.PACKAGES["sdk"]["required"]:
            (sdk / item).parent.mkdir(parents=True, exist_ok=True)
            (sdk / item).write_bytes(b"present")
        (sdk / "gdextension/extension_api.json").write_text("{}")
        with self.assertRaisesRegex(ValueError, "API mismatch"):
            self.job.build(self.stage)


if __name__ == "__main__":
    unittest.main(verbosity=2)
