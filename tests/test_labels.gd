extends SceneTree
## Headless readable-label tests (#181): the vault door's LOCKED text, the power switch's prompt and an extract's name
## are outlined WorldLabels that move onto the untinted world-space layer (Darkness.TOP_GROUP, outside the dark raid's
## CanvasModulate) in a dark raid, stay on the door in a lit level, and still obey the fog (hidden while out of sight).
## Run: godot --headless --path . -s tests/test_labels.gd. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TILE := 16

var _failures := 0


func _initialize() -> void:
	await process_frame
	await test_dark_raid_labels_are_outlined_and_above_the_tint()
	await test_a_lit_level_keeps_the_label_on_the_door()
	await test_a_lit_level_draws_one_power_prompt()
	await test_the_raised_label_still_obeys_the_fog()
	await test_the_extract_name_gets_an_untinted_copy()
	print("label tests: %d failed" % _failures)
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func step() -> void:
	await physics_frame
	await process_frame
	await physics_frame


func feet_on(col: int, row: int) -> Vector2:
	return Vector2(col * TILE + 8, row * TILE)


## Level + player (+ optional dark tint, fog) under a fresh root.
func make_world(dark: bool, with_fog := false, player_at := feet_on(80, 22)) -> Dictionary:
	var host := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	level.dark = dark
	host.add_child(level)
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	player.inventory = Inventory.new(10, 6)
	host.add_child(player)
	root.add_child(host)
	player.global_position = player_at
	var tint := Darkness.apply(host, level)
	var fog: FogOfWar = null
	if with_fog:
		fog = FogOfWar.new()
		fog.setup(level, player, null)
		host.add_child(fog)
	await step()
	return {"root": host, "level": level, "player": player, "tint": tint, "fog": fog}


func teardown(w: Dictionary) -> void:
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	await physics_frame


func test_dark_raid_labels_are_outlined_and_above_the_tint() -> void:
	var w := await make_world(true)
	check(w.tint != null, "the world is a dark raid (a CanvasModulate tint exists)")
	var door := VaultDoor.new()
	w.root.add_child(door)
	door.global_position = feet_on(94, 22)
	await step()
	door.interact(w.player, [])
	var label: WorldLabel = door._label
	check(door.message_visible() and door.message_text() == "LOCKED — captain's ID", "the locked message shows with its text")
	check(label.outline, "the locked label has an outline")
	var layer := label.get_parent()
	check(layer is CanvasLayer and layer.is_in_group(Darkness.TOP_GROUP), "the locked label sits on the untinted world-space layer, above the darkness")
	check(label.is_raised() and not (layer is CanvasModulate), "it is no longer drawn on the tinted world canvas")
	check(label.global_position.is_equal_approx(door.global_position + label.at), "it still sits above the door (%s)" % label.global_position)
	var sw := PowerSwitch.new()
	w.root.add_child(sw)
	sw.global_position = feet_on(80, 22)
	await step()
	sw._on_body(w.player, true)
	check(sw._prompt.is_raised() and sw._prompt.shown and sw._prompt.outline, "the [E] POWER prompt is outlined, shown and above the darkness")
	sw._on_body(w.player, false)
	check(not sw._prompt.shown, "the prompt hides when the player walks away")
	await teardown(w)


func test_a_lit_level_keeps_the_label_on_the_door() -> void:
	var w := await make_world(false)
	check(w.tint == null, "a lit level has no darkness layer")
	var door := VaultDoor.new()
	w.root.add_child(door)
	door.global_position = feet_on(94, 22)
	await step()
	door.interact(w.player, [])
	check(door._label.get_parent() == door and not door._label.is_raised() and door._label.outline, "the label stays an outlined child of the door")
	check(door.message_visible(), "the message still shows")
	await teardown(w)


func test_the_raised_label_still_obeys_the_fog() -> void:
	var w := await make_world(true, true, feet_on(80, 22))
	var door := VaultDoor.new()
	w.root.add_child(door)
	door.global_position = feet_on(94, 22) # behind the cover block from x=80 (tests/test_fog.gd U6)
	await step()
	door.interact(w.player, [])
	await step()
	check(door._label.is_in_group(FogOfWar.GROUP), "the raised label is registered with the fog")
	check(door._label.shown and not door._label.visible, "behind the cover block the label is wanted but hidden by the fog")
	w.player.global_position = feet_on(96, 22)
	await step()
	check(door._label.visible, "in line of sight the label shows")
	w.player.global_position = feet_on(80, 22)
	await step()
	check(not door._label.visible, "and hides again once the door is out of sight")
	await teardown(w)


func test_the_extract_name_gets_an_untinted_copy() -> void:
	var w := await make_world(true, true, feet_on(80, 22))
	var z := ExtractZone.new()
	z.setup("ALPHA", Rect2(feet_on(96, 22) - Vector2(16, 48), Vector2(32, 48)), false)
	w.root.add_child(z)
	await step()
	await step()
	var top: WorldLabel = z._top
	check(top != null and top.is_raised() and top.outline, "the extract name has an outlined copy above the darkness")
	check(top != null and top.text == z.label() and top.shown, "it says what the zone says (%s)" % z.label())
	await teardown(w)


## Lit level: the prompt is drawn once, by its WorldLabel child (no legacy in-place string as well).
func test_a_lit_level_draws_one_power_prompt() -> void:
	var w := await make_world(false)
	var sw := PowerSwitch.new()
	w.root.add_child(sw)
	sw.global_position = feet_on(80, 22)
	await step()
	sw._on_body(w.player, true)
	var shown := 0
	for c in sw.get_children():
		if c is WorldLabel and c.shown and c.text == "[E] POWER":
			shown += 1
	check(shown == 1, "exactly one [E] POWER label is shown in a lit level (%d)" % shown)
	check(not (sw.get_script() as GDScript).source_code.contains("draw_string"), "PowerSwitch draws no prompt text of its own")
	check(not sw._prompt.is_raised(), "and it is not lifted (there is no darkness layer)")
	await teardown(w)
