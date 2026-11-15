class_name Raid
extends Node
## Raid rules for one run: countdown timer, extract zones, the power switch
## that opens the conditional extract, and the end-of-raid result screen.
## All outcome decisions live here so this can move to the server later.

signal ended(outcome: Outcome)

enum Outcome { NONE, EXTRACTED, MIA, KIA }

## Hard cap of a normal raid in seconds (20 min). Time out is MIA.
const NORMAL_DURATION := 1200.0
## Hard cap of a raid on a boss derelict (the captain's bridge fight) in seconds (30 min).
const BOSS_DURATION := 1800.0

## Raid length in seconds. Defaults to the normal cap; a level with the captain's lair raises it to BOSS_DURATION
## (see duration_for) when the map is built, before the events and HUD read it.
@export var raid_duration := NORMAL_DURATION
## Seconds standing in an open zone to extract.
@export var extract_time := 8.0
## Remaining time after pressing the debug short-timer key (T).
@export var debug_short_time := 30.0
## Damage dealt by the debug hurt key (K).
@export var debug_damage := 10.0
@export var level_path: NodePath
@export var player_path: NodePath

var time_left := 0.0
var extract_progress := 0.0 # seconds stood in the current zone
var current_zone: ExtractZone
var outcome := Outcome.NONE
var extracted_at := ""
var extracted_kind := ""
## The line-of-sight fog (#98): hidden extracts are revealed once it has seen their tiles. Null = no fog, all revealed.
var fog: FogOfWar
var zones: Array[ExtractZone] = []
var power_switch: PowerSwitch
## Seeded raid event (#107); built with the extracts.
var events: RaidEvents

## XP decided here, in the simulation (#53): kills so far, then the total once the raid ends.
var kill_xp := 0
var kills := 0
var xp_earned := 0
## Levels the profile gains from xp_earned (known when the result shows; Main applies the XP).
var levels_gained := 0
var level_after := 1

var _level: Level
var _player: Player
var _result_layer: CanvasLayer
const RESULT_MARGIN := 40.0 # px each side of the result text, so it wraps at 560 wide


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # keeps R-to-restart alive while paused
	add_to_group(&"raid") # mobs report their deaths here
	time_left = raid_duration
	_level = get_node(level_path) as Level
	_player = get_node(player_path) as Player
	_player.damaged.connect(_on_player_damaged)
	_player.died.connect(_on_player_died)
	# Don't rely on sibling _ready order: build once the level says its map exists.
	if _level.is_built:
		_build_extracts()
	else:
		_level.map_built.connect(_build_extracts, CONNECT_ONE_SHOT)


## The hard cap for a raid on `level`: BOSS_DURATION when it has the captain's lair, else NORMAL_DURATION.
static func duration_for(level: Level) -> float:
	return BOSS_DURATION if level != null and level.has_lair() else NORMAL_DURATION


func _build_extracts() -> void:
	if raid_duration == NORMAL_DURATION: # not overridden by a caller: the level decides
		raid_duration = duration_for(_level)
		time_left = raid_duration
	for e in _level.extracts:
		var z := ExtractZone.new()
		z.setup(e.name, e.rect, e.conditional, e.get("kind", ""), e.get("hidden", false))
		_level.add_child(z)
		zones.append(z)
	power_switch = PowerSwitch.new()
	power_switch.position = _level.power_switch_pos
	_level.add_child(power_switch)
	power_switch.flipped.connect(_on_power_flipped)
	events = RaidEvents.new()
	events.name = "RaidEvents"
	add_child(events)
	events.setup(self, _level, _player)


## A mob died: tally its XP (called by Mob through the "raid" group).
func register_kill(xp: int) -> void:
	if is_over():
		return
	kills += 1
	kill_xp += xp


## The interact key: flips the power switch, else pays the smuggler when standing in its zone.
## Returns true if it did either. Decided here, in the simulation (#98).
func try_interact() -> bool:
	Profile.get_current() # loads the profile when the raid was started without one (the interact key is the only caller)
	_update_zones()
	if power_switch.try_flip():
		return true
	for z in zones:
		if z.kind == "smuggler" and not z.is_open and not z.sealed and z.has_player():
			return _pay_smuggler(z)
	return false


func _pay_smuggler(z: ExtractZone) -> bool:
	var profile := Profile.get_current()
	if profile.credits < ExtractZone.SMUGGLER_FEE:
		return false
	profile.credits -= ExtractZone.SMUGGLER_FEE
	profile.save() # saved at once: quitting or dying does not refund the fee
	z.credits_have = profile.credits
	z.open()
	Sfx.play(&"power_switch")
	return true


