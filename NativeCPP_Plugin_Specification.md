# Godot Native C++ Development Addon — Project Specification and AI Handoff

**Owner:** Owen Anderson  
**Document status:** Design brief with implementation notes in section 0.1. Later sections include proposed features.<br>
**Plugin name:** NativeC++<br>
**Last updated:** 2027-01-01<br>
**Target:** Official, unmodified Godot 4.x using standard GDExtension and official `godot-cpp` bindings.

## 0. Instructions for future AI collaborators

Read this entire document before proposing or implementing changes to this project. It captures the conversation's features, architecture alternatives, release milestones, trade-offs, and failure cases. Treat the latest explicit user requirement (vanilla compatibility and immediate handoff to developers without the addon) as the controlling design constraint. Do not assume that illustrative macros, APIs, editor behaviors, or version milestones already exist. Do not present untested ideas as proven Godot capabilities.

Use the following priority labels:

- **REQUIRED:** Core product direction or explicit user constraint.
- **PLANNED:** Discussed functionality to design and implement; not yet verified.
- **OPTIONAL:** Convenience or stretch idea; implement only if it preserves the core requirements.
- **ALTERNATIVE / DEFERRED:** Considered but not the preferred architecture.
- **VALIDATE:** A technical unknown that needs documentation/source verification and a prototype.

Before implementation, verify APIs against the exact selected Godot and godot-cpp versions. Consult primary documentation and headers for proposed engine integration, especially node replacement, GDExtension class registration/reload, export hooks, and editor APIs. Do not copy Jenova or Carbon source or assume their implementation details without checking their documentation and licenses. Preserve normal C++ semantics; an automation feature must not prevent ordinary development when the addon is missing. Keep this specification and a short decision log current.

### 0.1 Current state and evidence

The addon lives in `addons/native_cpp`. See [release history](NativeCPP_RELEASES.md) and [local test notes](addons/native_cpp/TESTING.md). Roadmap items outside the recorded implementation remain proposals.

#### v0.2.1.0 decisions

- Keep C++ inside the stock Attach Node Script window and show the selected base, class and output path. Build with the installed tools in a compact progress and log view.
- Reuse project-specific SCons objects across builds. New classes omit empty gameplay callbacks. Keep source edits independent of plugin updates.
- Expose C++ files in Godot's FileSystem dock and place the C++ source button immediately before the visibility button. Defer project-wide build on save to v0.3.0.0.

#### v0.2.0.0 decisions

- Add C++ to the stock Attach Script Language menu and a Tools command. A native class replaces a single editable built-in node. Its type in the scene is authoritative. The addon uses `native_game/classes.json` to locate generated sources. Neither the index nor the addon is required at runtime.
- Show a blue C++ source button in the Scene dock for known native classes. Ask Godot to reload the extension when a verified new class is missing from the current session.
- Generate ordinary headers, source and class registration in the starter project. Check the candidate in a separate Godot process before publishing. For a class that requires editor restart, remember the saved scene digest, node path, base and class. Ask for confirmation again after reopening.
- Use the editor's Change Type operation and retain the previous node in undo history. The internal method differs between [Godot 4.5](https://github.com/godotengine/godot/blob/4.5-stable/editor/docks/scene_tree_dock.cpp#L2912) and [Godot 4.8](https://github.com/godotengine/godot/blob/4.8-stable/editor/docks/scene_tree_dock.cpp#L3206). Refuse unknown signatures. Decline scripted, inherited, instanced, locked and other unsupported targets. Undo and detach leave source files in place.

## 1. Product vision and non-negotiables

**REQUIRED:** Build a regular Godot editor addon that substantially accelerates native C++ development and makes it feel closer to attaching and editing GDScript, while remaining standard Godot and standard C++ underneath.

A developer who does not have the addon must be able to open the project, inspect scenes, edit the complete C++ source, use their normal editor/compiler/debugger, rebuild the extension, run the project, and export the game without being forced to install the addon, its parser, its generated-code engine, or a dedicated scripting runtime. They still need the ordinary compiler, compatible godot-cpp SDK, build tools, and required platform dependencies, and must either build or have a compatible native binary available. They should not have to translate any code or learn a special language.

### 1.1 Invariants

1. Use the stock Godot engine. No mandatory engine fork or custom export templates.
2. All authoritative gameplay code must be ordinary, compilable C++ using official GDExtension/godot-cpp APIs. Use conventional `.cpp` and `.h`/`.hpp` files.
3. Ship/check in a normal build configuration (for example, SCons `SConstruct`), `.gdextension` descriptor, class registration source, headers, dependencies manifest or submodule configuration, and human-readable manual build instructions. Do not require an addon-specific code-generation step to compile a clean checkout.
4. The addon is a development accelerator, not a necessary part of the gameplay runtime. Compile to ordinary native libraries loaded by Godot. No external mandatory C++ scripting VM, interpreter, or custom Jenova-style runtime.
5. Standard/native code is the canonical source of truth; the simplified view is an optional editor projection or source-editing aid. A custom pseudo-C++ file (e.g. `.gcpp`) must not be the only source of truth. Do not silently create a separate dialect.
6. Provide full-source mode and a straightforward way to access/edit all headers, bindings, registration, and build files. Keep non-addon edits intact; no destructive regeneration.
7. Support the ordinary Godot Inspector, scene serialization, built-in nodes, mixed GDScript/C++ scenes, and normal game export on supported targets.
8. Favor conventional includes, typed function calls, standard C++ syntax, engine APIs, and compatibility with external editors, libraries, and existing GDExtension projects. Do not pretend everything in GDScript and C++ is literally interchangeable.
9. Preserve existing scene data. Any automated replacement of nodes must be transactional, undoable where feasible, and have a safe failure mode.
10. Native machine code is not an automatic guarantee of faster gameplay. Avoid unnecessary runtime glue, benchmark real workloads, and distinguish editor/build performance from execution performance.
11. The addon must be distributable as ordinary Godot project files via Asset Library/compatible public distribution or a manual Git/ZIP installation. The host editor plugin itself should not require the C++ toolchain before it can install/configure that toolchain.

### 1.2 Success scenario

A developer installs the addon, enables it, sets up a C++ toolchain with a button, selects a regular node, invokes Attach C++ Script/Convert to C++ Class, writes gameplay logic with optional convenience tooling, compiles, sees exported fields/signals in Godot, and runs or exports the game.

A second developer gets the same repository without the addon. They see conventional native classes and complete source, build them via documented normal commands, edit code in a standard IDE, and open/use the same scenes. If the project includes the optional addon directory, leaving it disabled or removing only editor tooling must not remove the game's runtime extension or any authoritative source.

## 2. Architecture and alternatives

### 2.1 Preferred baseline: generated standard GDExtension classes + editor node replacement

**REQUIRED / PLANNED**

