class_name NetEvent
extends RefCounted
## One-shot server-to-client messages (#36 S2, design.md "Networking" N11). Every event goes out through the one
## `authority` reliable RPC `NetRaid._net_event` and is an Array: [kind, server tick, ...fields]. The client checks the
## type and shape of every field (valid) and disconnects on a malformed one, like a malformed snapshot.
##   BULLET_SPAWN   [kind, tick, bullet id, shooter peer id, shooter's input seq, origin: Vector2, velocity: Vector2]
##   BULLET_HIT     [kind, tick, bullet id]
##   BULLET_DESPAWN [kind, tick, bullet id]
##   DAMAGE         [kind, tick, amount, direction: Vector2]  (to the victim only; no attacker or source: N7a)
##   DEATH          [kind, tick]                               (to the victim)
##   GONE           [kind, tick, entity id]  (#265 S3: the entity left this peer's sight; the client hides it at once and
##                  ignores it in any snapshot at or below its tick: the N11 ordering rule)
##   BULLET_ENTER   [kind, tick, bullet id, position: Vector2, velocity: Vector2]  (#265 N6: a bullet whose shooter this
##                  peer cannot see, from where it enters its sight; no shooter id and no seq)
##   SOUND          [kind, tick, cue, position: Vector2]  (#265 N7: a positional cue, e.g. an unseen gunshot; no entity id)

const BULLET_SPAWN := 1
const BULLET_HIT := 2
const BULLET_DESPAWN := 3
const DAMAGE := 4
const DEATH := 5
const GONE := 6
const BULLET_ENTER := 7
const SOUND := 8

## SOUND cues: a small int naming what was heard, never who made it.
const GUNSHOT := 1
const CUES := [GUNSHOT]


## A bullet left a gun: where it starts, its velocity, and the shooter's input seq (the shooter's client matches its
## predicted bullet by it).
static func bullet_spawn(tick: int, bullet_id: int, shooter: int, seq: int, origin: Vector2, velocity: Vector2) -> Array:
	return [BULLET_SPAWN, tick, bullet_id, shooter, seq, origin, velocity]


## A bullet's end: BULLET_HIT when it struck something, BULLET_DESPAWN when its life ran out.
static func bullet_end(tick: int, bullet_id: int, hit: bool) -> Array:
	return [BULLET_HIT if hit else BULLET_DESPAWN, tick, bullet_id]


## Damage the victim took: the amount and the direction it came from (no source: N7a).
static func damage(tick: int, amount: float, direction: Vector2) -> Array:
	return [DAMAGE, tick, float(amount), direction]


## The victim died (KIA).
static func death(tick: int) -> Array:
	return [DEATH, tick]


## An entity (a peer id) left the viewer's sight: sight lost, KIA or disconnect.
static func gone(tick: int, entity: int) -> Array:
	return [GONE, tick, entity]


## A bullet entering the sight of a viewer that cannot see its shooter: where it is now and its velocity, nothing else.
static func bullet_enter(tick: int, bullet_id: int, position: Vector2, velocity: Vector2) -> Array:
	return [BULLET_ENTER, tick, bullet_id, position, velocity]


## A positional sound cue: what was heard (a CUES constant) and where, never who.
static func sound(tick: int, cue: int, position: Vector2) -> Array:
	return [SOUND, tick, cue, position]


## True when `ev` is a well-formed event of a known kind: every field type-checked, every number finite.
static func valid(ev: Variant) -> bool:
	if typeof(ev) != TYPE_ARRAY:
		return false
	var a: Array = ev
	if a.size() < 2 or typeof(a[0]) != TYPE_INT or typeof(a[1]) != TYPE_INT:
		return false
	match int(a[0]):
		BULLET_SPAWN:
			return a.size() == 7 and typeof(a[2]) == TYPE_INT and typeof(a[3]) == TYPE_INT and typeof(a[4]) == TYPE_INT \
				and _is_vec(a[5]) and _is_vec(a[6])
		BULLET_HIT, BULLET_DESPAWN:
			return a.size() == 3 and typeof(a[2]) == TYPE_INT
		DAMAGE:
			return a.size() == 4 and typeof(a[2]) == TYPE_FLOAT and is_finite(float(a[2])) and float(a[2]) >= 0.0 \
				and _is_vec(a[3])
		DEATH:
			return a.size() == 2
		GONE:
			return a.size() == 3 and typeof(a[2]) == TYPE_INT
		BULLET_ENTER:
			return a.size() == 5 and typeof(a[2]) == TYPE_INT and _is_vec(a[3]) and _is_vec(a[4])
		SOUND:
			return a.size() == 4 and typeof(a[2]) == TYPE_INT and CUES.has(int(a[2])) and _is_vec(a[3])
	return false


static func _is_vec(x: Variant) -> bool:
	return typeof(x) == TYPE_VECTOR2 and is_finite((x as Vector2).x) and is_finite((x as Vector2).y)
