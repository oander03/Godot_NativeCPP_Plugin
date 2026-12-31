# C++ Scripting v0.1.9.2

A Godot editor tool by Owen Anderson for setting up a standard GDExtension. The addon uses GDScript for the editor and a Python worker for package installation and builds. Your game runs native C++.

## Try it in a blank project

1. Extract the ZIP beside project.godot. Confirm the path is **addons/cpp_scripting/plugin.cfg**. Keep the complete folder, including hidden files.
2. Use an official single-precision Godot 4.5 or newer 4.x editor on Windows or Linux x86_64. Open **Project → Project Settings → Plugins** and enable **C++ Scripting**.
3. Open **Project → Tools → Set Up C++…** in a trusted project. Use each dependency’s action to install, update or repair it. Once all four selected dependencies are ready, click **Build** in the toolbar. This creates or rebuilds the starter and verifies the extension in a separate Godot process. During a build or installation, the same button becomes **Cancel**. Reopen the installer to monitor a running build.
4. When the dialog says **Ready**, create a scene with a Node root, add **CppHello** as a child, and press **F6**. Save the scene if prompted. Look for **Hello from C++!** in Output. If prompted to reopen, restart the editor first.
5. Edit native_game/src/cpp_hello.cpp. Stop the game and choose **Build** in the installer again. If the editor still uses the previous native library, restart Godot.

The first build compiles the bindings. Later builds reuse object files. The tool does not change your current scene. Attaching C++ to an existing node and generating classes are later milestones.

## Selecting versions

Use the arrow at the right of a dependency name. The selection applies to the next build and is saved per project. The installer remembers valid godot-cpp folders per release and checks both native_game and .cpp-deps. Switching versions of other dependencies clears their custom paths. Pick a folder again to use another destination. Existing files stay in place. Selecting an existing Python or compiler folder returns that row to local tool detection. Open the installer only in trusted projects. It runs the selected Python and compiler and imports the selected SCons package during its background checks.

Windows x86_64 offers Python 3.13.12, 3.12.10 and 3.12.9, LLVM-MinGW 20250319, and GCC 14.1.0 or 13.2.0 via w64devkit. Auto-pick appears on all four rows. The bright blue marker shows your selection. The muted blue marker shows which tool Auto-pick chose. A detected local compiler or Python remains selectable while its executable exists. Linux uses installed Python and GCC. Both platforms offer SCons 4.9.1, 4.9.0 and 4.8.1, and godot-cpp 4.5 or 4.4.1. Download choices require a single-precision Godot 4.5+ 4.x editor on a supported x86_64 host. Older bindings expose only the older API. Your own code must use APIs included in the selected bindings.

The bundled dependencies.json and plain SConstruct describe the default setup. The editor uses a temporary build script for alternate bindings and stores the older SDK beside the default under native_game/godot-cpp-4.4.1. For a manual build using this option, point the SConscript call at that SDK and use the corresponding SCons version. Download URLs and SHA-256 values for alternate releases are in versions.json. Offline uses the same archive naming scheme for each version.

## Requirements and downloads

- **Windows x86_64** uses an existing MinGW-w64 g++ toolchain and Python on PATH where available. If missing, setup fetches portable LLVM-MinGW UCRT 20250319 and CPython 3.12.10. Allow 1.5 GB of free space and a short project path. No Visual Studio installation or system PATH change is required. Automatic detection skips incompatible Python installations and tries the next candidate.
- **Linux x86_64** requires an existing Python 3.9+ and GCC toolchain with g++, gcc, ar and a working C++17 linker. The addon does not modify system packages.
- By default both use the pinned SCons 4.9.1 wheel and official godot-cpp 4.5 stable source. The worker verifies downloaded archives against packages.json before extraction. Downloads use python.org, files.pythonhosted.org, GitHub and GitHub's release and source hosts. No third-party toolchain is bundled. Retain upstream notices when distributing any of their components.
- **Rescan** rechecks the selected folders and searches for nearby installations, then reruns local checks without downloading anything. Use the folder icon in a row to change its location. Only use trusted executables, build files, dependency directories and caches.
- **Offline** uses the existing tool cache. Click **Open Cache** for the location. To provision a fresh machine, copy the archives from a successful setup into the same cache location. Keep the original filenames for Python, LLVM-MinGW and SCons. Name the godot-cpp archive godot-cpp-e83fd0904c13356ed1d4c3d09f8bb9132bdc6b77.zip. The URLs and hashes are in packages.json. Linux needs only the bindings archive and SCons wheel.
- Setup can restore incomplete cached tools from a verified package. When replacing an incomplete installation, it keeps the old folder as a backup and logs its location. In online mode a damaged archive is replaced only after the new download passes its checksum. If a tool still fails, close Godot, move the affected cache folder aside and retry. To recover a damaged SDK, move native_game/godot-cpp aside first. Setup never resets your existing project sources. If a pinned checksum changes, inspect the upstream package before changing any pin.

## Choosing installation folders

