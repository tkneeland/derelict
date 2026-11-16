extends SceneTree
## Golden per-tick combat trace (#262 W1.1). Run: godot --headless --path . -s tests/test_combat_trace.gd
## Re-record (only on purpose): godot --headless --path . -s tests/test_combat_trace.gd -- --record
## Drives ONE offline Player through scripted Input presses on Level.fixed(), one scripted step per physics tick, and
## records per tick: phase, position, slot, every magazine, shots fired, reload, switch, med, armor-equip and quick-wheel
## state, aim angle, HP, and the spawn point and velocity of every bullet fired that tick. The golden file
## (tests/data/combat_trace_golden.txt) was recorded before the combat input seam refactor of player.gd; this test proves
## the refactor changed nothing. Every line must match the golden exactly.
## Spread is forced to 0 (every gun's spread_deg and the player's air_spread_deg), so bullet directions are exact.
## Weapon keys are sent as input events (Input.parse_input_event), the way a key press reaches Player._unhandled_input.
## The armor equip starts from Player.start_equip, as the bag UI starts it; everything else is a held or tapped action.
## Phases: semi (pistol taps and a held press), auto (key 2, SMG bursts), reload (a reload press), empty (hold until the
## magazine runs dry and reloads itself), switch (key 3 while firing, a reload cancelled by key 1), melee, med_fire and
## med_jump (a Heal tap, then fire or jump cancels), quick_hold (a held Heal opens the wheel), equip_fire (equip started
## with fire held, released, then a new press cancels), equip_up (up cancels), equip_done (a full 2.5 s equip).

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const GOLDEN := "res://tests/data/combat_trace_golden.txt"
const T := Level.TILE
const ACTIONS := ["fire", "reload", "melee", "jump", "move_up", "move_left", "move_right", "use_med"]

var _root: Node2D
var _player: Player
var _inv: Inventory
var _plate: ItemStack
var _phase := ""
var _rows: Array[String] = []
var _shots := 0
var _spawned: Array[String] = [] # bullets spawned since the last record
var _checks := 0
var _failed := 0
# Facts the self-checks look for, gathered while recording.
var _seen := {}


func _initialize() -> void:
	await process_frame
	InputDevice.current = InputDevice.KBM
	root.get_node("/root/Debug").enabled = false # reloads draw on the bag's ammo, not the debug reserve
	_root = Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	_root.add_child(level)
	_player = PLAYER_SCENE.instantiate()
	_player.level_path = NodePath("../Level")
	_root.add_child(_player)
	root.add_child(_root)
	_player.global_position = Vector2(6 * T + 8, 66 * T)
	_player.equip([GunRegistry.get_def(&"pistol"), GunRegistry.get_def(&"smg"), GunRegistry.get_def(&"rifle")])
	for g in _player.guns:
		g.spread_deg = 0.0
	_player.air_spread_deg = 0.0
	_inv = Inventory.new(10, 6)
	_inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"ammo"), 60))
	_inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"ammo"), 60))
	_inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"bandage")))
	_inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"bandage")))
	_plate = ItemStack.new(ItemRegistry.get_def(&"plate"))
	_inv.auto_place(_plate)
	_player.inventory = _inv
	_player.armor = ArmorSet.new()
	_player.hp = 50.0
	_player.shot_fired.connect(func(_d: Vector2) -> void: _shots += 1)
	_root.child_entered_tree.connect(_on_child)
	await physics_frame
	await _script()
	_release_all()
	_self_checks()
	if "--dump" in OS.get_cmdline_user_args():
		for r in _rows:
			print(r)
	var record := "--record" in OS.get_cmdline_user_args()
	if _failed > 0:
		print("combat trace: %d ticks, %d checks, %d failed" % [_rows.size(), _checks, _failed])
		_finish(1)
		return
	if record:
		_write_golden()
		print("combat trace: recorded %d ticks to %s" % [_rows.size(), GOLDEN])
		_finish(0)
		return
	_compare()
	print("combat trace: %d ticks, %d checks, %d failed" % [_rows.size(), _checks, _failed])
	_finish(1 if _failed > 0 else 0)


