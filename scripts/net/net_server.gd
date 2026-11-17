class_name NetServer
extends RefCounted
## The dedicated server's side of a networked raid (#154, design.md "Networking"). NetRaid owns the nodes and the RPCs;
## this holds the per-peer input buffers (N3), steps every avatar once per physics tick (movement, then combat from the
## same frame: #264), builds each peer's snapshot through relevant() (N7), turns shots, hits, damage and deaths into N11
## events (sent through NetRaid._send, N7a), rolls the salted spread (N12) and arms every avatar with the fixed kit
## (N15). It never reads the global Input or the local profile. Interest management (#265 S3, N7/N13): relevant() is the
## fog's own rule cast as one segment per point (point_in_sight: inside the N13 rect around the shoulder eye, and the
## segment from the eye clear of LineOfSight.MASK in this world, which is being inside the fog's sight polygon), each
## viewer's eye read once per snapshot tick; a GONE goes when an entity leaves a viewer's sight, a bullet whose
## shooter a viewer cannot see reaches it only as a BULLET_ENTER where it enters its sight (N6), and an unseen gunshot
## within Sfx.MAX_DISTANCE as a SOUND cue (N7). A bullet that leaves a peer's sight is despawned for it there (N6), and
## a KIA viewer is relevant to itself only (N7). Server mobs (#266, #36 S4): every mob the raid spawns gets an id in the
## mob namespace (NetMobs) and every live avatar as a candidate; mobs and their bodies reach a viewer through the same
## sight rule (mob_relevant, body_relevant, with GONEs per namespace), mob projectiles through the same N6 rules as an
## avatar's, and a mob killed by an avatar credits that avatar's run (register_kill). R4 (the #36 plan's bandwidth
## budget): a snapshot over SNAPSHOT_BUDGET bytes drops its mob and body entries farthest from the viewer first until it
## fits (_cut_to_budget); avatars are never dropped.

## 2^32: the divisor turning a 32-bit hash word into a roll in [0, 1).
const U32_RANGE := 4294967296.0
## N13: the server sight rect, centred on the avatar's shoulder eye: the fog's 640x360 view (SIGHT_VIEW, the same
## constant as FogOfWar.FALLBACK_VIEW) grown on each side by the fog's VIEW_GROW (32) and LOOK_AHEAD, which mirrors
## GameCamera.max_look_ahead (80; test_net_interest checks they agree).
const SIGHT_VIEW := FogOfWar.FALLBACK_VIEW
const LOOK_AHEAD := 80.0
const SIGHT_GROW := FogOfWar.VIEW_GROW + LOOK_AHEAD
## N6 / N7a: a bullet within its shooter's hitbox grown by this many px enters nobody's sight, so a hidden shooter's
## muzzle is never placed (the leak rule's 2 px).
const MUZZLE_MARGIN := 2.0
## Snapshots go out every SNAPSHOT_EVERY ticks (60 Hz / 3 = 20 Hz).
const SNAPSHOT_EVERY := 3
## R4 (the #36 plan): one snapshot must fit one UDP datagram without fragmentation, so at most this many bytes of
## var_to_bytes payload (a 1400-byte path MTU less ENet and UDP/IP headers). Never raised: an over-budget snapshot is
## cut.
const SNAPSHOT_BUDGET := 1200
## S4.5 size record (debug builds): a snapshot of up to SIZE_BUCKETS bytes has its own histogram bucket; a larger one
## counts in the last.
const SIZE_BUCKETS := 4096
## Input buffer trim (N3, a tunable default): when the buffer has stayed above TRIM_ABOVE frames for TRIM_AFTER
## consecutive ticks, drop the oldest down to TRIM_TO.
const TRIM_ABOVE := 6
const TRIM_AFTER := 10
const TRIM_TO := 2
## Ticks of position history kept per avatar (test record), about 10 s.
const HISTORY_TICKS := 600
## Hard cap on one peer's input buffer: frames past it are dropped on arrival (counted in dropped_frames), so a flood
## cannot build an unbounded backlog before the trim runs.
const MAX_BUFFER := 32
## Snapshots kept per peer in the `sent` test record.
const SENT_RECORD := 200
## A frame may carry a seq at most this far past the highest received (plus one per tick the peer was silent: a client that
## stalled N ticks is legitimately N seq ahead); a frame beyond it is dropped on arrival (counted in jumped_frames), so
## one huge seq cannot make the server ignore every later frame.
const MAX_SEQ_JUMP := 2 * MAX_BUFFER
## After this many consecutive ticks with no frame to apply, the repeated held input decays to neutral (axes and buttons
## off, aim kept), so a stalled client stops running instead of repeating its last controls until the connection times out.
const HELD_DECAY_TICKS := 12
## Profile intents (#155) per peer per window of INTENT_WINDOW_TICKS server ticks (60 Hz: one second); packets past it are
## dropped unapplied and unanswered (counted in intents_throttled), so a flood cannot force a push and a save each.
const MAX_INTENTS_PER_SECOND := 10
const INTENT_WINDOW_TICKS := 60
## N7a outbox (debug builds with NetRaid.capture_outbox only): payloads kept per peer for this many server ticks (10 s),
## and never more than OUTBOX_MAX entries.
const OUTBOX_TICKS := 600
const OUTBOX_MAX := 8192
## N12: bytes of the per-raid spread salt, drawn from a crypto RNG when the server starts and never sent or logged.
const SALT_BYTES := 16
## N15 kit (until #155 drives the loadout): a pistol, KIT_MAGS of its magazines as one `ammo` stack, one bandage, an
## empty pouch, and ExtractZone.SMUGGLER_FEE credits (Peer.credits).
const KIT_GUN := &"pistol"
const KIT_MAGS := 3


