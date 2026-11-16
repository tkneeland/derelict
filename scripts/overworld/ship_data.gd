class_name ShipData
extends RefCounted
## Ship types (#201). Each ship names its flight control scheme in its data, so the scheme is chosen per ship and
## never by a player setting: the starter ship flies with four jets (SCHEME_FOUR_JET), and a later fast interceptor
## will use rotate-and-thrust with sharp turning (SCHEME_ROTATE_THRUST, still supported by ShipState.step).
## ShipState (and later the dedicated server) reads these numbers.

const STARTER := &"starter"
## W/A/S/D fire the four hull jets; the hull keeps a fixed orientation and only the turret aims (mouse / right stick).
const SCHEME_FOUR_JET := &"four_jet"
## Turn left/right and thrust forward (the slice 1 Asteroids-style flight).
const SCHEME_ROTATE_THRUST := &"rotate_thrust"


## The data of one ship type: id, title, scheme and weight (1.0 = the starter; heavier accelerates and brakes slower).
static func get_ship(id: StringName) -> Dictionary:
	match id:
		&"starter":
			return {"id": &"starter", "title": "Starter Shuttle", "scheme": SCHEME_FOUR_JET, "weight": 1.0}
		_:
			return get_ship(STARTER)


static func starter() -> Dictionary:
	return get_ship(STARTER)