- A GDScript `@tool` `EditorPlugin` manages UI, installation, node conversion, scaffolding, registration, build/export assistance, and optional simplified editing.
- Standard generated C++ native classes inherit the exact applicable Godot node base, such as `CharacterBody2D`, `Node2D`, `Camera2D`, `Node3D` or `Control`.
- A standard GDExtension contains game classes. Godot registers them through normal initialization code and loads via a `.gdextension` file. Native code runs in the engine process.
- Compile and register the class, then change the selected node into an instance of that class while transferring its scene state.
- This **simulates attachment through node conversion**, not a true script-instance attachment. A native `PlayerController : CharacterBody2D` is a different class/object from a plain CharacterBody2D with a GDScript resource attached.
- A new class may not be usable in the existing editor session until the extension is reloaded or the editor is restarted. Validate the exact Godot version and supported reload behavior before promising seamless conversion. See section 7.

### 2.2 Alternatives and why not to use as the default

| Design | Preserves exact existing node instance? | Final game integration | Assessment |
|---|---|---|---|
| Native class conversion | No, replaces parent node; existing children can be transferred | Standard native GDExtension | Preferred for minimal runtime dependencies and ordinary C++ |
| Native custom ScriptLanguageExtension / ScriptExtension backend | Potentially yes | Custom script-resource loading and native script-instance integration must ship | ALTERNATIVE: more natural actual attachment; much harder, risks departing from vanilla handoff |
| Generated GDScript bridge forwarding callbacks to a native object | Yes | GDScript bridge and native library | ALTERNATIVE: straightforward but extra dispatch/owner plumbing and changes the development model |
| Modified Godot engine | Depends | Custom engine binary/templates | Out of scope for the core project |

Native script-language implementation may involve `ScriptLanguageExtension`, `ScriptExtension`, native script-instance interfaces, resource loading/saving (`ResourceFormatLoader`, `ResourceFormatSaver`), lifecycle callbacks, signals/properties/method dispatch, serialization, editor integration, and export. It is not equivalent to a small GDScript editor plugin. It must not become mandatory unless Owen explicitly revises the vanilla requirement.

The bridge alternative could look like ordinary GDScript:

```gdscript
extends CharacterBody2D
var native = PlayerLogic.new()

func _ready():
    native.ready(self)

func _physics_process(delta):
    native.physics_process(self, delta)
```

It is not the preferred implementation.

### 2.3 Comparison with Jenova and Carbon

Jenova and Carbon were discussed as existing C++ scripting systems, inspiration and competitor/reference points. The desirable experience is integrated script creation, minimal boilerplate, accessible compiler installation, native compilation, exports/signals/callbacks, and good editor workflow. Their exact current syntax, compiler paths, licenses, hot-reload features, platform coverage, project status and runtime dependencies must be independently checked against their current documentation before citing them. Prior example snippets were illustrative.

The proposed addon differs primarily by keeping **authoritative standard GDExtension C++ code and a buildable project without the addon**. Do not build a custom scripting runtime or force a transpiler to be installed merely to rebuild/modify the game. Source scaffolding and refactoring are tools, not a proprietary source format.

## 3. Editor addon and user workflow

**PLANNED**

- Ordinary per-project Godot addon, discoverable in the editor's Asset Library if accepted under current publication requirements. Also installable manually as an addon folder, ZIP or Git checkout.
- Enable/disable via Project Settings → Plugins; use normal `EditorPlugin` entry/exit and clean up controls, filesystem watches, pending processes, and connections on disable.
- Add a C++ menu or toolbar and a dedicated C++ workspace/custom main-screen editor or dock using documented editor APIs; don't fork the existing editor.
- Context action for selected nodes: Attach C++ Script / Convert to C++ Class. Add an equivalent familiar button if supported through public APIs; use addon-specific action as fallback if the stock Attach Script popup cannot be safely extended.
- Choose class/script name, save location, inherited type (auto-detected from the selected node), and optional template. Support selecting an existing registered C++ class as well as creating a new one.
- Locate and edit native source for a selected custom node; display class/source association and status without changing how native scenes are serialized.
- Add compile/rebuild/clean actions, build-on-save preference, toolchain installation/setup screen, diagnostics panel, and open in external editor.
- Optional one-click generation of standard GDExtension project scaffolding for an existing project; detect and respect preexisting GDExtension extensions and build systems.
- Game development in the same Godot project, not a separate editor/application; normal Godot Inspector and scene tree remain authoritative.
- External VS Code integration: open project or source file, supply standard compile commands, compiler settings, build tasks, and debugger launch config as useful. Full C++ source must work in VS Code without any custom extension. Optional companion extension for simplified projection/features later.
- Godot's internal editor capability is limited for arbitrary language changes. A custom CodeEdit-based editor/workspace may be more feasible than trying to patch the stock GDScript editor. Validate the available public APIs.

### 3.1 Minimal plugin bootstrap

`addons/cpp_scripting/plugin.cfg`:

```ini
[plugin]
name="C++ Scripting"
description="Native C++ development tools for Godot"
author="Owen Anderson"
version="0.1"
script="plugin.gd"
```

`addons/cpp_scripting/plugin.gd`:

```gdscript
@tool
extends EditorPlugin

func _enter_tree():
    print("C++ plugin enabled")

func _exit_tree():
    print("C++ plugin disabled")
```

A toolbar button example uses `add_control_to_container(CONTAINER_TOOLBAR, button)` and removes the control on exit. Exact UI hookup must be checked for the chosen Godot version.

## 4. Source generation and standard C++ compatibility

### 4.1 Files and responsibilities

The user wanted *all setup in the header file*, with gameplay logic primarily in the source file. This is a useful default convention, not a new language or a restriction on how developers must organize their code.

| Standard file | Purpose |
|---|---|
| `player.h` | Necessary includes, namespace, class declaration, base class, GDCLASS, state/default values, node reference declarations, lifecycle and gameplay method declarations, generated setters/getters and bindings for the initial template |
| `player.cpp` | Ordinary method definitions and game behavior; includes its header; explicit class scope such as `Player::_ready()` in actual C++ |
| `register_types.h/.cpp` | GDExtension initialization/deinitialization and native class registration |
| `SConstruct` (or existing supported build system) | Normal build instructions, dependency and configuration selection |
| `*.gdextension` | Library paths and Godot entry point |
| `README.md`, lock/manifest, SDK/submodule instructions | Build and handoff instructions, supported toolchain and versions |

Header setup should include type-safe functions, properties, object/resource references, method signatures, signal definitions, and clear access modifiers. Keep optional inline binding code in headers only if it compiles correctly and is maintainable. Out-of-line bindings in .cpp are also vanilla and may reduce rebuilds/dependency coupling. Preserve whatever organization the user chooses after scaffolding.

C++ requires declarations before use, uses namespaces and class scopes, permits multiple classes per file, and cannot treat an arbitrary .cpp as an implicit class without either a projected view or code transformation. The addon must not hide this fact from a developer opening the file normally.