## Per-peer input state.
class Peer:
	var id := 0
	var avatar: Player
	## The player id (#155; a debug id until #156), the server-side profile it keys, and the raid inventory the avatar
	## carries (the profile's loadout carried in). Empty/null for a test avatar.
	var player_id := ""
	var profile: Profile
	var raid_inventory: Inventory
	## True from the moment the peer is accepted until a raid result ends the raid (the networked raid is the only state
	## in this slice). While true every profile intent is rejected: trading is a between-raids action.
	var in_raid := true
	## The intent window (server tick / INTENT_WINDOW_TICKS) and the intents received in it.
	var intent_window := -1
	var intent_count := 0
	## False for a test avatar with no network peer behind it (it gets no snapshots).
	var remote := true
	## Snapshots sent to this peer: [server tick, ack, own state], the last 200 (test record).
	var sent: Array = []
	var buffer: Array[NetInput] = []
	var highest_received := 0
	## Last applied frame (repeated, edges cleared, when no new frame arrives).
	var held := NetInput.new()
	## seq of the last applied frame: the snapshot's ack.
	var ack := 0
	var over_ticks := 0
	var repeated_ticks := 0
	## Consecutive ticks with no buffered frame (reset when one applies): drives the held-input decay.
	var empty_streak := 0
	## Ticks since a frame was last accepted: widens the seq jump cap while the peer is silent.
	var idle_ticks := 0
	var jumped_frames := 0
	var repeated_at: Array[int] = []
	var dropped_frames := 0
	var dropped_at: Array[int] = []
	## server tick -> position, the last HISTORY_TICKS ticks.
	var history := {}
	## seq of the frame the avatar is stepping this tick (the N12 spread roll and the bullet spawn event name it).
	var current_seq := 0
	## N15: the credit balance the server holds for this avatar (one smuggler exit). Nothing reads it until S6.
	var credits := ExtractZone.SMUGGLER_FEE
	## N15: the secure pouch, empty; it never goes into the body (Q18).
	var pouch := Inventory.secure_pouch(Profile.POUCH_SIZE.x, Profile.POUCH_SIZE.y)
	## Killed in action: out of play (not stepped, in no snapshot), still connected, no respawn. The server tick it died.
	var kia := false
	var kia_tick := -1
	## The shoulder eye it saw from when it died (its snapshot-tick eye): a bullet that ends on the tick it was killed is
	## judged from here (_on_bullet_ended). Vector2.INF while alive.
	var dead_eye := Vector2.INF
	## The body left where it died (a LootContainer holding its kit minus the pouch; looting it is S5).
	var body: LootContainer
	## N7a test record: [server tick, kind, deep copy of payload] for every payload sent to this peer (debug builds with
	## NetRaid.capture_outbox only), the last OUTBOX_TICKS ticks.
	var outbox: Array = []
	## S3: the entities (peer ids) listed in this peer's last snapshot; one leaving gets this peer a GONE.
	var known := {}
	## S3: the live bullets this peer knows (bullet id -> true): it got a BULLET_SPAWN or BULLET_ENTER and the bullet has
	## not left its sight since. Only they get its end event.
	var known_bullets := {}
	## S4: the mob ids and body ids listed in this peer's last snapshot (each namespace on its own); one leaving gets
	## this peer a namespaced GONE (as does one the R4 cut drops).
	var known_mobs := {}
	var known_bodies := {}
	## S4 (W3): this avatar's run: its kills and kill XP so far (RaidRun.register_kill). Raid results are S6: nothing
	## ends it yet.
	var run := RaidRun.new()


## The raid this server runs (null in unit tests).
var raid: NetRaid
var tick := 0
var peers := {} # peer id -> Peer
## S3: each viewer's shoulder eye (peer id -> Vector2; Vector2.INF: it sees nothing) for the snapshot tick `_sight_tick`;
## read lazily, once per viewer per snapshot tick (step() drops them after the avatars move on a snapshot tick).
var _eyes := {}
var _sight_tick := -1
## The sight segment cast (point_in_sight), on LineOfSight.MASK: solid tiles block, and so will S5's closed doors, which
## sit on the same world layer. Platforms and ladders do not.
var _ray := PhysicsRayQueryParameters2D.new()
## S3: live server bullets: bullet id -> {node: the Projectile, shooter: peer id or mob id, ns: the shooter's namespace
## (NetEvent.NS_AVATAR or NS_MOB), kind: NetEvent.PROJ_*, seq, born: the tick it was fired}, checked every tick for
## entering or leaving a viewer's sight (N6).
var _live := {}
## S4: the raid's mobs and their bodies (ids, entries, positions).
var mobs := NetMobs.new()
## Bullets fired during this tick's avatar loop, announced (spawn, entry, sound) after it (F6: one sight time).
var _fired: Array[int] = []
## S4 (N1): projectiles mobs fired since the last step (a mob shoots in its own _physics_process, after step() in the
## frame), announced in the next step once mobs.record has put every mob where it stood when it fired, and stamped with
## that step's tick, so the spawn, the mob's recorded position (truth) and its snapshot entry agree.
var _mob_fired: Array[int] = []
## True while step() runs the avatar loop.
var _stepping := false
## The raid's layout seed (an N12 spread input; set by NetRaid.start_server).
var raid_seed := 0
## N12: the per-raid server secret mixed into every spread roll. Never sent, printed, logged or put in any payload.
var _salt := Crypto.new().generate_random_bytes(SALT_BYTES)
## Bullet ids handed out so far (the N11 spawn/hit/despawn events name a bullet by it).
var bullets := 0
## Input packets rejected as malformed (each counted once).
var rejected := 0
## Input packets ignored because the sender has no avatar.
var ignored := 0
## Profile intents (#155): applied to the sender's server-side profile / rejected (malformed, forged, unknown type, or
## nothing to act on, each counted once, nothing changed).
var intents_applied := 0
var intents_rejected := 0
## Intents dropped over the per-peer budget (not applied, no push-back).
var intents_throttled := 0
## S4.5 (debug builds only, a test record over the whole run): the var_to_bytes size of every snapshot sent
## (NetRaid._send calls note_snapshot) or built for a test avatar (the perf harness calls it), as a histogram (index:
## bytes, the last bucket SIZE_BUCKETS and over), their count and the largest.
var snapshot_hist := PackedInt32Array()
var snapshot_count := 0
var snapshot_max := 0
## R4 (debug builds only): the largest snapshot snapshot_for built before any cut, the snapshots it cut, and the mob and
## body entries it dropped to fit SNAPSHOT_BUDGET.
var snapshot_uncut_max := 0
var snapshots_cut := 0
var snapshot_drops := 0


