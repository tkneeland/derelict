class_name NetLoot
extends RefCounted
## Networked loot on the wire (#267, #36 S5; design.md "Networking", "Server loot"). Every lootable thing in a server raid
## (a crate or vault crate, a mob's body, a player's body, a pile) is an entity in the container namespace
## (NetEvent.NS_CONTAINER), named by its LootContainer uid, the same id a RaidIntents OPEN names it by. Encodes and checks:
##   container entry  [uid, kind, position: Vector2, stack count]  (snapshot index 7; kind: LootContainer.Kind; the count,
##                    0..COUNT_MAX, is the visible state: has loot, and how much. Only while in the viewer's sight, N7a)
##   stack entry      [uid, item id: String, count, x, y, rotated]  (cells as two ints: x, y; -1, -1 for a worn piece or
##                    the hand)
##   grid             [width, height, [stack entry, ...]]
##   CONTENTS         [NetEvent.CONTENTS, tick, container uid, true, grid]  (to the peer that opened it, while open and in
##                    reach: on the open and on every change)
##                    [NetEvent.CONTENTS, tick, container uid, false]  (closed, or out of reach: the contents end)
##   OWN              [NetEvent.OWN, tick, bag open, open container uid (0: none), bag grid, pouch grid,
##                    [worn armor stack entry, ...], [held stack entry] or [], [perk per worn piece: String, "" for
##                    none], busy bits (BUSY_MED | BUSY_EQUIP)]  (to its own peer only, on every change). The perks and
##                    busy bits (#267 R1) let the client predict its avatar as the server moves it: a spring perk's
##                    jump, a med's or armor swap's slowdown.
## and builds a client's mirrors (Inventory and ItemStack objects carrying the server's uids) from them. The payloads
## carry no Vector2 except a container entry's position, and no peer id.

const MAX_GRID := 32
const MAX_ID_CHARS := 32
const COUNT_MAX := 255
const MAX_ARMOR := 4
const KIND_MAX := LootContainer.Kind.PILE
const ENTRY_FIELDS := 4
const STACK_FIELDS := 6
## OWN's busy bits: a med in use (Player.med_using), an armor swap in progress (Player.equipping). Both slow the avatar
## (Player.MED_SPEED_MULT).
const BUSY_MED := 1
const BUSY_EQUIP := 2
const BUSY_MAX := BUSY_MED | BUSY_EQUIP
const OWN_FIELDS := 10


## A container's snapshot entry now.
static func container_entry(c: LootContainer) -> Array:
	return [c.uid, int(c.kind), c.global_position, mini(c.inventory.items().size(), COUNT_MAX)]


static func valid_container_entry(e: Variant) -> bool:
	if typeof(e) != TYPE_ARRAY or (e as Array).size() != ENTRY_FIELDS:
		return false
	var a: Array = e
	return typeof(a[0]) == TYPE_INT and int(a[0]) >= 1 and typeof(a[1]) == TYPE_INT and int(a[1]) >= 0 \
		and int(a[1]) <= KIND_MAX and _is_vec(a[2]) and typeof(a[3]) == TYPE_INT and int(a[3]) >= 0 and int(a[3]) <= COUNT_MAX


static func stack_entry(s: ItemStack) -> Array:
	return [s.uid, str(s.def.id), s.count, s.pos.x, s.pos.y, s.rotated]


static func grid_entry(inv: Inventory) -> Array:
	var stacks := []
	for s in inv.items():
		stacks.append(stack_entry(s))
	return [inv.width, inv.height, stacks]


## `inv`'s contents for the peer that opened container `uid`.
static func contents(tick: int, uid: int, inv: Inventory) -> Array:
	return [NetEvent.CONTENTS, tick, uid, true, grid_entry(inv)]


## The contents of container `uid` end for this peer (closed, out of reach, or gone).
static func contents_closed(tick: int, uid: int) -> Array:
	return [NetEvent.CONTENTS, tick, uid, false]


## A peer's own state: its bag (open or not), the container it has open, its bag and pouch, its worn armor (and each
## piece's perk), its hand, and its busy bits (busy_of).
static func own(tick: int, bag_open: bool, open_uid: int, bag: Inventory, pouch: Inventory, armor: ArmorSet,
		hand: ItemStack, busy := 0) -> Array:
	var worn := []
	var perks := []
	if armor != null:
		for s in armor.pieces():
			worn.append(stack_entry(s))
			perks.append(str(s.perk))
	return [NetEvent.OWN, tick, bag_open, open_uid, grid_entry(bag), grid_entry(pouch), worn,
		[stack_entry(hand)] if hand != null else [], perks, busy]


## `p`'s busy bits now: BUSY_MED while it uses a med, BUSY_EQUIP while it swaps armor.
static func busy_of(p: Player) -> int:
	return (BUSY_MED if p.med_using else 0) | (BUSY_EQUIP if p.equipping else 0)


## The shape of a CONTENTS event (NetEvent.valid calls this): every field type-checked.
static func valid_contents(a: Array) -> bool:
	if a.size() < 4 or typeof(a[2]) != TYPE_INT or int(a[2]) < 1 or typeof(a[3]) != TYPE_BOOL:
		return false
	if not bool(a[3]):
		return a.size() == 4
	return a.size() == 5 and _valid_grid(a[4])


