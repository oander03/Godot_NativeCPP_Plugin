# C++ Scripting v0.1.8.0

A Godot editor tool by Owen Anderson for setting up a standard GDExtension. The addon uses GDScript for the editor and a Python worker for package installation and builds. Your game runs native C++.

## Try it in a blank project

1. Extract the ZIP beside project.godot. Confirm the path is **addons/cpp_scripting/plugin.cfg**. Keep the complete folder, including hidden files.
2. Use an official single-precision Godot 4.5 or newer 4.x editor on Windows or Linux x86_64. Open **Project → Project Settings → Plugins** and enable **C++ Scripting**.
3. Choose **Project → Tools → Set Up C++…**. Click **Set Up & Build** in a project you trust. This allows downloads, compilation, a headless Godot verification process and native code loading. Closing the dialog leaves setup running. Reopen it to see progress or cancel.
4. When the dialog says **Ready**, create a scene with a Node root, add **CppHello** as a child, and press **F6**. Save the scene if prompted. Look for **Hello from C++!** in Output. If prompted to reopen, restart the editor first.
5. Edit the string in native_game/src/cpp_hello.cpp. Stop the game, return to **Set Up C++…**, choose **Build & Verify**, then restart Godot to ensure the updated library is in use.

The first build compiles the bindings. Later builds reuse object files. The tool does not change your current scene. Attaching C++ to an existing node and generating classes are later milestones.

## Requirements and downloads

- **Windows x86_64** uses an existing MinGW-w64 g++ toolchain and Python on PATH where available. If missing, setup fetches portable LLVM-MinGW UCRT 20250319 and CPython 3.12.10. Allow 1.5 GB of free space and a short project path. No Visual Studio installation or system PATH change is required. Automatic detection skips incompatible Python installations and tries the next candidate.
- **Linux x86_64** requires an existing Python 3.9+ and GCC toolchain with g++, gcc, ar and a working C++17 linker. The addon does not modify system packages.
- Both use the pinned SCons 4.9.1 wheel and official godot-cpp 4.5 stable source. The worker verifies downloaded archives against packages.json before extraction. Downloads use python.org, files.pythonhosted.org, GitHub and GitHub's release and source hosts. No third-party toolchain is bundled. Retain upstream notices when distributing any of their components.
- **Custom Paths** accepts a full path to Python and a compiler bin folder. Pasted paths may include surrounding double quotes. These choices are local to this project. An invalid override stops setup. Clear the field to restore automatic detection. Only use trusted executables, build files, dependency directories and caches.
- **Offline** uses the existing tool cache. Click **Open Cache** for the location. To provision a fresh machine, copy the archives from a successful setup into the same cache location. Keep the original filenames for Python, LLVM-MinGW and SCons. Name the godot-cpp archive godot-cpp-e83fd0904c13356ed1d4c3d09f8bb9132bdc6b77.zip. The URLs and hashes are in packages.json. Linux needs only the bindings archive and SCons wheel.
- Setup can restore incomplete cached tools from a verified package. When replacing an incomplete installation, it keeps the old folder as a backup and logs its location. In online mode a damaged archive is replaced only after the new download passes its checksum. If a tool still fails, close Godot, move the affected cache folder aside and retry. To recover a damaged SDK, move native_game/godot-cpp aside first. Setup never resets your existing project sources. If a pinned checksum changes, inspect the upstream package before changing any pin.

## Choosing installation folders

The installer opens at 920 × 560 at normal editor scale and shrinks for smaller screens. Each row shows the detected folder, or Automatic while a location is unknown. Hover over a path for its full text. Double-click the row outside the picker button to reveal the installed folder.

1. Click the folder icon beside the dependency you want to change. Canceling leaves the previous location in place.
2. Choose a trusted folder. Setup checks that folder first, then its direct children in alphabetical order, then its parent. It uses the first match. Choose the exact installation to resolve multiple matches. Python and compiler rows show the directory containing the executable. For SCons, select the directory containing the SCons package. For godot-cpp, select the checkout root.
3. If nothing matches, the installer shows the destination for a new package subfolder. Choose **Use This Folder** to mark it for installation. The yellow Install arrow and build log show the destination. No download begins until you run the build. Offline mode requires a cached archive. Archives remain in the shared cache. Windows supports all four installers. Linux requires an installed Python and GCC.
4. Use **Use Automatic** in the picker to clear one override. The previous Custom Paths fields remain available for exact Python and compiler paths. Existing folder selections are saved per project. Pending destinations are saved only once setup verifies them. A missing saved location requires a new selection.

