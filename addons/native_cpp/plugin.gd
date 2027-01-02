@tool
extends EditorPlugin

enum Phase { IDLE, PROBING, DOWNLOADING, WORKER, SCANNING }

const MENU := "NativeC++…"
const EXT := "res://native_game/game.gdextension"

const Catalog := preload("release_catalog.gd")
const Toolchain := preload("toolchain.gd")
const InstallerView := preload("installer_view.gd")
const DEPS := Catalog.DEPS
const BASE := Catalog.BASE
const POLL_INTERVAL := 0.075

var catalog: Catalog
var tools: Toolchain
var view: InstallerView

var downloaded_this_run := false
var request := HTTPRequest.new()
var job := ""
var python := ""
var python_queue: Array[String] = []
var probe_marker := ""
var probe_started := 0
var pid := -1
var phase := Phase.IDLE
var busy: bool:
	get: return phase != Phase.IDLE
var was_loaded := false
var scan_started := false
var elapsed := 0.0
var poll_elapsed := 0.0
var next_batch := 0
var stopping := false
var active := ""
var started := 0
var seen := 0
var retried_wheel := false
var stopped_at := 0
var only := ""
var audits := {}
var compiler_probe := -1
var scan_generation := 0
var replacing_path := ""
var scan_tokens := {}
var python_probe := -1
var update_runner := ""
var trusted := false
var prompt: ConfirmationDialog
var attachment := preload("attachment.gd").new()


func _enter_tree() -> void:
	catalog = Catalog.new()
	add_child(catalog)
	tools = Toolchain.new(catalog)
	view = InstallerView.new()
	add_child(view)
	view.setup(tools)
	view.rescan_requested.connect(_rescan)
	view.build_requested.connect(_build_project)
	view.install_requested.connect(_install_row)
	view.version_selected.connect(_select_version)
	view.folder_selected.connect(_set_choice)
	catalog.releases_changed.connect(_apply_latest)
	catalog.warning.connect(view.append_terminal)
	tools.state_changed.connect(_refresh_build.unbind(2))
	_refresh_build()
	request.use_threads = true
	request.timeout = 150.0
	request.max_redirects = 0
	request.body_size_limit = 16000000
	add_child(request)
	request.request_completed.connect(_download_done)
	var refresh_timer := Timer.new()
	refresh_timer.wait_time = 300
	refresh_timer.timeout.connect(func():
		if view.window.visible and not view.compact_build and not busy:
			catalog.refresh_catalog()
	)
	add_child(refresh_timer)
	refresh_timer.start()
	add_tool_menu_item(MENU, _request_open)
	add_child(attachment)
	attachment.setup(self)
	_register_source_extensions()
	set_process(false)


func _register_source_extensions() -> void:
	const KEY := "docks/filesystem/textfile_extensions"
	var settings := EditorInterface.get_editor_settings()
	if not settings.has_setting(KEY):
		return
	var current := str(settings.get_setting(KEY))
	var extensions := current.split(",", false)
	var count := extensions.size()
	for ext in ["cpp", "h", "hpp"]:
		if ext not in extensions:
			extensions.append(ext)
	if extensions.size() != count:
		settings.set_setting(KEY, ",".join(extensions))
		_scan_sources.call_deferred()


func _scan_sources() -> void:
	var fs := EditorInterface.get_resource_filesystem()
	while fs.is_scanning():
		await get_tree().create_timer(0.2).timeout
	fs.scan()


func build_attachment() -> void:
	catalog.import_catalog()
	view.show_build()
	view.output.clear()
	_begin()
	if not busy and not attachment.pending.is_empty():
		view.append_terminal(view.status.text + "\nCheck installed tools under Project > Tools > NativeC++.\n")
		attachment.pending.clear()


func _exit_tree() -> void:
	_stop_audit()
	remove_tool_menu_item(MENU)
	remove_tool_menu_item(attachment.MENU)
	if busy:
		_cancel()
	set_process(false)
	request.cancel_request()
	if is_instance_valid(prompt):
		prompt.queue_free()


func _request_open() -> void:
	var problem := Catalog.host_error()
	if not problem.is_empty():
		var notice := AcceptDialog.new()
		notice.title = "NativeC++ compatibility"
		notice.dialog_text = problem
		EditorInterface.get_base_control().add_child(notice)
		notice.visibility_changed.connect(func():
			if not notice.visible:
				notice.queue_free()
		)
		notice.popup_centered()
		return
	if trusted:
		_open()
		return
	if is_instance_valid(prompt) and prompt.visible:
		return
	prompt = ConfirmationDialog.new()
	prompt.title = "Trust this project and its tools?"
	prompt.dialog_autowrap = true
	prompt.dialog_text = ("NativeC++ runs local Python, compiler and SCons checks. Builds run project scripts and load native code. Continue only if you trust the project, tool folders and cache.\n\n"
			+ ProjectSettings.globalize_path("res://") + "\n\nCache: " + catalog.cache
			+ "\n\nOnline mode checks release lists. Choose Offline to use local files only.")
	prompt.ok_button_text = "Continue offline" if catalog.offline else "Continue"
	prompt.confirmed.connect(_open)
	if not catalog.offline:
		prompt.add_button("Use Offline", true, "offline")
		prompt.custom_action.connect(func(_action):
			prompt.hide()
			view.offline.button_pressed = true
			_open()
		)
	EditorInterface.get_base_control().add_child(prompt)
	prompt.visibility_changed.connect(func():
		if not prompt.visible:
			prompt.queue_free()
	)
	prompt.popup_centered_clamped(Vector2i(560, 320) * EditorInterface.get_editor_scale(), 0.85)


