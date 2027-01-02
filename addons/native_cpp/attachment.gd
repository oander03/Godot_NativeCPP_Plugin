@tool
extends Node

const Conversion := preload("node_conversion.gd")
const SRC := "res://native_game/src/"
const INDEX := "res://native_game/classes.json"
const MENU := "Attach / Detach C++ Class..."
const SETTINGS := "native_cpp_v02"

var plugin: EditorPlugin
var stock: ScriptCreateDialog
var languages: OptionButton
var picker: OptionButton
var buttons := preload("scene_buttons.gd").new()
var dialog: ConfirmationDialog
var classes: OptionButton
var field: LineEdit
var description: Label
var watch: CheckBox
var open_file: Button
var node: Node
var pending := {}
var awaiting_setup := false
var observed := {}
var changed := false


func setup(host: EditorPlugin) -> void:
	plugin = host
	stock = plugin.get_script_create_dialog()
	add_child(buttons)
	buttons.sources = _index()
	buttons.setup(stock.get_parent())
	buttons.open_source.connect(_open_source)
	plugin.scene_changed.connect(buttons._schedule.unbind(1))
	stock.about_to_popup.connect(_show_languages)
	if stock.visible:
		_show_languages()
	plugin.add_tool_menu_item(MENU, choose)
	dialog = ConfirmationDialog.new()
	dialog.dialog_hide_on_ok = false
	EditorInterface.get_base_control().add_child(dialog)
	var layout := VBoxContainer.new()
	dialog.add_child(layout)
	classes = OptionButton.new()
	layout.add_child(classes)
	field = LineEdit.new()
	field.placeholder_text = "C++ class name"
	field.clear_button_enabled = true
	layout.add_child(field)
	description = Label.new()
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Give the wrapping label a width before the first minimum-height calculation.
	description.custom_minimum_size = Vector2(430, 72) * EditorInterface.get_editor_scale()
	description.size = description.custom_minimum_size
	layout.add_child(description)
	watch = CheckBox.new()
	watch.text = "Build when C++ source files are saved"
	watch.tooltip_text = "Open NativeC++ and trust the project each session to enable automatic builds."
	watch.button_pressed = _settings().get_project_metadata(SETTINGS, "watch", false)
	layout.add_child(watch)
	watch.toggled.connect(func(enabled):
		_settings().set_project_metadata(SETTINGS, "watch", enabled)
		observed = _sources()
		changed = false
	)
	open_file = dialog.add_button("Open source", true, "source")
	open_file.pressed.connect(func(): _open_source(_chosen()))
	classes.item_selected.connect(_refresh.unbind(1))
	field.text_changed.connect(_refresh.unbind(1))
	field.text_submitted.connect(_submit.unbind(1))
	dialog.confirmed.connect(_submit)
	var timer := Timer.new()
	timer.wait_time = 1
	add_child(timer)
	timer.timeout.connect(_tick)
	timer.start()
	plugin.scene_changed.connect(_resume.call_deferred)
	_resume.call_deferred(EditorInterface.get_edited_scene_root())


# Godot uses the original menu indices to look up registered ScriptLanguages.
# Keep its list intact and forward only real script choices to it.
func _show_languages() -> void:
	if not is_instance_valid(picker):
		for control in stock.find_children("*", "OptionButton", true, false):
			if control.item_count and control.get_item_text(0) == "GDScript":
				languages = control
				break
		if not languages:
			return
		picker = OptionButton.new()
		picker.custom_minimum_size = languages.custom_minimum_size
		picker.size_flags_horizontal = languages.size_flags_horizontal
		picker.expand_icon = languages.expand_icon
		picker.item_selected.connect(_language_selected)
		languages.add_sibling(picker)
		languages.hide()
	picker.clear()
	for i in languages.item_count:
		picker.add_icon_item(languages.get_item_icon(i), languages.get_item_text(i))
		picker.set_item_disabled(i, languages.is_item_disabled(i))
	picker.add_icon_item(languages.get_theme_icon("CodeEdit", "EditorIcons"), "C++")
	picker.select(languages.selected)


func _language_selected(index: int) -> void:
	if index < languages.item_count:
		languages.select(index)
		languages.item_selected.emit(index)
		return
	picker.select(languages.selected)
	stock.hide()
	stock.canceled.emit()
	choose.call_deferred()


func _exit_tree() -> void:
	if is_instance_valid(languages):
		languages.show()
	if is_instance_valid(picker):
		picker.hide()
		picker.queue_free()
	if is_instance_valid(dialog):
		dialog.queue_free()


func _registered(type: String) -> bool:
	return ClassDB.class_exists(type) and ClassDB.can_instantiate(type)


func _settings() -> EditorSettings:
	return EditorInterface.get_editor_settings()


