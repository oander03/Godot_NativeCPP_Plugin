@tool
extends "res://addons/native_cpp/plugin.gd"


func _enter_tree() -> void:
	super()
	catalog.cache = OS.get_environment("CPP_TEST_CACHE")
	view.offline.button_pressed = false
	_test_dialog.call_deferred()


func _test_dialog() -> void:
	await get_tree().create_timer(1.0).timeout
	get_tree().root.content_scale_size = Vector2i(int(OS.get_environment("TEST_WIDTH")), int(OS.get_environment("TEST_HEIGHT")))
	get_tree().root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	get_tree().root.gui_embed_subwindows = true
	get_tree().root.size = get_tree().root.content_scale_size
	view.window.force_native = false
	await get_tree().process_frame
	_request_open()
	if trusted or not prompt.visible or view.window.visible or not audits.is_empty():
		get_tree().quit(43)
		return
	prompt.custom_action.emit("offline")
	if not trusted or not catalog.offline or not catalog.fetching.is_empty():
		get_tree().quit(44)
		return
	print("TRUST_OK")
	var first := Vector2i.ZERO
	for attempt in range(2):
		if attempt:
			_request_open()
		for frame in range(8):
			var bounds := EditorInterface.get_base_control().get_viewport_rect().size
			print("SIZE ", attempt, " ", frame, " ", view.window.size, " viewport ", bounds)
			if view.window.size.y > bounds.y or view.window.size.x > bounds.x:
				get_tree().quit(2)
				return
			await get_tree().process_frame
		if view.window.size.y < 300:
			get_tree().quit(4)
			return
		if attempt == 0:
			first = view.window.size
		elif first != view.window.size:
			get_tree().quit(3)
			return
		if attempt == 0 and not await _test_feedback():
			get_tree().quit(20)
			return
		if attempt == 0 and not _test_rows():
			get_tree().quit(19)
			return
		var scroll := view.output.get_parent().get_parent() as ScrollContainer
		for running in [true, false]:
			_set_busy(running)
			set_process(false)
			for i in range(5):
				await get_tree().process_frame
			print("LAYOUT ", running, " ", scroll.size, " ", view.output.get_parent().size, " terminal ", view.output.size)
			var gap := 2 * roundi(5 * EditorInterface.get_editor_scale())
			var bottom := 0.0
			for control in view.output.get_parent().get_children():
				if control.visible:
					var rect := (control as Control).get_global_rect()
					if rect.position.y - bottom != (gap if bottom == 0 else view.output.get_parent().get_theme_constant("separation")) or rect.position.x != gap:
						get_tree().quit(12)
						return
					bottom = rect.end.y
			var close := view.window.get_ok_button().get_global_rect()
			if view.rescan.disabled != running or (view.build_button.accessibility_name == "Cancel") != running:
				get_tree().quit(24)
				return
			var panel := view.dependencies.get_theme_stylebox("panel") as StyleBoxFlat
			if panel.border_width_bottom + panel.border_width_top + panel.border_width_left + panel.border_width_right != 0 or view.rows.scons.get_next() != null:
				get_tree().quit(16)
				return
			var build_rect := view.build_button.get_global_rect()
			var surface := view.window.get_theme_stylebox("panel") as StyleBoxFlat
			print("HEADER ",surface," ",surface.border_width_top if surface else 0, " ",view.heading.get_parent().get_parent().get_global_rect())
			print("FOOTER ", build_rect, " ", close)
			if build_rect.end.x >= close.position.x or absf(build_rect.position.x - (view.window.size.x - close.end.x)) > 3 or view.rescan.get_index() != 3:
				get_tree().quit(37)
				return
			if close.intersects(view.build_button.get_global_rect()) or view.build_button.get_parent() != view.window.get_ok_button().get_parent():
				get_tree().quit(15)
				return
			if close.position.y - bottom != gap:
				get_tree().quit(13)
				return
			var right := 0.0
			var toolbar_gap: int = view.offline.get_parent().get_theme_constant("separation")
			var target_width := (view.dependencies.size.x - 3 * toolbar_gap) / 4.0
			print("TOOLBAR_GAP ", toolbar_gap)
			for button in view.offline.get_parent().get_children():
				var rect := (button as Button).get_global_rect()
				var content := button.get_child(0) as HBoxContainer
				var group := content.get_child(1).get_global_rect() as Rect2
				if content.get_child(0).get_global_rect().position.x - rect.position.x != roundf(8 * EditorInterface.get_editor_scale()):
					get_tree().quit(25)
					return
				if content.get_child(0).get_global_rect().end.x >= group.position.x:
					get_tree().quit(23)
					return
				if absf(rect.size.x - target_width) > 1.0 or absf(group.get_center().x - (group.position.x + rect.end.x - content.offset_left) * 0.5) > 0.5:
					get_tree().quit(21)
					return
				if rect.position.x - right != (gap if right == 0 else toolbar_gap):
					get_tree().quit(14)
					return
				right = rect.end.x
			if right != view.dependencies.get_global_rect().end.x:
				get_tree().quit(22)
				return
			if view.output.get_parent().size.y > scroll.size.y or view.dependencies.get_item_area_rect(view.rows.scons, 0).end.y != view.dependencies.size.y:
				get_tree().quit(9)
				return
			if scroll.get_v_scroll_bar().visible or view.window.size != first or view.output.size.y < 50:
				get_tree().quit(5)
				return
		_set_busy(false)
		view.window.hide()
		await get_tree().process_frame
	_state("sdk", "Unverified", "Missing")
	_state("compiler", "Unverified", "Failed")
	_state("python", "Verified", "System")
	if view.rows.sdk.get_metadata(1) != "Not Found" or view.rows.compiler.get_metadata(1) != "Not Responding" or view.rows.python.get_metadata(1) != "Downloaded":
		get_tree().quit(6)
		return
	if view.rows.size() != 4 or view.dependencies.columns != 4 or not view.offline.toggle_mode:
		get_tree().quit(7)
		return
	job = catalog.cache.path_join("test-no-job")
	_finish("Restart Godot to load the new build.")
	if view.output.text.contains(view.status.text):
		get_tree().quit(8)
		return
	if view.title_icon.texture == null or view.log_icon.texture == null or view.heading.get_theme_font_size("font_size") <= view.summary.get_theme_font_size("font_size"):
		get_tree().quit(17)
		return
	var frame := view.dependencies.get_theme_stylebox("panel") as StyleBoxFlat
	if not frame or frame.corner_radius_top_left <= 0 or frame.corner_radius_bottom_right <= 0:
		get_tree().quit(18)
		return
	var icon_size := EditorInterface.get_editor_theme().get_icon("Tools", "EditorIcons").get_size()
	var offline_icon := view.offline.get_child(0).get_child(0) as TextureRect
	if offline_icon.texture == null or offline_icon.texture.get_size() != icon_size:
		get_tree().quit(10)
		return
	for item in view.rows.values():
		if item.get_icon(0) == null or item.get_icon(0).get_size() != icon_size or item.get_icon(1) != null:
			get_tree().quit(11)
			return
	var dest := ProjectSettings.globalize_path("res://rescan-test")
	var found := dest.path_join("scons")
	for name in tools.packages.scons.required:
		var file := found.path_join(name)
		DirAccess.make_dir_recursive_absolute(file.get_base_dir())
		var handle := FileAccess.open(file, FileAccess.WRITE)
		handle.store_string('__version__="%s"' % tools.packages.scons.label.get_slice(" ", 1))
		handle.close()
	tools.choices.scons = dest
	view.rescan.pressed.emit()
	if tools.choices.scons != found or tools.folders.scons != found or busy:
		get_tree().quit(35)
		return
	print("RESCAN_OK")
	for base in ["res://native_game", "res://.cpp-deps"]:
		var sdk := ProjectSettings.globalize_path(base).path_join(tools.sdk_path().get_file())
		if not tools.automatic_path("sdk", sdk + "/") or tools.automatic_path("sdk", sdk + "-manual"):
			get_tree().quit(36)
			return
	var legacy := ProjectSettings.globalize_path("res://.cpp-deps").path_join(tools.packages.sdk.folder)
	if not tools.automatic_path("sdk", legacy):
		get_tree().quit(38)
		return
	for key in ["sdk", "scons"]:
		view.populate_versions(key)
		var menu: PopupMenu = view.version_buttons[key].get_popup()
		if menu.get_item_metadata(0) != "auto" or menu.item_count < 5:
			get_tree().quit(39)
			return
		for index in range(2, menu.item_count):
			if menu.get_item_text(index - 1).naturalnocasecmp_to(menu.get_item_text(index)) < 0:
				get_tree().quit(40)
				return
	var font := view.dependencies.get_theme_font("font")
	var pixels := view.dependencies.get_theme_font_size("font_size")
	var long_hint := ".cpp-deps/godot-cpp-" + "1234567890".repeat(4)
	for width in [260, 360]:
		var hint := view.fit_path(long_hint, width, font, pixels)
		var used := font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels).x
		if used > width or used < width - 22 or not hint.ends_with("890"):
			get_tree().quit(41)
			return
	print("HISTORY_AND_PATHS_OK")
	if not _test_catalog():
		get_tree().quit(42)
		return
	print("DIALOG_OK")
	get_tree().quit()

