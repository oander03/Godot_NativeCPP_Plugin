@tool
extends Node
## Bundled packages, per-machine release cache and upstream metadata requests.

signal releases_changed(key: String)
signal warning(message: String)

const BASE := "res://addons/native_cpp/"
const CACHE_KEY := "native_cpp_v01"
const DEPS := {"python":"Python", "compiler":"C++ compiler", "sdk":"godot-cpp", "scons":"SCons"}

var defaults: Dictionary
var versions: Dictionary
var latest := {}
var releases := {}
var fetching := {}
var checked := {}
var cache: String
var offline := false


func _init() -> void:
	cache = OS.get_cache_dir().path_join("NativeCPP/Cache")
	var settings := EditorInterface.get_editor_settings()
	if not settings.get_project_metadata(CACHE_KEY, "migrated", false):
		for field in ["sdk_paths", "local_tools", "versions", "identities", "selected_folders", "bin", "python", "offline"]:
			var saved = settings.get_project_metadata("cpp_scripting_v01", field, "__missing__")
			if str(saved) != "__missing__" and str(settings.get_project_metadata(CACHE_KEY, field, "__missing__")) == "__missing__":
				settings.set_project_metadata(CACHE_KEY, field, saved)
		settings.set_project_metadata(CACHE_KEY, "migrated", true)
	defaults = JSON.parse_string(FileAccess.get_file_as_string(BASE + "packages.json"))
	defaults.sdk.api_sha256 = JSON.parse_string(FileAccess.get_file_as_string(BASE + "templates/native_game/dependencies.json")).godot_cpp.api_sha256
	versions = JSON.parse_string(FileAccess.get_file_as_string(BASE + "versions.json"))
	for id in versions.python:
		if id != "default":
			versions.python[id].required = _python_files(id)
	import_catalog()
	# Only validated cache entries may extend the bundled catalog.
	for key in DEPS:
		latest[key] = newest(key)


func _python_files(version: String) -> Array:
	var tag := "python3" + version.get_slice(".", 1)
	return ["python.exe", tag + ".dll", tag + ".zip", tag + "._pth", "_ssl.pyd", "_hashlib.pyd"]


func package(key: String, id: String) -> Dictionary:
	return defaults[key].merged(versions[key].get(id, {}), true)


func refresh_latest(key: String) -> bool:
	var previous: String = latest[key]
	latest[key] = newest(key)
	return previous != latest[key]


func newest(key: String) -> String:
	if key in ["compiler", "python"] and OS.get_name() != "Windows":
		return "default"
	var best := "default"
	var number := ""
	for id in versions[key]:
		var label: String = package(key, id).label
		if key == "compiler" and not label.begins_with("GCC "):
			continue
		var v := label.get_slice(" ", 1)
		if key == "sdk" and int(v.get_slice(".", 1)) > Engine.get_version_info().minor:
			continue
		if number.is_empty() or v.naturalnocasecmp_to(number) > 0:
			number = v
			best = id
	return best


func write_catalog(directory: String) -> void:
	if not releases.is_empty():
		var file := FileAccess.open(directory.path_join("catalog.json"), FileAccess.WRITE)
		if file:
			file.store_string(JSON.stringify(releases))


static func host_error() -> String:
	var v := Engine.get_version_info()
	if v.major != 4 or v.minor < 5 or OS.has_feature("double"):
		return "Use a single-precision Godot 4.5 or newer 4.x editor."
	if OS.get_name() not in ["Windows", "Linux"] or Engine.get_architecture_name() != "x86_64":
		return "v0.2.0.0 supports Windows and Linux x86_64 editors."
	return ""


func set_offline(enabled: bool, visible: bool) -> void:
	offline = enabled
	EditorInterface.get_editor_settings().set_project_metadata(CACHE_KEY, "offline", enabled)
	if enabled:
		for client in fetching.values():
			client.cancel_request()
			client.queue_free()
		fetching.clear()
	elif visible:
		checked.clear()
		refresh_catalog()


func refresh_catalog() -> void:
	if offline or not host_error().is_empty():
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
		if offline:
			return
		if result == HTTPRequest.RESULT_SUCCESS and code == 200:
			_read_release(key, body, extra)
		else:
			warning.emit("Warning: Could not refresh %s (HTTP %d). Using local releases.\n" % [key, code])
		if not extra.get("remaining", []).is_empty():
			_fetch_digest(key, extra.remaining)
	)
	if client.request(url, ["User-Agent: NativeCPP"]) != OK:
		fetching.erase(key)
		client.queue_free()