## Names of the extracts the player knows about: every one except hidden ones not yet seen.
func revealed_extracts() -> Array[String]:
	var out: Array[String] = []
	for z in zones:
		if z.revealed:
			out.append(z.zone_name)
	return out


func _update_zones() -> void:
	# Never loads the profile itself: Main decides whether a raid has one (RoomHistory keys off Profile.current).
	var credits := Profile.current.credits if Profile.current != null else 0
	var seen := fog.seen_memory() if fog != null and fog.enabled else PackedByteArray()
	for z in zones:
		z.credits_have = credits
		if z.revealed:
			continue
		if seen.is_empty() or _any_seen(seen, z):
			z.reveal()


func _any_seen(seen: PackedByteArray, z: ExtractZone) -> bool:
	var t := float(Level.TILE)
	var x0 := maxi(int(floorf(z.position.x / t)), 0)
	var y0 := maxi(int(floorf(z.position.y / t)), 0)
	var x1 := mini(int(ceilf((z.position.x + z.size.x) / t)), Level.W)
	var y1 := mini(int(ceilf((z.position.y + z.size.y) / t)), Level.H)
	for y in range(y0, y1):
		for x in range(x0, x1):
			if seen[y * Level.W + x]:
				return true
	return false


func extract_fraction() -> float:
	return clampf(extract_progress / extract_time, 0.0, 1.0)


func is_over() -> bool:
	return outcome != Outcome.NONE


func _unhandled_input(event: InputEvent) -> void:
	if is_over():
		if event.is_action_pressed("restart"):
			get_viewport().set_input_as_handled()
			if DebugGate.on() and event is InputEventKey and event.shift_pressed:
				restart() # debug: straight back into a raid
			else:
				to_stash()
		return
	if event.is_action_pressed("interact"):
		try_interact()
	elif not DebugGate.on():
		return
	elif event.is_action_pressed("debug_event"):
		events.force((events.kind % 4 + 1) as RaidEvents.Kind) # cycles blackout, surge, breach, supply
	elif event.is_action_pressed("debug_damage"):
		_player.take_damage(debug_damage)
	elif event.is_action_pressed("debug_short_timer"):
		time_left = minf(time_left, debug_short_time)


func _physics_process(delta: float) -> void:
	if is_over():
		return
	if time_left <= 0.0:
		# Timed out last tick and nothing killed the player since: MIA. Resolving one tick
		# late lets a lethal hit in the expiry frame (processed after us) win as KIA.
		_end(Outcome.MIA)
		return
	_update_zones()
	var before := time_left
	time_left = maxf(time_left - delta, 0.0)
	_timer_sounds(before, time_left)
	if events != null:
		events.tick(delta)
	if time_left <= 0.0:
		return

	var zone := _zone_with_player()
	if zone != current_zone:
		_reset_progress()
		current_zone = zone
	if current_zone != null:
		var was := extract_progress
		extract_progress += delta
		if floorf(extract_progress) > floorf(was) and extract_progress < extract_time:
			Sfx.play(&"extract_tick")
		current_zone.progress = extract_fraction()
		if extract_progress >= extract_time:
			extracted_at = current_zone.zone_name
			extracted_kind = current_zone.kind
			if extracted_kind == "oneshot":
				current_zone.seal()
			_end(Outcome.EXTRACTED)


## Warning on entering the last minute, then one tick per second for the last 10 s.
func _timer_sounds(before: float, after: float) -> void:
	if before > 60.0 and after <= 60.0:
		Sfx.play(&"timer_warning")
	for k in range(10, 0, -1):
		if before > k and after <= k:
			Sfx.play(&"timer_tick")
			return


func restart() -> void:
	HitchLog.note("scene change: restart")
	Sfx.stop_all() # the sting must not carry into the new raid
	get_tree().paused = false
	get_tree().reload_current_scene()


## Result screen continue: go to the between-raid stash screen.
func to_stash() -> void:
	HitchLog.note("scene change: stash")
	Sfx.stop_all()
	get_tree().paused = false
	if ShipState.raid_from_space: # started from a derelict dock (#157): back to space beside it
		ShipState.raid_from_space = false
		get_tree().change_scene_to_file(SpaceMap.SPACE_SCENE)
		return
	get_tree().change_scene_to_file("res://scenes/stash_screen.tscn")


