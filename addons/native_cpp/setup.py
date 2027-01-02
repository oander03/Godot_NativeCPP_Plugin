"""Editor-only installer. Generated projects use plain SCons without this file."""
import argparse
import faulthandler
import traceback
import contextlib
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import urllib.request
from urllib.parse import urlsplit
import zipfile

HERE = Path(__file__).resolve().parent
TEMPLATE = HERE / "templates" / "native_game"
PACKAGES = json.loads((HERE / "packages.json").read_text("utf-8"))
WIN = os.name == "nt"
HOST = "windows" if WIN else "linux"
LIB = "libgame." + HOST + ".template_debug.x86_64." + ("dll" if WIN else "so")
LOCK = json.loads((TEMPLATE / "dependencies.json").read_text("utf-8"))
MIB = 1024 * 1024
COMPILER_FILES = ("bin/g++.exe", "bin/gcc.exe", "bin/ar.exe")


def linked(path):
    try:
        return path.is_symlink() or (os.name == "nt" and getattr(path.lstat(), "st_reparse_tag", 0) == stat.IO_REPARSE_TAG_MOUNT_POINT)
    except FileNotFoundError:
        return False


def safe_component(name):
    return (isinstance(name, str) and bool(name) and not name.endswith((" ", "."))
            and not re.search(r'[<>:"/\\|?*\x00-\x1f]', name)
            and not re.fullmatch(r"CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]", name.split(".")[0].rstrip(), re.I))


def validate_source(name, package):
    url = package["url"]
    sources = {
        "sdk": ("https://codeload.github.com/godotengine/godot-cpp/zip/",),
        "scons": ("https://files.pythonhosted.org/packages/",),
        "compiler": tuple(f"https://github.com/{repo}/releases/download/" for repo in
                          ("brechtsanders/winlibs_mingw", "mstorsjo/llvm-mingw", "skeeto/w64devkit")),
        "python": ("https://www.python.org/ftp/python/",),
    }
    if (not url.startswith(sources[name]) or not safe_component(url.split("/")[-1])
            or any(c in url for c in ("?", "#", "\\", "/../", "%", "\r", "\n"))):
        raise ValueError(f"Blocked unexpected {name} download source.")
    for field in ("folder", "archive_root", "project_folder"):
        if field in package and not safe_component(package[field]):
            raise ValueError(f"Unsafe {name} {field}.")
    if not re.fullmatch("[0-9a-fA-F]{64}", package.get("sha256", "")):
        raise ValueError(f"Missing or invalid {name} checksum.")


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(MIB), b""):
            h.update(block)
    return h.hexdigest()


def remove_old_stage(root):
    # Older builds kept a duplicate. Never remove a different library or unknown files.
    stage = root / ".staging"
    old, installed = stage / LIB, root / "bin" / LIB
    if not stage.is_dir() or linked(stage):
        return
    with contextlib.suppress(OSError):
        if old.is_file() and not old.is_symlink() and installed.is_file() and digest(old) == digest(installed):
            old.unlink()
        stage.rmdir()


def validate_project(root):
    if linked(root):
        raise ValueError("Refusing linked native_game folder.")
    if root.exists():
        expected = ["dependencies.json", "game.gdextension", "SConstruct", "src/cpp_hello.h",
                    "src/cpp_hello.cpp", "src/register_types.cpp", "src/register_types.h"]
        if not all((root / f).is_file() for f in expected):
            raise ValueError("Existing native_game is not the starter project. Nothing overwritten.")
        for f in ("dependencies.json", "game.gdextension"):
            if (root / f).read_text("utf-8") != (TEMPLATE / (f + (".in" if f.endswith("extension") else ""))).read_text("utf-8"):
                raise ValueError(f"Custom {f} detected. Use the manual build to preserve its configuration.")
        for name in ("src", "bin", "godot-cpp", ".staging"):
            path = root / name
            if linked(path):
                raise ValueError(f"Refusing linked folder: {path}")


def safe_dir(path):
    if linked(path):
        raise ValueError(f"Refusing linked directory: {path}")
    path.mkdir(parents=True, exist_ok=True)


def extract(archive, target, check, sdk_root=None):
    """Only create regular files and directories in a new, private staging tree."""
    with retry_busy(lambda: zipfile.ZipFile(archive)) as z:
        entries = z.infolist()
        size = sum(i.file_size for i in entries)
        if size > 2048 * MIB or len(entries) > 60000:
            raise ValueError("Archive exceeds package limits.")
        if shutil.disk_usage(target).free < size + 32 * MIB:
            raise OSError(f"Insufficient space to unpack {archive.name}.")
        root = target.resolve()
        seen = set()
        for i in entries:
            check()
            parts = i.filename.removesuffix("/").split("/")
            identity = "/".join(parts).casefold() if WIN else "/".join(parts)
            if (identity in seen or i.orig_filename != i.filename or i.flag_bits & 1
                    or not all(map(safe_component, parts)) or stat.S_ISLNK(i.external_attr >> 16)):
                raise ValueError(f"Unsafe archive entry: {i.filename}")
            seen.add(identity)
            if sdk_root:
                # Strip the commit-labelled wrapper BEFORE creating any path.
                # The upstream test project includes deeply nested macOS frameworks.
                if parts[0] != sdk_root:
                    raise ValueError("Unexpected godot-cpp archive root.")
                parts = parts[1:]
                if not parts or parts[0] == "test":
                    continue
            dest = target.joinpath(*parts)
            if root not in dest.resolve().parents:
                raise ValueError("Archive entry left staging directory.")
            if i.is_dir():
                dest.mkdir(parents=True, exist_ok=True)
            else:
                dest.parent.mkdir(parents=True, exist_ok=True)
                with z.open(i) as src, dest.open("xb") as out:
                    while block := src.read(MIB):
                        check()
                        out.write(block)


class SecureRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        target = urlsplit(newurl)
        allowed = {"github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com",
                   "github-releases.githubusercontent.com", "files.pythonhosted.org", "codeload.github.com"}
        if (target.scheme != "https" or target.hostname not in allowed or target.username is not None
                or target.port not in (None, 443) or "\\" in newurl):
            raise ValueError("Blocked redirect to an unapproved download server.")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def retry_busy(operation):
    """A Windows scanner can briefly hold a newly created download or status file."""
    for pause in (0.04, 0.08, 0.16, 0.32, 0.64):
        try:
            return operation()
        except PermissionError:
            time.sleep(pause)
    return operation()


def publish_file(path, data):
    # Readers never touch the writer's handle. Final paths are immutable.
    temp = path.with_name(path.name + ".part")
    retry_busy(lambda: temp.write_bytes(data))
    retry_busy(lambda: temp.replace(path))


def class_filename(name):
    # Same word boundaries as godot-cpp's generated class headers.
    words = re.sub(r"(.)([A-Z][a-z]+)", r"\1_\2", name)
    words = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", words)
    return words.replace("2_D", "2D").replace("3_D", "3D").lower()


def scaffold_class(root, name, base, sdk):
    """Add a class to the standard starter without regenerating user source."""
    if not all(re.fullmatch(r"[A-Z][A-Za-z0-9_]{0,79}", token) and "__" not in token
               for token in (name, base)):
        raise ValueError("Use a C++ class name starting with a capital letter.")
    api = json.loads((sdk / "gdextension/extension_api.json").read_text("utf-8"))
    classes = {item["name"]: item for item in api["classes"]}
    parent = base
    while parent and parent != "Node":
        parent = classes.get(parent, {}).get("inherits")
    builtins = {item["name"] for item in api.get("builtin_classes", [])}
    if parent != "Node" or name in classes or name in builtins or name == "CppHello":
        raise ValueError(f"Check {name} and its base {base} against the selected SDK.")
    stem = class_filename(name)
    if not safe_component(stem):
        raise ValueError("Choose a different class name.")
    src = root / "src"
    registry = src / "register_types.cpp"
    profile = root / "build_profile.json"
    index = root / "classes.json"
    header, source = src / (stem + ".h"), src / (stem + ".cpp")
    paths = [header, source, registry, profile, index]
    if any(linked(path) for path in paths):
        raise ValueError("Cannot scaffold into linked files.")
    original = {path: path.read_bytes() if path.exists() else None for path in paths}
    entries = json.loads(original[index] or b"{}")
    if not isinstance(entries, dict):
        raise ValueError("Expected an object in classes.json.")
    if name in entries:
        if entries[name] == {"base": base, "file": stem} and header.is_file() and source.is_file():
            return
        raise ValueError(f"Conflicting or incomplete class {name}. Check classes.json.")
    if header.exists() or source.exists() or any(other.lower() == name.lower() for other in entries):
        raise ValueError(f"Files for {name} already exist. Choose a new name.")
    if not original[registry] or not original[profile]:
        raise ValueError("The starter needs src/register_types.cpp and build_profile.json.")
    registration = original[registry].decode("utf-8")
    include = '#include "cpp_hello.h"'
    register = "GDREGISTER_CLASS(CppHello);"
    lines = [line.strip() for line in registration.splitlines()]
    if (lines.count(include) != 1 or lines.count(register) != 1
            or registration.count(include) != 1 or registration.count(register) != 1
            or re.search(rf"\b{re.escape(name)}\b", registration)):
        raise ValueError("Custom registration detected. Check src/register_types.cpp before adding a class.")
    newline = "\r\n" if "\r\n" in registration else "\n"
    registration = registration.replace(include, include + newline + f'#include "{stem}.h"')
    registration = registration.replace(register, register + newline + f"        GDREGISTER_CLASS({name});")
    config = json.loads(original[profile])
    enabled = config.get("enabled_classes")
    if not isinstance(enabled, list) or base in config.get("disabled_classes", []):
        raise ValueError("Check enabled_classes in build_profile.json.")
    entries[name] = {"base": base, "file": stem}
    files = {}
    for dest, suffix in ((header, "h"), (source, "cpp")):
        template = (HERE / "templates" / f"node.{suffix}.txt").read_text("utf-8")
        files[dest] = (template.replace("@CLASS@", name).replace("@BASE@", base)
                       .replace("@HEADER@", class_filename(base)).replace("@FILE@", stem)).encode()
    files[registry] = registration.encode()
    if base not in enabled:
        enabled.append(base)
        files[profile] = (json.dumps(config, indent=4) + "\n").encode()
    files[index] = (json.dumps(entries, indent=4) + "\n").encode()
    changed = []
    with tempfile.TemporaryDirectory(prefix=".classes-", dir=root) as temp:
        try:
            for path, data in files.items():
                if original[path] is None:
                    with path.open("xb") as output:
                        try:
                            output.write(data)
                            output.flush()
                        except OSError:
                            output.close()
                            path.unlink()
                            raise
                    changed.append(path)
                else:
                    staged = Path(temp) / path.name
                    staged.write_bytes(data)
                    if path.read_bytes() != original[path]:
                        raise ValueError(f"{path.name} changed. Retry creation.")
                    staged.replace(path)
                    changed.append(path)
        except BaseException:
            for path in reversed(changed):
                if path.read_bytes() == files[path]:
                    if original[path] is None:
                        path.unlink()
                    else:
                        path.write_bytes(original[path])
            raise