func _read_release(key: String, body: PackedByteArray, extra: Dictionary) -> void:
	var raw := body.get_string_from_utf8()
	var data = raw if key == "python" and extra.is_empty() else JSON.parse_string(raw)
	var listing := extra.is_empty()
	var expects_array := key in ["compiler", "llvm"] or (key == "sdk" and listing)
	if not (key == "python" and listing) and not (data is Array if expects_array else data is Dictionary):
		warning.emit("Warning: Invalid %s response. Using local releases.\n" % key)
		return
	if key in ["python", "sdk"] and extra.is_empty():
		var candidates := _python_versions(raw) if key == "python" else _sdk_versions(data)
		if candidates.is_empty():
			checked[key] = Time.get_unix_time_from_system()
		else:
			_fetch_digest(key, candidates)
		return

	match key:
		"compiler", "llvm":
			_read_compilers(data, key == "compiler")
		"scons":
			if data.get("releases") is Dictionary:
				_read_wheels(data.releases)
		"python":
			if not data.get("messageSignature") is Dictionary:
				return
			var digest = data.messageSignature.get("messageDigest")
			if not digest is Dictionary or digest.get("algorithm") != "SHA2_256" or not digest.get("digest") is String:
				return
			var id: String = extra.version
			_record_version(key, id, {"label":"Python " + id, "folder":"python-" + id, "url":extra.url,
				"sha256":Marshalls.base64_to_raw(digest.digest).hex_encode(), "required":_python_files(id)})
		"sdk":
			if not data is Dictionary or not data.has("classes"):
				checked[key] = Time.get_unix_time_from_system()
				return
			var hash := HashingContext.new()
			hash.start(HashingContext.HASH_SHA256)
			hash.update(body)
			_record_version(key, extra.version, {"label":"godot-cpp " + extra.version,
				"folder":"godot-cpp-" + extra.commit, "project_folder":"godot-cpp-" + extra.version,
				"url":"https://codeload.github.com/godotengine/godot-cpp/zip/" + extra.commit,
				"commit":extra.commit, "api_sha256":hash.finish().hex_encode()})
	checked[key] = Time.get_unix_time_from_system()
	releases_changed.emit("compiler" if key == "llvm" else key)


func _read_compilers(data: Array, gcc: bool) -> void:
	var repo := "brechtsanders/winlibs_mingw" if gcc else "mstorsjo/llvm-mingw"
	var prefix := "https://github.com/" + repo + "/releases/download/"
	var rx := RegEx.create_from_string("^winlibs-x86_64-posix-seh-gcc-([0-9]+[.][0-9]+[.][0-9]+)-mingw-w64ucrt-[0-9.r-]+[.]zip$"
			if gcc else "^llvm-mingw-([0-9]{8})-ucrt-x86_64[.]zip$")
	for release in data:
		if not release is Dictionary or not release.get("assets") is Array or release.get("draft", false) or release.get("prerelease", false):
			continue
		for asset in release.get("assets", []):
			if not asset is Dictionary or not asset.get("name") is String or not asset.get("browser_download_url") is String or not asset.get("digest") is String:
				continue
			var hit := rx.search(asset.name)
			if not hit or not str(asset.get("digest", "")).begins_with("sha256:") or not asset.browser_download_url.begins_with(prefix):
				continue
			var v := hit.get_string(1)
			var id := ("gcc-" if gcc else "llvm-") + v
			var pkg := {"label":("GCC " if gcc else "LLVM-MinGW ") + v, "folder":id if gcc else asset.name.trim_suffix(".zip"),
				"url":asset.browser_download_url, "sha256":asset.digest.substr(7)}
			if gcc:
				pkg.archive_root = "mingw64"
				pkg.expected = pkg.label
			_record_version("compiler", id, pkg)
			break


