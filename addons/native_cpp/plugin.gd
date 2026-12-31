@tool
extends EditorPlugin

const MENU := "NativeC++…"
const BASE := "res://addons/native_cpp/"
const EXT := "res://native_game/game.gdextension"
const CACHE_KEY := "native_cpp_v01"

var window: AcceptDialog
var heading: Label
var title_icon: TextureRect
var log_icon: TextureRect
var summary: Label
var subtitle: Label
var separator: HSeparator
var button_icons := {}
var status: Label
var output: TextEdit
var progress: ProgressBar
var build_button: Button
var offline: Button
var rescan: Button
var downloaded_this_run := false
var folders := {}
var folder_buttons := {}
var choices := {}
var sdk_paths := {}
var pending := {}
var picking := ""
var proposed := ""
var picker: FileDialog
var install_prompt: ConfirmationDialog
var over_path := false
var reveal_folder := OS.shell_show_in_file_manager
var table_header: TreeItem
var header_box := StyleBoxFlat.new()
var table_body: Panel
var local_tools := {}
var markers := {}
var hovered: TreeItem
var row_tip: Panel
var tip_icon: TextureRect
var tip_button: Button
var tip_label: Label
var tip_delay: Timer
var tip_pointer := Vector2.ZERO
var status_icons := {}
var custom_bin := ""
var custom_python := ""
var request: HTTPRequest
var packages: Dictionary
var cache: String
var job := ""
var python := ""
var python_queue: Array[String] = []
var probe_marker := ""
var probe_started := 0
var api_hash: String
var pid := -1
var busy := false
var was_loaded := false
var scanning := false
var scan_started := false
var elapsed := 0.0
var timer := 0.0
var next_batch := 0
var downloading := false
var stopping := false


const ICON_PATHS := {
	"package": "M12 2 2.8 7v10l9.2 5 9.2-5V7L12 2ZM3 7l9 5 9-5M12 12v10M7.5 4.5l9.1 5",
	"log": "m4 5 7 7-7 7m9-1h8",
	"python": "M6 6V4q0-2 3-2h6q3 0 3 3v4q0 3-3 3H9q-4 0-4 4v1q-3 0-3-3v-4q0-3 3-3h7m6 11v2q0 2-3 2H9q-3 0-3-3v-4q0-3 3-3h6q4 0 4-4V7q3 0 3 3v4q0 3-3 3h-7M9 4.5h.3M15 19.5h.3",
	"compiler": "m7 6-6 6 6 6m10-12 6 6-6 6M14 3l-4 18",
	"sdk": "M4 9 2 6l3-3 3 3 2-4h4l2 4 3-3 3 3-2 3 1 9-4 3H7l-4-3 1-9ZM8 11v2m8-2v2m-4-2v4m-8 2h4l1 2h6l1-2h4",
	"scons": "m12 3 10 5-10 5L2 8l10-5ZM2 12l10 5 10-5M2 16l10 5 10-5",
	"offline": "M2 2l20 20M2 9q1-1 3-2m4-2q7-1 13 4M5 13q2-2 4-2m5-1 5 3M9 17q3-2 6 0m-3 3h.1",
}
const DEPS := {"python":"Python", "compiler":"C++ compiler", "sdk":"godot-cpp", "scons":"SCons"}
var rows := {}
var active := ""
var started := 0
var seen := 0
var retried_wheel := false
var stopped_at := 0
var python_source := "Installed"
var dependencies: Tree


var defaults: Dictionary
var versions: Dictionary
var latest := {}
var releases := {}
var fetching := {}
var checked := {}
var selected_versions := {}
var version_buttons := {}
var identities := {}
var default_api: String


func _package(key: String, id: String) -> Dictionary:
	return defaults[key].merged(versions[key].get(id, {}), true)


func _newest(key: String) -> String:
	if key in ["compiler", "python"] and OS.get_name() != "Windows":
		return "default"
	var best := "default"
	var number := ""
	for id in versions[key]:
		var label: String = _package(key, id).label
		if key == "compiler" and not label.begins_with("GCC "):
			continue
		var v := label.get_slice(" ", 1)
		if key == "sdk" and int(v.get_slice(".", 1)) > Engine.get_version_info().minor:
			continue
		if number.is_empty() or v.naturalnocasecmp_to(number) > 0:
			number = v
			best = id
	return best


func _write_catalog(directory: String) -> void:
	if not releases.is_empty():
		var file := FileAccess.open(directory.path_join("catalog.json"), FileAccess.WRITE)
		if file:
			file.store_string(JSON.stringify(releases))


func _add_version(args: PackedStringArray, key: String, installing := false) -> void:
	var id: String = selected_versions[key]
	if id == "local":
		return
	if id == "auto":
		if key in ["compiler", "python"] and (OS.get_name() != "Windows" or (not installing and not _automatic_path(key, folders.get(key, "")))):
			return
		id = latest[key]
	if id != "default" or key in ["compiler", "python"]:
		args.append_array(["--" + key + "-version", id])


func _supported_host() -> bool:
	var v := Engine.get_version_info()
	return v.major == 4 and v.minor >= 5 and not OS.has_feature("double") and Engine.get_architecture_name() == "x86_64" and OS.get_name() in ["Windows", "Linux"]


func _version_options(key: String) -> Array:
	if not _supported_host():
		return []
	var ids := ["auto"]
	if key not in ["python", "compiler"] or OS.get_name() == "Windows":
		ids.append_array(versions[key].keys())
	if local_tools.has(key) and FileAccess.file_exists(local_tools[key][0]):
		ids.insert(1, "local")
	return ids


func _load_versions() -> void:
	defaults = packages.duplicate(true)
	default_api = api_hash
	versions = JSON.parse_string(FileAccess.get_file_as_string(BASE + "versions.json"))
	var settings := EditorInterface.get_editor_settings()
	_import_catalog()
	# Preserve old project-only entries without publishing project metadata to other projects.
	var legacy: Dictionary = settings.get_project_metadata(CACHE_KEY, "release_history", {})
	for key in DEPS:
		if legacy.has(key):
			if not releases.has(key):
				releases[key] = {}
			releases[key].merge(legacy[key])
	for key in DEPS:
		versions[key].merge(releases.get(key, {}))
		latest[key] = _newest(key)
	sdk_paths = settings.get_project_metadata(CACHE_KEY, "sdk_paths", {}).duplicate()
	local_tools = settings.get_project_metadata(CACHE_KEY, "local_tools", {}).duplicate(true)
	var saved: Dictionary = settings.get_project_metadata(CACHE_KEY, "versions", {})
	identities = settings.get_project_metadata(CACHE_KEY, "identities", {}).duplicate()
	for key in DEPS:
		var fallback := "auto"
		var id: String = saved.get(key, fallback)
		_apply_version(key, id if id in _version_options(key) else fallback)


func _apply_version(key: String, id: String) -> void:
	selected_versions[key] = id
	packages[key] = _package(key, latest[key] if id == "auto" else id)
	if key == "sdk":
		api_hash = packages.sdk.get("api_sha256", default_api)
	if version_buttons.has(key):
		# Refresh after the popup has finished dispatching the choice.
		_populate_versions.call_deferred(key)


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


func _keep_local(key: String) -> void:
	if key not in ["python", "compiler"] or selected_versions[key] != "auto":
		return
	var exe := _identity_file(key)
	if exe == "" or not FileAccess.file_exists(exe):
		return
	var label := _dependency_name(key)
	if label.ends_with("(auto)") or label == _package(key, latest[key]).label:
		return
	local_tools[key] = [exe, label]
	EditorInterface.get_editor_settings().set_project_metadata(CACHE_KEY, "local_tools", local_tools.duplicate(true))


func _make_versions(key: String) -> void:
	var ids := _version_options(key)
	if ids.is_empty():
		return
	var button := MenuButton.new()
	button.flat = true
	button.icon = EditorInterface.get_editor_theme().get_icon("GuiOptionArrow", "EditorIcons")
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.tooltip_text = "Choose a version for " + DEPS[key]
	_connect_tip(button)
	var menu := button.get_popup()
	menu.max_size = Vector2i(4096, roundi(360 * EditorInterface.get_editor_scale()))
	menu.about_to_popup.connect(_populate_versions.bind(key))
	menu.index_pressed.connect(func(index: int):
		var id: String = menu.get_item_metadata(index)
		if id != "unknown":
			_select_version(key, id)
	)
	version_buttons[key] = button
	dependencies.add_child(button)
	_populate_versions(key)


func _choice_label(key: String, id: String) -> String:
	match id:
		"auto": return "Auto-pick"
		"local": return local_tools[key][1]
		"unknown": return _dependency_name(key)
	var entry: Dictionary = versions[key][id]
	return entry.get("menu", entry.get("label", defaults[key].label))


func _populate_versions(key: String) -> void:
	var menu: PopupMenu = version_buttons[key].get_popup()
	menu.clear()
	var automatic: bool = selected_versions[key] == "auto"
	_keep_local(key)
	var ids := _version_options(key)
	var match_id: String = latest[key]
	if automatic:
		var detected := _dependency_name(key)
		if not alternatives.has(key) and "local" in ids and _identity_file(key) == local_tools[key][0] and detected != _package(key, latest[key]).label:
			match_id = "local"
		elif match_id not in ids:
			match_id = "unknown"
		if match_id == "unknown":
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
		return a == "local" and b != "local" if order == 0 else order > 0
	)
	ids.push_front("auto")
	for id in ids:
		var label := _choice_label(key, id)
		var kind := "on" if id == selected_versions[key] else ("auto" if automatic and id == match_id else "off")
		menu.add_icon_item(_marker(kind), label)
		var index := menu.item_count - 1
		menu.set_item_metadata(index, id)
		if id == "local":
			menu.set_item_tooltip(index, local_tools[key][0])


func _select_version(key: String, id: String) -> void:
	if busy or id not in _version_options(key):
		return
	if id == selected_versions[key] and id != "auto" and not choices.has(key):
		return
	_keep_local(key)
	if key == "sdk" and choices.has(key) and not pending.has(key) and folders.get(key, "") == choices[key]:
		sdk_paths[packages.sdk.folder] = choices[key]
	_apply_version(key, id)
	if id == "local":
		_set_choice(key, str(local_tools[key][0]).get_base_dir(), false, true)
		return
	# An old path or pending installation never authorizes a different download.
	_set_choice(key, "", false)
	if id != "auto":
		status.text = "%s selected." % packages[key].label


func _sdk_path() -> String:
	return ProjectSettings.globalize_path("res://native_game/" + str(packages.sdk.get("project_folder", "godot-cpp")))


func _identity_file(key: String) -> String:
	var base: String = folders.get(key, "")
	if base == "":
		return ""
	if key == "python":
		return _clean_path(custom_python) if custom_python != "" else _python_file(base)
	return base.path_join("g++.exe" if OS.get_name() == "Windows" else "g++")


func _remember_name(key: String, source: String) -> void:
	var name_file := source.path_join(key + ".name")
	var exe := _identity_file(key)
	if exe != "" and FileAccess.file_exists(name_file) and FileAccess.file_exists(exe):
		identities[key] = [exe, FileAccess.get_modified_time(exe), FileAccess.get_file_as_string(name_file)]
		_keep_local(key)
		EditorInterface.get_editor_settings().set_project_metadata(CACHE_KEY, "identities", identities)