The installer opens at 880 × 700 at normal scale and shrinks for smaller screens. If no path is set or detected, **Automatic** appears in blue with a neutral destination hint. Hover to see the full destination for a row download. Linux system tools show a PATH hint. Double-click the preview text of an installed dependency to reveal its folder.

1. Click the folder icon beside the dependency you want to change. Canceling leaves the previous location in place.
2. Choose a trusted folder. Setup checks that folder first, then its direct children in alphabetical order, then its parent. It uses the first match. Choose the exact installation to resolve multiple matches. Python and compiler rows show the directory containing the executable. For SCons, select the directory containing the SCons package. For godot-cpp, select the checkout root.
3. If nothing matches, the installer shows the destination for a new package subfolder. Choose **Use This Folder** to mark it for installation. The yellow Install arrow and build log show the destination. Select Download on the row. Offline mode requires a cached archive. Archives remain in the shared cache. Windows supports all four installers. Linux requires an installed Python and GCC.
4. Use **Use Automatic** in the picker to clear one override. Existing folder selections are saved per project. Pending destinations are saved only once setup verifies them. A missing saved location requires a new selection.

External godot-cpp builds write generated bindings and object files into the selected checkout. Choose a writable checkout and avoid simultaneous builds sharing it. The installer uses a temporary build script for the standard starter, leaving your SConstruct intact. Manual builds outside the plugin still expect native_game/godot-cpp unless you point your own build script to the external checkout.

## Build ownership and recovery

A fresh setup prepares a temporary project inside the project root. It publishes native_game only after the compiled node passes a separate Godot load and method-call test. The editor then discovers game.gdextension through its own scan. Rebuilding an existing starter compiles into .staging and replaces the debug library after verification. Stop running games before building. Avoid concurrent builds in the same project. Cancelling during a download may take until the current network read finishes.

The README in native_game explains the standard command-line build and how to extend the trimmed binding profile. Disable the plugin before deleting addons/cpp_scripting. Keep native_game and rebuild if needed. An unrelated native_game folder or modified descriptor is left for a manual build. A changed entry point, removed CppHello or missing greet() also calls for a manual build.

The full compiler output is shown in the dialog. Find the full output.log under the cache's jobs folder. If compilation fails, fix the first compiler error and rerun. On Windows, close other editors and running games if the DLL is locked. First setup needs network access unless the cache has been provisioned. macOS, ARM, double-precision builds, MSVC setup and export automation are outside this version.

## Developer checks

From this addon directory, run the following with Python 3.9+.

```sh
python -B tests/test_setup.py
python tests/smoke.py --godot "/absolute/path/to/Godot"
```

The second command runs a real build in a temporary project. It downloads prerequisites unless you append --cache followed by a populated cache directory. It exercises the setup button, disables and reenables the plugin, then deletes the temporary addon and runs a separate game process. See TESTING.md for results and limitations.

## Dependency status

The installer uses your Godot editor theme. On short screens the description is hidden to leave more room for the log.

Hover over an installed path to see it in full. Double-clicking elsewhere in the row does not reveal the folder. The folder icon opens a location picker.

Offline stays highlighted while active. Rescan, Open Cache and Build highlight while pressed. Hover over a toolbar button for a short description.

The restart reminder only appears when a run downloads a new package and Godot needs to reload the extension. A cached rebuild can still leave the previous native library in the running editor. If you see the old behavior, reopen the project.

Hover over the left icon for the status. A green check means Downloaded. The muted Downloaded button is disabled. A red cross means Not Found. Download installs that row only. A blue arrow means Update Available. Update switches to the recommended release in the bundled catalog. A yellow exclamation mark means Not Responding. Fix uses a fresh destination and leaves the original files in place. A failed validation stays yellow. These actions do not compile the game.

The installer checks the godot-cpp API hash and required files. With working Python, it checks compiler targets and the archiver, compiles and links a C++17 sample, and tests the SCons import and version. Install Python first if it is missing. Linux uses local Python and compiler installations, so their actions open the folder picker. On a fresh project, installing the SDK separately uses .cpp-deps in the project, which keeps native_game free for starter creation. Point manual builds at that SDK as described above.

Opening the window or choosing Rescan checks the full inventory. Changing a path or version checks only that dependency. Each row action has its own live timer through download, unpacking and verification. Installation Path shows the detected location or the chosen destination. Elapsed time includes checks and unpacking. Python includes startup and any portable download. Elapsed times are for the current run. Earlier runs have logs under Open Cache → jobs. The terminal shows live build output. Click the copy icon beside Build log to copy the displayed text.

## Recovering from an interrupted SCons download

Keep the wheel in the cache and click Download or Fix on the SCons row. The worker checks its SHA-256 digest before extracting it. If the worker exits unexpectedly during SCons setup with a wheel available, Godot retries once in a separate job folder. This retry is disabled after compilation begins and on cancellation. For an error, the terminal lists the job folder. Check output.log for build messages and worker.log for Python diagnostics. A forcefully terminated process might leave an empty diagnostic file.
