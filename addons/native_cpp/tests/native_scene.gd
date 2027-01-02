extends SceneTree

func _initialize() -> void:
	var world := (load("res://sample.tscn") as PackedScene).instantiate()
	var player := world.get_node("Player")
	var child := player.get_node("Hand")
	var ok: bool = world.get_class() == "PlayerController" and player.get_class() == "PlayerController"
	ok = ok and child.get_class() == "HandController"
	ok = ok and world.get("native_enabled") and not player.get("native_enabled")
	ok = ok and player.is_in_group("actors") and player.owner == world and child.owner == world
	ok = ok and player.is_connected("visibility_changed", world.get_node("Other").show)
	ok = ok and world.get_node("Other").get("tracked") == player
	var links := player.get_signal_connection_list("visibility_changed")
	var expected := CONNECT_PERSIST | CONNECT_DEFERRED
	ok = ok and links.size() == 1 and (links[0].flags & expected) == expected
	ok = ok and child.is_connected("visibility_changed", player.show)
	if ok:
		print("NATIVE_SCENE_OK")
	world.free()
	quit(0 if ok else 1)