func _read_wheels(entries: Dictionary) -> void:
	var stable := RegEx.create_from_string("^4[.][0-9]+[.][0-9]+$")
	for id in entries:
		if not entries[id] is Array or not stable.search(id) or int(id.get_slice(".", 1)) < 5:
			continue
		for file in entries[id]:
			if not file is Dictionary or not file.get("filename") is String or not file.get("url") is String or not file.get("digests") is Dictionary:
				continue
			if file.filename.to_lower() == "scons-" + id + "-py3-none-any.whl" and not file.get("yanked", true) and file.url.begins_with("https://files.pythonhosted.org/"):
				_record_version("scons", id, {"label":"SCons " + id, "folder":"scons-" + id, "url":file.url, "sha256":file.digests.get("sha256")})
				break


func _python_versions(raw: String) -> Array:
	var candidates := []
	var rx := RegEx.create_from_string('python-(3[.][0-9]+[.][0-9]+)-embed-amd64[.]zip"')
	for hit in rx.search_all(raw):
		var v := hit.get_string(1)
		if int(v.get_slice(".", 1)) >= 12 and not versions.python.has(v) and v != defaults.python.label.get_slice(" ", 1) and v not in candidates:
			candidates.append(v)
	candidates.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) > 0)
	return candidates


func _sdk_versions(tags: Array) -> Array:
	var candidates := []
	var rx := RegEx.create_from_string("^godot-(4[.][0-9]+(?:[.][0-9]+)?)-stable$")
	for tag in tags:
		if not tag is Dictionary or not tag.get("name") is String or not tag.get("commit") is Dictionary or not tag.commit.get("sha") is String:
			continue
		var hit := rx.search(tag.name)
		if not hit:
			continue
		var v := hit.get_string(1)
		var minor := int(v.get_slice(".", 1))
		var commit: String = tag.commit.sha
		if minor < 3 or minor > Engine.get_version_info().minor or versions.sdk.has(v) or defaults.sdk.label == "godot-cpp " + v:
			continue
		if commit.length() == 40 and commit.is_valid_hex_number(false):
			candidates.append({"version":v, "commit":commit})
	candidates.sort_custom(func(a, b): return a.version.naturalnocasecmp_to(b.version) > 0)
	return candidates


func _fetch_digest(key: String, candidates: Array) -> void:
	if key == "sdk":
		var entry: Dictionary = candidates.pop_front()
		entry.remaining = candidates
		_fetch_release(key, "https://raw.githubusercontent.com/godotengine/godot-cpp/" + entry.commit + "/gdextension/extension_api.json", entry)
		return
	var v: String = candidates.pop_front()
	var url := "https://www.python.org/ftp/python/%s/python-%s-embed-amd64.zip" % [v, v]
	_fetch_release("python", url + ".sigstore", {"version":v, "url":url, "remaining":candidates})


# One immutable entry per release lets concurrent projects refresh independently.
func import_catalog() -> void:
	_import_from(cache.path_join("catalog"))
	for previous in previous_caches():
		_import_from(previous.path_join("catalog"))


func previous_caches() -> Array[String]:
	var result: Array[String] = []
	var root := OS.get_cache_dir()
	if cache == root.path_join("NativeCPP/Cache"):
		for old in ["native_cpp/0.1", "godot-cpp-setup/0.1"]:
			var path := root.path_join(old)
			if DirAccess.dir_exists_absolute(path):
				result.append(path)
	return result


func _import_from(directory: String) -> void:
	if not DirAccess.dir_exists_absolute(directory):
		return
	var changed := {}
	for name in DirAccess.get_files_at(directory):
		if not name.ends_with(".json"):
			continue
		var key := name.get_slice("_", 0)
		var id := name.get_basename().trim_prefix(key + "_")
		if not versions.has(key) or versions[key].has(id) or id in ["auto", "local", "unknown"]:
			continue
		var parser := JSON.new()
		if parser.parse(FileAccess.get_file_as_string(directory.path_join(name))) != OK or not parser.data is Dictionary:
			continue
		var pkg: Dictionary = parser.data
		if not _valid_release(key, id, pkg):
			warning.emit("Warning: Ignored invalid cached release " + name + "\n")
			continue
		if key == "sdk" and int(id.get_slice(".", 1)) > Engine.get_version_info().minor:
			continue
		releases.get_or_add(key, {})[id] = pkg
		versions[key][id] = pkg
		changed[key] = true
	for key in changed:
		if latest.has(key):
			releases_changed.emit(key)