func _init(owner: NetRaid) -> void:
	raid = owner
	_ray.collision_mask = LineOfSight.MASK


## A peer joined: give it an avatar at the spawn. A SERVER avatar's spread, shots, damage and death are wired to this
## server (N11, N12).
func add_peer(id: int, avatar: Player, remote := true) -> void:
	var p := Peer.new()
	p.id = id
	p.avatar = avatar
	p.remote = remote
	peers[id] = p
	p.run.player = avatar
	if avatar != null and avatar.net_role == Player.NetRole.SERVER:
		avatar.spread_provider = _spread_offset.bind(id)
		avatar.projectile_spawned.connect(_on_projectile.bind(id))
		avatar.damaged.connect(_on_damaged.bind(id))
		avatar.died.connect(_on_died.bind(id))
	if avatar != null:
		for mid in range(1, mobs.count() + 1): # S4: every live mob may notice the new avatar (#263)
			var m := mobs.mob(mid)
			if m != null and m.state != Mob.State.DEAD:
				m.add_target(avatar)


## S4: a mob joined the raid (spawned under NetRaid's Mobs node): give it an id, every live avatar as a candidate (#263),
## and listen for its death.
func add_mob(m: Mob) -> void:
	if mobs.id_of(m) != 0:
		return
	var id := mobs.register(m)
	for p: Peer in peers.values():
		if not p.kia and p.avatar != null:
			m.add_target(p.avatar)
	m.died.connect(_on_mob_died.bind(id), CONNECT_ONE_SHOT)


## S4: a projectile a mob fired (a gunner's or scavenger's bullet, a spitter's or the captain's acid, with its spit
## gravity), seen as it enters the tree: it gets a bullet id and goes through the same N6 rules as an avatar's shot. A
## shot from a mob's own _physics_process (after step() in the frame) is announced in the next step, after mobs.record
## (N1: stamped with that tick); one fired inside the avatar loop, after the loop.
func add_mob_projectile(b: Projectile) -> void:
	var mid := mobs.id_of(b.shooter)
	if mid == 0:
		return
	bullets += 1
	var bullet_id := bullets
	b.ended.connect(_on_bullet_ended.bind(bullet_id))
	_live[bullet_id] = {"node": b, "shooter": mid, "ns": NetEvent.NS_MOB,
		"kind": NetEvent.PROJ_ACID if b is AcidSpit else NetEvent.PROJ_BULLET, "seq": 0,
		"gravity": (b as AcidSpit).gravity if b is AcidSpit else 0.0, "born": tick if _stepping else tick + 1}
	if _stepping:
		_fired.append(bullet_id)
	else:
		_mob_fired.append(bullet_id)


## S4: mob `id` died. Its entry ends (each viewer that knew it gets a GONE at its next snapshot) and its body, if it
## left one, gets a body id; the kill goes to the run of the avatar that dealt the killing hit.
func _on_mob_died(_at: Vector2, id: int) -> void:
	var m := mobs.mob(id)
	if m == null:
		return
	mobs.note_death(id)
	register_kill(m.xp_reward(), m, m.killer())


## S4 (Raid.register_kill's rule on the server): the kill and its XP go to the run of `killer`'s avatar; a kill naming
## no avatar (a grenade until S5, or nothing known) is nobody's.
func register_kill(xp: int, mob: Node, killer: Node) -> void:
	var r := run_for(killer)
	if r != null:
		r.register_kill(xp, mob)


## The run of the peer whose avatar is `avatar`, or null.
func run_for(avatar: Node) -> RaidRun:
	if avatar == null:
		return null
	for p: Peer in peers.values():
		if p.avatar == avatar:
			return p.run
	return null


## The N15 kit's bag: a pistol, KIT_MAGS pistol magazines of `ammo` in one stack, one bandage.
static func kit_inventory() -> Inventory:
	var inv := Inventory.new()
	inv.auto_place(ItemStack.new(ItemRegistry.get_def(KIT_GUN)))
	inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"ammo"), KIT_MAGS * GunRegistry.get_def(KIT_GUN).magazine_size))
	inv.auto_place(ItemStack.new(ItemRegistry.get_def(&"bandage")))
	return inv