func _finish(code: int) -> void:
	root.get_node("/root/Debug").enabled = OS.is_debug_build()
	Input.flush_buffered_events()
	quit(code)


# --- script ------------------------------------------------------------------

func _script() -> void:
	_phase = "semi"
	await _step(8, [])
	for i in 2:
		await _step(3, ["fire"])
		await _step(10, [])
	await _step(30, ["fire"]) # held: a semi gun fires once per press
	await _step(10, [])

	_phase = "auto"
	_key("weapon_2")
	await _step(25, [])
	await _step(40, ["fire"])
	await _step(10, [])

	_phase = "reload"
	await _step(2, ["reload"])
	await _step(80, [])

	_phase = "empty"
	await _step(260, ["fire"]) # runs dry; the last shot starts the reload
	await _step(80, [])

	_phase = "switch"
	_key("weapon_3")
	await _step(1, []) # the key event lands on the next tick
	await _step(30, ["fire"]) # the press waits out the switch, then the rifle fires once
	await _step(10, [])
	await _step(2, ["reload"])
	await _step(20, [])
	_key("weapon_1") # mid-reload: the switch cancels it
	await _step(30, [])

	_phase = "melee"
	await _step(1, ["melee"])
	await _step(40, [])

	_phase = "med_fire"
	await _tap("use_med")
	await _step(20, [])
	await _step(2, ["fire"])
	await _step(15, [])

	_phase = "med_jump"
	await _tap("use_med")
	await _step(20, [])
	await _step(2, ["jump"])
	await _step(60, [])

	_phase = "quick_hold"
	await _step(25, ["use_med"]) # held past HOLD_TIME: the wheel opens, the release picks nothing
	await _step(10, [])

	_phase = "equip_fire"
	Input.action_press("fire") # the click that starts the equip is still down
	_seen["equip_fire_start"] = _player.start_equip(_plate)
	await _step(20, ["fire"])
	await _step(10, [])
	await _step(2, ["fire"]) # a new press cancels
	await _step(15, [])

	_phase = "equip_up"
	_seen["equip_up_start"] = _player.start_equip(_plate)
	await _step(20, [])
	await _step(2, ["move_up"])
	await _step(60, [])

	_phase = "equip_done"
	_seen["equip_done_start"] = _player.start_equip(_plate)
	await _step(160, [])


## Holds exactly `actions` for `ticks` physics ticks (one record per tick).
func _step(ticks: int, actions: Array) -> void:
	_release_all()
	for a in actions:
		Input.action_press(a)
	for i in ticks:
		await physics_frame
		_record(actions)


## A quick-key tap, as test_meds presses it: down two ticks, then released (the tap acts on release).
func _tap(action: String) -> void:
	await _step(2, [action])
	await _step(1, [])


## A key press and release sent as input events (weapon keys act in Player._unhandled_input).
func _key(action: String) -> void:
	for pressed in [true, false]:
		var e := InputEventAction.new()
		e.action = action
		e.pressed = pressed
		Input.parse_input_event(e)


func _release_all() -> void:
	for a in ACTIONS:
		Input.action_release(a)


func _on_child(n: Node) -> void:
	var b := n as Projectile
	if b != null and b.shooter == _player:
		_spawned.append("%.4f,%.4f,%.4f,%.4f" % [b.position.x, b.position.y, b.velocity.x, b.velocity.y])


func _record(held: Array) -> void:
	var p := _player
	var line := "%d %s %.4f %.4f %d %d %d %d %d %d %.4f %d %d %.4f %d %.4f %d %.5f %.1f" % [
		_rows.size(), _phase, p.global_position.x, p.global_position.y, p.slot, p.mag(0), p.mag(1), p.mag(2),
		_shots, int(p.reloading), p.reload_progress, int(p.switching), int(p.med_using), p.med_progress,
		int(p.equipping), p.equip_progress, int(p.quick.is_open()), p.aim_angle, p.hp]
	if not _spawned.is_empty():
		line += " | " + " ".join(_spawned)
	_rows.append(line)
	_note(held)
	_spawned.clear()


