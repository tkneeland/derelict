class_name GunRegistry
extends RefCounted
## The three prototype guns. Look up by id: GunRegistry.get_def(&"rifle"). Ids match ItemRegistry.

static var _defs: Dictionary = {}


static func get_def(id: StringName) -> GunDef:
	_ensure()
	return _defs.get(id)


## All guns in slot order: pistol, smg, rifle.
static func all() -> Array:
	_ensure()
	return _defs.values()


static func _ensure() -> void:
	if not _defs.is_empty():
		return
	for d in [
		GunDef.make(&"pistol", "Pistol", false, 6.0, 12, 0.9, 18.0, 900.0, 1.0, 2.0, 1.15),
		GunDef.make(&"smg", "SMG", true, 10.0, 30, 1.2, 12.0, 950.0, 1.5, 3.0, 1.0),
		GunDef.make(&"rifle", "Rifle", false, 1.4, 5, 2.0, 55.0, 1400.0, 0.3, 6.0, 0.75),
	]:
		_defs[d.id] = d
