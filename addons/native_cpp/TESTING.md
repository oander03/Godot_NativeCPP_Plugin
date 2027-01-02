# v0.2.1.0 inline attachment and incremental builds

Windows x86_64, Godot 4.8 and GCC 16.2.0. The attachment smoke test switches between C++ and GDScript inside the original window, checks the filename preview, runs two builds with the compact log, checks the badge order and FileSystem entries, and reloads the saved scene without the addon. The second build compiled only the new class and register_types.cpp. The worker suite passed 39 tests with two platform skips. The installer layouts were exercised at 1440 x 900 and 800 x 600. Linux was not tested.

# v0.2.0.0 native attachment checks

Tested on Windows x86_64 with Godot 4.8, godot-cpp 4.5 and GCC 16.2.0 in disposable projects. The worker suite passed 39 tests with two platform skips. Both installer layouts and the offline build with custom dependency folders passed. Linux and other editor versions were not run for v0.2.0.0.

The `--attach` smoke test builds a Node2D subclass from the Attach Script dialog and exercises root and child conversion in both orders, reuse, undo, redo and detach. It checks child identity, order, owner, groups, metadata, transforms, unique names, persistent signals and a GDScript reference. After removing the addon, the game loads the saved scene and checks distinct Inspector values and connections. The headless dummy renderer logged a null texture while saving the scene thumbnail. The scene save and reload passed.

The attachment test also builds a second class in the same editor session, checks the Scene tree buttons and loads both classes without the addon. Separate editor checks covered CharacterBody2D, clicking a source button, removing it on detach and confirming a saved target after restart. With build-on-save enabled, a deliberate compiler error left the installed DLL checksum unchanged. Saving the correction triggered a successful build.

# v0.1.9.8 download checks

On Windows x86_64 with Godot 4.8, the dialog checks passed at 1440 x 900 and 800 x 600, including the offline trust choice and rejected release metadata. The Python suite passed 33 tests with two platform skips.

For the offline upgrade check, a disposable addon copy allowed legacy lookup from a temporary empty cache. With no system compiler on PATH, the installer reused verified Python 3.15.3, GCC 16.2.0, SCons 4.11.1 and godot-cpp 4.5 archives. Cache and project paths contained spaces. Cancellation, custom folders, native compilation, verification and a standalone launch without the addon passed. Linux was not exercised for this version.

# v0.1.9.6 rename checks

NativeC++ replaces C++ Scripting in the plugin metadata, editor UI and addon directory. Check legacy settings and cache reuse when upgrading.

# v0.1.9.4 implementation notes

Godot 4.8 on Linux passed the dialog, dependency controls, offline build with SCons 4.11.1 and standalone launch. A separate preview test confirmed the cache path was revealed. Windows catalog simulation selected GCC 16.2.0 and Python 3.15.3. Both Windows ZIP hashes and required files were checked. Windows rendering and native compilation were not tested.

# v0.1.9.3 implementation notes

Godot 4.8 on Linux passed the dialog test and offline editor build with a standalone game launch. The smoke test checks for leftover game objects, staging folders and signature files. All 31 worker tests passed, including preservation of unrelated files during legacy staging cleanup.

# v0.1.9.2 implementation notes

Godot 4.8 on Linux reproduced the missing godot-cpp path on 0.1.9.1. The regression test switches releases and checks the restored folder and Build availability. The offline toolbar build, game launch without the addon, dialog checks and 30 Python tests passed. A separate check opened the popup and cancelled both an initial probe and an active compilation. Godot logged a debugger detach message on shutdown after the cancellation checks passed. Native Windows appearance remains untested.

# v0.1.9.1 implementation notes

Godot 4.8 headless on Linux and all 30 worker tests passed. A separate menu test enabled the Windows catalog in a disposable Linux project. Local GCC 14.2.0 remained selectable after switching to the GCC package. Both cached and online SCons installs updated only their own timer and stopped after verification. The disposable editor printed a debugger-detach warning on shutdown after the checks passed. Native Windows testing remains outstanding.

# v0.1.9.0 implementation notes

Godot 4.8 on Linux passed the default and older builds, registration, live output and game launches after removing the addon. For the older pair, set CPP_TEST_OLDER=1 before running tests/smoke.py. The test selects godot-cpp 4.4.1 and SCons 4.8.1 through the menus. The 30 worker tests passed. A separate SCons check compiled 65 objects, then scheduled zero with the same compiler ID and 65 after switching IDs in dry runs.

Windows selections were simulated in the Linux editor. Alternate archives were downloaded, hashed and extracted. Native Windows builds and every possible combination have not been tested. The simulated editor printed a debugger-detach message at shutdown after the selection assertions passed.

## Rescan and path previews

The 0.1.9.0 Rescan revision keeps project builds under Project → Tools → Build C++ Project. The Godot dialog test checks two window sizes, the idle and busy footers, path-only double-clicks, full automatic destination hints, and discovery of an installation in a child folder. The editor smoke test invokes the same callback used by the build menu command.

## Individual actions

