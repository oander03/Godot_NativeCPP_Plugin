@tool
extends Node
## Owns the native installer controls, drawing and pointer interactions.

signal install_requested(key: String)
signal version_selected(key: String, id: String)
signal folder_selected(key: String, path: String, install: bool)
signal rescan_requested
signal build_requested

const Tooltip := preload("installer_tooltip.gd")
const Toolchain := preload("toolchain.gd")
const DEPS := Toolchain.DEPS
const CACHE_KEY := Toolchain.CACHE_KEY

const ICON_PATHS := {
	"package": "M12 2 2.8 7v10l9.2 5 9.2-5V7L12 2ZM3 7l9 5 9-5M12 12v10M7.5 4.5l9.1 5",
	"log": "m4 5 7 7-7 7m9-1h8",
	"python": "M6 6V4q0-2 3-2h6q3 0 3 3v4q0 3-3 3H9q-4 0-4 4v1q-3 0-3-3v-4q0-3 3-3h7m6 11v2q0 2-3 2H9q-3 0-3-3v-4q0-3 3-3h6q4 0 4-4V7q3 0 3 3v4q0 3-3 3h-7M9 4.5h.3M15 19.5h.3",
	"compiler": "m7 6-6 6 6 6m10-12 6 6-6 6M14 3l-4 18",
	"sdk": "M4 9 2 6l3-3 3 3 2-4h4l2 4 3-3 3 3-2 3 1 9-4 3H7l-4-3 1-9ZM8 11v2m8-2v2m-4-2v4m-8 2h4l1 2h6l1-2h4",
	"scons": "m12 3 10 5-10 5L2 8l10-5ZM2 12l10 5 10-5M2 16l10 5 10-5",
	"offline": "M2 2l20 20M2 9q1-1 3-2m4-2q7-1 13 4M5 13q2-2 4-2m5-1 5 3M9 17q3-2 6 0m-3 3h.1",
}

var tools: Toolchain
var busy := false
var compact_build := false
var setup_controls: Array[Control] = []
const TITLE := "NativeC++  ·  0.2.1.0"
var window := AcceptDialog.new()
var heading := Label.new()
var title_icon: TextureRect
var log_icon: TextureRect
var summary: Label
var subtitle: Label
var separator := HSeparator.new()
var button_icons := {}
var close_button: Button
var status: Label
var output := TextEdit.new()
var progress := ProgressBar.new()
var build_button: Button
var toolbar := HBoxContainer.new()
var offline: Button
var rescan: Button
var folder_buttons := {}
var picking := ""
var proposed := ""
var picker := FileDialog.new()
var install_prompt := ConfirmationDialog.new()
var over_path := false
var reveal_folder := OS.shell_show_in_file_manager
var table_header: TreeItem
var header_box := StyleBoxFlat.new()
var table_body := Panel.new()
var markers := {}
var hovered: TreeItem
var tip := Tooltip.new()
var status_icons := {}
var rows := {}
var dependencies := Tree.new()
var version_buttons := {}
var actions := {}
var tool_icons := {}
var over_status := false


func setup(model: Toolchain) -> void:
	tools = model
	_create_window()
	tools.state_changed.connect(_render_row)
	tools.version_changed.connect(func(key: String):
		if version_buttons.has(key):
			populate_versions.call_deferred(key)
	)


func _exit_tree() -> void:
	window.queue_free()


func _build_mode(compact: bool) -> void:
	if window.visible:
		window.hide()
	compact_build = compact
	for item in setup_controls:
		item.visible = not compact
	window.title = "Build C++" if compact else TITLE
	build_button.visible = busy or not compact
	if is_instance_valid(close_button):
		var footer := close_button.get_parent() as HBoxContainer
		if footer:
			footer.alignment = HBoxContainer.ALIGNMENT_CENTER if compact else HBoxContainer.ALIGNMENT_BEGIN
			close_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if compact else Control.SIZE_SHRINK_END


func show_build() -> void:
	_build_mode(true)
	_apply_spacing(output.get_parent())
	var available := EditorInterface.get_base_control().get_viewport_rect().size
	var size := Vector2(630, 310) * EditorInterface.get_editor_scale()
	window.min_size = Vector2i.ZERO
	window.popup_centered(Vector2i(size.min(available * 0.88)))


func show_installer() -> void:
	_build_mode(false)
	var version := Engine.get_version_info()
	summary.text = "Godot %d.%d   ·   %s   ·   %s" % [version.major, version.minor, OS.get_name(), Engine.get_architecture_name()]
	var available := EditorInterface.get_base_control().get_viewport_rect().size
	var preferred := Vector2(880, 750) * EditorInterface.get_editor_scale()
	var target := Vector2i(preferred.min(available * 0.88))
	# Leave room for the log on small displays.
	var scale := EditorInterface.get_editor_scale()
	var compact := target.y < 570 * scale
	var small := target.y < 460 * scale
	setup_controls[0].visible = not small
	output.custom_minimum_size.y = 50 if small else 50 * scale
	var weights := [30, 21, 12, 37] if target.x < 720 * EditorInterface.get_editor_scale() else [30, 18, 12, 40]
	for col in range(4):
		dependencies.set_column_expand_ratio(col, weights[col])
	output.get_parent().add_theme_constant_override("separation", roundi((10 if compact else 16) * EditorInterface.get_editor_scale()))
	subtitle.visible = not compact
	separator.visible = not compact
	var spacing := roundi((4 if compact else 8) * EditorInterface.get_editor_scale())
	for row in rows.values():
		row.custom_minimum_height = roundi((32 if small else (38 if compact else 48)) * scale)
	# Tree adds v_separation below its last item. Keep spacing inside each row.
	dependencies.add_theme_constant_override("v_separation", 0)
	dependencies.add_theme_constant_override("inner_item_margin_top", spacing)
	dependencies.add_theme_constant_override("inner_item_margin_bottom", spacing)
	_apply_spacing(output.get_parent())
	window.min_size = target
	window.popup_centered(target)
	_refresh_theme()


func _open_cache() -> void:
	if DirAccess.make_dir_recursive_absolute(tools.catalog.cache) == OK:
		OS.shell_open(tools.catalog.cache)
	else:
		status.text = "Cannot create " + tools.catalog.cache


func set_busy(value: bool) -> void:
	busy = value
	build_button.visible = busy or not compact_build
	for key in actions:
		_action_state(key)
	rescan.disabled = value
	progress.visible = value
	progress.indeterminate = value
	for button in folder_buttons.values() + version_buttons.values():
		button.disabled = value
	offline.disabled = value


