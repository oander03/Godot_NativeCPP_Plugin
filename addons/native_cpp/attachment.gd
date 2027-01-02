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
var panel: VBoxContainer
var submit: Button
var name_label: Label
var base_field: LineEdit
var path_field: LineEdit
var hidden_rows: Array[Control] = []
var original_disabled := false
var classes: OptionButton
var field: LineEdit
var description: Label
var open_file: Button
var node: Node
var pending := {}
var native_grid: GridContainer
var native_controls: Array[Control] = []
var custom_rows: Array[Control] = []
var stock_rows: Array[Control] = []
var language_label: Label


func setup(host: EditorPlugin) -> void:
	plugin = host
	stock = plugin.get_script_create_dialog()
	add_child(buttons)
	buttons.sources = _index()
	buttons.setup(stock.get_parent())
	buttons.open_source.connect(_open_source)
	plugin.scene_changed.connect(buttons._schedule.unbind(1))
	stock.about_to_popup.connect(_show_languages)
	stock.visibility_changed.connect(func():
		if not stock.visible:
			_restore_form()
	)
	plugin.add_tool_menu_item(MENU, choose)
	plugin.scene_changed.connect(_resume.call_deferred)
	_resume.call_deferred(EditorInterface.get_edited_scene_root())
	_show_languages()


func _row(grid: GridContainer, title: String, control: Control) -> Label:
	var label := Label.new()
	label.text = title
	grid.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(control)
	return label


func _make_form(grid: GridContainer) -> void:
	native_grid = grid
	for control in grid.get_children():
		native_controls.append(control)
		if control is Label:
			var index := grid.get_children().find(control)
			if index + 1 < grid.get_child_count() and grid.get_child(index + 1) == languages:
				language_label = control
	for control in grid.get_parent().get_children():
		if control != grid:
			stock_rows.append(control)
	panel = VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grid.get_parent().add_child(panel)
	base_field = LineEdit.new()
	base_field.editable = false
	_row(grid, "Inherits:", base_field)
	classes = OptionButton.new()
	classes.fit_to_longest_item = false
	_row(grid, "Class:", classes)
	field = LineEdit.new()
	field.clear_button_enabled = true
	name_label = _row(grid, "Name:", field)
	path_field = LineEdit.new()
	path_field.editable = false
	_row(grid, "Path:", path_field)
	custom_rows.clear()
	for control in grid.get_children():
		if control not in native_controls:
			custom_rows.append(control)
			control.hide()
	description = Label.new()
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description.custom_minimum_size = Vector2(400, 65) * EditorInterface.get_editor_scale()
	description.size = description.custom_minimum_size
	description.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	description.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_child(description)
	open_file = stock.add_button("Open source", true, "source")
	open_file.pressed.connect(func(): _open_source(_chosen()))
	submit = stock.add_button("Build & Attach", false, "native_cpp")
	submit.pressed.connect(_submit)
	classes.item_selected.connect(_refresh.unbind(1))
	field.text_changed.connect(_refresh.unbind(1))
	field.text_submitted.connect(_submit.unbind(1))
	panel.hide()
	open_file.hide()
	submit.hide()


func _restore_form() -> void:
	if not is_instance_valid(panel):
		return
	panel.hide()
	open_file.hide()
	submit.hide()
	for control in custom_rows:
		control.hide()
	for control in native_controls:
		control.show()
	for control in stock_rows:
		control.show()
	hidden_rows.clear()
	stock.get_ok_button().disabled = original_disabled
	stock.get_ok_button().show()
	if is_instance_valid(languages):
		languages.hide()
	if is_instance_valid(picker):
		picker.show()
		picker.select(languages.selected)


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
		if not languages.get_parent() is GridContainer or not languages.get_parent().get_parent() is VBoxContainer:
			return
		_make_form(languages.get_parent())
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
	languages.hide()
	picker.show()


func _language_selected(index: int) -> void:
	if index < languages.item_count:
		_restore_form()
		picker.select(index)
		languages.select(index)
		languages.item_selected.emit(index)
		return
	choose()
	if not panel.visible:
		picker.select(languages.selected)