The 0.1.9.0 action update passed both dialog layouts and a full default build on Godot 4.8 Linux. A disposable offline project installed SCons and godot-cpp separately without creating the starter. A damaged SCons import triggered Fix. Repair succeeded beside the original. Installing 4.8.1 then updating to 4.9.1 restored Downloaded. The standalone test editor printed a debugger-detach warning at shutdown after passing its assertions.

## 0.1.8.1 dialog

Godot 4.8 headless on Linux passed the dialog checks at 1440×900 and 800×600, including middle truncation and full path tooltips.

## 0.1.8.0 folder selection

- All 30 Python tests passed, including custom destination safeguards, missing saved folders, external SConstruct handling and a simulated compiler installation.
- Godot 4.8 headless on Linux passed desktop and compact layout checks, including path tooltips. The custom-folder test uses a disposable project and separate SDK and SCons folders. It checks the exact location, direct children and parent, then verifies a game launch without the plugin.
- Run `python3 -B tests/smoke.py --godot /path/to/godot --custom-folders` to repeat the custom build. Append `--cache /path/to/cache` for offline testing.
- The pinned Windows Python and LLVM-MinGW packages were downloaded, verified and extracted to custom paths with spaces on Linux. Native Windows execution remains untested.

## Scope and decisions

- The addon installs from a ZIP. It exposes one setup dialog in Project → Tools. It needs no compiler to display the setup screen.
- The binding API is pinned to godot-4.5-stable. This keeps an older API target for newer Godot 4.x editors. The template uses the upstream SConstruct and a small class profile for the starter node.
- The optional worker installs prerequisites and checks the result. It is absent from the native project's build chain. The default SDK lives under native_game/godot-cpp with a .gdignore file. The shared cache stores verified downloads and tools. Each project builds its own objects.
- The staged check runs with the current Godot executable in a temporary project. The main editor uses its filesystem scan to persist library discovery for subsequent game processes. Direct manual loading in the editor raced the scan during development and was removed.
- A rebuild preserves source edits and replaces the debug binary only after the staged check. Restart after rebuilding. No promise of hot reload or runtime state migration. Code generation for other classes, scene conversion, custom editing and export automation are future work.

## 0.1.7.0 checks

Godot 4.8 stable on Linux x86_64, using temporary projects with spaces in their paths.

- All 26 Python tests passed. Cases include corrupt downloads, missing SDK headers, failed cache replacement with rollback, wrong SCons version, explicit overrides, mixed compiler targets and duplicate PATH entries.
- A clean online install downloaded the pinned SDK and SCons wheel. The editor registered CppHello. A separate game launched after removing the add-on.
- An offline run placed a failing Python and a compiler with a simulated link failure ahead of working tools. Setup skipped both and restored a deliberately damaged SCons import from the cached wheel. The previous folder was retained. An additional offline run verified the chosen paths survived an inventory refresh. Both games ran without the add-on.
- A deliberate compiler error left the installed library checksum unchanged. Restoring the source and rebuilding passed the native greeting check.
- The headless dialog passed the desktop layout check. A separate editor check exercised quoted paths, invalid overrides and preserving unrelated row timings.
- Both pinned Windows archives passed SHA-256 checks. Their required filenames were present. Windows compiler selection was simulated. Native Windows installation, file locking and process launch still need a Windows test.

## Earlier release checks

| Check | Result |
|---|---|
| Linux x86_64, official Godot 4.5 and 4.8 | Headless editor setup, CppHello registration, plugin disable and reenable, and saved scene launch without the addon all worked. |
| Online installer and offline cache | Real godot-cpp and SCons download, SHA-256 verification, offline rebuild, paths with spaces and Unicode passed. |
| Command line without the addon | Built Linux template_debug and template_release with SCons 4.9.1. Ran the debug library. No exported player tested. |
| Edit and rebuild | An unchanged build reused objects. A new greeting appeared in the verification process. |
| Failed builds | A deliberate C++ compile error and missing class registration each left the installed binary byte-for-byte intact. Cancelling a live build removed the temporary project. |
| Safety checks | All fifteen Linux unit tests passed, including checksum, archive traversal, symlink, existing folder and API mismatch cases. |
| Windows x86_64 | Downloaded, hashed and unpacked the Python and LLVM-MinGW packages. Cross-compiled a debug DLL with the Linux-hosted LLVM-MinGW 20250319 UCRT toolchain and checked native_game_init and its DLL imports. The Linux cross-build used an alias for the archiver name expected by godot-cpp. The Windows-hosted toolchain uses the native MinGW branch with ar.exe. Windows installation, execution and locked DLL behavior still need a Windows test. |

## Known headless issue

