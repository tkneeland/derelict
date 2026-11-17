class_name NetServer
extends RefCounted
## The dedicated server's side of a networked raid (#154, design.md "Networking"). NetRaid owns the nodes and the RPCs;
## this holds the per-peer input buffers (N3), steps every avatar once per physics tick (movement, then combat from the
## same frame: #264), builds each peer's snapshot through relevant() (N7), turns shots, hits, damage and deaths into N11
## events (sent through NetRaid._send, N7a), rolls the salted spread (N12) and arms every avatar with the fixed kit
## (N15). It never reads the global Input or the local profile.

## 2^32: the divisor turning a 32-bit hash word into a roll in [0, 1).
const U32_RANGE := 4294967296.0
## Snapshots go out every SNAPSHOT_EVERY ticks (60 Hz / 3 = 20 Hz).
const SNAPSHOT_EVERY := 3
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
	## The body left where it died (a LootContainer holding its kit minus the pouch; looting it is S5).
	var body: LootContainer
	## N7a test record: [server tick, kind, deep copy of payload] for every payload sent to this peer (debug builds with
	## NetRaid.capture_outbox only), the last OUTBOX_TICKS ticks.
	var outbox: Array = []


## The raid this server runs (null in unit tests).
var raid: NetRaid
var tick := 0
var peers := {} # peer id -> Peer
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


func _init(owner: NetRaid) -> void:
	raid = owner


## A peer joined: give it an avatar at the spawn. A SERVER avatar's spread, shots, damage and death are wired to this
## server (N11, N12).
func add_peer(id: int, avatar: Player, remote := true) -> void:
	var p := Peer.new()
	p.id = id
	p.avatar = avatar
	p.remote = remote
	peers[id] = p
	if avatar != null and avatar.net_role == Player.NetRole.SERVER:
		avatar.spread_provider = _spread_offset.bind(id)
		avatar.projectile_spawned.connect(_on_projectile.bind(id))
		avatar.damaged.connect(_on_damaged.bind(id))
		avatar.died.connect(_on_died.bind(id))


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


## Send one N11 event to `viewer` through NetRaid._send (no-op without a raid: unit tests).
func _emit(viewer: int, ev: Array) -> void:
	if raid != null:
		raid._send(viewer, &"event", ev)


## A SERVER avatar fired: name the bullet and tell every peer that may know the shooter (N11 spawn; relevant() is
## all-true until S3).
func _on_projectile(b: Projectile, id: int) -> void:
	bullets += 1
	var bullet_id := bullets
	var p: Peer = peers.get(id)
	b.ended.connect(_on_bullet_ended.bind(bullet_id))
	var ev := NetEvent.bullet_spawn(tick, bullet_id, id, p.current_seq if p != null else 0, b.global_position, b.velocity)
	for viewer: int in peers:
		if relevant(viewer, id):
			_emit(viewer, ev)


func _on_bullet_ended(hit: bool, bullet_id: int) -> void:
	var ev := NetEvent.bullet_end(tick, bullet_id, hit)
	for viewer: int in peers:
		_emit(viewer, ev)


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


func remove_peer(id: int) -> Player:
	var p: Peer = peers.get(id)
	peers.erase(id)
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
	for p: Peer in peers.values():
		var f := next_frame(p)
		if p.kia:
			continue
		p.current_seq = f.seq
		p.avatar.step_movement(f, delta)
		p.avatar.step_combat(f, delta)
		p.history[tick] = p.avatar.global_position
		p.history.erase(tick - HISTORY_TICKS)
	return tick % SNAPSHOT_EVERY == 0


## Interest management (N7): may `viewer` know about `entity`? Slice 1: every avatar is relevant.
func relevant(_viewer: int, _entity: int) -> bool:
	return true


## The snapshot for `viewer`: [server tick, ack seq, own movement state, puppet entries, own combat state (HP, ammo,
## reload, slot: Player.combat_state)]. A KIA avatar is in nobody's puppet entries.
func snapshot_for(viewer: int) -> Array:
	var me: Peer = peers[viewer]
	var others := []
	for p: Peer in peers.values():
		if p.id != viewer and not p.kia and relevant(viewer, p.id):
			others.append(p.avatar.puppet_entry(p.id))
	var s := [tick, me.ack, me.avatar.get_move_state(), others, me.avatar.combat_state()]
	me.sent.append([tick, me.ack, s[2]])
	if me.sent.size() > SENT_RECORD:
		me.sent.pop_front()
	return s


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