func refresh_build(disabled: bool) -> void:
	var caption := "Cancel" if busy else "Build"
	var hint := "Cancel the current operation." if busy else "Build and verify the C++ project."
	build_button.disabled = disabled
	if build_button.disabled:
		hint = "Finishing…" if busy else "Install and check all dependencies to enable Build."
	for mode in ["normal", "hover"]:
		var suffix: String = "" if mode == "normal" else "_hover"
		build_button.remove_theme_stylebox_override(mode)
		build_button.remove_theme_color_override("font" + suffix + "_color")
		build_button.remove_theme_color_override("icon_" + mode + "_color")
		if not busy and not build_button.disabled:
			var fill := build_button.get_theme_stylebox(mode).duplicate() as StyleBoxFlat
			if fill:
				fill.bg_color = Color("2873bd") if mode == "normal" else Color("307fc7")
				fill.border_color = fill.bg_color
				build_button.add_theme_stylebox_override(mode, fill)
			build_button.add_theme_color_override("font" + suffix + "_color", Color.WHITE)
			build_button.add_theme_color_override("icon_" + mode + "_color", Color.WHITE)
	build_button.accessibility_name = caption
	build_button.accessibility_description = hint
	build_button.set_meta("hint", hint)
	button_icons[build_button] = "Stop" if busy else "Play"
	build_button.text = caption
	build_button.icon = EditorInterface.get_editor_theme().get_icon(button_icons[build_button], "EditorIcons")


func append_terminal(chunk: String) -> void:
	var line := output.get_line_count() - 1
	output.deselect()
	output.set_caret_line(line, false)
	output.set_caret_column(output.get_line(line).length(), false)
	output.insert_text_at_caret(chunk)
	output.call_deferred("adjust_viewport_to_caret")


func _make_picker() -> void:
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	picker.use_native_dialog = false
	picker.add_button("Use Automatic", true, "auto")
	picker.custom_action.connect(func(action):
		if action == "auto":
			picker.hide()
			if picking == "sdk":
				tools.sdk_paths.erase(tools.packages.sdk.folder)
			folder_selected.emit(picking, "", false)
	)
	picker.dir_selected.connect(_choose_directory)
	window.add_child(picker)
	install_prompt.title = "Choose installation folder"
	install_prompt.ok_button_text = "Use This Folder"
	install_prompt.dialog_autowrap = true
	install_prompt.confirmed.connect(func(): folder_selected.emit(picking, proposed, true))
	window.add_child(install_prompt)


func pick_folder(key: String) -> void:
	if busy:
		return
	tip.dismiss()
	picking = key
	picker.title = "Choose a folder for " + DEPS[key]
	var path: String = tools.choices.get(key, tools.folders.get(key, ""))
	if not path.is_empty() and not DirAccess.dir_exists_absolute(path):
		path = path.get_base_dir()
	if path.is_empty() or not DirAccess.dir_exists_absolute(path):
		path = ProjectSettings.globalize_path("res://")
	picker.current_dir = path
	picker.popup_centered_clamped(Vector2i(700, 480) * EditorInterface.get_editor_scale(), 0.85)


func _choose_directory(raw_path: String) -> void:
	if busy or not DEPS.has(picking):
		return
	picker.hide()
	var path := Toolchain.clean_path(raw_path).simplify_path()
	if not path.is_absolute_path() or not DirAccess.dir_exists_absolute(path):
		status.text = "Choose an existing folder."
		return
	var found := tools.resolve_choice(picking, path)
	if found != "":
		folder_selected.emit(picking, found, false)
		if found != path:
			status.text = "Found %s nearby. Path updated." % DEPS[picking]
			append_terminal("Found %s in %s\n" % [DEPS[picking], found])
		return
	if OS.get_name() != "Windows" and picking in ["python", "compiler"]:
		status.text = "Choose an installed %s folder on Linux." % DEPS[picking]
		return
	var name: String = tools.sdk_path().get_file() if picking == "sdk" else tools.packages[picking].folder
	proposed = path.path_join(name)
	var suffix := 2
	while DirAccess.dir_exists_absolute(proposed) or FileAccess.file_exists(proposed):
		proposed = path.path_join("%s-%d" % [name, suffix])
		suffix += 1
	var action := "NativeC++ will download and install it in this folder, using a cached copy if available."
	if offline.button_pressed:
		action = "Offline mode will only install a cached copy in this folder."
	install_prompt.dialog_text = "%s was not found nearby.\n\n%s\n%s\n\nClick Download to install." % [tools.packages[picking].label, action, proposed]
	install_prompt.popup_centered_clamped(Vector2i(560, 240) * EditorInterface.get_editor_scale(), 0.85)


func _marker(kind: String) -> Texture2D:
	var size := EditorInterface.get_editor_theme().get_icon("GuiOptionArrow", "EditorIcons").get_width()
	var token := kind + str(size)
	if not markers.has(token):
		var color: String = {"on":"70b5ff", "auto":"6688ab", "off":"898989"}[kind]
		var dot := "" if kind == "off" else '<circle cx="8" cy="8" r="3" fill="#%s"/>' % color
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><circle cx="8" cy="8" r="6.5" fill="none" stroke="#%s" stroke-width="1.5"/>%s</svg>' % [color, dot]
		var image := Image.new()
		image.load_svg_from_string(svg, size / 16.0)
		markers[token] = ImageTexture.create_from_image(image)
	return markers[token]


func _make_versions(key: String) -> void:
	if tools.version_options(key).is_empty():
		return
	var button := MenuButton.new()
	button.flat = true
	button.icon = EditorInterface.get_editor_theme().get_icon("GuiOptionArrow", "EditorIcons")
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.tooltip_text = "Choose a version for " + DEPS[key]
	tip.bind_button(button)
	var menu := button.get_popup()
	menu.max_size = Vector2i(4096, roundi(360 * EditorInterface.get_editor_scale()))
	menu.about_to_popup.connect(populate_versions.bind(key))
	menu.index_pressed.connect(func(index: int):
		var id: String = menu.get_item_metadata(index)
		if id != "unknown":
			version_selected.emit(key, id)
	)
	version_buttons[key] = button
	dependencies.add_child(button)
	populate_versions(key)