External godot-cpp builds write generated bindings and object files into the selected checkout. Choose a writable checkout and avoid simultaneous builds sharing it. The installer uses a temporary build script for the standard starter, leaving your SConstruct intact. Manual builds outside the plugin still expect native_game/godot-cpp unless you point your own build script to the external checkout.

## Build ownership and recovery

A fresh setup prepares a temporary project inside the project root. It publishes native_game only after the compiled node passes a separate Godot load and method-call test. The editor then discovers game.gdextension through its own scan. Rebuilding an existing starter compiles into .staging and replaces the debug library after verification. Stop running games before building. Avoid concurrent builds in the same project. Cancelling during a download may take until the current network read finishes.

**Project Files** opens the game folder. Its README explains the standard command-line build and how to extend the trimmed binding profile. Disable the plugin before deleting addons/cpp_scripting. Keep native_game and rebuild if needed. An unrelated native_game folder or modified descriptor is left for a manual build. A changed entry point, removed CppHello or missing greet() also calls for a manual build.

The full compiler output is shown in the dialog. Find the full output.log under the cache's jobs folder. If compilation fails, fix the first compiler error and rerun. On Windows, close other editors and running games if the DLL is locked. First setup needs network access unless the cache has been provisioned. macOS, ARM, double-precision builds, MSVC setup and export automation are outside this version.

## Developer checks

From this addon directory, run the following with Python 3.9+.

```sh
python -B tests/test_setup.py
python tests/smoke.py --godot "/absolute/path/to/Godot"
```

The second command runs a real build in a temporary project. It downloads prerequisites unless you append --cache followed by a populated cache directory. It exercises the setup button, disables and reenables the plugin, then deletes the temporary addon and runs a separate game process. See TESTING.md for results and limitations.

## Dependency status

The installer follows your Godot editor theme, including fonts, colors, spacing and icons. On short screens, the two Custom Paths fields sit side by side and the description is hidden to leave room for the build log.

Hover over a dependency to highlight it. Double-click anywhere on a Downloaded row to open the folder containing the tool or bindings. The path tooltip shows the full folder. The other columns show the double-click hint. Missing and unverified rows have no folder action.

Offline and Custom Paths stay highlighted while active. Open Cache and Project Files highlight only while pressed. Hover over a toolbar button for a short description.

The restart reminder only appears when a run downloads a new package and Godot needs to reload the extension. A cached rebuild can still leave the previous native library in the running editor. If you see the old behavior, reopen the project.

The four rows show Python, the C++ compiler, godot-cpp and SCons. Opening the dialog checks local files and the SDK API hash without executing installed tools. Downloaded means the required files were found, including tools already installed on your system. The build action probes 64-bit Python, checks the compiler targets and archiver, compiles and links a C++17 program, verifies the SDK files and checks the SCons import and version. It tries later PATH entries if an automatically detected tool fails. Not Downloaded means no installation was found. Unverified means the check was inconclusive, an installation is incomplete or a cached archive still needs verification.

During setup the active row shows progress and elapsed time. Installation Path shows the detected location or the chosen destination. Elapsed time includes checks and unpacking. Python includes startup and any portable download. Elapsed times are for the current run. Earlier runs have logs under Open Cache → jobs. The terminal shows live build output. Click the copy icon beside Build log to copy the displayed text.

## Recovering from an interrupted SCons download

Keep the wheel in the cache and click Build & Verify. The worker checks its SHA-256 digest before extracting it. If the worker exits unexpectedly during SCons setup with a wheel available, Godot retries once in a separate job folder. This retry is disabled after compilation begins and on cancellation. For an error, the terminal lists the job folder. Check output.log for build messages and worker.log for Python diagnostics. A forcefully terminated process might leave an empty diagnostic file.
