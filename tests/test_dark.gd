extends SceneTree
## Headless dark-raid tests (#61): the dark flag, the flashlight and the mob notice rule.
## Run: godot --headless --path . -s tests/test_dark.gd. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const MOB_SCENE := preload("res://scenes/mob.tscn")
const TILE := 16
const GROUND := 66 # ground storey floor row

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_the_derelict_is_dark()
	await test_dark_level_gets_a_dark_tint_and_emergency_lights()
	await test_a_lit_level_gets_no_tint()
	await test_main_raid_is_dark_with_a_flashlight_and_an_unaffected_hud()
	test_flashlight_key_is_v()
	await test_flashlight_starts_on_and_v_toggles_it_with_a_click()
	await test_flashlight_cone_follows_the_aim()
	test_notice_range_in_the_cone_doubles()
	test_notice_range_out_of_the_cone_is_unchanged()
	test_notice_range_with_the_light_off_drops_to_60_percent()
	await test_a_mob_far_down_the_beam_notices_you()
	await test_a_mob_far_behind_the_beam_does_not()
	await test_with_the_light_off_a_mob_in_normal_range_misses_you()
	await test_solid_tiles_occlude_and_platforms_do_not()
	await test_a_door_occludes_only_while_closed()
	await test_the_vault_door_occludes_while_locked()
	await test_every_raid_light_casts_shadows()
	await test_no_emergency_light_sits_inside_a_wall()
	print("dark tests: %d checks, %d failed" % [_checks, _failures])
	Sfx.sink = null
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


func feet_on(tile_x: int, floor_row: int) -> Vector2:
	return Vector2(tile_x * TILE + 8, floor_row * TILE)


func press(action: StringName) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()


## Real Level + a real Player standing still (physics off, so the test owns aim_angle).
func make_world(player_at: Vector2) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	root_node.add_child(level)
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	root_node.add_child(player)
	root.add_child(root_node)
	player.global_position = player_at
	player.set_physics_process(false)
	return {"root": root_node, "level": level, "player": player}


func spawn_mob(w: Dictionary, feet: Vector2) -> Mob:
	var m: Mob = MOB_SCENE.instantiate()
	w.root.add_child(m)
	m.global_position = feet
	m.target = w.player
	m.patrol_speed = 0.0
	return m


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	Sfx.sink = null
	await frames(1)


func children_of(node: Node, type: Variant) -> Array:
	return node.get_children().filter(func(c: Node) -> bool: return is_instance_of(c, type))


# --- darkness -------------------------------------------------------------------

func test_the_derelict_is_dark() -> void:
	var level := Level.fixed()
	root.add_child(level)
	check(level.dark, "the derelict level is dark")
	check(level.emergency_lights.size() >= 4 and level.emergency_lights.size() <= 6,
		"the derelict has 4 to 6 emergency lights (got %d)" % level.emergency_lights.size())
	var inside := true
	for at in level.emergency_lights:
		inside = inside and level.world_rect().has_point(at)
	check(inside, "every emergency light sits inside the level")
	level.free()
	await process_frame


func test_dark_level_gets_a_dark_tint_and_emergency_lights() -> void:
	var host := Node2D.new()
	var level := Level.fixed()
	host.add_child(level)
	root.add_child(host)
	var tint := Darkness.apply(host, level)
	check(tint != null and tint is CanvasModulate and tint.get_parent() == host, "a dark level adds a CanvasModulate")
	if tint != null:
		check(tint.color.r < 0.2 and tint.color.g < 0.2 and tint.color.b < 0.2, "the tint is dark (%s)" % tint.color)
	var lights := children_of(host, PointLight2D)
	check(lights.size() == level.emergency_lights.size(), "one light per emergency light position (%d)" % lights.size())
	var dim_red := true
	for l: PointLight2D in lights:
		dim_red = dim_red and l.color.r > l.color.g * 2.0 and l.color.r > l.color.b * 2.0 and l.energy <= 1.0
		dim_red = dim_red and level.emergency_lights.has(l.global_position)
	check(not lights.is_empty() and dim_red, "emergency lights are dim red and placed at the level's positions")
	host.free()
	await process_frame


func test_a_lit_level_gets_no_tint() -> void:
	var host := Node2D.new()
	var level := Level.fixed()
	host.add_child(level)
	root.add_child(host)
	level.dark = false
	check(Darkness.apply(host, level) == null, "a lit level gets no darkness")
	check(children_of(host, CanvasModulate).is_empty() and children_of(host, PointLight2D).is_empty(),
		"a lit level adds no tint and no lights")
	host.free()
	await process_frame


func test_main_raid_is_dark_with_a_flashlight_and_an_unaffected_hud() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await frames(3)
	check(children_of(main, CanvasModulate).size() == 1, "the raid has one CanvasModulate")
	var player: Player = main.get_node("Player")
	check(children_of(player, Flashlight).size() == 1, "the raid player carries a flashlight")
	check(main.get_node("HUD") is CanvasLayer, "the HUD is on a CanvasLayer, outside the tint")
	main.queue_free()
	await frames(2)


