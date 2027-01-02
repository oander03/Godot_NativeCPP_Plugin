# NativeC++ v0.2.1.0

A Godot editor tool by Owen Anderson for setting up a standard GDExtension. The addon uses GDScript for the editor and a Python worker for package installation and builds. Your game runs native C++.

## Upgrading to NativeC++

Disable the previous plugin and close Godot. Move its old addon folder outside the project before extracting this ZIP. Keep native_game, .cpp-deps and the tool cache in place. Enable NativeC++ when you reopen the project. The first launch imports previous settings. See below for reuse of older downloads.

## Try it in a blank project

1. Extract the ZIP beside project.godot. Confirm the path is **addons/native_cpp/plugin.cfg**. Keep the complete folder, including hidden files.
2. Use an official single-precision Godot 4.5 or newer 4.x editor on Windows or Linux x86_64. Open **Project → Project Settings → Plugins** and enable **NativeC++**.
3. Open **Project → Tools → NativeC++…** in a trusted project. Use each dependency’s action to install, update or repair it. Once all four selected dependencies are ready, click **Build** beside **Close**. This creates or rebuilds the starter and verifies the extension in a separate Godot process. During a build or installation, the same button becomes **Cancel**. Reopen the installer to monitor a running build.
4. Edit native_game/src/cpp_hello.cpp. Stop the game and choose **Build** in the installer again. If the editor still uses the previous native library, restart Godot.

The first build compiles the bindings. Later builds reuse object files. A regular Build leaves the scene alone.

## Attach C++ to a node

1. Save your scene and stop the game. Select one editable node without a script. Click the Scene dock’s **Attach Script** button, then **Language → C++** in the dialog. You can also use **Project → Tools → Attach / Detach C++ Class…**.
   The C++ choice keeps the stock Attach Node Script window and replaces only its script fields with native-style Inherits, Class, Name and Path rows.
2. Enter a class name such as `PlayerController` and choose **Build & Attach**. The selected node supplies the base class. For example, a `CharacterBody2D` becomes a `PlayerController` derived from `CharacterBody2D`. To reuse a compatible class, choose **Use** followed by its name. Build & Attach shows progress and the compiler log. It runs local project code, so use it only in trusted projects. For missing tools, open the NativeC++ installer separately, install them and retry.
3. Wait for verification. NativeC++ asks Godot to reload the extension when the new class is missing from the running editor. If Godot cannot load it, the original node stays in place. Only restart if prompted, then reopen the saved scene and confirm the attachment. For changed or unsaved scenes, select the node again and choose the compiled class manually.
4. Check the new type and **Native Enabled** property in the Inspector, then save the scene. Other instances of this class can have different Inspector values. The scene uses the native type directly. It works without the addon when the built GDExtension is present.

Look for the blue **C++** button immediately left of the visibility eye in the Scene tree. Hover for the class name or click to open its `.cpp` file. The button appears for classes listed in `native_game/classes.json` and the starter `CppHello` class. It does not change the saved scene.

Open the same Attach Script command on a native node to **Open source** or **Detach**. Detaching restores the built-in base and discards class-specific values. Undo restores the previous node and its values. Scene undo never deletes files or reverses a build.

Generated headers and source files live in `native_game/src`. The addon adds registration to `src/register_types.cpp`, extends `build_profile.json` and records file names in `classes.json`. Keep these files in version control. Godot lists these files in the FileSystem dock. The plugin adds cpp, h and hpp to the editor-wide Textfile Extensions list and preserves existing entries. New classes keep Inspector bindings in the source file and have no default gameplay callbacks. Add the callbacks your node needs and guard gameplay code against running in the editor.

Build manually after editing. Project-wide build on save is planned for v0.3.0.0. A failed compile leaves the original node and working library in place. Fix the diagnostic in the build log, then retry attachment. Generated files in an existing project may remain for editing.

Conversion supports ordinary local scene nodes, including the root. Choose the original scene for inherited or instanced nodes. The addon refuses locked nodes, nodes with scripts or internal children, incompatible persistent connections and references nested in arrays or dictionaries. Check custom animations and any code that caches object identities after conversion. The editor action checks Godot’s internal Change Type method and stops if the signature is unfamiliar.

## Selecting versions

Each dependency menu lists detected installations as **(Local)** or **(Cache)** above the matching download. Hover to see the exact folder. Auto-pick checks the newest detected installations first. Select a folder once with the folder picker to add an installation outside the usual search locations.

**Update** replaces the selected installation after verification. Local and cached installations move to a folder named for the new version under the same parent, with a numeric suffix if needed. A failed final check restores the previous installation. If Windows blocks deletion of the old empty directory, the installer reports it and uses the verified copy at the new path. If an earlier update left the current release in an older version folder, **Rename folder** reinstalls it with the correct name. A plain version installs a separate copy in the default destination, and the folder picker lets you choose another destination.

Use the original installer or package manager for system Python and GCC. The in-place updater supports portable Windows Python, standalone GCC, unpacked SCons packages and godot-cpp release archives. The updater leaves Git checkouts and shared tool folders to their own update tools.

