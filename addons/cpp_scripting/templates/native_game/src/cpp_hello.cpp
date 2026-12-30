#include "cpp_hello.h"
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

using namespace godot;

String CppHello::greet() const {
    return "Hello from C++!";
}

void CppHello::_ready() {
    if (!Engine::get_singleton()->is_editor_hint()) {
        UtilityFunctions::print(greet());
    }
}