# --- flashlight -----------------------------------------------------------------

func test_flashlight_key_is_v() -> void:
	var keys := []
	for e in InputMap.action_get_events(&"flashlight"):
		if e is InputEventKey:
			keys.append(e.physical_keycode)
	check(keys == [KEY_V], "the flashlight action is bound to V (got %s)" % [keys])
	var others := []
	for a in InputMap.get_actions():
		if a == &"flashlight" or String(a).begins_with("ui_"):
			continue
		for e in InputMap.action_get_events(a):
			if e is InputEventKey and (e.physical_keycode == KEY_V or e.keycode == KEY_V):
				others.append(a)
	check(others.is_empty(), "no other game action uses V (%s)" % [others])


func test_flashlight_starts_on_and_v_toggles_it_with_a_click() -> void:
	var w := make_world(feet_on(20, GROUND))
	var p: Player = w.player
	var light := Flashlight.new()
	p.add_child(light)
	await process_frame
	check(p.flashlight_on and light.is_lit(), "the flashlight starts on")
	Sfx.sink = []
	press(&"flashlight")
	await process_frame
	check(not p.flashlight_on and not light.is_lit(), "V turns the flashlight off")
	check(Sfx.sink.filter(func(s: Dictionary) -> bool: return s.name == &"flashlight_click").size() == 1, "toggling clicks")
	press(&"flashlight")
	await process_frame
	check(p.flashlight_on and light.is_lit(), "V turns it back on")
	await teardown(w)


func test_flashlight_cone_follows_the_aim() -> void:
	var w := make_world(feet_on(20, GROUND))
	var p: Player = w.player
	var light := Flashlight.new()
	p.add_child(light)
	for a in [0.0, 1.2, -2.5]:
		p.aim_angle = a
		await process_frame
		check(is_equal_approx(angle_difference(light.cone_rotation(), a), 0.0), "the cone points along the aim (%.2f)" % a)
	check(light.cone_origin().is_equal_approx(p.global_position + p.shoulder_local()), "the cone shines from the shoulder")
	await teardown(w)


# --- notice rule ------------------------------------------------------------------

func test_notice_range_in_the_cone_doubles() -> void:
	check(is_equal_approx(Mob.notice_range_for(220.0, true, Vector2.RIGHT, Vector2(100, 0)), 440.0), "dead ahead in the beam: x2")
	var at_30 := Vector2.from_angle(deg_to_rad(30.0)) * 100.0 # inside the 25 deg cone + 10 deg
	check(is_equal_approx(Mob.notice_range_for(220.0, true, Vector2.RIGHT, at_30), 440.0), "30 deg off the beam: x2")


func test_notice_range_out_of_the_cone_is_unchanged() -> void:
	var at_40 := Vector2.from_angle(deg_to_rad(40.0)) * 100.0
	check(is_equal_approx(Mob.notice_range_for(220.0, true, Vector2.RIGHT, at_40), 220.0), "40 deg off the beam: x1")
	check(is_equal_approx(Mob.notice_range_for(220.0, true, Vector2.RIGHT, Vector2(-100, 0)), 220.0), "behind the beam: x1")


func test_notice_range_with_the_light_off_drops_to_60_percent() -> void:
	check(is_equal_approx(Mob.notice_range_for(220.0, false, Vector2.RIGHT, Vector2(100, 0)), 132.0), "light off, ahead: x0.6")
	check(is_equal_approx(Mob.notice_range_for(220.0, false, Vector2.RIGHT, Vector2(-100, 0)), 132.0), "light off, behind: x0.6")


func test_a_mob_far_down_the_beam_notices_you() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	p.aim_angle = 0.0 # east, at the mob
	var m := spawn_mob(w, feet_on(98, GROUND)) # 352 px: past 220, inside 440
	await frames(10)
	check(m.state != Mob.State.PATROL, "a mob 352 px down the lit beam notices you (state %s)" % Mob.State.keys()[m.state])
	await teardown(w)


func test_a_mob_far_behind_the_beam_does_not() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	p.aim_angle = PI # west, away from the mob
	var m := spawn_mob(w, feet_on(98, GROUND))
	await frames(30)
	check(m.state == Mob.State.PATROL, "a mob 352 px behind the beam does not notice you (state %s)" % Mob.State.keys()[m.state])
	await teardown(w)


func test_with_the_light_off_a_mob_in_normal_range_misses_you() -> void:
	var w := make_world(feet_on(76, GROUND))
	var p: Player = w.player
	p.aim_angle = PI
	p.flashlight_on = false
	var m := spawn_mob(w, feet_on(86, GROUND)) # 160 px: inside 220, past 132
	await frames(30)
	check(m.state == Mob.State.PATROL, "with the light off a mob at 160 px misses you (state %s)" % Mob.State.keys()[m.state])
	p.flashlight_on = true
	await frames(10)
	check(m.state != Mob.State.PATROL, "with the light back on (aimed away) it notices you at 160 px")
	await teardown(w)


# --- shadow occluders (#96) -----------------------------------------------------

func occluder_of(door: Door) -> LightOccluder2D:
	var found := children_of(door, LightOccluder2D)
	return found[0] if not found.is_empty() else null