Use the arrow at the right of a dependency name. The selection applies to the next build and is saved per project. The installer remembers valid godot-cpp folders per release and checks both native_game and .cpp-deps. Switching versions of other dependencies clears their custom paths. Pick a folder again to use another destination. Existing files stay in place. Selecting an existing Python or compiler folder returns that row to local tool detection. Open the installer only in trusted projects. It runs the selected Python and compiler and imports the selected SCons package during its background checks.

Auto-pick checks stable release metadata on opening the installer and again on subsequent opens after six hours. It uses Python.org and WinLibs GCC on Windows, PyPI for SCons, and stable godot-cpp tags up to the editor minor version. Auto-pick stays first. The list sorts version numbers from newest to oldest, with GCC above LLVM-MinGW. The installer also checks the LLVM-MinGW release feed for manual selections. The bundled history includes Windows Python 3.12 and later, SCons 4.5.1 and later, and godot-cpp 4.3 and later. Availability depends on package format and verification metadata. Older releases may require an older Python or compiler. Explicit versions stay selected. Online refreshes save new release entries under Open Cache → catalog for all projects on this computer. The installer checks again when Offline is turned off. While the window stays open, failed feed checks retry every five minutes and successful checks refresh after six hours. Offline mode combines the saved entries with the bundled catalog. Installing offline requires a previously cached archive or an existing installation. Downloads and updates still require a click.

The bundled dependencies.json and plain SConstruct describe the default setup. The editor uses a temporary build script for alternate bindings and stores the older SDK beside the default under native_game/godot-cpp-4.4.1. For a manual build using this option, point the SConscript call at that SDK and use the corresponding SCons version. Download URLs and SHA-256 values for alternate releases are in versions.json. Offline uses the same archive naming scheme for each version.

## Download safety and cache

On first opening the installer each editor session, review the trust warning. Continue only with a trusted project, plugin, toolchain and cache. **Use Offline** skips online release checks. Offline mode still runs local tools. **Build** uses local dependencies. Use the action on a dependency row to download it first. Hover over the action to review its source.

**Open Cache** shows the exact location. All projects for the current user share one folder across plugin versions.

- Windows uses `%LOCALAPPDATA%\NativeCPP\Cache`.
- Linux uses `$XDG_CACHE_HOME/NativeCPP/Cache` (normally `~/.cache/NativeCPP/Cache`).

On demand, the installer checks the old `godot-cpp-setup/0.1` and `native_cpp/0.1` caches for matching archives, including when offline. Only archives with a known, matching checksum are copied. Old installations stay in place. You can select a trusted existing installation with the folder picker. Keep the old cache until you have verified the new setup.

A newly discovered godot-cpp release has no bundled archive checksum. Review the commit before accepting the download, or choose a bundled version. If a verification warning appears, check the source and retry with a trusted package.

## Requirements and downloads

- **Windows x86_64** supports portable Python and GCC. The bundled Auto-pick choices include CPython 3.15.3 and WinLibs GCC 16.2.0. Allow at least 3 GB of free space and keep installation paths short.
- **Linux x86_64** requires an existing Python 3.9+ and GCC toolchain with g++, gcc, ar and a working C++17 linker. The addon does not modify system packages.
- Bundled versions have pinned archive hashes. New Python, GCC and SCons archive hashes come from upstream metadata. For new stable godot-cpp tags the worker checks the GitHub archive commit and API file against the upstream metadata and records the archive digest for subsequent cache checks. Future releases still need to pass local tests.
- **Rescan** rechecks the selected folders and searches for nearby installations, then reruns local checks without downloading anything. Use the folder icon in a row to change its location. Only use trusted executables, build files, dependency directories and caches.
- **Offline** uses the existing tool cache. Click **Open Cache** for the location. To provision a fresh machine, copy the archives from a successful setup into the same cache location. Keep the original filenames for Python, LLVM-MinGW and SCons. Name the godot-cpp archive godot-cpp-e83fd0904c13356ed1d4c3d09f8bb9132bdc6b77.zip. The URLs and hashes are in packages.json. Linux needs only the bindings archive and SCons wheel.
- Setup can restore incomplete cached tools from a verified package. When replacing an incomplete installation, it keeps the old folder as a backup and logs its location. In online mode a damaged archive is replaced only after the new download passes its checksum. If a tool still fails, close Godot, move the affected cache folder aside and retry. To recover a damaged SDK, move native_game/godot-cpp aside first. Setup never resets your existing project sources. If a pinned checksum changes, inspect the upstream package before changing any pin.

## Choosing installation folders

The installer opens at 880 × 750 at normal scale and shrinks for smaller screens. For default install locations, including completed downloads, **Automatic** appears in blue with a neutral destination hint. Hover to see the full destination for a row download. Linux system tools show a PATH hint. Double-click the preview text of an installed dependency to reveal its folder.

