class_name RaidEvents
extends Node
## Raid events (#107, slice of #78). About 40% of raids roll one event from a seeded table: blackout, infestation
## surge, hull breach or supply drop. Everything is decided here, in the simulation, from the level's layout_seed;
## lights, sounds and the HUD line only present it. The Raid owns this node and ticks it; on the dedicated server NetRaid
## does (setup_server, #266).

signal announced(text: String)
signal blackout_changed(active: bool)
## Surge: the positions the extra crawlers spawn at (Main, or the server's NetRaid, instantiates them).
signal surge_spawned(positions: Array)

enum Kind { NONE, BLACKOUT, SURGE, BREACH, SUPPLY }

const EVENT_CHANCE := 0.4
const BLACKOUT_MIN := 180.0 # 3-8 min in
const BLACKOUT_MAX := 480.0
const BLACKOUT_TIME := 60.0
const SURGE_MIN := 180.0
const SURGE_MAX := 720.0
const SURGE_COUNT := 3
const SURGE_WARNING := 3.0 # the screech comes this long before the crawlers
const SURGE_MIN_DIST := 128.0
const SURGE_MAX_DIST := 640.0
const SUPPLY_MIN_DIST := 320.0
const ANNOUNCE_TIME := 6.0
const BEACON_COLOR := Color(0.4, 0.9, 1.0)

var kind := Kind.NONE
var triggered := false
var elapsed := 0.0
var trigger_at := 0.0
var announcement := ""
var announcement_left := 0.0
## Blackout state: seconds of dark left (0 when the lights are on).
var blackout_left := 0.0
var breached_zone: ExtractZone
var supply_crate: LootContainer
var beacon: PointLight2D
## Emergency lights (Darkness' PointLight2Ds); Main hands them over. Blackout hides them.
var lights: Array = []

var _raid: Raid
var _level: Level
var _player: Player
var _seed := 0
var _surge_left := -1.0
## The dedicated server's events (setup_server, #266 D3): no Raid and no local player.
var _server := false
var _origin := Callable()


# --- pure functions of the seed ------------------------------------------------------

