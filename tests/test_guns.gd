extends SceneTree
## Headless gun tests: registry stats, fire modes, weapon slots, per-gun magazines, reload from the inventory.
## Run: godot --headless --path . -s tests/test_guns.gd

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const T := Level.TILE

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	test_registry_stats()
	test_gun_items_exist()
	await test_default_loadout_is_smg()
	await test_semi_auto_fires_once_per_press()
	await test_auto_fires_repeatedly()
	await test_switch_blocks_firing()
	await test_switch_cancels_reload()
	await test_magazines_are_per_gun()
	await test_slot_keys_select()
	await test_reload_consumes_inventory_ammo()
	await test_partial_reload_takes_what_is_left()
	await test_no_reload_without_ammo_outside_debug()
	await test_debug_reserve_is_infinite()
	await test_shot_pitch_per_gun()
	print("gun tests: %d checks, %d failed" % [_checks, _failures])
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


func action_event(action: String) -> InputEventAction:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	return e


## Real Level + one Player on the floor. Returns {root, player, shots}; shots[0] counts shot_fired.
func make_world(loadout: Array = []) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = Vector2(6 * T + 8, 66 * T)
	if not loadout.is_empty():
		player.equip(loadout)
	var shots := [0]
	player.shot_fired.connect(func(_d: Vector2) -> void: shots[0] += 1)
	await frames(2)
	return {"root": root_node, "player": player, "shots": shots}


func teardown(w: Dictionary) -> void:
	Input.action_release("fire")
	Input.action_release("reload")
	root.get_node("/root/Debug").enabled = OS.is_debug_build()
	Sfx.sink = null
	w.root.queue_free()


func all_guns() -> Array:
	return GunRegistry.all()


func gun(id: StringName) -> GunDef:
	return GunRegistry.get_def(id)


func ammo_stack(n: int) -> Inventory:
	var inv := Inventory.new()
	inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"ammo"), n))
	return inv


func test_registry_stats() -> void:
	var p := gun(&"pistol")
	check(not p.auto and p.fire_rate == 6.0 and p.magazine_size == 12 and p.reload_time == 0.9, "pistol: semi, 6/s, 12 rounds, 0.9 s")
	check(p.damage == 18.0 and p.bullet_speed == 900.0 and p.spread_deg == 1.0 and p.shot_pitch == 1.15, "pistol: 18 dmg, 900 speed, 1.0 deg, pitch 1.15")
	var s := gun(&"smg")
	check(s.auto and s.fire_rate == 10.0 and s.magazine_size == 30 and s.reload_time == 1.2, "smg: auto, 10/s, 30 rounds, 1.2 s")
	check(s.damage == 12.0 and s.bullet_speed == 950.0 and s.spread_deg == 1.5 and s.shot_pitch == 1.0, "smg: 12 dmg, 950 speed, 1.5 deg, pitch 1.0")
	var r := gun(&"rifle")
	check(not r.auto and r.fire_rate == 1.4 and r.magazine_size == 5 and r.reload_time == 2.0, "rifle: semi, 1.4/s, 5 rounds, 2.0 s")
	check(r.damage == 55.0 and r.bullet_speed == 1400.0 and r.spread_deg == 0.3 and r.shot_pitch == 0.75, "rifle: 55 dmg, 1400 speed, 0.3 deg, pitch 0.75")
	check(all_guns().map(func(g: GunDef) -> StringName: return g.id) == [&"pistol", &"smg", &"rifle"], "registry lists pistol, smg, rifle in slot order")


func test_gun_items_exist() -> void:
	var smg := ItemRegistry.get_def(&"smg")
	check(smg != null and smg.size == Vector2i(1, 2) and smg.weight == 2.0, "smg item is 1x2, 2.0 kg")
	check(ItemRegistry.get_def(&"pistol") != null and ItemRegistry.get_def(&"rifle").size == Vector2i(1, 4), "pistol and 1x4 rifle items exist")


func test_default_loadout_is_smg() -> void:
	var w := await make_world()
	var p: Player = w.player
	check(p.guns.size() == 1 and p.gun.id == &"smg" and p.ammo == 30, "no loadout given: the SMG alone, full magazine")
	teardown(w)
	await frames(1)


func test_semi_auto_fires_once_per_press() -> void:
	var w := await make_world([gun(&"pistol")])
	var p: Player = w.player
	Input.action_press("fire")
	await frames(40) # 0.67 s held: an auto gun at 6/s would fire about 4 times
	check(w.shots[0] == 1, "semi-auto fires once for a held press (got %d)" % w.shots[0])
	Input.action_release("fire")
	await frames(2)
	Input.action_press("fire")
	await frames(3)
	check(w.shots[0] == 2, "a second press fires again (got %d)" % w.shots[0])
	check(p.ammo == 10, "two shots left 10 of 12 (got %d)" % p.ammo)
	teardown(w)
	await frames(1)


func test_auto_fires_repeatedly() -> void:
	var w := await make_world([gun(&"smg")])
	Input.action_press("fire")
	await frames(30) # 0.5 s at 10/s
	check(w.shots[0] >= 4 and w.shots[0] <= 6, "auto fires repeatedly while held (got %d)" % w.shots[0])
	teardown(w)
	await frames(1)


func test_switch_blocks_firing() -> void:
	var w := await make_world([gun(&"smg"), gun(&"pistol")])
	var p: Player = w.player
	p.select_slot(1)
	Input.action_press("fire")
	await frames(12) # 0.2 s
	check(w.shots[0] == 0 and p.switching, "no shot during the 0.3 s switch")
	await frames(14) # 0.43 s in
	check(w.shots[0] == 1 and not p.switching, "the gun fires once the switch is done (got %d)" % w.shots[0])
	check(p.gun.id == &"pistol", "slot 2 is now the pistol")
	teardown(w)
	await frames(1)


