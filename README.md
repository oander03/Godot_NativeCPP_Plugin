# NativeC++ for Godot

[Installation and usage](addons/native_cpp/README.md) · [Developer checks](addons/native_cpp/README.md#developer-checks)

The editor addon lives in [addons/native_cpp](addons/native_cpp). Godot loads `plugin.gd`, which connects the installer to the toolchain and manages background checks, builds, cancellation, and extension registration.

| File | Responsibility |
| --- | --- |
| `installer_view.gd` | Creates the dialog, renders dependency state, and emits user actions. |
| `installer_tooltip.gd` | Handles hover timing, sizing, and pointer tracking. |
| `toolchain.gd` | Resolves project selections, checks local installations, and determines build readiness. |
| `release_catalog.gd` | Combines bundled versions, cached releases, and upstream metadata. |
| `setup.py` | Runs in an isolated Python process to validate tools, install packages, compile, and verify the candidate library. |

Each worker invocation has its own directory. The editor reads numbered progress and terminal files, writes a `cancel` marker to request cancellation, and waits for `result`. The generated [native project](addons/native_cpp/templates/native_game) builds with SCons independently of the editor addon.
