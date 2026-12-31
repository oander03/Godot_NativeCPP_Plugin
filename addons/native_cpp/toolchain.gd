@tool
extends RefCounted
## Project selections and local discovery. The editor renders the resulting states.

signal state_changed(key: String, seconds: float)
signal version_changed(key: String)

const Catalog := preload("release_catalog.gd")
const CACHE_KEY := Catalog.CACHE_KEY
const DEPS := Catalog.DEPS
const INSTALLED := ["Downloaded", "Update Available"]

var catalog: Catalog
var states := {}
var timings := {}
var folders := {}
var choices := {}
var sdk_paths := {}
var pending := {}
var local_tools := {}
var custom_bin := ""
var custom_python := ""
var packages := {}
var selected_versions := {}
var identities := {}
var alternatives := {}


func _init(source: Catalog) -> void:
	catalog = source
	var settings := EditorInterface.get_editor_settings()
	sdk_paths = settings.get_project_metadata(CACHE_KEY, "sdk_paths", {}).duplicate()
	local_tools = settings.get_project_metadata(CACHE_KEY, "local_tools", {}).duplicate(true)
	var saved: Dictionary = settings.get_project_metadata(CACHE_KEY, "versions", {})
	identities = settings.get_project_metadata(CACHE_KEY, "identities", {}).duplicate()
	for key in DEPS:
		var id: String = saved.get(key, "auto")
		apply_version(key, id if id in version_options(key) else "auto")
	# Respect exact tool paths saved by previous releases until the picker changes them.
	custom_bin = settings.get_project_metadata(CACHE_KEY, "bin", "")
	custom_python = settings.get_project_metadata(CACHE_KEY, "python", "")
	choices = settings.get_project_metadata(CACHE_KEY, "selected_folders", {}).duplicate()
	for key in choices.keys():
		if key not in DEPS or not choices[key] is String or not choices[key].is_absolute_path():
			choices.erase(key)
		else:
			sync_fields(key)


func version_options(key: String) -> Array:
	if not Catalog.host_error().is_empty():
		return []
	var ids := ["auto"]
	if key not in ["python", "compiler"] or OS.get_name() == "Windows":
		ids.append_array(catalog.versions[key].keys())
	if local_tools.has(key) and FileAccess.file_exists(local_tools[key][0]):
		ids.insert(1, "local")
	return ids


func apply_version(key: String, id: String) -> void:
	selected_versions[key] = id
	packages[key] = catalog.package(key, catalog.latest[key] if id == "auto" else id)
	version_changed.emit(key)


func keep_local(key: String) -> void:
	if key not in ["python", "compiler"] or selected_versions[key] != "auto":
		return
	var exe := identity_file(key)
	if exe == "" or not FileAccess.file_exists(exe):
		return
	var label := dependency_name(key)
	if label.ends_with("(auto)") or label == catalog.package(key, catalog.latest[key]).label:
		return
	local_tools[key] = [exe, label]
	EditorInterface.get_editor_settings().set_project_metadata(CACHE_KEY, "local_tools", local_tools.duplicate(true))


func sdk_path() -> String:
	return ProjectSettings.globalize_path("res://native_game/" + str(packages.sdk.get("project_folder", "godot-cpp")))


func identity_file(key: String) -> String:
	var base: String = folders.get(key, "")
	if base == "":
		return ""
	if key == "python":
		return clean_path(custom_python) if custom_python != "" else python_file(base)
	return base.path_join("g++.exe" if OS.get_name() == "Windows" else "g++")


func remember_name(key: String, source: String) -> void:
	var name_file := source.path_join(key + ".name")
	var exe := identity_file(key)
	if exe != "" and FileAccess.file_exists(name_file) and FileAccess.file_exists(exe):
		identities[key] = [exe, FileAccess.get_modified_time(exe), FileAccess.get_file_as_string(name_file)]
		keep_local(key)
		EditorInterface.get_editor_settings().set_project_metadata(CACHE_KEY, "identities", identities)


func dependency_name(key: String) -> String:
	if selected_versions[key] == "local":
		return local_tools[key][1]
	if key in ["sdk", "scons"] or selected_versions[key] != "auto" or pending.has(key):
		return packages[key].label
	var base: String = folders.get(key, "")
	if OS.get_name() == "Windows":
		var portable := catalog.cache.path_join(packages[key].folder)
		if key == "compiler":
			portable = portable.path_join("bin")
		if base == "" or base == portable:
			return packages[key].label
	var known: Array = identities.get(key, [])
	var exe := identity_file(key)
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