func _test_rows() -> bool:
	var accent := EditorInterface.get_editor_theme().get_color("accent_color", "Editor")
	for button in view.offline.get_parent().get_children():
		for state in ["pressed", "hover_pressed"]:
			if button.get_theme_color("font_" + state + "_color") != accent or button.get_theme_color("icon_" + state + "_color") != accent:
				return false
	var gap := 2 * maxf(1, roundf(EditorInterface.get_editor_scale()))
	var edge := 0.0
	for col in range(4):
		var box := view.cell_rect(view.table_header, col)
		if box.position.x - edge != (gap if col else 0.0) or box.position.y != 0 or box.size.y != view.cell_rect(view.table_header, 0).size.y:
			return false
		edge = box.end.x
	if view.dependencies.size.x != edge or view.header_box.corner_radius_top_left <= 0:
		return false
	var reveals := []
	view.reveal_folder = func(path, open_folder):
		if open_folder:
			reveals.append(path)
		return OK
	var folder := ProjectSettings.globalize_path(BASE).trim_suffix("/")
	var motion := InputEventMouseMotion.new()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	for key in view.rows:
		var item: TreeItem = view.rows[key]
		tools.folders[key] = folder
		_state(key, "Verified", "System")
		var action: Button = view.actions[key]
		if view.folder_buttons[key].size != Vector2.ONE * action.size.y:
			return false
		if not action.disabled or not action.button_pressed or action.text != "Downloaded":
			return false
		motion.position = Vector2(20, view.dependencies.get_item_area_rect(item, 0).get_center().y)
		view.dependencies.gui_input.emit(motion)
		if not view.tip.visible or view.tip.label.text != "Downloaded":
			return false
		for col in range(4):
			var cell := view.dependencies.get_item_area_rect(item, col)
			var title := view.dependencies.get_item_area_rect(view.table_header, col)
			if cell.size.x != title.size.x or cell.size.y <= title.size.y or cell.position.x != title.position.x or item.is_selectable(col):
				return false
			motion.position = cell.get_center()
			view.dependencies.gui_input.emit(motion)
			if item.get_text_alignment(col) != HORIZONTAL_ALIGNMENT_LEFT or view.table_header.get_text_alignment(col) != HORIZONTAL_ALIGNMENT_LEFT:
				return false
			if view.hovered != item or not view.dependencies.get_theme_stylebox("hovered") is StyleBoxEmpty:
				return false
			click.position = motion.position
			click.double_click = false
			view.dependencies.gui_input.emit(click)
			if not reveals.is_empty():
				return false
			click.double_click = true
			view.dependencies.gui_input.emit(click)
			if view.dependencies.get_selected() != null or not reveals.is_empty() and col != 3:
				return false
			if col == 3:
				if reveals.pop_back() != folder:
					return false
				click.position = view.folder_buttons[key].get_rect().get_center()
				view.dependencies.gui_input.emit(click)
				if not reveals.is_empty():
					return false
		_state(key, "Unverified", "Test failed")
		if action.disabled or action.text != "Fix":
			return false
		_state(key, "Unverified", "Missing")
		if action.disabled or action.text != "Download":
			return false
		view.dependencies.gui_input.emit(click)
		if not reveals.is_empty():
			return false
	view.dependencies.mouse_exited.emit()
	if view.hovered != null:
		return false
	_state("sdk", "Verified", "From cache")
	if downloaded_this_run or _load_notice(true) != "Build verified." or _load_notice(false).begins_with("Reopen"):
		return false
	_state("sdk", "Downloaded", "Downloaded 12:00:00")
	if not _load_notice(true).begins_with("Restart") or not _load_notice(false).begins_with("Reopen"):
		return false
	downloaded_this_run = false
	tools.inventory(true)
	print("ROWS_OK")
	return view.status_icons.size() == 7

