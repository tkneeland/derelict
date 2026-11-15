class_name SpaceMap
extends Node2D
## Overworld slice 1 (#157): a top-down space map with one sector. W thrusts, A/D turn, E docks. The hub opens the
## stash screen (and refuels), a derelict starts a raid; the raid's result screen puts you back beside it.

const STASH_SCENE := "res://scenes/stash_screen.tscn"
const RAID_SCENE := "res://scenes/main.tscn"
const SPACE_SCENE := "res://scenes/space_map.tscn"

const FUEL_COLOR := Color(0.3, 0.8, 1.0)
const LOW_FUEL_COLOR := Color(0.9, 0.15, 0.15)
## How long the first-undock hint stays up (#203).
const UNDOCK_HINT_SECONDS := 12.0
const UNDOCK_HINT_Y := 120.0

signal docked(dock_id: StringName)

var ship: ShipState
var camera: Camera2D
## Scene changes go through this so tests can intercept them; the default switches the real scene.
var scene_changer := Callable()
var rng := RandomNumberGenerator.new()
var _fuel_bar: ProgressBar
var _fuel_fill := StyleBoxFlat.new()
var _hint: Label
var _credits: Label
var _notice: Label
var _tow_panel: PanelContainer
var _tow_text: Label
var _stars := PackedVector2Array()
var _nav_markers: NavMarkers
var _nav_map: NavMap
var _undock_hint: PanelContainer
var _undock_hint_text: Label
var _undock_hint_left := 0.0
var _undock_hint_active := false


var _ok_button: Button


## The tow panel's Continue button follows the active device (#152).
func _on_device_changed(_device: int) -> void:
	if _ok_button != null:
		_ok_button.text = InputGlyphs.fill("Continue ({interact})")
	if _undock_hint_active and _undock_hint_text != null: # the first-undock hint re-words while it is on screen
		_undock_hint_text.text = undock_hint_text()
		_center_undock_hint()


func _ready() -> void:
	MouseCapture.release()
	ship = ShipState.new()
	ship.name = "ShipState"
	ship.bounds = Rect2(Vector2.ZERO, Sector.SIZE)
	add_child(ship)
	if ShipState.snapshot.is_empty():
		ShipState.snapshot = Profile.get_current().ship # relaunch: the saved ship (#160)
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
	_maybe_show_undock_hint()


## The first-undock hint (#203): shown once after the tutorial, naming the derelicts to fly to, then saved in the profile.
func _maybe_show_undock_hint() -> void:
	var profile := Profile.get_current()
	if not profile.tutorial_done or profile.undock_hint_seen:
		return
	_undock_hint_text.text = undock_hint_text()
	_undock_hint.visible = true
	_center_undock_hint()
	_undock_hint_left = UNDOCK_HINT_SECONDS
	_undock_hint_active = true


## Centred in the band no edge marker can reach (markers hug the edges and stack at most 3 deep inward).
func _center_undock_hint() -> void:
	_undock_hint.position = Vector2(roundf((640.0 - _undock_hint.get_combined_minimum_size().x) * 0.5), UNDOCK_HINT_Y)


## The hint hides while the sector map or the tow screen covers the HUD, and its clock stops with it. It counts as
## seen (and is saved) only after it has been on screen for its full time, so it is never lost unread.
func _tick_undock_hint(delta: float) -> void:
	if not _undock_hint_active:
		return
	_undock_hint.visible = not _nav_map.visible and not _tow_panel.visible
	if not _undock_hint.visible:
		return
	_undock_hint_left -= delta
	if _undock_hint_left <= 0.0:
		_undock_hint.visible = false
		_undock_hint_active = false
		Profile.get_current().mark_undock_hint_seen()


