extends SceneTree
## Windowed pixel-font capture (#56). Needs a display (not --headless):
##   godot --path . -s tests/capture_font.gd </dev/null > test-results/font-capture/output.txt 2>&1
## 1. Integer scaling: at window sizes 640x360, 1280x720, 1920x1080 and fullscreen, the root window's final
##    transform scales the 640x360 frame by one whole number on both axes. A size the OS does not apply within
##    2 s is reported SKIPPED (the screen may be too small, or fullscreen may be refused); it is not a failure.
## 2. Crispness: white text (Labels at 8 and 16 px, with and without a red outline, and draw_string /
##    draw_string_outline at a fractional origin) on black; every captured pixel is pure black, white or red.
## 3. Screenshots at 2x in the default 1280x720 window: the 640x360 frame upscaled by the measured whole-number
##    scale with nearest filtering (what integer stretch puts on screen), saved to
##    test-results/font-capture/{crisp,stash,hud-bag,raid-result}.png. The proof of no fractional scaling is
##    the measured scale plus the project settings (tests/test_font.gd); an OS screen grab on a Retina display
##    is downsampled and not usable as evidence.
## Saves the profile to a temp path, never the real one. Exits 1 on any failed check.

const OUT := "res://test-results/font-capture"
const TMP_PROFILE := "user://test_font_capture_tmp.json"
const VIEW := Vector2(640, 360)

var _failures := 0
var _checks := 0
var _scale := 2


func _initialize() -> void:
	Profile.save_path = TMP_PROFILE
	Profile.current = Profile.new()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	await process_frame
	await test_every_window_size_scales_by_a_whole_number()
	await test_text_renders_with_no_in_between_colours()
	await capture_stash_screen()
	await capture_hud_bag_toast_damage_number_and_result()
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


## Window scale = window size / 640x360 (the stretch is uniform and integer, so both axes must match). The
## final transform of the root is the stretch transform applied to the 640x360 frame.
func _measure() -> Vector2:
	var win := Vector2(DisplayServer.window_get_size())
	var vp := root.get_visible_rect().size
	print("  window %s, viewport %s, final transform scale %s" % [win, vp, root.get_final_transform().get_scale()])
	check(vp == VIEW, "  the game renders at 640x360 (got %s)" % vp)
	return root.get_final_transform().get_scale()


func _wait_for_size(want: Vector2i) -> bool:
	for i in 120:
		await process_frame
		if DisplayServer.window_get_size() == want:
			for j in 3:
				await process_frame
			return true
	return false


func test_every_window_size_scales_by_a_whole_number() -> void:
	print("screen %s" % DisplayServer.screen_get_size())
	for size: Vector2i in [Vector2i(640, 360), Vector2i(1920, 1080), Vector2i(1280, 720)]:
		DisplayServer.window_set_size(size)
		if not await _wait_for_size(size):
			print("SKIPPED: %s window not applied by the OS within 2 s (got %s)" % [size, DisplayServer.window_get_size()])
			continue
		var s := _measure()
		var k := Vector2(DisplayServer.window_get_size()) / VIEW
		check(k.x == k.y and k.x == floorf(k.x), "%s window is a whole-number %sx of 640x360" % [size, k.x])
		check(s.x == s.y and s.x == floorf(s.x) and s.x >= 1.0, "%s window: final transform scale %s is a whole number" % [size, s])
	# Fullscreen: integer stretch letterboxes to the largest whole-number scale that fits the screen.
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	var applied := false
	for i in 900:
		await process_frame
		if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN and DisplayServer.window_get_size() != Vector2i(1280, 720):
			applied = true
			break
	if applied:
		for j in 10:
			await process_frame
		var s := _measure()
		_scale = int(s.x)
		await _capture_fullscreen_stash()
		check(s.x == s.y and s.x == floorf(s.x) and s.x >= 1.0, "fullscreen %s: final transform scale %s is a whole number" % [DisplayServer.window_get_size(), s])
	else:
		print("SKIPPED: fullscreen not applied by the OS within 15 s")
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	if not await _wait_for_size(Vector2i(1280, 720)):
		check(false, "the window returns to 1280x720 for the 2x captures (got %s)" % DisplayServer.window_get_size())
	var s2 := _measure()
	_scale = int(s2.x)
	check(s2 == Vector2(2, 2), "1280x720 (the default window) scales exactly 2x on both axes (got %s)" % s2)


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
		await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var white := 0
	var stray := {}
	for py in img.get_height():
		for px in img.get_width():
			var key := img.get_pixel(px, py).to_html(false)
			if key == "ffffff":
				white += 1
			elif key != "000000" and key != "ff0000":
				stray[key] = int(stray.get(key, 0)) + 1
	check(white > 2000, "the text drew (%d white pixels)" % white)
	check(stray.is_empty(), "every pixel is pure black, white or red: no antialiased edge (stray colours: %s)" % [stray.keys().slice(0, 8)])
	_save(img, "crisp.png")
	host.free()


## Fullscreen proof (#56 review): the stash screen with the trader tab open, captured while the window is
## fullscreen, upscaled by the measured whole-number scale.
func _capture_fullscreen_stash() -> void:
	var screen: Node = load("res://scenes/stash_screen.tscn").instantiate()
	root.add_child(screen)
	screen.set_trader_open(true)
	for i in 4:
		await RenderingServer.frame_post_draw
	_save(root.get_texture().get_image(), "fullscreen-trader.png")
	screen.free()
	await process_frame


func capture_stash_screen() -> void:
	var screen: Node = load("res://scenes/stash_screen.tscn").instantiate()
	root.add_child(screen)
	for i in 4:
		await RenderingServer.frame_post_draw
	_save(root.get_texture().get_image(), "stash.png")
	screen.set_trader_open(true)
	for i in 4:
		await RenderingServer.frame_post_draw
	_save(root.get_texture().get_image(), "stash-trader.png")
	screen.free()
	await process_frame


func capture_hud_bag_toast_damage_number_and_result() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 3:
		await process_frame
	var looting: Looting = null
	for c in main.get_children():
		if c is Looting:
			looting = c
	check(looting != null and looting.open_bag(), "the Tab bag view opens")
	var hud := main.get_node("HUD")
	hud.sfx_toast.text = "SFX -6 dB"
	hud.sfx_toast.visible = true
	var player: Player = main.get_node("Player")
	Fx.number(main, player.global_position + Vector2(-60, -30), 25, Color(1, 1, 1))
	Fx.number(main, player.global_position + Vector2(-30, -40), 140, Color(1, 0.9, 0.2))
	await process_frame
	paused = true # freeze mobs, the raid timer and the damage numbers for a stable frame
	for i in 3:
		await RenderingServer.frame_post_draw
	_save(root.get_texture().get_image(), "hud-bag.png")
	looting.close_bag()
	var raid: Raid = main.get_node("Raid")
	raid.call("_show_result")
	for i in 3:
		await RenderingServer.frame_post_draw
	_save(root.get_texture().get_image(), "raid-result.png")
	paused = false
	main.free()
	await process_frame


## Saves the 640x360 frame upscaled by the measured whole-number window scale with nearest filtering.
func _save(img: Image, name: String) -> void:
	var big := img.duplicate() as Image
	big.resize(img.get_width() * _scale, img.get_height() * _scale, Image.INTERPOLATE_NEAREST)
	big.save_png(ProjectSettings.globalize_path(OUT.path_join(name)))
	print("saved %s/%s at %dx" % [OUT, name, _scale])
