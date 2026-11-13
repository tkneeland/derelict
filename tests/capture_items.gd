extends SceneTree
## Windowed capture of the stash screen with every item icon (#115). Needs a display:
##   godot --path . -s tests/capture_items.gd
## Saves test-results/items-stash/screenshot.png (plain), items-tooltip/ (hover tooltip) and items-trader/ (sell prices).

const STASH_SCENE := preload("res://scenes/stash_screen.tscn")
const TMP_PROFILE := "user://capture_items_profile.json"

var _failures := 0


func _initialize() -> void:
	await process_frame
	var old_path := Profile.save_path
	Profile.save_path = TMP_PROFILE
	Profile.current = Profile.new()
	var p := Profile.current
	for d: ItemDef in ItemRegistry.all():
		var st := ItemStack.new(d, d.max_stack if d.stackable else 1)
		if d.has_durability():
			st.durability = d.max_durability * 0.6
		p.stash.auto_place(st)
	var s: StashScreen = STASH_SCENE.instantiate()
	root.add_child(s)
	await settle(10)
	save("items-stash")
	var rifle: ItemStack = p.stash.items().filter(func(x: ItemStack) -> bool: return x.def.id == &"rifle")[0]
	s.show_tip(rifle, Vector2(16, 40) + Vector2(rifle.pos) * StashScreen.CELL + Vector2(10, 20))
	await settle(5)
	save("items-tooltip")
	s.hide_tip()
	s.set_trader_open(true)
	await settle(5)
	save("items-trader")
	print("capture_items: %d failed" % _failures)
	s.queue_free()
	Profile.current = null
	Profile.save_path = old_path
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_PROFILE))
	quit(1 if _failures > 0 else 0)


func settle(n: int) -> void:
	for i in n:
		await process_frame


func save(dir_name: String) -> void:
	var dir := ProjectSettings.globalize_path("res://test-results/" + dir_name)
	DirAccess.make_dir_recursive_absolute(dir)
	var img := root.get_texture().get_image()
	if img.save_png(dir + "/screenshot.png") != OK:
		_failures += 1
	print("saved %s (%dx%d)" % [dir, img.get_width(), img.get_height()])
