"""Create a disposable project, invoke the editor UI and test an addon-free game."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent


def run(engine, project, args, marker, env, timeout=1200):
    proc = subprocess.run([engine, "--headless", "--path", project, *args], env=env,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
    output = proc.stdout.decode("utf-8", errors="replace")
    print(output)
    if proc.returncode or marker not in output or "SCRIPT ERROR:" in output:
        raise RuntimeError(f"Failed to reach {marker}, exit code {proc.returncode}")


def check_dialog(engine, width, height):
    with tempfile.TemporaryDirectory(prefix="Cpp dialog ") as temp:
        project = Path(temp)
        addon = project / "addons/native_cpp"
        shutil.copytree(HERE.parent, addon)
        shutil.copyfile(HERE / "dialog_check.gd", addon / "dialog_check.gd")
        config = addon / "plugin.cfg"
        config.write_text(config.read_text().replace('script="plugin.gd"', 'script="dialog_check.gd"'))
        (project / "project.godot").write_text('config_version=5\n[editor_plugins]\n'
                                               'enabled=PackedStringArray("res://addons/native_cpp/plugin.cfg")\n')
        env = dict(os.environ, TEST_WIDTH=str(width), TEST_HEIGHT=str(height),
                   CPP_TEST_CACHE=(project / ".cache").as_posix())
        run(engine, project, ["--editor"], "DIALOG_OK", env, timeout=15)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", required=True, help="Path to the Godot editor executable")
    parser.add_argument("--cache", type=Path, help="Existing tool cache for offline tests")
    parser.add_argument("--custom-folders", action="store_true")
    parser.add_argument("--dialog", action="store_true", help="Check desktop and compact layouts only")
    opt = parser.parse_args()
    engine = Path(opt.godot).resolve(strict=True)
    if opt.dialog:
        check_dialog(engine, 1440, 900)
        check_dialog(engine, 800, 600)
        return
    with tempfile.TemporaryDirectory(prefix="Cpp smoke ") as temp:
        project = Path(temp) / "My Game"
        test_plugin = project / "addons/setup_test"
        test_plugin.mkdir(parents=True)
        shutil.copytree(HERE.parent, project / "addons/native_cpp")
        shutil.copyfile(HERE / "editor_driver.gd", test_plugin / "test.gd")
        (test_plugin / "plugin.cfg").write_text(
            '[plugin]\nname="NativeC++ test"\ndescription="Temporary"\nauthor="Test"\n'
            'version="1"\nscript="test.gd"\n')
        settings = project / "project.godot"
        settings.write_text('config_version=5\n[editor_plugins]\nenabled=PackedStringArray('
                            '"res://addons/native_cpp/plugin.cfg", "res://addons/setup_test/plugin.cfg")\n')
        env = os.environ.copy()
        env["CPP_TEST_CACHE"] = (opt.cache.resolve() if opt.cache else Path(temp) / "cache").as_posix()
        env["CPP_TEST_OFFLINE"] = "1" if opt.cache else "0"
        if opt.custom_folders:
            base = Path(temp) / "Custom Tools"
            base.mkdir()
            env["CPP_TEST_TOOLS"] = base.as_posix()
        run(engine, project, ["--editor"], "EDITOR_TEST_OK", env)
        native = project / "native_game"
        assert not list(native.glob(".cpp-*")) and not (native / ".staging").exists()
        assert not list(native.glob(".sconsign*"))
        assert not list((native / "src").glob("*.o*"))
        shutil.rmtree(project / "addons")
        settings.write_text("config_version=5\n")
        shutil.copyfile(HERE / "game_check.gd", project / "game_check.gd")
        run(engine, project, ["--script", "res://game_check.gd"], "GAME_TEST_OK", env)


if __name__ == "__main__":
    main()
