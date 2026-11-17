class_name NetDoors
extends RefCounted
## Networked doors (#267 D2, #36 S5; design.md "Networking", "Server doors"). The server builds the level's doors and the
## vault door exactly where single player places them, and simulates them as offline: a door changes only through a
## player's RaidIntents DOOR intent or the simulation (a mob opening it, a brute breaking it). Each is an entity in the
## door namespace (NetEvent.NS_DOOR), named by its Door.uid, the id a DOOR intent names. Encodes and checks:
##   door entry  [uid, state, position: Vector2]  (snapshot index 8; state: CLOSED, CLOSING, OPENING, OPEN or BROKEN.
##               Only while the door is in the viewer's sight (NetServer.door_relevant): N7a's state clause)
## The position is the door's feet. It is the shared seed-built level's, so it tells a client nothing new, but the
## client needs it: the server's uid is a process counter it cannot derive, so it finds its own node for the door by
## place (NetRaid.local_door_at). Each client builds the same doors and drives each from the last state it saw (apply);
## a door it cannot see keeps that state, and when it is wrong the server's movement result corrects the client
## through the normal N4 reconciliation.

## A door's state on the wire: BIT_OPEN | BIT_TARGET, or BROKEN. CLOSED and OPENING collide (a door's collision changes
## only when its slide ends), CLOSING, OPEN and BROKEN do not; OPENING and OPEN slide (or stand) open.
const CLOSED := 0
const CLOSING := 1
const OPENING := 2
const OPEN := 3
const BROKEN := 4
const STATE_MAX := BROKEN
## The two bits of an unbroken state: the slide has finished open (Door.is_open: no collision), and it is going open
## (Door.target_open).
const BIT_OPEN := 1
const BIT_TARGET := 2
const ENTRY_FIELDS := 3
## A door's sight points stand this far outside each face (and one at its centre): a closed door's own body blocks a ray
## to its centre, so it is seen by a face, from either side, as the fog sees its corners.
const FACE_MARGIN := 2.0


## The state of server door `d` now.
static func state_of(d: Door) -> int:
	if d.broken:
		return BROKEN
	return (BIT_OPEN if d.is_open else 0) | (BIT_TARGET if d.target_open else 0)


## `d`'s snapshot entry now.
static func entry(d: Door) -> Array:
	return [d.uid, state_of(d), d.global_position]


static func valid_entry(e: Variant) -> bool:
	if typeof(e) != TYPE_ARRAY or (e as Array).size() != ENTRY_FIELDS:
		return false
	var a: Array = e
	return typeof(a[0]) == TYPE_INT and int(a[0]) >= 1 and typeof(a[1]) == TYPE_INT and int(a[1]) >= 0 \
		and int(a[1]) <= STATE_MAX and typeof(a[2]) == TYPE_VECTOR2 and is_finite((a[2] as Vector2).x) \
		and is_finite((a[2] as Vector2).y)


## The points NetServer.door_relevant tests for `d`: its centre (seen through an open door) and one just outside each
## face, at mid-height.
static func sight_points(d: Door) -> PackedVector2Array:
	var c := d.centre_global()
	var dx := Door.SIZE.x / 2.0 + FACE_MARGIN
	return PackedVector2Array([c, c + Vector2(-dx, 0.0), c + Vector2(dx, 0.0)])


## True when `state` has finished sliding open (BROKEN counts: it is open for good).
static func is_open(state: int) -> bool:
	return state == BROKEN or state & BIT_OPEN != 0


## True when `state` is going (or stands) open (BROKEN counts).
static func targets_open(state: int) -> bool:
	return state == BROKEN or state & BIT_TARGET != 0


## A client's door node `d` takes server state `state` (Door.apply_net_state): its collision is the server's, at once.
static func apply(d: Door, state: int) -> void:
	d.apply_net_state(is_open(state), targets_open(state), state == BROKEN)
