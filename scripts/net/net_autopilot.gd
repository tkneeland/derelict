class_name NetAutopilot
extends RefCounted
## Debug autopilot (#269, #36 S7; design.md "Full networked raid test"): a client that plays itself, in debug builds only.
## It drives its own avatar ONLY by writing the ordinary input frame the client sends (`client.input_override`: axes,
## buttons, aim). It never sets a position, velocity, HP, inventory, outcome or result, calls no server code and sends
## no message of its own, so the server's rules (damage, KIA, the 8 s extract) are the only judges of what it did.
## Hunt (--net-autopilot-hunt): once a puppet exists (the server only sends an avatar in this peer's sight), aim at the
## nearest puppet's body centre, hold a stand-off distance, fire (the pistol is semi-auto: the trigger is pulsed so each
## press is a fresh edge) and reload on an empty magazine. It ends once a target was seen and no puppet has existed for
## GONE_TICKS ticks. Route (--net-autopilot-route <file>): closed-loop waypoint following on the predicted avatar's
## position; after the last waypoint the avatar stands still. Route file (JSON, tests/data/net_route_4242.json):
##   {"seed": int, "zone": the target extract's name, "tick_budget": ticks the in-process test allows,
##    "waypoints": [{"x": tile, "y": tile, "jump": bool, "up": bool, "down": bool}, ...]} (optional per waypoint: "gap",
##    "door")
## A waypoint is a standing tile (16 px tiles; the feet end at its bottom centre). Each segment steers move_x toward
## the next waypoint, holds the jump button when `jump` (a fresh press while grounded and the waypoint is still above the
## feet; with `"gap": true`, a same-level running jump, at every landing), holds up (a ladder climb) when
## `up` and down (a ladder climb down) when `down`; a segment ends when the feet are within REACH_X_PX and REACH_Y_PX and
## the avatar is off any ladder (a `jump` segment also ends standing on a floor above its waypoint at its column). Standing
## at a waypoint's column above it (outside a `down` segment), it drops through the one-way platform there (S + jump).
## A waypoint with `"door": true` is a door step: once there, the avatar stands still and sends the raid intent the E key
## sends for a door (RaidIntents.DOOR, open: true, naming the nearest door in the server's door entries within
## DOOR_REACH_PX), again every DOOR_RESEND_TICKS while the entry shows it closed, and moves on once the entry shows it
## open. It is the ordinary player intent: the server checks reach, sight and state as for anyone.

const GONE_TICKS := 30
const REACH_X_PX := 5.0
const REACH_Y_PX := 12.0
## Hunt: keep at least this far (px) from the target horizontally so a shot starts clear of its body.
const STAND_OFF_PX := 48.0
## Hunt: the trigger is held this many ticks, released this many, and so on (each hold is a fresh press edge).
const FIRE_HOLD_TICKS := 2
const FIRE_GAP_TICKS := 4
## A door step: the intent reach (Door.INTERACT_RANGE) and how often the open intent is repeated.
const DOOR_REACH_PX := 24.0
const DOOR_RESEND_TICKS := 30

var client: NetClient
var raid: NetRaid
var hunt := false
var waypoints: Array = []
## "hunt", "route" or "done".
var phase := "done"
## Index of the waypoint the route is heading for.
var wp := 0
var _seen_target := false
var _gone_ticks := 0
var _pulse := 0
var _door_cooldown := 0


