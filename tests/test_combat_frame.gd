extends SceneTree
## The combat input seam (#262 W1): Player.step_combat(frame, delta) runs the gun, melee, med and armor-equip cancels,
## weapon slot and flashlight from an input frame, never from the global Input, so a server can drive an avatar's
## combat from a peer's frames (S2). Also: the spread provider (N12) and the per-shot bullet hit mask.
## Run: godot --headless --path . -s tests/test_combat_frame.gd

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const T := Level.TILE
const DT := 1.0 / 60.0

var _failures := 0
var _checks := 0
var _bullets: Array = []


func _initialize() -> void:
	await process_frame
	root.get_node("/root/Debug").enabled = false
	await test_fire_from_frame_ignores_input()
	await test_semi_needs_a_new_press_and_the_cooldown_steps_with_the_frame()
	await test_spread_provider_sets_the_angle()
	await test_hit_mask_per_shot()
	await test_reload_slot_flashlight_and_melee_from_frame()
	await test_med_and_equip_cancels_from_frame()
	print("combat frame tests: %d checks, %d failed" % [_checks, _failures])
	root.get_node("/root/Debug").enabled = OS.is_debug_build()
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


## A Player that never samples Input itself (physics off), with a pistol, a bag (ammo, a bandage, a plate) and armor.
## Returns {root, player, shots, plate}; bullets fired land in _bullets.
func make_world() -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	root_node.add_child(level)
	var p: Player = PLAYER_SCENE.instantiate()
	p.level_path = NodePath("../Level")
	root_node.add_child(p)
	root.add_child(root_node)
	p.set_physics_process(false)
	p.global_position = Vector2(6 * T + 8, 66 * T)
	p.equip([GunRegistry.get_def(&"pistol"), GunRegistry.get_def(&"smg")])
	var inv := Inventory.new(10, 6)
	inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"ammo"), 60))
	inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"bandage")))
	var plate := ItemStack.new(ItemRegistry.get_def(&"plate"))
	inv.auto_place(plate)
	p.inventory = inv
	p.armor = ArmorSet.new()
	var w := {"root": root_node, "player": p, "shots": [0], "plate": plate}
	p.shot_fired.connect(func(_d: Vector2) -> void: w.shots[0] += 1)
	_bullets.clear()
	root_node.child_entered_tree.connect(_on_child)
	await physics_frame
	return w


func teardown(w: Dictionary) -> void:
	for a in ["fire", "reload", "melee", "jump", "move_up"]:
		Input.action_release(a)
	(w.root as Node).queue_free()
	await process_frame


func frame(buttons: int, slot := 0) -> NetInput:
	var f := NetInput.new()
	f.buttons = buttons
	f.slot = slot
	return f


func steps(p: Player, f: NetInput, n: int) -> void:
	for i in n:
		p.step_combat(f, DT)


func test_fire_from_frame_ignores_input() -> void:
	var w := await make_world()
	var p: Player = w.player
	Input.action_press("fire") # the global Input says fire; the frame says nothing
	steps(p, frame(0), 3)
	Input.action_release("fire")
	check(w.shots[0] == 0 and p.ammo == 12, "a held fire on Input does not fire a frame-driven step")
	p.step_combat(frame(NetInput.FIRE_HELD | NetInput.FIRE_PRESSED), DT)
	check(w.shots[0] == 1 and p.ammo == 11, "a fire press in the frame fires one pistol round")
	await teardown(w)


func test_semi_needs_a_new_press_and_the_cooldown_steps_with_the_frame() -> void:
	var w := await make_world()
	var p: Player = w.player
	var press := frame(NetInput.FIRE_HELD | NetInput.FIRE_PRESSED)
	p.step_combat(press, DT)
	steps(p, press.held(), 20)
	check(w.shots[0] == 1, "holding a semi trigger fires once")
	steps(p, frame(0), 1)
	p.step_combat(press, DT) # pressed again before the 1/6 s cooldown has run
	check(w.shots[0] == 2, "a new press after 22 steps (0.37 s) fires again")
	p.step_combat(frame(0), DT)
	p.step_combat(press, DT)
	check(w.shots[0] == 2, "a press 2 steps later waits for the cooldown")
	steps(p, press.held(), 4)
	check(w.shots[0] == 2, "still cooling down after 6 steps (0.1 s)")
	steps(p, press.held(), 6)
	check(w.shots[0] == 3, "the waiting press fires once the 1/6 s cooldown has stepped by")
	await teardown(w)


