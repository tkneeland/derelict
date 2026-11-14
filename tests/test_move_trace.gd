extends SceneTree
## Golden per-tick movement trace (#154 D0). Run: godot --headless --path . -s tests/test_move_trace.gd
## Re-record (only on purpose): godot --headless --path . -s tests/test_move_trace.gd -- --record
## Drives ONE offline Player through scripted Input presses on Level.fixed(), one scripted step per physics tick, and
## records tick, phase, position, velocity, crouching, on_ladder, is_on_floor, aim_angle and facing. The golden file
## (tests/data/move_trace_golden.txt) was recorded before the movement/input refactor of player.gd; this test proves the
## refactor changed nothing. Positions and velocities match within POS_TOL, aim_angle within AIM_TOL, the rest exactly.
## Aim: the mouse is moved with Input.warp_mouse() at known ticks (the mouse arg of _step). In headless mode the warp
## does not move the pointer (verified: facing stays -1); get_global_mouse_position() is a fixed point, so aim_angle
## still varies with the player's position and the trace is repeatable.
## Phases (feet coordinates, px; tile = 16): run (104,1056) ground floor; jumpcut (300,1056); buffered (400,1010) falls
## onto the ground floor with jump pressed before landing; dropthrough (2152,1008) on the one-way platform at
## columns 130..138; ladder (1544,1056) foot of the ladder in column 96, climb then ladder jump; crouch (1640,704)
## middle storey, crouch-walk into the 1-tile crouch tunnel (x 1664..1775) and release S inside it, then walk out
## and stand.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const GOLDEN := "res://tests/data/move_trace_golden.txt"
const POS_TOL := 0.05
const AIM_TOL := 0.001

var _level: Level
var _player: Player
var _phase := ""
var _rows: Array = [] # Dictionary per tick
var _held_down: Array[bool] = []
var _held_jump: Array[bool] = []
var _held_now: Array = []
var _checks := 0
var _failed := 0


func _initialize() -> void:
	await process_frame
	InputDevice.current = InputDevice.KBM
	_level = Level.fixed()
	root.add_child(_level)
	_player = PLAYER_SCENE.instantiate()
	_player.level_path = _level.get_path()
	root.add_child(_player)
	await physics_frame
	await _script()
	_release_all()
	var record := "--record" in OS.get_cmdline_user_args()
	_self_checks()
	if _failed > 0:
		print("move trace: %d ticks, %d checks, %d failed" % [_rows.size(), _checks, _failed])
		quit(1)
		return
	if record:
		_write_golden()
		print("move trace: recorded %d ticks to %s" % [_rows.size(), GOLDEN])
		quit(0)
		return
	_compare()
	print("move trace: %d ticks, %d checks, %d failed" % [_rows.size(), _checks, _failed])
	quit(1 if _failed > 0 else 0)


# --- script ------------------------------------------------------------------

func _script() -> void:
	await _place("run", Vector2(104, 1056))
	await _step(40, ["move_right"], Vector2(400, 1000))
	await _step(20, ["move_left"], Vector2(60, 1000))
	await _step(15, [], Vector2(200, 900))

	await _place("jumpcut", Vector2(300, 1056))
	await _step(4, ["jump"], Vector2(300, 900))
	await _step(4, [], Vector2(300, 900))
	await _step(40, ["move_right"], Vector2(500, 1040))

	await _place("buffered", Vector2(400, 1010), 0)
	await _step(8, [], Vector2(450, 1000))
	await _step(3, ["jump"], Vector2(450, 1000))
	await _step(12, ["jump"], Vector2(450, 1000))
	await _step(50, [], Vector2(350, 1000))

	await _place("dropthrough", Vector2(2152, 1008))
	await _step(3, ["move_down"], Vector2(2300, 1000))
	await _step(3, ["move_down", "jump"], Vector2(2300, 1000))
	await _step(2, ["move_down"], Vector2(2300, 1000))
	await _step(40, [], Vector2(2000, 1000))

	await _place("ladder", Vector2(1544, 1056))
	await _step(30, ["move_up"], Vector2(1700, 900))
	await _step(10, ["move_down"], Vector2(1400, 900))
	await _step(5, [], Vector2(1400, 900))
	await _step(3, ["jump"], Vector2(1400, 900))
	await _step(40, [], Vector2(1400, 900))

	await _place("crouch", Vector2(1640, 704))
	await _step(25, ["move_down", "move_right"], Vector2(1900, 690))
	await _step(70, ["move_right"], Vector2(1900, 690))
	await _step(60, ["move_right"], Vector2(1700, 690))
	await _step(20, [], Vector2(1700, 690))


func _place(name: String, pos: Vector2, settle := 8) -> void:
	_phase = name
	_release_all()
	_player.global_position = pos
	_player.velocity = Vector2.ZERO
	if settle > 0:
		await _step(settle, [], null)


## Holds exactly `actions` for `ticks` physics ticks (one record per tick) and optionally warps the mouse first.
func _step(ticks: int, actions: Array, mouse) -> void:
	_release_all()
	for a in actions:
		Input.action_press(a)
	_held_now = actions
	if mouse != null:
		Input.warp_mouse(mouse)
	for i in ticks:
		await physics_frame
		_record()


