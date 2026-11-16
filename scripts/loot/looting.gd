class_name Looting
extends Node
## The player's looting session (#5). Simulation side: E (interact) within OPEN_RANGE opens the nearest
## LootContainer (crate or body); transfer() quick-moves a stack between it and the player's inventory
## with the Inventory model; walking more than CLOSE_RANGE away closes it. The LootPanel only presents
## this and forwards clicks; it never decides what moves.
## Every change a player asks for (open, close, the bag, quick-moves, drops, cursor clicks and drags, doors) is sent as
## a raid intent (#259, RaidIntents): this session builds the intent from what the player pointed at, and
## RaidIntents.apply validates it (reach, ownership, state) before anything changes. The session is the intent's actor.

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
## Raid intents (#259) this session applied and rejected, and why the last one was rejected (RaidIntents reasons).
var intents_applied := 0
var intents_rejected := 0
var last_rejection: StringName = &""
## The pile the last accepted drop intent made (RaidIntents sets it; drop() returns it).
var last_drop: LootContainer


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
	if bag_open or _has_current() or player == null or player.hp <= 0.0:
		return false
	return RaidIntents.apply(self, {"action": RaidIntents.BAG, "open": true})


func close_bag() -> void:
	if not bag_open:
		return
	RaidIntents.apply(self, {"action": RaidIntents.BAG, "open": false})


## Applied by RaidIntents only (a BAG intent).
func _enter_bag() -> void:
	bag_open = true
	player.looting = true
	_release_gui_focus()
	Sfx.play(&"loot_open")
	bag_opened.emit()


## Applied by RaidIntents (a BAG intent) and by the tick, which closes the bag of a dead player.
func _leave_bag() -> void:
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


## Sends a door intent for the nearest door in range: the other way from where it is going (the vault door: open; the
## simulation checks the card). Returns true when there was a door to ask: E is taken even when the door refuses
## (the locked vault door answers with its message, a broken door stays open).
func toggle_door() -> bool:
	if _has_current() or bag_open or player == null or player.hp <= 0.0:
		return false
	var d := nearest_door()
	if d == null:
		return false
	RaidIntents.apply(self, {"action": RaidIntents.DOOR, "door": d.uid, "open": d is VaultDoor or not d.target_open})
	return true


## Click in the bag: a raid-grid stack goes to the pouch, a pouch stack back to the raid grid.
func bag_move(stack: ItemStack) -> bool:
	return stack != null and RaidIntents.apply(self, _item_intent(RaidIntents.BAG_MOVE, stack))


## Right-click in the bag: the stack leaves the bag or pouch and lies at the player's feet as a PILE container.
func drop(stack: ItemStack) -> LootContainer:
	last_drop = null
	if stack == null or not RaidIntents.apply(self, _item_intent(RaidIntents.DROP, stack)):
		return null
	return last_drop


## Ctrl-click in the bag (#180): start wearing an armor piece from the bag or pouch. False when refused.
func wear(stack: ItemStack) -> bool:
	return stack != null and RaidIntents.apply(self, _item_intent(RaidIntents.WEAR, stack))


## The intent for an item action on `stack`, named by its instance id and the grid of ours it is in (&"" when it is in
## none of them: RaidIntents refuses that).
func _item_intent(action: StringName, stack: ItemStack) -> Dictionary:
	return {"action": action, "item": stack.uid, "from": RaidIntents.grid_name(self, stack.owner_inventory)}


# --- the held stack (#179) ---------------------------------------------------
# The stack on the panel's cursor (set by LootPanel). Every gesture that touches a grid goes through here, so the
# simulation decides which grids a click may reach and where a stack that cannot go back ends up.

## The cursor whose held stack lives outside every grid; set by the panel.
var hold: StackCursor


## True when `inv` is a grid the player can reach right now: the raid bag, the pouch (bag open), or the open container.
func grid_reachable(inv: Inventory) -> bool:
	if inv == null or player == null:
		return false
	if inv == player.inventory:
		return true
	if bag_open:
		return inv == pouch
	return current != null and is_instance_valid(current) and current.is_inside_tree() and inv == current.inventory \
			and current.in_reach(player.global_position, player.get_world_2d(), CLOSE_RANGE)


## Left (right = false) or right click on a cell with the cursor; refused on a grid out of reach. `cursor` must be this
## session's hand, the one its owner registered with `register_hand`; any other cursor is refused.
func hold_click(cursor: StackCursor, inv: Inventory, cell: Vector2i, right: bool) -> bool:
	if not _is_hand(cursor) or inv == null:
		return false
	var at := inv.item_at(cell)
	return RaidIntents.apply(self, {"action": RaidIntents.CELL, "grid": RaidIntents.grid_name(self, inv), "cell": cell,
		"right": right, "item": at.uid if at != null else 0, "held": _held_uid()})


