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
import zipfile

HERE = Path(__file__).resolve().parent
TEMPLATE = HERE / "templates" / "native_game"
PACKAGES = json.loads((HERE / "packages.json").read_text("utf-8"))
WIN = os.name == "nt"
HOST = "windows" if WIN else "linux"
LIB = "libgame." + HOST + ".template_debug.x86_64." + ("dll" if WIN else "so")
LOCK = json.loads((TEMPLATE / "dependencies.json").read_text("utf-8"))
MIB = 1024 * 1024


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
    if not stage.is_dir() or stage.is_symlink() or (hasattr(stage, "is_junction") and stage.is_junction()):
        return
    with contextlib.suppress(OSError):
        if old.is_file() and not old.is_symlink() and installed.is_file() and digest(old) == digest(installed):
            old.unlink()
        stage.rmdir()


def safe_dir(path):
    if path.is_symlink() or (hasattr(path, "is_junction") and path.is_junction()):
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
        for i in entries:
            check()
            parts = i.filename.rstrip("/").split("/")
            if ("\\" in i.filename or ":" in i.filename or
                    any(p in ("", ".", "..") or p.endswith((" ", ".")) for p in parts)
                    or stat.S_ISLNK(i.external_attr >> 16)):
                raise ValueError(f"Unsafe archive entry: {i.filename}")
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
        if not newurl.lower().startswith("https://"):
            raise ValueError("Refusing a non-HTTPS redirect.")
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


