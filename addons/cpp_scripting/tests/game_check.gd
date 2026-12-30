extends SceneTree

func _initialize() -> void:
	if not ClassDB.class_exists(&"CppHello"):
		push_error("Game did not auto-load CppHello")
		quit(1)
		return
	var node := ClassDB.instantiate(&"CppHello") as Node
	if not node or node.call("greet") != "Hello from C++!":
		quit(2)
		return
	root.add_child(node)
	print("GAME_TEST_OK")
	quit(0)
