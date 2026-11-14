class_name ShipState
extends Node
## The player's ship in the overworld (#157): fuel, position, heading and velocity, plus the flight sim. It has no
## rendering and no input, so the dedicated server can own it later (#1); SpaceMap feeds it thrust and turn.

const MAX_FUEL := 100.0
## Fuel burned per second of thrust.
const FUEL_PER_SEC := 1.5
const THRUST := 90.0 # px/s^2
const MAX_SPEED := 130.0 # px/s
const TURN_RATE := 2.4 # rad/s
const DRAG := 0.35 # fraction of velocity lost per second when coasting
## Credits per unit of fuel bought at the hub (#160): fuel is a credit sink (#1).
const FUEL_PRICE := 1
## The gauge turns red below this fraction of a full tank.
const LOW_FUEL_FRACTION := 0.2
## A distress-beacon tow costs this plus TOW_FEE_PER_100PX credits per 100 px from the hub.
const TOW_BASE_FEE := 25
const TOW_FEE_PER_100PX := 5.0
## Chance that a pirate answers the beacon instead of a tow ship (a stub until the pirates ticket).
const PIRATE_CHANCE := 0.25
## Where the ship was when it left space (docked at a derelict, a raid in between); empty = first visit.
static var snapshot := {}
## True while a raid started from a derelict dock is running: its result screen returns to space, not the stash.
static var raid_from_space := false
## One-shot message for the next screen (the hub dock's refuel result): the stash screen shows it and clears it.
static var last_notice := ""

var fuel := MAX_FUEL
var velocity := Vector2.ZERO
## Heading in radians; 0 points up the screen.
var heading := 0.0
var position := Vector2.ZERO
## Id of the dock point the ship last left or was towed to.
var last_dock := &"hub"
var bounds := Rect2(0, 0, 4000, 3000)


func has_fuel() -> bool:
	return fuel > 0.0


## One tick of flight. thrust in 0..1 (needs fuel and burns it), turn in -1..1 (free).
func step(delta: float, thrust: float, turn: float) -> void:
	heading = wrapf(heading + turn * TURN_RATE * delta, -PI, PI)
	var t := clampf(thrust, 0.0, 1.0) if has_fuel() else 0.0
	if t > 0.0:
		velocity += Vector2.UP.rotated(heading) * THRUST * t * delta
		fuel = maxf(0.0, fuel - FUEL_PER_SEC * t * delta)
	else:
		velocity *= maxf(0.0, 1.0 - DRAG * delta)
	velocity = velocity.limit_length(MAX_SPEED)
	position += velocity * delta
	var clamped := Vector2(clampf(position.x, bounds.position.x, bounds.end.x), clampf(position.y, bounds.position.y, bounds.end.y))
	if clamped != position:
		position = clamped
		velocity = Vector2.ZERO


## True when the gauge should warn (below LOW_FUEL_FRACTION of a full tank).
func is_low() -> bool:
	return fuel < MAX_FUEL * LOW_FUEL_FRACTION


## Whole fuel units missing from the tank (a partial unit counts as one).
func missing_units() -> int:
	return ceili(MAX_FUEL - fuel)


## Credits a full refill costs right now (#160).
func refuel_cost() -> int:
	return missing_units() * FUEL_PRICE


## Buys as much fuel as `credits` covers, up to a full tank (partial refuel). Returns the credits charged: 0 when the
## tank is already full or `credits` buys not even one unit (nothing changes then).
func buy_refuel(credits: int) -> int:
	var units := mini(missing_units(), maxi(credits, 0) / FUEL_PRICE)
	if units <= 0:
		return 0
	fuel = minf(MAX_FUEL, fuel + units)
	return units * FUEL_PRICE


## Free full tank: what a tow includes.
func refuel() -> void:
	fuel = MAX_FUEL


## Credits a tow from here to the hub costs: a base fee plus a rate per 100 px of distance.
func tow_fee(hub: Vector2) -> int:
	return TOW_BASE_FEE + roundi(position.distance_to(hub) / 100.0 * TOW_FEE_PER_100PX)


## Stops dead at a spot (docking, returning from a raid, a tow).
func place(at: Vector2, face: float) -> void:
	position = at
	heading = face
	velocity = Vector2.ZERO


## The saved form: plain numbers and a string, so it round-trips through the profile's JSON.
func to_dict() -> Dictionary:
	return {"fuel": fuel, "x": position.x, "y": position.y, "heading": heading, "last_dock": String(last_dock)}


## Restores from `to_dict` output (at rest). False, and nothing changed, when it is empty or malformed. Values are
## clamped into the tank and the sector.
func from_dict(d: Dictionary) -> bool:
	for key in ["fuel", "x", "y", "heading"]:
		if typeof(d.get(key)) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(float(d[key])): # JSON can carry NaN and Inf
			return false
	var at := Vector2(clampf(float(d["x"]), bounds.position.x, bounds.end.x), clampf(float(d["y"]), bounds.position.y, bounds.end.y))
	place(at, wrapf(float(d["heading"]), -PI, PI))
	fuel = clampf(float(d["fuel"]), 0.0, MAX_FUEL)
	if typeof(d.get("last_dock")) == TYPE_STRING and not String(d["last_dock"]).is_empty():
		last_dock = StringName(d["last_dock"])
	return true


func save_snapshot() -> void:
	snapshot = to_dict()


func load_snapshot() -> bool:
	return from_dict(snapshot)
