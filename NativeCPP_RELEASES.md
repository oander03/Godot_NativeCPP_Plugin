# NativeC++ release history

Formerly C++ Scripting. Newest version first. Within a version, named revisions appear in the order they shipped.

## 0.2.1.0

- Selecting C++ keeps the native Attach Node Script window open. Build & Attach uses the installed toolchain and shows a compact progress bar and terminal.
- Incremental builds reuse unchanged object files. New classes omit the empty ready callback and keep Inspector bindings in the source file.
- C++ buttons appear left of the visibility eye. Godot can browse C++ sources and headers in the FileSystem dock.
- Removed file polling and the per-dialog build-on-save option. A project-wide toggle is planned for v0.3.0.0.

## 0.2.0.0

- **Scene tree** adds a blue C++ source button beside NativeC++ nodes. Newly built classes can attach in the same editor session using Godot’s extension reload, with restart recovery if the class remains unavailable.

- **Attach Script** now offers C++ in the Language dropdown. Create a class derived from the selected node or reuse a compatible native class. Newly built classes are checked in a separate Godot process before installation.
- **Scene editing** uses native node types with Inspector properties, undo, redo and detach. A pending attachment can resume after a restart when the saved scene still matches.
- **Source files** live in `native_game/src`. Open the source from the attachment dialog and optionally rebuild when files change. Games can load the saved scene with only the standard GDExtension installed.

## 0.1.9.8

- **Dependency updates** list local and cached copies of Python, GCC, godot-cpp and SCons. Updates replace the selected copy and give both local and cached installations a versioned folder name. On Windows, updates can move individual files if the directory rename is denied.
- **Download safety** added a trust prompt with an offline option, download source hints and explicit approval for new godot-cpp commits. Restricted package sources and redirects, checked archive paths and sizes, and kept builds offline.
- **Portability** moved downloads to NativeCPP/Cache under the user's OS cache directory. Reuse verified archives from earlier caches on demand. Test Windows linking with a DLL so MinGW works in folders with spaces.

## 0.1.9.7

- **Architecture** separated installer presentation, tooltip handling, toolchain detection and release discovery from the editor plugin.

## 0.1.9.6

- **Rename** — Renamed the plugin, Tools command, window, documentation, test references and verification markers. Moved the addon to `addons/native_cpp` and the default cache to `native_cpp/0.1`. Imported prior settings, version choices, folders and Offline preference, and reused existing downloads.

## 0.1.9.5

- **Initial** — Extended the dark title background to the window edges. Placed Build left and Close right using Godot’s dialog spacing. Reordered the toolbar to Offline, Open Cache, Open Project, Rescan. Fixed automatic godot-cpp detection for commit-suffixed folders under `.cpp-deps`.
- **History** — Generated scrollable, newest-first version lists from upstream releases. Kept Auto-pick first and GCC above LLVM-MinGW. Bundled 94 choices across Python, compilers, SCons and godot-cpp. Used the full path column before shortening previews.
- **OfflineCatalog** — Saved online release metadata across projects and merged it with bundled and existing project entries offline. Refreshes when returning online and every six hours while open. Failed feeds retry after five minutes. Package downloads still require a click.

## 0.1.9.4

- **Initial** — Fixed black dropdown corners and the folder button’s white outline. Matched folder and action button dimensions, highlighted Build when ready and kept automatic cache labels after installation. Clarified double-click hints and opened the nearest available folder for pending paths.
- **Auto-pick** — Refreshed stable versions from Python.org, WinLibs, PyPI and godot-cpp tags every six hours. Preferred GCC over LLVM-MinGW, limited bindings to the editor’s minor version or earlier and preserved manual choices and offline defaults. Added Python 3.15.3, GCC 16.2.0 and SCons 4.11.1, updated checksums and raised compiler archive limits.
- **UI** — Made folder buttons square. Standardized two-line previews for Automatic, Install to, Custom and Detected paths.
- **Layout** — Added a dark title panel, enlarged the dialog and increased vertical spacing except below the log. Moved Build/Cancel to the footer. Added Open Project for `native_game` with a project-root fallback. Normalized automatic path comparisons.

