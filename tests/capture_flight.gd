extends SceneTree
## Windowed capture of the overworld flight (#201). Needs a display: godot --path . -s tests/capture_flight.gd
## Saves test-results/flight-jets/screenshot.png (W + D held with boost: two flames, the turret aimed up-left),
## flight-assist/screenshot.png (no key, assist braking: the opposing jet's flame) and
## flight-waypoint/screenshot.png + flight-waypoint-map/screenshot.png (a waypoint on the HUD and on the M map).

const SPACE := preload("res://scenes/space_map.tscn")


func _initialize() -> void:
	await process_frame
	Profile.save_path = "user://capture_flight_tmp.json"
	Profile.current = Profile.new()
	Profile.current.tutorial_done = true
	Profile.current.undock_hint_seen = true
	ShipState.snapshot = {}
	var m: SpaceMap = SPACE.instantiate()
	root.add_child(m)
	await process_frame
	m.set_physics_process(false) # frames only draw: the ship is posed by hand below
	var hub := Sector.dock_by_id(&"hub").position
	m.ship.place(hub + Vector2(700, -300), 0.0)
	m.ship.aim_turret(Vector2(-1, -1))
	m.ship.velocity = Vector2(30, -30)
	m.ship.step_jets(1.0 / 60.0, 1.0, 0.0, 0.0, 1.0, true)
	m.ship.tick_turret(0.0, true)
	m._refresh_hud()
	m.camera.position = m.ship.position
	m.queue_redraw()
	for i in 3:
		await process_frame
	_save("flight-jets")
	m.ship.velocity = Vector2(-60, 0)
	m.ship.flight_assist = true
	m.ship.step_jets(1.0 / 60.0, 0.0, 0.0, 0.0, 0.0)
	m._refresh_hud()
	m.queue_redraw()
	await process_frame
	_save("flight-assist")
	m.ship.toggle_waypoint(&"derelict_a")
	m.ship.place(Vector2(2000, 1600), 0.0)
	m.ship.fuel = 80.0
	m.camera.position = m.ship.position
	m._refresh_hud()
	m.queue_redraw()
	for i in 3:
		await process_frame
	_save("flight-waypoint")
	m.open_sector_map()
	for i in 3:
		await process_frame
	_save("flight-waypoint-map")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://capture_flight_tmp.json"))
	quit()


func _save(name: String) -> void:
	var dir := ProjectSettings.globalize_path("res://test-results/" + name)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	print("saved ", name, ": ", img.save_png(dir + "/screenshot.png") == OK)