### 4.2 Simplified vs full source editing

**PLANNED / VALIDATE:** Provide optional simplified view to hide predictable boilerplate while keeping full C++ as the source of truth.

Examples of convenience:
- Hide automatic includes or class boilerplate, optionally collapse generated header sections.
- Visually suppress `Player::` before method names in the simplified view.
- Quick actions to create `_ready()`, `_process(double delta)`, `_physics_process(double delta)`, export fields, signal declarations, getters/setters, methods and node references.
- Automatic includes/declarations and binding generation.
- Toggle Simplified / Full C++ with equivalent behavior and visible generated edits.
- Optionally use a standard C++ inline-class editing style for users who prefer no `Class::` prefix without a projection; ordinary inline class definitions are valid. Separate files remain the default requested layout.

Previously discussed designs:
1. Hide boilerplate visually in real C++ and restore/maintain it while editing.
2. Separate simplified source (e.g. `.gcpp`) transpiled into .h/.cpp.
3. Toggleable simplified/full view.

**Decision from latest constraint:** Prefer 1/3 with real source on disk. Design 2 may be an optional import experiment only if it creates complete ordinary editable code, with no ongoing transpilation requirement. Never have two competing authoritative source trees. Full mode must be an actual editor for the canonical source (not a read-only preview that the rest of the workflow later overwrites). The implementation can start with code folding, templates, snippets, and refactoring commands before attempting a sophisticated reversible projection.

Source mapping needs to support selections, cursor positions, autocomplete, diagnostics, breakpoints, find/replace, undo/redo, rename, and comments. Use a robust parser/AST or compiler tooling (e.g. Clang) for edits where practical rather than blindly deleting tokens/string replacing. On unsupported code, use full mode without data loss. If a second editor modifies the same files, detect disk changes, reload or show conflict, and never discard either side silently.

### 4.3 Hypothetical sugar and its vanilla equivalent

These were proposed design examples, not standard godot-cpp macros. They should be optional editor actions, snippets or projected UI labels which *emit standard code*. If a convenience macro is ever offered, it must be a fully included, transparent ordinary C++ header requiring no generator/runtime to build, and must not become mandatory for existing projects or canonical gameplay source. Prefer direct vanilla expansion.

| Convenience concept | Standard code the addon should generate |
|---|---|
| `EXPORT(float, speed, 250.0f)` | Member declaration, default value, setter/getter, ClassDB bindings, ADD_PROPERTY |
| `ONREADY(AnimatedSprite2D, sprite, "Sprite")` | Member pointer initialized to nullptr; typed get_node lookup early in _ready |
| `SIGNAL(health_changed, int, health)` | ADD_SIGNAL with MethodInfo/PropertyInfo; normal emit_signal |
| `SIGNAL(player_died)` | No-argument signal registration |
| `BIND_METHOD(take_damage, amount)` | ClassDB::bind_method(D_METHOD(...), &Class::method) |
| `SAFE_ONREADY(Enemy, enemy, "../Enemy")` | Optional native ObjectID-based lifetime-safe lookup; see section 6 |
| Implicit class and overridden callback | Normal class declaration, GDCLASS, method declaration with override, scoped definition |
| `print("...")` in simplified examples | Standard UtilityFunctions::print or normal C++ helper, no unknown runtime |

### 4.4 Example: full conventional source a non-addon user can read

The addon scaffolds a class, inserts property bindings and on-ready reference code; the output is explanatory, not compile-tested here. Real generated code must match the version-specific godot-cpp headers and be compiled by tests.

`player.h`:

```cpp
#pragma once
#include <godot_cpp/classes/character_body2d.hpp>
#include <godot_cpp/classes/animated_sprite2d.hpp>
#include <godot_cpp/core/class_db.hpp>

namespace godot {

class Player : public CharacterBody2D {
    GDCLASS(Player, CharacterBody2D)

private:
    double speed = 250.0;
    int max_health = 100;
    int health = 100;
    AnimatedSprite2D *sprite = nullptr;

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("set_speed", "value"), &Player::set_speed);
        ClassDB::bind_method(D_METHOD("get_speed"), &Player::get_speed);
        ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "speed"), "set_speed", "get_speed");

        ClassDB::bind_method(D_METHOD("set_max_health", "value"), &Player::set_max_health);
        ClassDB::bind_method(D_METHOD("get_max_health"), &Player::get_max_health);
        ADD_PROPERTY(PropertyInfo(Variant::INT, "max_health"), "set_max_health", "get_max_health");

        ClassDB::bind_method(D_METHOD("take_damage", "amount"), &Player::take_damage);
        ADD_SIGNAL(MethodInfo("health_changed", PropertyInfo(Variant::INT, "health")));
        ADD_SIGNAL(MethodInfo("player_died"));
    }

public:
    void _ready() override;
    void _physics_process(double delta) override;
    void take_damage(int amount);

    void set_speed(double value) { speed = value; }
    double get_speed() const { return speed; }
    void set_max_health(int value) { max_health = value; }
    int get_max_health() const { return max_health; }
};

} // namespace godot
```

`player.cpp`:

```cpp
#include "player.h"
#include <godot_cpp/classes/input.hpp>
#include <godot_cpp/core/math.hpp>

using namespace godot;

void Player::_ready() {
    sprite = get_node<AnimatedSprite2D>("Sprite");
    health = max_health;
    if (sprite) {
        sprite->play("idle");
    }
}

void Player::_physics_process(double delta) {
    Vector2 v = get_velocity();
    v.x = Input::get_singleton()->get_axis("left", "right") * speed;
    set_velocity(v);
    move_and_slide();
}

void Player::take_damage(int amount) {
    if (amount <= 0 || health <= 0) return;
    health = Math::max(0, health - amount);
    emit_signal("health_changed", health);
    if (health == 0) {
        emit_signal("player_died");
        queue_free();
    }
}
```

A simplified view could show just the methods with class qualifiers visually omitted; save must update precisely these real declarations/definitions. This actor's references presume Sprite is a stable child during gameplay. A dynamic or removable node needs the lifetime considerations below. Class registration, build setup and input/animation setup remain necessary.

### 4.5 Generation/refactoring edge cases

