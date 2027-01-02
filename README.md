# NativeC++ v0.2.0.0 for Godot

Select a node and choose **Attach Script → Language → C++** to create or reuse a native GDExtension class. The scene stores the new node type directly. Keep the compiled extension and its sources when you remove the editor addon.

[Installation and usage](addons/native_cpp/README.md) · [Developer checks](addons/native_cpp/README.md#developer-checks)

The editor addon lives in [addons/native_cpp](addons/native_cpp). Godot loads `plugin.gd`, which connects the installer to the toolchain and manages background checks, builds, cancellation, and extension registration.

| File | Responsibility |
| --- | --- |
| `attachment.gd` | Adds the C++ action, tracks the selected node through a build or restart and watches source changes when enabled. |
| `scene_buttons.gd` | Shows clickable C++ source buttons on native nodes in the Scene dock. |
| `node_conversion.gd` | Checks node compatibility and records the type change, references, connections and selection in editor undo history. |
| `installer_view.gd` | Creates the dialog, renders dependency state, and emits user actions. |
| `installer_tooltip.gd` | Handles hover timing, sizing, and pointer tracking. |
| `toolchain.gd` | Resolves project selections, checks local installations, and determines build readiness. |
| `release_catalog.gd` | Combines bundled versions, cached releases, and upstream metadata. |
| `setup.py` | Runs in an isolated Python process to validate tools, install packages, generate node classes, compile and verify the candidate library. |

Each worker invocation has its own directory. The editor reads numbered progress and terminal files, writes a `cancel` marker to request cancellation, and waits for `result`. The generated [native project](addons/native_cpp/templates/native_game) builds with SCons independently of the editor addon.
