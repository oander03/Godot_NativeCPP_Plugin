@tool
extends EditorPlugin

const MENU := "Set Up C++…"
const BASE := "res://addons/cpp_scripting/"
const EXT := "res://native_game/game.gdextension"
const CACHE_KEY := "cpp_scripting_v01"

var window: AcceptDialog
var summary: Label
var status: Label
var output: TextEdit
var progress: ProgressBar
var start: Button
var cancel: Button
var offline: Button
var custom_bin: LineEdit
var custom_python: LineEdit
var request: HTTPRequest
var packages: Dictionary
var cache: String
var job := ""
var python := ""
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


const DEPS := {"python":"Python", "compiler":"C++ compiler", "sdk":"godot-cpp 4.5", "scons":"SCons 4.9.1"}
var rows := {}
var active := ""
var started := 0
var seen := 0
var retried_wheel := false
var stopped_at := 0
var boot_log := ""
var python_source := "Installed"


var ui = preload("res://addons/cpp_scripting/installer_style.gd").new()
var indicators := {}


func _glyph(parent: Control, key: String, color: Color, size := 16) -> TextureRect:
	var item := TextureRect.new()
	item.texture = ui.icon(key, color, size)
	item.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	parent.add_child(item)
	return item


func _dependencies(layout: VBoxContainer) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", ui.box(ui.layer, 1, 1, 9, ui.edge))
	layout.add_child(panel)
	var table := VBoxContainer.new()
	table.add_theme_constant_override("separation", 0)
	panel.add_child(table)
	var colors := {"python": Color("ffcd69") if ui.dark else Color("996300"), "compiler": ui.accent,
		"sdk": Color("7fd3ee") if ui.dark else Color("087493"), "scons": Color("bca5ff") if ui.dark else Color("7446b7")}
	for key in ["", "python", "compiler", "sdk", "scons"]:
		var headline: bool = key == ""
		var strip := PanelContainer.new()
		var surface: StyleBoxFlat = ui.box(ui.canvas.lerp(ui.edge, 0.55) if headline else ui.layer, 14, 4, 0)
		if headline:
			surface.corner_radius_top_left = ui.px(8)
			surface.corner_radius_top_right = ui.px(8)
		else:
			surface.border_width_top = 1
			surface.border_color = ui.edge
		if key == "scons":
			surface.corner_radius_bottom_left = ui.px(8)
			surface.corner_radius_bottom_right = ui.px(8)
		strip.add_theme_stylebox_override("panel", surface)
		strip.custom_minimum_size.y = ui.px(32 if headline else 41)
		table.add_child(strip)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", ui.px(9))
		strip.add_child(line)
		var cells := []
		for col in range(4):
			var slot := HBoxContainer.new()
			slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			slot.size_flags_stretch_ratio = [1.45, 1.43, 0.8, 0.93][col]
			slot.add_theme_constant_override("separation", ui.px(8))
			line.add_child(slot)
			if col == 2:
				slot.alignment = BoxContainer.ALIGNMENT_END
			elif col == 3:
				slot.alignment = BoxContainer.ALIGNMENT_CENTER
			if not headline and col == 0:
				_glyph(slot, key, colors[key], 19)
			if not headline and col == 1:
				var pill := PanelContainer.new()
				pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				slot.add_child(pill)
				var group := HBoxContainer.new()
				group.add_theme_constant_override("separation", ui.px(5))
				pill.add_child(group)
				indicators[key] = [pill, _glyph(group, "pending", ui.accent, 14)]
				slot = group
			var cell := Label.new()
			slot.add_child(cell)
			cell.text = ["DEPENDENCY", "STATUS", "ELAPSED", "LOCATION"][col] if headline else (DEPS[key] if col == 0 else "—")
			if headline:
				ui.font(cell, 11, ui.muted, "bold")
			else:
				ui.font(cell, 14 if col == 0 else 12 if col in [1, 2] else 13, ui.ink if col == 0 else ui.muted, "source" if col == 2 else "")
			cells.append(cell)
		if not headline:
			rows[key] = cells


