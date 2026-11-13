extends SceneTree
## Headless camera framing tests (#116). Run: godot --headless --path . -s tests/test_camera.gd
## Near the map's top and bottom the player keeps the same screen position as mid-map. Exits 1 on any failed check.

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_edges_keep_mid_map_framing()
	await test_side_limits_kept()
	await test_shake_still_works()
	print("camera tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func make_rig(level: Level) -> Dictionary:
	var root_node := Node2D.new()
	var target := Node2D.new()
	target.name = "Target"
	var cam := GameCamera.new()
	cam.target_path = NodePath("../Target")
	root_node.add_child(target)
	root_node.add_child(cam)
	root.add_child(root_node)
	cam.apply_limits(level.world_rect())
	cam.make_current()
	return {"root": root_node, "target": target, "cam": cam}


## The target's y on screen once the camera has settled on it.
func screen_y(rig: Dictionary, pos: Vector2) -> float:
	var cam: GameCamera = rig.cam
	var target: Node2D = rig.target
	target.global_position = pos
	cam.global_position = pos
	for i in 120:
		await process_frame
	return target.global_position.y - cam.get_screen_center_position().y + get_viewport_size_y() / 2.0


func get_viewport_size_y() -> float:
	return root.get_visible_rect().size.y


func test_edges_keep_mid_map_framing() -> void:
	var level := Level.fixed()
	var r := level.world_rect()
	var rig := make_rig(level)
	var mid := await screen_y(rig, r.get_center())
	var top := await screen_y(rig, Vector2(r.get_center().x, r.position.y + 16))
	var bottom := await screen_y(rig, Vector2(r.get_center().x, r.end.y - 16))
	check(absf(top - mid) <= 1.0, "player at the map top frames like mid-map (%.1f vs %.1f)" % [top, mid])
	check(absf(bottom - mid) <= 1.0, "player at the map bottom frames like mid-map (%.1f vs %.1f)" % [bottom, mid])
	check(top > 100.0, "player at the top stays well below the screen's top edge (y=%.1f)" % top)
	rig.root.queue_free()
	level.free()


func test_side_limits_kept() -> void:
	var level := Level.fixed()
	var r := level.world_rect()
	var rig := make_rig(level)
	var cam: GameCamera = rig.cam
	check(cam.limit_left == int(r.position.x) and cam.limit_right == int(r.end.x), "left and right limits still match the map")
	rig.root.queue_free()
	level.free()


func test_shake_still_works() -> void:
	var level := Level.fixed()
	var rig := make_rig(level)
	var cam: GameCamera = rig.cam
	cam.add_shake(3.0)
	check(cam.current_shake() > 0.0, "shake registers with loosened limits")
	await process_frame
	check(cam.offset.length() <= 3.0 * 1.5, "shake offset stays bounded")
	rig.root.queue_free()
	level.free()