func _open() -> void:
	trusted = true
	if not busy:
		if DirAccess.make_dir_recursive_absolute(catalog.cache.path_join("jobs")) != OK:
			view.status.text = "Cache unavailable. Check permissions and free space."
			view.output.text = catalog.cache
			view.show_installer()
			return
		catalog.import_catalog()
		tools.inventory(true)
		_audit()
		catalog.refresh_catalog()
		if view.output.text.is_empty():
			view.status.text = ""
			view.output.text = "Project    %s\nCache     %s" % [ProjectSettings.globalize_path("res://native_game"), catalog.cache]
			if not catalog.previous_caches().is_empty():
				view.append_terminal("\nUse Download to reuse verified archives from your previous cache.")
	view.show_installer()


func _select_version(key: String, id: String) -> void:
	if busy or id not in tools.version_options(key):
		return
	if key != "compiler" and id == tools.selected_versions[key] and id != "auto" and not tools.choices.has(key):
		return
	tools.keep_local(key)
	if key == "sdk" and tools.choices.has(key) and not tools.pending.has(key) and tools.folders.get(key, "") == tools.choices[key]:
		tools.sdk_paths[tools.packages.sdk.folder] = tools.choices[key]
	tools.apply_version(key, id)
	if id.is_absolute_path():
		_set_choice(key, id, false, true)
		return
	if id not in ["auto", "local"] and (key in ["sdk", "scons"] or OS.get_name() == "Windows"):
		var base := tools.destination(key)
		var dest := base
		var index := 2
		while DirAccess.dir_exists_absolute(dest) or FileAccess.file_exists(dest):
			dest = base + "-" + str(index)
			index += 1
		if dest != base:
			_set_choice(key, dest, true)
			return
	if id == "local":
		_set_choice(key, str(tools.local_tools[key][0]).get_base_dir(), false, true)
		return
	# An old path or pending installation never authorizes a different download.
	_set_choice(key, "", false)
	if id != "auto":
		view.status.text = "%s selected." % tools.packages[key].label


func _set_choice(key: String, path: String, install: bool, pin_local := false) -> void:
	if busy:
		return
	tools.set_choice(key, path, install, pin_local)
	tools.inventory(true, key)
	_audit(key)
	view.status.text = "Using automatic detection." if path.is_empty() else "Selected %s." % DEPS[key]
	if install:
		view.status.text = "%s will install here. Click Download." % DEPS[key]
		view.append_terminal("\nInstall %s into %s\n" % [DEPS[key], path])
	tools.save_choices()


func _rescan() -> void:
	if busy:
		return
	view.tip.dismiss()
	_stop_audit()
	tools.rescan()
	view.status.text = "Paths rescanned."
	view.append_terminal("\nRescanned dependency paths.\n")
	_audit()


func _apply_latest(key: String) -> void:
	if busy or tools.pending.has(key):
		catalog.checked.erase(key)
		return
	if not catalog.refresh_latest(key):
		return
	if tools.installed_copies(key).has(tools.folders.get(key, "")) and tools.choices.has(key):
		_audit(key)
		return
	if tools.selected_versions[key] != "auto":
		return
	if not tools.choices.has(key) or tools.automatic_path(key, tools.visible_path(key)):
		tools.choices.erase(key)
		tools.apply_version(key, "auto")
		tools.inventory(true, key)
		_audit(key)


