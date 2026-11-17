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
##   SOUND          [kind, tick, cue]  (#266 D3: a map-wide cue, heard everywhere: no position and no entity id)
## Protocol 7 (#266, #36 S4) adds mobs and mob bodies, whose small per-raid ids live in their own namespaces (NS_MOB,
## NS_BODY), never confused with an avatar's ENet peer id (NS_AVATAR). The avatar shapes above are unchanged; a mob's
## add trailing fields:
##   BULLET_SPAWN   [kind, tick, bullet id, shooter mob id, 0, origin, velocity, NS_MOB, PROJ_BULLET]  (a mob's bullet)
##   BULLET_SPAWN   [kind, tick, bullet id, shooter mob id, 0, origin, velocity, NS_MOB, PROJ_ACID, gravity: float]
##                  (a mob's acid glob, with the shooter's spit gravity so the client's arc follows the server's)
##   GONE           [kind, tick, entity id, namespace]  (NS_MOB or NS_BODY; an avatar's GONE keeps the 3-field form)
##   BULLET_ENTER   [kind, tick, bullet id, position, velocity, PROJ_ACID, gravity: float]  (acid; a plain bullet keeps
##                  the 5-field form whoever fired it, so an entry never tells a mob's shot from a player's)
## Protocol 8 (#267, #36 S5) adds the container namespace (NS_CONTAINER: every crate, body and pile, named by its
## LootContainer uid) and two loot payloads, shaped and checked by NetLoot:
##   GONE           [kind, tick, container uid, NS_CONTAINER]
##   CONTENTS       [kind, tick, container uid, true, grid] / [kind, tick, container uid, false]  (only to the peer that
##                  opened it, N7a; the server's _send kind is &"contents")
##   OWN            [kind, tick, bag open, open container uid, bag grid, pouch grid, worn armor, hand, worn perks,
##                  busy bits]  (only to its own peer; the _send kind is &"own"; the last two since #267 R1, still
##                  protocol 10: NetLoot)
## Protocol 9 (#267 D2) adds the door namespace (NS_DOOR: every door and the vault door, named by its Door.uid; the entry
## is NetDoors'):
##   GONE           [kind, tick, door uid, NS_DOOR]
## Protocol 10 (#267 D3) adds grenades (PROJ_GRENADE: a server projectile through N6), their blasts and an actor-only
## refusal:
##   BULLET_SPAWN   [kind, tick, grenade id, thrower peer id, 0, origin, velocity, NS_AVATAR, PROJ_GRENADE, gravity]
##   BULLET_ENTER   [kind, tick, grenade id, position, velocity, PROJ_GRENADE, gravity]  (no thrower id, as any entry)
##   EXPLOSION      [kind, tick, grenade id, position]  (to the peers in sight of the blast; the rest within
##                  Sfx.MAX_DISTANCE get a positional BLAST cue)
##   REFUSED        [kind, tick, reason, door uid]  (to the actor only: the locked vault door refused its DOOR intent)

const BULLET_SPAWN := 1
const BULLET_HIT := 2
const BULLET_DESPAWN := 3
const DAMAGE := 4
const DEATH := 5
const GONE := 6
const BULLET_ENTER := 7
const SOUND := 8
const CONTENTS := 9
const OWN := 10
const EXPLOSION := 11
const REFUSED := 12

## SOUND cues: a small int naming what was heard, never who made it. ACID (#266): a spitter's lob. BOSS_ROAR (#266 D3):
## the captain's roar at a phase change and at its death, heard map-wide offline; on the wire a map-wide cue, so it never
## says where an unseen captain is.
const GUNSHOT := 1
const ACID := 2
const BOSS_ROAR := 3
## BLAST (#267 D3): a grenade's explosion out of the hearer's sight.
const BLAST := 4
const CUES := [GUNSHOT, ACID, BOSS_ROAR, BLAST]
## Cues sent positionally (the 4-field SOUND) and map-wide (the 3-field SOUND, no position); no cue has both forms.
const POSITIONAL_CUES := [GUNSHOT, ACID, BLAST]
const MAP_WIDE_CUES := [BOSS_ROAR]

## Entity namespaces (#266): an avatar is named by its ENet peer id, a mob and a mob body each by a small per-raid id.
const NS_AVATAR := 0
const NS_MOB := 1
const NS_BODY := 2
## Containers (#267): crates, vault crates, mob and player bodies and piles, by LootContainer uid.
const NS_CONTAINER := 3
## Doors (#267 D2): every door and the vault door, by Door.uid.
const NS_DOOR := 4
## Projectile kinds (#266): what the client draws (acid arcs under gravity).
const PROJ_BULLET := 0
const PROJ_ACID := 1
## #267 D3: a thrown grenade (bounces, explodes on its fuse; the explosion is its own event).
const PROJ_GRENADE := 2
const PROJ_KINDS := [PROJ_BULLET, PROJ_ACID, PROJ_GRENADE]
## REFUSED reasons (#267 D3): the locked vault door (no captain's ID).
const REFUSED_LOCKED := 1
const REFUSALS := [REFUSED_LOCKED]
## The largest spit gravity (px/s^2) an acid event may carry; a larger one, a negative or a non-finite one is malformed.
const MAX_GRAVITY := 10000.0


