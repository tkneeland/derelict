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
		ItemDef.make(&"pistol", "Pistol", Vector2i(1, 2), 1.0, 1, 200),
		ItemDef.make(&"smg", "SMG", Vector2i(1, 2), 2.0, 1, 450),
		ItemDef.make(&"rifle", "Rifle", Vector2i(1, 4), 3.5, 1, 700),
		ItemDef.make(&"alien_alloy", "Alien Alloy", Vector2i(2, 2), 8.0, 1, 600),
		ItemDef.make(&"scrap", "Scrap", Vector2i(1, 2), 1.5, 1, 30),
	]:
		_defs[d.id] = d