func test_solid_tiles_occlude_and_platforms_do_not() -> void:
	var level := Level.fixed()
	root.add_child(level)
	var ts := level.tile_set
	check(ts.get_occlusion_layers_count() >= 1, "the tileset has an occlusion layer")
	var src := ts.get_source(0) as TileSetAtlasSource
	var solid := src.get_tile_data(Level.T_SOLID, 0).get_occluder(0)
	check(solid != null and solid.polygon.size() == 4, "a solid tile has a 4-point occluder")
	var area := 0.0
	if solid != null:
		var p := solid.polygon
		area = absf((p[1] - p[0]).cross(p[3] - p[0]))
	check(is_equal_approx(area, TILE * TILE), "the solid occluder covers the whole tile (area %s)" % area)
	check(src.get_tile_data(Level.T_PLATFORM, 0).get_occluder(0) == null, "a one-way platform has no occluder")
	check(src.get_tile_data(Level.T_LADDER, 0).get_occluder(0) == null, "a ladder has no occluder")
	check(src.get_tile_data(Level.T_LADDER_TOP, 0).get_occluder(0) == null, "a ladder top has no occluder")
	level.free()
	await frames(1)


func test_a_door_occludes_only_while_closed() -> void:
	var w := make_world(feet_on(40, GROUND))
	var d := Door.new()
	w.root.add_child(d)
	d.global_position = feet_on(30, GROUND)
	var occ := occluder_of(d)
	check(occ != null, "a door has a LightOccluder2D")
	check(occ != null and occ.visible and occ.occluder != null, "a closed door's occluder is on")
	var b := Rect2(occ.occluder.polygon[0], Vector2.ZERO) if occ != null and occ.occluder != null else Rect2()
	if occ != null and occ.occluder != null:
		for pt in occ.occluder.polygon:
			b = b.expand(pt)
	check(is_equal_approx(b.size.x, Door.SIZE.x) and is_equal_approx(b.size.y, Door.SIZE.y), "it is as big as the door (%s)" % b.size)
	check(is_equal_approx(b.end.y, 0.0), "and stands on the door's feet")
	d.open()
	await frames(24)
	check(d.is_open and occ != null and not occ.visible, "an open door's occluder is off")
	d.toggle()
	await frames(24)
	check(not d.is_open and occ != null and occ.visible, "a closed-again door's occluder is back on")
	await teardown(w)


func test_the_vault_door_occludes_while_locked() -> void:
	var w := make_world(feet_on(40, GROUND))
	var v := VaultDoor.new()
	w.root.add_child(v)
	v.global_position = feet_on(30, GROUND)
	var occ := occluder_of(v)
	check(occ != null and occ.visible, "a locked vault door's occluder is on")
	var bag := Inventory.new(10, 6)
	bag.auto_place(ItemStack.new(ItemRegistry.get_def(VaultDoor.KEY_ID)))
	v.interact(w.player, [bag])
	await frames(24)
	check(occ != null and not occ.visible, "an opened vault door's occluder is off")
	await teardown(w)


func test_every_raid_light_casts_shadows() -> void:
	var w := make_world(feet_on(40, GROUND))
	var level: Level = w.level
	var player: Player = w.player
	var tint := Darkness.apply(w.root, level)
	var emergency: Array = tint.get_meta("lights")
	check(not emergency.is_empty() and emergency.all(func(l: PointLight2D) -> bool: return l.shadow_enabled),
		"every emergency light has shadow_enabled (%d)" % emergency.size())
	var fl := Flashlight.new()
	player.add_child(fl)
	var own := children_of(fl, PointLight2D)
	check(own.size() == 3 and own.all(func(l: PointLight2D) -> bool: return l.shadow_enabled),
		"the flashlight cone, feet light and muzzle light have shadow_enabled (%d)" % own.size())
	player.armor = ArmorSet.new()
	var helmet := ItemStack.new(ItemRegistry.get_def(&"helmet"))
	helmet.perk = &"headlamp"
	player.armor.wear(helmet)
	var lamp := Headlamp.attach(player, level)
	check(lamp != null and lamp.shadow_enabled, "the headlamp has shadow_enabled")
	var every: Array = w.root.find_children("*", "Light2D", true, false)
	check(every.size() >= 10 and every.all(func(l: Light2D) -> bool: return l.shadow_enabled),
		"every Light2D in the dark raid casts shadows (%d)" % every.size())
	await teardown(w)


func test_no_emergency_light_sits_inside_a_wall() -> void:
	for lv in [Level.fixed(), Level.new()]:
		root.add_child(lv)
		var bad := 0
		for at in lv.emergency_lights:
			for off in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]: # a light on a tile corner touches 4 cells
				var c: Vector2i = lv.local_to_map(lv.to_local(at + off))
				if lv.get_cell_atlas_coords(c) == Level.T_SOLID:
					bad += 1
					break
		check(bad == 0, "no emergency light starts inside a solid tile (%d of %d)" % [bad, lv.emergency_lights.size()])
		lv.free()
	await frames(1)
