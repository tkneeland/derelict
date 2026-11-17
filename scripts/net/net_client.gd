class_name NetClient
extends RefCounted
## A client's side of a networked raid (#154, design.md "Networking"): sends input frames (N2, N3), predicts its own
## avatar and reconciles it against the newest snapshot (N4), and draws the other players as puppets interpolated
## INTERP_DELAY_TICKS in the past (N5). NetRaid owns the nodes and the RPCs and calls tick() once per physics tick.

## Frames per input packet: the last few unacked ones, so a lost packet costs nothing.
const SEND_FRAMES := 4
## Remote avatars are drawn this far in the past: 100 ms, two snapshot intervals (a tunable default).
const INTERP_DELAY_TICKS := 6.0
## Reconciliation tolerance: a prediction within this of the server's (and with equal flags) is kept.
const RECONCILE_EPSILON := 0.01
## A correction moving the drawn avatar more than this is shown as a decaying offset; past SNAP_PX it snaps.
const VISIBLE_CORRECTION_PX := 0.5
const SNAP_PX := 64.0
const CORRECTION_DECAY_SEC := 0.1
## Ring buffer sizes (test record), about 10 s of ticks.
const RECORD_TICKS := 600
const MAX_SNAPSHOTS := 32
## Unacked frames kept (and replayed) at most; older ones are dropped if acks stop.
const MAX_PENDING := 120
## The estimated server tick is pulled back when it runs this far ahead of the newest snapshot.
const EST_MAX_LEAD := 3

var raid: NetRaid
var local: Player
var puppets := {} # peer id -> Player
var seq := 0
## Frames sent but not yet acked, oldest first.
var pending: Array[NetInput] = []
## seq -> predicted movement state after that frame (overwritten by replays), the last RECORD_TICKS frames.
var predicted := {}
## Tests: when set, used as this tick's input instead of the global Input. pause_sending stops the input packets.
var input_override: NetInput
var pause_sending := false
## The newest snapshot not yet reconciled, stored by the RPC handler (older ones are dropped).
var _newest: Array = []
var newest_tick := -1
## Snapshots kept for puppet interpolation: [server tick, {peer id: entry}], ascending.
var _snaps: Array = []
## peer id -> the newest snapshot tick that listed it: a puppet is removed only once the render time has passed this.
var last_seen := {}
## Estimated current server tick, advanced each tick and pulled to the snapshots.
var est_tick := -1.0
var client_tick := 0
var snapshots_seen := 0
var corrections := 0
var starved_ticks := 0
## Per client tick: [client tick, rendered server tick, {peer id: drawn position}] (test record).
var render_log: Array = []
## Last reconciled own position and the snapshot tick it came from.
var reconciled_tick := -1
## seq the newest reconciled snapshot acked.
var last_ack := 0
## Per reconciled snapshot: [server tick, ack, matched, position error] (test record).
var reconcile_log: Array = []
## The combat own-state of the newest snapshot (Player.combat_state: HP, ammo, reloading, reload progress, slot); empty
## until the first snapshot. Nothing draws it yet (the HUD reads it from #264's client half).
var own_combat: Array = []
## N11 events received and accepted, oldest first, the last MAX_EVENTS (test record; nothing draws them yet).
var events: Array = []
var events_received := 0
const MAX_EVENTS := 600


func _init(owner: NetRaid, avatar: Player) -> void:
	raid = owner
	local = avatar


## True when `s` is a well-formed snapshot: [tick: int, ack: int, own movement state, [puppet entry, ...], own combat
## state]. Every field is type-checked and every number finite, so nothing downstream indexes or converts a bad value.
static func valid_snapshot(s: Variant) -> bool:
	if typeof(s) != TYPE_ARRAY or (s as Array).size() != 5:
		return false
	var a: Array = s
	if typeof(a[0]) != TYPE_INT or typeof(a[1]) != TYPE_INT or not _valid_move_state(a[2]) or typeof(a[3]) != TYPE_ARRAY \
			or not _valid_combat_state(a[4]):
		return false
	for e: Variant in a[3]:
		if not _valid_puppet_entry(e):
			return false
	return true