func _install_row(key: String, approved_commit := "") -> void:
	if busy or not tools.can_install(key):
		return
	var fix: bool = tools.states.get(key) == "Not Responding"
	if OS.get_name() != "Windows" and key in ["compiler", "python"]:
		view.status.text = "Choose an installed Linux tool. System packages use your package manager."
		view.pick_folder(key)
		return
	if key != "python" and (tools.python_candidates(tools.search_paths()).is_empty() or tools.pending.has("python")):
		view.status.text = "Download or fix Python first. It runs the installer."
		return
	var update: bool = tools.states.get(key) == "Update Available" and not tools.alternatives.has(key)
	var pkg: Dictionary = catalog.package(key, catalog.latest[key]) if update else tools.packages[key]
	if key == "sdk" and pkg.has("commit") and not catalog.offline and approved_commit != pkg.commit:
		var confirm := ConfirmationDialog.new()
		confirm.title = "Review SDK download"
		confirm.ok_button_text = "Install"
		confirm.dialog_autowrap = true
		confirm.dialog_text = ("%s comes from GitHub. NativeC++ has no bundled archive checksum for this release. "
				+ "It checks the commit and API file on first download and records the archive hash for future use. "
				+ "Building runs scripts from the SDK.\n\nCommit: %s") % [pkg.label, pkg.commit]
		confirm.confirmed.connect(_install_row.bind(key, pkg.commit))
		view.window.add_child(confirm)
		confirm.visibility_changed.connect(func():
			if not confirm.visible:
				confirm.queue_free()
		)
		confirm.popup_centered_clamped(Vector2i(540, 270) * EditorInterface.get_editor_scale(), 0.85)
		return
	if update and tools.installed_copies(key).has(tools.folders.get(key, "")):
		_confirm_update(key)
		return
	if update:
		_select_version(key, "auto")
	if fix and tools.pending.has(key) and DirAccess.dir_exists_absolute(tools.choices[key]):
		tools.pending.erase(key)
	if not tools.pending.has(key):
		var dest := tools.destination(key)
		if key == "sdk" and not DirAccess.dir_exists_absolute(dest.get_base_dir()):
			if DirAccess.make_dir_recursive_absolute(dest.get_base_dir()) != OK:
				view.status.text = "Could not create the project dependency folder."
				return
		if fix or (tools.choices.has(key) and tools.folders.get(key, "") == ""):
			# Install beside the broken copy. Never replace a user's existing tree.
			var old := tools.visible_path(key)
			if old != "" and DirAccess.dir_exists_absolute(old.get_base_dir()) and tools.choices.has(key):
				dest = old.get_base_dir().path_join(tools.packages[key].folder)
			if DirAccess.dir_exists_absolute(dest) or FileAccess.file_exists(dest):
				dest += "-repair-" + str(Time.get_unix_time_from_system()).get_slice(".", 0)
			_set_choice(key, dest, true)
		elif key == "sdk" and not tools.choices.has(key):
			if DirAccess.dir_exists_absolute(dest) and not tools.matches(key, dest):
				dest += "-repair-" + str(Time.get_ticks_usec())
			_set_choice(key, dest, not DirAccess.dir_exists_absolute(dest))
	_begin(key)


func _confirm_update(key: String) -> void:
	var path: String = tools.folders[key]
	var target: String = catalog.latest[key]
	var label: String = catalog.package(key, target).label
	var root := path.get_base_dir() if key == "compiler" else path
	var confirm := ConfirmationDialog.new()
	confirm.title = "Update " + ("compiler" if key == "compiler" else DEPS[key])
	confirm.ok_button_text = "Rename folder" if tools.needs_folder_rename(key) else "Update"
	confirm.dialog_autowrap = true
	var summary := "Reinstall %s under its current version name?" % label if tools.needs_folder_rename(key) else (
		"Replace %s with %s?" % [tools.installed_copies(key)[path], label])
	confirm.dialog_text = "%s\n\n%s\n\nThe replacement will use a versioned name in the same parent folder. The old files will be removed after verification." % [summary, root]
	view.window.add_child(confirm)
	confirm.confirmed.connect(func():
		if not busy and tools.folders.get(key) == path and catalog.latest[key] == target:
			replacing_path = path
			_begin(key)
			if not busy:
				replacing_path = ""
	)
	confirm.visibility_changed.connect(func():
		if not confirm.visible:
			confirm.queue_free()
	)
	confirm.popup_centered_clamped(Vector2i(560, 320) * EditorInterface.get_editor_scale(), 0.85)


func _stop_audit(key := "") -> void:
	for dep in DEPS:
		if key in ["", dep]:
			scan_tokens[dep] = int(scan_tokens.get(dep, 0)) + 1
	if key in ["", "python"] and python_probe > 0:
		if OS.is_process_running(python_probe):
			OS.kill(python_probe)
		python_probe = -1
	if key in ["", "compiler"]:
		scan_generation += 1
	if key in ["", "compiler"] and compiler_probe > 0:
		if OS.is_process_running(compiler_probe):
			OS.kill(compiler_probe)
		compiler_probe = -1
	for row in audits.keys():
		if key == "" or key == row:
			if audits[row] != "":
				_request_cancel(audits[row])
			audits.erase(row)


func _audit(key := "") -> void:
	if key == "":
		for row in ["python", "compiler", "sdk", "scons"]:
			_audit(row)
		return
	_stop_audit(key)
	if key == "compiler" and OS.get_name() == "Windows" and not tools.pending.has(key):
		var generation := scan_generation
		await _scan_compilers(generation)
		if scan_generation != generation:
			return
		audits.erase(key)
		_refresh_build()
	elif key != "compiler" and not tools.pending.has(key):
		var token: int = scan_tokens[key]
		audits[key] = ""
		await _scan_installations(key, token)
		if scan_tokens[key] != token:
			return
		audits.erase(key)
		_refresh_build()
	_check_folder(key)