func _dependency_name(key: String) -> String:
	if selected_versions[key] == "local":
		return local_tools[key][1]
	if key in ["sdk", "scons"] or selected_versions[key] != "auto" or pending.has(key):
		return packages[key].label
	var base: String = folders.get(key, "")
	if OS.get_name() == "Windows":
		var portable := cache.path_join(packages[key].folder)
		if key == "compiler":
			portable = portable.path_join("bin")
		if base == "" or base == portable:
			return packages[key].label
	var known: Array = identities.get(key, [])
	var exe := _identity_file(key)
	if known.size() == 3 and known[0] == exe and FileAccess.file_exists(exe) and known[1] == FileAccess.get_modified_time(exe):
		return known[2]
	# Show a filesystem hint until the asynchronous check returns.
	if key == "compiler" and base != "":
		var gcc := base.get_base_dir().path_join("lib/gcc/x86_64-w64-mingw32")
		if DirAccess.dir_exists_absolute(gcc):
			var builds := DirAccess.get_directories_at(gcc)
			if builds.size() == 1 and builds[0].replace(".", "").is_valid_int():
				return "GCC " + builds[0]
	return "Python (auto)" if key == "python" else "g++ (auto)"


var actions := {}
var tool_icons := {}
var over_status := false
var only := ""
var audits := {}
var alternatives := {}


func _add_action(key: String) -> void:
	var button := Button.new()
	button.toggle_mode = true
	button.clip_text = true
	button.pressed.connect(_install_row.bind(key))
	button.mouse_entered.connect(_hide_row_tip)
	actions[key] = button
	dependencies.add_child(button)
	var icon := TextureRect.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tool_icons[key] = icon
	dependencies.add_child(icon)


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
			var target: Dictionary = packages[key] if alternatives.has(key) else _package(key, latest[key])
			label = "Update to " + str(target.label).get_slice(" ", 1)
		"Checking", "Downloading", "Unpacking":
			label = state + "…"
	button.text = label
	button.set_pressed_no_signal(state == "Downloaded")
	button.disabled = busy or state not in ["Not Found", "Update Available", "Not Responding"]
	button.mouse_default_cursor_shape = Control.CURSOR_ARROW if button.disabled else Control.CURSOR_POINTING_HAND
	button.accessibility_description = DEPS[key] + " · " + state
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
	if state in ["Checking", "Downloading", "Unpacking"] and is_instance_valid(offline):
		button.add_theme_stylebox_override("disabled", offline.get_theme_stylebox("pressed"))
		button.add_theme_color_override("font_disabled_color", EditorInterface.get_editor_theme().get_color("accent_color", "Editor"))


func _install_row(key: String) -> void:
	var button: Button = actions[key]
	button.set_pressed_no_signal(false)
	if busy or button.disabled:
		_action_state(key)
		return
	var fix: bool = rows[key].get_metadata(1) == "Not Responding"
	if OS.get_name() != "Windows" and key in ["compiler", "python"]:
		status.text = "Choose an installed Linux tool. System packages use your package manager."
		_pick_folder(key)
		return
	if key != "python" and (_python_candidates(_search_paths()).is_empty() or pending.has("python")):
		status.text = "Download or fix Python first. It runs the installer."
		return
	if rows[key].get_metadata(1) == "Update Available" and not alternatives.has(key):
		_select_version(key, "auto")
	if fix and pending.has(key) and DirAccess.dir_exists_absolute(choices[key]):
		pending.erase(key)
	if not pending.has(key):
		var dest := _destination(key)
		if key == "sdk" and not DirAccess.dir_exists_absolute(dest.get_base_dir()):
			if DirAccess.make_dir_recursive_absolute(dest.get_base_dir()) != OK:
				status.text = "Could not create the project dependency folder."
				return
		if fix or (choices.has(key) and folders.get(key, "") == ""):
			# Install beside the broken copy. Never replace a user's existing tree.
			var old := _visible_path(key)
			if old != "" and DirAccess.dir_exists_absolute(old.get_base_dir()) and choices.has(key):
				dest = old.get_base_dir().path_join(packages[key].folder)
			if DirAccess.dir_exists_absolute(dest) or FileAccess.file_exists(dest):
				dest += "-repair-" + str(Time.get_unix_time_from_system()).get_slice(".", 0)
			_set_choice(key, dest, true)
		elif key == "sdk" and not choices.has(key):
			if DirAccess.dir_exists_absolute(dest) and not _matches(key, dest):
				dest += "-repair-" + str(Time.get_ticks_usec())
			_set_choice(key, dest, not DirAccess.dir_exists_absolute(dest))
	_begin(key)


func _stop_audit(key := "") -> void:
	for row in audits.keys():
		if key == "" or key == row:
			var file := FileAccess.open(str(audits[row]).path_join("cancel"), FileAccess.WRITE)
			if file:
				file.close()
			audits.erase(row)