- Class names derived from nodes/files: sanitize valid identifiers, avoid reserved names, engine class names and collisions. Keep stable class IDs/names across node renames. File rename is not automatically a class rename; class renames require deliberate migration of .tscn type tags, references and registrations.
- Support nested folders, path separators, case-sensitive systems, Unicode/spaces in file paths, existing files, symlinks where supported and read-only/version-controlled files. No overwriting unrelated code.
- Track only explicitly managed scaffolding or generated regions; detect edits and avoid replacing user-authored bodies, comments, manually added fields, includes, namespaces, templates, overloaded methods or custom base classes.
- Handle declarations/definitions, forward declarations, include cycles, pointer/reference vs value types, overloads, static/const methods, defaults, templates, operators, access control, and conditional compilation appropriately. Unsupported transformations must refuse safely or open full source.
- Use deterministic formatting/output; atomic writes and coherent updates of source, headers and registration; no duplicate method or property names. Preserve compile-time diagnostics and line mappings.
- Allow manual native classes and code to coexist with managed ones. Ordinary native helper classes need not be registered with Godot; bind only those methods/properties/signals intended for Godot access.
- Apply typed engine-compatible Variant conversion for Inspector properties/method bindings. Not every C++ type or template is reflectable; keep non-reflectable code native and diagnose unsupported export types. Support resource hints, ranges, categories, enums and typed resource/node references as follow-ups.
- Distinguish an exported member (persistent Inspector property) from transient local state. Setters/getters must maintain validation and notifications. Default values must be serialized consistently.
- Distinguish virtual lifecycle callbacks from explicitly bound callable methods. Do not blindly bind every helper; native C++ calls need no ClassDB reflection binding when invoked directly.
- Don't infer dangerous ownership or lifetime semantics from C++ code. Warn where unsupported; never rewrite raw pointers into hidden wrappers silently.

## 5. Node conversion: attach/detach semantics and scene integrity

**REQUIRED / highest-risk feature.** Owen prefers the familiar attach workflow with automatic native-class conversion rather than a new scripting runtime. Preserve children, properties, signals, groups, node paths, animation tracks, and provide detach/reversal.

### 5.1 Workflow

1. Select a scene node; inspect its exact current class, scene ownership, existing script, scene inheritance, and editability.
2. Ask for a unique class/file name or select an existing compatible native class. Determine intended base and generate compatible vanilla source and registration if needed.
3. Build; ensure class is registered and instantiable in the current Godot session. If first-time registration needs a restart, persist the pending operation and resume only after verifying the original scene/node still matches.
4. Preflight replacement and create a complete scene-state snapshot. Identify references needing remapping or unsupported cases; warn or refuse before modifying the scene.
5. Instantiate new native node through ClassDB, copy compatible properties/state, preserve stable tree position/name, transfer children, remap references and signals, restore ownership/groups, and update editor selection.
6. Register undo/redo using the supported editor undo manager and implement rollback for any failure. Mark scene modified and verify it can be saved/reopened.
7. Keep source/build changes independent of scene changes. On compile failure, old node and old working native binaries remain intact. On conversion failure, retain existing scene and offer explicit cleanup of unused generated files.
8. Attach an existing generated class to another compatible node; multiple instances of the same class have independent member state and appropriate Inspector overrides.
9. Detach/convert back to the original built-in base or prior supported native type. Preserve children, path, inherited properties, references and historic script attachment if applicable. Decide how to retain or discard C++-specific Inspector data; warn about loss, never silently destroy user files. No automatic deleting source/class when other nodes or scenes use it.

A tiny feasibility prototype may use:

```gdscript
func replace_node(old_node: Node, native_class: StringName):
    var replacement = ClassDB.instantiate(native_class)
    if not replacement is Node:
        return
    replacement.name = old_node.name
    old_node.replace_by(replacement, true)
    # Handle ownership, properties, references, scene selection,
    # undo/redo and signals BEFORE disposing old_node.
```

This is a deliberately incomplete illustration, not a production transaction. Verify exact `Node.replace_by()` semantics for the target Godot release. It transfers children and can keep group membership; it does not automatically guarantee all other state. Do not queue_free old_node until undo/lifetime strategy is resolved. Prefer an explicit snapshot/restore or editor undo operation with retained references as appropriate. Handle scene-root conversion via supported editor APIs; a scene root is not an ordinary child replacement.

### 5.2 Parent/child ordering requirement

Before:
```text
Player (CharacterBody2D)
├── Weapon (Node2D)
│   └── Sprite (Sprite2D)
├── Camera (Camera2D)
└── CollisionShape2D
```

Attach WeaponController first, CameraController next, PlayerController last:
```text
Player (PlayerController : CharacterBody2D)
├── Weapon (WeaponController : Node2D)
│   └── Sprite (Sprite2D)
├── Camera (CameraController : Camera2D)
└── CollisionShape2D
```

Transferring the existing children must preserve their identity and native behavior (not recreate/recompile them as part of the tree operation); a global extension rebuild/reload is a separate concern. Parent-first and child-first must produce equivalent valid scenes. Support grandchildren, deeper nesting, siblings, multiple instances, mixing GDScript and C++, detaching either parent or child, and duplicated/instantiated scenes. Cached pointers or references to the *replaced* parent are not automatically preserved.

### 5.3 Preservation checklist and hard edge cases

| Category | Requirement / mitigation |
|---|---|
| Structural identity | Preserve name, sibling order, parent, children (including internal children where applicable), stable NodePaths and scene root; replace only the selected object. Node ObjectID changes. |
| Node state | Copy stored compatible base properties using documented property metadata; type check, preserve resources, transforms/scale, visibility, z/layers, physics body settings, process mode, metadata and unique-name-in-owner state. Avoid copying read-only/transient/engine-internal fields indiscriminately. |
| Owner / serialization | Restore correct scene ownership for transferred descendants and new node; verify PackedScene save/reopen, root ownership, external subscene editability, inherited scene overrides, relative/global transforms and editor instance metadata. |
| Groups | Preserve persistent vs nonpersistent membership as applicable; don't assume replace_by's keep_groups handles all serialization details. |
| Signals | Snapshot persistent incoming and outgoing connections including target, method, binds/flags where supported, remap valid target refs, avoid duplicates and do not pretend an absent method exists. Dynamic runtime signals may not be represented in saved scenes. |
| Node references | Remap exported direct Node/Object references, arrays/dictionaries or other supported stored reference fields that point to old node; scene-file NodePaths may remain valid when name/path are preserved. No universal ability to find all raw C++ pointers or runtime references. |
| Animations | Preserve animation tracks and paths (including property paths and method calls); same path/name usually helps, but validate track targets, skeleton/bone paths, property type/name, new method bindings, animation root nodes and externally stored/shared resources. |
| Scripts | Existing GDScript, C# or custom native behavior must not silently disappear. Provide supported migration/explicit confirmation or refuse; store prior script for detach when safe. Native class inheritance does not mean arbitrary script logic is translated. |
| Lifecycle | Reparenting can trigger tree notifications, enter/exit/ready depending on engine state; guard editor tools from executing unintended gameplay. Ensure no duplicate setup or signal connections. |
| Undo/redo | Group all scene edits into a coherent undoable transaction. Reversibility includes remapping snapshots and keeping old instances valid long enough or recreating them safely. Compilation/history of external files cannot be assumed atomic with scene undo; document exact scope. |
| Complicated scenes | Test scenes inherited/instanced from other scenes, multiple selected nodes, root nodes, locked/noneditable/read-only/foreign owners, autoload nodes, nodes with internal engine-managed children, instanced scene overrides and unique names. Initially decline unsupported operations with explanation. |
| Active gameplay | Default conversion is an editor operation before running; avoid changing live, potentially multithreaded game objects. Editor and game may have separate processes. No assumption that live ObjectIDs, references or runtime state can be preserved across hot reload. |
| Failure and recovery | Before converting, save/backup or preserve working in-memory scene; if build, class registration, property assignment, owner restore or remapping fails, roll back or leave old state untouched. Ensure no unresolved custom class type is saved. |
| Class hierarchy | Native class must derive from a compatible Godot base. Replacing a native subclass with a built-in base loses subclass-only properties/methods; warn and retain source. Attaching a second behavior is not equivalent to multiple scripts on one node. |

