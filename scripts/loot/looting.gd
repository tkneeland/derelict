class_name Looting
extends Node
## The player's looting session (#5). Simulation side: E (interact) within OPEN_RANGE opens the nearest
## LootContainer (crate or body); transfer() quick-moves a stack between it and the player's inventory
## with the Inventory model; walking more than CLOSE_RANGE away closes it. The LootPanel only presents
## this and forwards clicks; it never decides what moves.

signal opened(container: LootContainer)
signal closed(container: LootContainer)

const OPEN_RANGE := 24.0
const CLOSE_RANGE := 40.0

var player: Player
## The open container, or null.
var current: LootContainer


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
	if current != null or player == null or player.hp <= 0.0:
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
	if current == null and event.is_action_pressed("interact") and try_open():
		get_viewport().set_input_as_handled()


func _physics_process(_delta: float) -> void:
	if current == null:
		return
	if not is_instance_valid(current) or not current.is_inside_tree() or player.hp <= 0.0 \
			or current.global_position.distance_to(player.global_position) > CLOSE_RANGE:
		close()
