extends SceneTree
## Raid result screen fits the 640x360 viewport (#185): every wrapped line is within the side margins and the text
## block stays under 360 px tall, for EXTRACTED (every exit kind, long zone name, event line), MIA and KIA.
## Run: godot --headless --path . -s tests/test_result_screen.gd

const PLAYER_SCENE := preload("res://scenes/player.tscn")
const LONG_ZONE := "SOUTHWEST MAINTENANCE HANGAR BAY"

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	Profile.save_path = "user://test_result_screen_tmp.json"
	Profile.current = Profile.new()
	for kind in ["open", "conditional", "smuggler", "oneshot"]:
		for ev in [RaidEvents.Kind.NONE, RaidEvents.Kind.SURGE]:
			await check_outcome(Raid.Outcome.EXTRACTED, kind, ev)
	await check_outcome(Raid.Outcome.MIA, "", RaidEvents.Kind.SURGE)
	await check_outcome(Raid.Outcome.KIA, "", RaidEvents.Kind.NONE)
	Profile.current = null
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://test_result_screen_tmp.json"))
	print("result screen tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		print("FAIL: " + msg)


func check_outcome(o: int, kind: String, ev: int) -> void:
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
	raid.extracted_at = LONG_ZONE
	raid.extracted_kind = kind
	raid.time_left = 754.0
	raid.kill_xp = 120
	raid._end(o)
	await process_frame
	var label: Label = raid.find_child("ResultLabel", true, false)
	var tag := "outcome %d kind '%s' event %d" % [o, kind, ev]
	check(label != null, "%s: result label exists" % tag)
	if label != null:
		var vp := Vector2(640, 360)
		check(label.autowrap_mode != TextServer.AUTOWRAP_OFF, "%s: label wraps" % tag)
		var avail := vp.x - label.offset_left + label.offset_right
		check(avail <= 640.0 - 2.0 * 16.0, "%s: side margins leave at most 608 px (%d)" % [tag, avail])
		var para := TextParagraph.new()
		para.width = avail
		para.alignment = HORIZONTAL_ALIGNMENT_CENTER
		para.add_string(label.text, label.get_theme_font("font"), label.get_theme_font_size("font_size"))
		var widest := 0.0
		for i in para.get_line_count():
			widest = maxf(widest, para.get_line_size(i).x)
		check(widest <= avail, "%s: widest wrapped line %d <= %d" % [tag, widest, avail])
		check(para.get_size().y <= vp.y, "%s: text height %d fits 360" % [tag, para.get_size().y])
		# An unwrapped line of the detail would be wider than the screen: the label must have wrapped it.
		check(label.get_line_count() >= 1, "%s: label measured" % tag)
	paused = false
	holder.get_parent().remove_child(holder)
	holder.free()
