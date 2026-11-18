extends SceneTree
## Windowed captures of the raid bag and a body's loot panel at 640x360 (#312). Needs a display:
##   godot --path . -s tests/capture_inventory_fit.gd
## Saves test-results/inv312-bag/ and test-results/inv312-body/ screenshot.png (the panel is fully inside the view).

const MAIN_SCENE := preload("res://scenes/main.tscn")

var _failures := 0


func _initialize() -> void:
	await process_frame
	Profile.save_path = "user://capture_inventory_fit_tmp.json"
	Profile.current = Profile.new()
	var main: Node = MAIN_SCENE.instantiate()
	root.add_child(main)
	for i in 20:
		await process_frame
	var looting: Looting = main.get_node("Looting")
	var player: Player = main.get_node("Player")
	var panel: LootPanel = main.find_children("*", "LootPanel", true, false)[0]
	var medkit := ItemRegistry.get_def(&"medkit")
	if medkit != null:
		player.inventory.auto_place(ItemStack.new(medkit, 1))
	looting.open_bag()
	for i in 10:
		await process_frame
	await save("inv312-bag", panel)
	looting.close_bag()
	for i in 5:
		await process_frame
	var body := LootContainer.player_body(player.inventory)
	main.add_child(body)
	body.global_position = player.global_position # Looting closes a container more than CLOSE_RANGE away
	looting.current = body
	looting.opened.emit(body)
	for i in 10:
		await process_frame
	await save("inv312-body", panel)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Profile.save_path))
	print("capture_inventory_fit: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func save(dir_name: String, panel: LootPanel) -> void:
	var box: Rect2 = panel.layout().box
	var dir := ProjectSettings.globalize_path("res://test-results/" + dir_name)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	var ok := img.save_png(dir + "/screenshot.png") == OK and Rect2(0, 0, 640, 360).encloses(box) and panel.visible
	if not ok:
		_failures += 1
	print("%s: box %s saved=%s view=%s" % [dir_name, box, ok, root.get_visible_rect()])