## The route file at `path` (res:// or absolute) as a Dictionary, or {} when it is missing or not a route.
static func load_route(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or not (data as Dictionary).get("waypoints") is Array:
		return {}
	return data


func setup(p_raid: NetRaid, p_hunt: bool, route: Dictionary) -> void:
	raid = p_raid
	client = p_raid.client
	hunt = p_hunt
	waypoints = route.get("waypoints", []) as Array
	wp = 0
	phase = "hunt" if hunt else ("route" if not waypoints.is_empty() else "done")


## One physics tick: write this tick's input frame.
func tick() -> void:
	var f := client.input_override
	f.move_x = 0.0
	f.move_y = 0.0
	f.buttons = 0
	match phase:
		"hunt":
			_hunt(f)
		"route":
			_route(f)


func _nearest_puppet() -> Player:
	var best: Player = null
	var best_d := INF
	for p: Player in client.puppets.values():
		if not is_instance_valid(p):
			continue
		var d := p.global_position.distance_squared_to(client.local.global_position)
		if d < best_d:
			best_d = d
			best = p
	return best


func _hunt(f: NetInput) -> void:
	var t := _nearest_puppet()
	if t == null:
		_pulse = 0
		if _seen_target:
			_gone_ticks += 1
			if _gone_ticks >= GONE_TICKS:
				phase = "route" if not waypoints.is_empty() else "done"
		return
	_seen_target = true
	_gone_ticks = 0
	var me := client.local
	f.aim = NetInput.aim_toward(t.damage_center(), me.global_position + me.shoulder_local(), f.aim)
	var dx := me.global_position.x - t.global_position.x
	if absf(dx) < STAND_OFF_PX:
		f.move_x = 1.0 if dx >= 0.0 else -1.0
	if me.ammo <= 0:
		if not me.reloading:
			f.buttons |= NetInput.RELOAD_PRESSED
		return
	var phase_tick := _pulse % (FIRE_HOLD_TICKS + FIRE_GAP_TICKS)
	if phase_tick < FIRE_HOLD_TICKS:
		f.buttons |= NetInput.FIRE_HELD
		if phase_tick == 0:
			f.buttons |= NetInput.FIRE_PRESSED
	_pulse += 1


func _route(f: NetInput) -> void:
	if wp >= waypoints.size():
		phase = "done"
		return
	var w: Dictionary = waypoints[wp]
	var goal := Vector2((float(w.x) + 0.5) * Level.TILE, (float(w.y) + 1.0) * Level.TILE)
	var me := client.local
	var d := goal - me.global_position
	# A ladder segment ends only off the ladder: a climber that stops a rung above the floor hangs there, and the next
	# walk segment's move_x alone never lets go of the ladder (Player._ladder_physics).
	# A jump segment also ends standing ABOVE its waypoint at its column: the jump landed on a higher ledge there (the
	# probe's standing tile is under it), and the route goes on from the higher floor.
	var reached_y := absf(d.y) <= REACH_Y_PX or (bool(w.get("jump", false)) and d.y > 0.0 and me.is_on_floor())
	if absf(d.x) <= REACH_X_PX and reached_y and not me.on_ladder:
		if not bool(w.get("door", false)) or _door_step():
			wp += 1
			_door_cooldown = 0
		return # stand still for this tick; the next segment starts on the next
	if me.is_on_floor() and absf(d.x) <= REACH_X_PX and d.y > REACH_Y_PX and not bool(w.get("down", false)):
		# The waypoint is under the floor the avatar stands on (a jump landed on a one-way platform above it): drop
		# through as a player does, S + jump. On solid floor this does nothing and the route test reports it stale.
		f.move_y = 1.0
		f.buttons |= NetInput.DOWN_HELD | NetInput.JUMP_HELD | NetInput.JUMP_PRESSED
		return
	if absf(d.x) > REACH_X_PX * 0.5:
		f.move_x = signf(d.x)
	if bool(w.get("jump", false)):
		f.buttons |= NetInput.JUMP_HELD
		# A fresh press only while the waypoint is still above the feet (or across a same-level gap): pressing again on
		# the ledge reached would hop onto whatever is higher still.
		if me.is_on_floor() and (d.y < -REACH_Y_PX * 0.5 or bool(w.get("gap", false))):
			f.buttons |= NetInput.JUMP_PRESSED
	if bool(w.get("up", false)):
		f.move_y = -1.0
		f.buttons |= NetInput.UP_HELD # held only: W pressed off a ladder is a jump
	if bool(w.get("down", false)):
		f.move_y = 1.0
		f.buttons |= NetInput.DOWN_HELD


## The door step at the current waypoint: true once the server's door entry shows the nearest door open.
func _door_step() -> bool:
	var best: Array = []
	var best_d := DOOR_REACH_PX
	for e: Array in client.doors.values():
		var dist := (e[2] as Vector2).distance_to(client.local.global_position)
		if dist <= best_d:
			best_d = dist
			best = e
	if best.is_empty():
		return false # not in sight yet: wait
	var state := int(best[1])
	if state == NetDoors.OPEN or state == NetDoors.BROKEN:
		return true
	_door_cooldown -= 1
	if _door_cooldown <= 0:
		_door_cooldown = DOOR_RESEND_TICKS
		raid.send_raid_intent({"action": RaidIntents.DOOR, "door": int(best[0]), "open": true})
	return false