func _scan_installations(key: String, token: int) -> void:
	var found := {}
	var versions := {}
	if key != "python":
		for id in catalog.versions[key]:
			var pkg := catalog.package(key, id)
			var identity: String = pkg.api_sha256 if key == "sdk" else pkg.label
			versions[identity] = pkg
	for path in tools.installation_paths(key):
		var label := ""
		if key == "python":
			var exe := tools.python_file(path)
			if exe == "":
				continue
			label = await _probe_version("python", exe)
			if scan_tokens[key] != token:
				return
		elif key == "sdk":
			var api: String = path.path_join("gdextension/extension_api.json")
			if FileAccess.file_exists(api):
				var pkg: Dictionary = versions.get(FileAccess.get_sha256(api), {})
				if not pkg.is_empty() and Toolchain.complete(path, pkg.required):
					label = pkg.label
		else:
			var file: String = path.path_join("SCons/__init__.py")
			if FileAccess.file_exists(file):
				var hit := RegEx.create_from_string('__version__\\s*=\\s*["\\x27]([0-9.]+)["\\x27]').search(FileAccess.get_file_as_string(file))
				if hit:
					label = "SCons " + hit.get_string(1)
				var pkg: Dictionary = versions.get(label, {})
				if pkg.is_empty() or not tools.matches(key, path, pkg):
					label = ""
		if label != "":
			found[path] = label
	tools.installation_labels[key] = found
	tools.save_installations()
	var ranked := found.keys()
	ranked.sort_custom(func(a, b): return found[a].naturalnocasecmp_to(found[b]) > 0)
	tools.ranked_paths[key] = ranked
	if tools.choices.has(key) and found.has(tools.choices[key]):
		var id := tools.version_for_label(key, found[tools.choices[key]])
		if id != "":
			tools.packages[key] = catalog.package(key, id)
	tools.inventory(true, key)