func _index() -> Dictionary:
	if FileAccess.file_exists(INDEX):
		var data = JSON.parse_string(FileAccess.get_file_as_string(INDEX))
		if data is Dictionary:
			return data
	return {}


func _source(type: String) -> String:
	if type == "CppHello":
		return SRC + "cpp_hello.cpp"
	var entry = _index().get(type)
	if entry is Dictionary and entry.get("file") is String and entry.file.is_valid_filename():
		return SRC + entry.file + ".cpp"
	return ""


func _open_source(type: String) -> void:
	var path := _source(type)
	if path != "" and FileAccess.file_exists(path):
		if OS.shell_open(ProjectSettings.globalize_path(path)) != OK:
			OS.shell_show_in_file_manager(ProjectSettings.globalize_path(path))
	else:
		_message("No source file was found for the native class %s in native_game/src." % type)


func _message(text: String) -> void:
	var notice := AcceptDialog.new()
	notice.title = "NativeC++"
	notice.dialog_text = text
	EditorInterface.get_base_control().add_child(notice)
	notice.visibility_changed.connect(func():
		if not notice.visible:
			notice.queue_free()
	)
	notice.popup_centered()


func choose() -> void:
	if plugin.busy:
		_message("Wait for the current build or installation to finish.")
		return
	var selection := EditorInterface.get_selection().get_selected_nodes()
	node = selection[0] if selection.size() == 1 else null
	var problem := Conversion.problem(node)
	if problem != "":
		_message(problem)
		return
	var base := node.get_class()
	var index := _index()
	classes.clear()
	if ClassDB.class_get_api_type(base) == ClassDB.API_EXTENSION and ClassDB.class_get_api_type(ClassDB.get_parent_class(base)) == ClassDB.API_CORE:
		dialog.title = "Detach C++ Class"
		classes.add_item(base)
		classes.set_item_metadata(0, base)
	else:
		if ClassDB.class_get_api_type(base) != ClassDB.API_CORE:
			_message("Choose a built-in Godot node or a class created by NativeC++.")
			return
		dialog.title = "Attach C++ Class to " + node.name
		classes.add_item("Create new class derived from " + base)
		classes.set_item_metadata(0, "")
		var options := []
		for type in ClassDB.get_inheriters_from_class(base):
			if ClassDB.get_parent_class(type) == base and ClassDB.class_get_api_type(type) == ClassDB.API_EXTENSION and _registered(type):
				options.append(str(type))
		for type in index:
			if not ClassDB.class_exists(type) and index[type] is Dictionary and index[type].get("base") == base:
				options.append(type)
		options.sort()
		for type in options:
			classes.add_item("Use " + type)
			classes.set_item_metadata(classes.item_count - 1, type)
		var suggestion := RegEx.create_from_string("[^a-zA-Z0-9_]").sub(str(node.name), "", true).to_pascal_case()
		if suggestion == "" or not suggestion.left(1).is_valid_identifier():
			suggestion = "Native" + base
		if ClassDB.class_exists(suggestion) or index.has(suggestion) or suggestion == "CppHello":
			suggestion += "Controller"
		field.text = suggestion
	classes.select(0)
	_refresh()
	dialog.popup_centered()
	if field.visible:
		field.grab_focus()
		field.select_all()


func _chosen() -> String:
	return classes.get_selected_metadata()


func _refresh() -> void:
	var type := _chosen()
	var creating := type == ""
	var detach := type == node.get_class()
	field.visible = creating
	var source := _source(type)
	open_file.visible = source != "" and FileAccess.file_exists(source)
	dialog.get_ok_button().disabled = false
	if detach:
		dialog.ok_button_text = "Detach"
		description.text = "Restore %s. Class-specific Inspector values will be removed. Undo restores them. Source files stay on disk.\n%s" % [ClassDB.get_parent_class(type), source]
	elif creating:
		dialog.ok_button_text = "Build & Attach"
		var name_text := field.text.strip_edges()
		var error := ""
		if not RegEx.create_from_string("^[A-Z][A-Za-z0-9_]{0,79}$").search(name_text) or "__" in name_text:
			error = "Start with a capital letter and use letters, digits or single underscores."
		elif ClassDB.class_exists(name_text) or _index().has(name_text) or name_text == "CppHello":
			error = "That class already exists. Select an existing class or choose another name."
		for entry in ProjectSettings.get_global_class_list():
			if entry["class"] == name_text:
				error = "A project script already uses that class name."
		dialog.get_ok_button().disabled = error != ""
		description.text = error if error != "" else "Create %s in native_game/src and build the extension. The node will change from %s to %s. Save the scene to keep the change." % [name_text, node.get_class(), name_text]
	else:
		dialog.ok_button_text = "Attach" if _registered(type) else "Build & Attach"
		description.text = "Replace %s with %s, preserving its children and shared properties.\n%s" % [node.name, type, source]


