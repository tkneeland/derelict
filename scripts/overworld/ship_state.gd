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
## Where the ship was when it left space (docked at a derelict, a raid in between); empty = first visit.
static var snapshot := {}
## True while a raid started from a derelict dock is running: its result screen returns to space, not the stash.
static var raid_from_space := false

var fuel := MAX_FUEL
var velocity := Vector2.ZERO
## Heading in radians; 0 points up the screen.
var heading := 0.0
var position := Vector2.ZERO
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


func refuel() -> void:
	fuel = MAX_FUEL


## Stops dead at a spot (docking, or returning from a raid).
func place(at: Vector2, face: float) -> void:
	position = at
	heading = face
	velocity = Vector2.ZERO


func save_snapshot() -> void:
	snapshot = {"position": position, "heading": heading, "fuel": fuel}


func load_snapshot() -> bool:
	if snapshot.is_empty():
		return false
	place(snapshot["position"], snapshot["heading"])
	fuel = snapshot["fuel"]
	return true
