class_name NetIntent
extends RefCounted
## What a client may ask of its profile (#155, design.md "Server-owned profile"). An intent is a reliable custom packet
## (SceneMultiplayer.send_bytes, never an RPC): INTENT_MAGIC then a JSON object. The server validates every field and
## applies it through the Profile's own methods; nothing else changes a profile, and an unknown type, a stray field or
## a bad value rejects the whole packet. There is deliberately no "set credits" or "add item" intent.
## Raid intents (#267, design.md "Networking" N3a as built) ride the same reliable `send_bytes` channel as their own
## packet type: RAID_MAGIC then one RaidIntents intent (a Dictionary of an action, ids, grid names and cells) encoded with
## var_to_bytes, never with objects, and decoded with bytes_to_var, which never allows objects. At most MAX_RAID_BYTES (a
## PAINT naming RaidIntents.MAX_PAINT cells fits). The server queues the decoded Dictionary; RaidIntents.validate is the
## one check of its fields.

const INTENT_MAGIC := 0x49
const MAX_BYTES := 256
const INVENTORIES := ["stash", "loadout", "pouch"]
const SELL_FROM := ["stash", "pouch"]
const RAID_MAGIC := 0x4C
const MAX_RAID_BYTES := 8192


static func sell(inv: String, cell: Vector2i) -> PackedByteArray:
	return _encode({"t": "sell", "inv": inv, "x": cell.x, "y": cell.y})


static func move(inv: String, cell: Vector2i, to_pouch := false) -> PackedByteArray:
	return _encode({"t": "move", "inv": inv, "x": cell.x, "y": cell.y, "pouch": to_pouch})


static func buy(item_id: String) -> PackedByteArray:
	return _encode({"t": "buy", "id": item_id})


## Test and tooling seam: any dictionary, framed as an intent packet.
static func raw(d: Dictionary) -> PackedByteArray:
	return _encode(d)


static func _encode(d: Dictionary) -> PackedByteArray:
	var b := PackedByteArray([INTENT_MAGIC])
	b.append_array(JSON.stringify(d).to_utf8_buffer())
	return b


## A raid intent packet: RAID_MAGIC, then `intent` as var_to_bytes (no objects).
static func encode_raid(intent: Dictionary) -> PackedByteArray:
	var b := PackedByteArray([RAID_MAGIC])
	b.append_array(var_to_bytes(intent))
	return b


## The Dictionary a raid intent packet carries, or null when the packet is malformed: wrong magic, empty, over
## MAX_RAID_BYTES, not headed as a plain Dictionary, undecodable (bytes_to_var never decodes an object), or not a
## Dictionary. The fields are RaidIntents.validate's to check.
static func decode_raid(b: PackedByteArray) -> Variant:
	if b.size() < 5 or b.size() > MAX_RAID_BYTES or b[0] != RAID_MAGIC or b.decode_u32(1) != TYPE_DICTIONARY:
		return null
	var v: Variant = bytes_to_var(b.slice(1))
	return v if typeof(v) == TYPE_DICTIONARY else null


## The validated intent as a Dictionary with exactly its type's fields (cells as Vector2i), or {} when malformed.
static func decode(b: PackedByteArray) -> Dictionary:
	if b.size() < 3 or b.size() > MAX_BYTES or b[0] != INTENT_MAGIC:
		return {}
	var json := JSON.new() # not JSON.parse_string: that logs an engine error for every malformed packet a client sends
	if json.parse(b.slice(1).get_string_from_utf8()) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {}
	var d: Dictionary = json.data
	match d.get("t"):
		"sell":
			if d.size() == 4 and d.get("inv") in SELL_FROM and _cell_ok(d, d.get("inv")):
				return {"t": "sell", "inv": d["inv"], "cell": Vector2i(int(d["x"]), int(d["y"]))}
		"move":
			if d.size() == 5 and d.get("inv") in INVENTORIES and _cell_ok(d, d.get("inv")) \
					and typeof(d.get("pouch")) == TYPE_BOOL:
				return {"t": "move", "inv": d["inv"], "cell": Vector2i(int(d["x"]), int(d["y"])), "pouch": d["pouch"]}
		"buy":
			var id: Variant = d.get("id")
			if d.size() == 2 and typeof(id) == TYPE_STRING and Profile.TRADER_STOCK.has(StringName(id)):
				return {"t": "buy", "id": StringName(id)}
	return {}


## x and y are whole numbers inside the named inventory's grid.
static func _cell_ok(d: Dictionary, inv: String) -> bool:
	var size: Vector2i = {"stash": Profile.STASH_SIZE, "loadout": Profile.LOADOUT_SIZE, "pouch": Profile.POUCH_SIZE}[inv]
	for k in ["x", "y"]:
		var v: Variant = d.get(k)
		if typeof(v) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(v)) or float(v) != floorf(float(v)):
			return false
	return int(d["x"]) >= 0 and int(d["x"]) < size.x and int(d["y"]) >= 0 and int(d["y"]) < size.y


## Apply a decoded intent to `profile`. True when it changed something (the Profile method succeeded).
## The loadout may have grown rows (pockets armor), so a cell is looked up in the live inventory.
static func apply(profile: Profile, intent: Dictionary) -> bool:
	match intent.get("t"):
		"sell":
			var s := _stack(profile, intent["inv"], intent["cell"])
			if s == null:
				return false
			profile.sell(s) # a stack found in the stash or pouch always sells (a worthless one pays 0)
			return true
		"move":
			var s := _stack(profile, intent["inv"], intent["cell"])
			return s != null and profile.quick_move(s, intent["pouch"])
		"buy":
			return profile.buy(intent["id"])
	return false


static func _stack(profile: Profile, inv: String, cell: Vector2i) -> ItemStack:
	var grid: Inventory = {"stash": profile.stash, "loadout": profile.loadout, "pouch": profile.pouch}[inv]
	return grid.item_at(cell)