## Arm a SERVER avatar before it enters the tree (N15): the kit's bag, no armor worn, the pistol equipped (so
## Player._ready's default SMG never applies), and bullets that hit players too (PvP, friendly fire on: Q14; the shooter
## is still excluded by RID).
static func arm_avatar(p: Player) -> void:
	p.inventory = kit_inventory()
	p.armor = ArmorSet.new()
	p.equip([GunRegistry.get_def(KIT_GUN)])
	p.shot_hit_mask = Projectile.HIT_MASK | Layers.PLAYER


## N12: the spread roll for (raid seed, salt, peer id, input seq), uniform in [0, 1): the first 4 bytes of the SHA-256 of
## seed (8 bytes) + salt + peer id (8) + seq (8).
static func spread_roll(seed_value: int, salt: PackedByteArray, peer_id: int, seq: int) -> float:
	var head := PackedByteArray()
	head.resize(8)
	head.encode_s64(0, seed_value)
	var tail := PackedByteArray()
	tail.resize(16)
	tail.encode_s64(0, peer_id)
	tail.encode_s64(8, seq)
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(head)
	if not salt.is_empty(): # HashingContext refuses an empty chunk; an empty salt hashes as seed + peer + seq
		ctx.update(salt)
	ctx.update(tail)
	var digest := ctx.finish()
	return float(digest.decode_u32(0)) / U32_RANGE


## N12: a SERVER avatar's spread provider (Player.spread_provider, bound to its peer id): the shot's angle offset in
## degrees, -spread..spread from the salted roll of the frame being stepped.
func _spread_offset(spread: float, id: int) -> float:
	var p: Peer = peers.get(id)
	return lerpf(-spread, spread, spread_roll(raid_seed, _salt, id, p.current_seq if p != null else 0))


## D3: a map-wide cue (NetEvent.MAP_WIDE_CUES: the captain's roar) to every live peer, with no position and no id, so it
## never says where its source is (N7a); a KIA peer hears nothing (F7).
func map_wide_cue(cue: int) -> void:
	for p: Peer in peers.values():
		if not p.kia:
			_emit(p.id, NetEvent.map_wide_sound(tick, cue))


## Send one N11 event to `viewer` through NetRaid._send (no-op without a raid: unit tests).
func _emit(viewer: int, ev: Array) -> void:
	if raid != null:
		raid._send(viewer, &"event", ev)


## A SERVER avatar fired: name the bullet. Fired inside step()'s avatar loop, it is announced after the loop, once this
## tick's sight cache is current (F6); fired outside a step (a direct call), at once.
func _on_projectile(b: Projectile, id: int) -> void:
	bullets += 1
	var bullet_id := bullets
	var p: Peer = peers.get(id)
	b.ended.connect(_on_bullet_ended.bind(bullet_id))
	_live[bullet_id] = {"node": b, "shooter": id, "ns": NetEvent.NS_AVATAR, "kind": NetEvent.PROJ_BULLET,
		"seq": p.current_seq if p != null else 0, "born": tick}
	if _stepping:
		_fired.append(bullet_id)
	else:
		_announce(bullet_id)


## A new bullet's spawn, at the shot tick: a live peer to whom the shooter is relevant under N7's snapshot-tick sight
## cache gets the spawn event (shooter id and seq, N11); any other live peer gets nothing until the bullet enters its
## sight (_check_bullets: BULLET_ENTER, N6), and a SOUND cue at the muzzle when it is within Sfx.MAX_DISTANCE of the
## shot (N7: no entity id). A KIA peer gets neither (F7). A mob's shot (S4) is the same with the mob's sight: its spawn
## names the mob (NS_MOB) and the projectile kind, and its cue is the kind's (ACID for acid).
func _announce(bullet_id: int) -> void:
	var lb: Dictionary = _live.get(bullet_id, {})
	if lb.is_empty() or not is_instance_valid(lb.node):
		return
	var b: Projectile = lb.node
	var shooter: int = lb.shooter
	var ns := int(lb.ns)
	var ev := NetEvent.bullet_spawn(int(lb.born), bullet_id, shooter, int(lb.seq), b.global_position, b.velocity) \
		if ns == NetEvent.NS_AVATAR else NetEvent.mob_shot(int(lb.born), bullet_id, shooter, b.global_position, b.velocity,
			int(lb.kind), float(lb.get("gravity", 0.0)))
	for viewer: int in peers:
		var v: Peer = peers[viewer]
		if v.kia:
			continue
		var sees_shooter := relevant(viewer, shooter) if ns == NetEvent.NS_AVATAR else _sees_mob_shooter(viewer, shooter)
		if sees_shooter:
			v.known_bullets[bullet_id] = true
			_emit(viewer, ev)
		elif v.avatar != null and v.avatar.global_position.distance_to(b.global_position) <= Sfx.MAX_DISTANCE:
			_emit(viewer, NetEvent.sound(int(lb.born), NetEvent.cue_for(int(lb.kind)), b.global_position))


## A bullet's end goes only to the peers that still know it (it was in their sight at this tick's check). A hit whose
## point (1 px short of it, so a wall face counts as seen) is outside a knower's sight reaches that knower as a despawn
## instead, the same notice as the bullet leaving its view, so the hit names no unseen target (F4). Only a knower that
## died this tick can be KIA here (_check_bullets forgets a dead peer's bullets on the next tick).
func _on_bullet_ended(hit: bool, bullet_id: int) -> void:
	var lb: Dictionary = _live.get(bullet_id, {})
	_live.erase(bullet_id)
	_fired.erase(bullet_id)
	_mob_fired.erase(bullet_id)
	var end := Vector2.INF
	if hit and not lb.is_empty() and is_instance_valid(lb.node):
		end = _hit_point(lb.node)
	for viewer: int in peers:
		var v: Peer = peers[viewer]
		if not v.known_bullets.has(bullet_id):
			continue
		v.known_bullets.erase(bullet_id)
		var shown := hit
		if hit and end != Vector2.INF:
			# A knower killed this tick (the bullet's own victim) is judged from the eye it had while it knew the bullet.
			shown = _clear_from(v, v.dead_eye, end) if v.kia else point_in_sight(viewer, end)
		_emit(viewer, NetEvent.bullet_end(tick, bullet_id, shown))