func _state(key: String, value: String, detail: String, seconds := -1.0) -> void:
	var cells: Array = rows[key]
	var display := value
	if value == "Verified":
		display = "Downloaded"
	elif value == "Unverified" and detail == "Missing":
		display = "Not Downloaded"
	elif value == "Downloaded":
		display = "Unpacking"
	cells[1].text = display
	cells[1].tooltip_text = display
	var color: Color = ui.accent
	var symbol := "pending"
	if value == "Verified":
		color = ui.good
		symbol = "check"
	elif value == "Unverified":
		color = ui.warn if detail == "Missing" else ui.muted
		symbol = "missing" if detail == "Missing" else "pending"
	cells[1].add_theme_color_override("font_color", color)
	indicators[key][0].add_theme_stylebox_override("panel", ui.box(Color(color, 0.10), 8, 3, 12))
	indicators[key][1].texture = ui.icon(symbol, color, 14)
	cells[2].text = "—" if seconds < 0 else ("<0.01 s" if seconds < 0.005 else "%.2f s" % seconds)
	var location := "—"
	if key == "sdk":
		location = "Project"
	elif key == "scons":
		location = "Cache"
	elif key == "python":
		if custom_python.text.strip_edges() != "":
			location = "Custom"
		elif OS.get_name() == "Windows" and FileAccess.file_exists(cache.path_join(packages.python.folder).path_join("python.exe")):
			location = "Cache"
		else:
			location = "System"
	elif key == "compiler":
		location = "Custom" if custom_bin.text.strip_edges() != "" else "System"
		if detail in ["System", "Cache", "Custom"]:
			location = detail
		elif detail == "From cache" or detail.begins_with("Downloaded "):
			location = "Cache"
	if value == "Verified":
		cells[3].text = location
	elif value == "Unverified":
		cells[3].text = "—"
		cells[1].tooltip_text = detail
	cells[3].tooltip_text = cells[3].text


func _inventory(reset := false) -> void:
	var win := OS.get_name() == "Windows"
	var paths := OS.get_environment("PATH").split(";" if win else ":", false)
	var py := custom_python.text.strip_edges()
	var bin := custom_bin.text.strip_edges()
	var has_py := FileAccess.file_exists(py) if py != "" else false
	var has_cc := false
	var cc_location := "System"
	paths.append(cache.path_join(packages.compiler.folder).path_join("bin"))
	paths.append(cache.path_join(packages.python.folder))
	if bin != "":
		paths.append(bin)
	for folder in paths:
		if not folder.is_absolute_path() or folder.to_lower().contains("windowsapps"):
			continue
		if py == "" and FileAccess.file_exists(folder.path_join("python.exe" if win else "python3")):
			has_py = true
		if bin == "" or folder == bin:
			var complete := true
			for exe in ["g++", "gcc", "ar"]:
				if not FileAccess.file_exists(folder.path_join(exe + (".exe" if win else ""))):
					complete = false
			if complete and not has_cc:
				has_cc = true
				if bin != "":
					cc_location = "Custom"
				elif folder == cache.path_join(packages.compiler.folder).path_join("bin"):
					cc_location = "Cache"
	var sdk := "res://native_game/godot-cpp/"
	var sc := cache.path_join(packages.scons.folder)
	var found := {"python": has_py, "compiler": has_cc,
		"sdk": FileAccess.file_exists(sdk + "SConstruct") and FileAccess.file_exists(sdk + "gdextension/extension_api.json") and FileAccess.get_sha256(sdk + "gdextension/extension_api.json") == "23d807e3f914f7a91b152a8a7b03638d4853f8e642b79f10ce85a43b44340bfd",
		"scons": FileAccess.file_exists(sc.path_join("SCons/__main__.py")) and FileAccess.file_exists(sc.path_join("SCons/Script/__init__.py"))}
	# An incomplete installation or an unchecked archive is not a confirmed absence.
	var uncertain := {
		"sdk": DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(sdk)) or FileAccess.file_exists(cache.path_join(packages.sdk.folder + ".zip")),
		"scons": DirAccess.dir_exists_absolute(sc) or FileAccess.file_exists(cache.path_join(str(packages.scons.url).get_file())),
		"python": py != "" or FileAccess.file_exists(cache.path_join(str(packages.python.url).get_file())),
		"compiler": bin != "" or FileAccess.file_exists(cache.path_join(str(packages.compiler.url).get_file()))
	}
	for key in DEPS:
		if not reset and rows[key][2].text != "—" and rows[key][1].text == "Downloaded" and found[key]:
			continue
		if found[key]:
			_state(key, "Verified", cc_location if key == "compiler" else "Installed")
		else:
			_state(key, "Unverified", "Needs verification" if uncertain[key] else "Missing")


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
		if not item is Array or item.size() != 4 or not rows.has(item[0]):
			continue
		var key: String = item[0]
		var seconds: float = item[2]
		if key == "python":
			seconds = (Time.get_ticks_msec() - started) / 1000.0
			if item[1] == "Verified":
				item[3] = python_source
		else:
			started = Time.get_ticks_msec() - roundi(seconds * 1000)
		active = "" if item[1] in ["Verified", "Unverified"] else key
		_state(key, item[1], item[3], seconds)
	if active != "":
		rows[active][2].text = "%.2f s" % ((Time.get_ticks_msec() - started) / 1000.0)