## Remembers what each phase showed, for the self-checks.
func _note(held: Array) -> void:
	var p := _player
	var key := func(k: String) -> void: _seen[_phase + ":" + k] = true
	if not _spawned.is_empty():
		key.call("shot")
		if "fire" in held:
			_seen[_phase + ":shots_while_held"] = int(_seen.get(_phase + ":shots_while_held", 0)) + _spawned.size()
	if p.reloading:
		key.call("reloading")
	if p.switching:
		key.call("switching")
	if p.med_using:
		key.call("med")
	elif _seen.has(_phase + ":med"):
		key.call("med_ended")
	if p.equipping:
		key.call("equipping")
	elif _seen.has(_phase + ":equipping"):
		key.call("equip_ended")
	if p.quick.is_open():
		key.call("wheel")
	key.call("slot%d" % p.slot)


# --- golden file -------------------------------------------------------------

func _write_golden() -> void:
	var f := FileAccess.open(GOLDEN, FileAccess.WRITE)
	f.store_line("# tick phase x y slot mag0 mag1 mag2 shots reloading reload_progress switching med_using med_progress"
		+ " equipping equip_progress quick_open aim_angle hp [| bullet x,y,vx,vy ...]")
	for r in _rows:
		f.store_line(r)
	f.close()


func _compare() -> void:
	if not FileAccess.file_exists(GOLDEN):
		_fail("FAIL: golden file %s is missing (record with -- --record)" % GOLDEN)
		return
	var lines: Array[String] = []
	for l in FileAccess.get_file_as_string(GOLDEN).split("\n", false):
		var s := l.strip_edges()
		if not s.is_empty() and not s.begins_with("#"):
			lines.append(s)
	_checks += 1
	if lines.size() != _rows.size():
		_fail("FAIL: tick count expected %d got %d" % [lines.size(), _rows.size()])
	var shown := 0
	for i in mini(lines.size(), _rows.size()):
		_checks += 1
		if lines[i] != _rows[i]:
			_fail("FAIL: tick %d expected [%s] got [%s]" % [i, lines[i], _rows[i]], shown < 10)
			shown += 1


func _fail(msg: String, show := true) -> void:
	_failed += 1
	if show:
		print(msg)


# --- self-checks: the script exercised what it claims ------------------------

func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failed += 1
		print("FAIL: %s not observed" % what)


func _self_checks() -> void:
	_check(int(_seen.get("semi:shots_while_held", 0)) == 3, "semi: one shot per press (3 presses)")
	_check(int(_seen.get("auto:shots_while_held", 0)) >= 5, "auto: a held trigger fires repeatedly")
	_check(_seen.has("auto:slot1") and _seen.has("auto:switching"), "weapon switch to slot 2")
	_check(_seen.has("reload:reloading"), "reload press")
	_check(_seen.has("empty:reloading") and _seen.has("empty:shot"), "auto reload after the last round")
	_check(_seen.has("switch:slot2") and int(_seen.get("switch:shots_while_held", 0)) == 1, "rifle fires once after the switch")
	_check(_seen.has("switch:reloading") and _seen.has("switch:slot0"), "reload cancelled by switching to slot 1")
	_check(_seen.has("med_fire:med") and _seen.has("med_fire:med_ended"), "med cancelled by fire")
	_check(_seen.has("med_jump:med") and _seen.has("med_jump:med_ended"), "med cancelled by jump")
	_check(_seen.has("quick_hold:wheel"), "quick-use wheel opened by a hold")
	_check(_seen.get("equip_fire_start", false) and _seen.has("equip_fire:equip_ended"), "equip cancelled by a new fire press")
	_check(_seen.get("equip_up_start", false) and _seen.has("equip_up:equip_ended"), "equip cancelled by up")
	_check(_seen.get("equip_done_start", false) and _player.armor.piece(&"chest") == _plate, "equip completes")
