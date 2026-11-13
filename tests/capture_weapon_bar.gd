extends SceneTree
## Windowed captures for the weapon bar (#59, V7) and the stash hint (V8). Needs a display:
##   godot --path . -s tests/capture_weapon_bar.gd
## Saves test-results/weapon-bar-screenshot/screenshot.png and test-results/weapon-bar-stash-hint-screenshot/screenshot.png.

const MAIN_SCENE := preload("res://scenes/main.tscn")
const STASH_SCENE := preload("res://scenes/stash_screen.tscn")
const TMP_PROFILE := "user://capture_weapon_bar_profile.json"

var _failures := 0


func _initialize() -> void:
	await process_frame
	await capture_bar()
	await capture_stash()
	print("capture_weapon_bar: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func settle(n: int) -> void:
	for i in n:
		await process_frame


func save(dir_name: String) -> Image:
	var dir := ProjectSettings.globalize_path("res://test-results/" + dir_name)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	check(img.save_png(dir + "/screenshot.png") == OK, "saved test-results/%s/screenshot.png (%dx%d)" % [dir_name, img.get_width(), img.get_height()])
	return img


func capture_bar() -> void:
	var main: Node = MAIN_SCENE.instantiate()
	root.add_child(main)
	await settle(5)
	var player: Player = main.get_node("Player")
	player.equip([GunRegistry.get_def(&"pistol"), GunRegistry.get_def(&"rifle")])
	player.select_slot(1)
	await settle(30)
	var img := save("weapon-bar-screenshot")
	var vp := Vector2(root.get_visible_rect().size)
	var scale := float(img.get_width()) / vp.x
	var amber := border_pixel(img, WeaponBar.cell_rect(1, vp), scale)
	var dim := border_pixel(img, WeaponBar.cell_rect(2, vp), scale)
	check(amber.r > 0.8 and amber.g > 0.6 and amber.b < 0.6, "V7: the current cell's border is amber (%s)" % [amber])
	check(dim.r < amber.r and dim.g < amber.g, "V7: the empty cell's border is dimmer than the current one (%s)" % [dim])
	main.queue_free()
	await settle(2)


## The most amber-ish pixel on a cell's top edge (the 1 px border may land on either side of the rect edge).
func border_pixel(img: Image, r: Rect2, scale: float) -> Color:
	var best := Color.BLACK
	var x := int((r.position.x + 20.0) * scale)
	for dy in range(-1, 2):
		var c := img.get_pixel(x, int(r.position.y * scale) + dy)
		if c.r - c.b > best.r - best.b:
			best = c
	return best


func capture_stash() -> void:
	var old_path := Profile.save_path
	Profile.save_path = TMP_PROFILE
	Profile.current = Profile.new()
	var s: StashScreen = STASH_SCENE.instantiate()
	root.add_child(s)
	await settle(10)
	save("weapon-bar-stash-hint-screenshot")
	s.queue_free()
	await settle(2)
	Profile.current = null
	Profile.save_path = old_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_PROFILE))