func _choice_label(key: String, id: String) -> String:
	if tools.installed_copies(key).has(id):
		return "%s (%s)" % [tools.installed_copies(key)[id], tools.installed_origin(id)]
	match id:
		"auto": return "Auto-pick"
		"local": return tools.local_tools[key][1]
		"unknown": return tools.dependency_name(key)
	var entry: Dictionary = tools.catalog.versions[key][id]
	return entry.get("menu", entry.get("label", tools.catalog.defaults[key].label))


func populate_versions(key: String) -> void:
	var menu: PopupMenu = version_buttons[key].get_popup()
	menu.clear()
	var automatic: bool = tools.selected_versions[key] == "auto"
	tools.keep_local(key)
	var ids := tools.version_options(key)
	var match_id: String = tools.catalog.latest[key]
	if automatic:
		var detected := tools.dependency_name(key)
		if tools.installed_copies(key).has(tools.folders.get(key, "")):
			match_id = tools.folders[key]
		elif not tools.alternatives.has(key) and "local" in ids and tools.identity_file(key) == tools.local_tools[key][0] and detected != tools.catalog.package(key, tools.catalog.latest[key]).label:
			match_id = "local"
		elif match_id not in ids:
			match_id = "unknown"
			ids.insert(1, match_id)
	ids.erase("auto")
	ids.sort_custom(func(a, b):
		var first := _choice_label(key, a)
		var second := _choice_label(key, b)
		var family_a := first.get_slice(" ", 0)
		var family_b := second.get_slice(" ", 0)
		if family_a != family_b:
			return family_a == "GCC" or (family_b != "GCC" and family_a < family_b)
		var order := first.get_slice(" ", 1).naturalnocasecmp_to(second.get_slice(" ", 1))
		if order != 0:
			return order > 0
		if a.is_absolute_path() and b.is_absolute_path():
			return a < b
		return a == "local" or a.is_absolute_path()
	)
	ids.push_front("auto")
	for id in ids:
		var label := _choice_label(key, id)
		var kind := "on" if id == tools.selected_versions[key] else ("auto" if automatic and id == match_id else "off")
		menu.add_icon_item(_marker(kind), label)
		var index := menu.item_count - 1
		menu.set_item_metadata(index, id)
		if id.is_absolute_path():
			menu.set_item_tooltip(index, id)
		elif id == "local":
			menu.set_item_tooltip(index, tools.local_tools[key][0])


func _add_action(key: String) -> void:
	var button := Button.new()
	button.toggle_mode = true
	button.clip_text = true
	button.pressed.connect(func():
		button.set_pressed_no_signal(false)
		if button.disabled:
			_action_state(key)
		else:
			install_requested.emit(key)
	)
	button.mouse_entered.connect(func():
		tip.dismiss()
		button.set_meta("hint", install_hint(key))
	)
	tip.bind_button(button)
	actions[key] = button
	dependencies.add_child(button)
	var icon := TextureRect.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tool_icons[key] = icon
	dependencies.add_child(icon)


func install_hint(key: String) -> String:
	if OS.get_name() != "Windows" and key in ["python", "compiler"]:
		return "Choose a trusted system installation."
	var pkg: Dictionary = tools.packages[key]
	if tools.states.get(key) == "Update Available" and not tools.alternatives.has(key):
		pkg = tools.catalog.package(key, tools.catalog.latest[key])
	var source := "Offline cache only" if tools.catalog.offline else "Cache or " + str(pkg.url).get_slice("/", 2)
	var check := "SHA-256 checked before extraction."
	if pkg.has("commit"):
		check = "Warning: No bundled archive hash. First download checks the SDK commit and API."
	return "%s · %s\n%s" % [pkg.label, source, check]


func _action_state(key: String) -> void:
	var state: String = rows[key].get_metadata(1)
	var button: Button = actions[key]
	var label := "Download"
	match state:
		"Downloaded":
			label = "Downloaded"
		"Not Responding":
			label = "Fix"
		"Update Available":
			var target: Dictionary = tools.packages[key] if tools.alternatives.has(key) else tools.catalog.package(key, tools.catalog.latest[key])
			label = "Rename folder" if tools.needs_folder_rename(key) else "Update to " + str(target.label).get_slice(" ", 1)
		"Checking", "Downloading", "Unpacking":
			label = state + "…"
	button.text = label
	button.set_pressed_no_signal(state == "Downloaded")
	button.disabled = busy or not tools.can_install(key)
	button.mouse_default_cursor_shape = Control.CURSOR_ARROW if button.disabled else Control.CURSOR_POINTING_HAND
	button.accessibility_description = DEPS[key] + " · " + state
	button.set_meta("hint_icon", rows[key].get_icon(0))
	button.set_meta("hint", install_hint(key))
	var dark := dependencies.get_theme_color("font_color").get_luminance() > 0.45
	var palette := [Color("243849"), Color("89c5ff")] if dark else [Color("dbeeff"), Color("165a95")]
	if state == "Downloaded":
		palette = [Color("252d29"), Color("91ad9b")] if dark else [Color("e6ece8"), Color("577063")]
	elif state == "Not Responding":
		palette = [Color("493c21"), Color("ffda78")] if dark else [Color("ffedbd"), Color("775000")]
	for mode in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var tile := StyleBoxFlat.new()
		tile.set_corner_radius_all(roundi(4 * EditorInterface.get_editor_scale()))
		tile.bg_color = palette[0]
		if state == "Downloaded":
			tile.set_border_width_all(maxi(1, roundi(EditorInterface.get_editor_scale())))
			tile.border_color = Color("3a4940") if dark else Color("c2d2c8")
		if mode == "hover":
			tile.bg_color = tile.bg_color.lerp(palette[1], 0.12)
		elif mode in ["pressed", "hover_pressed"]:
			tile.bg_color = tile.bg_color.lerp(palette[1], 0.21)
		button.add_theme_stylebox_override(mode, tile)
		var suffix: String = "" if mode == "normal" else "_" + mode
		button.add_theme_color_override("font" + suffix + "_color", palette[1])
	if state in ["Checking", "Downloading", "Unpacking"]:
		button.add_theme_stylebox_override("disabled", offline.get_theme_stylebox("pressed"))
		button.add_theme_color_override("font_disabled_color", EditorInterface.get_editor_theme().get_color("accent_color", "Editor"))


