class_name BossMusic
extends Node
## The captain fight's music (#331): a looping tense theme, and the only music in a raid. It starts the first time the
## captain is in its fight state (it has woken: the trigger its map-wide boss sounds follow) and stops, for good, when
## the captain dies (a 1.5 s fade), or the local run ends (player death, extract, MIA timeout) or the scene is freed
## (a restart). While it plays the Ambience drone is ducked. Presentation only: it reads the simulation's state and
## decides nothing; nothing plays headless (Sfx records the calls). It is built offline by Main, not on a dedicated server.

const THEME := &"boss_theme"
## Level of the theme on the SFX bus, so the SFX volume setting applies.
const THEME_DB := -12.0
const FADE := 1.5

var captain: Captain
var ambience: Ambience
var playing := false
var _done := false


func setup(p_captain: Captain, raid: Raid, p_ambience: Ambience = null) -> void:
	captain = p_captain
	ambience = p_ambience
	if captain != null:
		captain.died.connect(_on_captain_died)
	if raid != null:
		raid.ended.connect(func(_outcome: Raid.Outcome) -> void: _stop(0.0))


func _process(_delta: float) -> void:
	if not playing and not _done and captain != null and is_instance_valid(captain) and captain.state == Mob.State.FIGHT:
		_start()


func _start() -> void:
	playing = true
	Sfx.loop_start(THEME, THEME_DB, Sfx.BUS)
	if ambience != null:
		ambience.music_playing = true


func _on_captain_died(_at: Vector2) -> void:
	_stop(FADE)


## Ends the theme for good (a fight does not resume).
func _stop(fade: float) -> void:
	_done = true
	if not playing:
		return
	playing = false
	Sfx.loop_stop(THEME, fade)
	if ambience != null and is_instance_valid(ambience):
		ambience.music_playing = false


func _exit_tree() -> void:
	if playing:
		_stop(0.0)