## Where a bullet ending with a hit this tick struck, 1 px back along its path (the projectile's own ray from its
## position over one step); its position when the ray finds nothing (it hit between the shoulder and the muzzle).
func _hit_point(b: Projectile) -> Vector2:
	var to := b.global_position + b.velocity / float(Engine.physics_ticks_per_second)
	var exclude: Array[RID] = []
	if is_instance_valid(b.shooter) and b.shooter is CollisionObject2D:
		exclude.append((b.shooter as CollisionObject2D).get_rid())
	var q := PhysicsRayQueryParameters2D.create(b.global_position, to, b.hit_mask, exclude)
	q.hit_from_inside = true
	var r := b.get_world_2d().direct_space_state.intersect_ray(q)
	if r.is_empty():
		return b.global_position
	return (r.position as Vector2) - b.velocity.normalized()


## N6, every tick, for each live bullet older than this tick. Its position here is where it was at the end of the
## previous tick (projectiles step after NetRaid in the frame, and a new one first steps the frame after its spawn), so
## that position is on the spawn's timeline at `tick - 1` and the events below are stamped with it (F2).
##   - A peer that does not know it, with that position in its sight, gets a BULLET_ENTER (position and velocity only),
##     unless the bullet is still within its shooter's hitbox grown by MUZZLE_MARGIN (F1: a hidden shooter's muzzle is
##     never placed; the first entry is the first position clear of it).
##   - A peer that knows it, with that position out of its sight, gets a BULLET_DESPAWN and forgets it (F4: the point it
##     left view is in view, so it names nothing unseen; it never gets the bullet's real end).
## A KIA peer's sight is empty (F7). A projectile gone without its `ended` signal is dropped and forgotten by every
## peer.
func _check_bullets() -> void:
	for bullet_id: int in _live.keys():
		var lb: Dictionary = _live[bullet_id]
		if not is_instance_valid(lb.node) or (lb.node as Node).is_queued_for_deletion():
			_live.erase(bullet_id)
			for v: Peer in peers.values():
				v.known_bullets.erase(bullet_id)
			continue
		if int(lb.born) == tick:
			continue
		var b: Projectile = lb.node
		var at := b.global_position
		var at_muzzle := _near_shooter(int(lb.shooter), at) if int(lb.ns) == NetEvent.NS_AVATAR \
			else mobs.near(int(lb.shooter), at, MUZZLE_MARGIN)
		for viewer: int in peers:
			var v: Peer = peers[viewer]
			var seen := point_in_sight(viewer, at)
			if v.known_bullets.has(bullet_id):
				if not seen:
					v.known_bullets.erase(bullet_id)
					_emit(viewer, NetEvent.bullet_end(tick - 1, bullet_id, false))
			elif seen and not at_muzzle:
				v.known_bullets[bullet_id] = true
				_emit(viewer, NetEvent.bullet_enter(tick - 1, bullet_id, at, b.velocity, int(lb.kind),
					float(lb.get("gravity", 0.0))))


## F1: is `at` within `shooter`'s hitbox (read from its collision shape) grown by MUZZLE_MARGIN, where the shooter stood
## at the bullet position's tick (`tick - 1`) or stands now?
func _near_shooter(shooter: int, at: Vector2) -> bool:
	var sp: Peer = peers.get(shooter)
	if sp == null or sp.avatar == null:
		return false
	var cs := sp.avatar.get_node_or_null("CollisionShape2D") as CollisionShape2D
	if cs == null or not (cs.shape is RectangleShape2D):
		return false
	var size: Vector2 = (cs.shape as RectangleShape2D).size
	for t: int in [tick - 1, tick]:
		var p: Vector2 = sp.history.get(t, sp.avatar.global_position)
		if Rect2(p + cs.position - size / 2.0, size).grow(MUZZLE_MARGIN).has_point(at):
			return true
	return false


## The victim alone learns the amount (after armor) and the direction; never who or what hit it (N7a).
func _on_damaged(amount: float, id: int) -> void:
	var p: Peer = peers.get(id)
	if p != null:
		_emit(id, NetEvent.damage(tick, amount, p.avatar.last_damage_dir))


## 0 HP: the avatar is killed in action. It leaves play (no stepping, no snapshot entry, not damageable, no collision),
## the peer stays connected and does not respawn, and its kit minus the pouch stays as a body at the death spot (Q18).
## The raid result (NetRaid.resolve_raid) is not applied here: S6.
func _on_died(id: int) -> void:
	var p: Peer = peers.get(id)
	if p == null or p.kia:
		return
	p.dead_eye = _eye(id)
	p.kia = true
	p.kia_tick = tick
	var av := p.avatar
	av.remove_from_group(&"damageable")
	av.collision_layer = 0
	av.collision_mask = 0
	av.visible = false
	var body := LootContainer.player_body(av.inventory)
	if av.armor != null:
		for slot in ArmorSet.SLOTS:
			var s := av.armor.take_off(slot)
			if s == null:
				continue
			var rows_left := ArmorSet.SLOTS.size() + 8 # a stack that never fits must not spin forever
			while not body.inventory.auto_place(s) and rows_left > 0:
				body.inventory.resize(body.inventory.width, body.inventory.height + 1)
				rows_left -= 1
			if rows_left == 0 and not body.inventory.auto_place(s):
				push_warning("NetServer: dropped armor piece %s: it does not fit the body container" % s)
	var parent: Node = raid.level if raid != null and raid.level != null else av.get_parent()
	parent.add_child(body)
	body.global_position = av.global_position
	p.body = body
	_emit(id, NetEvent.death(tick))