func _enter_tree() -> void:
	packages = JSON.parse_string(FileAccess.get_file_as_string(BASE + "packages.json"))
	cache = OS.get_cache_dir().path_join("godot-cpp-setup/0.1")
	request = HTTPRequest.new()
	request.use_threads = true
	request.timeout = 150.0
	request.body_size_limit = 16000000
	add_child(request)
	request.request_completed.connect(_download_done)
	_create_window()
	add_tool_menu_item(MENU, _open)
	set_process(false)


func _exit_tree() -> void:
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


func _path_field(parent: Control, hint: String, key: String) -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = hint
	field.text = EditorInterface.get_editor_settings().get_project_metadata(CACHE_KEY, key, "")
	parent.add_child(field)
	return field


func _create_window() -> void:
	window = AcceptDialog.new()
	window.title = "C++ Setup    ·    0.1.6.2"
	window.get_ok_button().text = "Close"
	window.exclusive = false
	window.add_theme_stylebox_override("panel", ui.box(ui.canvas, 16, 14, 7))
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
	layout.add_theme_constant_override("separation", roundi(9 * EditorInterface.get_editor_scale()))
	scroll.add_child(layout)
	var header := HBoxContainer.new()
	layout.add_child(header)
	header.add_theme_constant_override("separation", ui.px(9))
	_glyph(header, "package", ui.accent, 25)
	var heading := Label.new()
	heading.text = "Dependency Installer"
	ui.font(heading, 20, ui.ink, "bold")
	header.add_child(heading)
	summary = _label(header, "")
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ui.font(summary, 12, ui.muted)
	var subtitle := _label(layout, "Detects the C++ dependencies your project needs and installs any that are missing.")
	ui.font(subtitle, 13, ui.muted)
	_dependencies(layout)
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", roundi(8 * EditorInterface.get_editor_scale()))
	layout.add_child(row)
	offline = Button.new()
	offline.toggle_mode = true
	ui.button(offline, "offline")
	offline.tooltip_text = "Use installed tools and cached downloads only."
	offline.text = "Offline"
	offline.button_pressed = EditorInterface.get_editor_settings().get_project_metadata(CACHE_KEY, "offline", false)
	row.add_child(offline)
	var toggle := Button.new()
	toggle.toggle_mode = true
	toggle.text = "Tool paths"
	ui.button(toggle, "tools")
	row.add_child(toggle)
	var open_cache := Button.new()
	open_cache.text = "Open cache"
	ui.button(open_cache, "folder")
	open_cache.tooltip_text = cache
	open_cache.pressed.connect(_open_cache)
	row.add_child(open_cache)
	var open_project := Button.new()
	open_project.text = "Source files"
	ui.button(open_project, "files")
	open_project.pressed.connect(func():
		var path := ProjectSettings.globalize_path("res://native_game")
		OS.shell_open(path if DirAccess.dir_exists_absolute(path) else ProjectSettings.globalize_path("res://"))
	)
	row.add_child(open_project)
	var advanced := VBoxContainer.new()
	layout.add_child(advanced)
	advanced.visible = false
	toggle.toggled.connect(advanced.set_visible)
	custom_bin = _path_field(advanced, "Compiler bin folder · Auto-detect", "bin")
	custom_python = _path_field(advanced, "Python executable · Auto-detect", "python")
	custom_bin.text_changed.connect(func(_value): _inventory(true))
	custom_python.text_changed.connect(func(_value): _inventory(true))
	var log_header := HBoxContainer.new()
	layout.add_child(log_header)
	log_header.add_theme_constant_override("separation", ui.px(7))
	_glyph(log_header, "log", ui.accent, 17)
	var caption := Label.new()
	caption.text = "Build log"
	caption.add_theme_font_override("font", EditorInterface.get_base_control().get_theme_font("bold", "EditorFonts"))
	ui.font(caption, 14, ui.ink)
	log_header.add_child(caption)
	status = _label(log_header, "")
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ui.font(status, 12, ui.accent)
	var copy := Button.new()
	copy.flat = true
	copy.icon = ui.icon("copy", ui.muted)
	copy.tooltip_text = "Copy build log"
	copy.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	copy.pressed.connect(func(): DisplayServer.clipboard_set(output.text))
	log_header.add_child(copy)
	progress = ProgressBar.new()
	progress.show_percentage = false
	progress.visible = false
	layout.add_child(progress)
	output = TextEdit.new()
	output.editable = false
	ui.font(output, 12, Color("c7d3e6"), "source")
	output.add_theme_constant_override("line_spacing", ui.px(4))
	output.add_theme_color_override("font_readonly_color", Color("c7d3e6"))
	output.add_theme_stylebox_override("read_only", ui.box(Color("0e131c"), 12, 9, 8, ui.edge))
	output.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	output.custom_minimum_size.y = 65 * EditorInterface.get_editor_scale()
	layout.add_child(output)
	var footer := window.get_ok_button().get_parent() as HBoxContainer
	ui.button(window.get_ok_button())
	footer.add_theme_constant_override("separation", ui.px(8))
	footer.alignment = BoxContainer.ALIGNMENT_END
	for item in footer.get_children(true):
		if item is Control and not item is Button:
			item.size_flags_horizontal = Control.SIZE_SHRINK_END
	start = Button.new()
	start.text = "Set Up & Build"
	start.tooltip_text = "This runs native code. Only build projects you trust."
	ui.button(start, "play", true)
	footer.add_child(start)
	start.pressed.connect(_begin)
	cancel = Button.new()
	cancel.text = "Cancel build"
	ui.button(cancel)
	footer.add_child(cancel)
	cancel.pressed.connect(_cancel)
	cancel.visible = false


