class_name Main
extends Node2D
## Test level wiring: places player + dummy at the level's spawns, sets camera
## limits, hooks shot shake, and respawns the dummy after it dies.

const DUMMY_SCENE := preload("res://scenes/dummy.tscn")
const DUMMY_RESPAWN_DELAY := 2.5

@onready var level: Level = $Level
@onready var player: Player = $Player
@onready var camera: GameCamera = $GameCamera


func _ready() -> void:
	# Carried kg drives player.weight. After the stash screen, the profile's loadout is the raid inventory.
	player.inventory = Profile.current.loadout if Profile.current != null else Inventory.new()
	Sfx.watch_inventory(player.inventory)
	var carried := carried_guns(player.inventory)
	if not carried.is_empty():
		player.equip(carried) # guns brought from the stash are the ones you fight with
	elif Player.debug_enabled:
		player.equip(GunRegistry.all()) # debug builds with an empty bag start with all three guns
	Sfx.load_settings()
	player.global_position = level.player_spawn
	var r := level.world_rect()
	camera.limit_left = int(r.position.x)
	camera.limit_top = int(r.position.y)
	camera.limit_right = int(r.end.x)
	camera.limit_bottom = int(r.end.y)
	camera.global_position = player.global_position
	player.shot_fired.connect(func(_dir: Vector2) -> void: camera.add_shake(1.2))
	_spawn_dummy()
	# Line-of-sight fog, built in code so main.tscn is untouched.
	var fog := FogOfWar.new()
	fog.setup(level, player, camera)
	add_child(fog)
	# Minimap (#23) in the HUD, under the crosshair.
	($Raid as Raid).ended.connect(_on_raid_ended)
	var hud := $HUD
	var mm := Minimap.new()
	mm.setup(level, player, fog, $Raid as Raid)
	hud.add_child(mm)
	hud.move_child(mm, hud.get_node("Crosshair").get_index())


## Gun defs for the gun items in an inventory, in registry slot order (pistol, smg, rifle), one per type.
static func carried_guns(inv: Inventory) -> Array:
	var ids := {}
	for s in inv.items():
		ids[s.def.id] = true
	return GunRegistry.all().filter(func(g: GunDef) -> bool: return ids.has(g.id))


func _spawn_dummy() -> void:
	var d: Dummy = DUMMY_SCENE.instantiate()
	add_child(d)
	d.global_position = level.enemy_spawn
	d.died.connect(_on_dummy_died)


func _on_dummy_died(_d: Dummy) -> void:
	await get_tree().create_timer(DUMMY_RESPAWN_DELAY, false).timeout
	_spawn_dummy()


## Persist the raid result: extract keeps the loot, death/MIA loses the loadout (pouch kept).
func _on_raid_ended(outcome: Raid.Outcome) -> void:
	var profile := Profile.get_current()
	if outcome == Raid.Outcome.EXTRACTED:
		profile.apply_extract(player.inventory)
	else:
		profile.apply_death(player.inventory)
