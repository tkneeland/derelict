extends SceneTree
## Input frame v3 (#262 W1.3, design.md "Networking" N3b): [seq, move_x, move_y, buttons, aim, slot], with the combat
## buttons (fire held, fire pressed, reload, melee, flashlight). Encode/decode only: v3 is not sent until S2, so the
## v2 wire form (encode / decode) is unchanged. Run: godot --headless --path . -s tests/test_net_input_v3.gd

var _failures := 0
var _checks := 0


func _initialize() -> void:
	await process_frame
	test_round_trip()
	test_combat_buttons_read_back()
	test_malformed_frames_rejected()
	test_clamps_and_masks()
	test_v2_wire_unchanged()
	test_held_clears_combat_edges()
	print("net input v3 tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


func frame(seq: int, buttons: int, slot: int) -> NetInput:
	var f := NetInput.new()
	f.seq = seq
	f.move_x = -0.5
	f.move_y = 0.25
	f.buttons = buttons
	f.aim = 1.25
	f.slot = slot
	return f


func test_round_trip() -> void:
	var f := frame(42, NetInput.FIRE_HELD | NetInput.FIRE_PRESSED | NetInput.JUMP_HELD, 2)
	var wire := f.encode_v3()
	check(wire == [42, -0.5, 0.25, NetInput.FIRE_HELD | NetInput.FIRE_PRESSED | NetInput.JUMP_HELD, 1.25, 2],
		"v3 wire form is [seq, move_x, move_y, buttons, aim, slot]")
	var g := NetInput.decode_v3(wire)
	check(g != null and g.encode_v3() == wire, "v3 round trip")


func test_combat_buttons_read_back() -> void:
	var all := NetInput.FIRE_HELD | NetInput.FIRE_PRESSED | NetInput.RELOAD_PRESSED | NetInput.MELEE_PRESSED \
		| NetInput.FLASHLIGHT_PRESSED
	var g := NetInput.decode_v3(frame(1, all, 1).encode_v3())
	check(g != null and g.fire_held() and g.fire_pressed() and g.reload_pressed() and g.melee_pressed()
		and g.flashlight_pressed() and g.slot == 1, "every combat button and the slot survive the wire")
	var none := NetInput.decode_v3(frame(1, NetInput.JUMP_HELD, 0).encode_v3())
	check(none != null and not none.fire_held() and not none.fire_pressed() and not none.reload_pressed()
		and not none.melee_pressed() and not none.flashlight_pressed(), "no combat button reads as pressed when off")
	check(NetInput.FIRE_HELD & NetInput.ALL_BUTTONS == 0, "the combat bits are new bits, clear of the v2 buttons")


func test_malformed_frames_rejected() -> void:
	check(NetInput.decode_v3([1, 0.0, 0.0, 0, 0.0]) == null, "a 5-field (v2) frame is not a v3 frame")
	check(NetInput.decode_v3([1, 0.0, 0.0, 0, 0.0, 0, 0]) == null, "a 7-field frame is malformed")
	check(NetInput.decode_v3([1, 0.0, 0.0, 0, 0.0, 1.0]) == null, "a float slot is malformed")
	check(NetInput.decode_v3([1, 0.0, 0.0, 0, 0.0, "1"]) == null, "a string slot is malformed")
	check(NetInput.decode_v3([1, NAN, 0.0, 0, 0.0, 0]) == null, "a NaN axis is malformed")
	check(NetInput.decode_v3([1, 0.0, 0.0, 0, INF, 0]) == null, "an infinite aim is malformed")
	check(NetInput.decode_v3([1, 0.0, 0.0, 1.0, 0.0, 0]) == null, "float buttons are malformed")
	check(NetInput.decode_v3([-1, 0.0, 0.0, 0, 0.0, 0]) == null, "a negative seq is malformed")
	check(NetInput.decode_v3({"slot": 1}) == null, "a Dictionary is malformed")
	check(NetInput.decode_v3(null) == null, "null is malformed")


func test_clamps_and_masks() -> void:
	var g := NetInput.decode_v3([3, 7.0, -7.0, 0xffff, 10.0, 9])
	check(g != null and g.move_x == 1.0 and g.move_y == -1.0, "axes clamped to -1..1")
	check(g != null and g.buttons == NetInput.ALL_BUTTONS_V3, "unknown button bits are masked")
	check(g != null and g.slot == 2, "a slot past the last weapon slot clamps to 2")
	var low := NetInput.decode_v3([3, 0.0, 0.0, 0, 0.0, -4])
	check(low != null and low.slot == 0, "a negative slot clamps to 0")
	check(g != null and g.aim >= -PI and g.aim <= PI, "aim wrapped to -PI..PI")


func test_v2_wire_unchanged() -> void:
	var f := frame(9, NetInput.JUMP_HELD | NetInput.FIRE_HELD, 2)
	check(f.encode().size() == 5, "the v2 encode still sends 5 fields (v2 encode is kept for old wire tests; v3 is sent from protocol 5)")
	var g := NetInput.decode([9, 0.0, 0.0, NetInput.JUMP_HELD | NetInput.FIRE_HELD, 0.0])
	check(g != null and g.buttons == NetInput.JUMP_HELD, "a v2 frame cannot carry the combat bits")
	check(NetInput.decode([9, 0.0, 0.0, 0, 0.0, 1]) == null, "the v2 decode still rejects a 6-field frame")


func test_held_clears_combat_edges() -> void:
	var f := frame(5, NetInput.FIRE_HELD | NetInput.FIRE_PRESSED | NetInput.RELOAD_PRESSED | NetInput.MELEE_PRESSED
		| NetInput.FLASHLIGHT_PRESSED, 1)
	var h := f.held()
	check(h.fire_held() and not h.fire_pressed() and not h.reload_pressed() and not h.melee_pressed()
		and not h.flashlight_pressed() and h.slot == 1, "a held repeat keeps fire held and the slot, drops the edges")
	var n := NetInput.new()
	n.merge_edges(f)
	check(n.fire_pressed() and n.reload_pressed() and n.melee_pressed() and not n.fire_held(),
		"a dropped frame's combat presses fold forward")
	check(f.copy().encode_v3() == f.encode_v3(), "copy keeps the slot")