func _dependencies(layout: VBoxContainer) -> void:
	dependencies.resized.connect(_refresh_previews, CONNECT_DEFERRED)
	layout.add_child(dependencies)
	table_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	table_body.show_behind_parent = true
	dependencies.add_child(table_body)
	table_body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dependencies.columns = 4
	dependencies.hide_root = true
	dependencies.hide_folding = true
	dependencies.scroll_horizontal_enabled = false
	dependencies.scroll_vertical_enabled = false
	dependencies.focus_mode = Control.FOCUS_NONE
	tip.attach(window)
	dependencies.auto_tooltip = false
	dependencies.gui_input.connect(_table_input)
	dependencies.mouse_exited.connect(_hover.bind(null))
	window.visibility_changed.connect(_hover.bind(null))
	window.focus_exited.connect(_hover.bind(null))
	window.mouse_exited.connect(_hover.bind(null))
	var root := dependencies.create_item()
	for col in range(4):
		dependencies.set_column_clip_content(col, true)
		dependencies.set_column_expand_ratio(col, [31, 21, 13, 35][col])
	# A regular row keeps the header aligned with the same cell padding and font.
	table_header = _table_row(root)
	dependencies.draw.connect(_draw_table)
	for col in range(4):
		table_header.set_text(col, ["Dependency", "Action", "Elapsed", "Installation Path"][col])
	for key in DEPS:
		var item := _table_row(root)
		rows[key] = item
		item.set_metadata(0, key)
		item.set_metadata(1, "Checking")
		item.set_custom_color(3, Color.TRANSPARENT)
		item.set_text(0, tools.packages[key].label)
		_add_action(key)
		_make_versions(key)
		item.set_text(2, "—")
		item.set_text_overrun_behavior(3, TextServer.OVERRUN_TRIM_ELLIPSIS)
		var select := Button.new()
		select.add_theme_color_override("icon_hover_color", EditorInterface.get_editor_theme().get_color("accent_color", "Editor"))
		select.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		select.mouse_filter = Control.MOUSE_FILTER_STOP
		select.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		select.tooltip_text = "Choose a folder for " + DEPS[key]
		select.pressed.connect(pick_folder.bind(key))
		select.mouse_entered.connect(tip.dismiss)
		folder_buttons[key] = select
		dependencies.add_child(select)
		tip.bind_button(select)


func update_timer(key: String, seconds: float) -> void:
	rows[key].set_text(2, "%.2f s" % seconds)


func refresh_hover(key: String) -> void:
	if hovered == rows[key] and tip.visible:
		_show_tip()


func _render_row(key: String, seconds: float) -> void:
	var item: TreeItem = rows[key]
	item.set_text(0, tools.dependency_name(key))
	item.set_metadata(1, tools.states[key])
	_style_status(item)
	item.set_text(2, "—" if seconds < 0 else ("<0.01 s" if seconds < 0.005 else "%.2f s" % seconds))
	update_preview(key)
	dependencies.queue_redraw()
	if hovered == item:
		var path := folder(item)
		refresh_hover(key)
		dependencies.mouse_default_cursor_shape = Control.CURSOR_ARROW if not over_path or path.is_empty() else Control.CURSOR_POINTING_HAND


func _path_hint(key: String) -> String:
	var path := tools.visible_path(key)
	if not path.is_empty():
		if not folder(rows[key]).is_empty():
			return "Double-click to open folder\n" + path
		return path
	var dest := tools.destination(key)
	if dest.is_empty():
		return "Search system PATH"
	var target := folder(rows[key])
	if target != "":
		return "Double-click to open " + ("folder" if target == dest else "parent folder") + "\nDownload to " + dest
	return "Download to " + dest


func _place_folder_buttons() -> void:
	var scale := EditorInterface.get_editor_scale()
	for key in rows:
		var first := dependencies.get_item_area_rect(rows[key], 0)
		var logo: TextureRect = tool_icons[key]
		var right := first.end.x - (roundf(32 * scale) if version_buttons.has(key) else roundf(8 * scale))
		logo.position = Vector2(right - logo.size.x, first.get_center().y - logo.size.y / 2).round()
		var action: Button = actions[key]
		var col := dependencies.get_item_area_rect(rows[key], 1)
		var h := minf(col.size.y - 4 * scale, offline.size.y)
		action.size = Vector2(col.size.x - roundf(12 * scale), h)
		action.position = (col.get_center() - action.size / 2).round()
		if version_buttons.has(key):
			var arrow: MenuButton = version_buttons[key]
			arrow.size = Vector2(roundf(26 * scale), first.size.y)
			arrow.position = Vector2(first.end.x - arrow.size.x, first.position.y)
		var cell := dependencies.get_item_area_rect(rows[key], 3)
		var button: Button = folder_buttons[key]
		button.size = Vector2.ONE * action.size.y
		var spacer := rows[key].get_icon(3) as PlaceholderTexture2D
		if spacer and spacer.size.x != button.size.x:
			spacer.size = Vector2(button.size.x, spacer.size.y)
			update_preview.call_deferred(key)
		button.position = (cell.position + Vector2(roundf(4 * scale), (cell.size.y - h) / 2)).round()


func _table_row(root: TreeItem) -> TreeItem:
	var item := dependencies.create_item(root)
	for col in range(4):
		item.set_selectable(col, false)
		item.set_text_alignment(col, HORIZONTAL_ALIGNMENT_LEFT)
	return item


func folder(item: TreeItem) -> String:
	if not item or item == table_header:
		return ""
	var key: String = item.get_metadata(0)
	if item.get_metadata(1) not in Toolchain.INSTALLED:
		if tools.visible_path(key).is_empty():
			var dest := tools.destination(key)
			if dest != "" and DirAccess.dir_exists_absolute(dest):
				return dest
			if dest != "" and DirAccess.dir_exists_absolute(dest.get_base_dir()):
				return dest.get_base_dir()
		return ""
	var path: String = tools.alternatives.get(key, tools.folders.get(key, ""))
	if key == "sdk" and not tools.choices.has(key) and not tools.alternatives.has(key):
		# Fresh installs move out of a staging directory after the build.
		var installed := tools.sdk_path()
		if DirAccess.dir_exists_absolute(installed):
			return installed
	if path.is_absolute_path() and DirAccess.dir_exists_absolute(path):
		return path
	return ""


func _show_tip() -> void:
	if tip.source:
		tip.show_button()
	elif hovered and window.visible:
		if over_status:
			tip.display(hovered.get_metadata(1), hovered.get_icon(0))
		elif over_path:
			tip.display(_path_hint(hovered.get_metadata(0)), EditorInterface.get_editor_theme().get_icon("Folder", "EditorIcons"))
		else:
			tip.dismiss()


