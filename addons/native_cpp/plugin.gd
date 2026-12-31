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
	request.body_size_limit = 16000000
	add_child(request)
	request.request_completed.connect(_download_done)
	var refresh_timer := Timer.new()
	refresh_timer.wait_time = 300
	refresh_timer.timeout.connect(func():
		if view.window.visible and not busy:
			catalog.refresh_catalog()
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


func _open() -> void:
	if not busy:
		catalog.import_catalog()
		tools.inventory(true)
		_audit()
		catalog.refresh_catalog()
		if view.output.text.is_empty():
			view.status.text = ""
			view.output.text = "Project    %s\nCache     %s" % [ProjectSettings.globalize_path("res://native_game"), catalog.cache]
	view.show_installer()


func _select_version(key: String, id: String) -> void:
	if busy or id not in tools.version_options(key):
		return
	if id == tools.selected_versions[key] and id != "auto" and not tools.choices.has(key):
		return
	tools.keep_local(key)
	if key == "sdk" and tools.choices.has(key) and not tools.pending.has(key) and tools.folders.get(key, "") == tools.choices[key]:
		tools.sdk_paths[tools.packages.sdk.folder] = tools.choices[key]
	tools.apply_version(key, id)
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
	if not catalog.refresh_latest(key) or tools.selected_versions[key] != "auto":
		return
	if not tools.choices.has(key) or tools.automatic_path(key, tools.visible_path(key)):
		tools.choices.erase(key)
		tools.apply_version(key, "auto")
		tools.inventory(true, key)
		_audit(key)


func _install_row(key: String) -> void:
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
	if tools.states.get(key) == "Update Available" and not tools.alternatives.has(key):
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


func _stop_audit(key := "") -> void:
	for row in audits.keys():
		if key == "" or key == row:
			_request_cancel(audits[row])
			audits.erase(row)


func _audit(key := "") -> void:
	if key == "":
		for row in ["python", "compiler", "scons"]:
			_audit(row)
		return
	_stop_audit(key)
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
			_refresh_build()
			return
		view.update_timer(key, seconds)
		await get_tree().create_timer(POLL_INTERVAL).timeout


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
	_stop_audit(target_key)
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
	for key in tools.pending:
		if only != "" and only != key:
			continue
		view.append_terminal("Install destination for %s  •  %s\n" % [DEPS[key], tools.choices[key]])
	_state(active, "Checking", "", 0.0)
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
	var archive := catalog.cache.path_join(str(tools.packages.python.url).get_file())
	if FileAccess.file_exists(archive) and FileAccess.get_sha256(archive) == tools.packages.python.sha256:
		_unpack_python(archive, true)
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
		_finish("Python checksum mismatch. Remove the suspect archive and retry. " + archive)
		return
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
	if archive.begins_with(job):
		downloaded_this_run = true
		DirAccess.rename_absolute(archive, catalog.cache.path_join(str(tools.packages.python.url).get_file()))
	_launch()


func _worker_args(directory: String) -> PackedStringArray:
	catalog.write_catalog(directory)
	return PackedStringArray(["-I", "-B", ProjectSettings.globalize_path(BASE + "setup.py"),
		"--project", ProjectSettings.globalize_path("res://").trim_suffix("/"),
		"--cache", catalog.cache, "--job", directory, "--godot", OS.get_executable_path()])


func _launch() -> void:
	phase = Phase.WORKER
	var compiler := Toolchain.clean_path(tools.custom_bin)
	if only in ["", "compiler"] and compiler != "" and not compiler.is_absolute_path():
		active = "compiler"
		_state("python", "Verified", "", (Time.get_ticks_msec() - started) / 1000.0)
		_finish("Choose the full path to the compiler bin folder.")
		return
	var args := _worker_args(job)
	if only != "":
		args.append_array(["--only", only])

	if catalog.offline:
		args.append("--offline")
	for key in tools.selected_versions:
		if only == "" or only == key:
			tools.add_version(args, key, only == key)
	for key in ["sdk", "scons"]:
		if tools.choices.has(key):
			args.append_array(["--" + key, tools.choices[key]])
			if tools.pending.has(key):
				args.append_array(["--install", key])
	if tools.pending.has("compiler"):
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
		if result.is_empty() and OS.is_process_running(pid):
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
	if not tools.choices.has("sdk"):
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
	_set_busy(false)
	only = ""
	view.status.text = message
	for key in DEPS:
		_apply_latest(key)