Immediate headless editor shutdown after discovering a GDExtension sometimes aborted here, including with the addon absent. This matches [Godot issue 111048](https://github.com/godotengine/godot/issues/111048). Allow the editor to finish loading its extension documentation before closing it. The test driver waits eight seconds following initial registration. The installer uses a separate headless **game** process for its native check, without the editor import-and-quit flags.

## Manual Windows check

Use a blank project at a short path. Enable NativeC++. Open the setup dialog and run the default action. Check the log for the selected Python and compiler, wait for Ready and run a scene with a CppHello child. Confirm the greeting. Close Godot, reopen and run again. Edit the greeting and build again. Check that a syntax error leaves the working DLL usable. Disable the addon and rerun the scene. Keep the worker log if any step fails.

## 0.1.1 Windows path fix

The installer strips the pinned godot-cpp archive wrapper before constructing paths, omits its example test project and uses a shorter temporary folder. With a 78-character project path the longest extraction path in the pinned SDK now takes 180 characters. The patch reuses the 0.1 cache and preserves the SDK license and build inputs. Regression checks ran on Linux. Windows execution still needs verification.

## 0.1.2 Setup dialog

The scrollable body isolates text wrapping from window sizing. First and second openings matched over eight frames each in headless Godot 4.8 using simulated 640×480 and 1600×900 viewports.

## 0.1.3 Dependency status

The editor test checks the initial missing SDK state, four final Verified rows with timings, and native verification output in the terminal. The online worker test used a fresh cache for godot-cpp and SCons on Linux. The dialog size test covered first and second openings at 640×480 and 1600×900. The Windows portable Python download branch still needs a Windows test.

## 0.1.4 Live terminal

The worker publishes complete lines in ordered batches while subprocesses run. The editor appends new batches and follows the caret. The saved output.log remains intact. The Linux Godot 4.8 test observed 55 distinct compiler updates before linking and checked that the final terminal contained the complete log. The subprocess test waits for both stdout and stderr to appear before it exits. Native Windows behavior remains untested.

## 0.1.5 Cache recovery

On Linux with Godot 4.8, an existing native_game rebuilt from a cache containing only jobs. A separate temporary editor test injected an abrupt process exit immediately after the SCons download. The editor restarted setup once, verified the saved wheel, unpacked SCons, rebuilt and called CppHello.greet(). No Windows machine was available to establish why the original process exited. Added regression tests for an existing wheel, file lock retries, isolated progress messages and progress write failure.

## 0.1.6.0 Setup dialog

Godot 4.8 headless Linux checks covered layout, toggling tool paths, 12-hour times, dependency locations, a single restart notice, 44 live compiler updates, and addon-free startup. Windows appearance still needs visual verification.

## 0.1.6.1 Dependency Installer

The four-column layout, status labels, offline toggle mode and toolbar controls were checked with simulated 640×480 and 1600×900 editor viewports in Godot 4.8 on Linux.

## 0.1.6.2 Visual update

The installer uses local light and dark styles, status icons and a dedicated button for copying the build log. The worker and build process are unchanged.

All 15 Python tests passed. Godot 4.8 on Linux passed both simulated viewport checks with Tool paths expanded and collapsed. The headless build test recorded 50 live updates, verified CppHello and launched the scene with the addon removed. Native Windows rendering and clipboard interaction still need a desktop check.

## 0.1.6.3 Godot editor theme

The dependency list now uses a native Tree. A headless layout check verifies that the last row and terminal fit in the dialog with Tool paths open and closed. Godot 4.5 and 4.8 on Linux passed the small and desktop viewport checks. The 4.8 editor supplied both dark and light theme settings in separate test runs. The preview uses the default dark theme measurements with sample Windows output.

All 15 Python tests passed. A Godot 4.8 build using pinned packages from a local cache produced 48 live compiler updates before linking, verified CppHello and ran the scene with the addon removed. Native Windows rendering and clipboard use still require desktop verification.

## 0.1.6.3 Dependency interactions

The Linux dialog tests in Godot 4.5 and 4.8 checked matching header and data cell dimensions, both pressed color states, all six status icons, hover clearing, click targets and restart messaging. A separate Godot 4.8 window input run dispatched mouse events to all 16 cells and four missing rows, replacing the desktop folder launcher with a recorder. The cached Linux build resolved all four real directories, produced 56 live compiler updates, and passed the addon-free game test. Windows Explorer and a native Windows screenshot were not tested.

## 0.1.6.4 Column headers

Each heading has a rounded background. The dialog test checks the top, outer and inter-column gaps against each other and verifies equal header heights.

## 0.1.6.5 Toolbar feedback and tooltips

Godot 4.8 input tests exercised press and release on all four toolbar buttons with folder launches disconnected. The default dark theme used #424242 at rest, #1d1d1d when selected and #222831 when selected under the pointer. The divider uses a one-pixel theme-colored line.

Headless Linux tests in Godot 4.5 and 4.8 checked tooltip delay, pointer tracking, wrapping, switching rows, dismissal, button descriptions and compact layout. The 4.8 cached build test verified CppHello and ran the scene without the addon. All 15 Python tests passed. Native Windows rendering has not been verified.

## 0.1.6.6 Table and hover feedback

Godot 4.8 headless checks cover full-width toolbar layout, centered icons and labels, left alignment, one full-width hover highlight with equal clearance above and below, selected button hover styling and the single-line tooltip for both short and long paths. Rows with no available folder do not show a click prompt.

## 0.1.6.7 Table spacing and tooltips

The Godot 4.8 dialog check verifies that the final row ends at the table edge and that folder hints use the same text for every installed dependency.