static func _is_number(x: Variant) -> bool:
	return typeof(x) == TYPE_INT or (typeof(x) == TYPE_FLOAT and is_finite(float(x)))


static func _is_vec(x: Variant) -> bool:
	return typeof(x) == TYPE_VECTOR2 and is_finite((x as Vector2).x) and is_finite((x as Vector2).y)


## Player.get_move_state(): [position, velocity, floor, ladder, ladder x, crouching, coyote, jump buffer, ladder jump
## buffer, jumping, drop timer, platforms, weight].
static func _valid_move_state(m: Variant) -> bool:
	if typeof(m) != TYPE_ARRAY or (m as Array).size() != Player.MOVE_STATE_FIELDS:
		return false
	var a: Array = m
	for i in [0, 1]:
		if not _is_vec(a[i]):
			return false
	for i in [2, 3, 5, 9, 11]:
		if typeof(a[i]) != TYPE_BOOL:
			return false
	for i in [4, 6, 7, 8, 10, 12]:
		if not _is_number(a[i]):
			return false
	return true


## Player.combat_state(): [hp: number, ammo: int, reloading: bool, reload progress: number, slot: int].
static func _valid_combat_state(c: Variant) -> bool:
	if typeof(c) != TYPE_ARRAY or (c as Array).size() != Player.COMBAT_STATE_FIELDS:
		return false
	var a: Array = c
	return _is_number(a[0]) and typeof(a[1]) == TYPE_INT and typeof(a[2]) == TYPE_BOOL and _is_number(a[3]) \
		and typeof(a[4]) == TYPE_INT


## RPC handler side: keep a well-formed N11 event in the received log. Returns false (and keeps nothing) for a
## malformed one; the caller disconnects, as for a malformed snapshot.
func store_event(ev: Variant) -> bool:
	if not NetEvent.valid(ev):
		return false
	events.append(ev)
	if events.size() > MAX_EVENTS:
		events.pop_front()
	events_received += 1
	return true


## Player.puppet_entry(): [peer id, position, crouching, on_ladder, facing, aim, grounded, moving].
static func _valid_puppet_entry(e: Variant) -> bool:
	if typeof(e) != TYPE_ARRAY or (e as Array).size() != Player.PUPPET_FIELDS:
		return false
	var a: Array = e
	return typeof(a[0]) == TYPE_INT and _is_vec(a[1]) and typeof(a[2]) == TYPE_BOOL and typeof(a[3]) == TYPE_BOOL \
		and _is_number(a[4]) and _is_number(a[5]) and typeof(a[6]) == TYPE_BOOL and typeof(a[7]) == TYPE_BOOL


## RPC handler side: keep only the newest snapshot for reconciliation, and every snapshot's puppet entries for
## interpolation. Returns false (and stores nothing) for a malformed snapshot; a stale one is ignored and returns true.
func store_snapshot(s: Variant) -> bool:
	if not valid_snapshot(s):
		return false
	var t: int = s[0]
	if t <= newest_tick:
		return true
	newest_tick = t
	_newest = s
	own_combat = s[4]
	var entries := {}
	for e: Array in s[3]:
		entries[int(e[0])] = e
		last_seen[int(e[0])] = t
	_snaps.append([t, entries])
	if _snaps.size() > MAX_SNAPSHOTS:
		_snaps.pop_front()
	snapshots_seen += 1
	return true


## One client physics tick, in the N4 order: reconcile, sample input, step the local avatar, send; then the puppets.
func tick(delta: float) -> void:
	client_tick += 1
	_reconcile()
	var f := input_override.copy() if input_override != null else NetInput.sample_local(local)
	seq += 1
	f.seq = seq
	local.step_movement(f, delta)
	local.decay_draw_offset(delta)
	predicted[seq] = local.get_move_state()
	predicted.erase(seq - RECORD_TICKS)
	pending.append(f)
	if pending.size() > MAX_PENDING:
		pending.pop_front()
	if not pause_sending:
		var packet := []
		for g in pending.slice(maxi(pending.size() - SEND_FRAMES, 0)):
			packet.append(g.encode_v3()) # N3b: protocol 5 sends v3 frames
		raid.send_input(packet)
	_update_puppets()