func _zone_with_player() -> ExtractZone:
	for z in zones:
		if z.is_open and z.has_player():
			return z
	return null


func _reset_progress() -> void:
	extract_progress = 0.0
	if current_zone != null:
		current_zone.progress = 0.0


func _on_player_damaged(_amount: float) -> void:
	if current_zone != null and extract_progress > 0.0:
		_reset_progress()


## Death wins over a same-frame timer expiry; _end resolves the outcome once.
func _on_player_died() -> void:
	_drop_body()
	_end(Outcome.KIA)


## The dead player's raid inventory (not the pouch) stays in the level as a lootable body (#5).
func _drop_body() -> void:
	var body := LootContainer.player_body(_player.inventory)
	_strip_armor_into(body)
	_level.add_child(body)
	body.global_position = _player.global_position


## Worn armor comes off into the body (#14): death drops everything you wore, like the bag. The body grows rows
## if a piece doesn't fit, so nothing is lost.
func _strip_armor_into(body: LootContainer) -> void:
	if _player.armor == null:
		return
	for slot in ArmorSet.SLOTS:
		var s := _player.armor.take_off(slot)
		if s == null:
			continue
		if body.inventory == null:
			body.inventory = Inventory.new(10, 6)
		while not body.inventory.auto_place(s):
			body.inventory.resize(body.inventory.width, body.inventory.height + 1)


func _on_power_flipped() -> void:
	HitchLog.note("power flipped")
	for z in zones:
		if z.conditional:
			z.open()
	events.restore_power()


func _end(o: Outcome) -> void:
	if is_over():
		return
	outcome = o
	HitchLog.note("raid end %d" % o)
	_settle_xp()
	Sfx.play(&"extract_success" if o == Outcome.EXTRACTED else &"sting")
	get_tree().paused = true
	MouseCapture.release() # result screen is not gameplay: show the OS cursor (#55)
	_show_result()
	ended.emit(o)


## Kill XP always counts (death included); an extract adds 50 + 10% of the bag's value. The profile applies it.
func _settle_xp() -> void:
	xp_earned = kill_xp
	if outcome == Outcome.EXTRACTED:
		xp_earned += Profile.extract_xp(_player.inventory)
	var profile := Profile.get_current()
	var before := Profile.level_for_xp(profile.xp)
	level_after = Profile.level_for_xp(profile.xp + xp_earned)
	levels_gained = level_after - before


func xp_text() -> String:
	var t := "+%d XP" % xp_earned
	if levels_gained > 0:
		t += "\nLEVEL UP! Level %d" % level_after
	return t


func _show_result() -> void:
	_result_layer = CanvasLayer.new()
	_result_layer.layer = 10
	add_child(_result_layer)
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.75)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_result_layer.add_child(bg)

	var title: String
	var detail: String
	var col: Color
	match outcome:
		Outcome.EXTRACTED:
			title = "EXTRACTED"
			detail = result_detail()
			col = Color(0.3, 1.0, 0.5)
		Outcome.MIA:
			title = "MISSING IN ACTION"
			detail = "The raid timer ran out. Everything is lost."
			col = Color(1.0, 0.7, 0.25)
		_:
			title = "KILLED IN ACTION"
			detail = "You died. Everything is lost."
			col = Color(1.0, 0.3, 0.25)

	var label := Label.new()
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.offset_left = RESULT_MARGIN # side margins plus word wrap keep long lines on the 640x360 screen (#185)
	label.offset_right = -RESULT_MARGIN
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", col)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 3)
	var event_line := events.result_text() if events != null else ""
	if event_line != "":
		detail += "\n" + event_line
	label.text = "%s\n\n%s\n\n%s\n\nR to continue (stash)" % [title, detail, xp_text()]
	label.name = "ResultLabel"
	_result_layer.add_child(label)


## How you left, for the result screen.
func result_detail() -> String:
	var how: String = {"open": "an open exit", "conditional": "the powered exit",
		"smuggler": "the smuggler (paid %d cr)" % ExtractZone.SMUGGLER_FEE,
		"oneshot": "a one-shot exit (now sealed)"}.get(extracted_kind, "an exit")
	return "Exited via %s, %s, with %s left. You keep everything." % [extracted_at, how, format_time(time_left)]


static func format_time(seconds: float) -> String:
	var s := int(ceilf(seconds))
	return "%02d:%02d" % [s / 60, s % 60]