Avoid claiming perfect preservation of all references across arbitrary scenes. Initially scope the conversion feature to ordinary editable nodes in a local scene, then expand based on explicit tests. Preserve scene references even when addon is disabled.

## 6. Inter-script communication, node references, and C++ safety

**PLANNED**: Make multiple native classes easy to use together through generated standard headers, typed pointers, normal method declarations and automatic include suggestions with compile-time checking.

### 6.1 Typed direct calls

In GDScript, class_name Enemy enables a typed reference. In standard C++, the generated enemy.h exposes the normal class and method declarations. Include it and call the native method directly.

```cpp
#include "enemy.h"

void Player::attack(Enemy *target) {
    if (target != nullptr) {
        target->take_damage(20);
    }
}
```

Example lookup on the selected actor:
```cpp
Enemy *enemy = get_node<Enemy>("../Enemy");
attack(enemy);
```

The pointer references an existing native Enemy instance, not a copy, not a dynamically cast GDScript script. Enemy must actually be the registered C++ type (or a compatible subclass). With files/namespaces correctly configured, direct calls enable normal autocomplete, static argument checking, typo detection and possible compiler inlining. They avoid dynamic method lookup/Variant conversion for this native call. The overhead difference is measurable in some hot loops, not necessarily noticeable for an occasional attack.

Other-language interoperability remains standard: bind callable methods via ClassDB as needed; use ordinary Godot `call("take_damage", 20)`, signals, groups, scene interfaces, or other engine mechanisms when only the generic Node type is known or crossing from GDScript/C#. No claim that a direct C++ call is faster than every other alternative or works for arbitrary dynamically attached script methods.

Maintain a class index that maps a native class to its actual header path and namespace. Suggest/insert normal `#include "enemy.h"` when an unambiguous type is referenced, or use forward declarations when legal. No magical hidden imports in canonical files. Ambiguities, missing headers, circular dependencies and user-defined overloads should produce diagnostics, not guesswork.

### 6.2 ONREADY / typed child lookup

GDScript:
```gdscript
@onready var sprite: AnimatedSprite2D = $Sprite
```

Ordinary C++:
```cpp
// Member in player.h
AnimatedSprite2D *sprite = nullptr;

// Inside Player::_ready(), before gameplay begins
sprite = get_node<AnimatedSprite2D>("Sprite");
if (sprite) {
    sprite->play("idle");
}
```

Optional convenience action inserts declaration plus lookup at the start of _ready(), before code depending on it; it does not instantiate a sprite. Resolving a child after it exists avoids attempting node access in a raw C++ constructor and avoids repeated tree searches. Caching has no special speed advantage over equivalent manually written C++. Handle missing/wrong node type, renamed path, reparenting, duplicate names, dynamic child removal/replacement and tool-editor execution. Where missing nodes are expected, use the appropriate non-error lookup API. Warn about null and never dereference an unchecked missing reference.

For a node that is removed/replaced later, a cached pointer may become invalid. Godot-owned Nodes are not owned by a plain C++ pointer. Match lifetime strategy to object type; Ref<T> is for suitable RefCounted types/resources, not a universal safe Node pointer.

### 6.3 Deletion, null and safe references

If a raw pointer is valid when created, deleting its node with queue_free() does **not** automatically set it to nullptr. Godot queues deletion until its appropriate deferred cleanup; before actual free, an object may still be reachable and marked for deletion. After free, the raw pointer is dangling. Merely checking pointer != nullptr is insufficient and dereferencing it can crash/corrupt state. Missing/wrong-type initial lookup is a different case: it can return null.

Use a standard ObjectID/instance lookup approach for targets with uncertain lifetime. The exact godot-cpp include/API to retrieve by ObjectID depends on the supported version and must be verified; do not assume engine-internal ObjectDB APIs are exposed identically. Concept:
```cpp
// Save instance id while the target is alive.
// On each use, resolve id through the supported GDExtension instance lookup API,
// cast the resulting Object to Enemy*, check non-null,
// optionally check !is_queued_for_deletion(), then call take_damage().
```

An optional `SafeRef<T>` or SAFE_ONREADY quick action was discussed. Prefer generating ordinary ID-based code or a transparent small standard-C++ helper with source checked in, no external runtime. It must genuinely return/check null for destroyed objects, not mask a dangling pointer; resolve once per use, handle casts and queued deletion, document thread restrictions and do not assume it prevents all race/reentrancy conditions. Use raw pointers for stable owned scene structure when lifetime can be guaranteed, and safe IDs for frequently removed enemies, projectiles and destructible objects.

## 7. Installation, build system, dependencies, reload and export

### 7.1 Package installer

**PLANNED**: Provide a one-click C++ Environment Setup similar in convenience to Jenova.

- Detect Godot version, OS, CPU architecture, build target, and existing compatible C++ toolchain. Allow selecting existing installations and a custom SDK location; do not reinstall a working setup unnecessarily.
- Windows-first recommendation was portable LLVM-MinGW/Clang, with MSVC/Windows SDK as a supported later option. Other platforms/toolchains require compatible target SDKs and explicit testing. Do not assume a Windows compiler can target all platforms.
- Download/configure compatible compiler + linker + SDK/standard library; official godot-cpp source/headers/API metadata and optionally prebuilt static libraries; Python and SCons (if needed by selected normal build system); optional clangd, LLDB/GDB and Git.
- Keep dependencies in a shared per-user portable cache, with a versioned config/manifest and per-project selection. Prefer no PATH modifications or admin rights where feasible; no hard dependency on Visual Studio. Allow cache cleanup, update, repair, reinstall, offline provisioning and version pinning.
- Download from trusted official sources/verified releases; pin checksums, verify downloads and licenses, check architecture/format before extraction, prevent path traversal and symlink escapes, avoid arbitrary installers without consent, handle redirects/HTTP failures/cancellation, offline mode, corrupted or interrupted downloads, permission/disk-space issues.
- Report progress and errors using Godot UI. Don't block editor during network or lengthy compilation. Manage output, subprocess lifetime and cancellation; launch processes with argument arrays instead of shell concatenation and safely quote paths.
- Native binaries execute in the editor process, so do not automatically build and load untrusted projects or downloaded native code without user awareness. Use least privilege and standard tooling.
- Precompiled godot-cpp SDK is optional acceleration. SDK ABI must match Godot API level, platform, architecture, debug/release/editor target, compiler/toolchain version, C++ runtime and precision/build options. Version cache key accordingly. If no compatible binary exists, compile bindings from source. Portability also requires source build fallback.

