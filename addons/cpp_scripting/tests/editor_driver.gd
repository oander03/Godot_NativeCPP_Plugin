@tool
extends EditorPlugin
# Loaded only by the disposable editor test project.

var phase := 0
var delay := 1.0
var plugin


func _find_plugin(parent: Node) -> Node:
	if parent.get_script() != null and parent.get_script().resource_path == "res://addons/cpp_scripting/plugin.gd":
		return parent
	for child in parent.get_children(true):
		var found := _find_plugin(child)
		if found:
			return found
	return null


func _process(delta: float) -> void:
	delay -= delta
	if delay > 0.0:
		return
	match phase:
		0:
			plugin = _find_plugin(get_tree().root)
			if plugin == null:
				push_error("Setup plugin missing")
				get_tree().quit(1)
				return
			plugin.cache = OS.get_environment("CPP_TEST_CACHE")
			plugin._open()
			plugin.offline.button_pressed = OS.get_environment("CPP_TEST_OFFLINE") == "1"
			print("TEST_START ", plugin.summary.text)
			if plugin.rows["sdk"][1].text != "Unverified":
				get_tree().quit(5)
				return
			plugin.start.pressed.emit()
			phase = 1
		1:
			if plugin.busy:
				return
			print("TEST_STATUS ", plugin.status.text, "\n", plugin.output.text.right(1100))
			for key in plugin.rows:
				var row: Array = plugin.rows[key]
				print("DEPENDENCY ", key, " ", row[1].text, " ", row[2].text, " ", row[3].text)
				if row[1].text != "Verified" or not row[2].text.ends_with(" s"):
					get_tree().quit(6)
					return
			if not plugin.output.text.contains("CPP_SETUP_OK"):
				get_tree().quit(7)
				return
			plugin.window.hide()
			if not ClassDB.class_exists(&"CppHello") or not plugin.status.text.begins_with("Ready."):
				get_tree().quit(2)
				return
			phase = 2
			# Give Godot time to finish rebuilding editor documentation before quitting.
			delay = 8.0
		2:
			EditorInterface.set_plugin_enabled("cpp_scripting", false)
			phase = 3
		3:
			if _find_plugin(get_tree().root) != null:
				push_error("Plugin still enabled")
				get_tree().quit(3)
				return
			EditorInterface.set_plugin_enabled("cpp_scripting", true)
			phase = 4
		4:
			if not _find_plugin(get_tree().root) or not ClassDB.can_instantiate(&"CppHello"):
				get_tree().quit(4)
				return
			print("EDITOR_TEST_OK")
			phase = 5
			get_tree().quit()