func test_spread_provider_sets_the_angle() -> void:
	var w := await make_world()
	var p: Player = w.player
	p.aim_angle = 0.0
	p.air_spread_deg = 7.0 # never on the floor: physics is off, so the air spread applies
	var asked: Array = []
	p.spread_provider = func(spread: float) -> float:
		asked.append(spread)
		return 10.0
	p.step_combat(frame(NetInput.FIRE_HELD | NetInput.FIRE_PRESSED), DT)
	check(asked == [7.0], "the provider is asked once with the shot's spread (%s)" % [asked])
	var b: Projectile = _bullets[0] if not _bullets.is_empty() else null
	# 10 degrees below the horizontal at the pistol's 900 px/s: (886.327, 156.283).
	check(b != null and b.velocity.distance_to(Vector2(886.327, 156.283)) < 0.01,
		"the bullet flies at the provider's angle (%s)" % [b.velocity if b != null else null])
	await teardown(w)


func test_hit_mask_per_shot() -> void:
	var w := await make_world()
	var p: Player = w.player
	var shot := frame(NetInput.FIRE_HELD | NetInput.FIRE_PRESSED)
	p.step_combat(shot, DT)
	steps(p, frame(0), 20)
	p.shot_hit_mask = Layers.WORLD | Layers.ENEMY | Layers.PLAYER
	p.step_combat(shot, DT)
	check(_bullets.size() == 2, "two shots")
	if _bullets.size() == 2:
		check(_bullets[0].hit_mask == Layers.WORLD | Layers.ENEMY, "by default a bullet hits the world and enemies")
		check(_bullets[1].hit_mask == Layers.WORLD | Layers.ENEMY | Layers.PLAYER, "a shot takes the mask set for it")
	await teardown(w)


func test_reload_slot_flashlight_and_melee_from_frame() -> void:
	var w := await make_world()
	var p: Player = w.player
	p.ammo = 3
	Input.action_press("reload")
	p.step_combat(frame(0), DT)
	Input.action_release("reload")
	check(not p.reloading, "Input's reload does not reload a frame-driven step")
	p.step_combat(frame(NetInput.RELOAD_PRESSED), DT)
	check(p.reloading, "a reload press in the frame starts the reload")
	steps(p, frame(0), 60) # pistol reload 0.9 s
	check(not p.reloading and p.ammo == 12, "the reload finishes as the frames step 1 s")
	p.step_combat(frame(0, 1), DT)
	check(p.slot == 1 and p.gun.id == &"smg" and p.switching, "the frame's slot selects the SMG")
	var lit := p.flashlight_on
	p.step_combat(frame(NetInput.FLASHLIGHT_PRESSED, 1), DT)
	check(p.flashlight_on != lit, "a flashlight press in the frame toggles the light")
	p.step_combat(frame(NetInput.MELEE_PRESSED, 1), DT)
	check(p.melee_cooldown() > 0.0, "a melee press in the frame starts a swing")
	await teardown(w)


func test_med_and_equip_cancels_from_frame() -> void:
	var w := await make_world()
	var p: Player = w.player
	p.hp = 50.0
	check(p.start_med(), "a med starts")
	steps(p, frame(0), 10)
	check(p.med_using, "neutral frames keep using it")
	p.step_combat(frame(NetInput.JUMP_PRESSED), DT)
	check(not p.med_using, "a jump press in the frame cancels the med")
	check(p.start_med(), "a med starts again")
	p.step_combat(frame(NetInput.FIRE_HELD), DT)
	check(not p.med_using, "fire held in the frame cancels the med")
	steps(p, frame(0), 30)
	check(p.start_equip(w.plate, frame(NetInput.FIRE_HELD)), "an equip starts with fire held in its frame")
	steps(p, frame(NetInput.FIRE_HELD), 10)
	check(p.equipping, "fire held since the start does not cancel")
	p.step_combat(frame(0), DT)
	p.step_combat(frame(NetInput.FIRE_HELD | NetInput.FIRE_PRESSED), DT)
	check(not p.equipping, "a new fire press in the frame cancels the equip")
	check(p.start_equip(w.plate, frame(0)), "an equip starts again")
	p.step_combat(frame(NetInput.UP_PRESSED), DT)
	check(not p.equipping, "an up press in the frame cancels the equip")
	await teardown(w)


func _on_child(n: Node) -> void:
	if n is Projectile:
		_bullets.append(n)