static func undock_hint_text() -> String:
	return "Raids are at the derelicts:\n%s\nFollow the edge arrows. %s: sector map." % [" and ".join(NavInfo.derelict_titles()), InputGlyphs.label(&"sector_map")]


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
	_fuel_bar.show_percentage = false
	_fuel_bar.max_value = ShipState.MAX_FUEL
	_fuel_fill.bg_color = FUEL_COLOR
	_fuel_bar.add_theme_stylebox_override("fill", _fuel_fill)
	var back := StyleBoxFlat.new() # no content margins, so the bar really is 8 px tall
	back.bg_color = Color(0.1, 0.1, 0.15)
	_fuel_bar.add_theme_stylebox_override("background", back)
	layer.add_child(_fuel_bar)
	_fuel_bar.size = Vector2(100, 8) # after the overrides: the default theme's minimum is taller
	_credits = Label.new()
	_credits.position = Vector2(8, 20)
	_credits.add_theme_font_size_override("font_size", 8)
	layer.add_child(_credits)
	_notice = Label.new()
	_notice.position = Vector2(8, 328)
	_notice.add_theme_font_size_override("font_size", 8)
	layer.add_child(_notice)
	_tow_panel = PanelContainer.new()
	_tow_panel.visible = false
	_tow_panel.position = Vector2(120, 120)
	_tow_panel.size = Vector2(400, 90)
	layer.add_child(_tow_panel)
	var box := VBoxContainer.new()
	_tow_panel.add_child(box)
	_tow_text = Label.new()
	_tow_text.add_theme_font_size_override("font_size", 8)
	box.add_child(_tow_text)
	var ok := Button.new()
	_ok_button = ok
	ok.text = InputGlyphs.fill("Continue ({interact})")
	InputDevice.hub.device_changed.connect(_on_device_changed)
	ok.add_theme_font_size_override("font_size", 8)
	ok.pressed.connect(_close_tow_panel)
	box.add_child(ok)
	_hint = Label.new()
	_hint.position = Vector2(8, 340)
	_hint.add_theme_font_size_override("font_size", 8)
	layer.add_child(_hint)
	_nav_markers = NavMarkers.new()
	layer.add_child(_nav_markers)
	_undock_hint = PanelContainer.new()
	_undock_hint.visible = false
	_undock_hint.position = Vector2(120, 44)
	layer.add_child(_undock_hint)
	_undock_hint_text = Label.new()
	_undock_hint_text.add_theme_font_size_override("font_size", 8)
	_undock_hint.add_child(_undock_hint_text)
	_nav_map = NavMap.new() # last: it covers the HUD
	layer.add_child(_nav_map)


func _physics_process(delta: float) -> void:
	if not _tow_panel.visible and not _nav_map.visible: # the tow screen and the sector map hold the ship still
		ship.step(delta, Input.get_action_strength("move_up"), Input.get_axis("move_left", "move_right"))
	_tick_undock_hint(delta)
	camera.position = ship.position
	_refresh_hud()
	queue_redraw()


func _refresh_hud() -> void:
	_fuel_bar.value = ship.fuel
	_fuel_fill.bg_color = LOW_FUEL_COLOR if ship.is_low() else FUEL_COLOR
	_credits.text = "CREDITS %d" % Profile.get_current().credits
	_nav_markers.refresh(ship.position, ship.fuel)
	var d := Sector.nearest_dock(ship.position)
	_hint.text = "" if d == null else InputGlyphs.fill("{interact}: dock at %s") % d.title
	if not ship.has_fuel():
		_hint.text = "Out of fuel: drifting" + ("" if d == null else "  |  " + _hint.text)
		_hint.text += InputGlyphs.fill("  |  Distress beacon: {distress_beacon} (tow %d cr)") % ship.tow_fee(Sector.dock_by_id(&"hub").position)


## Saves the ship (fuel, position, last dock) into the profile and writes it, so quitting in space resumes here.
## Called on a dock, a tow and a window close, never per frame.
func persist() -> void:
	ship.save_snapshot()
	var profile := Profile.get_current()
	profile.ship = ship.to_dict()
	profile.save()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and ship != null:
		persist()


