extends SceneTree
## Headless med tests (#32). Run: godot --headless --path . -s tests/test_meds.gd
## Real Player under the real physics loop; F goes through the Input singleton, items through the real Inventory.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const T := Level.TILE

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_item_types()
	await test_heal_amounts()
	await test_best_med_choice()
	await test_no_overheal()
	await test_consumed_only_on_finish()
	await test_cancel_rules()
	await test_cannot_use()
	await test_slowed()
	await test_sounds()
	test_key_bindings()
	print("meds tests: %d checks, %d failed" % [_checks, _failures])
	Input.flush_buffered_events()
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await physics_frame


## Player on the ground-storey floor with an inventory holding the given med ids.
func make_world(meds: Array, hp: float) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = Vector2(6 * T + 8, 66 * T)
	var inv := Inventory.new(6, 6)
	for id in meds:
		inv.auto_place(ItemStack.new(ItemRegistry.get_def(id)))
	player.inventory = inv
	player.hp = hp
	return {"root": root_node, "player": player, "inv": inv}


func teardown(w: Dictionary) -> void:
	for a in ["fire", "jump", "use_med", "move_right"]:
		Input.action_release(a)
	Sfx.sink = null
	root.get_node("/root/Debug").enabled = OS.is_debug_build()
	w.root.queue_free()


func press_h() -> void:
	Input.action_press("use_med")
	await frames(2)
	Input.action_release("use_med")
	await frames(1) # the tap acts on release (#182)


func count_of(inv: Inventory, id: StringName) -> int:
	var n := 0
	for s in inv.items():
		if s.def.id == id:
			n += s.count
	return n


func test_item_types() -> void:
	var b := ItemRegistry.get_def(&"bandage")
	var m := ItemRegistry.get_def(&"medkit")
	check(b.size == Vector2i(1, 1) and b.heal == 20.0 and b.use_time == 2.0, "bandage is 1x1, +20 HP, 2 s")
	check(m.size == Vector2i(1, 2) and m.heal == 60.0 and m.use_time == 5.0, "medkit is 1x2, +60 HP, 5 s")


func test_heal_amounts() -> void:
	var w := make_world([&"bandage"], 50.0)
	var p: Player = w.player
	await frames(2)
	await press_h()
	check(p.med_using, "F starts using the bandage")
	await frames(125)
	check(not p.med_using and is_equal_approx(p.hp, 70.0), "bandage heals 20 after 2 s (hp %s)" % p.hp)
	teardown(w)
	w = make_world([&"medkit"], 10.0)
	p = w.player
	await frames(2)
	await press_h()
	await frames(200)
	check(p.med_using and is_equal_approx(p.hp, 10.0), "medkit has not healed after ~3.4 s")
	await frames(120)
	check(not p.med_using and is_equal_approx(p.hp, 70.0), "medkit heals 60 after 5 s (hp %s)" % p.hp)
	teardown(w)
	await frames(1)


func test_best_med_choice() -> void:
	var w := make_world([&"medkit", &"bandage"], 100.0)
	var p: Player = w.player
	await frames(2)
	p.hp = 90.0
	check(p.best_med().def.id == &"bandage", "missing 10: the smallest med that covers it (bandage)")
	p.hp = 80.0
	check(p.best_med().def.id == &"bandage", "missing 20: bandage exactly covers it")
	p.hp = 70.0
	check(p.best_med().def.id == &"medkit", "missing 30: bandage is too small, medkit")
	p.hp = 20.0
	check(p.best_med().def.id == &"medkit", "missing 80: none covers it, the largest (medkit)")
	teardown(w)
	await frames(1)


func test_no_overheal() -> void:
	var w := make_world([&"medkit"], 90.0)
	var p: Player = w.player
	await frames(2)
	await press_h()
	await frames(310)
	check(is_equal_approx(p.hp, p.max_hp), "medkit at 90 HP stops at max (hp %s)" % p.hp)
	check(count_of(w.inv, &"medkit") == 0, "a med that overheals is still consumed")
	teardown(w)
	await frames(1)


func test_consumed_only_on_finish() -> void:
	var w := make_world([&"bandage"], 50.0)
	var p: Player = w.player
	await frames(2)
	await press_h()
	await frames(60)
	check(p.med_using and count_of(w.inv, &"bandage") == 1, "bandage still in the inventory mid-use")
	check(p.med_progress > 0.3 and p.med_progress < 0.7, "progress is about half after 1 s (%s)" % p.med_progress)
	await frames(70)
	check(count_of(w.inv, &"bandage") == 0, "bandage consumed when the use completes")
	teardown(w)
	await frames(1)