func test_switch_cancels_reload() -> void:
	var w := await make_world([gun(&"smg"), gun(&"pistol")])
	var p: Player = w.player
	p.inventory = ammo_stack(30)
	p.ammo = 10
	Input.action_press("reload")
	await frames(3)
	Input.action_release("reload")
	check(p.reloading, "fixture: reload started")
	p.select_slot(1)
	check(not p.reloading, "switching cancels the reload")
	await frames(90)
	p.select_slot(0)
	await frames(90)
	check(p.ammo == 10 and p.reserve_ammo() == 30, "the cancelled reload took no ammo and did not finish")
	teardown(w)
	await frames(1)


func test_magazines_are_per_gun() -> void:
	var w := await make_world([gun(&"pistol"), gun(&"smg")])
	var p: Player = w.player
	Input.action_press("fire")
	await frames(3)
	Input.action_release("fire")
	check(p.ammo == 11, "pistol fired one round")
	p.select_slot(1)
	check(p.ammo == 30, "the SMG still has its own full magazine")
	p.ammo = 7
	p.select_slot(0)
	check(p.ammo == 11, "switching back, the pistol still has 11")
	p.select_slot(1)
	check(p.ammo == 7, "and the SMG still has 7")
	teardown(w)
	await frames(1)


func test_slot_keys_select() -> void:
	var w := await make_world(all_guns())
	var p: Player = w.player
	p._unhandled_input(action_event("weapon_3"))
	check(p.gun.id == &"rifle", "key 3 selects the rifle")
	p._unhandled_input(action_event("weapon_2"))
	check(p.gun.id == &"smg", "key 2 selects the SMG")
	p._unhandled_input(action_event("weapon_1"))
	check(p.gun.id == &"pistol", "key 1 selects the pistol")
	var solo := await make_world([gun(&"smg")])
	solo.player._unhandled_input(action_event("weapon_3"))
	check(solo.player.gun.id == &"smg", "an empty slot is ignored")
	teardown(w)
	teardown(solo)
	await frames(1)


func test_reload_consumes_inventory_ammo() -> void:
	var w := await make_world([gun(&"pistol")])
	var p: Player = w.player
	p.inventory = ammo_stack(20)
	p.ammo = 2
	Input.action_press("reload")
	await frames(3)
	Input.action_release("reload")
	await frames(60) # 0.9 s
	check(not p.reloading and p.ammo == 12, "reload refills the magazine (got %d)" % p.ammo)
	check(p.reserve_ammo() == 10, "reload took the 10 missing rounds from the inventory (got %d)" % p.reserve_ammo())
	teardown(w)
	await frames(1)


func test_partial_reload_takes_what_is_left() -> void:
	var w := await make_world([gun(&"pistol")])
	var p: Player = w.player
	p.inventory = ammo_stack(4)
	p.ammo = 2
	Input.action_press("reload")
	await frames(3)
	Input.action_release("reload")
	await frames(60)
	check(p.ammo == 6 and p.reserve_ammo() == 0, "only 4 ammo: 2 + 4 = 6, inventory emptied (got %d, %d)" % [p.ammo, p.reserve_ammo()])
	check(p.inventory.items().is_empty(), "the used-up ammo stack leaves the inventory")
	teardown(w)
	await frames(1)


func test_no_reload_without_ammo_outside_debug() -> void:
	var w := await make_world([gun(&"pistol")])
	var p: Player = w.player
	root.get_node("/root/Debug").enabled = false
	p.inventory = Inventory.new()
	p.ammo = 2
	Input.action_press("reload")
	await frames(3)
	Input.action_release("reload")
	check(not p.reloading, "no reload without ammo when not in debug")
	p.ammo = 1
	Sfx.sink = []
	Input.action_press("fire")
	await frames(2)
	Input.action_release("fire")
	check(p.ammo == 0 and not p.reloading, "firing the last round does not start a reload")
	await frames(12)
	Input.action_press("fire")
	await frames(3)
	var clicks: Array = Sfx.sink.filter(func(c: Dictionary) -> bool: return c.name == &"empty_click")
	check(clicks.size() == 1, "one empty click for the trigger pull (got %d)" % clicks.size())
	teardown(w)
	await frames(1)


func test_debug_reserve_is_infinite() -> void:
	var w := await make_world([gun(&"pistol")])
	var p: Player = w.player
	root.get_node("/root/Debug").enabled = true
	p.inventory = Inventory.new()
	p.ammo = 2
	Input.action_press("reload")
	await frames(3)
	Input.action_release("reload")
	await frames(60)
	check(p.ammo == 12, "debug builds reload from an infinite reserve")
	teardown(w)
	await frames(1)


func test_shot_pitch_per_gun() -> void:
	var w := await make_world(all_guns())
	var p: Player = w.player
	var expected := [1.15, 1.0, 0.75]
	for i in 3:
		p.select_slot(i)
		await frames(22)
		Sfx.sink = []
		Input.action_press("fire")
		await frames(2)
		Input.action_release("fire")
		await frames(1)
		var shots: Array = Sfx.sink.filter(func(c: Dictionary) -> bool: return c.name == &"shot")
		check(shots.size() == 1 and is_equal_approx(shots[0].pitch, expected[i]), "slot %d gunshot pitch %.2f" % [i + 1, expected[i]])
	teardown(w)
	await frames(1)
