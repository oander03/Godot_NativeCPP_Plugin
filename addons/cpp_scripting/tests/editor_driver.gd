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
			if OS.get_environment("CPP_TEST_OLDER") == "1":
				for key in ["sdk", "scons"]:
					var menu: PopupMenu = plugin.version_buttons[key].get_popup()
					var target := "4.4.1" if key == "sdk" else "4.8.1"
					var index := -1
					for i in range(menu.item_count):
						if menu.get_item_metadata(i) == target:
							index = i
							break
					if index < 0:
						get_tree().quit(21)
						return
					menu.index_pressed.emit(index)
					if plugin.selected_versions[key] != menu.get_item_metadata(index) or plugin.rows[key].get_text(0) != menu.get_item_text(index):
						get_tree().quit(21)
						return
				print("VERSIONS_OK")
			plugin.offline.button_pressed = OS.get_environment("CPP_TEST_OFFLINE") == "1"
			print("TEST_START ", plugin.summary.text)
			if plugin.rows["sdk"].get_metadata(1) not in ["Unverified", "Not Found"]:
				get_tree().quit(5)
				return
			var base := OS.get_environment("CPP_TEST_TOOLS")
			if not base.is_empty():
				for key in ["sdk", "scons"]:
					plugin.folder_buttons[key].pressed.emit()
					if not plugin.picker.visible:
						get_tree().quit(12)
						return
					plugin.picker.hide()
					plugin.picker.dir_selected.emit(base)
					if not plugin.install_prompt.visible or plugin.choices.has(key) or not plugin.install_prompt.dialog_text.contains(base):
						get_tree().quit(13)
						return
					plugin.install_prompt.hide()
					plugin.install_prompt.confirmed.emit()
					if not plugin.pending.has(key) or not plugin._visible_path(key).contains(base):
						get_tree().quit(14)
						return
			phase = 6
		6, 7, 8:
			if plugin.busy or not plugin.audits.is_empty():
				return
			if phase < 8:
				var dep := "sdk" if phase == 6 else "scons"
				if plugin.rows[dep].get_metadata(1) in ["Downloaded", "Update Available"] and plugin.folders.get(dep, "") != "":
					phase += 1
					return
				if not plugin.build_button.disabled:
					get_tree().quit(25)
					return
				plugin.actions[dep].pressed.emit()
				phase += 1
				return
			var sdk_path: String = plugin.folders.sdk
			var original: String = plugin.selected_versions.sdk
			plugin._select_version("sdk", "auto" if original == "4.4.1" else "4.4.1")
			plugin._select_version("sdk", original)
			if plugin.build_button.disabled or plugin.folders.sdk != sdk_path:
				push_error("SDK path or build readiness lost after version switch")
				get_tree().quit(26)
				return
			plugin.build_button.pressed.emit()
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
			if not OS.get_environment("CPP_TEST_TOOLS").is_empty():
				for key in ["sdk", "scons"]:
					var path: String = plugin.folders[key]
					if path.get_base_dir() != OS.get_environment("CPP_TEST_TOOLS") or plugin.pending.has(key) or plugin._visible_path(key) != path:
						get_tree().quit(15)
						return
					var sub := "gdextension" if key == "sdk" else "SCons"
					for location in [path, path.get_base_dir(), path.path_join(sub)]:
						if plugin._resolve_choice(key, location) != path:
							get_tree().quit(16)
							return
				print("CUSTOM_FOLDERS_OK")
			print("LIVE_UPDATES ", live_updates)
			var log_text := FileAccess.get_file_as_string(plugin.job.path_join("output.log"))
			if live_updates < 2 or not plugin.output.text.contains(log_text):
				push_error("Build output arrived late or was incomplete")
				get_tree().quit(8)
				return
			print("TEST_STATUS ", plugin.status.text, "\n", plugin.output.text.right(1100))
			for key in plugin.rows:
				var row: TreeItem = plugin.rows[key]
				print("DEPENDENCY ", row.get_text(0), " ", row.get_metadata(1), " ", row.get_text(2), " ", row.get_text(3))
				var folder: String = plugin._folder(row)
				print("FOLDER ", key, " ", folder)
				if not DirAccess.dir_exists_absolute(folder) or folder.contains(".cpp-setup-"):
					get_tree().quit(9)
					return
				if row.get_metadata(1) not in ["Downloaded", "Update Available"] or not row.get_text(2).ends_with(" s"):
					get_tree().quit(6)
					return
			if plugin.offline.button_pressed and plugin.downloaded_this_run:
				get_tree().quit(10)
				return
			if not plugin.output.text.contains("CPP_SETUP_OK"):
				get_tree().quit(7)
				return
			plugin.window.hide()
			if not ClassDB.class_exists(&"CppHello") or plugin.status.text != "Build verified.":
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