static func _rng(seed: int, tag: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash([seed, 107, tag])
	return r


## The raid's event for this seed: NONE about 60% of the time, otherwise one of the four, evenly.
static func roll(seed: int) -> Kind:
	var r := _rng(seed, 0)
	if r.randf() >= EVENT_CHANCE:
		return Kind.NONE
	return (1 + r.randi() % 4) as Kind


## Seconds into the raid the event triggers (breach is in effect from the start; supply drops halfway).
static func trigger_time(seed: int, k: Kind, raid_duration: float) -> float:
	var r := _rng(seed, 1)
	match k:
		Kind.BLACKOUT:
			return r.randf_range(BLACKOUT_MIN, BLACKOUT_MAX)
		Kind.SURGE:
			return r.randf_range(SURGE_MIN, SURGE_MAX)
		Kind.SUPPLY:
			return raid_duration * 0.5
	return 0.0


## Which extract (index into `conditional`, one flag per extract) a hull breach closes, or -1 for none. At least one
## non-conditional extract always stays open: a conditional one may always go, a plain one only if another remains.
static func breach_index(seed: int, conditional: Array) -> int:
	var plain := conditional.count(false)
	var ok: Array[int] = []
	for i in conditional.size():
		if conditional[i] or plain >= 2:
			ok.append(i)
	if ok.is_empty():
		return -1
	return ok[_rng(seed, 2).randi() % ok.size()]


static func kind_name(k: Kind) -> String:
	match k:
		Kind.BLACKOUT:
			return "Blackout"
		Kind.SURGE:
			return "Infestation surge"
		Kind.BREACH:
			return "Hull breach"
		Kind.SUPPLY:
			return "Supply drop"
	return "None"


## True when a solid tile lies on the straight line a to b (tile-stepped; cheap and deterministic).
static func sight_blocked(level: Level, a: Vector2, b: Vector2) -> bool:
	var steps := int(a.distance_to(b) / (Level.TILE * 0.5)) + 1
	for i in range(1, steps):
		var p := a.lerp(b, float(i) / steps)
		if level.get_cell_source_id(level.local_to_map(level.to_local(p))) != -1:
			return true
	return false


# --- simulation ----------------------------------------------------------------------

func setup(raid: Raid, level: Level, player: Player) -> void:
	_raid = raid
	_level = level
	_player = player
	_seed = level.layout_seed
	kind = roll(_seed)
	trigger_at = trigger_time(_seed, kind, raid.raid_duration)
	if kind != Kind.NONE:
		_announce("EVENT: " + kind_name(kind))


## The dedicated server's events (#266, #36 S4 D3): the same seeded roll and trigger time as setup, with no Raid and no
## local player; NetRaid owns this node and ticks it. Only the infestation surge acts, its spots chosen around the point
## `origin` returns (Callable() -> Vector2) as single player chooses them around its player; a blackout (S7), hull breach
## (S6) or supply drop (S7: its announcement and beacon) triggers but does nothing yet. No sound is played here.
func setup_server(level: Level, raid_duration: float, origin: Callable) -> void:
	_server = true
	_level = level
	_origin = origin
	_seed = level.layout_seed
	kind = roll(_seed)
	trigger_at = trigger_time(_seed, kind, raid_duration)


## Debug: makes `k` the raid's event and triggers it on the next tick.
func force(k: Kind) -> void:
	kind = k
	triggered = false
	trigger_at = elapsed
	if k != Kind.NONE:
		_announce("EVENT: " + kind_name(k))


## "Event: Hull breach" for the result screen; empty on an eventless raid.
func result_text() -> String:
	return "" if kind == Kind.NONE else "Event: " + kind_name(kind)


func tick(delta: float) -> void:
	elapsed += delta
	if announcement_left > 0.0:
		announcement_left = maxf(announcement_left - delta, 0.0)
	if kind != Kind.NONE and not triggered and elapsed >= trigger_at:
		triggered = true
		_trigger()
	if blackout_left > 0.0:
		blackout_left = maxf(blackout_left - delta, 0.0)
		if blackout_left <= 0.0:
			_set_lights(true)
	if _surge_left >= 0.0:
		_surge_left -= delta
		if _surge_left < 0.0:
			_surge_left = -1.0
			surge_spawned.emit(_surge_positions())


## The power switch brings the emergency lights back early.
func restore_power() -> void:
	if blackout_left > 0.0:
		blackout_left = 0.0
		_set_lights(true)
		_announce("POWER RESTORED")


func _trigger() -> void:
	if _server and kind != Kind.SURGE:
		return # the server's blackout, breach and supply drop come with S7, S6 and S7
	match kind:
		Kind.BLACKOUT:
			blackout_left = BLACKOUT_TIME
			_set_lights(false)
			_announce("BLACKOUT: the emergency lights are down. Find the power switch.")
		Kind.SURGE:
			_surge_left = SURGE_WARNING
			if not _server:
				Sfx.play_at(&"crawler_screech", _player.global_position, 0.0, true)
			_announce("INFESTATION SURGE: something is coming.")
		Kind.BREACH:
			_breach()
		Kind.SUPPLY:
			_drop_supply()


func _set_lights(on: bool) -> void:
	for l in lights:
		if is_instance_valid(l):
			(l as Node2D).visible = on
	blackout_changed.emit(not on)


func _breach() -> void:
	if breached_zone != null:
		return
	var flags: Array = []
	for z in _raid.zones:
		# only a visible, ordinary open exit counts as the raid's guaranteed way out (#98); every other kind may go
		flags.append(z.conditional or z.concealed or not (z.kind in ["open", ""]))
	var i := breach_index(_seed, flags)
	if i < 0:
		return
	breached_zone = _raid.zones[i]
	breached_zone.breach()
	_announce("HULL BREACH: %s is sealed. Find another way out." % breached_zone.zone_name)


## Out-of-sight spots 128-640 px from the player among the level's room spawn points, in a seeded order.
func _surge_positions() -> Array:
	var cands: Array[Vector2] = []
	for src in [_level.crawler_spawns, _level.mob_spawns, _level.door_spawns, _level.crate_spawns]:
		cands.append_array(src)
	var r := _rng(_seed, 3)
	var from: Vector2 = _origin.call() if _server else _player.global_position
	var out: Array = []
	var pool := cands.filter(func(c: Vector2) -> bool:
		var d := c.distance_to(from)
		return d >= SURGE_MIN_DIST and d <= SURGE_MAX_DIST and sight_blocked(_level, from, c))
	while out.size() < SURGE_COUNT and not pool.is_empty():
		out.append(pool.pop_at(r.randi() % pool.size()))
	if out.size() < SURGE_COUNT: # a sparse map: fall back to the farthest spots even if in sight
		cands.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_to(from) > b.distance_to(from))
		for c in cands:
			if out.size() >= SURGE_COUNT:
				break
			if not out.has(c):
				out.append(c)
	return out


## A vault-tier crate in a far room, with a cyan beacon light and a map-wide beacon sound.
func _drop_supply() -> void:
	var from := _player.global_position
	var far: Array[Vector2] = []
	for c in _level.crate_spawns:
		if c.distance_to(from) >= SUPPLY_MIN_DIST:
			far.append(c)
	if far.is_empty():
		far.append_array(_level.crate_spawns)
	if far.is_empty():
		return
	var at := far[_rng(_seed, 4).randi() % far.size()]
	supply_crate = LootContainer.vault_crate(LootTable.seed_for(_level.loot_seed, 400))
	_level.add_child(supply_crate)
	supply_crate.global_position = at
	beacon = PointLight2D.new()
	beacon.texture = Darkness.radial_texture(Darkness.EMERGENCY_RADIUS * 3)
	beacon.color = BEACON_COLOR
	beacon.energy = 1.0
	_level.add_child(beacon)
	beacon.global_position = at + Vector2(0, -8)
	Sfx.play_at(&"timer_warning", at, 0.0, true)
	_announce("SUPPLY DROP: a beacon marks a crate somewhere far away.")


func _announce(text: String) -> void:
	announcement = text
	announcement_left = ANNOUNCE_TIME
	announced.emit(text)