func _test_feedback() -> bool:
	var line := view.separator.get_theme_stylebox("separator") as StyleBoxLine
	if not line or line.thickness != 1 or line.color.a <= 0:
		return false
	for field in [view.window.get_ok_button()]:
		if not field.tooltip_text.is_empty() or field.has_meta("hint"):
			return false
	var buttons := view.offline.get_parent().get_children()
	for button in buttons:
		if str(button.get_meta("hint")).strip_edges().is_empty():
			return false
	for button in view.offline.get_parent().get_children():
		if button.toggle_mode != (button == view.offline):
			return false
		var normal := button.get_theme_stylebox("normal") as StyleBoxFlat
		var highlighted := button.get_theme_stylebox("hover_pressed") as StyleBoxFlat
		if (button == view.offline and highlighted.border_width_top != 0) or highlighted.bg_color == button.get_theme_stylebox("pressed").bg_color:
			return false
		for state in ["pressed", "hover_pressed"]:
			var box := button.get_theme_stylebox(state) as StyleBoxFlat
			if not box or not box.draw_center or box.bg_color == normal.bg_color or box.get_minimum_size() != normal.get_minimum_size():
				return false
	var motion := InputEventMouseMotion.new()
	view.offline.gui_input.emit(motion)
	if view.tip.visible or view.tip.delay.is_stopped():
		return false
	await get_tree().create_timer(view.tip.delay.wait_time + 0.1).timeout
	if not view.tip.visible or view.tip.label.text != view.offline.get_meta("hint"):
		return false
	view.offline.mouse_exited.emit()
	tools.folders.python = ProjectSettings.globalize_path(BASE).trim_suffix("/")
	_state("python", "Verified", "System")
	motion.position = view.dependencies.get_item_area_rect(view.rows.python, 0).get_center()
	view.dependencies.gui_input.emit(motion)
	if view.tip.visible:
		return false
	motion.position = view.preview_rect(view.rows.python).get_center()
	view.dependencies.gui_input.emit(motion)
	if not view.tip.visible or view.tip.label.text != "Double-click to open folder\n" + tools.folders.python:
		return false
	var initial := view.tip.position
	motion.position.x += 10
	view.dependencies.gui_input.emit(motion)
	# At high DPI a long path can already reach the window's right margin.
	var right := roundf(view.window.size.x - view.tip.size.x - roundf(6 * EditorInterface.get_editor_scale()))
	var expected := Vector2(minf(initial.x + 10, right), initial.y)
	if not view.tip.visible or view.tip.position != expected:
		return false
	motion.position = view.dependencies.get_item_area_rect(view.rows.scons, 3).get_center()
	tools.folders.scons = ""
	_state("scons", "Unverified", "Missing")
	view.dependencies.gui_input.emit(motion)
	for frame in range(3):
		await get_tree().process_frame
	if not view.tip.visible or not view.tip.label.text.ends_with("Download to " + catalog.cache.path_join(tools.packages.scons.folder)):
		return false
	var long_path := ProjectSettings.globalize_path("res://").path_join("tool-path-test-" + str(Time.get_ticks_usec()) + "abc".repeat(26))
	if DirAccess.make_dir_absolute(long_path) != OK:
		return false
	tools.folders.scons = long_path
	_state("scons", "Verified", "Installed")
	var preview: String = view.rows.scons.get_text(3).strip_edges()
	if not preview.contains("…") or not preview.begins_with(long_path.left(3)) or not preview.ends_with(long_path.right(5)):
		return false
	view.dependencies.gui_input.emit(motion)
	for frame in range(3):
		await get_tree().process_frame
	var fits := view.tip.visible and view.tip.label.text == "Double-click to open folder\n" + long_path and Rect2(Vector2.ZERO, Vector2(view.window.size)).encloses(view.tip.get_global_rect())
	DirAccess.remove_absolute(long_path)
	if not fits:
		return false
	view.dependencies.mouse_exited.emit()
	if view.tip.visible or not view.tip.delay.is_stopped():
		return false
	print("FEEDBACK_OK")
	return true

