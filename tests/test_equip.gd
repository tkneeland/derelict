extends SceneTree
## Headless tests for equipping guns mid-raid (#47): Player.sync_guns and Main.raid_guns.
## Run: godot --headless --path . -s tests/test_equip.gd

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const T := Level.TILE

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_pickup_adds_a_slot_in_order()
	await test_mags_are_preserved_and_new_gun_is_full()
	await test_selected_gun_stays_selected()
	await test_removing_gun_in_hand_goes_to_slot_zero()
	await test_reload_cancelled_only_when_gun_in_hand_changes()
	await test_no_guns_means_unarmed_and_hud_reads_no_gun()
	test_raid_guns_follow_the_bag_and_debug_rule()
	print("equip tests: %d checks, %d failed" % [_checks, _failures])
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


func gun(id: StringName) -> GunDef:
	return GunRegistry.get_def(id)


func ids(p: Player) -> Array:
	return p.guns.map(func(g: GunDef) -> StringName: return g.id)


func make_player(loadout: Array) -> Player:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.level_path = NodePath("../Level")
	root_node.add_child(level)
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = Vector2(6 * T + 8, 66 * T)
	player.equip(loadout)
	await frames(2)
	return player


func done(p: Player) -> void:
	root.get_node("/root/Debug").enabled = OS.is_debug_build()
	p.get_parent().queue_free()
	await frames(1)


func test_pickup_adds_a_slot_in_order() -> void:
	var p := await make_player([gun(&"smg")])
	p.sync_guns([gun(&"pistol"), gun(&"smg")])
	check(ids(p) == [&"pistol", &"smg"], "picking up a pistol adds it ahead of the smg (slot order)")
	p.sync_guns([gun(&"pistol"), gun(&"smg"), gun(&"rifle")])
	check(ids(p) == [&"pistol", &"smg", &"rifle"], "pistol, smg, rifle order after a third pickup")
	await done(p)


func test_mags_are_preserved_and_new_gun_is_full() -> void:
	var p := await make_player([gun(&"smg")])
	p.ammo = 7
	p.sync_guns([gun(&"pistol"), gun(&"smg")])
	check(p.guns[1].id == &"smg" and p._mags[1] == 7, "the smg keeps its 7 rounds")
	check(p._mags[0] == 12, "the new pistol starts with a full magazine")
	await done(p)


func test_selected_gun_stays_selected() -> void:
	var p := await make_player([gun(&"smg"), gun(&"rifle")])
	p.select_slot(1)
	p.sync_guns([gun(&"pistol"), gun(&"smg"), gun(&"rifle")])
	check(p.gun.id == &"rifle" and p.slot == 2, "the rifle stays selected after a pistol is picked up")
	await done(p)


func test_removing_gun_in_hand_goes_to_slot_zero() -> void:
	var p := await make_player([gun(&"pistol"), gun(&"smg"), gun(&"rifle")])
	p.select_slot(1)
	p.sync_guns([gun(&"pistol"), gun(&"rifle")])
	check(p.slot == 0 and p.gun.id == &"pistol", "dropping the gun in hand switches to slot 0")
	check(ids(p) == [&"pistol", &"rifle"], "the other guns remain")
	await done(p)


func test_reload_cancelled_only_when_gun_in_hand_changes() -> void:
	var p := await make_player([gun(&"smg")])
	p.reloading = true
	p.reload_progress = 0.5
	p.sync_guns([gun(&"pistol"), gun(&"smg")])
	check(p.reloading, "picking up another gun does not cancel the reload")
	p.sync_guns([gun(&"pistol")])
	check(not p.reloading and p.reload_progress == 0.0, "losing the gun in hand cancels the reload")
	await done(p)


func test_no_guns_means_unarmed_and_hud_reads_no_gun() -> void:
	var p := await make_player([gun(&"smg")])
	p.sync_guns([])
	check(p.guns.is_empty() and p.gun == null, "no guns carried: gun is null")
	var hud = load("res://scripts/hud.gd").new()
	check(hud._gun_text(p) == "NO GUN", "the HUD reads NO GUN")
	hud.free()
	p.sync_guns([gun(&"rifle")])
	check(p.gun.id == &"rifle" and p.ammo == gun(&"rifle").magazine_size, "a gun picked up while unarmed is equipped with a full mag")
	await done(p)


func test_raid_guns_follow_the_bag_and_debug_rule() -> void:
	var inv := Inventory.new()
	root.get_node("/root/Debug").enabled = false
	check(Main.raid_guns(inv).is_empty(), "release build, empty bag: no guns")
	root.get_node("/root/Debug").enabled = true
	check(Main.raid_guns(inv).size() == 3, "debug build, empty bag: all three guns")
	var rifle := ItemStack.new(ItemRegistry.get_def(&"rifle"))
	inv.auto_place(rifle)
	var g := Main.raid_guns(inv)
	check(g.size() == 1 and g[0].id == &"rifle", "debug build with a rifle in the bag: just the rifle")
	root.get_node("/root/Debug").enabled = OS.is_debug_build()