func _audit(key := "") -> void:
	if key == "":
		for row in ["python", "compiler", "scons"]:
			_audit(row)
		return
	_stop_audit(key)
	if key == "sdk" or folders.get(key, "") == "" or alternatives.has(key):
		return
	var executable := _identity_file("python")
	if executable == "":
		return
	var directory := cache.path_join("jobs/check-%s-%d-%d" % [key, OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		status.text = "Could not save dependency test results."
		return
	audits[key] = directory
	var args := PackedStringArray(["-I", "-B", ProjectSettings.globalize_path(BASE + "setup.py"), "--inspect", "--offline",
		"--job", directory, "--cache", cache, "--project", ProjectSettings.globalize_path("res://"), "--godot", OS.get_executable_path()])
	if key != "python":
		args.append_array(["--" + key, folders[key]])
	_add_version(args, key)
	var clock := Time.get_ticks_msec()
	_write_catalog(directory)
	var process := OS.create_process(executable, args)
	_state(key, "Checking", "", 0.0)
	while audits.get(key) == directory:
		var seconds := (Time.get_ticks_msec() - clock) / 1000.0
		var running := process > 0 and OS.is_process_running(process)
		var result := directory.path_join("result")
		if not running or FileAccess.file_exists(result) or seconds > (12 if key == "python" else 95):
			if running and not FileAccess.file_exists(result):
				OS.kill(process)
			var ok := FileAccess.file_exists(result) and FileAccess.get_file_as_string(result) == "ok"
			if ok and key in ["python", "compiler"]:
				_remember_name(key, directory)
			_state(key, "Verified" if ok else "Unverified", "Installed" if ok else "Failed", seconds)
			if not ok:
				_append_terminal("\n%s failed its check. See %s\n" % [DEPS[key], directory])
			if ok:
				_clean_messages(directory, true)
			audits.erase(key)
			_refresh_build()
			return
		rows[key].set_text(2, "%.2f s" % seconds)
		await get_tree().create_timer(0.075).timeout


func _other_install(key: String) -> String:
	if selected_versions[key] != "auto" or choices.has(key) or pending.has(key) or (key in ["python", "compiler"] and OS.get_name() != "Windows"):
		return ""
	for id in versions[key]:
		var pkg: Dictionary = defaults[key].merged(versions[key][id], true)
		if pkg.folder == packages[key].folder:
			continue
		var path := cache.path_join(pkg.folder)
		match key:
			"compiler":
				path = path.path_join("bin")
				if _matches(key, path):
					return path
			"python":
				if _complete(path, pkg.required):
					return path
			"sdk":
				for parent in ["res://native_game", "res://.cpp-deps"]:
					path = ProjectSettings.globalize_path(parent.path_join(pkg.get("project_folder", "godot-cpp")))
					if _complete(path, pkg.required) and FileAccess.get_sha256(path.path_join("gdextension/extension_api.json")) == pkg.get("api_sha256", default_api):
						return path
			"scons":
				if _complete(path, pkg.required) and FileAccess.get_file_as_string(path.path_join("SCons/__init__.py")).replace(" ", "").replace("'", '"').contains('__version__="%s"' % str(pkg.label).get_slice(" ", 1)):
					return path
	return ""


func _dependencies(layout: VBoxContainer) -> void:
	dependencies = Tree.new()
	dependencies.resized.connect(_refresh_previews, CONNECT_DEFERRED)
	layout.add_child(dependencies)
	table_body = Panel.new()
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
	_create_row_tip()
	dependencies.auto_tooltip = false
	dependencies.gui_input.connect(_table_input)
	dependencies.mouse_exited.connect(_hover.bind(null))
	window.visibility_changed.connect(_hover.bind(null))
	_refresh_build()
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
		item.set_text(0, packages[key].label)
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
		select.pressed.connect(_pick_folder.bind(key))
		select.mouse_entered.connect(_hide_row_tip)
		folder_buttons[key] = select
		dependencies.add_child(select)
		_connect_tip(select)


func _make_picker() -> void:
	picker = FileDialog.new()
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	picker.use_native_dialog = false
	picker.add_button("Use Automatic", true, "auto")
	picker.custom_action.connect(func(action):
		if action == "auto":
			picker.hide()
			if picking == "sdk":
				sdk_paths.erase(packages.sdk.folder)
			_set_choice(picking, "", false)
	)
	picker.dir_selected.connect(_choose_directory)
	window.add_child(picker)
	install_prompt = ConfirmationDialog.new()
	install_prompt.title = "Choose installation folder"
	install_prompt.ok_button_text = "Use This Folder"
	install_prompt.dialog_autowrap = true
	install_prompt.confirmed.connect(func(): _set_choice(picking, proposed, true))
	window.add_child(install_prompt)
	choices = EditorInterface.get_editor_settings().get_project_metadata(CACHE_KEY, "selected_folders", {}).duplicate()
	for key in choices.keys():
		if key not in DEPS or not choices[key] is String or not choices[key].is_absolute_path():
			choices.erase(key)
		else:
			_sync_fields(key)


func _pick_folder(key: String) -> void:
	if busy:
		return
	_hide_row_tip()
	picking = key
	picker.title = "Choose a folder for " + DEPS[key]
	var path: String = choices.get(key, folders.get(key, ""))
	if not path.is_empty() and not DirAccess.dir_exists_absolute(path):
		path = path.get_base_dir()
	if path.is_empty() or not DirAccess.dir_exists_absolute(path):
		path = ProjectSettings.globalize_path("res://")
	picker.current_dir = path
	picker.popup_centered_clamped(Vector2i(700, 480) * EditorInterface.get_editor_scale(), 0.85)


func _python_file(path: String) -> String:
	for exe in (["python.exe", "python3.exe"] if OS.get_name() == "Windows" else ["python3", "python"]):
		if _complete(path, [exe]):
			return path.path_join(exe)
	return ""


func _matches(key: String, path: String) -> bool:
	if path.is_empty():
		return false
	match key:
		"python":
			return not _python_file(path).is_empty()
		"compiler":
			return _complete(path, ["g++.exe","gcc.exe","ar.exe"] if OS.get_name() == "Windows" else ["g++","gcc","ar"])
		"sdk":
			return _complete(path, packages.sdk.required) and FileAccess.get_sha256(path.path_join("gdextension/extension_api.json")) == api_hash
		"scons":
			if not _complete(path, packages.scons.required):
				return false
			var info := FileAccess.get_file_as_string(path.path_join("SCons/__init__.py"))
			return info.replace(" ", "").replace("'", '"').contains('__version__="%s"' % str(packages.scons.label).get_slice(" ", 1))
	return false


func _resolve_choice(key: String, path: String) -> String:
	# Prefer the exact selection, then its immediate children, then its parent.
	if _matches(key, path):
		return path
	var dir := DirAccess.open(path)
	if not dir:
		return ""
	var names := dir.get_directories()
	names.sort()
	for name in names:
		if dir.is_link(name):
			continue
		var child := path.path_join(name)
		if _matches(key, child):
			return child
	var parent := path.get_base_dir()
	return parent if parent != path and _matches(key, parent) else ""


func _choose_directory(raw_path: String) -> void:
	if busy or not DEPS.has(picking):
		return
	picker.hide()
	var path := _clean_path(raw_path).simplify_path()
	if not path.is_absolute_path() or not DirAccess.dir_exists_absolute(path):
		status.text = "Choose an existing folder."
		return
	var found := _resolve_choice(picking, path)
	if found != "":
		_set_choice(picking, found, false)
		if found != path:
			status.text = "Found %s nearby. Path updated." % DEPS[picking]
			_append_terminal("Found %s in %s\n" % [DEPS[picking], found])
		return
	if OS.get_name() != "Windows" and picking in ["python", "compiler"]:
		status.text = "Choose an installed %s folder on Linux." % DEPS[picking]
		return
	var name: String = _sdk_path().get_file() if picking == "sdk" else packages[picking].folder
	proposed = path.path_join(name)
	var suffix := 2
	while DirAccess.dir_exists_absolute(proposed) or FileAccess.file_exists(proposed):
		proposed = path.path_join("%s-%d" % [name, suffix])
		suffix += 1
	var action := "NativeC++ will download and install it in this folder, using a cached copy if available."
	if offline.button_pressed:
		action = "Offline mode will only install a cached copy in this folder."
	install_prompt.dialog_text = "%s was not found nearby.\n\n%s\n%s\n\nClick Download to install." % [packages[picking].label, action, proposed]
	install_prompt.popup_centered_clamped(Vector2i(560, 240) * EditorInterface.get_editor_scale(), 0.85)


func _sync_fields(key: String) -> void:
	var path: String = choices.get(key, "")
	if key == "python":
		custom_python = "" if path.is_empty() else _python_file(path)
	elif key == "compiler":
		custom_bin = path


func _set_choice(key: String, path: String, install: bool, pin_local := false) -> void:
	if busy:
		return
	if not pin_local and path != "" and not install and key in ["compiler", "python"]:
		_apply_version(key, "auto")
	pending.erase(key)
	if path.is_empty():
		choices.erase(key)
	else:
		choices[key] = path
		if install:
			pending[key] = true
	_sync_fields(key)
	_inventory(true, key)
	_audit(key)
	status.text = "Using automatic detection." if path.is_empty() else "Selected %s." % DEPS[key]
	if install:
		status.text = "%s will install here. Click Download." % DEPS[key]
		_append_terminal("\nInstall %s into %s\n" % [DEPS[key], path])
	_save_choices()


func _save_choices() -> void:
	# A pending destination is a one-time instruction. Persist only existing tools.
	var saved := choices.duplicate()
	for key in pending:
		saved.erase(key)
	var settings := EditorInterface.get_editor_settings()
	settings.set_project_metadata(CACHE_KEY, "versions", selected_versions.duplicate())
	if saved.has("sdk") and folders.get("sdk", "") == saved.sdk:
		sdk_paths[packages.sdk.folder] = saved.sdk
	settings.set_project_metadata(CACHE_KEY, "sdk_paths", sdk_paths.duplicate())
	settings.set_project_metadata(CACHE_KEY, "selected_folders", saved)
	settings.set_project_metadata(CACHE_KEY, "bin", "" if choices.has("compiler") else _clean_path(custom_bin))
	settings.set_project_metadata(CACHE_KEY, "python", "" if choices.has("python") else _clean_path(custom_python))


func _rescan() -> void:
	if busy:
		return
	_hide_row_tip()
	_stop_audit()
	for key in choices.keys():
		var path: String = choices[key]
		var found := _resolve_choice(key, path)
		if found.is_empty() and pending.has(key) and not DirAccess.dir_exists_absolute(path):
			found = _resolve_choice(key, path.get_base_dir())
		if not found.is_empty():
			choices[key] = found
			pending.erase(key)
			_sync_fields(key)
	_inventory(true)
	_save_choices()
	status.text = "Paths rescanned."
	_append_terminal("\nRescanned dependency paths.\n")
	_audit()


func _destination(key: String) -> String:
	if key == "sdk":
		var sdk := _sdk_path()
		if DirAccess.dir_exists_absolute(sdk.get_base_dir()):
			return sdk
		return ProjectSettings.globalize_path("res://.cpp-deps").path_join(sdk.get_file())
	if OS.get_name() != "Windows" and key in ["python", "compiler"]:
		return ""
	return cache.path_join(packages[key].folder)


func _path_hint(key: String) -> String:
	var path := _visible_path(key)
	if not path.is_empty():
		if not _folder(rows[key]).is_empty():
			return "Double-click to open folder\n" + path
		return path
	var dest := _destination(key)
	if dest.is_empty():
		return "Search system PATH"
	var folder := _folder(rows[key])
	if folder != "":
		return "Double-click to open " + ("folder" if folder == dest else "parent folder") + "\nDownload to " + dest
	return "Download to " + dest


func _automatic_path(key: String, path: String) -> bool:
	if path.is_empty():
		return true
	if pending.has(key) or alternatives.has(key):
		return false
	var dest := _destination(key)
	if dest.is_empty():
		return false
	if key == "compiler":
		dest = dest.path_join("bin")
	if key == "sdk":
		# The first install can precede native_game. Both roots stay automatic.
		var native := _sdk_path()
		var early := ProjectSettings.globalize_path("res://.cpp-deps").path_join(native.get_file())
		return _same_path(path, native) or _same_path(path, early) or _same_path(path, early.get_base_dir().path_join(packages.sdk.folder))
	return _same_path(path, dest)


func _same_path(a: String, b: String) -> bool:
	var left := a.replace("\\", "/").trim_prefix("//?/").simplify_path().trim_suffix("/")
	var right := b.replace("\\", "/").trim_prefix("//?/").simplify_path().trim_suffix("/")
	return left.nocasecmp_to(right) == 0 if OS.get_name() == "Windows" else left == right


func _visible_path(key: String) -> String:
	if alternatives.has(key):
		return alternatives[key]
	if choices.has(key):
		return choices[key]
	return folders.get(key, "")


func _place_folder_buttons() -> void:
	for key in rows:
		var first := dependencies.get_item_area_rect(rows[key], 0)
		var logo: TextureRect = tool_icons[key]
		var scale := EditorInterface.get_editor_scale()
		var right := first.end.x - (roundf(32 * scale) if version_buttons.has(key) else roundf(8 * scale))
		logo.position = Vector2(right - logo.size.x, first.get_center().y - logo.size.y / 2).round()
		var action: Button = actions[key]
		var col := dependencies.get_item_area_rect(rows[key], 1)
		var h := minf(col.size.y - 4 * scale, offline.size.y)
		action.size = Vector2(col.size.x - roundf(12 * scale), h)
		action.position = (col.get_center() - action.size / 2).round()
		if version_buttons.has(key):
			var slot := dependencies.get_item_area_rect(rows[key], 0)
			var arrow: MenuButton = version_buttons[key]
			arrow.size = Vector2(roundf(26 * EditorInterface.get_editor_scale()), slot.size.y)
			arrow.position = Vector2(slot.end.x - arrow.size.x, slot.position.y)
		var cell := dependencies.get_item_area_rect(rows[key], 3)
		var button: Button = folder_buttons[key]
		var side := h
		button.size = Vector2.ONE * action.size.y
		var spacer := rows[key].get_icon(3) as PlaceholderTexture2D
		if spacer and spacer.size.x != button.size.x:
			spacer.size = Vector2(button.size.x, spacer.size.y)
			_update_preview.call_deferred(key)
		button.position = (cell.position + Vector2(roundf(4 * scale), (cell.size.y - side) / 2)).round()


func _table_row(root: TreeItem) -> TreeItem:
	var item := dependencies.create_item(root)
	for col in range(4):
		item.set_selectable(col, false)
		item.set_text_alignment(col, HORIZONTAL_ALIGNMENT_LEFT)
	return item


func _folder(item: TreeItem) -> String:
	if not item or item == table_header:
		return ""
	var key: String = item.get_metadata(0)
	if item.get_metadata(1) not in ["Downloaded", "Update Available"]:
		if _visible_path(key).is_empty():
			var dest := _destination(key)
			if dest != "" and DirAccess.dir_exists_absolute(dest):
				return dest
			if dest != "" and DirAccess.dir_exists_absolute(dest.get_base_dir()):
				return dest.get_base_dir()
		return ""
	var path: String = alternatives.get(key, folders.get(key, ""))
	if key == "sdk" and not choices.has(key) and not alternatives.has(key):
		# Fresh installs move out of a staging directory after the build.
		var installed := _sdk_path()
		if DirAccess.dir_exists_absolute(installed):
			return installed
	if path.is_absolute_path() and DirAccess.dir_exists_absolute(path):
		return path
	return ""


func _create_row_tip() -> void:
	# Keep the tip outside the dialog layout and let clicks pass through it.
	var overlay := CanvasLayer.new()
	window.add_child(overlay)
	row_tip = Panel.new()
	row_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row_tip.hide()
	overlay.add_child(row_tip)
	tip_icon = TextureRect.new()
	tip_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row_tip.add_child(tip_icon)
	tip_label = Label.new()
	tip_label.theme_type_variation = "TooltipLabel"
	tip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip_label.max_lines_visible = -1
	tip_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row_tip.add_child(tip_label)
	tip_delay = Timer.new()
	tip_delay.one_shot = true
	tip_delay.wait_time = 0.4
	tip_delay.timeout.connect(_show_row_tip)
	overlay.add_child(tip_delay)
	row_tip.resized.connect(_position_row_tip)


func _connect_tip(button: Button) -> void:
	button.set_meta("hint", button.tooltip_text)
	button.accessibility_description = button.tooltip_text
	button.tooltip_text = ""
	button.gui_input.connect(func(event):
		if event is InputEventMouseMotion:
			tip_pointer = button.get_global_transform_with_canvas() * event.position
			if tip_button != button:
				_hide_row_tip()
				tip_button = button
				tip_delay.start()
			elif row_tip.visible:
				_position_row_tip()
		elif event is InputEventMouseButton:
			_hide_row_tip()
	)
	button.mouse_exited.connect(func():
		if tip_button == button:
			_hide_row_tip()
	)
	button.button_down.connect(_hide_row_tip)


func _hide_row_tip() -> void:
	tip_button = null
	tip_delay.stop()
	row_tip.hide()


func _show_row_tip() -> void:
	if tip_button and window.visible and tip_button.is_visible_in_tree():
		var icon := tip_button.icon
		if tip_button == window.get_ok_button():
			icon = EditorInterface.get_editor_theme().get_icon("Close", "EditorIcons")
		elif not icon:
			icon = tip_button.get_child(0).get_child(0).texture
		_display_tip(tip_button.get_meta("hint"), icon)
		return
	if not hovered or not window.visible:
		return
	if over_status:
		_display_tip(hovered.get_metadata(1), hovered.get_icon(0))
		return
	if over_path:
		_display_tip(_path_hint(hovered.get_metadata(0)), EditorInterface.get_editor_theme().get_icon("Folder", "EditorIcons"))
		return
	_hide_row_tip()


func _display_tip(text: String, icon: Texture2D) -> void:
	tip_icon.texture = icon
	tip_icon.size = icon.get_size()
	var font := tip_label.get_theme_font("font")
	var size := tip_label.get_theme_font_size("font_size")
	var natural := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var width := minf(window.size.x * 0.8, 420 * EditorInterface.get_editor_scale())
	# Set the wrap width first. Godot 4.5 and 4.8 calculate different minimum
	# heights for a wrapped label before its first container layout.
	var padding := tip_label.get_theme_stylebox("normal").get_minimum_size()
	tip_label.text = text
	tip_label.size.x = minf(ceilf(natural) + padding.x + 2, width)
	var lines := tip_label.get_line_count()
	var spacing := tip_label.get_theme_constant("line_spacing")
	tip_label.size.y = padding.y + lines * tip_label.get_line_height() + (lines - 1) * spacing
	var panel := row_tip.get_theme_stylebox("panel")
	var offset := tip_icon.size.x + roundf(7 * EditorInterface.get_editor_scale())
	var height := maxf(tip_icon.size.y, tip_label.size.y)
	tip_icon.position = panel.get_offset() + Vector2(0, floorf((height - tip_icon.size.y) / 2))
	tip_label.position = panel.get_offset() + Vector2(offset, floorf((height - tip_label.size.y) / 2))
	row_tip.size = Vector2(offset + tip_label.size.x, height) + panel.get_minimum_size()
	row_tip.show()
	_position_row_tip()


func _position_row_tip() -> void:
	if not row_tip.visible:
		return
	var scale := EditorInterface.get_editor_scale()
	var margin := Vector2.ONE * roundf(6 * scale)
	var limit := Vector2(window.size) - row_tip.size - margin
	var pos := tip_pointer + Vector2(14, 20) * scale
	if pos.x > limit.x and tip_pointer.x > row_tip.size.x + 20 * scale:
		pos.x = tip_pointer.x - row_tip.size.x - 14 * scale
	if pos.y > limit.y:
		pos.y = tip_pointer.y - row_tip.size.y - 10 * scale
	row_tip.position = pos.min(limit).max(margin).round()


func _hover(item: TreeItem) -> void:
	if item == table_header:
		item = null
	if hovered == item:
		return
	hovered = item
	if not item:
		_hide_row_tip()
	elif row_tip.visible:
		_show_row_tip()
	dependencies.mouse_default_cursor_shape = Control.CURSOR_ARROW



func _preview_rect(item: TreeItem) -> Rect2:
	if not item or item == table_header:
		return Rect2()
	var cell := dependencies.get_item_area_rect(item, 3)
	var button: Button = folder_buttons[item.get_metadata(0)]
	var scale := EditorInterface.get_editor_scale()
	var x := button.position.x + button.size.x + roundf(5 * scale)
	var font := dependencies.get_theme_font("font")
	var pixels := dependencies.get_theme_font_size("font_size")
	var width := cell.end.x - x - roundf(4 * scale)
	var height := cell.size.y - 4 * scale
	return Rect2(x, cell.get_center().y - height / 2, maxf(0, width), height)


func _table_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		tip_pointer = dependencies.get_global_transform_with_canvas() * event.position
		var item := dependencies.get_item_at_position(event.position)
		var was_status := over_status
		var previous := over_path
		over_status = dependencies.get_column_at_position(event.position) == 0 and event.position.x <= 36 * EditorInterface.get_editor_scale()
		over_path = _preview_rect(item).has_point(event.position)
		_hover(item)
		var clickable := over_path and not _folder(hovered).is_empty()
		dependencies.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if clickable else Control.CURSOR_ARROW
		if hovered and (previous != over_path or was_status != over_status or ((over_status or over_path) and not row_tip.visible)):
			_show_row_tip()
		if row_tip.visible:
			_position_row_tip()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
		var item := dependencies.get_item_at_position(event.position)
		if not _preview_rect(item).has_point(event.position):
			return
		_hide_row_tip()
		var path := _folder(item)
		if not path.is_empty() and reveal_folder.call(path, true) != OK:
			_append_terminal("Could not open " + path + "\n")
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
		_update_preview(key)


func _update_preview(key: String) -> void:
	var path := _visible_path(key)
	var item: TreeItem = rows[key]
	var font := dependencies.get_theme_font("font")
	var pixels := dependencies.get_theme_font_size("font_size")
	var width := _preview_rect(item).size.x
	if _automatic_path(key, path):
		# The automatic label and its destination are drawn with separate colors.
		item.set_text(3, "")
		dependencies.queue_redraw()
		return
	item.set_text(3, _fit_path(path, width, font, pixels))


func _fit_path(path: String, width: float, font: Font, pixels: int) -> String:
	var preview := path
	var fraction := 0.72 if path.begins_with(".cpp-deps/") or path.begins_with("native_game/") else 0.38
	if width > 0 and font.get_string_size(preview, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels).x > width:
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
		preview = path.left(first) + "…" + path.right(low - first)
	return preview


func _state(key: String, value: String, detail: String, seconds := -1.0) -> void:
	var item: TreeItem = rows[key]
	item.set_text(0, _dependency_name(key))
	var display := value
	if value == "Verified":
		display = "Downloaded"
		alternatives.erase(key)
		if OS.get_name() == "Windows" and key in ["python", "compiler"] and selected_versions[key] == "auto" and not choices.has(key) and not _automatic_path(key, folders.get(key, "")):
			var found := _dependency_name(key)
			var wanted: String = packages[key].label
			if found.begins_with("Clang ") or (found.get_slice(" ", 0) == wanted.get_slice(" ", 0) and found.get_slice(" ", 1).replace(".", "").is_valid_int() and found.get_slice(" ", 1).naturalnocasecmp_to(wanted.get_slice(" ", 1)) < 0):
				alternatives[key] = folders[key]
				display = "Update Available"
		if selected_versions[key] not in [latest[key], "auto", "local"]:
			display = "Update Available"
	elif value == "Unverified":
		var missing := detail == "Missing" or (pending.has(key) and detail != "Test failed" and not DirAccess.dir_exists_absolute(choices[key]))
		if detail in ["Failed", "Cancelled"] and not pending.has(key) and folders.get(key, "") == "" and item.get_metadata(1) in ["Downloading", "Checking"]:
			missing = true
		display = "Not Found" if missing else "Not Responding"
		if display == "Not Found" and alternatives.has(key):
			display = "Update Available"
	elif value == "Downloaded":
		downloaded_this_run = true
		display = "Unpacking"
	item.set_metadata(1, display)
	_style_status(item)
	_refresh_build()
	item.set_text(2, "—" if seconds < 0 else ("<0.01 s" if seconds < 0.005 else "%.2f s" % seconds))
	_update_preview(key)
	item.set_custom_color(3, Color.TRANSPARENT)
	dependencies.queue_redraw()
	if hovered == item:
		var path := _folder(item)
		if row_tip.visible:
			_show_row_tip()
		dependencies.mouse_default_cursor_shape = Control.CURSOR_ARROW if not over_path or path.is_empty() else Control.CURSOR_POINTING_HAND


func _clean_path(value: String) -> String:
	var path := value.strip_edges()
	if path.length() >= 2 and path.begins_with('"') and path.ends_with('"'):
		path = path.substr(1, path.length() - 2)
	return path.replace("\\", "/") if OS.get_name() == "Windows" else path


func _search_paths() -> Array[String]:
	var win := OS.get_name() == "Windows"
	var paths: Array[String] = []
	var visited := {}
	for entry in OS.get_environment("PATH").split(";" if win else ":", false):
		var path := _clean_path(entry).simplify_path()
		var key := path.to_lower() if win else path
		if path.is_absolute_path() and not visited.has(key):
			visited[key] = true
			paths.append(path)
	return paths


func _complete(folder: String, files: Array) -> bool:
	for entry in files:
		var file := FileAccess.open(folder.path_join(entry), FileAccess.READ)
		if not file or file.get_length() == 0:
			return false
	return true


func _python_candidates(paths: Array[String]) -> Array[String]:
	var candidates: Array[String] = []
	var custom := _clean_path(custom_python)
	if custom != "":
		if custom.is_absolute_path() and _complete(custom.get_base_dir(), [custom.get_file()]):
			candidates.append(custom)
		return candidates
	var win := OS.get_name() == "Windows"
	var portable := cache.path_join(packages.python.folder)
	if win and _complete(portable, packages.python.required):
		candidates.append(portable.path_join("python.exe"))
	if selected_versions.python != "auto":
		return candidates
	for folder in paths:
		if win and (folder.to_lower().ends_with("/windowsapps") or folder == portable):
			continue
		for exe in (["python.exe", "python3.exe"] if win else ["python3", "python"]):
			var path := folder.path_join(exe)
			if not candidates.has(path) and FileAccess.file_exists(path) and _complete(folder, [exe]):
				candidates.append(path)
	return candidates


func _inventory(reset := false, only := "") -> void:
	# Editing a path must not rehash the SDK or reset unrelated timings.
	var paths := _search_paths()
	var win := OS.get_name() == "Windows"
	for key in DEPS:
		if only != "" and only != key:
			continue
		var check_start := Time.get_ticks_usec()
		alternatives.erase(key)
		var restored_sdk := false
		if key == "sdk" and not choices.has(key):
			# Standalone installs precede native_game. Pass their path to the worker too.
			var native := _sdk_path()
			var hidden := ProjectSettings.globalize_path("res://.cpp-deps").path_join(native.get_file())
			for candidate in [sdk_paths.get(packages.sdk.folder, ""), native, hidden, hidden.get_base_dir().path_join(packages.sdk.folder)]:
				if candidate is String and candidate.is_absolute_path() and _matches(key, candidate):
					restored_sdk = true
					if candidate != native:
						choices.sdk = candidate
					break
		if choices.has(key):
			var selected: String = choices[key]
			var valid := restored_sdk or _matches(key, selected)
			if not reset and valid and folders.get(key, "") == selected and rows[key].get_text(2) != "—":
				continue
			folders[key] = selected if valid else ""
			if valid:
				pending.erase(key)
				_state(key, "Verified", "Custom", (Time.get_ticks_usec() - check_start) / 1000000.0)
			else:
				_state(key, "Unverified", "Missing" if pending.has(key) or not DirAccess.dir_exists_absolute(selected) else "Needs verification")
			continue
		var previous: String = folders.get(key, "") if not reset else ""
		var pkg: Dictionary = packages[key]
		var cached := cache.path_join(pkg.folder)
		var uncertain := false
		var folder := ""
		var origin := "Installed"
		match key:
			"python":
				var candidates := _python_candidates(paths)
				if not candidates.is_empty():
					folder = candidates[0].get_base_dir()
					for candidate in candidates:
						if candidate.get_base_dir() == previous:
							folder = previous
							break
				uncertain = uncertain or _clean_path(custom_python) != "" or (win and DirAccess.dir_exists_absolute(cached))
			"compiler":
				var custom := _clean_path(custom_bin)
				var bins: Array = paths.duplicate() if selected_versions.compiler == "auto" else []
				if win:
					bins.push_front(cached.path_join("bin"))
				if custom != "":
					bins.clear()
					bins.append(custom)
				uncertain = uncertain or custom != "" or (win and DirAccess.dir_exists_absolute(cached))
				if previous in bins:
					bins.erase(previous)
					bins.push_front(previous)
				for candidate in bins:
					if not candidate.is_absolute_path():
						continue
					if not FileAccess.file_exists(candidate.path_join("g++.exe" if win else "g++")):
						continue
					uncertain = true
					if _complete(candidate, ["gcc.exe", "ar.exe", "g++.exe"] if win else ["gcc", "ar", "g++"]):
						folder = candidate
						origin = "Custom" if custom != "" else ("Cache" if folder == cached.path_join("bin") else "System")
						break
			"sdk", "scons":
				var base := _sdk_path() if key == "sdk" else cached
				uncertain = uncertain or DirAccess.dir_exists_absolute(base)
				if restored_sdk or _matches(key, base):
					folder = base
		var row: TreeItem = rows[key]
		if not reset and row.get_text(2) != "—" and row.get_metadata(1) == "Not Responding" and previous == folder and folder != "":
			# A failed runtime check outweighs the same files still being present.
			continue
		if not reset and row.get_text(2) != "—" and row.get_metadata(1) == "Downloaded" and folder != "" and previous == folder:
			continue
		folders[key] = folder
		if folder != "":
			_state(key, "Verified", origin, (Time.get_ticks_usec() - check_start) / 1000000.0)
		else:
			if not uncertain:
				var other := _other_install(key)
				if other != "":
					alternatives[key] = other
			_state(key, "Unverified", "Needs verification" if uncertain else "Missing")


func _steps() -> void:
	while true:
		var path := job.path_join("step-%d.json" % seen)
		if not FileAccess.file_exists(path):
			break
		var file := FileAccess.open(path, FileAccess.READ)
		if not file:
			break
		var item = JSON.parse_string(file.get_as_text())
		file.close()
		seen += 1
		if not item is Array or item.size() not in [4, 5] or not rows.has(item[0]):
			continue
		var key: String = item[0]
		if only != "" and key != only:
			continue
		if item.size() == 5 and item[1] == "Verified" and item[4] is String:
			folders[key] = _clean_path(item[4])
			if key in ["python", "compiler"]:
				_remember_name(key, job)
			if choices.has(key):
				pending.erase(key)
				choices[key] = folders[key]
				_sync_fields(key)
				_save_choices()
		var seconds: float = item[2]
		if key == "python" or only != "":
			seconds = (Time.get_ticks_msec() - started) / 1000.0
			if key == "python" and item[1] == "Verified":
				item[3] = python_source
		else:
			started = Time.get_ticks_msec() - roundi(seconds * 1000)
		active = "" if item[1] in ["Verified", "Unverified"] else key
		_state(key, item[1], item[3], seconds)
	if active != "":
		rows[active].set_text(2, "%.2f s" % ((Time.get_ticks_msec() - started) / 1000.0))


func _enter_tree() -> void:
	packages = JSON.parse_string(FileAccess.get_file_as_string(BASE + "packages.json"))
	api_hash = JSON.parse_string(FileAccess.get_file_as_string(BASE + "templates/native_game/dependencies.json")).godot_cpp.api_sha256
	cache = OS.get_cache_dir().path_join("native_cpp/0.1")
	# Keep previous installations usable without moving tools or changing absolute paths.
	var previous := OS.get_cache_dir().path_join("godot-cpp-setup/0.1")
	if DirAccess.dir_exists_absolute(previous) and not DirAccess.dir_exists_absolute(cache):
		cache = previous
	var settings := EditorInterface.get_editor_settings()
	if not settings.get_project_metadata(CACHE_KEY, "migrated", false):
		for field in ["release_history", "sdk_paths", "local_tools", "versions", "identities", "selected_folders", "bin", "python", "offline"]:
			var saved = settings.get_project_metadata("cpp_scripting_v01", field, "__missing__")
			if str(saved) != "__missing__" and str(settings.get_project_metadata(CACHE_KEY, field, "__missing__")) == "__missing__":
				settings.set_project_metadata(CACHE_KEY, field, saved)
		settings.set_project_metadata(CACHE_KEY, "migrated", true)
	_load_versions()
	request = HTTPRequest.new()
	request.use_threads = true
	request.timeout = 150.0
	request.body_size_limit = 16000000
	add_child(request)
	request.request_completed.connect(_download_done)
	_create_window()
	var refresh_timer := Timer.new()
	refresh_timer.wait_time = 300
	refresh_timer.timeout.connect(func():
		if window.visible and not busy and not offline.button_pressed:
			_refresh_catalog()
	)
	add_child(refresh_timer)
	refresh_timer.start()
	add_tool_menu_item(MENU, _open)
	set_process(false)


func _exit_tree() -> void:
	_stop_audit()
	remove_tool_menu_item(MENU)
	if busy:
		_cancel()
	set_process(false)
	request.cancel_request()
	request.queue_free()
	window.queue_free()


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


func _cell_rect(item: TreeItem, col: int) -> Rect2:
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
	var rect := _preview_rect(rows[key])
	var base := roundf(rect.get_center().y + (font.get_ascent(pixels) - font.get_descent(pixels)) / 2)
	var dest := _destination(key)
	if key == "sdk" and folders.get(key, "") != "":
		dest = _clean_path(folders[key]).trim_suffix("/")
	var hint := "System PATH"
	if not dest.is_empty():
		var folder := dest.get_base_dir().get_file() if key == "sdk" else "Cache"
		hint = folder.path_join(dest.get_file())
		hint = _fit_path(hint, rect.size.x, font, pixels)
	var label := "Automatic"
	var preview: String = rows[key].get_text(3)
	if not preview.is_empty():
		hint = preview
		label = "Install to" if pending.has(key) else ("Custom" if choices.has(key) else "Detected")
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
		var rect := _cell_rect(table_header, col)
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
		for button in offline.get_parent().get_children():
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
	for selector in version_buttons.values():
		var popup: PopupMenu = selector.get_popup()
		var frame := panel.duplicate() as StyleBoxFlat
		frame.shadow_size = 0
		popup.transparent = true
		popup.transparent_bg = true
		popup.add_theme_stylebox_override("panel", frame)
		var popup_theme := Theme.new()
		popup_theme.set_stylebox("panel", "TooltipPanel", panel)
		popup_theme.set_color("font_color", "TooltipLabel", ink)
		popup_theme.set_font_size("font_size", "TooltipLabel", roundi(theme.get_font_size("main_size", "EditorFonts") * 0.93))
		popup.theme = popup_theme
	row_tip.theme = theme
	row_tip.add_theme_stylebox_override("panel", panel)
	tip_icon.texture = theme.get_icon("Folder", "EditorIcons")
	tip_icon.size = tip_icon.texture.get_size()
	tip_icon.modulate = accent
	tip_label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	tip_label.add_theme_color_override("font_color", ink)
	tip_label.add_theme_font_size_override("font_size", roundi(theme.get_font_size("main_size", "EditorFonts") * 0.93))
	if row_tip.visible:
		_show_row_tip()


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
	var colors := {
		"python": Color("ffcd69") if dark else Color("996300"),
		"compiler": theme.get_color("accent_color", "Editor"),
		"sdk": Color("7fd3ee") if dark else Color("087493"),
		"scons": Color("bca5ff") if dark else Color("7446b7"),
	}
	for button: Button in offline.get_parent().get_children():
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
		var available := floorf((window.size.x - 4 * roundf(5 * scale) - 3 * offline.get_parent().get_theme_constant("separation")) / 4) - reserve - 2 * content.offset_left
		while font_size > roundi(11 * scale) and font.get_string_size("Open Project", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > available:
			font_size -= 1
		caption.add_theme_font_size_override("font_size", font_size)
		minimum.x = reserve + ceilf(font.get_string_size(caption.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		minimum.x += 2 * content.offset_left
		minimum.y += button.get_theme_stylebox("normal").get_minimum_size().y
		button.custom_minimum_size = minimum
	for key in rows:
		var item: TreeItem = rows[key]
		tool_icons[key].texture = _tool_icon(key, colors[key], size)
		tool_icons[key].size = Vector2.ONE * size
		var folder_icon := theme.get_icon("Folder", "EditorIcons")
		folder_buttons[key].icon = folder_icon
		folder_buttons[key].add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		for state in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
			var tile := StyleBoxFlat.new()
			tile.set_corner_radius_all(roundi(4 * EditorInterface.get_editor_scale()))
			var ink := Color.WHITE if dark else Color.BLACK
			tile.bg_color = Color(ink, 0.12)
			if state == "hover":
				tile.bg_color = Color(ink, 0.22)
			elif state == "pressed" or state == "hover_pressed":
				tile.bg_color = Color(accent, 0.28)
			elif state == "disabled":
				tile.bg_color = Color(ink, 0.04)
			folder_buttons[key].add_theme_stylebox_override(state, tile)
		var spacer := PlaceholderTexture2D.new()
		spacer.size = Vector2(roundf(offline.get_theme_stylebox("normal").get_minimum_size().y + offline.get_theme_font("font").get_height(offline.get_theme_font_size("font_size"))), folder_icon.get_height())
		item.set_icon(3, spacer)
		item.set_icon_modulate(3, Color.TRANSPARENT)
		if item.get_metadata(1) != "":
			_style_status(item)
	var face := "output_source" if theme.has_font("output_source", "EditorFonts") else "source"
	output.add_theme_font_override("font", theme.get_font(face, "EditorFonts"))
	output.add_theme_font_size_override("font_size", theme.get_font_size(face + "_size", "EditorFonts"))
	status.add_theme_color_override("font_color", theme.get_color("accent_color", "Editor"))
	for button in button_icons:
		if button.get_parent() != offline.get_parent():
			button.icon = theme.get_icon(button_icons[button], "EditorIcons")


func _apply_spacing(layout: VBoxContainer) -> void:
	# Keep section margins separate from native control spacing.
	var gap := 2 * roundi(5 * EditorInterface.get_editor_scale())
	var panel := EditorInterface.get_editor_theme().get_stylebox("panel", "AcceptDialog").duplicate() as StyleBox
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		panel.set_content_margin(side, gap)
	# Paint the header as part of the dialog background, beyond the scroll clip.
	if panel is StyleBoxFlat:
		var theme := EditorInterface.get_editor_theme()
		var dark := theme.get_color("font_color", "Editor").get_luminance() > 0.45
		panel.border_color = theme.get_color("base_color", "Editor").darkened(0.48 if dark else 0.12)
		panel.set_border_width_all(0)
		panel.corner_radius_top_left = 0
		panel.corner_radius_top_right = 0
		panel.border_width_top = gap + ceili(layout.get_child(0).get_combined_minimum_size().y)
	window.add_theme_stylebox_override("panel", panel)
	window.add_theme_constant_override("buttons_separation", gap)
	layout.add_theme_constant_override("separation", roundi((16 if subtitle.visible else 10) * EditorInterface.get_editor_scale()))
	separator.add_theme_constant_override("separation", 1)
	# Avoid adding the theme's internal label margins to the gap.
	var empty := StyleBoxEmpty.new()
	for label in layout.find_children("*", "Label", true, false):
		label.add_theme_stylebox_override("normal", empty)


func _create_window() -> void:
	window = AcceptDialog.new()
	# Composite popup corners over the dialog even on opaque native windows.
	window.gui_embed_subwindows = true
	for part in ["embedded_border", "embedded_unfocused_border"]:
		var frame := EditorInterface.get_editor_theme().get_stylebox(part, "Window").duplicate() as StyleBoxFlat
		if frame:
			frame.border_color = EditorInterface.get_editor_theme().get_color("base_color", "Editor").darkened(0.42)
			window.add_theme_stylebox_override(part, frame)
	window.title = "NativeC++  ·  0.1.9.6"
	window.get_ok_button().text = "Close"
	window.get_ok_button().accessibility_description = "Close this window without stopping the build."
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
	heading = Label.new()
	heading.text = "Dependency Installer"
	heading.theme_type_variation = "HeaderMedium"
	header.add_child(heading)
	summary = _label(header, "")
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	subtitle = _label(layout, "Detects the C++ dependencies your project needs and installs any that are missing.")
	_dependencies(layout)
	var row := HBoxContainer.new()
	layout.add_child(row)
	offline = Button.new()
	offline.toggle_mode = true
	offline.toggled.connect(_offline_changed)
	offline.tooltip_text = "Skip downloads and use only local files."
	offline.text = "Offline"
	offline.button_pressed = EditorInterface.get_editor_settings().get_project_metadata(CACHE_KEY, "offline", false)
	row.add_child(offline)
	rescan = Button.new()
	rescan.text = "Rescan"
	rescan.tooltip_text = "Search the selected folders again and retest installed tools."
	rescan.pressed.connect(_rescan)
	button_icons[rescan] = "Reload"
	var open_cache := Button.new()
	open_cache.text = "Open Cache"
	button_icons[open_cache] = "Folder"
	open_cache.tooltip_text = "View downloaded tools and build logs."
	open_cache.pressed.connect(_open_cache)
	row.add_child(open_cache)
	var project := Button.new()
	project.text = "Open Project"
	project.tooltip_text = "Open native_game, or the project folder before the first build."
	button_icons[project] = "Filesystem"
	project.pressed.connect(func():
		var folder := ProjectSettings.globalize_path("res://native_game")
		if not DirAccess.dir_exists_absolute(folder):
			folder = ProjectSettings.globalize_path("res://")
		reveal_folder.call(folder, true)
	)
	row.add_child(project)
	row.add_child(rescan)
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
	build_button.pressed.connect(_build_project)
	for button: Button in row.get_children():
		_align_button(button)
	# Respect exact tool paths saved by previous releases until the picker changes them.
	var settings := EditorInterface.get_editor_settings()
	custom_bin = settings.get_project_metadata(CACHE_KEY, "bin", "")
	custom_python = settings.get_project_metadata(CACHE_KEY, "python", "")
	_make_picker()
	separator = HSeparator.new()
	layout.add_child(separator)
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
	progress = ProgressBar.new()
	progress.show_percentage = false
	progress.visible = false
	layout.add_child(progress)
	output = TextEdit.new()
	output.editable = false
	output.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	output.custom_minimum_size.y = 50 * EditorInterface.get_editor_scale()
	layout.add_child(output)
	for button in row.get_children() + [copy]:
		_connect_tip(button)
	_refresh_build()
	window.focus_exited.connect(_hide_row_tip)
	window.visibility_changed.connect(_hide_row_tip)
	var refresh := func():
		_refresh_theme()
		_apply_spacing(layout)
	refresh.call()
	EditorInterface.get_base_control().theme_changed.connect(refresh)


func _ready_to_build() -> bool:
	if not audits.is_empty() or not pending.is_empty() or not alternatives.is_empty():
		return false
	for key in DEPS:
		if folders.get(key, "") == "" or rows[key].get_metadata(1) not in ["Downloaded", "Update Available"]:
			return false
	return true


func _refresh_build() -> void:
	if not is_instance_valid(build_button):
		return
	var caption := "Cancel" if busy else "Build"
	var hint := "Cancel the current operation." if busy else "Build and verify the C++ project."
	build_button.disabled = (stopping or scanning) if busy else not _ready_to_build()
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


func _build_project() -> void:
	if busy:
		if not stopping and not scanning:
			_cancel()
	elif _ready_to_build():
		_begin()


func _open() -> void:
	var version := Engine.get_version_info()
	summary.text = "Godot %d.%d   ·   %s   ·   %s" % [version.major, version.minor, OS.get_name(), Engine.get_architecture_name()]
	if not busy:
		_import_catalog()
		_inventory(true)
		_audit()
		_refresh_catalog()
		if output.text.is_empty():
			status.text = ""
			output.text = "Project    %s\nCache     %s" % [ProjectSettings.globalize_path("res://native_game"), cache]
	var available := EditorInterface.get_base_control().get_viewport_rect().size
	var preferred := Vector2(880, 750) * EditorInterface.get_editor_scale()
	var target := Vector2i(preferred.min(available * 0.88))
	# Leave room for the log on small displays.
	var compact := target.y < 570 * EditorInterface.get_editor_scale()
	var weights := [30, 21, 12, 37] if target.x < 720 * EditorInterface.get_editor_scale() else [30, 18, 12, 40]
	for col in range(4):
		dependencies.set_column_expand_ratio(col, weights[col])
	output.get_parent().add_theme_constant_override("separation", roundi((10 if compact else 16) * EditorInterface.get_editor_scale()))
	subtitle.visible = not compact
	separator.visible = not compact
	var spacing := roundi((4 if compact else 8) * EditorInterface.get_editor_scale())
	for row in rows.values():
		row.custom_minimum_height = roundi((38 if compact else 48) * EditorInterface.get_editor_scale())
	# Tree adds v_separation below its last item. Keep spacing inside each row.
	dependencies.add_theme_constant_override("v_separation", 0)
	dependencies.add_theme_constant_override("inner_item_margin_top", spacing)
	dependencies.add_theme_constant_override("inner_item_margin_bottom", spacing)
	window.min_size = target
	window.popup_centered(target)
	_refresh_theme()


func _open_cache() -> void:
	if DirAccess.make_dir_recursive_absolute(cache) == OK:
		OS.shell_open(cache)
	else:
		status.text = "Cannot create " + cache


func _set_busy(value: bool) -> void:
	busy = value
	for key in actions:
		_action_state(key)
	rescan.disabled = value
	_refresh_build()
	progress.visible = value
	progress.indeterminate = value
	for button in folder_buttons.values() + version_buttons.values():
		button.disabled = value
	offline.disabled = value
	set_process(value)


func _begin(target_key := "") -> void:
	if busy:
		return
	var v := Engine.get_version_info()
	if v.major != 4 or v.minor < 5 or OS.has_feature("double"):
		status.text = "Use a single-precision Godot 4.5 or newer 4.x editor."
		return
	if OS.get_name() not in ["Windows", "Linux"] or Engine.get_architecture_name() != "x86_64":
		status.text = "v0.1 supports Windows and Linux x86_64 editors."
		return
	if target_key == "" and EditorInterface.is_playing_scene():
		status.text = "Stop the running game before building."
		return
	was_loaded = GDExtensionManager.is_extension_loaded(EXT)
	if target_key == "" and not was_loaded and ClassDB.class_exists(&"CppHello"):
		status.text = "Another extension already registered CppHello. Setup stopped."
		return
	for entry in ProjectSettings.get_global_class_list():
		if target_key == "" and entry["class"] == "CppHello":
			status.text = "A project script already uses the name CppHello."
			return
	_stop_audit(target_key)
	var settings := EditorInterface.get_editor_settings()
	_inventory(true, target_key)
	if target_key == "" and not _ready_to_build():
		status.text = "Check missing dependencies before building."
		return
	for key in choices:
		if target_key != "" and key != target_key:
			continue
		if not pending.has(key) and folders.get(key, "") == "":
			status.text = "Choose a valid %s folder or restore automatic detection." % DEPS[key]
			return
	_save_choices()
	settings.set_project_metadata(CACHE_KEY, "offline", offline.button_pressed)
	job = cache.path_join("jobs/%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(job) != OK:
		status.text = "Cannot create job folder in " + cache
		return
	only = target_key
	elapsed = 0
	stopping = false
	next_batch = 0
	_set_busy(true)
	status.text = "Checking the toolchain…"
	seen = 0
	retried_wheel = false
	downloaded_this_run = false
	stopped_at = 0
	active = "python" if only == "" else only
	started = Time.get_ticks_msec()
	python_source = "Installed"
	output.text = "Checking %s…\n" % packages[active].label
	for key in pending:
		if only != "" and only != key:
			continue
		_append_terminal("Install destination for %s  •  %s\n" % [DEPS[key], choices[key]])
	_state(active, "Checking", "", 0.0)
	if only not in ["", "python"]:
		python = _identity_file("python")
		if python.is_empty():
			_finish("Choose a working Python installation first.")
			return
		_launch()
		return
	if pending.has("python") and only in ["", "python"]:
		python = str(choices.python).path_join("python.exe")
		_bootstrap()
		return
	if only == "python" and OS.get_name() == "Windows" and not choices.has("python") and selected_versions.python == "auto":
		python = cache.path_join(packages.python.folder).path_join("python.exe")
		_bootstrap()
		return
	python_queue = _python_candidates(_search_paths())
	_try_python()


func _try_python() -> void:
	# Use a bounded runtime probe before installing or building.
	const CHECK := "import sys,ssl,hashlib,zipfile,urllib.request,platform,subprocess,faulthandler; sys.exit(1) if sys.version_info < (3,9) or sys.maxsize <= 2**32 or platform.machine().lower() not in ('amd64','x86_64') else open(sys.argv[1],'w').write('ok')"
	while not python_queue.is_empty():
		python = python_queue.pop_front()
		probe_marker = job.path_join("python-%d.ok" % python_queue.size())
		pid = OS.create_process(python, ["-I", "-c", CHECK, probe_marker])
		if pid > 0:
			probe_started = Time.get_ticks_msec()
			return
		_append_terminal("Could not launch " + python + "\n")
	probe_marker = ""
	if only not in ["", "python"] or _clean_path(custom_python) != "" or OS.get_name() != "Windows":
		_finish("Choose a working 64-bit Python 3.9+ executable using the Python folder button.")
		return
	python = cache.path_join(packages.python.folder).path_join("python.exe")
	_bootstrap()


func _poll_python() -> void:
	if OS.is_process_running(pid):
		if not stopping and Time.get_ticks_msec() - probe_started < 10000:
			return
		OS.kill(pid)
	pid = -1
	var marker := probe_marker
	probe_marker = ""
	if stopping:
		_finish("Cancelled.")
	elif FileAccess.file_exists(marker) and FileAccess.get_file_as_string(marker) == "ok":
		_launch()
	else:
		_append_terminal("Skipped incompatible or incomplete Python: " + python + "\n")
		_try_python()


func _bootstrap() -> void:
	var archive := cache.path_join(str(packages.python.url).get_file())
	if FileAccess.file_exists(archive) and FileAccess.get_sha256(archive) == packages.python.sha256:
		python_source = "From cache"
		_unpack_python(archive, true)
	elif offline.button_pressed:
		_finish("Offline mode requires a valid Python archive at " + archive)
	else:
		status.text = "Downloading portable %s…" % packages.python.label
		_state("python", "Downloading", "", 0.0)
		_append_terminal(status.text + "\n")
		request.download_file = job.path_join("python.part")
		downloading = true
		if request.request(packages.python.url) != OK:
			_finish("Could not start the Python download. Check your connection.")


func _download_done(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if not downloading:
		return
	downloading = false
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		DirAccess.remove_absolute(request.download_file)
		_finish("Python download failed (HTTP %d, result %d). Retry or select a local Python." % [code, result])
		return
	python_source = "Downloaded " + Time.get_time_string_from_system()
	_append_terminal("Python downloaded.\n")
	_unpack_python(request.download_file)


func _unpack_python(archive: String, verified := false) -> void:
	if not verified and FileAccess.get_sha256(archive) != packages.python.sha256:
		_finish("Python checksum mismatch. Remove the suspect archive and retry. " + archive)
		return
	var zip := ZIPReader.new()
	var folder := job.path_join("python")
	if pending.has("python"):
		var target := python.get_base_dir()
		if DirAccess.dir_exists_absolute(target) or not DirAccess.dir_exists_absolute(target.get_base_dir()):
			_finish("Python destination changed. Choose the folder again.")
			return
		folder = target.get_base_dir().path_join(".cpp-python-" + job.get_file())
	if zip.open(archive) != OK or DirAccess.make_dir_absolute(folder) != OK:
		_finish("Cannot open or unpack Python in " + job)
		return
	# The pinned embeddable package is flat. Do not permit any path components.
	for entry in zip.get_files():
		if entry != entry.get_file() or "\\" in entry or ":" in entry or entry in ["", ".", ".."]:
			zip.close()
			_finish("Unexpected Python archive layout.")
			return
		var file := FileAccess.open(folder.path_join(entry), FileAccess.WRITE)
		var data := zip.read_file(entry)
		if file == null or data.is_empty() or not file.store_buffer(data):
			zip.close()
			_finish("Cannot extract " + entry + ". Check available disk space.")
			return
		file.close()
	zip.close()
	if pending.has("python"):
		var ignore := FileAccess.open(folder.path_join(".gdignore"), FileAccess.WRITE)
		if ignore:
			ignore.close()
	if not _complete(folder, packages.python.required):
		_finish("The portable Python package is incomplete.")
		return
	var dest := python.get_base_dir()
	var backup := job.path_join("previous-python")
	if DirAccess.dir_exists_absolute(dest):
		if pending.has("python"):
			_finish("The Python destination already exists. No files replaced.")
			return
		var cache_dir := DirAccess.open(cache)
		if not cache_dir or cache_dir.is_link(dest.get_file()) or DirAccess.rename_absolute(dest, backup) != OK:
			_finish("Cannot move the incomplete Python folder. Close other builds and retry.")
			return
		_append_terminal("Previous Python cache saved at " + backup + "\n")
	if DirAccess.rename_absolute(folder, dest) != OK:
		if DirAccess.dir_exists_absolute(backup):
			DirAccess.rename_absolute(backup, dest)
		_finish("Cannot install Python. Check the cache permissions.")
		return
	if archive.begins_with(job):
		downloaded_this_run = true
		DirAccess.rename_absolute(archive, cache.path_join(str(packages.python.url).get_file()))
	_launch()


func _launch() -> void:
	if only in ["", "compiler"] and _clean_path(custom_bin) != "" and not _clean_path(custom_bin).is_absolute_path():
		active = "compiler"
		_state("python", "Verified", python_source, (Time.get_ticks_msec() - started) / 1000.0)
		_finish("Choose the full path to the compiler bin folder.")
		return
	var args := PackedStringArray(["-I", ProjectSettings.globalize_path(BASE + "setup.py"),
		"--project", ProjectSettings.globalize_path("res://").trim_suffix("/"),
		"--cache", cache, "--job", job, "--godot", OS.get_executable_path()])
	if only != "":
		args.append_array(["--only", only])

	if offline.button_pressed:
		args.append("--offline")
	for key in selected_versions:
		if only == "" or only == key:
			_add_version(args, key, only == key)
	for key in ["sdk", "scons"]:
		if choices.has(key):
			args.append_array(["--" + key, choices[key]])
			if pending.has(key):
				args.append_array(["--install", key])
	if pending.has("compiler"):
		args.append_array(["--compiler-root", choices.compiler, "--install", "compiler"])
	elif not _clean_path(custom_bin).is_empty():
		args.append_array(["--compiler", _clean_path(custom_bin)])
	_write_catalog(job)
	pid = OS.create_process(python, args)
	if pid <= 0:
		_finish("Cannot start Python. Select its folder using the Python folder button.")


func _read_terminal() -> void:
	var chunk := ""
	while true:
		var path := job.path_join("terminal-%d.txt" % next_batch)
		if not FileAccess.file_exists(path):
			break
		var file := FileAccess.open(path, FileAccess.READ)
		if not file:
			break
		chunk += file.get_as_text()
		file.close()
		DirAccess.remove_absolute(path)
		next_batch += 1
	if not chunk.is_empty():
		_append_terminal(chunk)


func _append_terminal(chunk: String) -> void:
	var line := output.get_line_count() - 1
	output.deselect()
	output.set_caret_line(line, false)
	output.set_caret_column(output.get_line(line).length(), false)
	output.insert_text_at_caret(chunk)
	output.call_deferred("adjust_viewport_to_caret")


func _process(delta: float) -> void:
	timer += delta
	elapsed += delta
	if timer < 0.075:
		return
	timer = 0.0
	if active != "":
		rows[active].set_text(2, "%.2f s" % ((Time.get_ticks_msec() - started) / 1000.0))
	if probe_marker != "":
		_poll_python()
		return
	_steps()
	if downloading:
		status.text = "Downloading Python  •  %.1f MiB" % (request.get_downloaded_bytes() / 1048576.0)
		return
	if scanning:
		_poll_registration()
		return
	if pid <= 0:
		return
	_read_terminal()
	status.text = "Cancelling…" if stopping else (("Building and checking" if only == "" else "Installing " + str(packages[only].label)) + "  ·  %d s" % int(elapsed))
	var result_path := job.path_join("result")
	if FileAccess.file_exists(result_path):
		var result := FileAccess.get_file_as_string(result_path)
		if result.is_empty() and OS.is_process_running(pid):
			return
		_steps()
		_read_terminal()
		if result == "ok":
			if only != "":
				_finish("%s checked successfully." % packages[only].label)
			else:
				_register()
		else:
			if not stopping:
				_show_diagnostics()
			_finish("Cancelled." if stopping else "Setup stopped. Check the log.")
	elif not OS.is_process_running(pid):
		if stopped_at == 0:
			stopped_at = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - stopped_at > 750:
			_worker_exit()


func _show_diagnostics() -> void:
	var path := job.path_join("worker.log")
	if FileAccess.file_exists(path):
		var detail := FileAccess.get_file_as_string(path).strip_edges()
		if not detail.is_empty():
			_append_terminal("\n" + detail.right(1600) + "\n")
	_append_terminal("Job folder: " + job + "\n")


func _worker_exit() -> void:
	_steps()
	_read_terminal()
	if stopping:
		_finish("Cancelled.")
		return
	_show_diagnostics()
	var wheel := cache.path_join(str(packages.scons.url).get_file())
	# Retry only a pre-build interruption. The worker checks the wheel hash again.
	if active == "scons" and not retried_wheel and FileAccess.file_exists(wheel) and not FileAccess.file_exists(job.path_join("building")):
		var retry_job := job + "-retry"
		if DirAccess.make_dir_absolute(retry_job) == OK:
			_append_terminal("SCons setup interrupted. Retrying once with the cached wheel…\n")
			job = retry_job
			retried_wheel = true
			stopped_at = 0
			next_batch = 0
			seen = 0
			active = "python" if only == "" else only
			if only == "":
				started = Time.get_ticks_msec()
			_launch()
			return
	_finish("Worker exited during %s. See the job folder above." % DEPS.get(active, "build"))


func _register() -> void:
	if not choices.has("sdk"):
		folders.sdk = _sdk_path()
		_update_preview("sdk")
	if hovered == rows.sdk and row_tip.visible:
		_show_row_tip()
	# Let the editor discover the descriptor. An explicit load here would race
	# its scan and could leave fresh game processes without this extension.
	pid = -1
	scanning = true
	_refresh_build()
	scan_started = false
	elapsed = 0.0
	status.text = "Loading the extension…"
	_poll_registration()


func _load_notice(loaded: bool) -> String:
	if downloaded_this_run:
		return "Restart Godot to load the new build." if loaded else "Reopen the project to load the extension."
	return "Build verified." if loaded else "Extension not loaded yet."


func _poll_registration() -> void:
	var fs := EditorInterface.get_resource_filesystem()
	if elapsed > 30.0:
		_finish(_load_notice(false))
		return
	if fs.is_scanning():
		return
	if not scan_started:
		scan_started = true
		fs.scan()
		return
	if was_loaded:
		_finish(_load_notice(true))
	elif GDExtensionManager.is_extension_loaded(EXT) and ClassDB.class_exists(&"CppHello") and ClassDB.can_instantiate(&"CppHello"):
		_finish("Build verified.")
	elif elapsed > 5.0:
		_finish(_load_notice(false))


func _cancel() -> void:
	stopping = true
	_refresh_build()
	if probe_marker != "":
		_poll_python()
	elif downloading:
		request.cancel_request()
		DirAccess.remove_absolute(request.download_file)
		_finish("Download cancelled.")
	elif pid > 0:
		var marker := FileAccess.open(job.path_join("cancel"), FileAccess.WRITE)
		if marker:
			marker.close()
		else:
			stopping = false
			_refresh_build()
			status.text = "Unable to write cancellation request in " + job


# Only consume messages from this run, never sweep the shared jobs directory.
func _clean_messages(directory: String, inspection := false) -> void:
	for name in DirAccess.get_files_at(directory):
		var transient := name in ["catalog.json", "building", "python.name", "compiler.name", "result"]
		transient = transient or (name.begins_with("step-") and name.ends_with(".json"))
		transient = transient or (name.begins_with("python-") and name.ends_with(".ok"))
		transient = transient or (name.begins_with("terminal-") and name.ends_with(".txt"))
		if transient or (inspection and name in ["output.log", "worker.log"]):
			DirAccess.remove_absolute(directory.path_join(name))
	if inspection:
		DirAccess.remove_absolute(directory)


func _finish(message: String) -> void:
	_steps()
	if active != "":
		_state(active, "Unverified", "Cancelled" if stopping else "Failed", (Time.get_ticks_msec() - started) / 1000.0)
		active = ""
	_read_terminal()
	if job != "" and FileAccess.file_exists(job.path_join("result")) and FileAccess.get_file_as_string(job.path_join("result")) == "ok":
		_clean_messages(job)
	if stopping and only == "":
		# A cancelled probe does not invalidate a previously usable toolchain.
		_inventory(true)
	# A failed first build discards its staging tree, including the temporary SDK.
	if only == "" and rows.sdk.get_metadata(1) == "Downloaded" and not DirAccess.dir_exists_absolute(folders.get("sdk", "")):
		_inventory(true, "sdk")
	pid = -1
	scanning = false
	downloading = false
	_set_busy(false)
	only = ""
	status.text = message
	for key in DEPS:
		_apply_latest(key)


func _offline_changed(enabled: bool) -> void:
	EditorInterface.get_editor_settings().set_project_metadata(CACHE_KEY, "offline", enabled)
	if enabled:
		for client in fetching.values():
			client.cancel_request()
			client.queue_free()
		fetching.clear()
	elif window.visible:
		checked.clear()
		_refresh_catalog()


func _refresh_catalog() -> void:
	if offline.button_pressed or not _supported_host():
		return
	var urls := {
		"sdk":"https://api.github.com/repos/godotengine/godot-cpp/tags",
		"scons":"https://pypi.org/pypi/scons/json"
	}
	if OS.get_name() == "Windows":
		urls.python = "https://www.python.org/downloads/windows/"
		urls.compiler = "https://api.github.com/repos/brechtsanders/winlibs_mingw/releases"
		urls.llvm = "https://api.github.com/repos/mstorsjo/llvm-mingw/releases"
	for key in urls:
		if not fetching.has(key) and Time.get_unix_time_from_system() - checked.get(key, 0) > 21600:
			_fetch_release(key, urls[key])


func _fetch_release(key: String, url: String, extra := {}) -> void:
	var client := HTTPRequest.new()
	client.timeout = 15
	client.body_size_limit = 24000000 if key == "sdk" else 2000000
	client.max_redirects = 0
	add_child(client)
	fetching[key] = client
	client.request_completed.connect(func(result, code, _headers, body):
		client.queue_free()
		if fetching.get(key) != client:
			return
		fetching.erase(key)
		if result == HTTPRequest.RESULT_SUCCESS and code == 200 and not offline.button_pressed:
			_read_release(key, body, extra)
		if key == "python" and not extra.get("remaining", []).is_empty() and not offline.button_pressed:
			_python_digest(extra.remaining)
		elif key == "sdk" and not extra.get("remaining", []).is_empty() and not offline.button_pressed:
			_sdk_digest(extra.remaining)
	)
	if client.request(url, ["User-Agent: NativeCPP"]) != OK:
		fetching.erase(key)
		client.queue_free()


func _read_release(key: String, body: PackedByteArray, extra: Dictionary) -> void:
	var rx := RegEx.new()
	var data = null
	var pkg := {}
	var id := ""
	var raw := body.get_string_from_utf8()
	if key != "python" or not extra.is_empty():
		data = JSON.parse_string(raw)
		if data == null:
			return
	match key:
		"python":
			if extra.is_empty():
				rx.compile('python-(3[.][0-9]+[.][0-9]+)-embed-amd64[.]zip"')
				var candidates := []
				for hit in rx.search_all(raw):
					var v := hit.get_string(1)
					if int(v.get_slice(".", 1)) >= 12 and not versions.python.has(v) and v != defaults.python.label.get_slice(" ", 1) and v not in candidates:
						candidates.append(v)
				candidates.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) > 0)
				if not candidates.is_empty():
					_python_digest(candidates)
					return
			else:
				var digest: Dictionary = data.get("messageSignature", {}).get("messageDigest", {})
				if digest.get("algorithm") != "SHA2_256":
					return
				id = extra.version
				var tag := "python3" + id.get_slice(".", 1)
				pkg = {"label":"Python " + id, "folder":"python-" + id, "url":extra.url,
					"sha256":Marshalls.base64_to_raw(digest.digest).hex_encode(),
					"required":["python.exe", tag + ".dll", tag + ".zip", tag + "._pth", "_ssl.pyd", "_hashlib.pyd"]}
		"compiler", "llvm":
			if not data is Array:
				return
			var gcc := key == "compiler"
			var repo := "brechtsanders/winlibs_mingw" if gcc else "mstorsjo/llvm-mingw"
			rx.compile("^winlibs-x86_64-posix-seh-gcc-([0-9]+[.][0-9]+[.][0-9]+)-mingw-w64ucrt-[0-9.r-]+[.]zip$" if gcc else "^llvm-mingw-([0-9]{8})-ucrt-x86_64[.]zip$")
			for release in data:
				if release.get("draft", false) or release.get("prerelease", false):
					continue
				for asset in release.get("assets", []):
					var hit := rx.search(asset.name)
					if not hit or not str(asset.get("digest", "")).begins_with("sha256:") or not asset.browser_download_url.begins_with("https://github.com/" + repo + "/releases/download/"):
						continue
					var v := hit.get_string(1)
					id = ("gcc-" if gcc else "llvm-") + v
					pkg = {"label":("GCC " if gcc else "LLVM-MinGW ") + v, "folder":id if gcc else asset.name.trim_suffix(".zip"), "url":asset.browser_download_url, "sha256":asset.digest.substr(7)}
					if gcc:
						pkg.archive_root = "mingw64"
						pkg.expected = pkg.label
					_record_version("compiler", id, pkg)
					break
			checked[key] = Time.get_unix_time_from_system()
			_save_releases("compiler")
			return
		"scons":
			rx.compile("^4[.][0-9]+[.][0-9]+$")
			for version in data.get("releases", {}):
				id = version
				if not rx.search(id) or int(id.get_slice(".", 1)) < 5:
					continue
				for file in data.releases[id]:
					if file.filename.to_lower() == "scons-" + id + "-py3-none-any.whl" and not file.yanked and file.url.begins_with("https://files.pythonhosted.org/"):
						_record_version(key, id, {"label":"SCons " + id, "folder":"scons-" + id, "url":file.url, "sha256":file.digests.sha256})
						break
			checked[key] = Time.get_unix_time_from_system()
			_save_releases(key)
			return
		"sdk":
			if extra.is_empty():
				rx.compile("^godot-(4[.][0-9]+(?:[.][0-9]+)?)-stable$")
				var candidates := []
				for tag in data:
					var hit := rx.search(tag.name)
					if not hit:
						continue
					var v := hit.get_string(1)
					var minor := int(v.get_slice(".", 1))
					var commit: String = tag.commit.sha
					if minor >= 3 and minor <= Engine.get_version_info().minor and not versions.sdk.has(v) and defaults.sdk.label != "godot-cpp " + v and commit.length() == 40 and commit.is_valid_hex_number(false):
						candidates.append({"version":v, "commit":commit})
				candidates.sort_custom(func(a,b): return a.version.naturalnocasecmp_to(b.version) > 0)
				if not candidates.is_empty():
					_sdk_digest(candidates)
					return
			elif data is Dictionary and data.has("classes"):
				id = extra.version
				var hash := HashingContext.new()
				hash.start(HashingContext.HASH_SHA256)
				hash.update(body)
				pkg = {"label":"godot-cpp " + id, "folder":"godot-cpp-" + extra.commit, "project_folder":"godot-cpp-" + id, "url":"https://codeload.github.com/godotengine/godot-cpp/zip/" + extra.commit, "commit":extra.commit, "api_sha256":hash.finish().hex_encode()}
	checked[key] = Time.get_unix_time_from_system()
	if pkg.is_empty():
		return
	_record_version(key, id, pkg)
	_save_releases(key)


func _sdk_digest(candidates: Array) -> void:
	var entry: Dictionary = candidates.pop_front()
	entry.remaining = candidates
	_fetch_release("sdk", "https://raw.githubusercontent.com/godotengine/godot-cpp/" + entry.commit + "/gdextension/extension_api.json", entry)


# One immutable entry per release lets concurrent projects refresh independently.
func _import_catalog() -> void:
	var directory := cache.path_join("catalog")
	if not DirAccess.dir_exists_absolute(directory):
		return
	var changed := {}
	for name in DirAccess.get_files_at(directory):
		if not name.ends_with(".json"):
			continue
		var key := name.get_slice("_", 0)
		var id := name.get_basename().trim_prefix(key + "_")
		if not versions.has(key) or versions[key].has(id):
			continue
		var parser := JSON.new()
		if parser.parse(FileAccess.get_file_as_string(directory.path_join(name))) != OK or not parser.data is Dictionary:
			continue
		var pkg: Dictionary = parser.data
		if not _valid_release(key, id, pkg):
			continue
		if key == "sdk" and int(id.get_slice(".", 1)) > Engine.get_version_info().minor:
			continue
		if not releases.has(key):
			releases[key] = {}
		releases[key][id] = pkg
		versions[key][id] = pkg
		changed[key] = true
	for key in changed:
		if latest.has(key):
			_apply_latest(key)


func _valid_release(key: String, id: String, pkg: Dictionary) -> bool:
	var hash_value = pkg.get("api_sha256" if key == "sdk" else "sha256")
	if not hash_value is String or hash_value.length() != 64 or not hash_value.is_valid_hex_number(false):
		return false
	for field in ["url", "folder", "label"]:
		if not pkg.get(field) is String or pkg[field].is_empty():
			return false
	if not pkg.folder.is_valid_filename() or pkg.folder in [".", ".."] or not id.is_valid_filename():
		return false
	var hosts := {"sdk":"codeload.github.com", "python":"www.python.org", "compiler":"github.com", "scons":"files.pythonhosted.org"}
	return pkg.url.begins_with("https://" + hosts[key] + "/")


func _cache_release(key: String, id: String, pkg: Dictionary) -> void:
	var directory := cache.path_join("catalog")
	var path := directory.path_join(key + "_" + id + ".json")
	var content := JSON.stringify(pkg)
	if FileAccess.file_exists(path) and FileAccess.get_file_as_string(path) == content:
		return
	var temp := path + ".%d.tmp" % OS.get_process_id()
	if DirAccess.make_dir_recursive_absolute(directory) == OK:
		var file := FileAccess.open(temp, FileAccess.WRITE)
		if file:
			file.store_string(content)
			file.close()
			if FileAccess.get_file_as_string(temp) == content and DirAccess.rename_absolute(temp, path) == OK:
				return
			DirAccess.remove_absolute(temp)
	_append_terminal("Could not save the offline catalog entry for %s.\n" % pkg.label)


func _record_version(key: String, id: String, pkg: Dictionary) -> void:
	if not _valid_release(key, id, pkg):
		return
	if releases.get(key, {}).has(id):
		_cache_release(key, id, pkg)
	if versions[key].has(id) or defaults[key].folder == pkg.folder:
		return
	for option in versions[key].values():
		if option.get("label", "").get_slice(" ", 0) == pkg.label.get_slice(" ", 0) and option.get("label", "").get_slice(" ", 1) == pkg.label.get_slice(" ", 1):
			return
	if not releases.has(key):
		releases[key] = {}
	_cache_release(key, id, pkg)
	releases[key][id] = pkg
	versions[key][id] = pkg


func _save_releases(key: String) -> void:
	EditorInterface.get_editor_settings().set_project_metadata(CACHE_KEY, "release_history", releases.duplicate(true))
	_apply_latest(key)


func _apply_latest(key: String) -> void:
	if busy or pending.has(key):
		checked.erase(key)
		return
	var old: String = latest[key]
	latest[key] = _newest(key)
	if old != latest[key] and selected_versions[key] == "auto" and (not choices.has(key) or _automatic_path(key, _visible_path(key))):
		choices.erase(key)
		_apply_version(key, "auto")
		_inventory(true, key)
		_audit(key)


func _python_digest(candidates: Array) -> void:
	var v: String = candidates.pop_front()
	var url := "https://www.python.org/ftp/python/%s/python-%s-embed-amd64.zip" % [v, v]
	_fetch_release("python", url + ".sigstore", {"version":v, "url":url, "remaining":candidates})