func _reconcile() -> void:
	if _newest.is_empty():
		return
	var s := _newest
	_newest = []
	var ack: int = s[1]
	last_ack = ack
	var server_state: Array = s[2]
	while not pending.is_empty() and pending[0].seq <= ack:
		pending.pop_front()
	_pull_est(s[0])
	var matched := predicted.has(ack) and Player.same_move_state(predicted[ack], server_state, RECONCILE_EPSILON)
	var err := (predicted[ack][0] as Vector2).distance_to(server_state[0]) if predicted.has(ack) else INF
	reconcile_log.append([s[0], ack, matched, err])
	if reconcile_log.size() > RECORD_TICKS:
		reconcile_log.pop_front()
	if matched:
		reconciled_tick = s[0]
		return
	# Mispredicted (or nothing predicted yet): restore the server's state, replay the unacked frames silently.
	var before := local.global_position
	local.set_move_state(server_state)
	for f in pending:
		local.replay_movement(f, _physics_delta())
		predicted[f.seq] = local.get_move_state()
	corrections += 1
	reconciled_tick = s[0]
	var correction := before - local.global_position
	if correction.length() > SNAP_PX:
		local.set_draw_offset(Vector2.ZERO, 0.0)
	elif correction.length() > VISIBLE_CORRECTION_PX:
		local.set_draw_offset(local.draw_offset + correction, CORRECTION_DECAY_SEC)


func _physics_delta() -> float:
	return 1.0 / Engine.physics_ticks_per_second


func _pull_est(t: int) -> void:
	if est_tick < 0.0 or t > est_tick or est_tick > t + EST_MAX_LEAD:
		est_tick = t


## Puppets: interpolate every remote avatar at est_tick - INTERP_DELAY_TICKS between the two snapshots around it,
## holding the last pose when starved.
func _update_puppets() -> void:
	if est_tick < 0.0 or _snaps.is_empty():
		return
	est_tick += 1.0
	var render := est_tick - INTERP_DELAY_TICKS
	var newest: Array = _snaps[_snaps.size() - 1]
	var ids := {}
	var drawn := {}
	for id: int in newest[1]:
		ids[id] = true
	for id: int in puppets:
		ids[id] = true
	for id: int in ids:
		# Missing from the newest snapshot: keep drawing it (held at its last pose) until the render time has passed the
		# last snapshot that listed it, i.e. it has been missing for the whole interpolation window.
		if not newest[1].has(id) and render > float(last_seen.get(id, -1)):
			if puppets.has(id):
				raid.remove_puppet(puppets[id])
				puppets.erase(id)
			last_seen.erase(id)
			continue
		var entry := _entry_at(id, render)
		if entry.is_empty():
			continue
		var p: Player = puppets.get(id)
		if p == null:
			p = raid.spawn_puppet(id)
			puppets[id] = p
		p.apply_puppet(entry)
		drawn[id] = p.global_position
	if render > float(newest[0]):
		starved_ticks += 1
	render_log.append([client_tick, render, drawn])
	if render_log.size() > RECORD_TICKS:
		render_log.pop_front()


## Puppet entry for `id` at fractional server tick `t`: position lerped between the bracketing snapshots, the
## discrete fields from the earlier one. Before the oldest snapshot, the oldest; past the newest, the newest.
func _entry_at(id: int, t: float) -> Array:
	var prev: Array = []
	var prev_t := 0.0
	for s: Array in _snaps:
		if not s[1].has(id):
			continue
		var st := float(s[0])
		var e: Array = s[1][id]
		if st >= t:
			if prev.is_empty() or st == t:
				return e
			var out := prev.duplicate()
			out[1] = (prev[1] as Vector2).lerp(e[1], (t - prev_t) / (st - prev_t))
			return out
		prev = e
		prev_t = st
	return prev
