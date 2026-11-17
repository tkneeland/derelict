class_name MobSpawner
extends RefCounted
## One mob roster per level (#266, #36 S4): Main (single player) and the dedicated server (NetRaid) spawn through here,
## with the same level seeds, loot seed indices and order, so a server raid holds exactly the single-player roster.
## Every spawned mob gets every avatar in `avatars` as a candidate (Mob.add_target, #263); the server passes none at
## spawn and adds each avatar to every live mob when its peer joins (NetServer.add_peer).

const MOB_SCENE := preload("res://scenes/mob.tscn")
const CRAWLER_SCENE := preload("res://scenes/crawler.tscn")
const SCAV_SCENE := preload("res://scenes/scavenger.tscn")
const SPITTER_SCENE := preload("res://scenes/spitter.tscn")
const BRUTE_SCENE := preload("res://scenes/brute.tscn")
const MOTH_SCENE := preload("res://scenes/vent_moth.tscn")
const CAPTAIN_SCENE := preload("res://scenes/captain.tscn")
const STALKER_SCENE := preload("res://scenes/stalker.tscn")


## The regular kinds, in this order: gunners, crawlers, scavengers (#106), spitters (#187), brutes (#189), swarms (#188),
## vent moths (#190). Each is added under `parent` at its level marker. `guided` weakens the gunners (#103). Returns them
## in spawn order.
static func spawn_regular(parent: Node, level: Level, avatars: Array[Player], guided := false) -> Array[Mob]:
	var out: Array[Mob] = []
	for i in level.mob_spawns.size():
		var at := level.mob_spawns[i]
		var m: Mob = MOB_SCENE.instantiate()
		if guided:
			GuidedRaid.weaken(m)
		m.loot_seed = LootTable.seed_for(level.loot_seed, 100 + i) # bodies use indices after the crates'
		parent.add_child(m)
		m.global_position = at
		_register(m, avatars, out)
	for i in level.crawler_spawns.size():
		var c: Crawler = CRAWLER_SCENE.instantiate()
		c.loot_seed = LootTable.seed_for(level.loot_seed, 200 + i) # crawler bodies use indices after the gunners'
		parent.add_child(c)
		c.global_position = level.crawler_spawns[i]
		_register(c, avatars, out)
	for i in level.scav_spawns.size(): # #106: armed human raiders
		var s: Scavenger = SCAV_SCENE.instantiate()
		s.loot_seed = LootTable.seed_for(level.loot_seed, 400 + i)
		s.level = level
		parent.add_child(s)
		s.global_position = level.scav_spawns[i]
		_register(s, avatars, out)
	for i in level.spitter_spawns.size(): # #187: ranged acid, keeps its distance
		var sp: Spitter = SPITTER_SCENE.instantiate()
		sp.loot_seed = LootTable.seed_for(level.loot_seed, 600 + i)
		parent.add_child(sp)
		sp.global_position = level.spitter_spawns[i]
		_register(sp, avatars, out)
	for i in level.brute_spawns.size(): # #189: slow, armored, charges, breaks doors
		var br: Brute = BRUTE_SCENE.instantiate()
		br.loot_seed = LootTable.seed_for(level.loot_seed, 700 + i)
		parent.add_child(br)
		br.global_position = level.brute_spawns[i]
		_register(br, avatars, out)
	var first: Player = avatars[0] if not avatars.is_empty() else null
	for i in level.swarm_spawns.size(): # #188: a pack of small fast crawlers from one marker
		for c in Crawler.spawn_swarm(CRAWLER_SCENE, parent, level.swarm_spawns[i], level.swarm_sizes[i], first, level.loot_seed, 800 + i * RoomLayout.SWARM_MAX):
			_register(c, avatars, out)
	for i in level.moth_spawns.size(): # #190: a flyer hanging from the ceiling of a big room
		var mo: VentMoth = MOTH_SCENE.instantiate()
		parent.add_child(mo)
		mo.global_position = level.moth_spawns[i]
		_register(mo, avatars, out)
	return out


## The infested captain in its lair (#34), every raid on a map with a lair; null without one.
static func spawn_captain(parent: Node, level: Level, avatars: Array[Player]) -> Captain:
	if not level.has_lair():
		return null
	var captain: Captain = CAPTAIN_SCENE.instantiate()
	captain.loot_seed = LootTable.seed_for(level.loot_seed, 300)
	captain.home_rect = level.lair_rect
	captain.vents = level.vent_spawns
	parent.add_child(captain)
	captain.global_position = level.boss_spawn
	_register(captain, avatars)
	return captain


## The stalker (#141): about 1 raid in 8, at most one; null in most raids.
static func spawn_stalker(parent: Node, level: Level, avatars: Array[Player]) -> Stalker:
	var stalker_at: Variant = Stalker.spawn_for(level, Stalker.forced())
	if stalker_at == null:
		return null
	var stalker: Stalker = STALKER_SCENE.instantiate()
	stalker.seed_value = level.layout_seed
	stalker.spots = Stalker.roam_spots(level)
	parent.add_child(stalker)
	stalker.global_position = stalker_at
	_register(stalker, avatars)
	return stalker


## Infestation surge (#107): the extra crawlers the simulation placed.
static func spawn_surge(parent: Node, level: Level, positions: Array, avatars: Array[Player]) -> Array[Mob]:
	var out: Array[Mob] = []
	for i in positions.size():
		var c: Crawler = CRAWLER_SCENE.instantiate()
		c.loot_seed = LootTable.seed_for(level.loot_seed, 500 + i)
		parent.add_child(c)
		c.global_position = positions[i]
		_register(c, avatars, out)
	return out


## Registers every avatar as a candidate on a mob (#263) and collects it.
static func _register(m: Mob, avatars: Array[Player], out: Variant = null) -> void:
	for a in avatars:
		m.add_target(a)
	if out != null:
		(out as Array).append(m)
