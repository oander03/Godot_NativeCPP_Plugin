#pragma once

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/core/class_db.hpp>

namespace godot {
class CppHello : public Node {
    GDCLASS(CppHello, Node)

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("greet"), &CppHello::greet);
    }

public:
    String greet() const;
    void _ready() override;
};
} // namespace godot
