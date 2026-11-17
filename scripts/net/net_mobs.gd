class_name NetMobs
extends RefCounted
## The dedicated server's mobs on the wire (#266, #36 S4; design.md "Networking", "Server mobs"). NetServer owns one: it
## hands every mob the raid spawns a small per-raid id (1, 2, ... in spawn order) in the mob namespace
## (NetEvent.NS_MOB), and a mob that dies leaving a lootable body a body id (1, 2, ... in order of death) in the body
## namespace (NetEvent.NS_BODY); neither is ever an ENet peer id. It also encodes the compact snapshot entries:
##   mob entry   [mob id, bits, position: Vector2]  bits = kind | anim << 4 | facing left << 7 | HP byte << 8
##               (kind: Kind; anim: the mob's Mob.State, live states only; HP byte: ceil(hp / max_hp * 255), 1-255)
##   body entry  [body id, kind, position: Vector2]  (the drawn corpse only: its loot is a container entity, NetLoot)
## and keeps the positions the sight rules need: each registered mob's position this tick and last (the F1 muzzle rule
## for its bullets) and, in debug builds with the N7a capture on, a per-tick history (the tests' ground truth).

## Mob kinds on the wire. The captain and the stalker came with #36 S4 D3; a captain's vent crawler is a CRAWLER.
enum Kind { NONE, GUNNER, CRAWLER, SWARM, SCAVENGER, SPITTER, BRUTE, MOTH, CAPTAIN, STALKER }
const KIND_MAX := Kind.STALKER
const KIND_MASK := 0xF
const ANIM_SHIFT := 4
const ANIM_MASK := 0x7
const LEFT_BIT := 0x80
const HP_SHIFT := 8
## The HP byte: HP_BITS bits above HP_SHIFT, 1..HP_MAX for a live mob.
const HP_BITS := 8
const HP_MAX := (1 << HP_BITS) - 1
## Fields of a mob entry and of a body entry.
const MOB_FIELDS := 3
const BODY_FIELDS := 3
## Ticks of per-mob position history kept for the tests (debug builds with the capture on), about 10 s.
const HISTORY_TICKS := 600

## mob id - 1 -> the Mob (kept after death: its body stays in the level).
var _mobs: Array[Mob] = []
## Mob instance id -> mob id.
var _ids := {}
## Mob id -> body id, for a dead mob that left a body.
var _body_of := {}
## body id - 1 -> [mob id, the body node].
var _bodies: Array = []
## Mob id -> its position at the last record() and at the one before (F1).
var _now := {}
var _prev := {}
## Debug test record: mob id -> {server tick: position} (record() with `keep_history`).
var history := {}
## Debug test record: mob id -> the first server tick record() found it dead (with `keep_history`). From that tick it is
## a body, not a hidden mob (the leak checker's truth).
var died := {}


## The kind a mob goes out as.
static func kind_of(m: Mob) -> int:
	if m is Crawler:
		return Kind.SWARM if (m as Crawler).is_swarm else Kind.CRAWLER
	if m is Scavenger:
		return Kind.SCAVENGER
	if m is Spitter:
		return Kind.SPITTER
	if m is Brute:
		return Kind.BRUTE
	if m is VentMoth:
		return Kind.MOTH
	if m is Captain:
		return Kind.CAPTAIN
	if m is Stalker:
		return Kind.STALKER
	return Kind.GUNNER


## A live mob's packed bits: kind, anim state, facing and HP fraction (a live mob never reads 0).
static func pack(kind: int, anim: int, facing_left: bool, hp_fraction: float) -> int:
	var hp := clampi(ceili(clampf(hp_fraction, 0.0, 1.0) * HP_MAX), 1, HP_MAX)
	return (kind & KIND_MASK) | ((anim & ANIM_MASK) << ANIM_SHIFT) | (LEFT_BIT if facing_left else 0) | (hp << HP_SHIFT)


## The fields of a mob entry's bits: {kind, anim, facing (1 or -1), hp (0-1)}.
static func unpack(bits: int) -> Dictionary:
	return {"kind": bits & KIND_MASK, "anim": (bits >> ANIM_SHIFT) & ANIM_MASK, "facing": -1.0 if bits & LEFT_BIT else 1.0,
		"hp": float((bits >> HP_SHIFT) & HP_MAX) / HP_MAX}


## Mob `id`'s snapshot entry now.
static func entry(id: int, m: Mob) -> Array:
	return [id, pack(kind_of(m), int(m.state), m.facing < 0.0, m.hp / m.max_hp if m.max_hp > 0.0 else 0.0), m.global_position]


## True when `e` is a well-formed mob entry (every field type-checked, the position finite).
static func valid_entry(e: Variant) -> bool:
	if typeof(e) != TYPE_ARRAY or (e as Array).size() != MOB_FIELDS:
		return false
	var a: Array = e
	if typeof(a[0]) != TYPE_INT or int(a[0]) < 1 or typeof(a[1]) != TYPE_INT or not _is_vec(a[2]):
		return false
	var bits := int(a[1])
	var kind := bits & KIND_MASK
	return bits >= 0 and bits < (1 << (HP_SHIFT + HP_BITS)) and kind >= Kind.GUNNER and kind <= KIND_MAX \
		and ((bits >> ANIM_SHIFT) & ANIM_MASK) < Mob.State.DEAD and (bits >> HP_SHIFT) >= 1