## 0.1.9.3

- Removed the CppHello scene prompt and redundant completion messages. Shortened build confirmation.
- Cleaned temporary objects, staging files and matching legacy library copies. Moved SCons signatures to the cache. Preserved unrelated files, sources, backups, reusable SDK builds, offline packages and logs. Added cleanup regression checks.

## 0.1.9.2

- Replaced Project Files with Build and removed the separate Tools build command. Enabled Build when all four selections passed. Reused it as Cancel during work and removed the footer Cancel button.
- Rounded and outlined dropdowns, matched their tooltips to the installer and gave busy actions muted backgrounds with blue text.
- Remembered godot-cpp folders per version and rediscovered existing installs after switching back. Checked Build availability after switches and recovery after cancelling checks or compilation.

## 0.1.9.1

- Removed row-wide hover highlights. Added Auto-pick to every menu, equalized radio icons and dimmed the automatically chosen version’s marker. Kept detected local GCC and Python selectable after switching.
- Rechecked only the dependency installed, repaired, updated or changed by path or version. Updated its timer live through final verification without resetting other rows.

## 0.1.9.0

- **Initial** — Added per-project version menus with detected tool names and versions. Offered Windows Python 3.13.12, 3.12.10 and 3.12.9, LLVM-MinGW 20250319, w64devkit GCC 14.1.0 and 13.2.0, SCons 4.9.1, 4.9.0 and 4.8.1, and godot-cpp 4.5 and 4.4.1. Supported side-by-side SDKs and rebuilt cached objects on compiler changes. Added older-version build tests.
- **Auto** — Marked both Auto-detect and its resolved version in blue.
- **Actions** — Renamed Auto-detect to Auto-pick. Moved dependency icons beside the arrows and status icons to the far left. Added tooltip labels for red Not Found, green Downloaded, blue Update Available and yellow Not Responding. Increased row and window height.
- **Actions** — Replaced the status column with Download, disabled Detected at Path, Update to version and Fix. Tested dependencies on opening and after changes. Allowed individual installs without creating a project and repaired broken installs beside the originals.
- **Rescan** — Replaced Custom Paths with Rescan. Moved Build & Verify to Tools → Build C++ Project. Colored detected, download/update and repair actions green, blue and yellow. Limited folder opening to preview double-clicks and added blue Automatic labels with destination hints.
- **Downloaded** — Renamed Detected at Path to Downloaded and muted its disabled appearance.
- **Inset** — Recessed Downloaded and brightened available actions.
- **Spacing** — Reverted the inset and brightness changes. Increased window height and section spacing.
- **Layout** — Restored standard Godot gaps and increased height again.

## 0.1.8.1

Shortened the window and path previews. Preserved both ends of long paths with a middle ellipsis, retained full-path tooltips and made folder buttons more distinct.

## 0.1.8.0

- Widened the installer and replaced location labels with per-dependency folder pickers, automatic path previews and full-path tooltips. Checked the selected folder, its immediate children and its parent, correcting nearby matches.
- Added Use Automatic and remembered existing paths. Required explicit confirmation for a new install destination, displayed the target and protected existing folders. Missing saved paths required fresh consent. Linux Python and GCC still required existing installs.
- Supported external godot-cpp builds and added custom-folder, path-with-spaces and destination safety tests.

## 0.1.7.3

Widened the dialog and increased left padding around button icons.

## 0.1.7.2

Made table tooltips immediate and changed folder opening to double-click. Darkened and separated column headings with narrow Godot-style gaps. Filled each hovered row edge to edge, rounding only corners along the table perimeter.

## 0.1.7.1

Softened active Offline hover and removed its blue outline. Matched button and table tooltips, then removed hints from path inputs and footer buttons. Left-aligned icons and centered text in the remaining space. Renamed Plugin Files to Project Files. Separated the dark header from the table body.

## 0.1.7.0