## A bullet left a gun: where it starts, its velocity, and the shooter's input seq (the shooter's client matches its
## predicted bullet by it).
static func bullet_spawn(tick: int, bullet_id: int, shooter: int, seq: int, origin: Vector2, velocity: Vector2) -> Array:
	return [BULLET_SPAWN, tick, bullet_id, shooter, seq, origin, velocity]


## A mob's shot (#266): the shooter is a mob id (NS_MOB), the seq is 0 (a mob has no input), and the projectile kind
## says what to draw; acid also carries its spit `gravity` (AcidSpit.gravity).
static func mob_shot(tick: int, bullet_id: int, mob_id: int, origin: Vector2, velocity: Vector2, kind: int,
		gravity := 0.0) -> Array:
	var ev := [BULLET_SPAWN, tick, bullet_id, mob_id, 0, origin, velocity, NS_MOB, kind]
	if kind == PROJ_ACID:
		ev.append(float(gravity))
	return ev


## A thrown grenade (#267 D3): the thrower is an avatar (NS_AVATAR), the seq 0 (a throw is an intent, not a frame), and
## the grenade's `gravity` so the client's arc follows the server's.
static func grenade_spawn(tick: int, grenade_id: int, thrower: int, origin: Vector2, velocity: Vector2,
		gravity: float) -> Array:
	return [BULLET_SPAWN, tick, grenade_id, thrower, 0, origin, velocity, NS_AVATAR, PROJ_GRENADE, float(gravity)]


## A grenade's blast (#267 D3) where it went off, to a peer in sight of it; the id ends that peer's cosmetic grenade.
static func explosion(tick: int, grenade_id: int, at: Vector2) -> Array:
	return [EXPLOSION, tick, grenade_id, at]


## The server refused the actor's own intent for `reason` (#267 D3: REFUSED_LOCKED, the vault door `door`). Actor only.
static func refused(tick: int, reason: int, door: int) -> Array:
	return [REFUSED, tick, reason, door]


## The namespace of a BULLET_SPAWN's shooter: NS_MOB for a mob's shot, else NS_AVATAR.
static func shooter_ns(ev: Array) -> int:
	return int(ev[7]) if ev.size() >= 9 else NS_AVATAR


## The SOUND cue a projectile kind makes when it is fired unseen.
static func cue_for(kind: int) -> int:
	return ACID if kind == PROJ_ACID else GUNSHOT


## A bullet's end: BULLET_HIT when it struck something, BULLET_DESPAWN when its life ran out.
static func bullet_end(tick: int, bullet_id: int, hit: bool) -> Array:
	return [BULLET_HIT if hit else BULLET_DESPAWN, tick, bullet_id]


## Damage the victim took: the amount and the direction it came from (no source: N7a).
static func damage(tick: int, amount: float, direction: Vector2) -> Array:
	return [DAMAGE, tick, float(amount), direction]


## The victim died (KIA).
static func death(tick: int) -> Array:
	return [DEATH, tick]


## An entity left the viewer's sight. An avatar (a peer id, the 3-field form): sight lost, KIA or disconnect. A mob or a
## mob body (#266: a small id in NS_MOB / NS_BODY, the namespaced form): sight lost, or the mob died (its body begins). A
## container (#267, NS_CONTAINER): sight lost, or it left the world. A door (#267 D2, NS_DOOR): sight lost (a door never
## leaves the world).
static func gone(tick: int, entity: int, ns := NS_AVATAR) -> Array:
	return [GONE, tick, entity] if ns == NS_AVATAR else [GONE, tick, entity, ns]


## The namespace of a GONE's entity.
static func gone_ns(ev: Array) -> int:
	return int(ev[3]) if ev.size() == 4 else NS_AVATAR


## A projectile entering the sight of a viewer that cannot see its shooter: where it is now and its velocity, nothing
## else. A plain bullet keeps the 5-field form whoever fired it; acid adds its kind and its spit `gravity` (#266).
static func bullet_enter(tick: int, bullet_id: int, position: Vector2, velocity: Vector2, kind := PROJ_BULLET,
		gravity := 0.0) -> Array:
	if kind == PROJ_BULLET:
		return [BULLET_ENTER, tick, bullet_id, position, velocity]
	return [BULLET_ENTER, tick, bullet_id, position, velocity, kind, float(gravity)]


## The projectile kind of a BULLET_SPAWN or BULLET_ENTER (PROJ_BULLET for the plain forms).
static func projectile_kind(ev: Array) -> int:
	match int(ev[0]):
		BULLET_SPAWN:
			return int(ev[8]) if ev.size() >= 9 else PROJ_BULLET
		BULLET_ENTER:
			return int(ev[5]) if ev.size() >= 6 else PROJ_BULLET
	return PROJ_BULLET