func _hover(item: TreeItem) -> void:
	if item == table_header:
		item = null
	if hovered == item:
		return
	hovered = item
	if not item:
		tip.dismiss()
	elif tip.visible:
		_show_tip()
	dependencies.mouse_default_cursor_shape = Control.CURSOR_ARROW


func preview_rect(item: TreeItem) -> Rect2:
	if not item or item == table_header:
		return Rect2()
	var cell := dependencies.get_item_area_rect(item, 3)
	var button: Button = folder_buttons[item.get_metadata(0)]
	var scale := EditorInterface.get_editor_scale()
	var x := button.position.x + button.size.x + roundf(5 * scale)
	var width := cell.end.x - x - roundf(4 * scale)
	var height := cell.size.y - 4 * scale
	return Rect2(x, cell.get_center().y - height / 2, maxf(0, width), height)


func _table_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		tip.pointer = dependencies.get_global_transform_with_canvas() * event.position
		var item := dependencies.get_item_at_position(event.position)
		var was_status := over_status
		var previous := over_path
		over_status = dependencies.get_column_at_position(event.position) == 0 and event.position.x <= 36 * EditorInterface.get_editor_scale()
		over_path = preview_rect(item).has_point(event.position)
		_hover(item)
		var clickable := over_path and not folder(hovered).is_empty()
		dependencies.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if clickable else Control.CURSOR_ARROW
		if hovered and (previous != over_path or was_status != over_status or ((over_status or over_path) and not tip.visible)):
			_show_tip()
		tip.reposition()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
		var item := dependencies.get_item_at_position(event.position)
		if not preview_rect(item).has_point(event.position):
			return
		tip.dismiss()
		var path := folder(item)
		if not path.is_empty() and reveal_folder.call(path, true) != OK:
			append_terminal("Could not open " + path + "\n")
		dependencies.accept_event()


func _status_icons(theme: Theme, size: int) -> void:
	status_icons["Downloaded"] = theme.get_icon("StatusSuccess", "EditorIcons")
	var symbols := {
		"Not Found": ["error_color", "M8 8l8 8m0-8-8 8"],
		"Update Available": ["accent_color", "M12 18V6m-5 5 5-5 5 5"],
		"Not Responding": ["warning_color", "M12 6v7m0 4v.2"],
		"Checking": ["accent_color", "M12 6v6l4 2"],
		"Downloading": ["accent_color", "M12 6v11m-5-5 5 5 5-5"],
		"Unpacking": ["accent_color", "M6 9l6-3 6 3-6 3-6-3zm0 5 6 3 6-3"],
	}
	var bg := theme.get_color("base_color", "Editor").to_html(false)
	for name in symbols:
		var color := theme.get_color(symbols[name][0], "Editor").to_html(false)
		color = {"Not Found":"ff646c", "Update Available":"63adff", "Not Responding":"ffce52"}.get(name, color)
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"><circle cx="12" cy="12" r="10.5" fill="#%s"/><path d="%s" fill="none" stroke="#%s" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>' % [color, symbols[name][1], bg]
		var image := Image.new()
		if image.load_svg_from_string(svg, size / 24.0) == OK:
			status_icons[name] = ImageTexture.create_from_image(image)


func _style_status(item: TreeItem) -> void:
	var state: String = item.get_metadata(1)
	item.set_icon(0, status_icons.get(state, status_icons["Checking"]))
	_action_state(item.get_metadata(0))


func _refresh_previews() -> void:
	for key in rows:
		update_preview(key)


func update_preview(key: String) -> void:
	var path := tools.visible_path(key)
	var item: TreeItem = rows[key]
	var font := dependencies.get_theme_font("font")
	var pixels := dependencies.get_theme_font_size("font_size")
	var width := preview_rect(item).size.x
	if tools.automatic_path(key, path):
		# The automatic label and its destination are drawn with separate colors.
		item.set_text(3, "")
		dependencies.queue_redraw()
		return
	item.set_text(3, fit_path(path, width, font, pixels))


func fit_path(path: String, width: float, font: Font, pixels: int) -> String:
	var fraction := 0.72 if path.begins_with(".cpp-deps/") or path.begins_with("native_game/") else 0.38
	if width > 0 and font.get_string_size(path, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels).x > width:
		# Keep the drive or root visible and give the final folder more room.
		var low := 0
		var high := path.length() - 1
		while low < high:
			var count := ceili((low + high) * 0.5)
			var head := mini(ceili(count * fraction), maxi(0, count - 1))
			var candidate := path.left(head) + "…" + path.right(count - head)
			if font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels).x <= width:
				low = count
			else:
				high = count - 1
		var first := mini(ceili(low * fraction), maxi(0, low - 1))
		return path.left(first) + "…" + path.right(low - first)
	return path


func _label(parent: Control, value: String) -> Label:
	var line := Label.new()
	line.text = value
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(line)
	return line


func _tool_icon(key: String, color: Color, size: int) -> Texture2D:
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><path d="%s" stroke="#%s" fill="none" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.85"/></svg>' % [ICON_PATHS[key], color.to_html(false)]
	var image := Image.new()
	if image.load_svg_from_string(svg, size / 24.0) != OK:
		return null
	return ImageTexture.create_from_image(image)


func _section_icon(parent: HBoxContainer) -> TextureRect:
	var icon := TextureRect.new()
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	parent.add_child(icon)
	return icon


func cell_rect(item: TreeItem, col: int) -> Rect2:
	var cell := dependencies.get_item_area_rect(item, col)
	var gap := dependencies.get_theme_stylebox("panel").content_margin_top
	var inset := maxf(1, roundf(gap / 4))
	var left := cell.position.x + inset if col > 0 else 0.0
	var right := cell.end.x - inset if col < 3 else dependencies.size.x
	return Rect2(left, 0, right - left, cell.end.y - gap)


func _row_divider(item: TreeItem) -> Rect2:
	var row := dependencies.get_item_area_rect(item, 0)
	var inset := dependencies.get_theme_stylebox("panel").content_margin_top
	return Rect2(inset, row.end.y - 1, dependencies.size.x - 2 * inset, 1)