func sync_fields(key: String) -> void:
	var path: String = choices.get(key, "")
	if key == "python":
		custom_python = "" if path.is_empty() else python_file(path)
	elif key == "compiler":
		custom_bin = path


func set_choice(key: String, path: String, install: bool, pin_local := false) -> void:
	if not pin_local and path != "" and not install and key in ["compiler", "python"]:
		apply_version(key, "auto")
	pending.erase(key)
	if path.is_empty():
		choices.erase(key)
	else:
		choices[key] = path
		if install:
			pending[key] = true
	sync_fields(key)


func confirm_install(key: String, path: String, job: String) -> void:
	folders[key] = clean_path(path)
	if key in ["python", "compiler"]:
		remember_name(key, job)
	if choices.has(key):
		pending.erase(key)
		choices[key] = folders[key]
		sync_fields(key)
		save_choices()


func can_install(key: String) -> bool:
	return states.get(key) in ["Not Found", "Update Available", "Not Responding"]


func save_choices() -> void:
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
	settings.set_project_metadata(CACHE_KEY, "bin", "" if choices.has("compiler") else clean_path(custom_bin))
	settings.set_project_metadata(CACHE_KEY, "python", "" if choices.has("python") else clean_path(custom_python))


func rescan() -> void:
	for key in choices.keys():
		var path: String = choices[key]
		var found := resolve_choice(key, path)
		if found.is_empty() and pending.has(key) and not DirAccess.dir_exists_absolute(path):
			found = resolve_choice(key, path.get_base_dir())
		if not found.is_empty():
			choices[key] = found
			pending.erase(key)
			sync_fields(key)
	inventory(true)
	save_choices()


func destination(key: String) -> String:
	if key == "sdk":
		var sdk := sdk_path()
		if DirAccess.dir_exists_absolute(sdk.get_base_dir()):
			return sdk
		return ProjectSettings.globalize_path("res://.cpp-deps").path_join(sdk.get_file())
	if OS.get_name() != "Windows" and key in ["python", "compiler"]:
		return ""
	return catalog.cache.path_join(packages[key].folder)


func automatic_path(key: String, path: String) -> bool:
	if path.is_empty():
		return true
	if pending.has(key) or alternatives.has(key):
		return false
	var dest := destination(key)
	if dest.is_empty():
		return false
	if key == "compiler":
		dest = dest.path_join("bin")
	if key == "sdk":
		# The first install can precede native_game. Both roots stay automatic.
		for location in _sdk_locations():
			if _same_path(path, location):
				return true
		return false
	return _same_path(path, dest)


func _same_path(a: String, b: String) -> bool:
	var left := a.replace("\\", "/").trim_prefix("//?/").simplify_path().trim_suffix("/")
	var right := b.replace("\\", "/").trim_prefix("//?/").simplify_path().trim_suffix("/")
	return left.nocasecmp_to(right) == 0 if OS.get_name() == "Windows" else left == right


func visible_path(key: String) -> String:
	return alternatives.get(key, choices.get(key, folders.get(key, "")))


func python_file(path: String) -> String:
	for exe in (["python.exe", "python3.exe"] if OS.get_name() == "Windows" else ["python3", "python"]):
		if complete(path, [exe]):
			return path.path_join(exe)
	return ""


func matches(key: String, path: String, pkg: Dictionary = {}) -> bool:
	if path.is_empty():
		return false
	if pkg.is_empty():
		pkg = packages[key]
	match key:
		"python":
			return not python_file(path).is_empty()
		"compiler":
			return complete(path, ["g++.exe","gcc.exe","ar.exe"] if OS.get_name() == "Windows" else ["g++","gcc","ar"])
		"sdk":
			return complete(path, pkg.required) and FileAccess.get_sha256(path.path_join("gdextension/extension_api.json")) == pkg.api_sha256
		"scons":
			if not complete(path, pkg.required):
				return false
			var info := FileAccess.get_file_as_string(path.path_join("SCons/__init__.py"))
			return info.replace(" ", "").replace("'", '"').contains('__version__="%s"' % str(pkg.label).get_slice(" ", 1))
	return false