func _release_all() -> void:
	for a in ["move_left", "move_right", "move_up", "move_down", "jump"]:
		Input.action_release(a)
	_held_now = []


func _record() -> void:
	_rows.append({
		"tick": _rows.size(), "phase": _phase,
		"x": _player.global_position.x, "y": _player.global_position.y,
		"vx": _player.velocity.x, "vy": _player.velocity.y,
		"crouching": _player.crouching, "on_ladder": _player.on_ladder,
		"floor": _player.is_on_floor(), "aim": _player.aim_angle, "facing": _player.facing,
	})
	_held_down.append("move_down" in _held_now)
	_held_jump.append("jump" in _held_now)


# --- golden file -------------------------------------------------------------

func _line(r: Dictionary) -> String:
	return "%d %s %.4f %.4f %.4f %.4f %d %d %d %.5f %d" % [r.tick, r.phase, r.x, r.y, r.vx, r.vy,
		int(r.crouching), int(r.on_ladder), int(r.floor), r.aim, int(r.facing)]


func _write_golden() -> void:
	var f := FileAccess.open(GOLDEN, FileAccess.WRITE)
	f.store_line("# tick phase x y vx vy crouching on_ladder floor aim_angle facing")
	for r in _rows:
		f.store_line(_line(r))
	f.close()


func _compare() -> void:
	if not FileAccess.file_exists(GOLDEN):
		_fail("FAIL: golden file %s is missing (record with -- --record)" % GOLDEN)
		return
	var lines: Array = []
	for l in FileAccess.get_file_as_string(GOLDEN).split("\n", false):
		if not l.begins_with("#"):
			lines.append(l)
	_checks += 1
	if lines.size() != _rows.size():
		_fail("FAIL: tick count expected %d got %d" % [lines.size(), _rows.size()])
		return
	var shown := 0
	for i in lines.size():
		var p: PackedStringArray = lines[i].split(" ")
		var r: Dictionary = _rows[i]
		var diffs: Array[String] = []
		if p[1] != r.phase:
			diffs.append("phase expected %s got %s" % [p[1], r.phase])
		for pair in [["x", 2], ["y", 3], ["vx", 4], ["vy", 5]]:
			if absf(float(p[pair[1]]) - r[pair[0]]) > POS_TOL:
				diffs.append("%s expected %s got %.4f" % [pair[0], p[pair[1]], r[pair[0]]])
		if absf(float(p[9]) - r.aim) > AIM_TOL:
			diffs.append("aim_angle expected %s got %.5f" % [p[9], r.aim])
		for pair in [["crouching", 6, int(r.crouching)], ["on_ladder", 7, int(r.on_ladder)],
				["floor", 8, int(r.floor)], ["facing", 10, int(r.facing)]]:
			if int(p[pair[1]]) != pair[2]:
				diffs.append("%s expected %s got %d" % [pair[0], p[pair[1]], pair[2]])
		_checks += 1
		for d in diffs:
			_fail("FAIL: tick %d %s" % [i, d], shown < 10)
			shown += 1


func _fail(msg: String, show := true) -> void:
	_failed += 1
	if show:
		print(msg)


# --- phase self-checks -------------------------------------------------------

## True when the jump key was first held (within this phase, before tick i) on a tick where the player was airborne.
func _first_jump_airborne(i: int) -> bool:
	for j in range(i, -1, -1):
		if _rows[j].phase != "buffered":
			break
		if _held_jump[j] and (j == 0 or not _held_jump[j - 1] or _rows[j - 1].phase != "buffered"):
			return not _rows[j].floor
	return false

func _phase_check(name: String, ok: bool) -> void:
	_checks += 1
	if not ok:
		_failed += 1
		print("FAIL: phase %s not observed" % name)


func _self_checks() -> void:
	var grab := false
	var ladder_jump := false
	var jump_cut := false
	var drop := false
	var crouch_hold := 0
	var buffered := false
	var start_y := {}
	for i in _rows.size():
		var r: Dictionary = _rows[i]
		if not start_y.has(r.phase):
			start_y[r.phase] = r.y
		if r.on_ladder:
			grab = true
		if i > 0:
			var q: Dictionary = _rows[i - 1]
			if q.on_ladder and not r.on_ladder and r.vy < 0.0 and r.phase == "ladder":
				ladder_jump = true
			if r.phase == "jumpcut" and q.vy < -150.0 and r.vy < 0.0 and r.vy / q.vy > 0.3 and r.vy / q.vy < 0.6:
				jump_cut = true
			if r.phase == "dropthrough" and r.y > start_y.dropthrough + 20.0 and not r.floor:
				drop = true
			# Jump pressed while still airborne, executed by the buffer on the landing tick.
			if r.phase == "buffered" and q.floor and r.vy < -150.0 and _first_jump_airborne(i):
				buffered = true
		if r.phase == "crouch" and r.crouching and not _held_down[i] and r.floor:
			crouch_hold += 1
	_phase_check("ladder grab", grab)
	_phase_check("ladder jump", ladder_jump)
	_phase_check("jump cut", jump_cut)
	_phase_check("buffered jump", buffered)
	_phase_check("drop-through", drop)
	_phase_check("crouch under ceiling", crouch_hold >= 5)
	_phase_check("final stand", not _rows.is_empty() and not _rows[-1].crouching)
