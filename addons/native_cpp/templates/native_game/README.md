# Native game

This is an ordinary GDExtension for single-precision Godot 4.5+ on Windows or Linux x86_64. All source and build inputs live here. The editor addon is optional. Keep this folder at the project root because the library paths in game.gdextension use res://native_game/bin/.

## Build without the addon

Use 64-bit Python 3.9+ with SCons 4.9.1, Git for the first checkout, and a C++17 compiler. On Windows use LLVM-MinGW UCRT x86_64 with its bin directory on your shell PATH. On Linux use GCC, g++ and binutils. Use a virtual environment if needed. The commands below run inside native_game in PowerShell or a terminal. Use python3 in place of python on Linux if necessary.

1. Install SCons in your Python environment if missing.

   ```sh
   python -m pip install SCons==4.9.1
   ```

2. Only if godot-cpp is missing, get the official source and keep the engine from importing the SDK test project. The installer already does this for a new setup.

   ```sh
   git clone --depth 1 --branch godot-4.5-stable https://github.com/godotengine/godot-cpp.git godot-cpp
   git -C godot-cpp rev-parse HEAD
   python -c "from pathlib import Path; Path('godot-cpp/.gdignore').touch()"
   ```

   Compare the printed commit to dependencies.json before building. An extracted source archive for the same commit works too.

3. Close any editor using the library. Build the debug library first. Build the release library separately before a release export.

   ```sh
   python -m SCons -j4 target=template_debug
   python -m SCons -j4 target=template_release
   ```

   The debug build uses the editor's platform and produces a DLL or SO under bin. On a low-memory PC lower -j4 to -j2. For a clean rebuild run the same command with -c, then run it again without -c. Manual SCons builds write directly to bin.

4. Open the project in Godot, allow the first filesystem scan to finish, then add a CppHello child to a scene. Run the scene. The Output panel should say **Hello from C++!**. If the class is missing, reopen the editor and check the Output panel for library errors.

## Change the code

Classes created with Attach Script have a header and source file in src. For example, PlayerController uses src/player_controller.h and src/player_controller.cpp. Add gameplay logic to the source and expose Inspector properties in the class binding code. Keep classes.json for the editor addon’s source lookup. SCons compiles src/*.cpp and the game uses the registrations in src/register_types.cpp. Neither requires the editor addon.

Edit src/cpp_hello.cpp to change the greeting. Rebuild and reopen the editor. For a new class, add a header and source under src and register it in src/register_types.cpp. The small build_profile.json limits first-build cost. Add the Godot classes you need to enabled_classes, or use an empty list for full bindings. Clean and rebuild after changing the profile or compiler.

The setup tool verifies that CppHello derives from Node and greet() returns a String. If you remove the example or customize the descriptor, use manual builds. Commit the sources, build profile, descriptor, dependency manifest, README, SConstruct and .gitignore. Build products and downloaded godot-cpp are ignored. Include required third-party notices when shipping a game. Verify export presets and native libraries on each target separately.