class Job:
    def __init__(self, options, log):
        self.opt = options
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
        package = PACKAGES[name]
        url = package["url"]
        filename = package["folder"] + ".zip" if name == "sdk" else url.split("/")[-1]
        path = self.opt.cache / filename
        if path.is_symlink():
            raise ValueError(f"Refusing linked package: {path}")
        commit = package.get("commit") if name == "sdk" else None
        stamp = path.with_suffix(".zip.sha256")
        expected = package["sha256"]
        if commit:
            if not re.fullmatch("[0-9a-f]{40}", commit) or url != "https://codeload.github.com/godotengine/godot-cpp/zip/" + commit:
                raise ValueError("Unexpected SDK source")
            expected = stamp.read_text("ascii").strip() if stamp.is_file() else ""
        if path.exists():
            self.say(f"Verifying {filename}")
            if retry_busy(lambda: digest(path)) == expected:
                self.origin = "From cache"
                return path
            if self.opt.offline:
                raise ValueError(f"Checksum mismatch for {path}. Disable Offline to download a fresh copy.")
            self.say("Cached checksum mismatch. Fetching a verified replacement.")
        if self.opt.offline:
            raise FileNotFoundError(f"Offline mode requires {path}")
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
                total = 0
                while block := response.read(256 * 1024):
                    self.check()
                    total += len(block)
                    if total > (420 if name == "compiler" else 240) * MIB:
                        raise ValueError("Download exceeds package size limit.")
                    out.write(block)
                    if total % (8 * MIB) == 0:
                        self.say(f"  {total // MIB} MiB downloaded")
                if length and length != total:
                    raise OSError("Incomplete download. Retry setup.")
            actual = digest(temp_file)
            if commit:
                with zipfile.ZipFile(temp_file) as archive:
                    if archive.comment != commit.encode("ascii"):
                        raise ValueError("Unexpected SDK commit")
                    api = archive.read(package["folder"] + "/gdextension/extension_api.json")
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
        self.origin = "Downloaded " + time.strftime("%H:%M:%S")
        self.event("Downloaded", self.origin)
        return path

    def install(self, name, dest, required, validate=None, managed=True):
        if dest.is_symlink():
            raise ValueError(f"Refusing linked installation: {dest}")
        def verify(base):
            for item in required:
                file = base / item
                if not file.is_file() or file.stat().st_size == 0:
                    raise ValueError(f"Incomplete {name}: missing or empty {file}")
            if validate:
                validate(base)

        repair = dest.exists()
        if repair:
            safe_dir(dest)
            try:
                verify(dest)
                return dest
            except ValueError as error:
                if not managed or name not in ("scons", "compiler"):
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
                    sdk_root=PACKAGES["sdk"]["folder"] if name == "sdk" else None)
            if name == "compiler":
                base /= PACKAGES[name].get("archive_root", PACKAGES[name]["folder"])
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
        if dest.is_symlink() or (hasattr(dest, "is_junction") and dest.is_junction()):
            raise ValueError(f"Refusing linked destination: {dest}")
        if not dest.is_dir():
            if not requested or not dest.parent.is_dir():
                raise FileNotFoundError(f"Selected {name} folder unavailable: {dest}. Choose the folder again.")
            self.say(f"Installing {name} into {dest}")
            self.install(name, dest, required, validate, managed=False)
        else:
            for item in required:
                file = dest / item
                if not file.is_file() or not file.stat().st_size:
                    raise ValueError(f"Missing {file}. No files changed. Choose a different folder.")
            if validate:
                validate(dest)
            self.origin = "Custom"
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
                    'source=[env.SharedObject(target=output + "/" + f.name + env["SHOBJSUFFIX"], source=f) for f in Glob("src/*.cpp")],')
        with tempfile.NamedTemporaryFile(dir=root, prefix=".cpp-build-", suffix=".tmp",
                                         delete=False, mode="w", encoding="utf-8") as stream:
            script = Path(stream.name)
            stream.write(source.replace(original, replacement))
        try:
            yield ["-f", script.name]
        finally:
            script.unlink(missing_ok=True)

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
                with tempfile.TemporaryDirectory(dir=self.opt.job) as temp:
                    p = Path(temp)
                    (p / "check.cpp").write_text(
                        '#include <string>\n#include <optional>\nstatic_assert(sizeof(void*) == 8);\n'
                        'int main(){ std::optional<std::string> s("ok"); return s->size()!=2; }\n')
                    self.run([cxx, "-std=c++17", "check.cpp", "-o", "check.exe"], p, 45)
                    if not (p / "check.exe").is_file():
                        raise ValueError("compiler produced no executable")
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
            expected = PACKAGES["compiler"].get("expected")
            if expected and label != expected:
                raise ValueError(f"Unexpected compiler: {label}")
            # SCons sees the same command name (g++) for different toolchains.
            identity = f"{cxx}|{banner}|{triple}|{tools[0].stat().st_mtime_ns}"
            self.compiler_id = hashlib.sha256(identity.encode()).hexdigest()[:16]
            publish_file(self.opt.job / "compiler.name", label.encode())
            self.say(f"{label}   {cxx}  ({triple})")
            self.origin = origin
            return folder

        if getattr(self.opt, "compiler_root", None):
            if not WIN:
                raise ValueError("Select an installed Linux compiler bin directory.")
            root = self.opt.compiler_root
            self.chosen_install("compiler", root, ["bin/g++.exe", "bin/gcc.exe", "bin/ar.exe"])
            selected = probe(root / "bin", self.origin)
            if not selected:
                raise ValueError(f"Cannot run the compiler in {root}.")
            return selected
        if self.opt.compiler:
            selected = probe(self.opt.compiler.resolve(), "Custom")
            if not selected:
                raise ValueError("Custom compiler failed. Choose a compatible x86_64 GCC/MinGW bin directory or choose Use Automatic in the folder picker.")
            return selected
        root = self.opt.cache / PACKAGES["compiler"]["folder"]
        for entry in ([] if getattr(self.opt, "compiler_version", None) else original.split(os.pathsep)):
            folder = Path(entry.strip().strip('"'))
            selected = probe(folder, "Cache" if folder == root / "bin" else "System")
            if selected:
                return selected
        if not WIN:
            raise RuntimeError("Install a working x86_64 g++, gcc and ar (build-essential on Debian/Ubuntu).")
        self.install("compiler", root, ["bin/g++.exe", "bin/gcc.exe", "bin/ar.exe"])
        seen.discard(root / "bin")
        selected = probe(root / "bin", "Cache" if self.origin == "Installed" else self.origin)
        if not selected:
            raise ValueError(f"Cannot run the compiler in {root}.")
        return selected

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
        if version.strip() != LOCK["scons"].encode():
            raise ValueError(f"Expected SCons {LOCK['scons']} in {folder}")

    def prepare_sdk(self, root):
        self.check()
        sdk = getattr(self.opt, "sdk", None) or root / PACKAGES["sdk"].get("project_folder", "godot-cpp")
        self.begin("sdk")
        def validate_sdk(folder):
            if digest(folder / "gdextension/extension_api.json") != LOCK["godot_cpp"]["api_sha256"]:
                raise ValueError("API mismatch. Use the godot-cpp commit in dependencies.json.")
        if getattr(self.opt, "sdk", None):
            self.chosen_install("sdk", sdk, PACKAGES["sdk"]["required"], validate_sdk)
        else:
            self.install("sdk", sdk, PACKAGES["sdk"]["required"], validate_sdk)
        self.verified(sdk)
        self.say(f"Bindings   {PACKAGES['sdk']['label']} stable  •  x86_64  •  single precision")
        return sdk

    def prepare_scons(self):
        scons = self.opt.cache / PACKAGES["scons"]["folder"]
        self.begin("scons")
        if getattr(self.opt, "scons", None):
            scons = self.opt.scons
            self.chosen_install("scons", scons, PACKAGES["scons"]["required"], self.check_scons)
        else:
            self.install("scons", scons, PACKAGES["scons"]["required"], self.check_scons)
        self.verified(scons)
        return scons

    def build(self, root):
        sdk = self.prepare_sdk(root)
        scons = self.prepare_scons()
        (self.opt.job / "building").touch()
        self.say(f"Building template_debug with {PACKAGES['scons']['label']}.")
        cache = self.opt.cache / "build"
        safe_dir(cache)
        project_id = hashlib.sha256(os.fsencode(self.opt.project.resolve())).hexdigest()[:20]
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
                      "--script", "res://probe.gd"], probe, 60)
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
            raise ValueError("v0.1 targets Windows and Linux.")
        if self.active == "python":
            label = "Python " + platform.python_version()
            if getattr(self.opt, "python_version", None) and label != PACKAGES["python"]["label"]:
                raise ValueError(f"Expected {PACKAGES['python']['label']}, found {label}.")
            publish_file(self.opt.job / "python.name", label.encode())
            self.event("Verified", "Installed", Path(sys.executable).parent)
            self.active = None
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
            if only == "compiler":
                self.begin("compiler")
                self.verified(self.compiler())
            elif only == "scons":
                self.prepare_scons()
            elif only == "sdk":
                if not self.opt.sdk:
                    raise ValueError("Select an SDK destination.")
                self.prepare_sdk(root)
            return
        if root.is_symlink() or (hasattr(root, "is_junction") and root.is_junction()):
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
                if path.is_symlink() or (hasattr(path, "is_junction") and path.is_junction()):
                    raise ValueError(f"Refusing linked folder: {path}")
        safe_dir(self.opt.cache)
        self.begin("compiler")
        self.verified(self.compiler())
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


