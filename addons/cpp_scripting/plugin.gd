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
var offline: CheckBox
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


func _dependencies(layout: VBoxContainer) -> void:
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", roundi(12 * EditorInterface.get_editor_scale()))
	grid.add_theme_constant_override("v_separation", roundi(6 * EditorInterface.get_editor_scale()))
	layout.add_child(HSeparator.new())
	layout.add_child(grid)
	for key in ["", "python", "compiler", "sdk", "scons"]:
		var cells := []
		var titles := ["Dependency", "Status", "Elapsed", "Source / local time"]
		for col in range(4):
			var cell := Label.new()
			grid.add_child(cell)
			cell.text = titles[col] if key == "" else (DEPS[key] if col == 0 else "—")
			cell.clip_text = true
			cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cell.size_flags_stretch_ratio = [1.2, 1.1, 0.8, 1.65][col]
			if key == "":
				cell.modulate.a = 0.72
			cells.append(cell)
		if key != "":
			rows[key] = cells
	layout.add_child(HSeparator.new())


func _state(key: String, value: String, detail: String, seconds := -1.0) -> void:
	var cells: Array = rows[key]
	cells[1].text = value
	cells[1].tooltip_text = value
	var dark := summary.get_theme_color("font_color").get_luminance() > 0.45
	var color := Color("8cc4ff") if dark else Color("175ca1")
	if value == "Verified":
		color = Color("78dfa6") if dark else Color("14683b")
	elif value == "Unverified":
		color = Color("ffbb80") if dark else Color("964400")
	cells[1].add_theme_color_override("font_color", color)
	cells[2].text = "—" if seconds < 0 else "%.2f s" % seconds
	cells[3].text = detail
	cells[3].tooltip_text = detail


func _inventory(reset := false) -> void:
	var win := OS.get_name() == "Windows"
	var paths := OS.get_environment("PATH").split(";" if win else ":", false)
	var py := custom_python.text.strip_edges()
	var bin := custom_bin.text.strip_edges()
	var has_py := FileAccess.file_exists(py) if py != "" else false
	var has_cc := false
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
			has_cc = has_cc or complete
	var sdk := "res://native_game/godot-cpp/"
	var sc := cache.path_join(packages.scons.folder)
	var found := {"python": has_py, "compiler": has_cc,
		"sdk": FileAccess.file_exists(sdk + "SConstruct") and FileAccess.file_exists(sdk + "gdextension/extension_api.json") and FileAccess.get_sha256(sdk + "gdextension/extension_api.json") == "23d807e3f914f7a91b152a8a7b03638d4853f8e642b79f10ce85a43b44340bfd",
		"scons": FileAccess.file_exists(sc.path_join("SCons/__main__.py")) and FileAccess.file_exists(sc.path_join("SCons/Script/__init__.py"))}
	for key in DEPS:
		if not reset and rows[key][2].text != "—" and (rows[key][1].text == "Verified") == found[key]:
			continue
		_state(key, "Verified" if found[key] else "Unverified", "Installed" if found[key] else "Missing")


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
	window.title = "C++ Scripting  •  Setup 0.1.5.1"
	window.get_ok_button().text = "Close"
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
	layout.add_theme_constant_override("separation", roundi(9 * EditorInterface.get_editor_scale()))
	scroll.add_child(layout)
	summary = _label(layout, "")
	summary.add_theme_font_size_override("font_size", roundi(18 * EditorInterface.get_editor_scale()))
	_label(layout, "Setup downloads missing tools and runs native code. Only build projects you trust.")
	_dependencies(layout)
	var row := HFlowContainer.new()
	layout.add_child(row)
	offline = CheckBox.new()
	offline.text = "Offline"
	offline.button_pressed = EditorInterface.get_editor_settings().get_project_metadata(CACHE_KEY, "offline", false)
	row.add_child(offline)
	var toggle := Button.new()
	toggle.toggle_mode = true
	toggle.text = "Tool paths"
	row.add_child(toggle)
	var open_cache := Button.new()
	open_cache.text = "Open cache"
	open_cache.tooltip_text = cache
	open_cache.pressed.connect(_open_cache)
	row.add_child(open_cache)
	var open_project := Button.new()
	open_project.text = "Open source"
	open_project.pressed.connect(func():
		var path := ProjectSettings.globalize_path("res://native_game")
		OS.shell_open(path if DirAccess.dir_exists_absolute(path) else ProjectSettings.globalize_path("res://"))
	)
	row.add_child(open_project)
	var advanced := VBoxContainer.new()
	layout.add_child(advanced)
	advanced.visible = false
	toggle.toggled.connect(advanced.set_visible)
	custom_bin = _path_field(advanced, "Compiler bin folder (blank for automatic detection)", "bin")
	custom_python = _path_field(advanced, "Python executable (blank for automatic detection)", "python")
	custom_bin.text_changed.connect(func(_value): _inventory(true))
	custom_python.text_changed.connect(func(_value): _inventory(true))
	status = _label(layout, "")
	progress = ProgressBar.new()
	progress.show_percentage = false
	progress.visible = false
	layout.add_child(progress)
	output = TextEdit.new()
	output.editable = false
	output.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	output.custom_minimum_size.y = 65 * EditorInterface.get_editor_scale()
	layout.add_child(output)
	start = window.add_button("Set Up & Build", true)
	start.pressed.connect(_begin)
	cancel = window.add_button("Cancel build", true)
	cancel.pressed.connect(_cancel)
	cancel.visible = false


func _open() -> void:
	var version := Engine.get_version_info()
	summary.text = "Godot %s   /   %s   /   %s" % [version.string, OS.get_name(), Engine.get_architecture_name()]
	if not busy:
		_inventory()
		start.text = "Build & Verify" if FileAccess.file_exists(EXT) else "Set Up & Build"
		if output.text.is_empty():
			status.text = "Ready to set up C++."
			if GDExtensionManager.is_extension_loaded(EXT) and ClassDB.can_instantiate(&"CppHello"):
				status.text = "CppHello is registered in this editor."
			output.text = "Project    %s\nCache     %s\n\nAfter setup, add CppHello to a scene and run it." % [ProjectSettings.globalize_path("res://native_game"), cache]
	var available := EditorInterface.get_base_control().get_viewport_rect().size
	var preferred := Vector2(720, 615) * EditorInterface.get_editor_scale()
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
	boot_log += "Python  " + python_source + "\n"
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
	status.text = ("Cancelling…" if stopping else "Setting up and testing C++  •  %d s" % int(elapsed))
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
			_finish("Cancelled." if stopping else "Setup stopped. See the output below.")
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
	status.text = "Build verified. Waiting for Godot to register the extension…"
	_poll_registration()


func _poll_registration() -> void:
	var fs := EditorInterface.get_resource_filesystem()
	if elapsed > 30.0:
		_finish("Build verified. Reopen the project to finish registering CppHello.")
		return
	if fs.is_scanning():
		return
	if not scan_started:
		scan_started = true
		fs.scan()
		return
	if was_loaded:
		_finish("Build verified. Restart Godot to ensure the new version is loaded.")
	elif GDExtensionManager.is_extension_loaded(EXT) and ClassDB.class_exists(&"CppHello") and ClassDB.can_instantiate(&"CppHello"):
		_finish("Ready. Add CppHello to your scene and run it.")
	elif elapsed > 5.0:
		_finish("Build verified. Reopen the project to register CppHello.")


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
	_append_terminal("\n" + message + "\n")
	pid = -1
	scanning = false
	downloading = false
	_set_busy(false)
	status.text = message
	start.text = "Build & Verify" if FileAccess.file_exists(EXT) else "Set Up & Build"