func _draw_path(key: String, font: Font, pixels: int, ink: Color) -> void:
	var rect := preview_rect(rows[key])
	var base := roundf(rect.get_center().y + (font.get_ascent(pixels) - font.get_descent(pixels)) / 2)
	var dest := tools.destination(key)
	if key == "sdk" and tools.folders.get(key, "") != "":
		dest = Toolchain.clean_path(tools.folders[key]).trim_suffix("/")
	var hint := "System PATH"
	if not dest.is_empty():
		var folder := dest.get_base_dir().get_file() if key == "sdk" else "Cache"
		hint = folder.path_join(dest.get_file())
		hint = fit_path(hint, rect.size.x, font, pixels)
	var label := "Automatic"
	var preview: String = rows[key].get_text(3)
	if not preview.is_empty():
		hint = preview
		label = "Install to" if tools.pending.has(key) else ("Custom" if tools.choices.has(key) else "Detected")
	var accent := Color("72b7ff") if ink.get_luminance() > 0.45 else Color("1764af")
	var line := font.get_height(pixels)
	if rect.size.x <= 0:
		return
	base -= roundf(line / 2)
	dependencies.draw_string(font, Vector2(rect.position.x, base), label, HORIZONTAL_ALIGNMENT_LEFT, rect.size.x, pixels, accent)
	dependencies.draw_string(font, Vector2(rect.position.x, base + line), hint, HORIZONTAL_ALIGNMENT_LEFT, rect.size.x, pixels, Color(ink, 0.82))


func _draw_table() -> void:
	# Share divider coordinates with the highlight so the visible gaps stay equal.
	var guide := dependencies.get_theme_color("guide_color")
	# Keep native column geometry, but leave a transparent gap above the rows.
	var top := dependencies.get_item_area_rect(rows.python, 0).position.y
	table_body.offset_top = top
	_place_folder_buttons()
	for item in rows.values():
		if item.get_next() != null:
			dependencies.draw_rect(_row_divider(item), guide)
	var font := dependencies.get_theme_font("font")
	var size := dependencies.get_theme_font_size("font_size")
	var ink := dependencies.get_theme_color("font_color")
	for key in rows:
		_draw_path(key, font, size, ink)
	for col in range(4):
		var rect := cell_rect(table_header, col)
		dependencies.draw_style_box(header_box, rect)
		var x := dependencies.get_item_area_rect(table_header, col).position.x + dependencies.get_theme_constant("inner_item_margin_left")
		var baseline := rect.get_center().y + (font.get_ascent(size) - font.get_descent(size)) / 2
		dependencies.draw_string(font, Vector2(x, roundf(baseline)), table_header.get_text(col), table_header.get_text_alignment(col), rect.end.x - x, size, ink)


func _style_table(theme: Theme) -> void:
	var scale := EditorInterface.get_editor_scale()
	var base := theme.get_color("base_color", "Editor")
	var ink := theme.get_color("font_color", "Editor")
	var frame := StyleBoxFlat.new()
	frame.draw_center = false
	frame.set_corner_radius_all(roundi(9 * scale))
	frame.content_margin_left = roundi(8 * scale)
	frame.content_margin_right = frame.content_margin_left
	frame.content_margin_top = roundi(4 * scale)
	frame.content_margin_bottom = 0
	dependencies.add_theme_stylebox_override("panel", frame)
	dependencies.add_theme_constant_override("inner_item_margin_left", roundi(8 * scale))
	header_box.bg_color = base.darkened(0.15)
	header_box.set_corner_radius_all(roundi(5 * scale))
	table_body.add_theme_stylebox_override("panel", header_box.duplicate())
	header_box.bg_color = base.darkened(0.32 if ink.get_luminance() > 0.45 else 0.20)
	for col in range(4):
		table_header.set_custom_color(col, Color.TRANSPARENT)
	# Only buttons provide hover feedback.
	for style in ["hovered", "hovered_dimmed", "selected", "selected_focus", "cursor", "cursor_unfocused"]:
		dependencies.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	dependencies.add_theme_constant_override("draw_guides", 0)
	dependencies.add_theme_color_override("guide_color", Color(ink, 0.09))


# Center the caption in the space remaining after the icon.
func _align_button(button: Button) -> void:
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.accessibility_name = button.text
	var content := HBoxContainer.new()
	content.alignment = BoxContainer.ALIGNMENT_CENTER
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(content)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var icon := TextureRect.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	content.add_child(icon)
	var caption := Label.new()
	caption.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	caption.text = button.text
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(caption)
	button.text = ""
	button.draw.connect(func():
		var state: String = ["", "_pressed", "_hover", "_disabled", "_hover_pressed"][button.get_draw_mode()]
		caption.self_modulate = button.get_theme_color("font" + state + "_color")
		icon.self_modulate = button.get_theme_color("icon" + ("_normal" if state == "" else state) + "_color")
	)


func _style_toolbar(theme: Theme, accent: Color, dark: bool) -> void:
	var base := theme.get_color("base_color", "Editor")
	var active := base.darkened(0.30) if dark else Color.WHITE.lerp(accent, 0.13)
	var highlighted := active.lerp(base.lightened(0.24), 0.34) if dark else active.lerp(accent, 0.10)
	var normal := theme.get_stylebox("normal", "Button")
	for state in ["pressed", "hover_pressed"]:
		# Copy the native geometry so pressing a button never moves its label.
		var box := normal.duplicate() as StyleBoxFlat
		if not box:
			box = StyleBoxFlat.new()
			box.set_corner_radius_all(roundi(4 * EditorInterface.get_editor_scale()))
			for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
				box.set_content_margin(side, normal.get_margin(side))
		box.bg_color = active if state == "pressed" else highlighted
		box.draw_center = true
		box.border_color = box.bg_color
		if state == "hover_pressed":
			for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
				box.set_content_margin(side, normal.get_margin(side))
			box.set_border_width_all(maxi(1, roundi(EditorInterface.get_editor_scale())))
			box.border_color = highlighted.lerp(accent, 0.38)
		for button in toolbar.get_children():
			var style := box
			if button == offline and state == "hover_pressed":
				style = box.duplicate() as StyleBoxFlat
				style.set_border_width_all(0)
			button.add_theme_stylebox_override(state, style)
			button.add_theme_color_override("font_" + state + "_color", accent)
			button.add_theme_color_override("icon_" + state + "_color", accent)
	var line := StyleBoxLine.new()
	line.color = Color(theme.get_color("font_color", "Editor"), 0.16)
	line.thickness = 1
	separator.add_theme_stylebox_override("separator", line)