GDScript bootstrap APIs discussed: HTTPRequest, ZIPReader, FileAccess, DirAccess, OS.execute / OS.create_process, Engine.get_version_info, EditorPlugin. A production package manager must handle all error statuses, verification and extraction; don't assume all upstream distributions use Zip or that a Python embeddable package already has pip.

### 7.2 Ordinary build pipeline

- Generate a normal `SConstruct` and registration/entry point files for new projects. For an existing project, integrate with its standard build without replacing custom flags or unrelated libraries. Consider CMake etc. later if useful; no unnecessary tool lock-in.
- Use standard godot-cpp build flow and the detected compatible compiler/linker, with manually reproducible command examples for each supported host/target. Save dependency version information, including exact Godot API compatibility and build configuration. Do not require absolute machine-specific compiler paths checked into project.
- Automatic registration for each explicitly registered class at the correct initialization level. Avoid duplicated names or entry points; dependency and class inheritance order matter. Maintain registration as conventional readable code.
- Manual Compile, Build, Rebuild, Clean and optional Compile on Save. Debounce repeated saves; maintain dependency graph so changing one .cpp does not unnecessarily recompile the entire project/SDK. Header changes may recompile all dependents.
- Use standard incremental builds, parallelization where appropriate, prebuilt SDK cache and optional ccache/sccache if supported; benchmark, do not promise compilation-time numbers.
- Generate `compile_commands.json` or equivalent compile configuration for clangd; update IDE flags after SDK/project config changes. Parse errors and show original canonical filename, line, column, compiler message and link to source. Simplified view maps diagnostics to displayed locations.
- Preserve last-known-good library on syntax errors, linking failures, failed registration or cancelled builds. Stage and validate new artifacts; avoid overwriting a loaded/locked DLL. Coordinate build/reload/export to avoid stale binaries and partial writes. Never claim new code is running if Godot has old library loaded.
- Support both editor/game build and export targets, debug/release as required. Offer controlled standard toolchain overrides. No nonstandard proprietary build cache required to compile a checkout.

### 7.3 Reload behavior

**VALIDATE early; OPTIONAL advanced hot reload.** Distinguish:
1. GDScript addon reload (disable/enable or editor restart).
2. Recompile a native library; build may succeed but current editor/game may still load old library.
3. Editor GDExtension reload and recognizing a newly registered class or altered schema.
4. Reload while running a game and preserving live game state (much more difficult; not a guaranteed feature).

GDExtension reloadability is version/platform/configuration dependent; editor hooks or DLL locking can impose restarts. Validate against the actual engine/godot-cpp version. Expose whether a restart is needed. Do not promise seamless hot reload of new classes, class layout changes, changed inheritance, removed fields or outstanding native pointers. Stop the game or restart editor if unsafe. Persist pending node conversion only if its original target still exists and scene has not changed. Keep disk scene data and working library intact through failure. Advanced hot reload with safe state migration is stretch work only, not a reason to add a mandatory runtime.

### 7.4 Export and shipping

- Final project is standard Godot with `.gdextension` descriptor and platform libraries, not an addon-specific game format. Examples: .dll (Windows), .so (Linux), .dylib/framework (macOS). Additional targets such as Android/iOS/Web require separately validated native GDExtension support, toolchains, ABI/export restrictions and packaging; do not promise all Godot targets.
- Provide optional editor build hook / export plugin to validate target libraries and build when requested; manual export must function through normal Godot and documented commands, not require the addon hook.
- Package platform-native compiled code, compatible Godot engine/export template and any genuinely required dynamic dependencies or project assets. End players do not need compiler, Python, SCons, headers, installer, clangd, plugin UI, generator or external custom scripting runtime.
- License notices and platform-specific redistributables, dependencies, symbols/signing/notarization as applicable. Avoid shipping development SDK, source caches or editor-only addon files unintentionally. Test game export with addon disabled/removed and on a clean system, and test handoff from clean source checkout separately.
- Export plugins must not strip the gameplay extension; keep runtime `.gdextension` and binaries outside the optional editor-only addon directory or otherwise clearly separate their installation requirements.
- No promise that native libraries exist for unsupported targets; diagnostics should tell developer precisely which target/configuration needs building.

## 8. Developer experience, performance and debugging

**PLANNED / OPTIONAL by milestone**

- Optional built-in code editor with C++ syntax highlighting, indentation, code folding, find/replace, code completion, symbol navigation, diagnostics, quick fixes, header/source navigation, snippets, refactoring and source maps for projected view.
- Integrate clangd or another standard C++ language server with real project flags; VS Code without addon uses its normal C++ tooling. Companion VS Code extension may offer simplified/full source view and Godot-specific actions, but cannot be a source/build dependency.
- Use normal debugger tooling (GDB/LLDB or MSVC debugger where applicable); set breakpoints and step into native source using debug symbols, configure correct process (editor or running game), show errors. Map projected-source breakpoints/stack traces to actual source. Godot's own GDScript debugger does not automatically become a native C++ debugger.
- Native code can directly call typed engine APIs, use standard libraries (std::vector, etc.), templates, classes, thread and memory tools where appropriate, and interoperate with other languages via bindings. Explain Godot's thread/lifetime rules; not all C++ constructs can be reflected.
- Performance goal: same ordinary native code as hand-written GDExtension, no mandatory custom dispatch layer. Code generation itself runs at development time. Cached node refs avoid repeat lookups; typed native calls skip dynamic lookup overhead; signal/engine calls still have normal engine costs. Heavy algorithms can benefit from C++, but most workloads depend on the actual bottleneck.
- Compilation time improvements: prebuilt SDK and correct incremental dependencies; not a claim that runtime libraries inherently make code compile faster. Native code still compiles/links, and many header changes invalidate dependents. Compare clean build, incremental .cpp change, header change, installation time, run-time performance, memory and editor responsiveness against vanilla control projects.
- C++ memory safety, dangling pointers, object ownership, reentrant callbacks, threading, ABI and native crash risk remain inherent; addon should make pitfalls visible, not disguise them. Native crashes can take down editor; keep backups/version control and use test projects.

## 9. Example game mechanics and feature coverage

The initial side-by-side GDScript/GDExtension example was a 2D player controller. These are **acceptance fixture mechanics**, not features the addon should hard-code into the engine. Include demo scene(s) proving that normal gameplay code can use all these without extra runtime layers:

- Input actions, movement, acceleration/deceleration, movement vector math, gravity, jump, floor checks and move_and_slide.
- Sprint, stamina consumption/regeneration, dash impulse/cooldown (distinguish impulse from sustained dash), timers, invincibility windows.
- Facing state, AnimatedSprite2D animation selection and flipping.
- Exported scalar fields (speed, acceleration, jump force, gravity, maximum health), defaults, resource field (PackedScene); Inspector changes persist.
- Health, heal, damage, health_changed and player_died signals, queue_free and destroyed-target handling.
- ONREADY/typed node references (sprite, hitbox Area2D, camera, weapon), body_entered signal connection, get_overlapping_bodies, enemies group, dynamic vs direct damage method calls.
- Instantiate PackedScene projectile, parent it, position it globally; handle type mismatch/missing scene. The original example only demonstrates spawning, not full projectile behavior.
- Position and rotation updates, audio playback, random damage via normal utility/RandomNumberGenerator APIs, TypedArray and Dictionary vs std::vector/map-like containers, enums/state machines and C++ switch.
- Tween creation, timer callbacks, signals and asynchronous flows. GDScript await is not automatically available in standard C++ GDExtension. Demonstrate normal signal/callback or timer-driven code; an optional coroutine helper would require careful design and must not become a mandatory addon-specific runtime.
- Direct communication between Player, Enemy, WeaponController and CameraController, header includes, native method calls and mixed-language signals.
- Test both 2D and 3D/custom node bases; respect engine API and type differences. No requirement to translate arbitrary GDScript mechanically. A GDScript-to-C++ conversion assistant was not established as a product requirement; the earlier comparison was educational. Ordinary C++ scripts still require correct game/input/scene setup.

## 10. Suggested project layout

Name paths flexibly to fit an existing project's convention. Keep game source/extension outside optional editor tools, so removing the addon is not destructive.

```text
MyGame/
├── project.godot
├── addons/
│   └── cpp_scripting/              # Optional development-only addon
│       ├── plugin.cfg
│       ├── plugin.gd
│       ├── installer/
│       │   ├── package_manager.gd
│       │   └── dependency_manager.gd
│       ├── editor/
│       │   ├── cpp_editor.gd
│       │   ├── script_creator.gd
│       │   └── settings.gd
│       ├── compiler/
│       │   ├── build_manager.gd
│       │   └── code_generator.gd
│       ├── templates/
│       │   ├── header_template.txt
│       │   ├── source_template.txt
│       │   └── registration_template.txt
│       └── native/                 # Optional editor-only integration, if needed
├── native_game/
│   ├── SConstruct
│   ├── README.md
│   ├── dependency manifest / godot-cpp submodule
│   ├── src/
│   │   ├── player.h
│   │   ├── player.cpp
│   │   ├── enemy.h
│   │   ├── enemy.cpp
│   │   ├── register_types.h
│   │   └── register_types.cpp
│   ├── game.gdextension
│   └── bin/                        # Platform outputs, optional git tracking
├── scenes/
└── README.md
```

Earlier layouts placed all native assets under addons. Latest requirement favors separating any game dependency from optional editor tooling. The compiler/SDK cache belongs outside the scene assets where feasible; never hardcode machine-local paths in source or shared build instructions. Use GDScript to implement bootstrap/UI/installer/build automation, optionally Python or C++ for robust source analysis, and C++ for gameplay/native integration. The editor-only native helper, if any, is not the game runtime.

## 11. Roadmap (all previously discussed versions)

This is the original proposed milestone sequence with acceptance gates updated to reflect the **latest vanilla-only requirement**. Names and scope are proposals, not dates, funded commitments or completed releases.

| Version | Previously discussed theme | Scope and concrete completion gate |
|---|---|---|
| v0.1.0.0 | Automatic C++ setup | Basic Godot addon; detect/install portable toolchain and godot-cpp; generate a conventional GDExtension skeleton; compile and load one minimal native node; a non-addon developer can run the documented build. |
| v0.2.0.0 | Godot editor integration | File/node association, attach/convert action, automatic node replacement, detach/reversal, Inspector support, scene preservation and safe error reporting. Test parent-first/child-first and undo/redo. Support explicit restart if registration reload requires one. |
| v0.2.1.0 | Native attachment workflow | Inline C++ fields, compact build output, cached objects, source browsing and Scene dock button placement. |
| v0.3.0.0 | Automatic code generation | Add a project-wide Build on Save toggle for C++ source and header changes. Combine rapid saves, finish pending builds before running from the Godot editor, and report failures. Add standard header/source and class-registration scaffolding, build configs, default values, lifecycle callbacks, property/method/signal bindings, C++ includes and IDE build configuration. Generated code compiles without plugin and preserves manual edits. Prototype node replacement feasibility now rather than waiting. |
| v0.4.0.0 | Simplified C++ scripting | Add boilerplate folding / Simplified and Full C++ views or quick actions, EXPORT/ONREADY/SIGNAL/BIND_METHOD concepts expanded into canonical source, remove visual Class:: boilerplate where reliable, automatic include help, typed cross-script sample. No proprietary dialect requirement. |
| v0.5.0.0 | Developer experience | Autocomplete, clangd/compile commands, diagnostics/source mappings, native debugging, VS Code integration, optional safe-ref helpers, improved build/reload recovery; optional companion extension. |
| v1.0.0.0 | Production release | Reliable supported-platform packaging/export, documented compatibility matrix, robust conversion and failure handling, repeatable build from clean checkout without addon, clean exported game runs without addon/runtime, regression tests and publication docs. |

No separate v0.6.0.0–v0.9.0.0 definitions were established in the discussion. If needed, use intermediary versions with new explicit decisions, not invented historical milestones.

### 11.1 Earlier more granular 11-phase implementation order

The following sequence was also discussed, before mapping phases to version numbers:
1. Basic Godot addon.
2. Automatic C++ environment installation.
3. Generate standard GDExtension projects.
4. Create C++ scripts/classes from the editor.
5. Automatic header generation.
6. Simplified C++ syntax/editor presentation.
7. Project-wide compilation on save (v0.3.0.0).
8. Autocomplete and error highlighting.
9. Script attachment to existing nodes (preferred implementation: automatic conversion; true attachment deferred).
10. Hot reloading.
11. VS Code companion extension.

Risk mitigation adjustment: prototype native-class detection/reload and node replacement in v0.1/v0.2, before investing heavily in the editor front end. Hot reload and companion extension remain stretch/advanced functionality; restart-required fallback is acceptable until verified.

## 12. Testing and acceptance criteria

Testing can be done locally without publishing: create a normal Godot test project; locally enable the addon, edit in VS Code or Godot, disable/re-enable as appropriate, and restart when necessary. Compile native changes with ordinary tooling. Copy addon into another clean project or distribute a ZIP to testers. Use Git to preserve test scenes and recover from native editor crashes. GUT/GdUnit4 and headless Godot may be appropriate for automated scene tests, with C++ unit and integration tests plus CI.

### 12.1 Test matrix

