class_name Main
extends Node2D
## Test level wiring: places the player and the mobs (#6) at the level's spawns,
## sets camera limits and hooks shot shake. Dead mobs stay down as bodies.

const MOB_SCENE := preload("res://scenes/mob.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const SCAV_SCENE := preload("res://scenes/scavenger.tscn")
const SPITTER_SCENE := preload("res://scenes/spitter.tscn")
const BRUTE_SCENE := preload("res://scenes/brute.tscn")
const MOTH_SCENE := preload("res://scenes/vent_moth.tscn")
const CAPTAIN_SCENE := preload("res://scenes/captain.tscn")
const STALKER_SCENE := preload("res://scenes/stalker.tscn")

@onready var level: Level = $Level
@onready var player: Player = $Player
@onready var camera: GameCamera = $GameCamera
## The infested captain in its lair (#34); null on a map with no lair.
var captain: Captain
## True when this is the profile's guided first raid (#103): a fixed lit 3x2 map, 2 weak gunners and tutorial prompts.
var guided := false
## The raid's stalker (#141); null in most raids.
var stalker: Stalker


## Runs before the children are ready: the level is assembled (#35) from a fresh seed, avoiding last raid's rooms,
## or, while the profile's tutorial is pending, as the fixed guided map (#103).
func _enter_tree() -> void:
	var lv := get_node("Level") as Level
	guided = GuidedRaid.wanted(Profile.current)
	if guided:
		GuidedRaid.configure(lv)
		return
	lv.layout_seed = randi()
	lv.avoid_rooms = RoomHistory.last()


func _ready() -> void:
	if not guided: # the guided map never counts as last raid's rooms
		RoomHistory.remember(level.room_ids) # saved with the profile by mark_raid_started below
	# Carried kg drives player.weight. After the stash screen, the profile's loadout is the raid inventory.
	player.inventory = Profile.current.loadout if Profile.current != null else Inventory.new()
	if Profile.current != null:
		Profile.current.mark_raid_started() # quitting from here counts as a death (resolved by Boot)
	Sfx.watch_inventory(player.inventory)
	# Worn armor (#14) goes into the raid with the bag; ears widen what you hear.
	player.armor = Profile.current.armor if Profile.current != null else ArmorSet.new()
	Sfx.set_audible_range(player.audible_range())
	var carried := raid_guns(player.inventory)
	if not carried.is_empty():
		player.equip(carried) # guns brought from the stash are the ones you fight with
	# Guns gained or lost mid-raid are equipped or dropped right away (#47).
	player.inventory.changed.connect(func() -> void: player.sync_guns(raid_guns(player.inventory)))
	Sfx.load_settings()
	CombatFeedback.load_settings()
	Ambience.load_settings()
	player.global_position = level.player_spawn
	var r := level.world_rect()
	camera.apply_limits(r)
	camera.global_position = player.global_position
	player.shot_fired.connect(func(_dir: Vector2) -> void: CombatFeedback.shake(camera, 1.2))
	CombatFeedback.watch_player(player, camera)
	level.loot_seed = randi() # a fresh roll of crate and body loot every raid
	if guided:
		GuidedRaid.trim(level)
	_spawn_mobs()
	HitchLog.note("spawn crates/doors")
	# Loot (#5): crates, E to open the nearest container, the loot panel in the HUD.
	var looting := Looting.new()
	looting.name = "Looting"
	looting.setup(player)
	looting.pouch = Profile.current.pouch if Profile.current != null else null # no profile: no pouch section
	add_child(looting)
	looting.spawn_crates(level)
	looting.spawn_vault_crates(level)
	VaultDoor.spawn(level)
	Door.spawn_all(level) # #45: doors at room boundaries; E toggles them through Looting
	# Line-of-sight fog, built in code so main.tscn is untouched.
	var fog := FogOfWar.new()
	fog.setup(level, player, camera)
	add_child(fog)
	($Raid as Raid).fog = fog # #98: hidden extracts are revealed by what the fog has seen
	# Dark raid (#61): world tint + emergency lights, and the player's flashlight. Fog still decides visibility.
	if Profile.current != null:
		player.battery.charge = Profile.current.battery_charge # #143: the charge carries over between raids
	var tint := Darkness.apply(self, level)
	if tint != null:
		var budget := ShadowBudget.new() # #121: only the nearest emergency lights keep shadows
		budget.name = "ShadowBudget"
		budget.setup(tint.get_meta("lights"), player)
		add_child(budget)
		player.add_child(Flashlight.new())
		Headlamp.attach(player, level) # headlamp perk (#14)
		# Raid atmosphere (#54): drone, eerie one-shots, flickering emergency lights.
		var ambience := Ambience.new()
		ambience.name = "Ambience"
		ambience.setup(level, player, tint.get_meta("lights"))
		add_child(ambience)
		var events := ($Raid as Raid).events
		if events != null:
			events.lights = tint.get_meta("lights")
			events.blackout_changed.connect(func(on: bool) -> void: ambience.blackout = on)
		if captain != null: # #34: the lair's lights die in the captain's phase 3
			var lair_lights := LairLights.new()
			lair_lights.setup(captain, tint.get_meta("lights"), level.lair_rect)
			add_child(lair_lights)
	if stalker != null: # #141: its drone grows as it nears, and lights near it flicker
		var dread := StalkerDread.new()
		dread.name = "StalkerDread"
		dread.setup(stalker, player, tint.get_meta("lights") if tint != null else [], level.lair_rect)
		add_child(dread)
	# Minimap (#23) in the HUD, under the crosshair.
	($Raid as Raid).ended.connect(_on_raid_ended)
	if ($Raid as Raid).events != null:
		($Raid as Raid).events.surge_spawned.connect(_spawn_surge)
	var hud := $HUD
	var mm := Minimap.new()
	mm.setup(level, player, fog, $Raid as Raid)
	hud.add_child(mm)
	hud.move_child(mm, hud.get_node("Crosshair").get_index())
	var pause_menu := PauseMenu.new() # Esc menu (#108); the raid keeps running under it
	pause_menu.raid = $Raid as Raid
	add_child(pause_menu)
	var loot_panel := LootPanel.new()
	loot_panel.setup(looting, player)
	hud.add_child(loot_panel)
	hud.move_child(loot_panel, hud.get_node("Crosshair").get_index())
	if guided:
		var prompts := TutorialPrompts.new()
		prompts.name = "TutorialPrompts"
		prompts.setup(Profile.current, player, level, $Raid as Raid, looting)
		prompts.skipped.connect(($Raid as Raid).restart) # debug skip: straight into a normal raid
		add_child(prompts)


## Gun defs for the gun items in an inventory, in registry slot order (pistol, smg, rifle), one per type.
static func carried_guns(inv: Inventory) -> Array:
	var ids := {}
	for s in inv.items():
		ids[s.def.id] = true
	return GunRegistry.all().filter(func(g: GunDef) -> bool: return ids.has(g.id))


## Guns to fight with for this bag: the carried ones; debug builds with no gun in the bag keep all three.
static func raid_guns(inv: Inventory) -> Array:
	var carried := carried_guns(inv)
	if carried.is_empty() and DebugGate.on():
		return GunRegistry.all()
	return carried


func _spawn_mobs() -> void:
	HitchLog.note("spawn mobs %d" % (level.all_mob_spawns().size() - level.swarm_spawns.size() + level.swarm_sizes.reduce(func(a: int, b: int) -> int: return a + b, 0) + level.moth_spawns.size()))
	for i in level.mob_spawns.size():
		var at := level.mob_spawns[i]
		var m: Mob = MOB_SCENE.instantiate()
		if guided:
			GuidedRaid.weaken(m)
		m.loot_seed = LootTable.seed_for(level.loot_seed, 100 + i) # bodies use indices after the crates'
		add_child(m)
		m.global_position = at
		_register_avatars(m)
	for i in level.crawler_spawns.size():
		var c: Crawler = CRAWLER_SCENE.instantiate()
		c.loot_seed = LootTable.seed_for(level.loot_seed, 200 + i) # crawler bodies use indices after the gunners'
		add_child(c)
		c.global_position = level.crawler_spawns[i]
		_register_avatars(c)
	for i in level.scav_spawns.size(): # #106: armed human raiders
		var s: Scavenger = SCAV_SCENE.instantiate()
		s.loot_seed = LootTable.seed_for(level.loot_seed, 400 + i)
		s.level = level
		add_child(s)
		s.global_position = level.scav_spawns[i]
		_register_avatars(s)
	for i in level.spitter_spawns.size(): # #187: ranged acid, keeps its distance
		var sp: Spitter = SPITTER_SCENE.instantiate()
		sp.loot_seed = LootTable.seed_for(level.loot_seed, 600 + i)
		add_child(sp)
		sp.global_position = level.spitter_spawns[i]
		_register_avatars(sp)
	for i in level.brute_spawns.size(): # #189: slow, armored, charges, breaks doors
		var br: Brute = BRUTE_SCENE.instantiate()
		br.loot_seed = LootTable.seed_for(level.loot_seed, 700 + i)
		add_child(br)
		br.global_position = level.brute_spawns[i]
		_register_avatars(br)
	for i in level.swarm_spawns.size(): # #188: a pack of small fast crawlers from one marker
		for c in Crawler.spawn_swarm(CRAWLER_SCENE, self, level.swarm_spawns[i], level.swarm_sizes[i], player, level.loot_seed, 800 + i * RoomLayout.SWARM_MAX):
			_register_avatars(c)
	for i in level.moth_spawns.size(): # #190: a flyer hanging from the ceiling of a big room
		var mo: VentMoth = MOTH_SCENE.instantiate()
		add_child(mo)
		mo.global_position = level.moth_spawns[i]
		_register_avatars(mo)
	if level.has_lair(): # #34: the captain spawns every raid for now
		captain = CAPTAIN_SCENE.instantiate()
		captain.loot_seed = LootTable.seed_for(level.loot_seed, 300)
		captain.home_rect = level.lair_rect
		captain.vents = level.vent_spawns
		add_child(captain)
		captain.global_position = level.boss_spawn
		_register_avatars(captain)
	var stalker_at: Variant = Stalker.spawn_for(level, Stalker.forced()) # #141: about 1 raid in 8, at most one
	if stalker_at != null:
		stalker = STALKER_SCENE.instantiate()
		stalker.seed_value = level.layout_seed
		stalker.spots = Stalker.roam_spots(level)
		add_child(stalker)
		stalker.global_position = stalker_at
		_register_avatars(stalker)


## Registers every avatar as a candidate on a mob (#263).
func _register_avatars(m: Mob) -> void:
	for a in _avatars():
		m.add_target(a)


## Every avatar mobs may notice (#263), the multiplayer seam: offline the one local player; the server will list
## every peer's avatar.
func _avatars() -> Array[Player]:
	return [player]


## Infestation surge (#107): the extra crawlers the simulation placed.
func _spawn_surge(positions: Array) -> void:
	for i in positions.size():
		var c: Crawler = CRAWLER_SCENE.instantiate()
		c.loot_seed = LootTable.seed_for(level.loot_seed, 500 + i)
		add_child(c)
		c.global_position = positions[i]
		_register_avatars(c)


## Persist the raid result, read from this machine's one run's RaidStats (#260): extract keeps the loot, death/MIA
## loses the loadout (pouch kept).
func _on_raid_ended(_outcome: Raid.Outcome) -> void:
	var held_looting := get_node_or_null("Looting") as Looting
	if held_looting != null:
		held_looting.release_hold() # a stack on the loot cursor is in no grid: put it back before the profile banks the bag (#179)
	var result := ($Raid as Raid).run.stats
	var profile := Profile.get_current()
	profile.battery_charge = player.battery.charge # saved by apply_extract / apply_death below (#143)
	if result.is_extracted():
		profile.apply_extract(result.inventory)
	else:
		profile.apply_death(result.inventory)
	if guided:
		profile.finish_tutorial() # extract or death: back to normal raids
	profile.award_xp(result.xp_gained) # decided by the run; the profile only banks it (#53)