## N7a: keep a deep copy of a payload sent to `p` (NetRaid._send calls this only in a debug build with capture on).
func record_outbox(p: Peer, kind: StringName, payload: Variant) -> void:
	var copy: Variant = payload.duplicate(true) if payload is Array or payload is Dictionary else payload
	p.outbox.append([tick, kind, copy])
	while not p.outbox.is_empty() and (int(p.outbox[0][0]) <= tick - OUTBOX_TICKS or p.outbox.size() > OUTBOX_MAX):
		p.outbox.pop_front()


## A peer left: every peer that knew its avatar gets a GONE for it at once.
func remove_peer(id: int) -> Player:
	var p: Peer = peers.get(id)
	peers.erase(id)
	_eyes.erase(id)
	for v: Peer in peers.values():
		if v.known.has(id):
			v.known.erase(id)
			_emit(v.id, NetEvent.gone(tick, id))
	return p.avatar if p != null else null


## One input packet from `sender` (already identified by get_remote_sender_id()).
func receive(sender: int, packet: Variant) -> void:
	var p: Peer = peers.get(sender)
	if p == null:
		ignored += 1
		return
	var frames := NetInput.decode_packet(packet)
	if frames.is_empty():
		rejected += 1
		return
	for f in frames:
		if f.seq <= p.highest_received:
			continue
		if f.seq > p.highest_received + MAX_SEQ_JUMP + p.idle_ticks:
			p.jumped_frames += 1
			continue
		p.idle_ticks = 0
		p.highest_received = f.seq
		if p.buffer.size() >= MAX_BUFFER:
			p.buffer[-1].merge_edges(f) # keep its "pressed" edges, drop the frame
			_note(p.dropped_at, tick)
			p.dropped_frames += 1
		else:
			p.buffer.append(f)


## One profile intent packet from an accepted peer (#155). Returns true when it was valid and applied to that peer's
## profile; false (counted, nothing changed) otherwise. Over the per-peer budget it is dropped (intents_throttled) and the
## caller must not push; otherwise the caller pushes the profile back either way. Rejected whole while the peer is in_raid.
func receive_intent(sender: int, bytes: PackedByteArray) -> bool:
	var p: Peer = peers.get(sender)
	if p == null or p.profile == null:
		ignored += 1
		return false
	var window := floori(tick / float(INTENT_WINDOW_TICKS))
	if p.intent_window != window:
		p.intent_window = window
		p.intent_count = 0
	p.intent_count += 1
	if p.intent_count > MAX_INTENTS_PER_SECOND:
		intents_throttled += 1
		return false
	if p.in_raid:
		intents_rejected += 1 # trading is a between-raids action: the raid inventory is the profile's loadout
		return false
	var intent := NetIntent.decode(bytes)
	if intent.is_empty() or not NetIntent.apply(p.profile, intent):
		intents_rejected += 1
		return false
	intents_applied += 1
	return true


## Append a server tick to a bounded test record.
func _note(record: Array[int], at: int) -> void:
	record.append(at)
	if record.size() > HISTORY_TICKS:
		record.pop_front()


## The frame `p` applies this tick: the oldest buffered one, else the held controls repeated (edges cleared).
func next_frame(p: Peer) -> NetInput:
	p.idle_ticks += 1
	if p.buffer.size() > TRIM_ABOVE:
		p.over_ticks += 1
	else:
		p.over_ticks = 0
	if p.over_ticks >= TRIM_AFTER:
		var folded := NetInput.new()
		while p.buffer.size() > TRIM_TO:
			folded.merge_edges(p.buffer.pop_front())
			p.dropped_frames += 1
			_note(p.dropped_at, tick)
		p.buffer[0].merge_edges(folded)
		p.over_ticks = 0
	if p.buffer.is_empty():
		p.repeated_ticks += 1
		_note(p.repeated_at, tick)
		p.empty_streak += 1
		p.held = p.held.neutral() if p.empty_streak >= HELD_DECAY_TICKS else p.held.held()
		return p.held
	p.empty_streak = 0
	var f: NetInput = p.buffer.pop_front()
	p.held = f
	p.ack = f.seq
	return f


## One server physics tick: step every live avatar on its next frame (movement, then combat), record history, and
## return true when snapshots go out. A KIA peer's frames are still consumed (and acked), but its avatar never steps.
func step(delta: float) -> bool:
	tick += 1
	_stepping = true
	for p: Peer in peers.values():
		var f := next_frame(p)
		if p.kia:
			continue
		p.current_seq = f.seq
		p.avatar.step_movement(f, delta)
		p.avatar.step_combat(f, delta)
		p.history[tick] = p.avatar.global_position
		p.history.erase(tick - HISTORY_TICKS)
	_stepping = false
	mobs.record(tick, OS.is_debug_build() and raid != null and raid.capture_outbox)
	var snapshot_tick := tick % SNAPSHOT_EVERY == 0
	if snapshot_tick or _sight_tick < 0:
		_eyes.clear() # every avatar has moved: this snapshot tick's eyes are read afresh, once each
		_sight_tick = tick
	for bullet_id: int in _fired: # shots of this tick's loop, judged at one sight time (F6)
		_announce(bullet_id)
	_fired.clear()
	for bullet_id: int in _mob_fired: # mob shots since the last step, judged where mobs.record has the mobs (N1)
		_announce(bullet_id)
	_mob_fired.clear()
	_check_bullets()
	return snapshot_tick


