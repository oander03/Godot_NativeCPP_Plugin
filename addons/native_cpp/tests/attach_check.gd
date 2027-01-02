@tool
extends "res://addons/native_cpp/plugin.gd"
# Loaded in place of plugin.gd only in a disposable editor project.

func _enter_tree() -> void:
	super()
	catalog.cache = OS.get_environment("CPP_TEST_CACHE")
	view.offline.button_pressed = OS.get_environment("CPP_TEST_OFFLINE") == "1"
	_check.call_deferred()


func _fail(message: String) -> void:
	push_error(message + "\n" + view.status.text + "\n" + view.output.text.right(1200))
	get_tree().quit(41)


func _settle() -> void:
	while busy or not audits.is_empty():
		await get_tree().create_timer(0.1).timeout


func _check() -> void:
	await get_tree().create_timer(1.0).timeout
	_open()
	await _settle()
	for key in ["python", "compiler", "sdk", "scons"]:
		if tools.folders.get(key, "") == "":
			view.actions[key].pressed.emit()
			await _settle()
			if tools.folders.get(key, "") == "":
				_fail("Could not install " + key)
				return
	view.window.hide()
	EditorInterface.open_scene_from_path("res://sample.tscn")
	await get_tree().create_timer(0.5).timeout
	var root := EditorInterface.get_edited_scene_root()
	var original := root.get_node("Player")
	var child := original.get_node("Hand")
	var selection := EditorInterface.get_selection()
	selection.clear()
	selection.add_node(original)
	var stock := get_script_create_dialog()
	await get_tree().process_frame
	for button in stock.get_parent().find_children("*", "Button", true, false):
		if button.tooltip_text.begins_with("Attach a new or existing script") and button.is_visible_in_tree():
			button.pressed.emit()
			break
	if not stock.visible:
		# Localized editors can have a different tooltip.
		stock.config("Node2D", "res://player")
		stock.popup_centered()
	await get_tree().process_frame
	var picker := attachment.picker
	if not picker or not picker.is_visible_in_tree() or picker.get_item_text(picker.item_count - 1) != "C++":
		_fail("Missing C++ language choice")
		return
	picker.get_popup().index_pressed.emit(picker.item_count - 1)
	await get_tree().process_frame
	if not stock.visible or not attachment.panel.is_visible_in_tree() or stock.get_ok_button().visible:
		_fail("C++ must use the native window")
		return
	if not attachment.native_grid or not attachment.language_label.is_visible_in_tree():
		_fail("C++ must keep the native dialog grid")
		return
	for control in attachment.custom_rows:
		if not control.is_visible_in_tree():
			_fail("C++ native form rows are missing")
			return
	for control in attachment.stock_rows:
		if control.is_visible_in_tree():
			_fail("Stock template rows remained in C++ mode")
			return
	picker.get_popup().index_pressed.emit(0)
	if attachment.panel.visible or not stock.get_ok_button().visible:
		_fail("GDScript form did not return")
		return
	if not picker.is_visible_in_tree() or picker.item_count < 2 or picker.get_item_text(picker.item_count - 1) != "C++":
		_fail("C++ disappeared after GDScript")
		return
	for control in attachment.stock_rows:
		if not control.is_visible_in_tree():
			_fail("Stock template rows did not return")
			return
	picker.get_popup().index_pressed.emit(picker.item_count - 1)
	attachment.field.text = "Camera2DController"
	attachment.field.text_changed.emit(attachment.field.text)
	if attachment.path_field.text != "res://native_game/src/camera2d_controller.cpp":
		_fail("Incorrect filename preview")
		return
	attachment.field.text = "PlayerController"
	attachment.field.text_changed.emit(attachment.field.text)
	attachment.submit.pressed.emit()
	if not busy or not view.compact_build or view.toolbar.visible or not view.progress.visible:
		_fail("Missing compact build log")
		return
	var close_rect := view.window.get_ok_button().get_global_rect()
	var window_rect := view.window.get_global_rect()
	if absf(close_rect.get_center().x - window_rect.get_center().x) > 3:
		_fail("Close is not centered in the compact build footer")
		return
	# Loading the first extension can reload tool scripts and cancel awaits.
	var timer := Timer.new()
	timer.wait_time = 0.25
	timer.timeout.connect(_after_build.bind(timer, root, original, child))
	add_child(timer)
	timer.start()


