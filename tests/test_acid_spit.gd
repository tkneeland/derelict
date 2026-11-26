extends SceneTree
## Direct headless AcidSpit tests (#621): constructor defaults, the pure launch_velocity arc maths and the gravity step.
## Run: godot --headless --path . -s tests/test_acid_spit.gd
## AcidSpit is exercised on a bare instance outside the tree (no physics frames needed). Exits 1 on any failure.

const G := 400.0
const SPEED := 200.0
const EPS := 0.01

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	test_defaults()
	test_lands_on_target()
	test_close_target_uses_min_flight()
	test_faster_speed_shortens_flight_to_floor()
	await test_gravity_step()
	print("acid spit tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func _flight_time(from: Vector2, to: Vector2, speed: float) -> float:
	return maxf(absf(to.x - from.x) / speed, AcidSpit.MIN_FLIGHT)


func _land(from: Vector2, v: Vector2, t: float, g: float) -> Vector2:
	return from + v * t + Vector2(0.0, 0.5 * g * t * t)


func test_defaults() -> void:
	var s := AcidSpit.new()
	check(is_equal_approx(s.max_life, 3.0), "default max_life is 3.0")
	check(s.color == AcidSpit.COLOR, "default color is AcidSpit.COLOR")
	check(is_equal_approx(s.gravity, 400.0), "default gravity is 400.0")
	s.free()


func test_lands_on_target() -> void:
	var from := Vector2(100, 100)
	var targets := {
		"right": Vector2(400, 100), "left": Vector2(-200, 120),
		"above": Vector2(300, -80), "below": Vector2(250, 300),
	}
	for name in targets:
		var to: Vector2 = targets[name]
		var v := AcidSpit.launch_velocity(from, to, SPEED, G)
		var t := _flight_time(from, to, SPEED)
		var p := _land(from, v, t, G)
		check(p.distance_to(to) < EPS, "arc lands on target %s (got %s, want %s)" % [name, p, to])


func test_close_target_uses_min_flight() -> void:
	var from := Vector2(0, 0)
	for dx in [0.0, 10.0, -10.0, AcidSpit.MIN_FLIGHT * SPEED * 0.5]:
		var to := Vector2(dx, 50)
		var v := AcidSpit.launch_velocity(from, to, SPEED, G)
		check(is_finite(v.x) and is_finite(v.y), "dx=%s velocity is finite" % dx)
		check(is_equal_approx(v.x, dx / AcidSpit.MIN_FLIGHT), "dx=%s vx == dx / MIN_FLIGHT" % dx)
		check(_land(from, v, AcidSpit.MIN_FLIGHT, G).distance_to(to) < EPS, "dx=%s lands on target at MIN_FLIGHT" % dx)


func test_faster_speed_shortens_flight_to_floor() -> void:
	var from := Vector2.ZERO
	var to := Vector2(400, 0)
	var t_slow := _flight_time(from, to, 200.0)
	var t_fast := _flight_time(from, to, 400.0)
	var t_huge := _flight_time(from, to, 4000.0)
	check(t_fast < t_slow, "faster speed gives shorter flight time")
	check(is_equal_approx(t_huge, AcidSpit.MIN_FLIGHT), "flight time floors at MIN_FLIGHT")
	# launch_velocity agrees: vx = dx / t
	check(is_equal_approx(AcidSpit.launch_velocity(from, to, 200.0, G).x, 400.0 / t_slow), "slow vx matches t")
	check(is_equal_approx(AcidSpit.launch_velocity(from, to, 400.0, G).x, 400.0 / t_fast), "fast vx matches t")
	check(is_equal_approx(AcidSpit.launch_velocity(from, to, 4000.0, G).x, 400.0 / AcidSpit.MIN_FLIGHT), "huge speed vx floors at MIN_FLIGHT")


func test_gravity_step() -> void:
	# Projectile's super() ray-casts via get_world_2d(), so a bare instance needs the (empty) root world: add it to the tree.
	var s := AcidSpit.new()
	root.add_child(s)
	s.global_position = Vector2(5000, 5000) # far from any map geometry
	s.velocity = Vector2(50, -100)
	s._physics_process(0.1)
	check(is_equal_approx(s.velocity.y, -100.0 + s.gravity * 0.1), "_physics_process adds gravity * delta to velocity.y")
	check(is_equal_approx(s.velocity.x, 50.0), "_physics_process leaves velocity.x alone")
	s.free()