## True when `e` is a well-formed body entry.
static func valid_body_entry(e: Variant) -> bool:
	if typeof(e) != TYPE_ARRAY or (e as Array).size() != BODY_FIELDS:
		return false
	var a: Array = e
	return typeof(a[0]) == TYPE_INT and int(a[0]) >= 1 and typeof(a[1]) == TYPE_INT and int(a[1]) >= Kind.GUNNER \
		and int(a[1]) <= KIND_MAX and _is_vec(a[2])


static func _is_vec(x: Variant) -> bool:
	return typeof(x) == TYPE_VECTOR2 and is_finite((x as Vector2).x) and is_finite((x as Vector2).y)


## The fog sample points of a live mob of `kind` standing at `at`: its class's own (Mob.fog_points_at and each kind's
## override), so a client's MobPuppet is tested by the fog at the same points as the server's mob_relevant.
static func sample_points(kind: int, at: Vector2) -> PackedVector2Array:
	match kind:
		Kind.CRAWLER, Kind.SWARM:
			return Crawler.fog_points_at(at)
		Kind.SPITTER:
			return Spitter.fog_points_at(at)
		Kind.BRUTE:
			return Brute.fog_points_at(at)
		Kind.MOTH:
			return VentMoth.fog_points_at(at)
		Kind.CAPTAIN:
			return Captain.fog_points_at(at)
		Kind.STALKER:
			return Stalker.fog_points_at(at)
	return Mob.fog_points_at(at) # a gunner, a scavenger


## The points a body is seen by: across its width, just above the floor it lies on.
static func body_points(at: Vector2) -> PackedVector2Array:
	return PackedVector2Array([at + Vector2(-10, -3), at + Vector2(0, -3), at + Vector2(10, -3)])


## `m`'s hitbox were it standing at `at`, read from its collision shape (its body_size box over the feet without one).
static func hitbox_at(m: Mob, at: Vector2) -> Rect2:
	var cs := m.get_node_or_null("CollisionShape2D") as CollisionShape2D
	if cs != null and cs.shape is RectangleShape2D:
		var size: Vector2 = (cs.shape as RectangleShape2D).size
		return Rect2(at + cs.position - size / 2.0, size)
	return Rect2(at.x - m.body_size.x / 2.0, at.y - m.body_size.y, m.body_size.x, m.body_size.y)


## A mob joined the raid: its id (the same mob registered twice keeps its first id).
func register(m: Mob) -> int:
	var key := m.get_instance_id()
	if _ids.has(key):
		return int(_ids[key])
	_mobs.append(m)
	_ids[key] = _mobs.size()
	return _mobs.size()


## Mobs registered so far (ids run 1..count()).
func count() -> int:
	return _mobs.size()


## The id of mob `n`, or 0 when it is not a registered mob.
func id_of(n: Variant) -> int:
	if n == null or not is_instance_valid(n) or not (n is Mob):
		return 0
	return int(_ids.get((n as Mob).get_instance_id(), 0))


## Mob `id`, or null when unknown or freed.
func mob(id: int) -> Mob:
	if id < 1 or id > _mobs.size() or not is_instance_valid(_mobs[id - 1]):
		return null
	return _mobs[id - 1]


## Mob `id` died: when it left a lootable body (a LootContainer child), that body gets the next body id. Returns the body
## id, or 0 when it left none (a vent moth).
func note_death(id: int) -> int:
	if _body_of.has(id):
		return int(_body_of[id])
	var m := mob(id)
	if m == null:
		return 0
	for c in m.get_children():
		if c is LootContainer:
			_bodies.append([id, c])
			_body_of[id] = _bodies.size()
			return _bodies.size()
	return 0


## The body id mob `id` left, or 0.
func body_of(id: int) -> int:
	return int(_body_of.get(id, 0))


## The mob a body was, or 0.
func body_mob(body_id: int) -> int:
	return int(_bodies[body_id - 1][0]) if body_id >= 1 and body_id <= _bodies.size() else 0


## Body `body_id`'s node, or null when unknown or freed.
func body_node(body_id: int) -> Node2D:
	if body_id < 1 or body_id > _bodies.size() or not is_instance_valid(_bodies[body_id - 1][1]):
		return null
	return _bodies[body_id - 1][1]


## Body `body_id`'s snapshot entry now ([] when it is gone).
func body_entry(body_id: int) -> Array:
	var b := body_node(body_id)
	var m := mob(body_mob(body_id))
	if b == null or m == null:
		return []
	return [body_id, kind_of(m), b.global_position]


## Once per server tick: every registered mob's position (the F1 rule reads this tick's and the last); with
## `keep_history` (debug builds, N7a capture on) also into the per-tick test record, and the tick each is first seen
## dead (`died`).
func record(tick: int, keep_history: bool) -> void:
	for i in _mobs.size():
		var m := _mobs[i]
		if not is_instance_valid(m) or not m.is_inside_tree():
			continue
		var id := i + 1
		var at := m.global_position
		_prev[id] = _now.get(id, at)
		_now[id] = at
		if keep_history:
			var h: Dictionary = history.get_or_add(id, {})
			h[tick] = at
			h.erase(tick - HISTORY_TICKS)
			if m.state == Mob.State.DEAD and not died.has(id):
				died[id] = tick


## F1 for a mob's projectile: is `at` within mob `id`'s hitbox grown by `margin`, where it stood at this tick's record or
## the one before?
func near(id: int, at: Vector2, margin: float) -> bool:
	var m := mob(id)
	if m == null:
		return false
	for p: Vector2 in [_prev.get(id, m.global_position), _now.get(id, m.global_position)]:
		if hitbox_at(m, p).grow(margin).has_point(at):
			return true
	return false