- [ ] Enable/disable clean addon; no duplicate controls, stale processes or watches.
- [ ] Clean install with no compiler; already installed compatible compiler; wrong version/architecture; offline install; failed/cancelled download; checksum failure; low disk/permission issue; repair/reinstall.
- [ ] Build minimal native node against pinned Godot version; compile and link debug/release; detect mismatched SDK; successful manual CLI build without addon; clean/incremental build and compiler errors.
- [ ] Export numeric, string, enum, vector, resource/node fields where supported; setter/getter and Inspector round trip; signal registration and persistent signal connections.
- [ ] Create C++ script/class from empty file/node and from existing project configuration; no file overwrites; duplicate class names; manual edits to headers/source/registration survive; unsupported syntax fallback; deterministic source generation.
- [ ] Compare full and simplified editing, change files externally in VS Code, detect conflicts, save/reopen, source maps, diagnostics and debugger breakpoints.
- [ ] Replace a single node; children/grandchildren unchanged; replacement has correct base and custom class; stable scene path and sibling position.
- [ ] Preserve Inspector fields/resources, groups, owner, reference properties, signals (in/out), animation tracks, NodePaths and links to/from other nodes.
- [ ] Parent after child; child after parent; sibling conversions; detach parent/child; attach existing native class; preserve mixed-language nodes; multiple instances with independent state.
- [ ] Root node, inherited scene, instanced/locked scene, local overrides, nested subscenes, duplicate or rename a native node/class, and scene save/reopen. For unsupported cases, reject without data loss.
- [ ] Existing script handling, undo/redo, cancel and build failure rollback, class-not-registered recovery and editor restart/resume.
- [ ] Recompile existing classes; first-class registration; changed class layout or properties; handle failed hot reload, stale binary, locked DLL and running-game cases.
- [ ] ONREADY caches correct existing node; absent/wrong node type; queued deletion; actual freed target; pointer lifetime safe demo; child references after transfer.
- [ ] All example game mechanics in section 9; typed cross-class calls; mixed language method calls/signals; callbacks and lifecycle.
- [ ] External debugger attaches to correct Godot process; stepping actual canonical C++ works.
- [ ] Export debug/release for each advertised target; no editor-only assets/dependencies in game package; run on clean machine with required runtime libs only.
- [ ] **Non-addon developer acceptance gate:** clean source checkout, no addon installed/enabled, standard Godot, ordinary editor/toolchain, normal build config, build/run/edit/add C++ class with normal manual registration, save scenes, export and run. No conversion step or proprietary language/runtime needed.
- [ ] Document measured editor responsiveness, first-install/build time and incremental compile; test under representative project sizes and slower computers.

Manual UI testing remains necessary for editor conversion and undo/redo. Headless/unit tests should complement, not substitute, live editor validation. Treat compile warnings and errors visibly, not as successes.

## 13. Public distribution and licenses

Anyone can make a Godot addon independently and distribute it as project files. The planned public release is an ordinary Godot editor addon: create repository with addons/cpp_scripting and examples, README, license, supported versions, screenshots, installation/build/usage instructions, known limitations and test fixtures. Use tagged versions and release archives. The standard workflow is to enable it in Project Settings → Plugins; manual installs are possible without Asset Library review. Submit to the applicable Godot asset distribution platform if desired, following its current review and packaging requirements. Approval, listing timing and eligibility are not guaranteed.

The conversation discussed an MIT license as a possible choice, not a finalized user decision. Respect official Godot, godot-cpp and all toolchain/SDK/library licenses and redistribution notices. Verify licenses, supported architectures, redistribution requirements and correct security checks for downloaded packages; do not redistribute Microsoft's SDK indiscriminately. Review current Asset Library/Asset Store rules, including open-source licensing requirements, before publishing. No assumptions about fees, commissions, pricing, commercial rights or current store policies without checking the current source. Games made via standard GDExtension can be shipped under ordinary applicable engine and dependency licenses; addon author should not introduce a mandatory runtime royalty.

## 14. Open decisions and validation priorities

- Exact supported Godot minor version(s), godot-cpp API/binding version, OS/architecture/export targets and required compiler versions. Start Windows-first only as recommendation, not final user mandate.
- Final addon name and open-source license.
- How to use the public editor UI for attach/edit native class actions without depending on private editor internals.
- Exact robust approach for class registration and reloading newly built GDExtensions. Prove editor restart fallback and pending operation first.
- Exact scene conversion/undo implementation, supported scene types, reference and animation remapping, detach preservation and class rename migration.
- Header/source setup ownership: whether to use inline binding boilerplate in header by default, optional .cpp bindings, AST-based insertion strategy and manual code conflict UX.
- Full editor integration vs starting with quick actions + standard full-source editing. Scope simplified projection to syntax it can handle safely. No forced dialect.
- Build backend initial implementation (official SCons recommended), existing projects integration, SDK cache distribution plan, platform toolchains and license notices.
- Safe native reference optional helper design and version-correct instance lookup API; avoid adding runtime dependency or replacing all raw pointers.
- Native hot reload expectations (editor restart fallback vs more advanced live reload); state migration explicitly out of baseline until validated.
- Optional VS Code companion feature set, native debugger integration, coroutine convenience and further Inspector hints.
- How to make disabling/removing the addon transparent; document extension binary and source build requirements and provide a clean-checkout handoff regression.
- End-to-end acceptance thresholds and CI target matrix. No claimed performance/compatibility guarantees until testing.

## 15. References to verify during implementation

These are documentation starting points discussed or relevant, not evidence that all proposed features are supported. Check current official docs and actual versioned source before relying on an API.

- Godot editor plugin tutorial: https://docs.godotengine.org/en/stable/tutorials/plugins/editor/making_plugins.html
- EditorPlugin API: https://docs.godotengine.org/en/stable/classes/class_editorplugin.html
- Node API (replace_by, ownership, scene tree): https://docs.godotengine.org/en/stable/classes/class_node.html
- GDExtension C++ example: https://docs.godotengine.org/en/stable/tutorials/scripting/cpp/gdextension_cpp_example.html
- GDExtension class docs: https://docs.godotengine.org/en/stable/classes/class_gdextension.html
- godot-cpp source and version guidance: https://github.com/godotengine/godot-cpp
- Godot source: https://github.com/godotengine/godot
- Godot Asset Library: https://godotengine.org/asset-library/asset
- Jenova documentation: https://jenova-framework.github.io/docs/
- Jenova Runtime project: https://github.com/Jenova-Framework/Jenova-Runtime
- Carbon documentation: https://jenova-framework.github.io/docs/pages/Projekt-Carbon/

## 16. One-sentence product definition

A normal, optional Godot editor addon that automates the tedious development steps of writing, connecting, compiling and integrating standard GDExtension C++ classes, with a GDScript-like workflow and safe scene conversion, while leaving behind a conventional, portable Godot project that any vanilla C++ developer can edit and build independently.