## The gravity (px/s^2) a BULLET_SPAWN or BULLET_ENTER says its projectile falls under: an acid event's spit gravity, 0
## for a bullet.
static func gravity_of(ev: Array) -> float:
	match int(ev[0]):
		BULLET_SPAWN:
			return float(ev[9]) if ev.size() == 10 else 0.0
		BULLET_ENTER:
			return float(ev[6]) if ev.size() == 7 else 0.0
	return 0.0


## A positional sound cue: what was heard (a CUES constant) and where, never who.
static func sound(tick: int, cue: int, position: Vector2) -> Array:
	return [SOUND, tick, cue, position]


## A map-wide cue (#266 D3): what was heard and nothing else, no position and no entity id.
static func map_wide_sound(tick: int, cue: int) -> Array:
	return [SOUND, tick, cue]


## True when `ev` is a well-formed event of a known kind: every field type-checked, every number finite.
static func valid(ev: Variant) -> bool:
	if typeof(ev) != TYPE_ARRAY:
		return false
	var a: Array = ev
	if a.size() < 2 or typeof(a[0]) != TYPE_INT or typeof(a[1]) != TYPE_INT:
		return false
	match int(a[0]):
		BULLET_SPAWN:
			if a.size() != 7 and a.size() != 9 and a.size() != 10:
				return false
			if not (typeof(a[2]) == TYPE_INT and typeof(a[3]) == TYPE_INT and typeof(a[4]) == TYPE_INT and _is_vec(a[5])
					and _is_vec(a[6])):
				return false
			if a.size() == 7:
				return true
			if typeof(a[7]) != TYPE_INT or int(a[3]) < 1 or typeof(a[8]) != TYPE_INT:
				return false
			if int(a[7]) == NS_AVATAR: # #267 D3: an avatar's grenade, 10 fields, the last its gravity
				return a.size() == 10 and int(a[8]) == PROJ_GRENADE and _is_gravity(a[9])
			if int(a[7]) != NS_MOB:
				return false
			# A mob's bullet is 9 fields; its acid 10, the last the spit gravity.
			return (a.size() == 9 and int(a[8]) == PROJ_BULLET) or (a.size() == 10 and int(a[8]) == PROJ_ACID
				and _is_gravity(a[9]))
		BULLET_HIT, BULLET_DESPAWN:
			return a.size() == 3 and typeof(a[2]) == TYPE_INT
		DAMAGE:
			return a.size() == 4 and typeof(a[2]) == TYPE_FLOAT and is_finite(float(a[2])) and float(a[2]) >= 0.0 \
				and _is_vec(a[3])
		DEATH:
			return a.size() == 2
		GONE:
			if a.size() == 3:
				return typeof(a[2]) == TYPE_INT
			return a.size() == 4 and typeof(a[2]) == TYPE_INT and typeof(a[3]) == TYPE_INT \
				and (int(a[3]) == NS_MOB or int(a[3]) == NS_BODY or int(a[3]) == NS_CONTAINER or int(a[3]) == NS_DOOR)
		BULLET_ENTER:
			if a.size() != 5 and a.size() != 7:
				return false
			return typeof(a[2]) == TYPE_INT and _is_vec(a[3]) and _is_vec(a[4]) \
				and (a.size() == 5 or (typeof(a[5]) == TYPE_INT and (int(a[5]) == PROJ_ACID or int(a[5]) == PROJ_GRENADE)
					and _is_gravity(a[6])))
		SOUND:
			if a.size() == 3:
				return typeof(a[2]) == TYPE_INT and MAP_WIDE_CUES.has(int(a[2]))
			return a.size() == 4 and typeof(a[2]) == TYPE_INT and POSITIONAL_CUES.has(int(a[2])) and _is_vec(a[3])
		CONTENTS:
			return NetLoot.valid_contents(a)
		OWN:
			return NetLoot.valid_own(a)
		EXPLOSION:
			return a.size() == 4 and typeof(a[2]) == TYPE_INT and _is_vec(a[3])
		REFUSED:
			return a.size() == 4 and typeof(a[2]) == TYPE_INT and REFUSALS.has(int(a[2])) and typeof(a[3]) == TYPE_INT \
				and int(a[3]) >= 1
	return false


## A spit gravity on the wire: a float, finite, 0..MAX_GRAVITY.
static func _is_gravity(x: Variant) -> bool:
	return typeof(x) == TYPE_FLOAT and is_finite(float(x)) and float(x) >= 0.0 and float(x) <= MAX_GRAVITY


static func _is_vec(x: Variant) -> bool:
	return typeof(x) == TYPE_VECTOR2 and is_finite((x as Vector2).x) and is_finite((x as Vector2).y)