## Interest management (N7): may `viewer` know about `entity`? A viewer always sees itself; a KIA avatar is nobody's,
## and a KIA viewer sees nobody else (F7: a dead player cannot ghost for a live one). Any other avatar is relevant while
## one of its sight points (sight_points: the shoulder eye and the body centre) is in the viewer's sight
## (point_in_sight).
func relevant(viewer: int, entity: int) -> bool:
	if viewer == entity:
		return true
	var v: Peer = peers.get(viewer)
	var e: Peer = peers.get(entity)
	if v == null or v.kia or e == null or e.kia or e.avatar == null:
		return false
	for pt: Vector2 in sight_points(e.avatar):
		if point_in_sight(viewer, pt):
			return true
	return false


## S4: may `viewer` know about mob `id`? A live mob is relevant while one of its sight points (Mob.fog_sample_points, the
## points the fog tests for it) is in the viewer's sight (point_in_sight); a dead mob never is (its body may be:
## body_relevant), and a KIA viewer sees no mob (F7). A stalker in the vents (D3: hidden, no body) is nobody's, wherever
## it stands, so a viewer that knew it gets a GONE as it slips in.
func mob_relevant(viewer: int, id: int) -> bool:
	var m := mobs.mob(id)
	var v: Peer = peers.get(viewer)
	if m == null or v == null or v.kia or m.state == Mob.State.DEAD or not m.is_inside_tree():
		return false
	if m is Stalker and (m as Stalker).is_venting():
		return false
	for pt: Vector2 in m.fog_sample_points():
		if point_in_sight(viewer, pt):
			return true
	return false


## S4 (N1): may `viewer` be told that mob `id` fired the shot announced in this step? As mob_relevant, except that a mob
## that died between its shot and this step still counts where it fell: one of its sample points in the viewer's sight
## means the viewer sees it or its body there, so naming it tells nothing unseen.
func _sees_mob_shooter(viewer: int, id: int) -> bool:
	var m := mobs.mob(id)
	if m == null or m.state != Mob.State.DEAD:
		return mob_relevant(viewer, id)
	var v: Peer = peers.get(viewer)
	if v == null or v.kia or not m.is_inside_tree():
		return false
	for pt: Vector2 in m.fog_sample_points():
		if point_in_sight(viewer, pt):
			return true
	return false


## S4: may `viewer` know about mob body `body_id`? While one of its points (NetMobs.body_points) is in its sight.
func body_relevant(viewer: int, body_id: int) -> bool:
	var b := mobs.body_node(body_id)
	var v: Peer = peers.get(viewer)
	if b == null or v == null or v.kia or not b.is_inside_tree():
		return false
	for pt: Vector2 in NetMobs.body_points(b.global_position):
		if point_in_sight(viewer, pt):
			return true
	return false


## The points the fog tests for an avatar: its shoulder eye and its body centre (Player.fog_sample_points, the client
## fog's own points for a puppet).
static func sight_points(av: Player) -> PackedVector2Array:
	return av.fog_sample_points()


## N13: the rect `av`'s sight is cast in, centred on its shoulder eye.
static func sight_rect(av: Player) -> Rect2:
	return _rect_at(av.global_position + av.shoulder_local())


## N13: the sight rect centred on `eye`.
static func _rect_at(eye: Vector2) -> Rect2:
	var size := SIGHT_VIEW + Vector2.ONE * SIGHT_GROW * 2.0
	return Rect2(eye - size / 2.0, size)


## Is `point` in `viewer`'s sight (N7)? The fog's rule as one segment cast: `point` is inside the N13 rect around the
## viewer's shoulder eye for this snapshot tick, and the segment from that eye to it is clear of LineOfSight.MASK in the
## viewer's world. The fog's sight polygon is star-shaped around the eye, so this is exactly being inside it. False
## without a level or an avatar in the tree, and for a KIA viewer (F7).
func point_in_sight(viewer: int, point: Vector2) -> bool:
	var v: Peer = peers.get(viewer)
	return v != null and _clear_from(v, _eye(viewer), point)


## `viewer`'s shoulder eye for this snapshot tick: read once per viewer per snapshot tick (after every avatar has moved on
## it) and cached. Vector2.INF (it sees nothing) without a level or an avatar in the tree, and for a KIA viewer (F7).
func _eye(viewer: int) -> Vector2:
	var v: Peer = peers.get(viewer)
	if v == null or v.kia:
		return Vector2.INF
	if _eyes.has(viewer):
		return _eyes[viewer]
	var eye := Vector2.INF
	if v.avatar != null and v.avatar.is_inside_tree() and raid != null and raid.level != null:
		eye = v.avatar.global_position + v.avatar.shoulder_local()
	_eyes[viewer] = eye
	return eye


## Is `point` inside the N13 rect around `eye`, with the segment from `eye` to it clear of LineOfSight.MASK in `v`'s
## avatar's world? False for an eye of Vector2.INF.
func _clear_from(v: Peer, eye: Vector2, point: Vector2) -> bool:
	if eye == Vector2.INF or v.avatar == null or not v.avatar.is_inside_tree() or not _rect_at(eye).has_point(point):
		return false
	_ray.from = eye
	_ray.to = point
	return v.avatar.get_world_2d().direct_space_state.intersect_ray(_ray).is_empty()


