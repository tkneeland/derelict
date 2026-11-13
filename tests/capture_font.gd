extends SceneTree
## Windowed pixel-font smoke capture (#56). Needs a display (not --headless):
##   godot --path . -s tests/capture_font.gd
## 1. Crispness: white text (Labels at 8 and 16 px, with and without a red outline, and draw_string) on black,
##    rendered at 640x360; every pixel must be exactly black, white or red (no antialiased in-between colour).
## 2. 2x: the default window is 1280x720 = exactly 2x the 640x360 viewport, with integer stretch.
## 3. Screenshots, upscaled 2x with nearest filtering exactly as the window shows them, saved to
##    test-results/font-smoke/{crisp,stash,hud-bag,raid-result}.png.
## Saves the profile to a temp path, never the real one. Exits 1 on any failed check.

const OUT := "res://test-results/font-smoke"
const TMP_PROFILE := "user://test_font_capture_tmp.json"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	Profile.save_path = TMP_PROFILE
	Profile.current = Profile.new()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	await process_frame
	await test_window_is_an_exact_2x()
	await test_text_renders_with_no_in_between_colours()
	await capture_stash_screen()
	await capture_hud_with_bag_toast_and_damage_number()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_PROFILE))
	print("font capture: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		print("FAIL: " + msg)


func test_window_is_an_exact_2x() -> void:
	await process_frame
	var win := DisplayServer.window_get_size()
	var vp := root.get_visible_rect().size
	print("window %s, viewport %s, screen %s" % [win, vp, DisplayServer.screen_get_size()])
	check(vp == Vector2(640, 360), "the game renders at 640x360 (got %s)" % vp)
	check(win == Vector2i(1280, 720), "the window is 1280x720 (got %s)" % win)
	var k := Vector2(win) / vp
	check(k == Vector2(2, 2), "the window scale is exactly 2x on both axes, no fraction (got %s)" % k)


func test_text_renders_with_no_in_between_colours() -> void:
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(host)
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	host.add_child(bg)
	var y := 8
	for size in [8, 16]:
		for outline in [0, 2]:
			var l := Label.new()
			l.text = "PISTOL 12/12  [ammo 60]  HP 87/100  Extract 0:42  The quick brown fox!? %d" % size
			l.position = Vector2(8, y)
			l.add_theme_font_size_override("font_size", size)
			l.add_theme_color_override("font_color", Color.WHITE)
			l.add_theme_color_override("font_outline_color", Color.RED)
			l.add_theme_constant_override("outline_size", outline)
			host.add_child(l)
			y += size + 10
	var drawn := Control.new()
	drawn.position = Vector2(8.5, y + 0.25) # a fractional origin, as centred HUD text gets
	drawn.size = Vector2(600, 40)
	drawn.draw.connect(func() -> void:
		drawn.draw_string(ThemeDB.fallback_font, Vector2(0, 10), "draw_string: EXTRACTING ALPHA  3.2s", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color.WHITE)
		drawn.draw_string_outline(ThemeDB.fallback_font, Vector2(0, 30), "+25 damage 1234567890", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, 3, Color.RED)
		drawn.draw_string(ThemeDB.fallback_font, Vector2(0, 30), "+25 damage 1234567890", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE))
	host.add_child(drawn)
	for i in 4:
		await process_frame
	var img := root.get_texture().get_image()
	var white := 0
	var stray := {}
	for py in img.get_height():
		for px in img.get_width():
			var c := img.get_pixel(px, py)
			var key := c.to_html(false)
			if key == "ffffff":
				white += 1
			elif key != "000000" and key != "ff0000":
				stray[key] = int(stray.get(key, 0)) + 1
	check(white > 2000, "the text drew (%d white pixels)" % white)
	check(stray.is_empty(), "every pixel is pure black, white or red: no antialiased edge (stray colours: %s)" % [stray.keys().slice(0, 8)])
	_save_2x(img, "crisp.png")
	host.free()


func capture_stash_screen() -> void:
	var screen: Node = load("res://scenes/stash_screen.tscn").instantiate()
	root.add_child(screen)
	for i in 4:
		await process_frame
	_save_2x(root.get_texture().get_image(), "stash.png")
	screen.free()
	await process_frame


func capture_hud_with_bag_toast_and_damage_number() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 3:
		await process_frame
	paused = true # freeze mobs and the raid timer for a stable frame
	var looting: Looting = null
	for c in main.get_children():
		if c is Looting:
			looting = c
	check(looting != null and looting.open_bag(), "the Tab bag view opens")
	var hud := main.get_node("HUD")
	hud.sfx_toast.text = "SFX -6 dB"
	hud.sfx_toast.visible = true
	for i in 3:
		await process_frame
	_save_2x(root.get_texture().get_image(), "hud-bag.png")
	looting.close_bag()
	var raid: Raid = main.get_node("Raid")
	raid.call("_show_result")
	for i in 3:
		await process_frame
	_save_2x(root.get_texture().get_image(), "raid-result.png")
	paused = false
	main.free()
	await process_frame


## Saves the 640x360 frame upscaled 2x with nearest filtering: what the 1280x720 window shows.
func _save_2x(img: Image, name: String) -> void:
	var big := img.duplicate() as Image
	big.resize(img.get_width() * 2, img.get_height() * 2, Image.INTERPOLATE_NEAREST)
	big.save_png(ProjectSettings.globalize_path(OUT.path_join(name)))
	print("saved %s/%s" % [OUT, name])
