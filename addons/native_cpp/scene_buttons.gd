@tool
extends Timer
## Add source shortcuts to the local Scene tree without changing scene data.

const BUTTON := 0x435050
const BADGE := """<svg xmlns="http://www.w3.org/2000/svg" width="28" height="16">
<rect x="0" y="0" width="28" height="16" rx="4" fill="#82caff"/>
<path d="M9 5a4 4 0 1 0 0 6 M12 8h5m-2.5-2.5v5 M20 8h5m-2.5-2.5v5"
 fill="none" stroke="#112b46" stroke-width="1.7" stroke-linecap="round"/>
</svg>"""

signal open_source(type: String)

var tree: Tree
var icon: ImageTexture
var sources: Dictionary


func setup(dock: Node) -> void:
	for candidate in dock.find_children("*", "Tree", true, false):
		if candidate.get_parent().is_class("SceneTreeEditor") and candidate.get_window() == dock.get_window():
			tree = candidate
			break
	if not tree:
		return
	var image := Image.new()
	image.load_svg_from_string(BADGE, EditorInterface.get_editor_scale())
	icon = ImageTexture.create_from_image(image)
	tree.button_clicked.connect(_clicked)
	# Godot rebuilds row buttons during editing. Coalesce redraws and never
	# change a TreeItem while the Tree is drawing it.
	one_shot = true
	wait_time = 0.12
	timeout.connect(refresh)
	tree.draw.connect(_schedule)
	start()


func _schedule() -> void:
	if is_stopped():
		start()


func _native_type(root: Node, item: TreeItem) -> String:
	var path = item.get_metadata(0)
	if not root or not path is NodePath:
		return ""
	var target := root.get_node_or_null(path)
	if not target or (target != root and not root.is_ancestor_of(target)):
		return ""
	var type := target.get_class()
	# API_EXTENSION also includes third-party nodes written in other languages.
	if type != "CppHello" and not sources.has(type):
		return ""
	return type if ClassDB.class_get_api_type(type) == ClassDB.API_EXTENSION else ""


func refresh(clear := false) -> void:
	if not is_instance_valid(tree):
		return
	var root := EditorInterface.get_edited_scene_root()
	var item := tree.get_root()
	while item:
		var index := item.get_button_by_id(0, BUTTON)
		var type := "" if clear else _native_type(root, item)
		var tip := "C++  ·  " + type + "\nOpen source"
		if index >= 0 and (type == "" or item.get_button_tooltip_text(0, index) != tip):
			item.erase_button(0, index)
			index = -1
		if index == -1 and type != "":
			_insert_badge(item, tip)
		item = item.get_next_in_tree()


func _insert_badge(item: TreeItem, tip: String) -> void:
	# TreeItem only appends buttons. Preserve the eye and everything after it.
	var tail := []
	var visible_icon := tree.get_theme_icon("GuiVisibilityVisible", "EditorIcons")
	var hidden_icon := tree.get_theme_icon("GuiVisibilityHidden", "EditorIcons")
	for i in item.get_button_count(0):
		var texture := item.get_button(0, i)
		if tail.is_empty() and texture != visible_icon and texture != hidden_icon:
			continue
		tail.append([texture, item.get_button_id(0, i), item.is_button_disabled(0, i),
				item.get_button_tooltip_text(0, i), item.get_button_color(0, i)])
	for i in tail.size():
		item.erase_button(0, item.get_button_count(0) - 1)
	item.add_button(0, icon, BUTTON, false, tip)
	for button in tail:
		item.add_button(0, button[0], button[1], button[2], button[3])
		item.set_button_color(0, item.get_button_count(0) - 1, button[4])


func _clicked(item: TreeItem, column: int, id: int, mouse: int) -> void:
	if column == 0 and id == BUTTON and mouse == MOUSE_BUTTON_LEFT:
		var type := _native_type(EditorInterface.get_edited_scene_root(), item)
		if type != "":
			open_source.emit(type)


func _exit_tree() -> void:
	refresh(true)