## The snapshot for `viewer`: [server tick, ack seq, own movement state, puppet entries, own combat state (HP, ammo,
## reload, slot: Player.combat_state), mob entries, body entries]. Only relevant avatars, mobs and bodies are listed (a
## KIA avatar and a dead mob never are; a dead mob's body entry begins where its mob entry ends); an entity listed in
## this viewer's last snapshot that is not listed now gets it a GONE first, in its own namespace (S3, S4). R4: a
## snapshot over SNAPSHOT_BUDGET bytes is cut to fit (_cut_to_budget); a mob or body dropped by the cut is not listed,
## so one the viewer knew gets the same GONE as one that left its sight, and it re-enters like a re-sighting.
func snapshot_for(viewer: int) -> Array:
	var me: Peer = peers[viewer]
	var others := []
	var now := {}
	for p: Peer in peers.values():
		if p.id != viewer and relevant(viewer, p.id):
			others.append(p.avatar.puppet_entry(p.id))
			now[p.id] = true
	for id: int in me.known:
		if not now.has(id):
			_emit(viewer, NetEvent.gone(tick, id))
	me.known = now
	var mob_list := []
	var body_list := []
	for mid in range(1, mobs.count() + 1):
		var m := mobs.mob(mid)
		if m == null:
			continue
		if m.state != Mob.State.DEAD:
			if mob_relevant(viewer, mid):
				mob_list.append(NetMobs.entry(mid, m))
			continue
		var bid := mobs.body_of(mid)
		if bid > 0 and body_relevant(viewer, bid):
			body_list.append(mobs.body_entry(bid))
	var s := [tick, me.ack, me.avatar.get_move_state(), others, me.avatar.combat_state(), mob_list, body_list]
	var size := var_to_bytes(s).size()
	if OS.is_debug_build():
		snapshot_uncut_max = maxi(snapshot_uncut_max, size)
	if size > SNAPSHOT_BUDGET:
		_cut_to_budget(s, me.avatar.global_position, size - SNAPSHOT_BUDGET)
	var now_mobs := {}
	var now_bodies := {}
	for e: Array in s[5]:
		now_mobs[int(e[0])] = true
	for e: Array in s[6]:
		now_bodies[int(e[0])] = true
	for mid: int in me.known_mobs:
		if not now_mobs.has(mid):
			_emit(viewer, NetEvent.gone(tick, mid, NetEvent.NS_MOB))
	for bid: int in me.known_bodies:
		if not now_bodies.has(bid):
			_emit(viewer, NetEvent.gone(tick, bid, NetEvent.NS_BODY))
	me.known_mobs = now_mobs
	me.known_bodies = now_bodies
	me.sent.append([tick, me.ack, s[2]])
	if me.sent.size() > SENT_RECORD:
		me.sent.pop_front()
	return s


## R4: drop snapshot `s`'s mob and body entries (s[5], s[6]) farthest from `from` (the viewer's avatar) first until
## `over` bytes are gone; the avatars and the own state are never dropped. An Array encodes each element as itself, so
## an entry's own var_to_bytes size is exactly what it adds. Surviving entries keep their id order. Counted in
## snapshots_cut and snapshot_drops (debug builds). If even every mob and body entry is not enough, the snapshot stays
## over budget (the S4.5 check reports it).
func _cut_to_budget(s: Array, from: Vector2, over: int) -> void:
	var order := [] # [distance squared, list index (5 or 6), index in that list]
	for li: int in [5, 6]:
		var list: Array = s[li]
		for i in list.size():
			order.append([from.distance_squared_to(list[i][2]), li, i])
	order.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var drop := {5: {}, 6: {}}
	var dropped := 0
	for o: Array in order:
		if over <= 0:
			break
		var li: int = o[1]
		over -= var_to_bytes(s[li][o[2]]).size()
		drop[li][o[2]] = true
		dropped += 1
	for li: int in [5, 6]:
		var kept := []
		var list: Array = s[li]
		for i in list.size():
			if not drop[li].has(i):
				kept.append(list[i])
		s[li] = kept
	if OS.is_debug_build():
		snapshots_cut += 1
		snapshot_drops += dropped


## S4.5 (debug builds only): count one snapshot's var_to_bytes size in the run's size record (snapshot_hist).
func note_snapshot(payload: Array) -> void:
	if not OS.is_debug_build():
		return
	var size := var_to_bytes(payload).size()
	if snapshot_hist.is_empty():
		snapshot_hist.resize(SIZE_BUCKETS + 1)
	snapshot_hist[mini(size, SIZE_BUCKETS)] += 1
	snapshot_count += 1
	snapshot_max = maxi(snapshot_max, size)


## The q-quantile (0..1) of the sizes in histogram `hist` holding `count` sizes: the size at index int(count * q) of
## the sorted sizes (clamped), as NetHarness.percentile picks it; 0 when empty.
static func size_percentile(hist: PackedInt32Array, count: int, q: float) -> int:
	if count <= 0:
		return 0
	var k := clampi(int(count * q), 0, count - 1)
	var seen := 0
	for size in hist.size():
		seen += hist[size]
		if seen > k:
			return size
	return hist.size() - 1


## The server's position of `id`'s avatar at `server_tick` (fractional ticks interpolate), or null when not recorded.
func position_at(id: int, server_tick: float) -> Variant:
	var p: Peer = peers.get(id)
	if p == null:
		return null
	var t0 := floori(server_tick)
	if not p.history.has(t0):
		return null
	var a: Vector2 = p.history[t0]
	var frac := server_tick - t0
	if frac <= 0.0:
		return a
	if not p.history.has(t0 + 1):
		return null
	return a.lerp(p.history[t0 + 1], frac)