- Improved PATH and cache discovery, handled quoted overrides and skipped incompatible automatic candidates. Kept explicit paths strict and project-specific. Checked local files and the SDK API hash on opening without running tools.
- Verified 64-bit Python, compiler targets, archiver, C++17 compilation and linking, SDK headers and the SCons import and version. Distinguished missing, incomplete and unverified installations.
- Repaired incomplete caches from verified packages, backed up old folders, rolled back failed replacements and verified replacement downloads before discarding damaged archives. Preserved live log position through temporary locks. Added fallback, repair and failure tests.

## 0.1.6.7

Removed excess space below the last row. Restyled folder tooltips and restored a shared generic hint. Renamed toolbar controls to Offline, Custom Paths, Open Cache and Plugin Files.

## 0.1.6.6

- Replaced full paths with a generic folder hint and suppressed it for missing folders. Improved selected-button hover contrast.
- Left-aligned columns, joined rounded hover cells into one full-width highlight and equalized divider clearance. Removed the table outline and final divider. Centered four equal-width toolbar buttons and adopted Godot footer spacing.

## 0.1.6.5

Added pressed backgrounds to toggles and momentary buttons, a thin themed log divider, pointer-following row tooltips with wrapping and dismissal, and help text for buttons.

## 0.1.6.4

Rounded individual column headings and equalized their heights, outer margins and gaps.

## 0.1.6.3

- Switched to Godot’s native Tree and editor theme. Restored dependency, Offline, title and log icons. Enlarged the title, dimmed the smaller platform summary and standardized spacing, rounded edges and header sizing.
- Matched active text and icon colors, added circular status variants and replaced persistent selection with hover. Clicking an installed row opened its folder. Limited restart reminders to fresh downloads.

## 0.1.6.2

Added local light and dark styles, status icons and a button to copy the displayed build log.

## 0.1.6.1

Introduced the Dependency Installer heading and explanation. Narrowed the window to four columns by removing download times. Used Downloaded, Not Downloaded and Unverified for present, missing and uncertain states. Styled Offline as a toggle button and grouped footer actions.

## 0.1.6.0

Redesigned C++ Setup with a compact platform summary, status badges and a labeled Build log. Distinguished System, Custom, Project and Cache locations. Used 12-hour download times, shortened messages and removed the duplicate restart notice.

## 0.1.5.1

Removed the window-wide scrollbar when expanding Tool paths and let the terminal resize instead.

## 0.1.5

Added recovery for early worker exits after clearing the SCons cache. Retried temporary file locks, isolated progress updates from installation and added worker diagnostics. Allowed one recovery from a verified wheel before compilation, excluding cancelled jobs.

## 0.1.4

Streamed worker, compiler and error output during execution. Appended ordered batches with automatic scrolling and retained the complete output log. Added a test for output arriving before the child process exits.

## 0.1.3

Added opening checks and individual rows for Python, the compiler, godot-cpp and SCons. Reported verification, download and unpacking states, elapsed time, source and download time alongside the terminal.

## 0.1.2

Fixed the oversized first opening with viewport-based limits, wrapped text and scrolling for small screens. Kept sizing consistent across repeated opens.

## 0.1.1

Fixed Windows error 206 on deep project paths. Shortened temporary extraction paths, stripped the godot-cpp archive wrapper and skipped its sample test project. Reused cached downloads and added a Windows path-depth regression test.

## 0.1

- Launched C++ Scripting for single-precision Godot 4.5+ on Windows and Linux x86-64. Added Project → Tools → Set Up C++…, a background Python worker, cancellation, job monitoring, logs and cache/source shortcuts.
- Detected Python and GCC, accepted custom paths and supplied portable Windows Python 3.12.10 and LLVM-MinGW 20250319 fallbacks. Added checksum-verified downloads, offline caching, godot-cpp 4.5 and SCons 4.9.1.
- Generated a standard `native_game` GDExtension with a CppHello node, `greet()`, trimmed bindings and incremental debug builds. Staged new projects and verified registration and method calls in a separate headless Godot process before publishing and rescanning.
- Preserved existing sources, scenes and the last working library on failure. Supported standalone use after removing the addon. Included worker and end-to-end build tests.
