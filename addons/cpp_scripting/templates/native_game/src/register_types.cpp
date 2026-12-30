#include "register_types.h"
#include "cpp_hello.h"

using namespace godot;

void initialize_native_game(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        GDREGISTER_CLASS(CppHello);
    }
}

void uninitialize_native_game(ModuleInitializationLevel) {}

extern "C" GDExtensionBool GDE_EXPORT native_game_init(
        GDExtensionInterfaceGetProcAddress get_proc_address,
        GDExtensionClassLibraryPtr library,
        GDExtensionInitialization *initialization) {
    GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
    init.register_initializer(initialize_native_game);
    init.register_terminator(uninitialize_native_game);
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