func _exit_tree() -> void:
	_restore_form()
	if is_instance_valid(languages):
		languages.show()
	if is_instance_valid(picker):
		picker.hide()
		picker.queue_free()
	for control in [panel, open_file, submit]:
		if is_instance_valid(control):
			control.queue_free()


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
	if not is_instance_valid(picker):
		_message("This editor has an unsupported Attach Script layout.")
		return
	var base := node.get_class()
	var index := _index()
	classes.clear()
	if ClassDB.class_get_api_type(base) == ClassDB.API_EXTENSION and ClassDB.class_get_api_type(ClassDB.get_parent_class(base)) == ClassDB.API_CORE:
		base_field.text = ClassDB.get_parent_class(base)
		classes.add_item(base)
		classes.set_item_metadata(0, base)
	else:
		if ClassDB.class_get_api_type(base) != ClassDB.API_CORE:
			_message("Choose a built-in Godot node or a class created by NativeC++.")
			return
		base_field.text = base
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
	if not stock.visible:
		stock.config(base, "res://" + str(node.name).to_snake_case())
		stock.popup_centered()
	picker.select(languages.item_count)
	for control in native_controls:
		if control != language_label:
			control.hide()
	languages.hide()
	picker.show()
	for control in custom_rows:
		control.show()
	for control in stock_rows:
		control.hide()
	original_disabled = stock.get_ok_button().disabled
	stock.get_ok_button().disabled = true
	stock.get_ok_button().hide()
	panel.show()
	submit.show()
	_refresh()
	if field.visible:
		field.grab_focus()
		field.select_all()


func _chosen() -> String:
	return classes.get_selected_metadata()


func _filename(type: String) -> String:
	# Match the worker's godot-cpp naming rules, including 2D/3D suffixes.
	var stem := RegEx.create_from_string("(.)([A-Z][a-z]+)").sub(type, "$1_$2", true)
	stem = RegEx.create_from_string("([a-z0-9])([A-Z])").sub(stem, "$1_$2", true)
	return stem.replace("2_D", "2D").replace("3_D", "3D").to_lower()


func _description(text: String, error := false) -> void:
	description.text = text
	var color := Color(0.35, 1.0, 0.35) if not error else EditorInterface.get_editor_theme().get_color("error_color", "Editor")
	description.add_theme_color_override("font_color", color)


func _refresh() -> void:
	var type := _chosen()
	var creating := type == ""
	var detach := type == node.get_class()
	field.visible = creating
	name_label.visible = creating
	var source := _source(type)
	path_field.text = source
	open_file.visible = source != "" and FileAccess.file_exists(source)
	submit.disabled = false
	if detach:
		submit.text = "Detach"
		_description("Restore %s. Class-specific Inspector values will be removed. Undo restores them. Source files stay on disk.\n%s" % [ClassDB.get_parent_class(type), source])
	elif creating:
		submit.text = "Build & Attach"
		var name_text := field.text.strip_edges()
		var stem := _filename(name_text)
		path_field.text = SRC + stem + ".cpp"
		var error := ""
		if not RegEx.create_from_string("^[A-Z][A-Za-z0-9_]{0,79}$").search(name_text) or "__" in name_text:
			error = "Start with a capital letter and use letters, digits or single underscores."
		elif ClassDB.class_exists(name_text) or _index().has(name_text) or name_text == "CppHello":
			error = "That class already exists. Select an existing class or choose another name."
		elif FileAccess.file_exists(path_field.text) or FileAccess.file_exists(SRC + stem + ".h"):
			error = "That source file already exists. Choose another class name."
		for entry in ProjectSettings.get_global_class_list():
			if entry["class"] == name_text:
				error = "A project script already uses that class name."
		submit.disabled = error != ""
		if error != "":
			_description(error, true)
		else:
			_description("Create %s in native_game/src and build the extension. The node will change from %s to %s. Save the scene to keep the change." % [name_text, node.get_class(), name_text])
	else:
		submit.text = "Attach" if _registered(type) else "Build & Attach"
		_description("Replace %s with %s, preserving its children and shared properties.\n%s" % [node.name, type, source])


func _submit() -> void:
	if submit.disabled or plugin.busy:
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
			_close_form()
		else:
			description.text = issue
		return
	var root := EditorInterface.get_edited_scene_root()
	var scene := root.scene_file_path
	type = field.text.strip_edges() if type.is_empty() else type
	pending = {"type":type, "base":node.get_class(), "path":str(root.get_path_to(node)),
		"scene":scene, "digest":FileAccess.get_sha256(scene) if scene != "" else ""}
	_close_form()
	plugin.build_attachment()


func _close_form() -> void:
	stock.hide()
	stock.canceled.emit()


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
	if panel.visible:
		for i in classes.item_count:
			if classes.get_item_metadata(i) == task.type:
				classes.select(i)
				_refresh()
				return