1. Click the folder icon beside the dependency you want to change. Canceling leaves the previous location in place.
2. Choose a trusted folder. Setup checks that folder first, then its direct children in alphabetical order, then its parent. It uses the first match. Choose the exact installation to resolve multiple matches. Python and compiler rows show the directory containing the executable. For SCons, select the directory containing the SCons package. For godot-cpp, select the checkout root.
3. If nothing matches, the installer shows the destination for a new package subfolder. Choose **Use This Folder** to mark it for installation. The yellow Install arrow and build log show the destination. Select Download on the row. Offline mode requires a cached archive. Archives remain in the shared cache. Windows supports all four installers. Linux requires an installed Python and GCC.
4. Use **Use Automatic** in the picker to clear one override. Existing folder selections are saved per project. Pending destinations are saved only once setup verifies them. A missing saved location requires a new selection.

External godot-cpp builds write generated bindings and object files into the selected checkout. Choose a writable checkout and avoid simultaneous builds sharing it. The installer uses a temporary build script for the standard starter, leaving your SConstruct intact. Manual builds outside the plugin still expect native_game/godot-cpp unless you point your own build script to the external checkout.

## Build ownership and recovery

A fresh setup prepares a temporary project inside the project root. It publishes native_game only after the compiled node passes a separate Godot load and method-call test. The editor then discovers game.gdextension through its own scan. Builds use a temporary directory for game objects and the candidate library. Only a verified library replaces the installed one. The installer keeps SDK build products, SCons signatures, offline packages and build logs for reuse or troubleshooting. Stop running games before building. Avoid concurrent builds in the same project. Cancelling during a download may take until the current network read finishes.

The README in native_game explains the standard command-line build and how to extend the trimmed binding profile. Disable the plugin before deleting addons/native_cpp. Keep native_game and rebuild if needed. An unrelated native_game folder or modified descriptor is left for a manual build. A changed entry point, removed CppHello or missing greet() also calls for a manual build.

The full compiler output is shown in the dialog. Find the full output.log under the cache's jobs folder. If compilation fails, fix the first compiler error and rerun. On Windows, close other editors and running games if the DLL is locked. First setup needs network access unless the cache has been provisioned. macOS, ARM, double-precision builds, MSVC setup and export automation are outside this version.

## Developer checks

From this addon directory, run the following with Python 3.9+.

```sh
python -B tests/test_setup.py
python tests/smoke.py --godot "/absolute/path/to/Godot" --dialog
python tests/smoke.py --godot "/absolute/path/to/Godot"
python tests/smoke.py --godot "/absolute/path/to/Godot" --attach
```

The first command checks the Python worker. The second checks both dialog layouts and catalog behavior offline in disposable projects. The third runs a real build, cancels and retries the initial Python probe, disables and re-enables the plugin, then launches the game after removing the temporary addon. It downloads prerequisites unless you pass **--cache** with a populated directory. Add **--custom-folders** to test external SDK and SCons locations. The fourth command builds a class from Attach Script, tests conversion, undo and detach, and loads the saved scene after removing the addon. It also accepts **--cache**.

## Dependency status

The installer uses your Godot editor theme. On short screens the description is hidden to leave more room for the log.

Hover over an installed path to see it in full. Double-clicking elsewhere in the row does not reveal the folder. The folder icon opens a location picker.

Offline stays highlighted while active. Open Project opens native_game after setup or the project root before the first build. Hover over a toolbar button for a short description.

The running editor may keep a previous native library after a rebuild. If you see the old behavior or the new class is unavailable, reopen the project.

Hover over the left icon for the status. A green check means Downloaded. The muted Downloaded button is disabled. A red cross means Not Found. Download installs that row only. A blue arrow means Update Available. Update switches to the recommended release in the bundled catalog. A yellow exclamation mark means Not Responding. Fix uses a fresh destination and leaves the original files in place. A failed validation stays yellow. These actions do not compile the game.

The installer checks the godot-cpp API hash and required files. With working Python, it checks compiler targets and the archiver, compiles and links a C++17 sample, and tests the SCons import and version. Install Python first if it is missing. Linux uses local Python and compiler installations, so their actions open the folder picker. On a fresh project, installing the SDK separately uses .cpp-deps in the project, which keeps native_game free for starter creation. Point manual builds at that SDK as described above.

Opening the window or choosing Rescan checks the full inventory. Changing a path or version checks only that dependency. Each row action has its own live timer through download, unpacking and verification. Installation Path shows the detected location or the chosen destination. Elapsed time includes checks and unpacking. Python includes startup and any portable download. Elapsed times are for the current run. Earlier runs have logs under Open Cache → jobs. The terminal shows live build output. Click the copy icon beside Build log to copy the displayed text.

## Recovering from an interrupted SCons download

Keep the wheel in the cache and click Download or Fix on the SCons row. The worker checks its SHA-256 digest before extracting it. If the worker exits unexpectedly during SCons setup with a wheel available, Godot retries once in a separate job folder. This retry is disabled after compilation begins and on cancellation. For an error, the terminal lists the job folder. Check output.log for build messages and worker.log for Python diagnostics. A forcefully terminated process might leave an empty diagnostic file.