## The shape of an OWN event (NetEvent.valid calls this).
static func valid_own(a: Array) -> bool:
	if a.size() != OWN_FIELDS or typeof(a[2]) != TYPE_BOOL or typeof(a[3]) != TYPE_INT or int(a[3]) < 0:
		return false
	if not _valid_grid(a[4]) or not _valid_grid(a[5]) or typeof(a[6]) != TYPE_ARRAY or typeof(a[7]) != TYPE_ARRAY:
		return false
	if (a[6] as Array).size() > MAX_ARMOR or (a[7] as Array).size() > 1:
		return false
	for e: Variant in (a[6] as Array) + (a[7] as Array):
		if not _valid_stack(e):
			return false
	if typeof(a[8]) != TYPE_ARRAY or (a[8] as Array).size() != (a[6] as Array).size():
		return false
	for perk: Variant in a[8]:
		if typeof(perk) != TYPE_STRING or str(perk).length() > MAX_ID_CHARS:
			return false
	return typeof(a[9]) == TYPE_INT and int(a[9]) >= 0 and int(a[9]) <= BUSY_MAX


static func _valid_grid(g: Variant) -> bool:
	if typeof(g) != TYPE_ARRAY or (g as Array).size() != 3:
		return false
	var a: Array = g
	if typeof(a[0]) != TYPE_INT or typeof(a[1]) != TYPE_INT or typeof(a[2]) != TYPE_ARRAY:
		return false
	var w := int(a[0])
	var h := int(a[1])
	if w < 1 or h < 1 or w > MAX_GRID or h > MAX_GRID or (a[2] as Array).size() > w * h:
		return false
	for e: Variant in a[2]:
		if not _valid_stack(e):
			return false
	return true


static func _valid_stack(e: Variant) -> bool:
	if typeof(e) != TYPE_ARRAY or (e as Array).size() != STACK_FIELDS:
		return false
	var a: Array = e
	return typeof(a[0]) == TYPE_INT and int(a[0]) >= 1 and typeof(a[1]) == TYPE_STRING and not str(a[1]).is_empty() \
		and str(a[1]).length() <= MAX_ID_CHARS and typeof(a[2]) == TYPE_INT and int(a[2]) >= 1 \
		and typeof(a[3]) == TYPE_INT and typeof(a[4]) == TYPE_INT and int(a[3]) >= -1 and int(a[4]) >= -1 \
		and int(a[3]) < MAX_GRID and int(a[4]) < MAX_GRID and typeof(a[5]) == TYPE_BOOL


## A loose stack from a well-formed stack entry: the item must exist and the count fit it. Null otherwise.
static func mirror_stack(e: Array) -> ItemStack:
	var def := ItemRegistry.get_def(StringName(str(e[1])))
	if def == null:
		return null
	var s := ItemStack.new(def, int(e[2]))
	if not s.is_valid():
		return null
	s.uid = int(e[0])
	return s


## An Inventory mirroring a well-formed grid: every stack placed where the server has it. Null when an item is unknown
## or two stacks overlap or leave the grid (a malformed payload).
static func mirror_grid(g: Array) -> Inventory:
	var inv := Inventory.new(int(g[0]), int(g[1]))
	for e: Array in g[2]:
		var s := mirror_stack(e)
		if s == null or not inv.place(s, Vector2i(int(e[3]), int(e[4])), bool(e[5])):
			return null
	return inv


## A client's own-state mirror from a well-formed OWN event: {bag_open, open, bag, pouch, armor (Array of ItemStack),
## hand (ItemStack or null)}; {} when it cannot be mirrored (an unknown item, an overlap, or one uid twice).
static func mirror_own(ev: Array) -> Dictionary:
	var bag := mirror_grid(ev[4])
	var pouch := mirror_grid(ev[5])
	if bag == null or pouch == null:
		return {}
	var armor: Array = []
	for i in (ev[6] as Array).size():
		var s := mirror_stack(ev[6][i])
		if s == null:
			return {}
		s.perk = StringName(str(ev[8][i]))
		armor.append(s)
	var hand: ItemStack = null
	if not (ev[7] as Array).is_empty():
		hand = mirror_stack(ev[7][0])
		if hand == null:
			return {}
	var all: Array = []
	all.append_array(bag.items())
	all.append_array(pouch.items())
	all.append_array(armor)
	if hand != null:
		all.append(hand)
	var seen := {}
	for s: ItemStack in all:
		if seen.has(s.uid):
			return {}
		seen[s.uid] = true
	return {"bag_open": bool(ev[2]), "open": int(ev[3]), "bag": bag, "pouch": pouch, "armor": armor, "hand": hand,
		"busy": int(ev[9])}


## The stack uids an OWN or CONTENTS event carries (empty for any other payload).
static func payload_uids(ev: Variant) -> Array:
	var out := []
	if typeof(ev) != TYPE_ARRAY or (ev as Array).size() < 4 or typeof(ev[0]) != TYPE_INT:
		return out
	var grids := []
	var loose := []
	match int(ev[0]):
		NetEvent.CONTENTS:
			if (ev as Array).size() == 5:
				grids.append(ev[4])
		NetEvent.OWN:
			if (ev as Array).size() == 8:
				grids.append_array([ev[4], ev[5]])
				loose = (ev[6] as Array) + (ev[7] as Array)
	for g: Array in grids:
		for e: Array in g[2]:
			out.append(int(e[0]))
	for e: Array in loose:
		out.append(int(e[0]))
	return out


static func _is_vec(x: Variant) -> bool:
	return typeof(x) == TYPE_VECTOR2 and is_finite((x as Vector2).x) and is_finite((x as Vector2).y)
