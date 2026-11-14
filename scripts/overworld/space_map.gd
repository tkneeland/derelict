class_name SpaceMap
extends Node2D
## Overworld slice 1 (#157): a top-down space map with one sector. W thrusts, A/D turn, E docks. The hub opens the
## stash screen (and refuels), a derelict starts a raid; the raid's result screen puts you back beside it.

const STASH_SCENE := "res://scenes/stash_screen.tscn"
const RAID_SCENE := "res://scenes/main.tscn"
const SPACE_SCENE := "res://scenes/space_map.tscn"

signal docked(dock_id: StringName)

var ship: ShipState
var camera: Camera2D
## Scene changes go through this so tests can intercept them; the default switches the real scene.
var scene_changer := Callable()
var _fuel_bar: ProgressBar
var _hint: Label
var _stars := PackedVector2Array()


func _ready() -> void:
	MouseCapture.release()
	ship = ShipState.new()
	ship.name = "ShipState"
	ship.bounds = Rect2(Vector2.ZERO, Sector.SIZE)
	add_child(ship)
	if not ship.load_snapshot():
		var hub := Sector.dock_by_id(&"hub")
		ship.place(hub.position + Sector.UNDOCK_OFFSET, 0.0)
	camera = Camera2D.new()
	add_child(camera)
	camera.position = ship.position
	var rng := RandomNumberGenerator.new()
	rng.seed = 157
	for i in 260:
		_stars.append(Vector2(rng.randf() * Sector.SIZE.x, rng.randf() * Sector.SIZE.y))
	_build_hud()


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var label := Label.new()
	label.text = "FUEL"
	label.position = Vector2(8, 6)
	label.add_theme_font_size_override("font_size", 8)
	layer.add_child(label)
	_fuel_bar = ProgressBar.new()
	_fuel_bar.position = Vector2(34, 8)
	_fuel_bar.size = Vector2(100, 8)
	_fuel_bar.show_percentage = false
	_fuel_bar.max_value = ShipState.MAX_FUEL
	layer.add_child(_fuel_bar)
	_hint = Label.new()
	_hint.position = Vector2(8, 340)
	_hint.add_theme_font_size_override("font_size", 8)
	layer.add_child(_hint)


func _physics_process(delta: float) -> void:
	var thrust := Input.get_action_strength("move_up")
	var turn := Input.get_axis("move_left", "move_right")
	ship.step(delta, thrust, turn)
	camera.position = ship.position
	_fuel_bar.value = ship.fuel
	var d := Sector.nearest_dock(ship.position)
	_hint.text = "" if d == null else "E: dock at %s" % d.title
	if not ship.has_fuel():
		_hint.text = "Out of fuel" + ("" if d == null else "  |  " + _hint.text)
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("interact"):
		get_viewport().set_input_as_handled()
		dock()


## Docks at the dock point in reach; false when none is. Hub: refuel and open the stash. Derelict: start a raid.
func dock() -> bool:
	var d := Sector.nearest_dock(ship.position)
	if d == null:
		return false
	docked.emit(d.id)
	if d.kind == Sector.HUB:
		ship.refuel()
		ship.place(d.position + Sector.UNDOCK_OFFSET, 0.0)
		ship.save_snapshot()
		_go(STASH_SCENE)
	else:
		ship.place(d.position + Sector.UNDOCK_OFFSET, 0.0) # a raid result puts you back beside the derelict
		ship.save_snapshot()
		ShipState.raid_from_space = true
		Profile.get_current().begin_raid()
		_go(RAID_SCENE)
	return true


func _go(path: String) -> void:
	if scene_changer.is_valid():
		scene_changer.call(path)
	else:
		get_tree().change_scene_to_file.call_deferred(path)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, Sector.SIZE), Color(0.02, 0.02, 0.05))
	for s in _stars:
		draw_rect(Rect2(s, Vector2(2, 2)), Color(0.7, 0.75, 0.9, 0.6))
	for d in Sector.docks():
		var col := Color(0.3, 0.8, 1.0) if d.kind == Sector.HUB else Color(0.9, 0.5, 0.3)
		draw_circle(d.position, 20.0 if d.kind == Sector.HUB else 14.0, col)
		draw_arc(d.position, Sector.DOCK_RADIUS, 0.0, TAU, 32, col * Color(1, 1, 1, 0.4))
		draw_string(ThemeDB.fallback_font, d.position + Vector2(-40, -30), d.title, HORIZONTAL_ALIGNMENT_CENTER, 80, 8, col)
	var p := ship.position
	var fwd := Vector2.UP.rotated(ship.heading)
	var side := fwd.orthogonal()
	draw_colored_polygon(PackedVector2Array([p + fwd * 10, p - fwd * 7 + side * 6, p - fwd * 4, p - fwd * 7 - side * 6]), Color(0.9, 0.9, 0.95))