## Drag-paint the cursor's stack over `targets` ({inv, cell}); cells in grids out of reach are skipped.
func hold_paint(cursor: StackCursor, targets: Array, one_each: bool) -> bool:
	if not _is_hand(cursor):
		return false
	var cells: Array = []
	for t: Dictionary in targets:
		if grid_reachable(t.inv):
			cells.append([RaidIntents.grid_name(self, t.inv), t.cell])
	if cells.is_empty():
		return false
	return RaidIntents.apply(self, {"action": RaidIntents.PAINT, "targets": cells, "one_each": one_each, "held": _held_uid()})


## The hand is registered once, by whatever owns the cursor (the loot panel's setup), never adopted from a caller.
func register_hand(cursor: StackCursor) -> void:
	hold = cursor


func _is_hand(cursor: StackCursor) -> bool:
	return cursor != null and cursor == hold


func _held_uid() -> int:
	return hold.held.uid if hold != null and hold.held != null else 0


## Ends the hold without losing the stack: its source grid if that is still live, then the raid bag and the pouch,
## else down at the player's feet as a pile (drop_loose). Safe to call at any time; true when the hand is empty.
func release_hold() -> bool:
	if hold == null or not hold.is_holding():
		return true
	return RaidIntents.apply(self, {"action": RaidIntents.RELEASE})


## Applied by RaidIntents only (a RELEASE intent).
func _release_hold() -> bool:
	if hold == null or not hold.is_holding():
		return true
	if hold.origin != null and not _origin_live(hold.origin):
		hold.origin = null # container gone or out of the world: never put the stack back into it
	var fallbacks: Array = []
	if player != null:
		fallbacks.append(player.inventory)
	fallbacks.append(pouch)
	return hold.release_or_drop(fallbacks, drop_loose)


func _origin_live(inv: Inventory) -> bool:
	if player != null and inv == player.inventory or inv == pouch:
		return true
	if not is_inside_tree():
		return false
	for n in get_tree().get_nodes_in_group(LootContainer.GROUP):
		var c := n as LootContainer
		if c != null and is_instance_valid(c) and c.is_inside_tree() and c.inventory == inv:
			return true
	return false


## A loose stack (owned by no grid) lies at the player's feet as a PILE container. False when there is no world to
## put it in or the pile cannot hold it; the stack is untouched then. The pile joins the scene next frame.
func drop_loose(stack: ItemStack) -> bool:
	if stack == null or player == null or player.get_parent() == null:
		return false
	var pile := LootContainer.pile()
	if not pile.inventory.auto_place(stack):
		pile.free()
		return false
	var at := player.global_position
	var parent := player.get_parent()
	var attach := func() -> void: # deferred: the parent may be mid-teardown when a panel leaves the tree
		if is_instance_valid(parent) and parent.is_inside_tree():
			parent.add_child(pile)
			pile.global_position = at
		else:
			pile.free()
	attach.call_deferred()
	return true


## True while a container was opened and not yet closed, even if it has since been freed (a freed Node
## compares equal to null, so `current == null` would miss it, #231).
func _has_current() -> bool:
	return not is_same(current, null)


func is_open() -> bool:
	return _has_current()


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
	if _has_current() or bag_open or player == null or player.hp <= 0.0:
		return false
	var c := nearest()
	if c == null:
		return false
	return RaidIntents.apply(self, {"action": RaidIntents.OPEN, "container": c.uid})


## Applied by RaidIntents only (an OPEN intent).
func _enter_container(c: LootContainer) -> void:
	current = c
	player.looting = true
	Sfx.play(&"loot_open")
	opened.emit(c)


func close() -> void:
	if not _has_current():
		return
	RaidIntents.apply(self, {"action": RaidIntents.CLOSE})


## Applied by RaidIntents (a CLOSE intent) and by the tick, which closes a container that left reach or the world.
func _leave_container() -> void:
	if not _has_current():
		return
	var c: LootContainer = current if is_instance_valid(current) else null # a freed container still closes the panel (#179)
	current = null
	if player != null:
		player.looting = false
	Sfx.play(&"loot_open", 0.0, 0.8) # the same lid sound, lower, on close
	closed.emit(c)


## Quick-move: a stack in the open container goes to the player, a stack the player carries goes to the
## container. Returns true when the whole stack moved; on false it stays where it was (merges aside).
func transfer(stack: ItemStack) -> bool:
	return stack != null and RaidIntents.apply(self, _item_intent(RaidIntents.TRANSFER, stack))


func _unhandled_input(event: InputEvent) -> void:
	if not _has_current() and event.is_action_pressed("interact") and interact():
		get_viewport().set_input_as_handled()
	elif not _has_current() and not bag_open and event.is_action_pressed("inventory") and open_bag():
		get_viewport().set_input_as_handled()


func _physics_process(_delta: float) -> void:
	if bag_open and player.hp <= 0.0:
		_leave_bag() # the simulation closes it, not an intent
	if not _has_current():
		return
	if not is_instance_valid(current) or not current.is_inside_tree() or player.hp <= 0.0 \
			or current.global_position.distance_to(player.global_position) > CLOSE_RANGE:
		_leave_container()