class Job:
    """One isolated worker invocation, including its environment and progress stream."""

    def __init__(self, options, log):
        self.opt = options
        self.packages = getattr(options, "packages", PACKAGES)
        self.validation_failed = False
        self.log = log
        self.offset = 0
        self.sequence = 0
        self.step_number = 0
        self.active = None
        self.env = os.environ.copy()
        for key in ("PYTHONPATH", "PYTHONHOME", "SCONSFLAGS", "SCONS_LIB_DIR",
                    "SCONS_CACHE", "MINGW_PREFIX", "NATIVE_GAME_OUTPUT"):
            self.env.pop(key, None)

    def say(self, message):
        print(message, file=self.log, flush=True)
        self.publish()

    def publish(self):
        # Never ask Godot to reopen a file held by a Windows child process.
        # Publish complete lines in closed, ordered batches. Keep output.log intact.
        path = self.opt.job / "output.log"
        if not path.is_file():
            return
        try:
            with path.open("rb") as source:
                source.seek(self.offset)
                data = source.read()
        except PermissionError:
            return  # A transient Windows file lock must not kill a running build.
        end = data.rfind(b"\n") + 1
        if not end:
            return
        try:
            publish_file(self.opt.job / f"terminal-{self.sequence}.txt", data[:end])
        except OSError:
            # The next poll retries the same bytes. Never abort a build over UI output.
            return
        self.offset += end
        self.sequence += 1

    def event(self, state, detail="", folder=None):
        if not self.active:
            return
        seconds = time.monotonic() - self.started
        fields = [self.active, state, seconds, detail]
        if folder is not None:
            fields.append(str(folder))
        payload = json.dumps(fields).encode("utf-8")
        try:
            publish_file(self.opt.job / f"step-{self.step_number}.json", payload)
            self.step_number += 1
        except OSError as error:
            self.say(f"Progress update delayed: {error}")
        extra = "" if detail.startswith(state) else detail
        self.say(f"[{time.strftime('%H:%M:%S')}] {self.active}  {state}  {extra}  ({seconds:.2f} s)")

    def begin(self, name):
        self.started = time.monotonic()
        self.active = name
        self.origin = "Installed"
        self.event("Checking")

    def verified(self, folder=None):
        self.event("Verified", self.origin, folder)
        self.active = None

    def check(self):
        if (self.opt.job / "cancel").exists():
            raise InterruptedError("Cancelled. No new library published.")

    def archive(self, name):
        package = self.packages[name]
        validate_source(name, package)
        url = package["url"]
        limit = (420 if name == "compiler" else 240) * MIB
        filename = package["folder"] + ".zip" if name == "sdk" else url.split("/")[-1]
        path = self.opt.cache / filename
        if linked(path):
            raise ValueError(f"Refusing linked package: {path}")
        commit = package.get("commit") if name == "sdk" else None
        stamp = path.with_suffix(".zip.sha256")
        expected = package["sha256"].lower()
        if commit:
            if not re.fullmatch("[0-9a-f]{40}", commit) or url != "https://codeload.github.com/godotengine/godot-cpp/zip/" + commit:
                raise ValueError("Unexpected SDK source")
            if linked(stamp):
                raise ValueError("Refusing linked SDK checksum.")
            expected = stamp.read_text("ascii").strip() if stamp.is_file() else ""
        if path.exists():
            self.say(f"Verifying {filename}")
            if path.stat().st_size <= limit and retry_busy(lambda: digest(path)) == expected:
                self.say(f"Verified cached SHA-256 for {filename}")
                self.origin = "From cache"
                return path
            if self.opt.offline:
                raise ValueError(f"Checksum mismatch for {path}. Disable Offline to download a fresh copy.")
            self.say("Cached checksum mismatch. Fetching a verified replacement.")
        elif expected and not commit:
            for previous in getattr(self.opt, "previous_cache", ()):
                old = previous / filename
                if linked(previous) or linked(old) or not old.is_file() or old.stat().st_size > limit:
                    continue
                self.check()
                with tempfile.TemporaryDirectory(dir=self.opt.cache) as temp:
                    candidate = Path(temp) / filename
                    shutil.copyfile(old, candidate)
                    if digest(candidate) != expected:
                        self.say(f"Warning: Ignored damaged legacy archive {old}")
                        continue
                    self.check()
                    retry_busy(lambda: candidate.replace(path))
                self.say(f"Verified and reused {filename} from the previous cache.")
                self.origin = "From cache"
                return path
        if self.opt.offline:
            raise FileNotFoundError(f"Offline mode requires {path}. Turn off Offline or add this archive.")
        self.event("Downloading")
        self.say(f"Getting {filename} from {url.split('/')[2]}")
        opener = urllib.request.build_opener(SecureRedirect())
        # A single file can be promoted without removing a temp directory after download.
        fd, partial = tempfile.mkstemp(dir=self.opt.cache, suffix=".part")
        temp_file = Path(partial)
        try:
            with os.fdopen(fd, "wb") as out, opener.open(url, timeout=20) as response:
                if response.status != 200:
                    raise OSError(f"HTTP {response.status} for {filename}")
                length = int(response.headers.get("Content-Length", "0"))
                if length < 0 or length > limit:
                    raise ValueError("Download exceeds package size limit.")
                if length and shutil.disk_usage(self.opt.cache).free < length + 32 * MIB:
                    raise OSError("Insufficient cache space. Free disk space and retry.")
                total = 0
                while block := response.read(256 * 1024):
                    self.check()
                    total += len(block)
                    if total > limit:
                        raise ValueError("Download exceeds package size limit.")
                    out.write(block)
                    if total // (8 * MIB) != (total - len(block)) // (8 * MIB):
                        progress = f" ({total * 100 // length}%)" if length else ""
                        self.say(f"  {total // MIB} MiB downloaded{progress}")
                if length and length != total:
                    raise OSError("Incomplete download. Retry setup.")
            actual = digest(temp_file)
            if commit:
                with zipfile.ZipFile(temp_file) as archive:
                    if archive.comment != commit.encode("ascii"):
                        raise ValueError("Unexpected SDK commit")
                    info = archive.getinfo(package["folder"] + "/gdextension/extension_api.json")
                    if info.file_size > 32 * MIB:
                        raise ValueError("Unexpected SDK API size.")
                    api = archive.read(info)
                    if hashlib.sha256(api).hexdigest() != package["api_sha256"]:
                        raise ValueError("Unexpected SDK API")
                if not expected:
                    publish_file(stamp, actual.encode("ascii"))
                    expected = actual
            if actual != expected:
                raise ValueError(f"Checksum mismatch for {filename}. Download discarded.")
            self.check()
            retry_busy(lambda: temp_file.replace(path))
        finally:
            with contextlib.suppress(OSError):
                temp_file.unlink(missing_ok=True)
        self.say(f"Verified {filename}  SHA-256 {actual}")
        self.origin = "Downloaded " + time.strftime("%H:%M:%S")
        self.event("Downloaded", self.origin)
        return path

    def install(self, name, dest, required, validate=None, managed=True):
        if linked(dest):
            raise ValueError(f"Refusing linked installation: {dest}")

        def verify(base):
            for item in required:
                file = base / item
                if not file.is_file() or not file.stat().st_size:
                    if not managed and base == dest:
                        raise ValueError(f"Missing {file}. No files changed. Choose a different folder.")
                    raise ValueError(f"Incomplete {name}: missing or empty {file}")
            if validate:
                validate(base)

        repair = dest.exists()
        if repair and not managed:
            # Never move, merge or repair an existing user-selected directory.
            verify(dest)
            self.origin = "Custom"
            return dest
        if repair:
            safe_dir(dest)
            try:
                verify(dest)
                return dest
            except ValueError as error:
                if name not in ("scons", "compiler"):
                    raise ValueError(f"{error}. Move {dest} aside and retry.") from error
                self.say(f"{error}. Restoring {name} from the pinned package.")
        archive = self.archive(name)
        self.event("Unpacking", self.origin)
        self.say(f"Unpacking {archive.name}")
        with tempfile.TemporaryDirectory(dir=dest.parent) as temp:
            base = Path(temp) / "unpack"
            base.mkdir()
            if not managed:
                (Path(temp) / ".gdignore").touch()
            extract(archive, base, self.check,
                    sdk_root=self.packages["sdk"]["folder"] if name == "sdk" else None)
            if name == "compiler":
                base /= self.packages[name].get("archive_root", self.packages[name]["folder"])
            try:
                verify(base)
            except Exception:
                self.validation_failed = True
                raise
            if name == "sdk" or not managed:
                (base / ".gdignore").touch()
            self.check()
            # Preserve a damaged installation until its replacement has passed validation.
            if repair:
                backup = dest.with_name(dest.name + ".backup-" + Path(temp).name)
                retry_busy(lambda: dest.rename(backup))

            try:
                retry_busy(lambda: base.rename(dest))
            except OSError:
                if repair and not dest.exists():
                    retry_busy(lambda: backup.rename(dest))
                raise
            if repair:
                self.say(f"Previous cache saved at {backup}")
        return dest

    def run(self, args, cwd, timeout=3600):
        self.check()
        start = time.monotonic()
        with subprocess.Popen(args, cwd=cwd, env=self.env, stdin=subprocess.DEVNULL,
                              stdout=self.log, stderr=subprocess.STDOUT,
                              start_new_session=not WIN,
                              creationflags=subprocess.CREATE_NO_WINDOW if WIN else 0) as proc:
            try:
                while proc.poll() is None:
                    self.check()
                    if time.monotonic() - start > timeout:
                        raise TimeoutError(f"{args[0]} timed out.")
                    self.publish()
                    time.sleep(0.075)
            except BaseException:
                if proc.poll() is None:
                    if WIN:
                        subprocess.run([str(Path(os.environ["SystemRoot"]) / "System32/taskkill.exe"),
                                        "/PID", str(proc.pid), "/T", "/F"],
                                       stdout=self.log, stderr=self.log, timeout=15)
                    else:
                        with contextlib.suppress(ProcessLookupError):
                            os.killpg(proc.pid, signal.SIGKILL)
                raise
            self.publish()
            if proc.returncode:
                raise RuntimeError(f"{Path(args[0]).name} exited with code {proc.returncode}. See output above.")
        self.check()

    def chosen_install(self, name, dest, required, validate=None):
        # Only explicit, confirmed download destinations may create a new tree.
        # Never repair, move or merge an existing user-selected directory.
        self.check()
        requested = name in getattr(self.opt, "install", ())
        if linked(dest):
            raise ValueError(f"Refusing linked destination: {dest}")
        if not dest.is_dir():
            if not requested or not dest.parent.is_dir():
                raise FileNotFoundError(f"Selected {name} folder unavailable: {dest}. Choose the folder again.")
            self.say(f"Installing {name} into {dest}")
        self.install(name, dest, required, validate, managed=False)
        self.say(f"Using {name} from {dest}")

    @contextlib.contextmanager
    def build_script(self, root, sdk):
        local = sdk == root / "godot-cpp"
        # Existing starters hard-code a relative SConscript. Adapt only this
        # invocation, leaving the user's SConstruct and local SDK untouched.
        source = (root / "SConstruct").read_text(encoding="utf-8")
        original = 'SConscript("godot-cpp/SConstruct")'
        if source.count(original) != 1:
            if local:
                yield []
                return
            raise ValueError("Custom SConstruct detected. Use the project SDK or a manual build.")
        replacement = 'SConscript(' + ascii((sdk / "SConstruct").as_posix()) + ')'
        if local:
            replacement = original
        if hasattr(self, "compiler_id") and "env = " + original in source:
            # Import the same base environment as upstream, with a compiler-specific
            # define in both the SDK and game object action signatures.
            init = ('env = Environment(tools=["default"], PLATFORM="")\n'
                    f'env.Append(CPPDEFINES=["NATIVE_CPP_TOOL_{self.compiler_id}"])\n'
                    'Export("env")\n')
            source = source.replace("env = " + original, init + "env = " + original)
        if hasattr(self, "signatures"):
            # Keep the reusable signature database outside the source tree.
            source = "SConsignFile(" + ascii(self.signatures.as_posix()) + ")\n" + source
            if 'source=Glob("src/*.cpp"),' in source and 'output = os.environ.get("NATIVE_GAME_OUTPUT", "bin")' in source:
                source = source.replace('source=Glob("src/*.cpp"),',
                    f'source=[env.SharedObject(target={ascii(self.objects.as_posix())} + "/" + f.name + env["SHOBJSUFFIX"], source=f) for f in Glob("src/*.cpp")],')
        with tempfile.NamedTemporaryFile(dir=root, prefix=".cpp-build-", suffix=".tmp",
                                         delete=False, mode="w", encoding="utf-8") as stream:
            script = Path(stream.name)
            stream.write(source.replace(original, replacement))
        try:
            yield ["-f", script.name]
        finally:
            script.unlink(missing_ok=True)

    def replace_compiler(self, folder, probe):
        root = folder.parent
        if (not WIN or self.opt.only != "compiler" or folder.name.lower() != "bin"
                or not folder.is_absolute() or root == root.parent or linked(root) or linked(folder)
                or root.resolve() != root or not self.packages["compiler"].get("expected")):
            raise ValueError("Choose a dedicated, unlinked Windows GCC installation.")
        # System package managers and mixed tool directories own their own files.
        allowed = {"bin", "include", "lib", "libexec", "share", "etc", "licenses",
                   "x86_64-w64-mingw32", "i686-w64-mingw32", "version_info.txt",
                   "mingwvars.bat", "build-mingw64.sh", "test-mingw64.sh",
                   "test-mingw64.bat", ".gdignore"}

        def snapshot():
            if (linked(root) or linked(folder) or not (root / "x86_64-w64-mingw32").is_dir()
                    or any(p.name.lower() not in allowed or linked(p) for p in root.iterdir())
                    or any(linked(root / name) for name in COMPILER_FILES)):
                raise ValueError("This folder contains shared or unknown files. Choose a separate GCC download.")
            return root.stat().st_ino, [digest(root / name) for name in COMPILER_FILES]

        return self.replace_installation(
            "compiler", root, COMPILER_FILES, snapshot,
            lambda path: probe(path / "bin", self.origin)
        ) / "bin"

    def replace_installation(self, name, root, required, snapshot, verify):
        before = snapshot()
        package = self.packages[name]
        folder_name = package["folder"]
        if name == "sdk" and root.parent != self.opt.cache:
            folder_name = "godot-cpp-" + package["label"].split()[-1]
        if not safe_component(folder_name):
            raise ValueError("Invalid installation folder name.")
        base = root.parent / folder_name
        dest = base
        for number in range(2, 10000):
            if dest == root or (not dest.exists() and not linked(dest)):
                break
            dest = base.with_name(f"{base.name}-{number}")
        else:
            raise ValueError("Too many copies. Choose another folder.")
        with tempfile.TemporaryDirectory(prefix=".nativecpp-", dir=root.parent) as temp:
            candidate = Path(temp) / "candidate"
            self.install(name, candidate, required)
            if (root / ".gdignore").is_file():
                (candidate / ".gdignore").touch()
            if not verify(candidate):
                raise ValueError(f"The new {name} failed verification. Original preserved.")
            self.check()
            if snapshot() != before:
                raise ValueError(f"{name} changed during installation. Rescan and retry.")
            previous = root.with_name(root.name + ".previous-" + Path(temp).name)
            try:
                retry_busy(lambda: root.rename(previous))
            except PermissionError:
                self.swap_contents(root, dest, candidate, previous, verify)
            else:
                try:
                    if dest.exists() or linked(dest):
                        raise FileExistsError(f"Destination already exists: {dest}")
                    retry_busy(lambda: candidate.rename(dest))
                    if not verify(dest):
                        raise ValueError("The replacement failed in its final location.")
                except BaseException:
                    try:
                        if not candidate.exists():
                            retry_busy(lambda: dest.rename(candidate))
                        retry_busy(lambda: previous.rename(root))
                    except OSError as rollback:
                        raise OSError(f"Could not restore {root}. Original files are in {previous}.") from rollback
                    raise
            try:
                shutil.rmtree(previous)
            except OSError as error:
                self.say(f"Warning: Could not fully remove {previous}: {error}")
        return dest

    def swap_contents(self, root, dest, candidate, previous, verify):
        self.say(f"Windows could not rename {root}. Trying to move its contents individually.")
        previous.mkdir()
        moved, added = [], []
        promoted = False
        try:
            for item in list(root.iterdir()):
                retry_busy(lambda: item.rename(previous / item.name))
                moved.append(item.name)
            if dest == root:
                for item in list(candidate.iterdir()):
                    retry_busy(lambda: item.rename(root / item.name))
                    added.append(item.name)
            else:
                if dest.exists() or linked(dest):
                    raise FileExistsError(f"Destination already exists: {dest}")
                retry_busy(lambda: candidate.rename(dest))
                promoted = True
            if not verify(dest):
                raise ValueError("The replacement failed in its final location.")
            if dest != root:
                try:
                    retry_busy(root.rmdir)
                except PermissionError:
                    if any(root.iterdir()):
                        raise
                    self.say(f"Warning: Windows left an empty folder at {root}. The installation moved to {dest}.")
        except BaseException as error:
            try:
                if promoted:
                    retry_busy(lambda: dest.rename(candidate))
                for name in reversed(added):
                    retry_busy(lambda: (root / name).rename(candidate / name))
                for name in reversed(moved):
                    retry_busy(lambda: (previous / name).rename(root / name))
                previous.rmdir()
            except OSError as rollback:
                raise OSError(f"Could not restore {root}. Original files are in {previous}.") from rollback
            if isinstance(error, PermissionError):
                raise PermissionError(f"Cannot rename or remove {root}. Close programs using it and check folder permissions. The original installation was restored.") from error
            raise

    def replace_dependency(self, name, root):
        pkg = self.packages[name]
        required = pkg["required"]
        anchor = {"sdk": "gdextension/extension_api.json",
                  "scons": "SCons/__init__.py", "python": "python.exe"}[name]
        if (not root.is_absolute() or root == root.parent or root.resolve() != root
                or linked(root) or not (root / anchor).is_file()
                or root == self.opt.project or root in self.opt.project.parents):
            raise ValueError(f"Choose a dedicated {name} installation folder.")

        def snapshot():
            allowed = {"scons": {"SCons", ".gdignore", "bin"},
                       "sdk": None, "python": None}[name]
            entries = list(root.iterdir())
            if (root.resolve() != root or any(linked(p) or p.name == ".git" for p in entries)
                    or (allowed and any(p.name not in allowed and not p.name.endswith(".dist-info") for p in entries))
                    or (name == "python" and (not list(root.glob("python*._pth")) or any(p.is_dir() for p in entries)))):
                raise ValueError(f"Cannot replace {root}. Choose a dedicated package folder.")
            return root.stat().st_ino, digest(root / anchor)

        def verify(path):
            if name == "sdk":
                self.check_sdk(path)
            elif name == "scons":
                self.check_scons(path)
            else:
                result = subprocess.check_output(
                    [str(path / "python.exe"), "-I", "-c",
                     "import ssl,hashlib,zipfile,platform;print(platform.python_version())"],
                    stderr=self.log, timeout=15, env=self.env)
                if "Python " + result.decode().strip() != pkg["label"]:
                    raise ValueError("Unexpected Python version.")
            return True

        return self.replace_installation(name, root, required, snapshot, verify)

    def compiler(self):
        # A matching target alone does not prove the linker or C++ headers work.
        seen = set()
        original = self.env.get("PATH", "")

        def probe(folder, origin):
            self.check()
            folder = Path(folder)
            if not folder.is_absolute() or folder in seen:
                return None
            seen.add(folder)
            tools = [folder / (t + (".exe" if WIN else "")) for t in ("g++", "gcc", "ar")]
            if not all(t.is_file() and os.access(t, os.X_OK) for t in tools):
                return None
            cxx, gcc, ar = map(str, tools)
            self.env["PATH"] = str(folder) + os.pathsep + original
            try:
                targets = [subprocess.check_output(
                    [cmd, "-dumpmachine"], timeout=8, stderr=subprocess.DEVNULL,
                    env=self.env, stdin=subprocess.DEVNULL).decode().strip() for cmd in (cxx, gcc)]
                triple = targets[0]
                if (triple != targets[1] or not triple.startswith("x86_64-") or not
                        (("mingw" in triple or "windows-gnu" in triple) if WIN else "linux" in triple)):
                    raise ValueError(f"incompatible targets {targets}")
                # An explicit installed compiler is about to compile and link the actual extension.
                if not (getattr(self.opt, "node_class", None) and self.opt.compiler):
                    with tempfile.TemporaryDirectory(dir=self.opt.job) as temp:
                        p = Path(temp)
                        (p / "check.cpp").write_text(
                            '#include <string>\n#include <optional>\nstatic_assert(sizeof(void*) == 8);\n'
                            'int main(){ std::optional<std::string> s("ok"); return s->size()!=2; }\n')
                        # Match the extension target. MinGW's executable-only manifest
                        # can break linking when the compiler path contains spaces.
                        output = "check.dll" if WIN else "check.exe"
                        flags = ["-shared"] if WIN else []
                        self.run([cxx, "-std=c++17", *flags, "check.cpp", "-o", output], p, 45)
                        if not (p / output).is_file():
                            raise ValueError("compiler produced no output")
                        subprocess.run([ar, "--version"], check=True, timeout=8, env=self.env,
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
            except InterruptedError:
                raise
            except (ValueError, OSError, subprocess.SubprocessError, RuntimeError) as error:
                self.env["PATH"] = original
                self.say(f"Skipping {folder}: {error}")
                return None
            banner = subprocess.check_output([cxx, "--version"], timeout=8, env=self.env,
                                             stdin=subprocess.DEVNULL).decode(errors="replace")
            version = re.search(r"\d+\.\d+(?:\.\d+)?", banner.splitlines()[0])
            family = "Clang" if "clang" in banner.lower() else "GCC"
            label = family + " " + (version.group() if version else "unknown")
            expected = self.packages["compiler"].get("expected")
            if expected and label != expected:
                raise ValueError(f"Unexpected compiler: {label}")
            # SCons sees the same command name (g++) for different toolchains.
            identity = f"{tools[0]}|{banner}|{triple}|{tools[0].stat().st_mtime_ns}"
            self.compiler_id = hashlib.sha256(identity.encode()).hexdigest()[:16]
            publish_file(self.opt.job / "compiler.name", label.encode())
            self.say(f"{label}   {cxx}  ({triple})")
            self.origin = origin
            return folder

        def require_compiler(root):
            selected = probe(root / "bin", "Cache" if self.origin == "Installed" else self.origin)
            if not selected:
                raise ValueError(f"Cannot run the compiler in {root}. Try a short local path without spaces.")
            return selected

        if getattr(self.opt, "replace_compiler", None):
            return self.replace_compiler(self.opt.replace_compiler, probe)
        if getattr(self.opt, "compiler_root", None):
            if not WIN:
                raise ValueError("Select an installed Linux compiler bin directory.")
            root = self.opt.compiler_root
            self.chosen_install("compiler", root, COMPILER_FILES)
            return require_compiler(root)
        if self.opt.compiler:
            selected = probe(self.opt.compiler.resolve(), "Custom")
            if not selected:
                raise ValueError("Custom compiler failed. Choose a compatible x86_64 GCC/MinGW bin directory or choose Use Automatic in the folder picker.")
            return selected
        root = self.opt.cache / self.packages["compiler"]["folder"]
        for entry in ([] if getattr(self.opt, "compiler_version", None) else original.split(os.pathsep)):
            folder = Path(entry.strip().strip('"'))
            selected = probe(folder, "Cache" if folder == root / "bin" else "System")
            if selected:
                return selected
        if not WIN:
            raise RuntimeError("Install a working x86_64 g++, gcc and ar (build-essential on Debian/Ubuntu).")
        self.install("compiler", root, COMPILER_FILES)
        seen.discard(root / "bin")
        return require_compiler(root)

    def check_scons(self, folder):
        # Check the isolated interpreter used by the build, not a global SCons.
        code = ("import sys;sys.path.insert(0,sys.argv[1]);import SCons.Script;"
                "print(SCons.__version__)")
        try:
            version = subprocess.check_output(
                [sys.executable, "-I", "-B", "-c", code, str(folder)], cwd=self.opt.job,
                env=self.env, timeout=20, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as e:
            raise ValueError(f"SCons import failed: {(e.output or b'')[-384:].decode(errors='replace')}") from e
        expected = self.packages["scons"]["label"].split()[-1]
        if version.strip() != expected.encode():
            raise ValueError(f"Expected SCons {expected} in {folder}")

    def check_sdk(self, folder):
        expected = self.packages["sdk"].get("api_sha256", LOCK["godot_cpp"]["api_sha256"])
        if digest(folder / "gdextension/extension_api.json") != expected:
            raise ValueError("API mismatch. Use the godot-cpp commit in dependencies.json.")

    def prepare(self, name, root):
        """Validate or install the selected dependency and publish its final path."""
        self.check()
        self.begin(name)
        if name == "compiler":
            folder = self.compiler()
        else:
            pkg = self.packages[name]
            selected = getattr(self.opt, name, None)
            validate = self.check_sdk if name == "sdk" else self.check_scons
            if selected:
                folder = selected
                self.chosen_install(name, folder, pkg["required"], validate)
            else:
                folder = (root / pkg.get("project_folder", "godot-cpp") if name == "sdk"
                          else self.opt.cache / pkg["folder"])
                self.install(name, folder, pkg["required"], validate)
        self.verified(folder)
        if name == "sdk":
            self.say(f"Bindings   {self.packages['sdk']['label']} stable  •  x86_64  •  single precision")
        return folder

    def build(self, root):
        sdk = self.prepare("sdk", root)
        scons = self.prepare("scons", root)
        if getattr(self.opt, "node_class", None):
            name, base = self.opt.node_class
            self.say(f"Preparing {name} : {base} in native_game/src")
            scaffold_class(root, name, base, sdk)
        (self.opt.job / "building").touch()
        self.say(f"Building template_debug with {self.packages['scons']['label']}.")
        cache = self.opt.cache / "build"
        safe_dir(cache)
        project_id = hashlib.sha256(os.fsencode(self.opt.project.resolve())).hexdigest()[:20]
        # Keep incremental objects between runs, while staging every candidate library.
        self.objects = cache / project_id
        safe_dir(self.objects)
        self.signatures = cache / (project_id + ".dblite")
        with tempfile.TemporaryDirectory(prefix=".cpp-", dir=root) as temp:
            self.compile_and_verify(root, sdk, scons, Path(temp))

    def compile_and_verify(self, root, sdk, scons, stage):
        safe_dir(root / "bin")
        self.env["NATIVE_GAME_OUTPUT"] = stage.name
        # Embedded Python ignores PYTHONPATH. Pass the unmodified wheel directory as data.
        script = ("import runpy,sys;sys.path.insert(0,sys.argv.pop(1));"
                  "runpy.run_module('SCons',run_name='__main__',alter_sys=True)")
        with self.build_script(root, sdk) as extra:
            self.run([sys.executable, "-I", "-B", "-X", "utf8", "-u", "-c", script, str(scons), *extra,
                  "-j" + str(min(6, max(1, (os.cpu_count() or 2) - 1))),
                  f"platform={HOST}", "target=template_debug"], root)
        binary = stage / LIB
        if not binary.is_file() or binary.is_symlink():
            raise RuntimeError("No staged library. Check the output location in SConstruct.")
        self.say("Verifying the extension…")
        with tempfile.TemporaryDirectory(dir=self.opt.job) as temp:
            probe = Path(temp)
            ext = probe / "native_game"
            (ext / "bin").mkdir(parents=True)
            (probe / "project.godot").write_text("config_version=5\n")
            shutil.copyfile(HERE / "templates/probe.gd.txt", probe / "probe.gd")
            shutil.copyfile(root / "game.gdextension", ext / "game.gdextension")
            shutil.copyfile(binary, ext / "bin" / LIB)
            probe_offset = (self.opt.job / "output.log").stat().st_size
            self.run([str(self.opt.godot), "--headless", "--path", str(probe),
                      "--script", "res://probe.gd", "--", *getattr(self.opt, "node_class", [])], probe, 60)
        self.log.flush()
        with (self.opt.job / "output.log").open("rb") as output:
            output.seek(probe_offset)
            if not any(line.startswith(b"NATIVE_CPP_OK ") for line in output):
                raise RuntimeError("Godot never confirmed the native node.")
        with tempfile.TemporaryDirectory(dir=stage) as temp:
            candidate = Path(temp) / LIB
            shutil.copyfile(binary, candidate)
            self.check()
            try:
                remove_old_stage(root)
                candidate.replace(root / "bin" / LIB)
            except PermissionError as e:
                raise PermissionError("Library in use. Stop the game and close other editors, then retry.") from e

    def execute(self):
        root = self.opt.project / "native_game"
        if not (self.opt.project / "project.godot").is_file():
            raise ValueError("Choose a Godot project root.")
        if sys.version_info < (3, 9) or sys.maxsize <= 2**32 or platform.machine().lower() not in ("amd64", "x86_64"):
            raise ValueError("Use Python 3.9+ on x86_64.")
        if not (sys.platform == "linux" or WIN):
            raise ValueError("v0.2.1.0 targets Windows and Linux.")
        if self.active == "python" and not (getattr(self.opt, "only", None) == "python" and getattr(self.opt, "replace_dependency", None)):
            label = "Python " + platform.python_version()
            if getattr(self.opt, "python_version", None) and label != self.packages["python"]["label"]:
                raise ValueError(f"Expected {self.packages['python']['label']}, found {label}.")
            publish_file(self.opt.job / "python.name", label.encode())
            self.verified(Path(sys.executable).parent)
            self.say(f"Python     {sys.version.split()[0]}  •  {sys.executable}")
        if getattr(self.opt, "inspect", False):
            # Only probe explicit paths. Never enter install/repair or build code.
            for key, path, test in (("compiler", self.opt.compiler, self.compiler),
                                    ("scons", self.opt.scons, lambda: self.check_scons(self.opt.scons))):
                if not path:
                    continue
                self.check()
                self.begin(key)
                test()
                self.verified(path)
            return
        only = getattr(self.opt, "only", None)
        if only:
            safe_dir(self.opt.cache)
            if getattr(self.opt, "replace_dependency", None) and only in ("python", "sdk", "scons"):
                self.begin(only)
                self.verified(self.replace_dependency(only, self.opt.replace_dependency))
                return
            if only == "sdk" and not self.opt.sdk:
                raise ValueError("Select an SDK destination.")
            if only != "python":
                self.prepare(only, root)
            return
        validate_project(root)
        safe_dir(self.opt.cache)
        self.prepare("compiler", root)
        if root.exists():
            self.build(root)
        else:
            with tempfile.TemporaryDirectory(prefix=".cpp-", dir=self.opt.project) as temp:
                stage = Path(temp) / "native_game"
                shutil.copytree(TEMPLATE, stage)
                (stage / "game.gdextension.in").rename(stage / "game.gdextension")
                self.build(stage)
                self.check()
                if root.exists() or root.is_symlink():
                    raise FileExistsError("native_game appeared during setup. Refusing to merge.")
                stage.rename(root)
        self.say(f"Verified and installed {root / 'bin' / LIB}")


def parse_options():
    parser = argparse.ArgumentParser()
    for flag in ("project", "job", "cache", "godot", "compiler"):
        parser.add_argument("--" + flag, type=lambda s: Path(s).absolute(), required=flag != "compiler")
    for name in ("sdk", "scons", "compiler-root", "replace-compiler", "replace-dependency"):
        parser.add_argument("--" + name, type=Path)
    parser.add_argument("--previous-cache", type=Path, action="append", default=[])
    parser.add_argument("--install", action="append", default=[], choices=("compiler", "sdk", "scons"))
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--only", choices=("python", "compiler", "scons", "sdk"))
    mode.add_argument("--inspect", action="store_true")
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--node-class", nargs=2, default=[], metavar=("NAME", "BASE"))
    versions = json.loads((HERE / "versions.json").read_text("utf-8"))
    known, _ = parser.parse_known_args()
    catalog = known.job / "catalog.json"
    if catalog.is_file():
        for key, additions in json.loads(catalog.read_text("utf-8")).items():
            for version, package in additions.items():
                if version in versions[key]:
                    continue
                validate_source(key, PACKAGES[key] | package)
                if key != "python" and "required" in package:
                    raise ValueError("Release metadata cannot override required files.")
                if key == "sdk" and not package.get("commit"):
                    raise ValueError("Missing SDK commit.")
                versions[key][version] = package
    for key, options in versions.items():
        parser.add_argument("--" + key + "-version", choices=options)
    opt = parser.parse_args()
    opt.packages = PACKAGES.copy()
    for key, options in versions.items():
        selection = getattr(opt, key + "_version")
        if selection:
            if key in ("python", "compiler") and not WIN:
                parser.error("Portable toolchains require Windows x86_64.")
            opt.packages[key] = PACKAGES[key] | options[selection]
    if opt.only == "python" and opt.replace_dependency:
        pkg = opt.packages["python"]
        version = pkg["label"].split()[-1]
        if not re.fullmatch(r"3\.\d+\.\d+", version):
            parser.error("Unsupported portable Python version.")
        tag = "python3" + version.split(".")[1]
        opt.packages["python"] = pkg | {"required": ["python.exe", tag + ".dll", tag + ".zip",
                                                        tag + "._pth", "_ssl.pyd", "_hashlib.pyd"]}
    return opt


def main():
    opt = parse_options()
    safe_dir(opt.job)
    start = time.monotonic()
    status = "error"
    with (opt.job / "worker.log").open("w", encoding="utf-8") as diagnostics:
        faulthandler.enable(file=diagnostics)
        try:
            with (opt.job / "output.log").open("w", encoding="utf-8", buffering=1) as log:
                job = Job(opt, log)
                try:
                    if opt.only in (None, "python") and not (opt.inspect and (opt.compiler or opt.scons)):
                        job.begin("python")
                    job.execute()
                    status = "ok"
                except Exception as error:
                    # Persist the original cause before attempting any more UI writes.
                    traceback.print_exc(file=diagnostics)
                    diagnostics.flush()
                    job.say(f"{type(error).__name__} • {error}")
                    job.event("Unverified", "Cancelled" if isinstance(error, InterruptedError) else
                              "Test failed" if job.validation_failed else "Failed")
                job.say(f"Elapsed {time.monotonic() - start:.1f} s")
        except Exception:
            traceback.print_exc(file=diagnostics)
        finally:
            faulthandler.disable()
    publish_file(opt.job / "result", status.encode("ascii"))
    return int(status != "ok")


if __name__ == "__main__":
    sys.exit(main())
