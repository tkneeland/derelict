class_name ItemRegistry
extends RefCounted
## Sample item definitions for the prototype. Look up by id: ItemRegistry.get_def(&"rifle").

static var _defs: Dictionary = {}


static func get_def(id: StringName) -> ItemDef:
	_ensure()
	return _defs.get(id)


static func all() -> Array:
	_ensure()
	return _defs.values()


static func _ensure() -> void:
	if not _defs.is_empty():
		return
	for d in [
		ItemDef.make(&"ammo", "5.56 Ammo", Vector2i(1, 1), 0.3, 60, 2),
		ItemDef.make_med(&"bandage", "Bandage", Vector2i(1, 1), 0.1, 20.0, 2.0, 40),
		ItemDef.make_med(&"medkit", "Medkit", Vector2i(1, 2), 0.5, 60.0, 5.0, 150),
		ItemDef.make(&"frag", "Frag Grenade", Vector2i(1, 1), 0.4, 3, 80),
		ItemDef.make_gun(&"pistol", "Pistol", Vector2i(1, 2), 1.0, 200, 600.0),
		ItemDef.make_gun(&"smg", "SMG", Vector2i(1, 2), 2.0, 450, 800.0),
		ItemDef.make_gun(&"rifle", "Rifle", Vector2i(1, 4), 3.5, 700, 800.0),
		ItemDef.make(&"alien_alloy", "Alien Alloy", Vector2i(2, 2), 8.0, 1, 600),
		ItemDef.make(&"scrap", "Scrap", Vector2i(1, 2), 1.5, 1, 30),
		# The infested captain's ID card (#34): a light, rare valuable only the captain drops. A future vault key.
		ItemDef.make(&"captain_id", "Captain's ID Card", Vector2i(1, 1), 0.05, 1, 400),
	]:
		_defs[d.id] = d
	# Armor (#14), two starter pieces per slot, light and heavy (docs/design.md, Armor).
	for d in [
		ItemDef.make_armor(&"cap", "Padded Cap", Vector2i(2, 2), 0.6, &"head", 4.0, 30.0, 120),
		ItemDef.make_armor(&"helmet", "Riot Helmet", Vector2i(2, 2), 2.0, &"head", 12.0, 60.0, 400),
		ItemDef.make_armor(&"vest", "Kevlar Vest", Vector2i(2, 2), 3.0, &"chest", 15.0, 60.0, 450),
		ItemDef.make_armor(&"plate", "Plate Carrier", Vector2i(2, 3), 8.0, &"chest", 35.0, 120.0, 1200),
		ItemDef.make_armor(&"pants", "Cargo Pants", Vector2i(2, 2), 0.8, &"legs", 4.0, 30.0, 100),
		ItemDef.make_armor(&"greaves", "Greaves", Vector2i(2, 2), 3.0, &"legs", 12.0, 60.0, 380),
		ItemDef.make_armor(&"runners", "Runners", Vector2i(2, 1), 0.5, &"boots", 2.0, 20.0, 60),
		ItemDef.make_armor(&"combat_boots", "Combat Boots", Vector2i(2, 1), 1.5, &"boots", 6.0, 40.0, 220),
	]:
		_defs[d.id] = d