func _submit() -> void:
	if dialog.get_ok_button().disabled or plugin.busy:
		return
	var issue := Conversion.problem(node)
	if issue != "":
		description.text = issue
		return
	var type := _chosen()
	if type != "" and _registered(type):
		var detach := node.get_class() == type
		var target := str(ClassDB.get_parent_class(type)) if detach else type
		issue = Conversion.convert(plugin, node, target, detach)
		if issue == "":
			dialog.hide()
		else:
			description.text = issue
		return
	var root := EditorInterface.get_edited_scene_root()
	var scene := root.scene_file_path
	type = field.text.strip_edges() if type.is_empty() else type
	pending = {"type":type, "base":node.get_class(), "path":str(root.get_path_to(node)),
		"scene":scene, "digest":FileAccess.get_sha256(scene) if scene != "" else ""}
	dialog.hide()
	awaiting_setup = true
	plugin._request_open()
	if is_instance_valid(plugin.prompt) and plugin.prompt.visible:
		plugin.prompt.canceled.connect(cancel, CONNECT_ONE_SHOT)


func cancel() -> void:
	pending.clear()
	awaiting_setup = false


func setup_ready() -> void:
	if not awaiting_setup:
		return
	awaiting_setup = false
	while not plugin.audits.is_empty() and not pending.is_empty():
		await get_tree().create_timer(0.15).timeout
	if pending.is_empty() or plugin.busy:
		return
	if plugin._ready_to_build():
		plugin._build_project()
	else:
		plugin.view.status.text = "Install the missing dependencies, then click Build to attach " + pending.type + "."


func build_started() -> void:
	changed = false
	if watch.button_pressed:
		observed = _sources()


func _status(message: String) -> void:
	plugin.view.status.text = message
	if not plugin.view.window.visible:
		_message(message)


func build_finished(success: bool) -> void:
	if success:
		buttons.sources = _index()
		buttons._schedule()
	if pending.is_empty():
		return
	# Scaffolding itself writes source files. Don't trigger another build.
	if watch.button_pressed:
		observed = _sources()
	var task := pending
	pending = {}
	if not success:
		plugin.view.append_terminal("\nThe original node was kept. Retry Attach C++ when ready.\n")
		if not plugin.view.window.visible:
			_message("The node was kept. Open NativeC++ to review the build log.")
		return
	if not _registered(task.type):
		if task.scene != "" and task.digest != "":
			_settings().set_project_metadata(SETTINGS, "pending", task)
			_status("Restart Godot to load %s, then reopen the scene." % task.type)
		else:
			_status("Save the scene, restart Godot and attach %s from the class list." % task.type)
		return
	var root := EditorInterface.get_edited_scene_root()
	if not root or not is_instance_valid(node) or root.get_node_or_null(task.path) != node or node.get_class() != task.base or root.scene_file_path != task.scene:
		_status("Scene changed. Select the node and attach the compiled class again.")
		return
	var issue := Conversion.convert(plugin, node, task.type)
	_status(issue if issue != "" else "Attached %s. Save the scene to keep it." % task.type)
	if issue == "":
		plugin.view.append_terminal("\nSource: " + _source(task.type) + "\n")


func _resume(root: Node) -> void:
	var task: Dictionary = _settings().get_project_metadata(SETTINGS, "pending", {})
	if not is_instance_valid(root) or task.is_empty() or task.scene != root.scene_file_path:
		return
	if not _registered(task.type):
		return
	_settings().set_project_metadata(SETTINGS, "pending", {})
	var original := root.get_node_or_null(task.path)
	if not original or original.get_class() != task.base or task.digest != FileAccess.get_sha256(task.scene):
		_message("The saved scene changed. Select the intended node and attach %s manually." % task.type)
		return
	var selection := EditorInterface.get_selection()
	selection.clear()
	selection.add_node(original)
	choose()
	if dialog.visible:
		for i in classes.item_count:
			if classes.get_item_metadata(i) == task.type:
				classes.select(i)
				_refresh()
				return


func _sources() -> Dictionary:
	var files := {}
	if DirAccess.dir_exists_absolute(SRC):
		for file in DirAccess.get_files_at(SRC):
			if file.get_extension() in ["cpp", "h", "hpp"]:
				files[file] = FileAccess.get_sha256(SRC + file)
	return files


func _tick() -> void:
	if not plugin.trusted or not watch.button_pressed or plugin.busy or dialog.visible or not pending.is_empty() or EditorInterface.is_playing_scene():
		return
	var files := _sources()
	if files != observed:
		changed = not observed.is_empty()
		observed = files
	elif changed and plugin._ready_to_build():
		changed = false
		if not plugin.view.window.visible:
			plugin.view.show_installer()
		plugin._build_project()
