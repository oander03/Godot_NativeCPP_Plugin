@tool
extends RefCounted
## Use the same editor operation as Change Type, including its special handling
## of the edited scene root. Never guess the signature of an unfamiliar editor.

static func problem(node: Node) -> String:
	var root := EditorInterface.get_edited_scene_root()
	if not is_instance_valid(node) or not root or not node.is_inside_tree():
		return "Select one editable scene node."
	if EditorInterface.is_playing_scene():
		return "Stop the running game before changing node types."
	if node.get_script() != null:
		return "This node already has a script. Detach it first to keep its code separate."
	if node != root and (not root.is_ancestor_of(node) or node.owner != root or node.scene_file_path != ""):
		return "Open the original scene to change an instanced node."
	var ancestor := node
	while ancestor:
		if ancestor.has_meta("_edit_lock_") or (ancestor != root and ancestor.scene_file_path != ""):
			return "Choose an unlocked node outside an instanced branch."
		if ancestor == root:
			break
		ancestor = ancestor.get_parent()
	if root.scene_file_path != "" and FileAccess.file_exists(root.scene_file_path):
		var scene := ResourceLoader.load(root.scene_file_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
		if not scene or scene.get_state().get_node_count() == 0 or scene.get_state().get_node_instance(0) != null:
			return "Change the node in its original, non-inherited scene."
	if node.get_child_count(true) != node.get_child_count():
		return "This node has internal children and cannot be converted safely."
	return ""


static func _contains_node(value, target: Node, depth := 0) -> bool:
	if depth > 16:
		return true
	if value is Array or value is Dictionary:
		for item in value:
			if _contains_node(item, target, depth + 1):
				return true
			if value is Dictionary and _contains_node(value[item], target, depth + 1):
				return true
	return value is Node and value == target


static func _references(root: Node, old: Node, replacement: Node, refs: Array) -> String:
	for item in root.get_property_list():
		if not (item.usage & PROPERTY_USAGE_STORAGE) or item.type not in [TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY]:
			continue
		var value = root.get(item.name)
		if value is Node and value == old:
			if (item.usage & PROPERTY_USAGE_READ_ONLY) or (item.hint_string != "" and not replacement.is_class(item.hint_string)):
				return "Incompatible node reference on %s.%s." % [root.name, item.name]
			refs.append([root, item.name])
		elif _contains_node(value, old):
			return "Move the reference out of %s.%s before conversion." % [root.name, item.name]
	for child in root.get_children():
		var issue := _references(child, old, replacement, refs)
		if issue != "":
			return issue
	return ""


static func convert(plugin: EditorPlugin, old: Node, target: String, detach := false) -> String:
	var issue := problem(old)
	if issue != "":
		return issue
	if not ClassDB.class_exists(target) or not ClassDB.can_instantiate(target) or not ClassDB.is_parent_class(target, "Node"):
		return "The editor has not loaded %s. Restart Godot and retry." % target
	if (ClassDB.get_parent_class(old.get_class()) != target if detach else ClassDB.get_parent_class(target) != old.get_class()):
		return "The node type changed. Choose a class with the exact same base."
	var dock := plugin.get_script_create_dialog().get_parent()
	var argc := 0
	for method in dock.get_method_list():
		if method.name == "replace_node":
			var args: Array = method.args
			if args.size() in [3, 4] and args[0].class_name == &"Node" and args[1].class_name == &"Node" and args[2].type == TYPE_BOOL and args.back().type == TYPE_BOOL:
				argc = args.size()
	if dock.get_class() != "SceneTreeDock" or argc not in [3, 4]:
		return "This editor does not expose a supported Change Type operation."
	var replacement := ClassDB.instantiate(target) as Node
	if not replacement:
		return "Could not create " + target
	if replacement.get_child_count(true) != 0 or replacement.get_script() != null:
		replacement.free()
		return "Choose a native class that starts without children or a script."
	var refs := []
	issue = _references(EditorInterface.get_edited_scene_root(), old, replacement, refs)
	var outgoing := []
	for definition in old.get_signal_list():
		for link in old.get_signal_connection_list(definition.name):
			if not (link.flags & Object.CONNECT_PERSIST):
				continue
			if not replacement.has_signal(definition.name) or link.callable.get_object() == old or _contains_node(link.callable.get_bound_arguments(), old):
				issue = "Disconnect the incompatible signal %s first." % definition.name
			outgoing.append(link)
	for link in old.get_incoming_connections():
		if link.flags & Object.CONNECT_PERSIST and (not replacement.has_method(link.callable.get_method()) or link.callable.is_custom()):
			issue = "Disconnect the incompatible incoming signal first."
	if issue != "":
		replacement.free()
		return issue

	var history := plugin.get_undo_redo()
	history.create_action(("Detach " if detach else "Attach ") + "C++ class", UndoRedo.MERGE_DISABLE, old)
	# Transfer the exact flags ourselves. Older versions of Change Type only
	# copy CONNECT_PERSIST and leave a second connection on the inactive node.
	for link in outgoing:
		history.add_do_method(old, "disconnect", link.signal.get_name(), link.callable)
		history.add_undo_method(replacement, "disconnect", link.signal.get_name(), link.callable)
	if argc == 3:
		history.add_do_method(dock, "replace_node", old, replacement, true)
		history.add_undo_method(dock, "replace_node", replacement, old, false)
	else:
		history.add_do_method(dock, "replace_node", old, replacement, true, false)
		history.add_undo_method(dock, "replace_node", replacement, old, false, false)
	history.add_do_reference(replacement)
	history.add_undo_reference(old)
	if old == EditorInterface.get_edited_scene_root():
		history.add_do_property(replacement, "scene_file_path", old.scene_file_path)
		history.add_undo_property(old, "scene_file_path", old.scene_file_path)
	for key in old.get_meta_list():
		history.add_do_method(replacement, "set_meta", key, old.get_meta(key))
	for ref in refs:
		history.add_do_property(replacement if ref[0] == old else ref[0], ref[1], replacement)
		history.add_undo_property(ref[0], ref[1], old)
	for link in outgoing:
		history.add_do_method(replacement, "connect", link.signal.get_name(), link.callable, link.flags)
		history.add_undo_method(old, "connect", link.signal.get_name(), link.callable, link.flags)
	var selection := EditorInterface.get_selection()
	history.add_do_method(selection, "clear")
	history.add_do_method(selection, "add_node", replacement)
	history.add_undo_method(selection, "clear")
	history.add_undo_method(selection, "add_node", old)
	history.commit_action()
	return ""