func resolve_choice(key: String, path: String) -> String:
	# Prefer the exact selection, then its immediate children, then its parent.
	if matches(key, path):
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
		if matches(key, child):
			return child
	var parent := path.get_base_dir()
	return parent if parent != path and matches(key, parent) else ""


static func clean_path(value: String) -> String:
	var path := value.strip_edges()
	if path.length() >= 2 and path.begins_with('"') and path.ends_with('"'):
		path = path.substr(1, path.length() - 2)
	return path.replace("\\", "/") if OS.get_name() == "Windows" else path


func search_paths() -> Array[String]:
	var win := OS.get_name() == "Windows"
	var paths: Array[String] = []
	var visited := {}
	for entry in OS.get_environment("PATH").split(";" if win else ":", false):
		var path := clean_path(entry).simplify_path()
		var key := path.to_lower() if win else path
		if path.is_absolute_path() and not visited.has(key):
			visited[key] = true
			paths.append(path)
	return paths


static func complete(folder: String, files: Array) -> bool:
	for entry in files:
		var file := FileAccess.open(folder.path_join(entry), FileAccess.READ)
		if not file or file.get_length() == 0:
			return false
	return true


func python_candidates(paths: Array[String]) -> Array[String]:
	var candidates: Array[String] = []
	var custom := clean_path(custom_python)
	if custom != "":
		if custom.is_absolute_path() and complete(custom.get_base_dir(), [custom.get_file()]):
			candidates.append(custom)
		return candidates
	var win := OS.get_name() == "Windows"
	var portable := catalog.cache.path_join(packages.python.folder)
	if win and complete(portable, packages.python.required):
		candidates.append(portable.path_join("python.exe"))
	if selected_versions.python != "auto":
		return candidates
	for folder in paths:
		if win and (folder.to_lower().ends_with("/windowsapps") or folder == portable):
			continue
		for exe in (["python.exe", "python3.exe"] if win else ["python3", "python"]):
			var path := folder.path_join(exe)
			if not candidates.has(path) and FileAccess.file_exists(path) and complete(folder, [exe]):
				candidates.append(path)
	return candidates


func _other_install(key: String) -> String:
	if selected_versions[key] != "auto" or choices.has(key) or pending.has(key) or (key in ["python", "compiler"] and OS.get_name() != "Windows"):
		return ""
	for id in catalog.versions[key]:
		var pkg := catalog.package(key, id)
		if pkg.folder == packages[key].folder:
			continue
		if key == "sdk":
			for parent in ["res://native_game", "res://.cpp-deps"]:
				var path := ProjectSettings.globalize_path(parent.path_join(pkg.get("project_folder", "godot-cpp")))
				if matches(key, path, pkg):
					return path
			continue
		var folder := catalog.cache.path_join(pkg.folder)
		if key == "compiler":
			folder = folder.path_join("bin")
		var found := complete(folder, pkg.required) if key == "python" else matches(key, folder, pkg)
		if found:
			return folder
	return ""


func _sdk_locations() -> Array:
	var native := sdk_path()
	var hidden := ProjectSettings.globalize_path("res://.cpp-deps")
	return [native, hidden.path_join(native.get_file()), hidden.path_join(packages.sdk.folder)]


func _restore_sdk() -> bool:
	# An SDK installed before the starter exists must also be passed to the worker.
	var locations := _sdk_locations()
	for path in [sdk_paths.get(packages.sdk.folder, "")] + locations:
		if path is String and path.is_absolute_path() and matches("sdk", path):
			if path != locations[0]:
				choices.sdk = path
			return true
	return false