func _open() -> void:
	var version := Engine.get_version_info()
	summary.text = "Godot %d.%d   ·   %s   ·   %s" % [version.major, version.minor, OS.get_name(), Engine.get_architecture_name()]
	if not busy:
		_inventory()
		start.text = "Build & Verify" if FileAccess.file_exists(EXT) else "Set Up & Build"
		if output.text.is_empty():
			status.text = "Ready to build."
			if GDExtensionManager.is_extension_loaded(EXT) and ClassDB.can_instantiate(&"CppHello"):
				status.text = "CppHello is ready."
			output.text = "Project    %s\nCache     %s" % [ProjectSettings.globalize_path("res://native_game"), cache]
	var available := EditorInterface.get_base_control().get_viewport_rect().size
	var preferred := Vector2(620, 645) * EditorInterface.get_editor_scale()
	var target := Vector2i(preferred.min(available * 0.88))
	window.min_size = target
	window.popup_centered(target)


func _open_cache() -> void:
	if DirAccess.make_dir_recursive_absolute(cache) == OK:
		OS.shell_open(cache)
	else:
		status.text = "Cannot create " + cache


func _set_busy(value: bool) -> void:
	busy = value
	start.disabled = value
	cancel.visible = value
	cancel.disabled = false
	progress.visible = value
	progress.indeterminate = value
	offline.disabled = value
	custom_bin.editable = not value
	custom_python.editable = not value
	set_process(value)


