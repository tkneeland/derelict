extends SceneTree
## Raid result screen (the #139 summary) fits the 640x360 viewport (#185): every wrapped line is within the screen and the text
## block stays under 360 px tall, for EXTRACTED (every exit kind, long zone name, event line), MIA and KIA.
## Run: godot --headless --path . -s tests/test_result_screen.gd

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const STRESS_ZONE := "SOUTHWEST MAINTENANCE HANGAR BAY" # an invented extra-long name on top of the real ones

var _zone := ""

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	_zone = longest_real_zone_name()
	print("longest real zone name: '%s'" % _zone)
	Profile.save_path = "user://test_result_screen_tmp.json"
	Profile.current = Profile.new()
	for zone_name in [_zone, STRESS_ZONE]:
		for kind in ["open", "conditional", "smuggler", "oneshot"]:
			for ev in [RaidEvents.Kind.NONE, RaidEvents.Kind.SURGE]:
				await check_outcome(Raid.Outcome.EXTRACTED, kind, ev, zone_name)
	await check_outcome(Raid.Outcome.MIA, "", RaidEvents.Kind.SURGE)
	await check_outcome(Raid.Outcome.KIA, "", RaidEvents.Kind.NONE)
	Profile.current = null
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_result_screen_tmp.json"))
	print("result screen tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


## The longest name the game can show for an extract: every extract room's display name in data/rooms
## (the fixed test level's names are shorter; RoomLayout uses RoomChunk.name for assembled maps), plus the " N" suffix it appends to keep duplicates unique.
func longest_real_zone_name() -> String:
	var names: Array[String] = []
	for c in RoomLibrary.all():
		if c.has_tag("extract"):
			names.append(c.name + " 5")
	var best := ""
	for n in names:
		if n.length() > best.length():
			best = n
	return best


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		print("FAIL: " + msg)


func check_outcome(o: int, kind: String, ev: int, zone := "") -> void:
	var holder := Node2D.new()
	var level := Level.new()
	level.name = "Level"
	var player: Player = PLAYER_SCENE.instantiate()
	player.name = "Player"
	player.level_path = NodePath("../Level")
	var raid := Raid.new()
	raid.name = "Raid"
	raid.level_path = NodePath("../Level")
	raid.player_path = NodePath("../Player")
	holder.add_child(level)
	holder.add_child(player)
	holder.add_child(raid)
	root.add_child(holder)
	await process_frame
	raid.events.kind = ev
	raid.extracted_at = zone
	raid.extracted_kind = kind
	raid.time_left = 754.0
	raid.kill_xp = 120
	raid._end(o)
	for _i in 4:
		await process_frame
	# The result screen is the raid summary since #139: every text line sits inside the 640x360 viewport and above
	# the Continue button.
	var ui: RaidSummary = raid.summary
	var tag := "outcome %d kind '%s' event %d" % [o, kind, ev]
	check(ui != null, "%s: the raid summary is shown" % tag)
	if ui != null:
		var vp := Vector2(ui.get_viewport().get_visible_rect().size)
		var all_fit := true
		var worst := ""
		for c in ui.box.get_children():
			var label := c as Label
			if label == null:
				continue
			var r := label.get_global_rect()
			var fits := label.get_minimum_size().x <= label.size.x + 0.5 and r.position.x >= 0.0 and r.end.x <= vp.x
			if not fits:
				all_fit = false
				worst = "'%s' (min %d, width %d, x %d..%d)" % [label.text, label.get_minimum_size().x, label.size.x, r.position.x, r.end.x]
		check(all_fit, "%s: every line fits the %d px width %s" % [tag, vp.x, worst])
		var bottom := ui.box.get_global_rect().end.y
		check(bottom < ui.continue_button.position.y and ui.continue_button.get_rect().end.y <= vp.y,
			"%s: text ends at %d, above Continue at %d, on the %d px screen" % [tag, bottom, ui.continue_button.position.y, vp.y])
	paused = false
	holder.get_parent().remove_child(holder)
	holder.free()