func inventory(reset := false, only := "") -> void:
	# Editing a path must not rehash the SDK or reset unrelated timings.
	var paths := search_paths()
	var win := OS.get_name() == "Windows"
	for key in DEPS:
		if only != "" and only != key:
			continue
		var check_start := Time.get_ticks_usec()
		alternatives.erase(key)
		var restored_sdk: bool = key == "sdk" and not choices.has(key) and _restore_sdk()
		if choices.has(key):
			var selected: String = choices[key]
			var valid := restored_sdk or matches(key, selected)
			if not reset and valid and folders.get(key, "") == selected and timings.has(key):
				continue
			folders[key] = selected if valid else ""
			if valid:
				pending.erase(key)
				set_state(key, "Verified", "", (Time.get_ticks_usec() - check_start) / 1000000.0)
			else:
				set_state(key, "Unverified", "Missing" if pending.has(key) or not DirAccess.dir_exists_absolute(selected) else "Needs verification")
			continue
		var previous: String = folders.get(key, "") if not reset else ""
		var pkg: Dictionary = packages[key]
		var cached := catalog.cache.path_join(pkg.folder)
		var uncertain := false
		var folder := ""
		match key:
			"python":
				var candidates := python_candidates(paths)
				if not candidates.is_empty():
					folder = candidates[0].get_base_dir()
					for candidate in candidates:
						if candidate.get_base_dir() == previous:
							folder = previous
							break
				uncertain = clean_path(custom_python) != "" or (win and DirAccess.dir_exists_absolute(cached))
			"compiler":
				var custom := clean_path(custom_bin)
				var bins: Array = paths.duplicate() if selected_versions.compiler == "auto" else []
				if win:
					bins.push_front(cached.path_join("bin"))
				if custom != "":
					bins.clear()
					bins.append(custom)
				uncertain = custom != "" or (win and DirAccess.dir_exists_absolute(cached))
				if previous in bins:
					bins.erase(previous)
					bins.push_front(previous)
				for candidate in bins:
					if not candidate.is_absolute_path():
						continue
					if not FileAccess.file_exists(candidate.path_join("g++.exe" if win else "g++")):
						continue
					uncertain = true
					if matches(key, candidate):
						folder = candidate
						break
			"sdk", "scons":
				var base := sdk_path() if key == "sdk" else cached
				uncertain = DirAccess.dir_exists_absolute(base)
				if restored_sdk or matches(key, base):
					folder = base
		# Keep the outcome of a runtime check when the same files are rediscovered.
		if not reset and timings.has(key) and previous == folder and folder != "" and states[key] in ["Downloaded", "Not Responding"]:
			continue
		folders[key] = folder
		if folder != "":
			set_state(key, "Verified", "", (Time.get_ticks_usec() - check_start) / 1000000.0)
		else:
			if not uncertain:
				var other := _other_install(key)
				if other != "":
					alternatives[key] = other
			set_state(key, "Unverified", "Needs verification" if uncertain else "Missing")


func set_state(key: String, value: String, detail: String, seconds := -1.0) -> void:
	var display := value
	if value == "Verified":
		display = "Downloaded"
		alternatives.erase(key)
		if OS.get_name() == "Windows" and key in ["python", "compiler"] and selected_versions[key] == "auto" and not choices.has(key) and not automatic_path(key, folders.get(key, "")):
			var found := dependency_name(key)
			var wanted: String = packages[key].label
			var version := found.get_slice(" ", 1)
			var older := (found.get_slice(" ", 0) == wanted.get_slice(" ", 0)
					and version.replace(".", "").is_valid_int()
					and version.naturalnocasecmp_to(wanted.get_slice(" ", 1)) < 0)
			if found.begins_with("Clang ") or older:
				alternatives[key] = folders[key]
				display = "Update Available"
		if selected_versions[key] not in [catalog.latest[key], "auto", "local"]:
			display = "Update Available"
	elif value == "Unverified":
		var missing := detail == "Missing" or (pending.has(key) and detail != "Test failed" and not DirAccess.dir_exists_absolute(choices[key]))
		if detail in ["Failed", "Cancelled"] and not pending.has(key) and folders.get(key, "") == "" and states.get(key) in ["Downloading", "Checking"]:
			missing = true
		display = "Not Found" if missing else "Not Responding"
		if display == "Not Found" and alternatives.has(key):
			display = "Update Available"
	elif value == "Downloaded":
		display = "Unpacking"
	states[key] = display
	if seconds < 0:
		timings.erase(key)
	else:
		timings[key] = seconds
	state_changed.emit(key, seconds)


func ready_to_build() -> bool:
	if not pending.is_empty() or not alternatives.is_empty():
		return false
	for key in DEPS:
		if folders.get(key, "") == "" or states.get(key) not in INSTALLED:
			return false
	return true


func add_version(args: PackedStringArray, key: String, installing := false) -> void:
	var id: String = selected_versions[key]
	if id == "local":
		return
	if id == "auto":
		if key in ["compiler", "python"] and (OS.get_name() != "Windows" or (not installing and not automatic_path(key, folders.get(key, "")))):
			return
		id = catalog.latest[key]
	if id != "default" or key in ["compiler", "python"]:
		args.append_array(["--" + key + "-version", id])