func _begin() -> void:
	if busy:
		return
	var v := Engine.get_version_info()
	if v.major != 4 or v.minor < 5 or OS.has_feature("double"):
		status.text = "Use a single-precision Godot 4.5 or newer 4.x editor."
		return
	if OS.get_name() not in ["Windows", "Linux"] or Engine.get_architecture_name() != "x86_64":
		status.text = "v0.1 supports Windows and Linux x86_64 editors."
		return
	if EditorInterface.is_playing_scene():
		status.text = "Stop the running game before building."
		return
	was_loaded = GDExtensionManager.is_extension_loaded(EXT)
	if not was_loaded and ClassDB.class_exists(&"CppHello"):
		status.text = "Another extension already registered CppHello. Setup stopped."
		return
	for entry in ProjectSettings.get_global_class_list():
		if entry["class"] == "CppHello":
			status.text = "A project script already uses the name CppHello."
			return
	var settings := EditorInterface.get_editor_settings()
	settings.set_project_metadata(CACHE_KEY, "bin", custom_bin.text.strip_edges())
	settings.set_project_metadata(CACHE_KEY, "python", custom_python.text.strip_edges())
	settings.set_project_metadata(CACHE_KEY, "offline", offline.button_pressed)
	job = cache.path_join("jobs/%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(job) != OK:
		status.text = "Cannot create job folder in " + cache
		return
	elapsed = 0
	stopping = false
	next_batch = 0
	_set_busy(true)
	status.text = "Checking the toolchain…"
	_inventory(true)
	seen = 0
	retried_wheel = false
	stopped_at = 0
	active = "python"
	started = Time.get_ticks_msec()
	python_source = "Installed"
	boot_log = "Checking Python…\n"
	output.text = boot_log
	_state("python", "Checking", "", 0.0)
	python = custom_python.text.strip_edges()
	if not python.is_empty():
		if not python.is_absolute_path() or not FileAccess.file_exists(python):
			_finish("Choose the full path to a Python 3.9+ executable.")
			return
	elif OS.get_name() == "Windows":
		python = cache.path_join(packages.python.folder).path_join("python.exe")
		if not FileAccess.file_exists(python):
			for folder in OS.get_environment("PATH").split(";", false):
				if folder.is_absolute_path() and not folder.to_lower().contains("windowsapps") and FileAccess.file_exists(folder.path_join("python.exe")):
					python = folder.path_join("python.exe")
					break
			if not FileAccess.file_exists(python):
				_bootstrap()
				return
	else:
		python = "python3"
	_launch()


func _bootstrap() -> void:
	var archive := cache.path_join(str(packages.python.url).get_file())
	if FileAccess.file_exists(archive):
		python_source = "From cache"
		_unpack_python(archive)
	elif offline.button_pressed:
		_finish("Offline mode requires " + archive)
	else:
		status.text = "Downloading portable Python 3.12.10…"
		_state("python", "Downloading", "", 0.0)
		boot_log += status.text + "\n"
		output.text = boot_log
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
	boot_log += "Python downloaded.\n"
	output.text = boot_log
	_unpack_python(request.download_file)


func _unpack_python(archive: String) -> void:
	if FileAccess.get_sha256(archive) != packages.python.sha256:
		_finish("Python checksum mismatch. Remove the suspect archive and retry. " + archive)
		return
	var zip := ZIPReader.new()
	var folder := job.path_join("python")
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
	if not FileAccess.file_exists(folder.path_join("python.exe")) or DirAccess.rename_absolute(folder, python.get_base_dir()) != OK:
		_finish("Cannot install Python. Check the cache for an incomplete installation.")
		return
	if archive.begins_with(job):
		DirAccess.rename_absolute(archive, cache.path_join(str(packages.python.url).get_file()))
	_launch()


func _launch() -> void:
	var args := PackedStringArray(["-I", ProjectSettings.globalize_path(BASE + "setup.py"),
		"--project", ProjectSettings.globalize_path("res://").trim_suffix("/"),
		"--cache", cache, "--job", job, "--godot", OS.get_executable_path()])
	if offline.button_pressed:
		args.append("--offline")
	if not custom_bin.text.strip_edges().is_empty():
		args.append_array(["--compiler", custom_bin.text.strip_edges()])
	pid = OS.create_process(python, args)
	if pid <= 0:
		_finish("Cannot start Python. Choose its executable under Tool paths.")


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
	status.text = ("Cancelling…" if stopping else "Building and checking  ·  %d s" % int(elapsed))
	var result_path := job.path_join("result")
	if FileAccess.file_exists(result_path):
		var result := FileAccess.get_file_as_string(result_path)
		if result.is_empty() and OS.is_process_running(pid):
			return
		_steps()
		_read_terminal()
		if result == "ok":
			_register()
		else:
			if not stopping:
				_show_diagnostics()
			_finish("Cancelled." if stopping else "Build stopped. Check the log.")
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
			active = "python"
			started = Time.get_ticks_msec()
			_launch()
			return
	_finish("Worker exited during %s. See the job folder above." % DEPS.get(active, "build"))


func _register() -> void:
	# Let the editor discover the descriptor. An explicit load here would race
	# its scan and could leave fresh game processes without this extension.
	pid = -1
	cancel.visible = false
	scanning = true
	scan_started = false
	elapsed = 0.0
	status.text = "Loading the extension…"
	_poll_registration()


func _poll_registration() -> void:
	var fs := EditorInterface.get_resource_filesystem()
	if elapsed > 30.0:
		_finish("Reopen the project to load CppHello.")
		return
	if fs.is_scanning():
		return
	if not scan_started:
		scan_started = true
		fs.scan()
		return
	if was_loaded:
		_finish("Restart Godot to load the new build.")
	elif GDExtensionManager.is_extension_loaded(EXT) and ClassDB.class_exists(&"CppHello") and ClassDB.can_instantiate(&"CppHello"):
		_finish("Ready. Add CppHello to your scene and run it.")
	elif elapsed > 5.0:
		_finish("Reopen the project to load CppHello.")


func _cancel() -> void:
	stopping = true
	cancel.disabled = true
	if downloading:
		request.cancel_request()
		DirAccess.remove_absolute(request.download_file)
		_finish("Download cancelled.")
	elif pid > 0:
		var marker := FileAccess.open(job.path_join("cancel"), FileAccess.WRITE)
		if marker:
			marker.close()
		else:
			status.text = "Unable to write cancellation request in " + job


func _finish(message: String) -> void:
	_steps()
	if active != "":
		_state(active, "Unverified", "Cancelled" if stopping else "Failed", (Time.get_ticks_msec() - started) / 1000.0)
		active = ""
	_read_terminal()

	pid = -1
	scanning = false
	downloading = false
	_set_busy(false)
	status.text = message
	start.text = "Build & Verify" if FileAccess.file_exists(EXT) else "Set Up & Build"