func _test_catalog() -> bool:
	# Exercise feed parsing without network requests or writing into the user's cache.
	for id in catalog.versions.python:
		var pkg := catalog.package("python", id)
		var tag := "python" + str(pkg.label).get_slice(" ", 1).get_slice(".", 0) + str(pkg.label).get_slice(".", 1)
		if pkg.required != ["python.exe", tag + ".dll", tag + ".zip", tag + "._pth", "_ssl.pyd", "_hashlib.pyd"]:
			return false
	var listing := 'python-3.98.1-embed-amd64.zip" python-3.99.0-embed-amd64.zip"'
	if catalog._python_versions(listing) != ["3.99.0", "3.98.1"]:
		return false
	var pkg := {"filename":"scons-4.99.0-py3-none-any.whl", "yanked":false,
		"url":"https://files.pythonhosted.org/packages/scons-4.99.0-py3-none-any.whl", "digests":{"sha256":"a".repeat(64)}}
	var feed := JSON.stringify({"releases":{"4.99.0":[pkg]}}).to_utf8_buffer()
	tools.apply_version("scons", "default")
	catalog._read_release("scons", feed, {})
	if catalog.latest.scons != "4.99.0" or tools.selected_versions.scons != "default":
		return false
	var invalid: Dictionary = catalog.versions.scons["4.99.0"].duplicate()
	invalid.folder = "../outside"
	if catalog._valid_release("scons", "4.99.0", invalid):
		return false
	catalog._read_release("compiler", '[null, {"assets":[{}]}]'.to_utf8_buffer(), {})
	catalog._read_release("scons", '{"releases":{"4.99.0":[{}]}}'.to_utf8_buffer(), {})
	invalid.folder = "scons-4.99.0"
	invalid.sha256 = "b".repeat(64)
	catalog._record_version("scons", "4.99.0", invalid)
	catalog.versions.scons.erase("4.99.0")
	catalog.import_catalog()
	print("CATALOG_OK")
	return catalog.package("scons", "4.99.0").url == pkg.url and catalog.versions.scons["4.99.0"].sha256 == pkg.digests.sha256