func _style_row_tip(theme: Theme, accent: Color, dark: bool) -> void:
	var scale := EditorInterface.get_editor_scale()
	var base := theme.get_color("base_color", "Editor")
	var ink := theme.get_color("font_color", "Editor")
	var panel := StyleBoxFlat.new()
	panel.bg_color = base.darkened(0.35) if dark else base.lightened(0.75)
	panel.border_color = panel.bg_color.lerp(ink, 0.23)
	panel.set_border_width_all(maxi(1, roundi(scale)))
	panel.set_corner_radius_all(roundi(6 * scale))
	panel.shadow_color = Color(0, 0, 0, 0.24 if dark else 0.12)
	panel.shadow_size = roundi(4 * scale)
	panel.shadow_offset = Vector2(0, roundf(2 * scale))
	panel.content_margin_left = roundf(10 * scale)
	panel.content_margin_right = panel.content_margin_left
	panel.content_margin_top = roundf(6 * scale)
	panel.content_margin_bottom = panel.content_margin_top
	var popup_theme := Theme.new()
	popup_theme.set_stylebox("panel", "TooltipPanel", panel)
	popup_theme.set_color("font_color", "TooltipLabel", ink)
	var text_size := roundi(theme.get_font_size("main_size", "EditorFonts") * 0.93)
	popup_theme.set_font_size("font_size", "TooltipLabel", text_size)
	var frame := panel.duplicate() as StyleBoxFlat
	frame.shadow_size = 0
	for selector in version_buttons.values():
		var popup: PopupMenu = selector.get_popup()
		popup.transparent = true
		popup.transparent_bg = true
		popup.add_theme_stylebox_override("panel", frame)
		popup.theme = popup_theme
	tip.theme = theme
	tip.add_theme_stylebox_override("panel", panel)
	tip.icon_rect.texture = theme.get_icon("Folder", "EditorIcons")
	tip.icon_rect.size = tip.icon_rect.texture.get_size()
	tip.icon_rect.modulate = accent
	tip.label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	tip.label.add_theme_color_override("font_color", ink)
	tip.label.add_theme_font_size_override("font_size", text_size)
	if tip.visible:
		_show_tip()


func _refresh_theme() -> void:
	var theme := EditorInterface.get_editor_theme()
	var size := theme.get_icon("Tools", "EditorIcons").get_width()
	var dark := theme.get_color("font_color", "Editor").get_luminance() > 0.45
	var accent := theme.get_color("accent_color", "Editor")
	var main_size := theme.get_font_size("main_size", "EditorFonts")
	var band := heading.get_parent().get_parent() as PanelContainer
	var backdrop := StyleBoxEmpty.new()
	backdrop.set_content_margin_all(roundf(9 * EditorInterface.get_editor_scale()))
	band.add_theme_stylebox_override("panel", backdrop)
	heading.add_theme_font_size_override("font_size", roundi(main_size * 1.43))
	summary.add_theme_font_size_override("font_size", roundi(main_size * 0.86))
	summary.add_theme_color_override("font_color", Color(theme.get_color("font_color", "Editor"), 0.58))
	title_icon.texture = _tool_icon("package", accent, roundi(size * 1.5))
	log_icon.texture = _tool_icon("log", accent, size)
	_style_table(theme)
	_status_icons(theme, size)
	_style_toolbar(theme, accent, dark)
	_style_row_tip(theme, accent, dark)
	_style_controls(theme, size)
	_style_rows(theme, size, dark, accent)
	var face := "output_source" if theme.has_font("output_source", "EditorFonts") else "source"
	output.add_theme_font_override("font", theme.get_font(face, "EditorFonts"))
	output.add_theme_font_size_override("font_size", theme.get_font_size(face + "_size", "EditorFonts"))
	status.add_theme_color_override("font_color", accent)
	for button in button_icons:
		if button.get_parent() != toolbar:
			button.icon = theme.get_icon(button_icons[button], "EditorIcons")


func _style_rows(theme: Theme, size: int, dark: bool, accent: Color) -> void:
	var colors := {
		"python": Color("ffcd69") if dark else Color("996300"),
		"compiler": theme.get_color("accent_color", "Editor"),
		"sdk": Color("7fd3ee") if dark else Color("087493"),
		"scons": Color("bca5ff") if dark else Color("7446b7"),
	}
	var folder_icon := theme.get_icon("Folder", "EditorIcons")
	var ink := Color.WHITE if dark else Color.BLACK
	var fills := {"normal": Color(ink, 0.12), "hover": Color(ink, 0.22), "disabled": Color(ink, 0.04),
		"pressed": Color(accent, 0.28), "hover_pressed": Color(accent, 0.28)}
	for state in fills:
		var tile := StyleBoxFlat.new()
		tile.set_corner_radius_all(roundi(4 * EditorInterface.get_editor_scale()))
		tile.bg_color = fills[state]
		for button in folder_buttons.values():
			button.add_theme_stylebox_override(state, tile)
	for key in rows:
		var item: TreeItem = rows[key]
		tool_icons[key].texture = _tool_icon(key, colors[key], size)
		tool_icons[key].size = Vector2.ONE * size
		folder_buttons[key].icon = folder_icon
		folder_buttons[key].add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		var spacer := PlaceholderTexture2D.new()
		spacer.size = Vector2(roundf(offline.get_theme_stylebox("normal").get_minimum_size().y + offline.get_theme_font("font").get_height(offline.get_theme_font_size("font_size"))), folder_icon.get_height())
		item.set_icon(3, spacer)
		item.set_icon_modulate(3, Color.TRANSPARENT)
		_style_status(item)


