@tool
extends EditorPlugin
# Loaded only by the disposable editor test project.

var phase := 0
var live_updates := 0
var previous_count := 0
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
			if plugin.rows["sdk"].get_text(1) not in ["Unverified", "Not Downloaded"]:
				get_tree().quit(5)
				return
			plugin.start.pressed.emit()
			phase = 1
		1:
			if plugin.busy:
				var count: int = plugin.output.text.count("Compiling ")
				if count > previous_count and not plugin.output.text.contains("Linking Shared Library") and not FileAccess.file_exists(plugin.job.path_join("result")):
					live_updates += 1
					previous_count = count
				return
			# Reopening should retain the working fallback, not the first broken PATH entry.
			var verified: Dictionary = plugin.folders.duplicate()
			plugin._inventory()
			if verified != plugin.folders:
				push_error("Reopening changed a verified dependency folder")
				get_tree().quit(11)
				return
			print("LIVE_UPDATES ", live_updates)
			var log_text := FileAccess.get_file_as_string(plugin.job.path_join("output.log"))
			if live_updates < 2 or not plugin.output.text.contains(log_text):
				push_error("Build output arrived late or was incomplete")
				get_tree().quit(8)
				return
			print("TEST_STATUS ", plugin.status.text, "\n", plugin.output.text.right(1100))
			for key in plugin.rows:
				var row: TreeItem = plugin.rows[key]
				print("DEPENDENCY ", key, " ", row.get_text(1), " ", row.get_text(2), " ", row.get_text(3))
				var folder: String = plugin._folder(row)
				print("FOLDER ", key, " ", folder)
				if not DirAccess.dir_exists_absolute(folder) or folder.contains(".cpp-"):
					get_tree().quit(9)
					return
				if row.get_text(1) != "Downloaded" or not row.get_text(2).ends_with(" s"):
					get_tree().quit(6)
					return
			if plugin.offline.button_pressed and plugin.downloaded_this_run:
				get_tree().quit(10)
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