func _valid_release(key: String, id: String, pkg: Dictionary) -> bool:
	var hash_value = pkg.get("api_sha256" if key == "sdk" else "sha256")
	if not hash_value is String or hash_value.length() != 64 or not hash_value.is_valid_hex_number(false):
		return false
	for field in ["url", "folder", "label"]:
		if not pkg.get(field) is String or pkg[field].is_empty():
			return false
	var allowed := ["url", "folder", "label", "sha256"]
	match key:
		"python": allowed.append("required")
		"compiler": allowed.append_array(["expected", "archive_root"])
		"sdk": allowed = ["url", "folder", "label", "commit", "api_sha256", "project_folder"]
	for field in pkg:
		if field not in allowed:
			return false
	if not pkg.folder.is_valid_filename() or pkg.folder in [".", ".."] or not id.is_valid_filename():
		return false
	# Keep paths and executable layouts tied to their upstream release.
	var url: String = pkg.url
	var filename := url.get_file()
	if not filename.is_valid_filename() or "%" in url or "?" in url or "#" in url or "\\" in url or "/../" in url:
		return false
	match key:
		"python":
			return (RegEx.create_from_string("^3[.][0-9]+[.][0-9]+$").search(id) != null
					and pkg.folder == "python-" + id and pkg.label == "Python " + id
					and pkg.get("required") == _python_files(id)
					and url == "https://www.python.org/ftp/python/%s/python-%s-embed-amd64.zip" % [id, id])
		"scons":
			return (RegEx.create_from_string("^4[.][0-9]+[.][0-9]+$").search(id) != null
					and pkg.folder == "scons-" + id and pkg.label == "SCons " + id
					and url.begins_with("https://files.pythonhosted.org/packages/")
					and filename.to_lower() == "scons-" + id + "-py3-none-any.whl" and not pkg.has("required"))
		"sdk":
			var commit = pkg.get("commit")
			return (commit is String and commit.length() == 40 and commit.is_valid_hex_number(false)
					and RegEx.create_from_string("^4[.][0-9]+([.][0-9]+)?$").search(id) != null
					and pkg.folder == "godot-cpp-" + commit and pkg.label == "godot-cpp " + id
					and pkg.get("project_folder") == "godot-cpp-" + id and not pkg.has("required")
					and url == "https://codeload.github.com/godotengine/godot-cpp/zip/" + commit)
		"compiler":
			var v := id.get_slice("-", 1)
			if id.begins_with("gcc-"):
				return (RegEx.create_from_string("^gcc-[0-9]+[.][0-9]+[.][0-9]+$").search(id) != null
						and pkg.folder == id and pkg.label == "GCC " + v and pkg.get("expected") == pkg.label
						and pkg.get("archive_root") == "mingw64" and filename.ends_with(".zip")
						and filename.begins_with("winlibs-x86_64-posix-seh-gcc-" + v + "-mingw-w64ucrt-")
						and url.begins_with("https://github.com/brechtsanders/winlibs_mingw/releases/download/"))
			return (RegEx.create_from_string("^llvm-[0-9]{8}$").search(id) != null
					and pkg.folder == "llvm-mingw-" + v + "-ucrt-x86_64" and pkg.label == "LLVM-MinGW " + v
					and not pkg.has("archive_root") and filename == pkg.folder + ".zip"
					and url.begins_with("https://github.com/mstorsjo/llvm-mingw/releases/download/"))
	return false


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
	warning.emit("Could not save the offline catalog entry for %s.\n" % pkg.label)


func _record_version(key: String, id: String, pkg: Dictionary) -> void:
	if not _valid_release(key, id, pkg):
		warning.emit("Warning: Skipped invalid %s release metadata.\n" % key)
		return
	if releases.get(key, {}).has(id):
		if releases[key][id] != pkg:
			warning.emit("Warning: Release details changed for %s. Keeping the saved version.\n" % pkg.label)
		else:
			_cache_release(key, id, pkg)
		return
	if versions[key].has(id) or defaults[key].folder == pkg.folder:
		return
	for option in versions[key].values():
		if option.get("label", "").get_slice(" ", 0) == pkg.label.get_slice(" ", 0) and option.get("label", "").get_slice(" ", 1) == pkg.label.get_slice(" ", 1):
			return
	_cache_release(key, id, pkg)
	releases.get_or_add(key, {})[id] = pkg
	versions[key][id] = pkg