func _check_folder(key: String) -> void:
	if key == "sdk" or tools.folders.get(key, "") == "" or tools.alternatives.has(key):
		return
	var executable := tools.identity_file("python")
	if executable == "":
		return
	var directory := catalog.cache.path_join("jobs/check-%s-%d-%d" % [key, OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		view.status.text = "Could not save dependency test results."
		return
	audits[key] = directory
	var args := _worker_args(directory)
	args.append_array(["--inspect", "--offline"])
	if key != "python":
		args.append_array(["--" + key, tools.folders[key]])
	if key != "python":
		tools.add_version(args, key)
	var clock := Time.get_ticks_msec()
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
				tools.remember_name(key, directory)
			_state(key, "Verified" if ok else "Unverified", "Installed" if ok else "Failed", seconds)
			if ok:
				_clean_messages(directory, true)
			else:
				view.append_terminal("\n%s failed its check. See %s\n" % [DEPS[key], directory])
			audits.erase(key)
			if not ok and tools.selected_versions[key] == "auto" and not tools.choices.has(key):
				var ranked: Array = tools.ranked_bins if key == "compiler" else tools.ranked_paths.get(key, [])
				ranked.erase(tools.folders.get(key, ""))
				if not ranked.is_empty():
					tools.inventory(true, key)
					_check_folder(key)
			_refresh_build()
			return
		view.update_timer(key, seconds)
		await get_tree().create_timer(POLL_INTERVAL).timeout


func _scan_compilers(generation: int) -> void:
	audits.compiler = ""
	_state("compiler", "Checking", "", 0.0)
	var found := {}
	for bin in tools.compiler_bins():
		var label := await _probe_version("compiler", bin.path_join("g++.exe"))
		if generation != scan_generation:
			return
		if label != "":
			found[bin] = label
	tools.compilers = found
	tools.save_compilers()
	tools.ranked_bins = found.keys()
	tools.ranked_bins.sort_custom(func(a, b):
		var order: int = found[a].naturalnocasecmp_to(found[b])
		if order == 0:
			return tools.installed_origin(a) < tools.installed_origin(b)
		if found[a].begins_with("GCC ") != found[b].begins_with("GCC "):
			return found[a].begins_with("GCC ")
		return order > 0
	)
	tools.inventory(true, "compiler")


func _probe_version(key: String, executable: String) -> String:
	var modified := FileAccess.get_modified_time(executable)
	var args := PackedStringArray(["--version"])
	if key == "python":
		args = PackedStringArray(["-I", "-c",
			"import sys,ssl,hashlib,zipfile,platform; "
			+ "assert sys.version_info >= (3,9) and sys.maxsize > 2**32; "
			+ "print('Python', platform.python_version())"])
	var pipe := OS.execute_with_pipe(executable, args, false)
	if pipe.is_empty():
		return ""
	var process: int = pipe.pid
	var output: FileAccess = pipe.stdio
	var deadline := Time.get_ticks_msec() + 5000
	if key == "python":
		python_probe = process
	else:
		compiler_probe = process
	var banner := PackedByteArray()
	while true:
		if (python_probe if key == "python" else compiler_probe) != process:
			return ""
		banner.append_array(output.get_buffer(1024))
		if not OS.is_process_running(process):
			banner.append_array(output.get_buffer(1024))
			break
		if Time.get_ticks_msec() >= deadline or banner.size() >= 4096:
			OS.kill(process)
			if key == "python":
				python_probe = -1
			else:
				compiler_probe = -1
			return ""
		await get_tree().create_timer(POLL_INTERVAL).timeout
	if key == "python":
		python_probe = -1
	else:
		compiler_probe = -1
	if FileAccess.get_modified_time(executable) != modified:
		return ""
	var first_line := banner.get_string_from_utf8().get_slice("\n", 0)
	var version := RegEx.create_from_string("[0-9]+[.][0-9]+(?:[.][0-9]+)?").search(first_line)
	if not version:
		return ""
	if key == "python":
		return "Python " + version.get_string() if first_line.begins_with("Python ") else ""
	return ("Clang " if "clang" in first_line.to_lower() else "GCC ") + version.get_string()


func _ready_to_build() -> bool:
	return audits.is_empty() and tools.ready_to_build()


func _refresh_build() -> void:
	view.refresh_build((stopping or phase == Phase.SCANNING) if busy else not _ready_to_build())


func _set_busy(value: bool) -> void:
	phase = Phase.PROBING if value else Phase.IDLE
	view.set_busy(value)
	_refresh_build()
	set_process(value)


func _state(key: String, value: String, detail: String, seconds := -1.0) -> void:
	if value == "Downloaded":
		downloaded_this_run = true
	tools.set_state(key, value, detail, seconds)


func _build_project() -> void:
	if busy:
		if not stopping and phase != Phase.SCANNING:
			_cancel()
	elif _ready_to_build():
		_begin()


func _begin(target_key := "") -> void:
	if busy:
		return
	var host_error := Catalog.host_error()
	if not host_error.is_empty():
		view.status.text = host_error
		return
	if target_key == "" and EditorInterface.is_playing_scene():
		view.status.text = "Stop the running game before building."
		return
	was_loaded = GDExtensionManager.is_extension_loaded(EXT)
	if target_key == "" and not was_loaded and ClassDB.class_exists(&"CppHello"):
		view.status.text = "Another extension already registered CppHello. Setup stopped."
		return
	for entry in ProjectSettings.get_global_class_list():
		if target_key == "" and entry["class"] == "CppHello":
			view.status.text = "A project script already uses the name CppHello."
			return
	_stop_audit("" if target_key == "python" and replacing_path != "" else target_key)
	tools.inventory(true, target_key)
	if target_key == "" and not _ready_to_build():
		view.status.text = "Check missing dependencies before building."
		return
	for key in tools.choices:
		if target_key != "" and key != target_key:
			continue
		if not tools.pending.has(key) and tools.folders.get(key, "") == "":
			view.status.text = "Choose a valid %s folder or restore automatic detection." % DEPS[key]
			return
	tools.save_choices()
	job = catalog.cache.path_join("jobs/%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(job) != OK:
		view.status.text = "Cannot create job folder in " + catalog.cache
		return
	only = target_key
	elapsed = 0
	stopping = false
	next_batch = 0
	_set_busy(true)
	view.status.text = "Checking the toolchain…"
	seen = 0
	retried_wheel = false
	downloaded_this_run = false
	stopped_at = 0
	active = "python" if only == "" else only
	started = Time.get_ticks_msec()
	view.output.text = "Checking %s…\n" % tools.packages[active].label
	if only != "":
		view.append_terminal(view.install_hint(only) + "\n")
	for key in tools.pending:
		if only != "" and only != key:
			continue
		view.append_terminal("Install destination for %s  •  %s\n" % [DEPS[key], tools.choices[key]])
	_state(active, "Checking", "", 0.0)
	if only == "python" and replacing_path != "":
		# Run the worker from a temporary Python so Windows can replace the selected one.
		update_runner = job.path_join("update-python")
		if DirAccess.make_dir_absolute(update_runner) != OK:
			_finish("Cannot prepare the Python update.")
			return
		var source := DirAccess.open(replacing_path)
		if not source or not source.get_directories().is_empty():
			_finish("Select a portable Python installation to update. Use its original installer for system Python.")
			return
		for file in source.get_files():
			if source.is_link(file) or DirAccess.copy_absolute(replacing_path.path_join(file), update_runner.path_join(file)) != OK:
				_finish("Cannot copy the Python runtime for the update.")
				return
		python = update_runner.path_join("python.exe")
		_launch()
		return
	if only not in ["", "python"]:
		python = tools.identity_file("python")
		if python.is_empty():
			_finish("Choose a working Python installation first.")
			return
		_launch()
		return
	var use_portable: bool = (only == "python" and OS.get_name() == "Windows"
			and not tools.choices.has("python") and tools.selected_versions.python == "auto")
	if tools.pending.has("python") or use_portable:
		_bootstrap()
	else:
		python_queue = tools.python_candidates(tools.search_paths())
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
		view.append_terminal("Could not launch " + python + "\n")
	if Toolchain.clean_path(tools.custom_python) != "" or OS.get_name() != "Windows":
		_finish("Choose a working 64-bit Python 3.9+ executable using the Python folder button.")
		return
	_bootstrap()


func _poll_python() -> void:
	if OS.is_process_running(pid):
		if not stopping and Time.get_ticks_msec() - probe_started < 10000:
			return
		OS.kill(pid)
	pid = -1
	if stopping:
		_finish("Cancelled.")
	elif FileAccess.file_exists(probe_marker) and FileAccess.get_file_as_string(probe_marker) == "ok":
		_launch()
	else:
		view.append_terminal("Skipped incompatible or incomplete Python: " + python + "\n")
		_try_python()


func _bootstrap() -> void:
	var target: String = tools.choices.python if tools.pending.has("python") else tools.destination("python")
	python = target.path_join("python.exe")
	var pkg: Dictionary = tools.packages.python
	var version := str(pkg.label).get_slice(" ", 1)
	if not RegEx.create_from_string("^3[.][0-9]+[.][0-9]+$").search(version) or pkg.url != "https://www.python.org/ftp/python/%s/python-%s-embed-amd64.zip" % [version, version]:
		_finish("Blocked unexpected Python download source.")
		return
	var archive := catalog.cache.path_join(str(pkg.url).get_file())
	if not FileAccess.file_exists(archive):
		for previous in catalog.previous_caches():
			var old := previous.path_join(archive.get_file())
			if FileAccess.file_exists(old) and FileAccess.get_sha256(old) == pkg.sha256:
				var copy := job.path_join("legacy.zip")
				if DirAccess.copy_absolute(old, copy) == OK and FileAccess.get_sha256(copy) == pkg.sha256 and DirAccess.rename_absolute(copy, archive) == OK:
					view.append_terminal("Reused verified Python archive from previous cache.\n")
					break
	if FileAccess.file_exists(archive) and FileAccess.get_sha256(archive) == tools.packages.python.sha256:
		_unpack_python(archive, true)
	elif only == "":
		_finish("Python failed its check. Use the Python row to install or repair it.")
	elif catalog.offline:
		_finish("Offline mode requires a valid Python archive at " + archive)
	else:
		view.status.text = "Downloading portable %s…" % tools.packages.python.label
		_state("python", "Downloading", "", 0.0)
		view.append_terminal(view.status.text + "\n")
		request.download_file = job.path_join("python.part")
		phase = Phase.DOWNLOADING
		if request.request(tools.packages.python.url) != OK:
			_finish("Could not start the Python download. Check your connection.")


func _download_done(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if phase != Phase.DOWNLOADING:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		DirAccess.remove_absolute(request.download_file)
		_finish("Python download failed (HTTP %d, result %d). Retry or select a local Python." % [code, result])
		return
	view.append_terminal("Python downloaded.\n")
	_unpack_python(request.download_file)


func _unpack_python(archive: String, verified := false) -> void:
	if not verified and FileAccess.get_sha256(archive) != tools.packages.python.sha256:
		if archive == request.download_file:
			DirAccess.remove_absolute(archive)
		_finish("Warning: Python checksum mismatch. Download discarded. Retry or choose a trusted local Python.")
		return
	view.append_terminal("Verified Python archive SHA-256. Unpacking…\n")
	var zip := ZIPReader.new()
	var folder := job.path_join("python")
	if tools.pending.has("python"):
		var target := python.get_base_dir()
		if DirAccess.dir_exists_absolute(target) or not DirAccess.dir_exists_absolute(target.get_base_dir()):
			_finish("Python destination changed. Choose the folder again.")
			return
		folder = target.get_base_dir().path_join(".cpp-python-" + job.get_file())
	if zip.open(archive) != OK or DirAccess.make_dir_absolute(folder) != OK:
		_finish("Cannot open or unpack Python in " + job)
		return
	# The pinned embeddable package is flat. Do not permit any path components.
	var entries := zip.get_files()
	var seen := {}
	var reserved := RegEx.create_from_string("(?i)^(con|prn|aux|nul|com[1-9]|lpt[1-9])([.]|$)")
	for entry in entries:
		if (entries.size() > 256 or not entry.is_valid_filename() or entry.ends_with(".")
				or entry.ends_with(" ") or seen.has(entry.to_lower())
				or reserved.search(entry)):
			zip.close()
			_finish("Warning: Unexpected Python archive layout. Installation stopped.")
			return
		seen[entry.to_lower()] = true
	for entry in entries:
		var file := FileAccess.open(folder.path_join(entry), FileAccess.WRITE)
		var data := zip.read_file(entry)
		if file == null or data.is_empty() or not file.store_buffer(data):
			zip.close()
			_finish("Cannot extract " + entry + ". Check available disk space.")
			return
		file.close()
	zip.close()
	if tools.pending.has("python"):
		var ignore := FileAccess.open(folder.path_join(".gdignore"), FileAccess.WRITE)
		if ignore:
			ignore.close()
	if not Toolchain.complete(folder, tools.packages.python.required):
		_finish("The portable Python package is incomplete.")
		return
	var dest := python.get_base_dir()
	var backup := job.path_join("previous-python")
	if DirAccess.dir_exists_absolute(dest):
		if tools.pending.has("python"):
			_finish("The Python destination already exists. No files replaced.")
			return
		var cache_dir := DirAccess.open(catalog.cache)
		if not cache_dir or cache_dir.is_link(dest.get_file()) or DirAccess.rename_absolute(dest, backup) != OK:
			_finish("Cannot move the incomplete Python folder. Close other builds and retry.")
			return
		view.append_terminal("Previous Python cache saved at " + backup + "\n")
	if DirAccess.rename_absolute(folder, dest) != OK:
		if DirAccess.dir_exists_absolute(backup):
			DirAccess.rename_absolute(backup, dest)
		_finish("Cannot install Python. Check the cache permissions.")
		return
	if archive == request.download_file:
		downloaded_this_run = true
		if DirAccess.rename_absolute(archive, catalog.cache.path_join(str(tools.packages.python.url).get_file())) != OK:
			view.append_terminal("Warning: Python installed, but the archive could not be saved for offline use.\n")
	_launch()


func _worker_args(directory: String) -> PackedStringArray:
	catalog.write_catalog(directory)
	return PackedStringArray(["-I", "-B", ProjectSettings.globalize_path(BASE + "setup.py"),
		"--project", ProjectSettings.globalize_path("res://").trim_suffix("/"),
		"--cache", catalog.cache, "--job", directory, "--godot", OS.get_executable_path()])


func _launch() -> void:
	phase = Phase.WORKER
	var compiler := Toolchain.clean_path(tools.custom_bin)
	if only == "" and OS.get_name() == "Windows":
		compiler = tools.folders.get("compiler", "")
	if only in ["", "compiler"] and compiler != "" and not compiler.is_absolute_path():
		active = "compiler"
		_state("python", "Verified", "", (Time.get_ticks_msec() - started) / 1000.0)
		_finish("Choose the full path to the compiler bin folder.")
		return
	var args := _worker_args(job)
	for previous in catalog.previous_caches():
		args.append_array(["--previous-cache", previous])
	if only != "":
		args.append_array(["--only", only])
	elif not attachment.pending.is_empty():
		args.append_array(["--node-class", attachment.pending.type, attachment.pending.base])

	# Rebuilds use the checked local toolchain. Only row actions may download packages.
	if catalog.offline or only == "":
		args.append("--offline")
	for key in tools.selected_versions:
		if only == "" or only == key:
			if key == only and replacing_path != "":
				args.append_array(["--" + key + "-version", catalog.latest[key]])
			else:
				tools.add_version(args, key, only == key)
	for key in ["sdk", "scons"]:
		var path: String = tools.choices.get(key, tools.folders.get(key, "") if only == "" else "")
		if path != "":
			args.append_array(["--" + key, path])
			if tools.pending.has(key):
				args.append_array(["--install", key])
	if replacing_path != "":
		args.append_array(["--replace-compiler" if only == "compiler" else "--replace-dependency", replacing_path])
	elif tools.pending.has("compiler"):
		args.append_array(["--compiler-root", tools.choices.compiler, "--install", "compiler"])
	elif not compiler.is_empty():
		args.append_array(["--compiler", compiler])
	pid = OS.create_process(python, args)
	if pid <= 0:
		_finish("Cannot start Python. Select its folder using the Python folder button.")


# Workers publish immutable, numbered files. A locked batch waits until the next poll.
func _read_batch(pattern: String, index: int, consume := false) -> Array[String]:
	var messages: Array[String] = []
	while true:
		var path := job.path_join(pattern % (index + messages.size()))
		if not FileAccess.file_exists(path):
			break
		var file := FileAccess.open(path, FileAccess.READ)
		if not file:
			break
		messages.append(file.get_as_text())
		file.close()
		if consume:
			DirAccess.remove_absolute(path)
	return messages


func _steps() -> void:
	for message in _read_batch("step-%d.json", seen):
		seen += 1
		var item = JSON.parse_string(message)
		if not item is Array or item.size() not in [4, 5] or not DEPS.has(item[0]):
			continue
		var key: String = item[0]
		if only != "" and key != only:
			continue
		if item.size() == 5 and item[1] == "Verified" and item[4] is String:
			tools.confirm_install(key, item[4], job)
			if only == key and (OS.get_name() == "Windows" or key in ["sdk", "scons"]):
				var path: String = tools.folders[key]
				var installed := tools.installed_copies(key)
				if replacing_path != "" and replacing_path != path:
					installed.erase(replacing_path)
				if key != "compiler":
					var version: String = catalog.latest[key] if replacing_path != "" else tools.selected_versions[key]
					if version == "auto":
						version = catalog.latest[key]
					installed[path] = catalog.package(key, version).label
					tools.save_installations()
				if tools.selected_versions[key] != "auto" or tools.choices.has(key):
					tools.apply_version(key, path)
					tools.set_choice(key, path, false, true)
					tools.save_choices()
		var seconds: float = item[2]
		if key == "python" or only != "":
			seconds = (Time.get_ticks_msec() - started) / 1000.0
		else:
			started = Time.get_ticks_msec() - roundi(seconds * 1000)
		active = "" if item[1] in ["Verified", "Unverified"] else key
		_state(key, item[1], item[3], seconds)
	_update_timer()


func _update_timer() -> void:
	if active != "":
		view.update_timer(active, (Time.get_ticks_msec() - started) / 1000.0)


func _read_terminal() -> void:
	var messages := _read_batch("terminal-%d.txt", next_batch, true)
	if not messages.is_empty():
		next_batch += messages.size()
		view.append_terminal("".join(messages))


func _process(delta: float) -> void:
	poll_elapsed += delta
	elapsed += delta
	if poll_elapsed < POLL_INTERVAL:
		return
	poll_elapsed = 0.0
	match phase:
		Phase.PROBING:
			_update_timer()
			_poll_python()
		Phase.DOWNLOADING:
			_update_timer()
			view.status.text = "Downloading Python  •  %.1f MiB" % (request.get_downloaded_bytes() / 1048576.0)
		Phase.SCANNING:
			_poll_registration()
		Phase.WORKER:
			_poll_worker()


func _poll_worker() -> void:
	_steps()
	_read_terminal()
	var activity := "Building and checking" if only == "" else "Installing " + str(tools.packages[only].label)
	view.status.text = "Cancelling…" if stopping else "%s  ·  %d s" % [activity, int(elapsed)]
	var result_path := job.path_join("result")
	if FileAccess.file_exists(result_path):
		var result := FileAccess.get_file_as_string(result_path)
		if (result.is_empty() or update_runner != "") and OS.is_process_running(pid):
			return
		_steps()
		_read_terminal()
		if result == "ok":
			if only != "":
				_finish("%s checked successfully." % tools.packages[only].label)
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
			view.append_terminal("\n" + detail.right(1600) + "\n")
	view.append_terminal("Job folder: " + job + "\n")


func _worker_exit() -> void:
	_steps()
	_read_terminal()
	if stopping:
		_finish("Cancelled.")
		return
	_show_diagnostics()
	var wheel := catalog.cache.path_join(str(tools.packages.scons.url).get_file())
	# Retry only a pre-build interruption. The worker checks the wheel hash again.
	if active == "scons" and not retried_wheel and FileAccess.file_exists(wheel) and not FileAccess.file_exists(job.path_join("building")):
		var retry_job := job + "-retry"
		if DirAccess.make_dir_absolute(retry_job) == OK:
			view.append_terminal("SCons setup interrupted. Retrying once with the cached wheel…\n")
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
	if not tools.choices.has("sdk") and not DirAccess.dir_exists_absolute(tools.folders.get("sdk", "")):
		tools.folders.sdk = tools.sdk_path()
		view.update_preview("sdk")
	view.refresh_hover("sdk")
	# Let the editor discover the descriptor. An explicit load here would race
	# its scan and could leave fresh game processes without this extension.
	pid = -1
	phase = Phase.SCANNING
	_refresh_build()
	scan_started = false
	elapsed = 0.0
	view.status.text = "Loading the extension…"
	_poll_registration()


func _load_notice(loaded: bool) -> String:
	if was_loaded:
		return "Build verified. Restart Godot if the editor still uses the previous build."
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
	# A filesystem scan discovers new descriptors, but may leave an existing
	# library loaded. Ask Godot to reload it once before checking the new type.
	if not attachment.pending.is_empty() and not ClassDB.class_exists(attachment.pending.type):
		if not was_loaded and elapsed < 3.0:
			return
		if was_loaded and not EditorInterface.is_playing_scene() and GDExtensionManager.is_extension_loaded(EXT):
			var result := GDExtensionManager.reload_extension(EXT)
			if result != GDExtensionManager.LOAD_STATUS_OK:
				view.append_terminal("\nGodot could not reload the extension (status %d).\n" % result)
		_finish("Build verified.")
		return
	if was_loaded:
		_finish(_load_notice(true))
	elif GDExtensionManager.is_extension_loaded(EXT) and ClassDB.class_exists(&"CppHello") and ClassDB.can_instantiate(&"CppHello"):
		_finish("Build verified.")
	elif elapsed > 5.0:
		_finish(_load_notice(false))


func _request_cancel(directory: String) -> bool:
	var marker := FileAccess.open(directory.path_join("cancel"), FileAccess.WRITE)
	if not marker:
		return false
	marker.close()
	return true


func _cancel() -> void:
	stopping = true
	_refresh_build()
	if phase == Phase.PROBING:
		_poll_python()
	elif phase == Phase.DOWNLOADING:
		request.cancel_request()
		DirAccess.remove_absolute(request.download_file)
		_finish("Download cancelled.")
	elif pid > 0 and not _request_cancel(job):
		stopping = false
		_refresh_build()
		view.status.text = "Unable to write cancellation request in " + job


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
	var compiled := phase == Phase.SCANNING and not stopping
	_steps()
	if active != "":
		_state(active, "Unverified", "Cancelled" if stopping else "Failed", (Time.get_ticks_msec() - started) / 1000.0)
		active = ""
	_read_terminal()
	if job != "" and FileAccess.file_exists(job.path_join("result")) and FileAccess.get_file_as_string(job.path_join("result")) == "ok":
		_clean_messages(job)
	if stopping and only == "":
		# A cancelled probe does not invalidate a previously usable toolchain.
		tools.inventory(true)
	# A failed first build discards its staging tree, including the temporary SDK.
	if only == "" and tools.states.get("sdk") == "Downloaded" and not DirAccess.dir_exists_absolute(tools.folders.get("sdk", "")):
		tools.inventory(true, "sdk")
	pid = -1
	var finished := only
	replacing_path = ""
	if update_runner != "":
		for file in DirAccess.get_files_at(update_runner):
			DirAccess.remove_absolute(update_runner.path_join(file))
		DirAccess.remove_absolute(update_runner)
		update_runner = ""
	_set_busy(false)
	only = ""
	if finished == "python":
		_audit("python")
		_audit("compiler")
		_audit("scons")
		_audit("sdk")
	elif finished != "":
		_audit(finished)
	view.status.text = message
	if message.begins_with("Warning:") or message.begins_with("Offline mode") or message.begins_with("Python download failed"):
		view.append_terminal("\n" + message + "\n")
	for key in DEPS:
		_apply_latest(key)
	if finished == "":
		attachment.build_finished(compiled)