def main():
    parser = argparse.ArgumentParser()
    for flag in ("project", "job", "cache", "godot", "compiler"):
        parser.add_argument("--" + flag, type=lambda s: Path(s).absolute(), required=flag != "compiler")
    for name in ("sdk", "scons", "compiler-root"):
        parser.add_argument("--" + name, type=Path)
    parser.add_argument("--install", action="append", default=[], choices=("compiler", "sdk", "scons"))
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--only", choices=("python", "compiler", "scons", "sdk"))
    mode.add_argument("--inspect", action="store_true")
    parser.add_argument("--offline", action="store_true")
    versions = json.loads((HERE / "versions.json").read_text("utf-8"))
    known, _ = parser.parse_known_args()
    catalog = known.job / "catalog.json"
    if catalog.is_file():
        for key, additions in json.loads(catalog.read_text("utf-8")).items():
            for version, package in additions.items():
                versions[key].setdefault(version, package)
    for key, options in versions.items():
        parser.add_argument("--" + key + "-version", choices=options)
    opt = parser.parse_args()
    for key, options in versions.items():
        selection = getattr(opt, key + "_version")
        if selection:
            if key in ("python", "compiler") and not WIN:
                parser.error("Portable toolchains require Windows x86_64.")
            PACKAGES[key].update(options[selection])
    LOCK["scons"] = PACKAGES["scons"]["label"].split()[-1]
    if "api_sha256" in PACKAGES["sdk"]:
        LOCK["godot_cpp"]["api_sha256"] = PACKAGES["sdk"]["api_sha256"]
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
                              "Test failed" if getattr(job, "validation_failed", False) else "Failed")
                job.say(f"Elapsed {time.monotonic() - start:.1f} s")
        except Exception:
            traceback.print_exc(file=diagnostics)
        finally:
            faulthandler.disable()
    publish_file(opt.job / "result", status.encode("ascii"))
    return int(status != "ok")


if __name__ == "__main__":
    sys.exit(main())
