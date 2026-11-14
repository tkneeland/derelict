extends SceneTree
## Headless bag tests (#57): Tab opens your own inventory (raid grid + secure pouch) in a raid.
## Run: godot --headless --path . -s tests/test_bag.gd. Exits 1 on any failed check.

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const TILE := 16
const GROUND := 66

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	await test_tab_opens_and_closes_the_bag()
	await test_tab_never_leaves_focus_on_a_button()
	await test_esc_closes_the_bag_without_releasing_the_mouse()
	await test_no_firing_while_the_bag_is_open()
	await test_clicking_moves_an_item_between_bag_and_pouch()
	await test_no_pouch_without_a_profile()
	await test_right_click_drops_a_pile_at_the_players_feet()
	await test_e_closes_the_bag_then_opens_a_container()
	Sfx.sink = null
	print("bag tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await physics_frame


func make_world(with_pouch := true) -> Dictionary:
	var root_node := Node2D.new()
	var level := Level.fixed()
	level.name = "Level"
	root_node.add_child(level)
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	player.inventory = Inventory.new(10, 6)
	root_node.add_child(player)
	var looting := Looting.new()
	looting.setup(player)
	if with_pouch:
		looting.pouch = Inventory.secure_pouch(4, 3)
	root_node.add_child(looting)
	var hud := CanvasLayer.new()
	var panel := LootPanel.new()
	panel.setup(looting, player)
	hud.add_child(panel)
	root_node.add_child(hud)
	root.add_child(root_node)
	player.global_position = Vector2(20 * TILE + 8, GROUND * TILE)
	MouseCapture.reset()
	return {"root": root_node, "player": player, "looting": looting, "panel": panel}


func press(action: StringName) -> void:
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	Input.parse_input_event(e)
	Input.flush_buffered_events()
	var up := InputEventAction.new()
	up.action = action
	up.pressed = false
	Input.parse_input_event(up)
	Input.flush_buffered_events()


func click_at(pos: Vector2, button := MOUSE_BUTTON_LEFT, shift := true) -> void: # #179: a plain click now holds a stack; shift-click is the quick-move
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.shift_pressed = shift
		e.pressed = down
		e.position = pos
		e.global_position = pos
		root.push_input(e)


func teardown(w: Dictionary) -> void:
	Input.action_release("fire")
	var r: Node = w.root
	if r.get_parent() != null:
		r.get_parent().remove_child(r)
	r.free()
	MouseCapture.reset()
	paused = false


func test_tab_opens_and_closes_the_bag() -> void:
	var w := make_world()
	var lt: Looting = w.looting
	var panel: LootPanel = w.panel
	await frames(2)
	check(InputMap.has_action("inventory"), "there is an inventory action")
	check(not lt.bag_open and not panel.visible, "the bag starts closed")
	press(&"inventory")
	await frames(1)
	check(lt.bag_open and panel.visible, "Tab opens the bag and shows the panel")
	check(w.player.looting, "an open bag marks the player as busy")
	press(&"inventory")
	await frames(1)
	check(not lt.bag_open and not panel.visible and not w.player.looting, "Tab again closes it")
	await teardown(w)


func test_tab_never_leaves_focus_on_a_button() -> void:
	var w := make_world()
	var lt: Looting = w.looting
	var btn := Button.new()
	w.panel.get_parent().add_child(btn)
	await frames(2)
	btn.grab_focus()
	check(root.gui_get_focus_owner() == btn, "fixture: a button holds focus")
	press(&"inventory")
	await frames(1)
	check(lt.bag_open and root.gui_get_focus_owner() == null, "opening the bag leaves no focus on a button")
	btn.grab_focus()
	press(&"inventory")
	await frames(1)
	check(not lt.bag_open and root.gui_get_focus_owner() == null, "closing the bag leaves no focus on a button")
	await teardown(w)
	# The between-raid screen: Tab must not land on a stash or trader button either.
	Profile.current = Profile.new()
	var s := StashScreen.new()
	root.add_child(s)
	await process_frame
	var buttons := s.find_children("*", "Button", true, false)
	check(not buttons.is_empty() and buttons.all(func(x: Button) -> bool: return x.focus_mode == Control.FOCUS_NONE), "no stash screen button can take keyboard focus")
	s.set_trader_open(true)
	buttons[0].grab_focus()
	s.set_trader_open(false)
	check(root.gui_get_focus_owner() == null, "closing the trader panel leaves no focus behind")
	s.free()
	Profile.current = null


func test_esc_closes_the_bag_without_releasing_the_mouse() -> void:
	var w := make_world()
	var lt: Looting = w.looting
	await frames(2)
	lt.open_bag()
	await frames(1)
	press(&"ui_cancel")
	await frames(1)
	check(not lt.bag_open, "Esc closes the bag")
	check(MouseCapture.captured, "that Esc does not release the mouse")
	press(&"ui_cancel")
	await frames(1)
	check(not MouseCapture.captured, "the next Esc releases the mouse as usual (control)")
	await teardown(w)


func test_no_firing_while_the_bag_is_open() -> void:
	var w := make_world()
	var lt: Looting = w.looting
	var p: Player = w.player
	await frames(2)
	lt.open_bag()
	var before := p.ammo
	Input.action_press("fire")
	await frames(10)
	check(p.ammo == before, "holding fire with the bag open fires nothing")
	Input.action_release("fire")
	lt.close_bag()
	Input.action_press("fire")
	await frames(10)
	check(p.ammo < before, "after closing, fire works again (control)")
	await teardown(w)


func test_clicking_moves_an_item_between_bag_and_pouch() -> void:
	var w := make_world()
	var lt: Looting = w.looting
	var p: Player = w.player
	var panel: LootPanel = w.panel
	var med := ItemStack.new(ItemRegistry.get_def(&"medkit"))
	p.inventory.place(med, Vector2i(2, 1))
	await frames(2)
	lt.open_bag()
	await process_frame
	var g := panel.grids()
	check(g[0] == p.inventory and g[1] == lt.pouch, "the bag panel shows the raid grid and the pouch")
	var origin := panel.get_global_rect().position
	click_at(origin + panel.grid_origin(0) + (Vector2(med.pos) + Vector2(0.5, 0.5)) * LootPanel.CELL)
	await frames(2)
	check(med.owner_inventory == lt.pouch, "clicking the medkit in the bag moves it to the pouch")
	click_at(origin + panel.grid_origin(1) + (Vector2(med.pos) + Vector2(0.5, 0.5)) * LootPanel.CELL)
	await frames(2)
	check(med.owner_inventory == p.inventory, "clicking it in the pouch moves it back to the bag")
	await teardown(w)


func test_no_pouch_without_a_profile() -> void:
	var w := make_world(false)
	var lt: Looting = w.looting
	var panel: LootPanel = w.panel
	var med := ItemStack.new(ItemRegistry.get_def(&"medkit"))
	w.player.inventory.place(med, Vector2i(0, 0))
	await frames(2)
	lt.open_bag()
	await process_frame
	check(panel.grids()[1] == null, "with no profile the pouch section is hidden")
	check(not lt.bag_move(med) and med.owner_inventory == w.player.inventory, "nothing moves to a pouch that is not there")
	await teardown(w)


func test_right_click_drops_a_pile_at_the_players_feet() -> void:
	var w := make_world()
	var lt: Looting = w.looting
	var p: Player = w.player
	var panel: LootPanel = w.panel
	var med := ItemStack.new(ItemRegistry.get_def(&"medkit"))
	p.inventory.place(med, Vector2i(3, 2))
	await frames(2)
	lt.open_bag()
	await process_frame
	click_at(panel.get_global_rect().position + panel.grid_origin(0) + (Vector2(med.pos) + Vector2(0.5, 0.5)) * LootPanel.CELL, MOUSE_BUTTON_RIGHT) # shift + right-click drops (#179)
	await frames(2)
	check(p.inventory.items().is_empty(), "right-click takes the item out of the bag")
	var piles := get_nodes_in_group(LootContainer.GROUP).filter(func(n: Node) -> bool:
		return (n as LootContainer).kind == LootContainer.Kind.PILE and w.root.is_ancestor_of(n))
	check(piles.size() == 1, "and leaves one pile (%d)" % piles.size())
	if piles.size() == 1:
		var pile: LootContainer = piles[0]
		check(pile.global_position.is_equal_approx(p.global_position), "the pile is at the player's feet")
		check(pile.inventory.items().size() == 1 and pile.inventory.items()[0] == med, "the pile holds the dropped item")
		check(pile.is_in_group(FogOfWar.GROUP), "the pile joins the fog")
		check(lt.nearest() == pile, "E can pick the pile back up (nearest container)")
	await teardown(w)


func test_e_closes_the_bag_then_opens_a_container() -> void:
	var w := make_world()
	var lt: Looting = w.looting
	var c := LootContainer.crate(1)
	w.root.add_child(c)
	c.global_position = w.player.global_position + Vector2(8, 0)
	await frames(2)
	lt.open_bag()
	await frames(1)
	press(&"interact")
	await frames(1)
	check(not lt.bag_open and lt.is_open(), "E closes the bag and opens the container in range")
	check(w.player.looting, "the player stays busy while the container is open")
	await teardown(w)
