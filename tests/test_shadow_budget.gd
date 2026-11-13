extends SceneTree
## ShadowBudget tests (#121). Run: godot --headless --path . -s tests/test_shadow_budget.gd

var _failures := 0


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _initialize() -> void:
	await process_frame
	var player := Node2D.new()
	root.add_child(player)
	var lights: Array[PointLight2D] = []
	for i in 8:
		var l := PointLight2D.new()
		l.shadow_enabled = true
		root.add_child(l)
		l.global_position = Vector2(i * 100, 0)
		lights.append(l)
	var b := ShadowBudget.new()
	root.add_child(b)
	b.setup(lights, player, 3)
	check(lights.filter(func(l): return l.shadow_enabled).size() == 3, "only 3 lights keep shadows")
	check(lights[0].shadow_enabled and lights[1].shadow_enabled and lights[2].shadow_enabled, "the nearest 3 keep them")
	player.global_position = Vector2(700, 0)
	b.refresh()
	check(lights[7].shadow_enabled and lights[6].shadow_enabled and lights[5].shadow_enabled and not lights[0].shadow_enabled,
		"shadows follow the player")
	lights[7].queue_free()
	await process_frame
	b.refresh()
	check(lights.filter(func(l): return is_instance_valid(l) and l.shadow_enabled).size() == 3, "freed lights are skipped")
	print("shadow budget tests: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)
