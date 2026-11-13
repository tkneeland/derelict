class_name Looting
extends Node
## The player's looting session (#5). Simulation side: E (interact) within OPEN_RANGE opens the nearest
## LootContainer (crate or body); transfer() quick-moves a stack between it and the player's inventory
## with the Inventory model; walking more than CLOSE_RANGE away closes it. The LootPanel only presents
## this and forwards clicks; it never decides what moves.

signal opened(container: LootContainer)
signal closed(container: LootContainer)
signal bag_opened
signal bag_closed

const OPEN_RANGE := 24.0
const CLOSE_RANGE := 40.0

var player: Player
## The open container, or null.
var current: LootContainer
## The player's own bag is open (#57): Tab. Shows the raid grid and, with a profile, the secure pouch.
var bag_open := false
## The secure pouch (Profile.current.pouch), or null with no profile (direct main.tscn launch).
var pouch: Inventory


func setup(p_player: Player) -> void:
	player = p_player


## Places a crate at every level.crate_spawns spot, each filled from its own seed (level seed + index).
func spawn_crates(level: Level) -> Array[LootContainer]:
	var out: Array[LootContainer] = []
	for i in level.crate_spawns.size():
		var c := LootContainer.crate(LootTable.seed_for(level.loot_seed, i))
		level.add_child(c)
		c.global_position = level.crate_spawns[i]
		out.append(c)
	return out


## Places the vault's crates (#93) from LootTable.VAULT, seeded after the crates' and bodies' indices.
func spawn_vault_crates(level: Level) -> Array[LootContainer]:
	var out: Array[LootContainer] = []
	for i in level.vault_crate_spawns.size():
		var c := LootContainer.vault_crate(LootTable.seed_for(level.loot_seed, 200 + i))
		level.add_child(c)
		c.global_position = level.vault_crate_spawns[i]
		out.append(c)
	return out


func open_bag() -> bool:
	if bag_open or current != null or player == null or player.hp <= 0.0:
		return false
	bag_open = true
	player.looting = true
	_release_gui_focus()
	Sfx.play(&"loot_open")
	bag_opened.emit()
	return true


func close_bag() -> void:
	if not bag_open:
		return
	bag_open = false
	if player != null:
		player.looting = false
	_release_gui_focus()
	Sfx.play(&"loot_open", 0.0, 0.8)
	bag_closed.emit()


## Tab also moves GUI focus; the bag must never leave it on a button that Space / Enter would press unseen (#100).
func _release_gui_focus() -> void:
	if is_inside_tree():
		get_viewport().gui_release_focus()


## E: closes the bag first, then opens the nearest container in range. With no container in range it toggles the
## nearest door (#45) instead, so a door never steals E from a container. Returns true if a container opened or a
## door toggled.
func interact() -> bool:
	close_bag()
	if nearest() != null:
		return try_open()
	return toggle_door()


## Nearest door within Door.INTERACT_RANGE of the player's feet, or null.
func nearest_door() -> Door:
	if player == null:
		return null
	var best: Door = null
	var best_d := Door.INTERACT_RANGE
	for n in get_tree().get_nodes_in_group(Door.GROUP):
		var d := n as Door
		var dist := d.global_position.distance_to(player.global_position)
		if dist <= best_d:
			best = d
			best_d = dist
	return best


## Toggles the nearest door in range. Returns true if one toggled.
func toggle_door() -> bool:
	if current != null or bag_open or player == null or player.hp <= 0.0:
		return false
	var d := nearest_door()
	if d == null:
		return false
	var v := d as VaultDoor
	if v != null:
		v.interact(player, [player.inventory, pouch]) # the simulation decides; the card is checked here, never by a client
		return true
	d.toggle(player)
	return true


## Click in the bag: a raid-grid stack goes to the pouch, a pouch stack back to the raid grid.
func bag_move(stack: ItemStack) -> bool:
	if not bag_open or stack == null or player == null or player.inventory == null or pouch == null:
		return false
	var src := stack.owner_inventory
	if src == player.inventory:
		return pouch.auto_place(stack)
	if src == pouch:
		return player.inventory.auto_place(stack)
	return false


## Right-click in the bag: the stack leaves the bag or pouch and lies at the player's feet as a PILE container.
func drop(stack: ItemStack) -> LootContainer:
	if not bag_open or stack == null or player == null or player.get_parent() == null:
		return null
	var src := stack.owner_inventory
	if src == null or (src != player.inventory and src != pouch):
		return null
	var pos := stack.pos
	var rot := stack.rotated
	src.remove(stack)
	var pile := LootContainer.pile()
	if not pile.inventory.auto_place(stack):
		src.place(stack, pos, rot)
		pile.free()
		return null
	player.get_parent().add_child(pile)
	pile.global_position = player.global_position
	return pile


func is_open() -> bool:
	return current != null


## Nearest container within OPEN_RANGE of the player's feet, or null.
func nearest() -> LootContainer:
	if player == null:
		return null
	var best: LootContainer = null
	var best_d := OPEN_RANGE
	for n in get_tree().get_nodes_in_group(LootContainer.GROUP):
		var c := n as LootContainer
		var d := c.global_position.distance_to(player.global_position)
		if d <= best_d:
			best = c
			best_d = d
	return best


## Opens the nearest container in range. Returns true if one opened.
func try_open() -> bool:
	if current != null or bag_open or player == null or player.hp <= 0.0:
		return false
	var c := nearest()
	if c == null:
		return false
	current = c
	player.looting = true
	Sfx.play(&"loot_open")
	opened.emit(c)
	return true


func close() -> void:
	if current == null:
		return
	var c := current
	current = null
	if player != null:
		player.looting = false
	Sfx.play(&"loot_open", 0.0, 0.8) # the same lid sound, lower, on close
	closed.emit(c)


## Quick-move: a stack in the open container goes to the player, a stack the player carries goes to the
## container. Returns true when the whole stack moved; on false it stays where it was (merges aside).
func transfer(stack: ItemStack) -> bool:
	if current == null or stack == null or player == null or player.inventory == null:
		return false
	var src := stack.owner_inventory
	if src == current.inventory:
		return player.inventory.auto_place(stack)
	if src == player.inventory:
		return current.inventory.auto_place(stack)
	return false


func _unhandled_input(event: InputEvent) -> void:
	if current == null and event.is_action_pressed("interact") and interact():
		get_viewport().set_input_as_handled()
	elif current == null and not bag_open and event.is_action_pressed("inventory") and open_bag():
		get_viewport().set_input_as_handled()


func _physics_process(_delta: float) -> void:
	if bag_open and player.hp <= 0.0:
		close_bag()
	if current == null:
		return
	if not is_instance_valid(current) or not current.is_inside_tree() or player.hp <= 0.0 \
			or current.global_position.distance_to(player.global_position) > CLOSE_RANGE:
		close()
