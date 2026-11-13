extends SceneTree
## Headless raid-ambience tests (#54). Run: godot --headless --path . -s tests/test_ambience.gd
## Timing and selection are pure functions on Ambience; the node is driven with explicit tick() deltas.

const TEST_SETTINGS := "user://test_ambience_settings.cfg"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	Ambience.settings_path = TEST_SETTINGS # never touch the player's real settings
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SETTINGS))
	test_flicker_is_deterministic_per_seed()
	test_about_half_the_lights_flicker()
	test_flicker_dips_and_recovers()
	test_eerie_schedule_stays_in_30_to_90_and_is_deterministic()
	test_eerie_direction_distance_stays_in_200_to_400()
	test_eerie_pick_is_deterministic_and_varied()
	test_drone_ducks_on_gunfire_and_recovers()
	test_node_plays_eerie_sounds_on_schedule_and_f9_silences_them()
	test_spark_lights_are_two_flickering_lights()
	test_f9_persists()
	test_ambience_bus_is_six_db_down_and_routes_the_drone()
	test_ambience_volume_setting()
	print("ambience tests: %d checks, %d failed" % [_checks, _failures])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SETTINGS))
	quit(1 if _failures > 0 else 0)


func check(ok: bool, msg: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("FAIL: " + msg)


func test_flicker_is_deterministic_per_seed() -> void:
	var a: Array[float] = []
	var b: Array[float] = []
	var c: Array[float] = []
	for step in 200:
		a.append(Ambience.flicker_mult(1234, 3, step))
		b.append(Ambience.flicker_mult(1234, 3, step))
		c.append(Ambience.flicker_mult(9999, 3, step))
	check(a == b, "the same seed, light and step flicker identically")
	check(a != c, "a different seed flickers differently")


func test_about_half_the_lights_flicker() -> void:
	var n := 0
	for i in 200:
		if Ambience.flickers(77, i):
			n += 1
	check(n >= 70 and n <= 130, "about half of 200 lights flicker (got %d)" % n)
	check(Ambience.flickers(77, 5) == Ambience.flickers(77, 5), "which lights flicker is stable")


func test_flicker_dips_and_recovers() -> void:
	var lo := 10.0
	var hi := 0.0
	for step in 400:
		var m := Ambience.flicker_mult(5, 0, step)
		lo = minf(lo, m)
		hi = maxf(hi, m)
	check(lo < 0.6 and lo >= 0.0, "a flickering light dips (min %f)" % lo)
	check(is_equal_approx(hi, 1.0), "a flickering light returns to full (max %f)" % hi)


func test_eerie_schedule_stays_in_30_to_90_and_is_deterministic() -> void:
	var ok := true
	var same := true
	var total := 0.0
	for n in 300:
		var d := Ambience.eerie_delay(42, n)
		ok = ok and d >= 30.0 and d <= 90.0
		same = same and d == Ambience.eerie_delay(42, n)
		total += d
	check(ok, "every eerie delay is within 30-90 s")
	check(same, "the eerie schedule is deterministic")
	check(Ambience.eerie_delay(42, 0) != Ambience.eerie_delay(43, 0) or Ambience.eerie_delay(42, 1) != Ambience.eerie_delay(43, 1), "a different seed gives a different schedule")
	check(total / 300.0 > 50.0 and total / 300.0 < 70.0, "delays average near 60 s (got %f)" % (total / 300.0))


func test_eerie_direction_distance_stays_in_200_to_400() -> void:
	var ok := true
	var angles := {}
	for n in 300:
		var v := Ambience.eerie_offset(42, n)
		ok = ok and v.length() >= 199.99 and v.length() <= 400.01
		angles[snappedf(v.angle(), 1.0)] = true
		ok = ok and v == Ambience.eerie_offset(42, n)
	check(ok, "every eerie offset is 200-400 px away and deterministic")
	check(angles.size() >= 5, "directions vary all around (%d buckets)" % angles.size())


func test_eerie_pick_is_deterministic_and_varied() -> void:
	var seen := {}
	var ok := true
	for n in 100:
		var s := Ambience.eerie_pick(8, n)
		seen[s] = true
		ok = ok and Ambience.EERIE.has(s) and s == Ambience.eerie_pick(8, n) and Sfx.SOUNDS.has(s)
	check(ok, "picks are known sounds and deterministic")
	check(seen.size() == Ambience.EERIE.size(), "all %d eerie sounds come up (%d)" % [Ambience.EERIE.size(), seen.size()])
	check(Ambience.EERIE.size() >= 4 and Ambience.EERIE.size() <= 5, "4-5 eerie sounds")


func test_drone_ducks_on_gunfire_and_recovers() -> void:
	var amb := Ambience.new()
	var base := amb.drone_db()
	amb.tick(1.0)
	check(is_equal_approx(amb.drone_db(), base), "an idle drone sits at its base volume")
	amb.on_shot()
	check(amb.drone_db() <= base - 7.9 and amb.drone_db() >= base - 8.1, "a gunshot ducks the drone about 8 dB (%f vs %f)" % [amb.drone_db(), base])
	amb.tick(0.3)
	check(amb.drone_db() <= base - 7.9, "still ducked 0.3 s after the shot")
	amb.tick(0.3)
	check(amb.drone_db() > base - 7.9 and amb.drone_db() < base, "recovering shortly after")
	amb.tick(2.0)
	check(is_equal_approx(amb.drone_db(), base), "fully recovered after a couple of seconds")
	amb.on_shot()
	amb.tick(0.3)
	amb.on_shot()
	amb.tick(0.3)
	check(amb.drone_db() <= base - 7.9, "a second shot re-ducks")
	amb.free()


func test_node_plays_eerie_sounds_on_schedule_and_f9_silences_them() -> void:
	Ambience.enabled = true
	var amb := Ambience.new()
	var sink: Array = []
	Sfx.sink = sink
	var origin := Vector2(1000, 500)
	amb.seed_value = 42
	amb.listener = func() -> Vector2: return origin
	var first := Ambience.eerie_delay(42, 0)
	amb.tick(first - 1.0)
	check(sink.is_empty(), "nothing plays before the first scheduled time")
	amb.tick(1.5)
	check(sink.size() == 1 and sink[0].positional, "the first eerie sound plays once, positionally (got %d)" % sink.size())
	if sink.size() == 1:
		check(sink[0].name == Ambience.eerie_pick(42, 0), "it is the scheduled pick")
		var d: float = (sink[0].pos - origin).length()
		check(d >= 199.9 and d <= 400.1, "it comes from 200-400 px away (%f)" % d)
	Ambience.enabled = false
	sink.clear()
	amb.tick(200.0)
	check(sink.is_empty(), "with ambience off no eerie sound plays")
	Ambience.enabled = true
	Sfx.sink = null
	amb.free()


func test_spark_lights_are_two_flickering_lights() -> void:
	var lights: Array[int] = Ambience.spark_lights(11, 6)
	check(lights.size() == 2 and lights[0] != lights[1], "two distinct spark lights of 6")
	check(lights == Ambience.spark_lights(11, 6), "the spark lights are deterministic")
	var all_flicker := true
	for i in lights:
		all_flicker = all_flicker and Ambience.flickers(11, i)
	check(all_flicker, "spark lights are among the flickering ones")
	check(Ambience.spark_lights(11, 0).is_empty(), "no lights, no sparks")


func test_f9_persists() -> void:
	Ambience.enabled = true
	check(Ambience.toggle() == false and not Ambience.enabled, "F9 turns ambience off")
	check(Ambience.label() == "AMBIENCE OFF", "label says off")
	Ambience.enabled = true
	Ambience.load_settings()
	check(not Ambience.enabled, "the off setting is loaded back")
	check(Ambience.toggle() == true, "F9 turns it back on")
	Ambience.enabled = false
	Ambience.load_settings()
	check(Ambience.enabled and Ambience.label() == "AMBIENCE ON", "the on setting is loaded back")


func test_ambience_bus_is_six_db_down_and_routes_the_drone() -> void:
	Ambience.ensure_bus()
	var i := AudioServer.get_bus_index(Ambience.BUS)
	check(i != -1, "an Ambience bus exists")
	check(is_equal_approx(AudioServer.get_bus_volume_db(i), -6.0), "the Ambience bus sits at -6 dB (%f)" % AudioServer.get_bus_volume_db(i))
	check(AudioServer.get_bus_send(i) == Sfx.BUS, "the Ambience bus feeds the SFX bus")
	var count := AudioServer.bus_count
	Ambience.ensure_bus()
	check(AudioServer.bus_count == count, "ensure_bus does not add a second bus")
	var sink: Array = []
	Sfx.sink = sink
	Sfx.play_at(&"eerie_groan", Vector2.ZERO, -4.0, false, true) # in sight is unknown here: either bus is Ambience-based
	Sfx.sink = null
	check(sink.size() == 1 and (sink[0].bus == Ambience.BUS or sink[0].muffled), "an ambient one-shot plays on the Ambience bus (or its muffled path)")


func test_ambience_volume_setting() -> void:
	Ambience.volume = 1.0
	Ambience.apply_volume()
	var i := AudioServer.get_bus_index(Ambience.BUS)
	check(is_equal_approx(AudioServer.get_bus_volume_db(i), -6.0), "ambience_volume 1.0 leaves the bus at -6 dB")
	Ambience.set_volume(0.5)
	check(is_equal_approx(AudioServer.get_bus_volume_db(i), -6.0 + linear_to_db(0.5)), "ambience_volume 0.5 lowers the bus by 6 dB more")
	Ambience.volume = 1.0
	Ambience.load_settings()
	check(is_equal_approx(Ambience.volume, 0.5), "ambience_volume persists in settings.cfg")
	var cfg := ConfigFile.new()
	cfg.load(TEST_SETTINGS)
	check(is_equal_approx(float(cfg.get_value("audio", "ambience_volume", -1.0)), 0.5), "it is saved under [audio] ambience_volume")
	Ambience.set_volume(5.0)
	check(Ambience.volume == 1.0, "the setting clamps to 0..1")
	Ambience.set_volume(-1.0)
	check(AudioServer.is_bus_mute(i) or AudioServer.get_bus_volume_db(i) <= -80.0, "zero silences the bus")
	Ambience.set_volume(1.0)
	check(not AudioServer.is_bus_mute(i) and is_equal_approx(AudioServer.get_bus_volume_db(i), -6.0), "back to 1.0 restores -6 dB")
