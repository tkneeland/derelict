extends SceneTree
## Headless tests for the captain fight's music (#331): the generated WAV (format, 16 s loop, clean seam) and the
## recorded Sfx loop calls: nothing before the captain wakes, one start when it wakes, a stop on each end condition
## (captain death with a 1.5 s fade, player death, extract, MIA timeout, restart), never in a raid without the fight.
## Run: godot --headless --path . -s tests/test_boss_music.gd

const CAPTAIN_SCENE := preload("res://scenes/captain.tscn")
const WAV := "res://assets/sfx/boss_theme.wav"
const SEAM_EPS := 0.05

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	test_wav()
	test_nothing_before_the_captain_wakes()
	test_waking_starts_exactly_one_voice()
	test_each_end_condition_stops_it()
	test_captain_death_fades_out()
	test_restart_stops_it()
	test_ambience_is_ducked_while_it_plays()
	test_no_captain_no_music()
	test_main_wiring()
	await test_real_captain_in_a_built_raid()
	test_loop_fade_api()
	print("test_boss_music: %d checks, %d failures" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func test_wav() -> void:
	var f := FileAccess.open(WAV, FileAccess.READ)
	check(f != null, "boss_theme.wav exists")
	if f == null:
		return
	var b := f.get_buffer(f.get_length())
	check(b.decode_u16(20) == 1 and b.decode_u16(22) == 1, "PCM mono")
	check(b.decode_u32(24) == 44100 and b.decode_u16(34) == 16, "44.1 kHz, 16-bit")
	var n := b.decode_u32(40) / 2
	check(n == 44100 * 16, "the loop is 16 s (%d samples)" % n)
	var first := b.decode_s16(44) / 32768.0
	var last := b.decode_s16(44 + (n - 1) * 2) / 32768.0
	check(absf(last - first) < SEAM_EPS, "the loop seam is continuous (first %.4f, last %.4f)" % [first, last])
	var peak := 0.0
	var max_step := 0.0
	for i in range(1, n):
		var a := b.decode_s16(44 + i * 2) / 32768.0
		peak = maxf(peak, absf(a))
		max_step = maxf(max_step, absf(a - b.decode_s16(44 + (i - 1) * 2) / 32768.0))
	check(absf(last - first) <= max_step * 1.01 + 0.001, "the seam step is no bigger than any step inside the loop")
	check(peak > 0.3 and peak < 0.7, "peak level %.2f" % peak)
	check(Sfx.stream(&"boss_theme") is AudioStreamWAV, "it imports and loads through Sfx")


## A BossMusic wired to a fresh captain (asleep: patrolling) and raid, not in the tree: _process is stepped by hand.
func rig() -> Dictionary:
	Sfx.sink = []
	Sfx.stop_all()
	var captain: Captain = CAPTAIN_SCENE.instantiate()
	var raid := Raid.new()
	var amb := Ambience.new()
	var bm := BossMusic.new()
	bm.setup(captain, raid, amb)
	return {"captain": captain, "raid": raid, "amb": amb, "bm": bm}


func calls(action: String) -> int:
	var n := 0
	for e in Sfx.sink:
		if e.name == &"boss_theme" and e.get("action", "") == action:
			n += 1
	return n


func wake(r: Dictionary) -> void:
	(r.captain as Captain).state = Mob.State.FIGHT
	(r.bm as BossMusic)._process(0.0)


func test_nothing_before_the_captain_wakes() -> void:
	var r := rig()
	(r.bm as BossMusic)._process(0.0)
	(r.captain as Captain).state = Mob.State.ALERT # noticed something, not yet fighting
	(r.bm as BossMusic)._process(0.0)
	check(calls("loop_start") == 0 and not Sfx.loop_active(&"boss_theme"), "a sleeping or alerted captain plays no theme")


func test_waking_starts_exactly_one_voice() -> void:
	var r := rig()
	wake(r)
	(r.bm as BossMusic)._process(0.0)
	(r.bm as BossMusic)._process(0.0)
	check(calls("loop_start") == 1 and Sfx.loop_active(&"boss_theme"), "waking records one theme start, however long the fight runs")
	var e: Dictionary = Sfx.sink[0]
	check(e.bus == Sfx.BUS and is_equal_approx(e.volume_db, -12.0), "it plays on the SFX bus at -12 dB")


func test_each_end_condition_stops_it() -> void:
	for o in [Raid.Outcome.KIA, Raid.Outcome.EXTRACTED, Raid.Outcome.MIA]:
		var r := rig()
		wake(r)
		(r.raid as Raid).ended.emit(o)
		check(calls("loop_stop") == 1 and not Sfx.loop_active(&"boss_theme"), "raid outcome %d stops the theme" % o)
		(r.bm as BossMusic)._process(0.0)
		check(calls("loop_start") == 1, "and it does not restart after the raid ended")


func test_captain_death_fades_out() -> void:
	var r := rig()
	wake(r)
	(r.captain as Captain).died.emit(Vector2.ZERO)
	var stop: Dictionary = Sfx.sink[-1]
	check(stop.get("action", "") == "loop_stop" and is_equal_approx(stop.fade, 1.5), "the captain's death stops it with a 1.5 s fade")
	check(not Sfx.loop_active(&"boss_theme"), "no theme voice is left")
	(r.captain as Captain).state = Mob.State.FIGHT
	(r.bm as BossMusic)._process(0.0)
	check(calls("loop_start") == 1, "a dead captain's theme does not come back")


func test_restart_stops_it() -> void:
	var r := rig()
	wake(r)
	root.add_child(r.bm) # the scene freed by Raid.restart (reload_current_scene) takes BossMusic with it
	root.remove_child(r.bm)
	check(calls("loop_stop") == 1 and not Sfx.loop_active(&"boss_theme"), "leaving the tree (a restart) stops the theme")
	var r2 := rig()
	wake(r2)
	Sfx.stop_all() # Raid.restart's own rule: it stops every sound
	check(not Sfx.loop_active(&"boss_theme"), "Sfx.stop_all clears the loop too")


func test_ambience_is_ducked_while_it_plays() -> void:
	var r := rig()
	var amb: Ambience = r.amb
	var base := amb.drone_db()
	wake(r)
	check(is_equal_approx(amb.drone_db(), base + Ambience.MUSIC_DUCK_DB), "the drone is ducked %.0f dB while the theme plays" % Ambience.MUSIC_DUCK_DB)
	(r.raid as Raid).ended.emit(Raid.Outcome.KIA)
	check(is_equal_approx(amb.drone_db(), base), "and recovers when it stops")


func test_no_captain_no_music() -> void:
	Sfx.sink = []
	var bm := BossMusic.new()
	bm.setup(null, null)
	bm._process(0.0)
	check(calls("loop_start") == 0, "a raid without the captain never starts a theme")


func test_main_wiring() -> void:
	var src := FileAccess.get_file_as_string("res://scripts/main.gd")
	var i := src.find("BossMusic.new()")
	check(i != -1 and src.substr(maxi(i - 200, 0), 200).contains("not guided"), "Main builds it only for a raid with a captain, never the guided raid")
	var users: Array[String] = []
	_scan("res://scripts", users)
	users.sort()
	check(users == ["res://scripts/fx/boss_music.gd", "res://scripts/sfx.gd"], "only BossMusic and the Sfx table name the theme: %s" % str(users))


## Integration (#331): a real Main raid builds BossMusic; its real captain entering FIGHT starts the theme (one voice,
## the raid's own Ambience ducked), and killing the captain stops it with the 1.5 s fade.
func test_real_captain_in_a_built_raid() -> void:
	Sfx.sink = []
	Sfx.stop_all()
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	for i in 10:
		await physics_frame
	var bm := main.get_node_or_null("BossMusic") as BossMusic
	var c := main.get("captain") as Captain
	var amb := main.get_node_or_null("Ambience") as Ambience
	check(bm != null and c != null and amb != null, "Main builds BossMusic for a raid with a captain")
	if bm == null or c == null or amb == null:
		main.queue_free()
		await process_frame
		return
	check(c.state == Mob.State.PATROL and calls("loop_start") == 0, "a sleeping captain in the built raid plays nothing")
	var base := amb.drone_db()
	c._enter_fight() # the same transition its AI makes on noticing the player
	for i in 3:
		await physics_frame
		await process_frame
	check(c.state == Mob.State.FIGHT and calls("loop_start") == 1 and Sfx.loop_active(&"boss_theme"), "the real captain fighting starts exactly one theme")
	check(is_equal_approx(amb.drone_db(), base + Ambience.MUSIC_DUCK_DB), "and ducks the raid's Ambience")
	c.take_damage(100000.0)
	await process_frame
	var stop: Dictionary = {}
	for e in Sfx.sink:
		if e.name == &"boss_theme" and e.get("action", "") == "loop_stop":
			stop = e
	check(c.state == Mob.State.DEAD and not stop.is_empty() and is_equal_approx(stop.fade, 1.5) and not Sfx.loop_active(&"boss_theme"),
		"killing the real captain stops the theme with the 1.5 s fade")
	check(is_equal_approx(amb.drone_db(), base), "and the drone recovers")
	main.queue_free()
	await process_frame
	Sfx.sink = null


func test_loop_fade_api() -> void:
	Sfx.sink = []
	Sfx.loop_start(&"boss_theme", -12.0)
	Sfx.loop_start(&"boss_theme", -12.0)
	check(Sfx.loop_active(&"boss_theme"), "one loop")
	Sfx.loop_stop(&"boss_theme", 1.5)
	check(not Sfx.loop_active(&"boss_theme"), "stopped at once, fading")


func _scan(dir: String, users: Array[String]) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd") and FileAccess.get_file_as_string(dir + "/" + f).contains("boss_theme"):
			users.append(dir + "/" + f)
	for d in DirAccess.get_directories_at(dir):
		_scan(dir + "/" + d, users)
