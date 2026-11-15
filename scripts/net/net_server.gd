class_name NetServer
extends RefCounted
## The dedicated server's side of a networked raid (#154, design.md "Networking"). NetRaid owns the nodes and the RPCs;
## this holds the per-peer input buffers (N3), steps every avatar once per physics tick and builds each peer's
## snapshot through relevant() (N7). It never reads the global Input.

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


## The raid this server runs (null in unit tests).
var raid: NetRaid
var tick := 0
var peers := {} # peer id -> Peer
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


## A peer joined: give it an avatar at the spawn.
func add_peer(id: int, avatar: Player, remote := true) -> void:
	var p := Peer.new()
	p.id = id
	p.avatar = avatar
	p.remote = remote
	peers[id] = p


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


## One server physics tick: step every avatar on its next frame, record history, and return true when snapshots go out.
func step(delta: float) -> bool:
	tick += 1
	for p: Peer in peers.values():
		var f := next_frame(p)
		p.avatar.step_movement(f, delta)
		p.history[tick] = p.avatar.global_position
		p.history.erase(tick - HISTORY_TICKS)
	return tick % SNAPSHOT_EVERY == 0


## Interest management (N7): may `viewer` know about `entity`? Slice 1: every avatar is relevant.
func relevant(_viewer: int, _entity: int) -> bool:
	return true


## The snapshot for `viewer`: [server tick, ack seq, own movement state, puppet entries].
func snapshot_for(viewer: int) -> Array:
	var me: Peer = peers[viewer]
	var others := []
	for p: Peer in peers.values():
		if p.id != viewer and relevant(viewer, p.id):
			others.append(p.avatar.puppet_entry(p.id))
	var s := [tick, me.ack, me.avatar.get_move_state(), others]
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