func test_cancel_rules() -> void:
	for how in ["fire", "jump", "damage"]:
		var w := make_world([&"bandage"], 50.0)
		var p: Player = w.player
		await frames(2)
		await press_h()
		await frames(30)
		check(p.med_using, "[%s] using before the cancel" % how)
		match how:
			"fire":
				Input.action_press("fire")
			"jump":
				Input.action_press("jump")
			"damage":
				p.take_damage(5.0)
		await frames(2)
		Input.action_release("fire")
		Input.action_release("jump")
		check(not p.med_using and p.med_progress == 0.0, "[%s] cancels the use" % how)
		check(count_of(w.inv, &"bandage") == 1, "[%s] the item is not consumed" % how)
		await frames(130)
		check(p.hp <= 50.0, "[%s] no heal after a cancel (hp %s)" % [how, p.hp])
		teardown(w)
		await frames(1)


func test_cannot_use() -> void:
	var w := make_world([&"bandage"], 100.0)
	var p: Player = w.player
	await frames(2)
	await press_h()
	check(not p.med_using, "full HP: nothing happens")
	p.hp = 50.0
	root.get_node("/root/Debug").enabled = true
	p.ammo = 1
	Input.action_press("reload")
	await frames(2)
	Input.action_release("reload")
	check(p.reloading, "reload started")
	await press_h()
	check(not p.med_using and p.reloading, "mid-reload: nothing happens")
	teardown(w)
	await frames(1)
	w = make_world([], 50.0)
	p = w.player
	await frames(2)
	await press_h()
	check(not p.med_using, "no meds: nothing happens")
	root.get_node("/root/Debug").enabled = true
	await press_h()
	check(not p.med_using, "debug builds get no free meds")
	teardown(w)
	await frames(1)


func test_slowed() -> void:
	var w := make_world([&"medkit"], 10.0)
	var p: Player = w.player
	await frames(2)
	var base := p.max_run_speed()
	await press_h()
	check(is_equal_approx(p.max_run_speed(), base * 0.5), "run speed is 50% while using a med")
	Input.action_press("fire")
	await frames(2)
	Input.action_release("fire")
	check(not p.med_using, "pulling the trigger ends the use rather than shooting through it")
	check(is_equal_approx(p.max_run_speed(), base), "full speed again once cancelled")
	teardown(w)
	await frames(1)


func test_sounds() -> void:
	var w := make_world([&"bandage"], 50.0)
	var p: Player = w.player
	await frames(2)
	Sfx.sink = []
	await press_h()
	var names: Array = Sfx.sink.map(func(c: Dictionary) -> StringName: return c.name)
	check(names.has(&"med_start"), "start sound plays")
	await frames(130)
	names = Sfx.sink.map(func(c: Dictionary) -> StringName: return c.name)
	check(names.has(&"med_done") and not names.has(&"med_cancel"), "finish sound plays, not cancel")
	Sfx.sink = []
	p.hp = 50.0
	w.inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"bandage")))
	await press_h()
	p.take_damage(1.0)
	names = Sfx.sink.map(func(c: Dictionary) -> StringName: return c.name)
	check(names.has(&"med_cancel"), "cancel sound plays")
	teardown(w)
	await frames(1)


func _keys_of(action: StringName) -> Array:
	return InputMap.action_get_events(action).filter(func(e: InputEvent) -> bool: return e is InputEventKey).map(
		func(e: InputEvent) -> int: return (e as InputEventKey).physical_keycode)


func test_key_bindings() -> void:
	check(_keys_of(&"throw_grenade") == [KEY_Q], "throw_grenade is bound to Q only (G unbound)")
	check(_keys_of(&"use_med") == [KEY_F], "use_med is bound to F only (H unbound)")
	for a in InputMap.get_actions():
		if a == &"throw_grenade" or a == &"use_med" or a == &"flight_assist": # flight_assist is F in the overworld, a different scene (#201)
			continue
		var ks := _keys_of(a)
		check(not ks.has(KEY_Q) and not ks.has(KEY_F), "%s does not use Q or F" % a)
