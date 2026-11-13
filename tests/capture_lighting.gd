extends SceneTree
## Windowed before/after captures for lit terrain (#117). Needs a display (lights only render in a real window):
##   godot --path . -s tests/capture_lighting.gd
## Saves test-results/lighting-before/screenshot.png (the #61/#96 values: 0.12 ambient, full-tile occluders on every
## solid cell, 64 px / 0.45 headlamp) and test-results/lighting-after/screenshot.png (LightTuning). Same fixed level,
## same spot: the player stands on the ground storey east of the one-tile wall at column 48, flashlight aimed at it,
## wearing a headlamp. Pixel checks: the lit wall face and floor get brighter, and the second floor tile (past the first
## tile's back edge) stays dark, so occluders still cast.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TILE := 16
const GROUND := 66
const PLAYER_TILE := 52
## The legacy values, for the "before" shot.
const OLD_AMBIENT := Color(0.12, 0.12, 0.16)
const OLD_HEADLAMP_RADIUS := 64.0
const OLD_HEADLAMP_ENERGY := 0.45

var _failures := 0


func _initialize() -> void:
	await process_frame
	var before := await capture(true)
	var after := await capture(false)
	check(after.face > before.face * 1.5, "the lit wall face is brighter after (%.3f -> %.3f)" % [before.face, after.face])
	check(after.floor > before.floor * 1.5, "the floor under the headlamp is brighter after (%.3f -> %.3f)" % [before.floor, after.floor])
	check(after.face > after.ambient * 2.0, "the wall face is visibly lit (%.3f vs ambient %.3f)" % [after.face, after.ambient])
	check(after.deep < after.floor * 0.5, "the second floor tile stays in shadow (%.3f vs lit face %.3f)" % [after.deep, after.floor])
	check(after.ambient > before.ambient, "unlit terrain is lighter after (%.3f -> %.3f)" % [before.ambient, after.ambient])
	print("capture_lighting: %d failed" % _failures)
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


func capture(legacy: bool) -> Dictionary:
	var host := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	host.add_child(level)
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	host.add_child(player)
	root.add_child(host)
	player.global_position = Vector2(PLAYER_TILE * TILE + 8, GROUND * TILE)
	player.set_physics_process(false)
	player.set_process(false) # the mouse would steer the aim
	player.aim_angle = -(PI - 0.7) # west and up (y is down), at the wall above the door gap
	var cam := Camera2D.new()
	host.add_child(cam)
	cam.global_position = player.global_position + Vector2(-48, -40)
	cam.make_current()
	var tint := Darkness.apply(host, level)
	player.add_child(Flashlight.new())
	player.armor = ArmorSet.new()
	var helmet := ItemStack.new(ItemRegistry.get_def(&"helmet"))
	helmet.perk = &"headlamp"
	player.armor.wear(helmet)
	var lamp := Headlamp.attach(player, level)
	if legacy:
		tint.color = OLD_AMBIENT
		for c in level.get_used_cells(): # alternative 0: the full-tile occluder every solid cell had before #117
			if level.get_cell_atlas_coords(c) == Level.T_SOLID:
				level.set_cell(c, 0, Level.T_SOLID, 0)
		lamp.texture_scale = OLD_HEADLAMP_RADIUS / LightTuning.HEADLAMP_RADIUS
		lamp.energy = OLD_HEADLAMP_ENERGY
	await settle(20)
	var name := "lighting-before" if legacy else "lighting-after"
	var dir := ProjectSettings.globalize_path("res://test-results/" + name)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	check(img.save_png(dir + "/screenshot.png") == OK, "saved test-results/%s/screenshot.png (%dx%d)" % [name, img.get_width(), img.get_height()])
	var xf := Transform2D().scaled(Vector2.ONE * img.get_width() / root.get_visible_rect().size.x) * root.canvas_transform
	var out := {
		# the lit east face of the wall the cone hits
		"face": tile_luma(img, xf, Vector2i(48, 62), Rect2i(16 - LightTuning.FACE_DEPTH, 4, LightTuning.FACE_DEPTH, 8)),
		# the lit top face of the floor under the headlamp
		"floor": tile_luma(img, xf, Vector2i(PLAYER_TILE - 1, GROUND), Rect2i(2, 0, 12, LightTuning.FACE_DEPTH)),
		# the second floor tile, past the first tile's occluder: still shadowed
		"deep": tile_luma(img, xf, Vector2i(PLAYER_TILE - 1, GROUND + 1), Rect2i(4, 4, 8, 8)),
		# deep floor far west, out of every light: only the ambient
		"ambient": tile_luma(img, xf, Vector2i(36, GROUND + 1), Rect2i(4, 4, 8, 8)),
	}
	print("%s: %s" % [name, out])
	host.queue_free()
	await settle(3)
	return out


## Mean luminance over `px` (tile-local pixels) of a tile on screen.
func tile_luma(img: Image, xf: Transform2D, cell: Vector2i, px: Rect2i) -> float:
	var sum := 0.0
	var n := 0
	for dy in range(px.position.y, px.end.y):
		for dx in range(px.position.x, px.end.x):
			var p := xf * Vector2(cell.x * TILE + dx, cell.y * TILE + dy)
			var x := int(p.x)
			var y := int(p.y)
			if x < 0 or y < 0 or x >= img.get_width() or y >= img.get_height():
				continue
			sum += img.get_pixel(x, y).get_luminance()
			n += 1
	return sum / n if n > 0 else -1.0