func _style_controls(theme: Theme, size: int) -> void:
	for button: Button in toolbar.get_children():
		var content := button.get_child(0) as HBoxContainer
		var icon := content.get_child(0) as TextureRect
		var caption := content.get_child(1) as Label
		icon.texture = _tool_icon("offline", theme.get_color("font_color", "Editor"), size) if button == offline else theme.get_icon(button_icons[button], "EditorIcons")
		var scale := EditorInterface.get_editor_scale()
		content.offset_left = roundf(8 * scale)
		content.offset_right = -content.offset_left
		content.add_theme_constant_override("separation", roundi(3 * scale))
		caption.add_theme_color_override("font_color", Color.WHITE)
		caption.add_theme_font_override("font", button.get_theme_font("font"))
		caption.add_theme_font_size_override("font_size", button.get_theme_font_size("font_size"))
		var minimum := content.get_combined_minimum_size()
		var font := button.get_theme_font("font")
		var font_size := button.get_theme_font_size("font_size")
		var reserve := icon.texture.get_width() + content.get_theme_constant("separation")
		var available := floorf((window.size.x - 4 * roundf(5 * scale) - 3 * toolbar.get_theme_constant("separation")) / 4) - reserve - 2 * content.offset_left
		while font_size > roundi(11 * scale) and font.get_string_size("Open Project", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > available:
			font_size -= 1
		caption.add_theme_font_size_override("font_size", font_size)
		minimum.x = reserve + ceilf(font.get_string_size(caption.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		minimum.x += 2 * content.offset_left
		minimum.y += button.get_theme_stylebox("normal").get_minimum_size().y
		button.custom_minimum_size = minimum


func _apply_spacing(layout: VBoxContainer) -> void:
	# Keep section margins separate from native control spacing.
	var gap := 2 * roundi(5 * EditorInterface.get_editor_scale())
	var panel := EditorInterface.get_editor_theme().get_stylebox("panel", "AcceptDialog").duplicate() as StyleBox
	panel.set_content_margin_all(gap)
	# Paint the header as part of the dialog background, beyond the scroll clip.
	if panel is StyleBoxFlat:
		var theme := EditorInterface.get_editor_theme()
		var dark := theme.get_color("font_color", "Editor").get_luminance() > 0.45
		panel.border_color = theme.get_color("base_color", "Editor").darkened(0.48 if dark else 0.12)
		panel.set_border_width_all(0)
		panel.corner_radius_top_left = 0
		panel.corner_radius_top_right = 0
		if layout.get_child(0).visible:
			panel.border_width_top = gap + ceili(layout.get_child(0).get_combined_minimum_size().y)
	window.add_theme_stylebox_override("panel", panel)
	window.add_theme_constant_override("buttons_separation", gap)
	var spacing := 16 if subtitle.visible else 10
	if not layout.get_child(0).visible and not compact_build:
		spacing = 3
	layout.add_theme_constant_override("separation", roundi(spacing * EditorInterface.get_editor_scale()))
	separator.add_theme_constant_override("separation", 1)
	# Avoid adding the theme's internal label margins to the gap.
	var empty := StyleBoxEmpty.new()
	for label in layout.find_children("*", "Label", true, false):
		label.add_theme_stylebox_override("normal", empty)


func _toolbar_button(text: String, icon: String, hint: String) -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = hint
	button_icons[button] = icon
	toolbar.add_child(button)
	_align_button(button)
	tip.bind_button(button)
	return button


func _open_project() -> void:
	var path := ProjectSettings.globalize_path("res://native_game")
	reveal_folder.call(path if DirAccess.dir_exists_absolute(path) else ProjectSettings.globalize_path("res://"), true)


func _create_window() -> void:
	# Composite popup corners over the dialog even on opaque native windows.
	window.gui_embed_subwindows = true
	for part in ["embedded_border", "embedded_unfocused_border"]:
		var frame := EditorInterface.get_editor_theme().get_stylebox(part, "Window").duplicate() as StyleBoxFlat
		if frame:
			frame.border_color = EditorInterface.get_editor_theme().get_color("base_color", "Editor").darkened(0.42)
			window.add_theme_stylebox_override(part, frame)
	window.title = TITLE
	window.get_ok_button().text = "Close"
	window.get_ok_button().accessibility_description = "Close this window without stopping the build."
	close_button = window.get_ok_button()
	window.exclusive = false
	EditorInterface.get_base_control().add_child(window)
	# Wrapped labels initially have zero available width. Keep their transient
	# minimum height out of the dialog's size calculation.
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	window.add_child(scroll)
	var layout := VBoxContainer.new()
	layout.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(layout)
	var band := PanelContainer.new()
	layout.add_child(band)
	var header := HBoxContainer.new()
	band.add_child(header)
	title_icon = _section_icon(header)
	heading.text = "Dependency Installer"
	heading.theme_type_variation = "HeaderMedium"
	header.add_child(heading)
	summary = _label(header, "")
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	subtitle = _label(layout, "Detects the C++ dependencies your project needs and installs any that are missing.")
	_dependencies(layout)
	layout.add_child(toolbar)
	offline = _toolbar_button("Offline", "", "Skip downloads and use only local files.")
	offline.toggle_mode = true
	offline.toggled.connect(func(enabled: bool): tools.catalog.set_offline(enabled, window.visible))
	offline.button_pressed = EditorInterface.get_editor_settings().get_project_metadata(CACHE_KEY, "offline", false)
	_toolbar_button("Open Cache", "Folder", "View downloaded tools and build logs.").pressed.connect(_open_cache)
	_toolbar_button("Open Project", "Filesystem", "Open native_game, or the project folder before the first build.").pressed.connect(_open_project)
	rescan = _toolbar_button("Rescan", "Reload", "Search the selected folders again and retest installed tools.")
	rescan.pressed.connect(rescan_requested.emit)
	build_button = window.add_button("Build", true, "build")
	# Keep the dialog's three native spacers while fixing the order on every OS.
	var close := window.get_ok_button()
	if build_button.get_index() > close.get_index():
		var footer := close.get_parent()
		var right := build_button.get_index()
		footer.move_child(build_button, close.get_index())
		footer.move_child(close, right)
	build_button.disabled = true
	button_icons[build_button] = "Play"
	build_button.pressed.connect(build_requested.emit)
	_make_picker()
	layout.add_child(separator)
	setup_controls.assign(layout.get_children())
	var log_header := HBoxContainer.new()
	layout.add_child(log_header)
	log_icon = _section_icon(log_header)
	var caption := Label.new()
	caption.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	caption.text = "Build log"
	caption.theme_type_variation = "HeaderSmall"
	log_header.add_child(caption)
	status = _label(log_header, "")
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var copy := Button.new()
	copy.flat = true
	button_icons[copy] = "ActionCopy"
	copy.tooltip_text = "Copy the build log to the clipboard."
	copy.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	copy.pressed.connect(func(): DisplayServer.clipboard_set(output.text))
	log_header.add_child(copy)
	progress.show_percentage = false
	progress.visible = false
	layout.add_child(progress)
	output.editable = false
	output.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	output.custom_minimum_size.y = 50 * EditorInterface.get_editor_scale()
	layout.add_child(output)
	tip.bind_button(copy)
	var refresh := func():
		_refresh_theme()
		_apply_spacing(layout)
	refresh.call()
	EditorInterface.get_base_control().theme_changed.connect(refresh)
