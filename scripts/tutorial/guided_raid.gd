class_name GuidedRaid
extends RefCounted
## The guided first raid (#103): a fixed, hand-picked 3x2 map built by RoomLayout from one seed and an explicit room
## list, lit, with 2 weak gunners and no crawlers, boss or vault. Main uses it while the profile's tutorial is
## pending; TutorialPrompts teaches the controls on top.

## Seed and rooms of the guided map: start top middle in the airlock, the power switch beside it, ladders down to the
## bottom floor's two extracts (SHUTTLE DOCK open, CARGO HATCH powered).
const SEED := 11
const CELLS := Vector2i(3, 2)
const ROOMS: Array[String] = ["cargo_airlock", "medbay_generator", "bridge_shuttle", "cargo_hatch", "medbay_lab", "cargo_stacks"]
const MOBS := 2
## Weak gunners: half a normal mob's HP and damage, slower bursts.
const MOB_HP := 30.0
const MOB_DAMAGE := 4.0
const MOB_BURST_COOLDOWN := 2.0


## True when this profile's next raid is the guided one.
static func wanted(profile: Profile) -> bool:
	return profile != null and not profile.tutorial_done


## The hand-picked rooms, in library order.
static func pool() -> Array[RoomChunk]:
	var out: Array[RoomChunk] = []
	for r in RoomLibrary.all():
		if ROOMS.has(r.id):
			out.append(r)
	return out


## Sets up a level before it enters the tree: fixed seed, rooms and grid, lights on.
static func configure(level: Level) -> void:
	level.layout_seed = SEED
	level.avoid_rooms = PackedStringArray()
	level.room_pool = pool()
	level.cells = CELLS
	level.smuggler = false
	level.dark = false


## After the map is built: 2 gunners, no crawlers, no lair, no vault.
static func trim(level: Level) -> void:
	level.mob_spawns.resize(mini(level.mob_spawns.size(), MOBS))
	level.crawler_spawns.clear()
	level.spitter_spawns.clear()
	level.brute_spawns.clear()
	level.swarm_spawns.clear()
	level.swarm_sizes.clear()
	level.moth_spawns.clear()
	level.lair_rect = Rect2()
	level.vent_spawns.clear()
	level.vault_rect = Rect2()
	level.vault_crate_spawns.clear()


## Makes a gunner weak. Call before it enters the tree (its HP is set from max_hp on ready).
static func weaken(m: Mob) -> void:
	m.max_hp = MOB_HP
	m.bullet_damage = MOB_DAMAGE
	m.burst_cooldown = MOB_BURST_COOLDOWN