func _after_build(timer: Timer, root: Node, original: Node, child: Node) -> void:
	if busy or not audits.is_empty():
		return
	timer.stop()
	var selection := EditorInterface.get_selection()
	view.window.hide()
	var player := root.get_node("Player")
	if player.get_class() != "PlayerController" or player.get_script() != null:
		_fail("Did not convert Player")
		return
	if player.get_child(0) != child or child.owner != root or player.owner != root or player.get_index() != 1:
		_fail("Broken hierarchy")
		return
	if player.position != Vector2(41, 17) or not player.is_in_group("actors") or not player.unique_name_in_owner or player.get_meta("score") != 5:
		_fail("Missing state")
		return
	var stack := get_undo_redo().get_history_undo_redo(get_undo_redo().get_object_history_id(player))
	var other := root.get_node("Other")
	if other.get("tracked") != player or attachment.Conversion.problem(other).is_empty():
		_fail("Broken script or exported reference")
		return
	if not stack.undo() or root.get_node("Player") != original or other.get("tracked") != original or not stack.redo() or root.get_node("Player") != player:
		_fail("Broken undo")
		return
	selection.clear()
	selection.add_node(root)
	attachment.choose()
	for i in attachment.classes.item_count:
		if attachment.classes.get_item_metadata(i) == "PlayerController":
			attachment.classes.select(i)
			attachment._refresh()
			attachment._submit()
			break
	root = EditorInterface.get_edited_scene_root()
	if root.get_class() != "PlayerController" or player.owner != root or child.owner != root:
		_fail("Broken root conversion")
		return
	attachment.choose()
	attachment._submit()
	if EditorInterface.get_edited_scene_root().get_class() != "Node2D" or not stack.undo():
		_fail("Broken detach")
		return
	root = EditorInterface.get_edited_scene_root()
	if root.get_class() != "PlayerController" or root.get_node("Player") != player:
		_fail("Broken detach reversal")
		return
	var issue := attachment.Conversion.convert(self, child, "PlayerController")
	if issue != "" or player.get_child(0).get_class() != "PlayerController" or not stack.undo() or player.get_child(0) != child:
		_fail("Broken parent-first conversion " + issue)
		return
	player.set("native_enabled", false)
	selection.clear()
	selection.add_node(child)
	attachment.choose()
	attachment.field.text = "HandController"
	attachment.field.text_changed.emit(attachment.field.text)
	attachment._submit()
	var monitor := Timer.new()
	monitor.wait_time = 0.5
	monitor.timeout.connect(_after_reload.bind(monitor, player))
	add_child(monitor)
	monitor.start()


func _after_reload(monitor: Timer, player: Node) -> void:
	if busy or not audits.is_empty() or not attachment.pending.is_empty():
		return
	monitor.stop()
	if player.get_node("Hand").get_class() != "HandController" or player.get("native_enabled"):
		_fail("Second class did not attach in the same editor session")
		return
	var src := EditorInterface.get_resource_filesystem().get_filesystem_path("res://native_game/src")
	if not src or src.find_file_index("hand_controller.cpp") < 0 or src.find_file_index("hand_controller.h") < 0:
		_fail("Source files missing from the FileSystem dock")
		return
	var buttons := attachment.buttons
	buttons.refresh()
	var item := buttons.tree.get_root()
	var marked := []
	while item:
		if item.get_button_by_id(0, buttons.BUTTON) >= 0:
			var eye := item.get_button_by_id(0, 1)
			if eye >= 0 and item.get_button_by_id(0, buttons.BUTTON) != eye - 1:
				_fail("Badge misplaced")
				return
			marked.append(item.get_text(0))
		item = item.get_next_in_tree()
	if marked != ["World", "Player", "Hand"]:
		_fail("Wrong C++ buttons " + str(marked))
		return
	view.window.hide()
	if EditorInterface.save_scene() != OK:
		_fail("Scene could not be saved")
		return
	print("ATTACH_OK")
	await get_tree().create_timer(1.0).timeout
	get_tree().quit()