func _unhandled_input(event: InputEvent) -> void:
	if _nav_map.visible: # the sector map (#203) owns the keys: M or Esc closes it, E and B do nothing under it
		if event.is_action_pressed("sector_map") or event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			_nav_map.close()
		elif event.is_action_pressed("interact") or event.is_action_pressed("distress_beacon"):
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("sector_map") and not _tow_panel.visible:
		get_viewport().set_input_as_handled()
		open_sector_map()
		return
	if event.is_action_pressed("interact"):
		get_viewport().set_input_as_handled()
		if _tow_panel.visible:
			_close_tow_panel()
		else:
			dock()
	elif event.is_action_pressed("distress_beacon") and not _tow_panel.visible and beacon():
		get_viewport().set_input_as_handled() # only when it acted: B is also the battery swap in a raid


func open_sector_map() -> void:
	_nav_map.open(ship.position, ship.heading, ship.fuel)
	_tick_undock_hint(0.0) # hides the hint now, not next frame


func _close_tow_panel() -> void:
	_tow_panel.visible = false


## Sends the distress beacon. Only works when the tank is dry (false otherwise). Either a tow ship answers, and you
## pay the fee (what credits you have, if short, so a broke ship is never stranded), or, with PIRATE_CHANCE, pirates
## answer: a stub (the fight is the pirates ticket) that tows you anyway, free. Both drop you at the hub, refuelled.
## `roll` (0..1) forces the dice for tests; negative draws one.
func beacon(roll := -1.0) -> bool:
	if ship.has_fuel():
		return false
	if roll < 0.0:
		roll = rng.randf()
	var hub := Sector.dock_by_id(&"hub")
	var profile := Profile.get_current()
	var msg: String
	if roll < ShipState.PIRATE_CHANCE:
		msg = "Pirates answered!\n(The fight is not built yet.)\nThey tow you to the hub anyway. Tank refilled."
	else:
		var fee := mini(ship.tow_fee(hub.position), profile.credits)
		profile.credits -= fee
		msg = "A tow ship answers.\nFee: %d credits.\nTowed to %s. Tank refilled." % [fee, hub.title]
	ship.refuel()
	ship.place(hub.position + Sector.UNDOCK_OFFSET, 0.0)
	ship.last_dock = hub.id
	persist()
	_tow_text.text = msg
	_tow_panel.visible = true
	return true


## Docks at the dock point in reach; false when none is. Hub: refuel and open the stash. Derelict: start a raid.
func dock() -> bool:
	var d := Sector.nearest_dock(ship.position)
	if d == null:
		return false
	docked.emit(d.id)
	ship.last_dock = d.id
	if d.kind == Sector.HUB:
		buy_fuel()
		ship.place(d.position + Sector.UNDOCK_OFFSET, 0.0)
		persist()
		_go(STASH_SCENE)
	else:
		ship.place(d.position + Sector.UNDOCK_OFFSET, 0.0) # a raid result puts you back beside the derelict
		persist()
		ShipState.raid_from_space = true
		Profile.get_current().begin_raid()
		_go(RAID_SCENE)
	return true


## Buys fuel at the hub, FUEL_PRICE credits per unit, as many units as the credits cover (a partial refuel). False
## when the tank is not full afterwards. The result goes to ShipState.last_notice, since the stash screen replaces
## this scene in the same call and shows it there.
func buy_fuel() -> bool:
	var profile := Profile.get_current()
	var before := ship.fuel
	var need := ship.refuel_cost()
	var cost := ship.buy_refuel(profile.credits)
	profile.credits -= cost
	var msg := ""
	if need == 0:
		msg = "" # already full
	elif cost == 0:
		msg = "No fuel bought: need %d credits" % need
	elif cost < need:
		msg = "Bought %d fuel for %d credits: tank not full" % [roundi(ship.fuel - before), cost]
	else:
		msg = "Refuelled: %d credits" % cost
	_notice.text = msg
	ShipState.last_notice = msg
	return ship.fuel >= ShipState.MAX_FUEL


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
