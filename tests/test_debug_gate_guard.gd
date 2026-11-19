extends SceneTree
## Guard (#351): every `debug_*` InputMap action and every raw KEY_F1..KEY_F12 handler under scripts/ must sit in a
## function that also checks DebugGate.on() or OS.is_debug_build(). Run: godot --headless --path . -s tests/test_debug_gate_guard.gd
## A reference outside any function (a const such as SKIP_KEY := KEY_F8) needs a gate check somewhere in its file.
## Inside a function the gate must come BEFORE the reference (an earlier line, or earlier on the same line).
## Scanned: scripts/**/*.gd (recursive) and GDScript embedded in .tscn files (script/source = "..."); both quote styles.
## Known limits: a heuristic, not a parser. Multi-line strings are not tracked, a gate inside a string literal still
## counts, and a negated gate (`if DebugGate.on(): return`) is not distinguished from a positive one.
## Gate order is positional, not scope-aware: a gate in an earlier unrelated branch of the same function still counts.

## Scripts whose F-key handling is asserted on its own below instead of by the generic scan.
const F_KEY_EXEMPT := ["res://scripts/debug.gd"] # the F3 toggle gates itself with OS.is_debug_build()
## Documented non-debug raw F-keys. None today: F8 shake and F9 ambience are InputMap actions, so they never match.
## Add "res://path.gd" here, with a comment saying why, only for a real player-facing F-key.
const F_KEY_ALLOWLIST: Array[String] = []

var _failures := 0
var _checks := 0


func _initialize() -> void:
	test_guard_flags_ungated_snippets()
	test_guard_accepts_gated_snippets()
	test_review_fixes()
	test_scripts_gate_debug_actions()
	test_scripts_gate_f_keys()
	test_debug_gd_gates_f3()
	print("debug gate guard tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


## Names of every `debug_*` action declared in project.godot.
func debug_actions() -> Array[String]:
	var out: Array[String] = []
	var re := RegEx.create_from_string("(?m)^(debug_\\w+)=\\{")
	for m in re.search_all(FileAccess.get_file_as_string("res://project.godot")):
		out.append(m.get_string(1))
	return out


## Every .gd path under scripts/, recursively.
func script_paths(dir := "res://scripts") -> Array[String]:
	var out: Array[String] = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir + "/" + f)
	for d in DirAccess.get_directories_at(dir):
		out.append_array(script_paths(dir + "/" + d))
	return out


## True when `src` names any of `actions` in either quote style.
func mentions_action(src: String, actions: Array[String]) -> bool:
	for a in actions:
		if ("\"" + a + "\"") in src or ("'" + a + "'") in src:
			return true
	return false


func has_gate(text: String) -> bool:
	return "DebugGate.on()" in text or "OS.is_debug_build()" in text


## Source with full-line and trailing comments removed, so a comment never counts as a reference or a gate.
## A `#` inside a single- or double-quoted string literal is not a comment.
func strip_comments(source: String) -> PackedStringArray:
	var lines := PackedStringArray()
	for line in source.split("\n"):
		lines.append(strip_line_comment(line))
	return lines


func strip_line_comment(line: String) -> String:
	var quote := ""
	var i := 0
	while i < line.length():
		var c := line[i]
		if quote != "":
			if c == "\\":
				i += 1 # skip the escaped character
			elif c == quote:
				quote = ""
		elif c == "\"" or c == "'":
			quote = c
		elif c == "#":
			return line.substr(0, i)
		i += 1
	return line


## Text of the function containing line `idx` (header to the next unindented line), or "" at file scope.
func enclosing_function(lines: PackedStringArray, idx: int) -> String:
	var r := enclosing_range(lines, idx)
	return "" if r.is_empty() else "\n".join(lines.slice(r[0], r[1]))


## [start, end) line range of the function containing line `idx`, or [] at file scope.
func enclosing_range(lines: PackedStringArray, idx: int) -> Array[int]:
	var start := idx
	while start >= 0:
		var l := lines[start]
		var t := l.strip_edges(true, false)
		if t.begins_with("func ") or t.begins_with("static func "):
			break # also matches methods of inner classes (indented)
		if l != "" and not l[0] in ["\t", " "]:
			return [] # hit another top-level statement first: idx is at file scope
		start -= 1
	if start < 0:
		return []
	var end := start + 1
	var indent := lines[start].length() - lines[start].strip_edges(true, false).length()
	while end < lines.size() and (lines[end].strip_edges() == "" or lines[end].length() - lines[end].strip_edges(true, false).length() > indent):
		end += 1
	return [start, end]


## Ungated debug references in `source`, as human-readable strings naming `path` and the action or key.
func find_ungated(path: String, source: String, actions: Array[String], include_f_keys: bool) -> Array[String]:
	var lines := strip_comments(source)
	var whole := "\n".join(lines)
	var f_re := RegEx.create_from_string("\\bKEY_F(?:1[0-2]|[1-9])\\b")
	var bad: Array[String] = []
	for i in lines.size():
		var hits: Array = [] # [name, column]
		for a in actions:
			for q in ["\"", "'"]:
				var col: int = lines[i].find(q + a + q)
				while col >= 0: # every occurrence on the line, not just the first
					hits.append([a, col])
					col = lines[i].find(q + a + q, col + 1)
		if include_f_keys:
			for m in f_re.search_all(lines[i]):
				hits.append([m.get_string(), m.get_start()])
		for hit in hits:
			var r := enclosing_range(lines, i)
			var ok := has_gate(whole) if r.is_empty() else gated_before(lines, r[0], i, hit[1])
			if not ok:
				bad.append("%s:%d %s is not behind DebugGate.on() / OS.is_debug_build()" % [path, i + 1, hit[0]])
	return bad


## True when a gate appears in lines[start..line) or earlier than `col` on lines[line].
func gated_before(lines: PackedStringArray, start: int, line: int, col: int) -> bool:
	for j in range(start, line):
		if has_gate(lines[j]):
			return true
	return has_gate(lines[line].substr(0, col))


## GDScript sources embedded in a .tscn (`script/source = "..."`), unescaped.
func tscn_sources(text: String) -> Array[String]:
	var out: Array[String] = []
	var re := RegEx.create_from_string("script/source = \"((?:[^\"\\\\]|\\\\.)*)\"")
	for m in re.search_all(text):
		out.append(unescape(m.get_string(1)))
	return out


## Single-pass decode of a .tscn string literal, so `\\n` (escaped backslash, then n) stays literal.
func unescape(s: String) -> String:
	var out := ""
	var i := 0
	while i < s.length():
		var c := s[i]
		if c == "\\" and i + 1 < s.length():
			i += 1
			var n := s[i]
			out += "\n" if n == "n" else ("\t" if n == "t" else n)
		else:
			out += c
		i += 1
	return out


## Every .tscn path under res://, skipping dot-directories (.godot, .claude worktrees).
func tscn_paths(dir := "res://") -> Array[String]:
	var out: Array[String] = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".tscn"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		if not d.begins_with("."):
			out.append_array(tscn_paths(dir.path_join(d)))
	return out


func test_guard_flags_ungated_snippets() -> void:
	var ungated := "extends Node\nfunc _input(event):\n\tif event.is_action_pressed(\"debug_x\"):\n\t\tpass\n"
	var r := find_ungated("res://fake.gd", ungated, ["debug_x"], true)
	check(r.size() == 1 and "debug_x" in r[0], "self-test: ungated debug action is reported")
	var key := "extends Node\nfunc _input(event):\n\tif event.keycode == KEY_F5:\n\t\tpass\n"
	r = find_ungated("res://fake.gd", key, [], true)
	check(r.size() == 1 and "KEY_F5" in r[0], "self-test: ungated F-key is reported")
	# A gate in a different function does not cover this one.
	var other := "func a():\n\treturn DebugGate.on()\n\nfunc b(event):\n\treturn event.is_action_pressed(\"debug_x\")\n"
	check(find_ungated("res://fake.gd", other, ["debug_x"], true).size() == 1, "self-test: a gate in another function does not count")
	# A gate named only in a comment does not count.
	var commented := "func b(event):\n\t# DebugGate.on()\n\treturn event.is_action_pressed(\"debug_x\")\n"
	check(find_ungated("res://fake.gd", commented, ["debug_x"], true).size() == 1, "self-test: a commented-out gate does not count")
	# An inner-class method is its own function: a gate elsewhere in the file does not cover it.
	var inner := "func gate():\n\treturn DebugGate.on()\n\nclass Inner:\n\tfunc _input(event):\n\t\treturn event.keycode == KEY_F5\n"
	check(find_ungated("res://fake.gd", inner, [], true).size() == 1, "self-test: ungated inner-class handler is reported")
	var tabbed := "func b(event):\n\tfoo()\t# DebugGate.on()\n\treturn event.is_action_pressed(\"debug_x\")\n"
	check(find_ungated("res://fake.gd", tabbed, ["debug_x"], true).size() == 1, "self-test: a tab-separated commented gate does not count")
	var const_only := "const K := KEY_F8\n"
	check(find_ungated("res://fake.gd", const_only, [], true).size() == 1, "self-test: ungated file-scope F-key is reported")
	var single := "func b(event):\n\treturn event.is_action_pressed('debug_x')\n"
	check(find_ungated("res://fake.gd", single, ["debug_x"], true).size() == 1, "self-test: ungated single-quoted action is reported")
	var single_amp := "func b(event):\n\treturn event.is_action_pressed(&'debug_x')\n"
	check(find_ungated("res://fake.gd", single_amp, ["debug_x"], true).size() == 1, "self-test: ungated &'single' action is reported")
	# A # inside a string must not hide the reference that follows it on the same line.
	var hash_hide := "func b(event):\n\treturn foo(\"a # b\", event.is_action_pressed(\"debug_x\"))\n"
	check(find_ungated("res://fake.gd", hash_hide, ["debug_x"], true).size() == 1, "self-test: # in a string does not hide an ungated action")
	# Gate after the guarded call: another line, or later on the same line.
	var late := "func b(event):\n\tvar x = event.is_action_pressed(\"debug_x\")\n\tif not DebugGate.on():\n\t\treturn\n"
	check(find_ungated("res://fake.gd", late, ["debug_x"], true).size() == 1, "self-test: a gate after the guarded call fails")
	var late_line := "func b(event):\n\treturn event.is_action_pressed(\"debug_x\") and DebugGate.on()\n"
	check(find_ungated("res://fake.gd", late_line, ["debug_x"], true).size() == 1, "self-test: a gate later on the same line fails")
	var embedded := "[sub_resource type=\"GDScript\" id=\"1\"]\nscript/source = \"extends Node\\nfunc _input(e):\\n\\tif e.is_action_pressed(\\\"debug_x\\\"):\\n\\t\\tpass\\n\"\n"
	var srcs := tscn_sources(embedded)
	check(srcs.size() == 1 and find_ungated("res://fake.tscn", srcs[0], ["debug_x"], true).size() == 1, "self-test: ungated action in a .tscn embedded script is reported")


func test_review_fixes() -> void:
	var twice := "func b(event):\n\treturn event.is_action_pressed(\"debug_x\") or event.is_action_pressed(\"debug_x\")\n"
	check(find_ungated("res://fake.gd", twice, ["debug_x"], true).size() == 2, "self-test: every ungated occurrence on one line is reported")
	var mixed := "func b(event):\n\treturn DebugGate.on() and event.is_action_pressed('debug_x') and event.is_action_pressed(\"debug_x\")\n"
	check(find_ungated("res://fake.gd", mixed, ["debug_x"], true).is_empty(), "self-test: a gate earlier on the line covers later occurrences")
	check(unescape("a\\\\nb") == "a\\nb", "self-test: escaped backslash then n stays literal")
	check(unescape("a\\nb") == "a\nb", "self-test: \\n decodes to a newline")
	var esc := "script/source = \"func f(e):\\n\\treturn \\\"x\\\\ny\\\"\\n\"\n"
	var srcs := tscn_sources(esc)
	check(srcs.size() == 1 and srcs[0].count("\n") == 2 and "x\\ny" in srcs[0], "self-test: tscn_sources keeps an escaped backslash-n literal")
	var single_only := "func b(e):\n\treturn e.is_action_pressed('debug_x')\n"
	check(mentions_action(single_only, ["debug_x"]), "self-test: the users counter matches a single-quoted action")
	check("res://scripts/debug.gd" in F_KEY_EXEMPT, "self-test: F_KEY_EXEMPT is honoured by the .tscn F-key scan (same list)")


func test_guard_accepts_gated_snippets() -> void:
	var gated := "func _input(event):\n\tif not DebugGate.on():\n\t\treturn\n\tif event.is_action_pressed(&\"debug_x\"):\n\t\tpass\n"
	check(find_ungated("res://fake.gd", gated, ["debug_x"], true).is_empty(), "self-test: DebugGate.on() in the same function passes")
	var build := "func _input(event):\n\tif OS.is_debug_build() and event.keycode == KEY_F7:\n\t\tpass\n"
	check(find_ungated("res://fake.gd", build, [], true).is_empty(), "self-test: OS.is_debug_build() in the same function passes")
	var single_ok := "func b(event):\n\tif not DebugGate.on():\n\t\treturn\n\treturn event.is_action_pressed('debug_x')\n"
	check(find_ungated("res://fake.gd", single_ok, ["debug_x"], true).is_empty(), "self-test: gated single-quoted action passes")
	var hash_ok := "func b(event):\n\tvar s := \"a # b\"; if not DebugGate.on(): return\n\treturn event.is_action_pressed(\"debug_x\")\n"
	check(find_ungated("res://fake.gd", hash_ok, ["debug_x"], true).is_empty(), "self-test: a gate after a # inside a string still counts")
	var same_line := "func b(event):\n\treturn DebugGate.on() and event.is_action_pressed(\"debug_x\")\n"
	check(find_ungated("res://fake.gd", same_line, ["debug_x"], true).is_empty(), "self-test: gate earlier on the same line passes")
	var embedded_ok := "script/source = \"func _input(e):\\n\\tif DebugGate.on() and e.is_action_pressed('debug_x'):\\n\\t\\tpass\\n\"\n"
	var srcs := tscn_sources(embedded_ok)
	check(srcs.size() == 1 and find_ungated("res://fake.tscn", srcs[0], ["debug_x"], true).is_empty(), "self-test: gated .tscn embedded script passes")
	var scoped := "const K := KEY_F8\n\nfunc h():\n\treturn DebugGate.on()\n"
	check(find_ungated("res://fake.gd", scoped, [], true).is_empty(), "self-test: file-scope F-key const with a gate in the file passes")


func test_scripts_gate_debug_actions() -> void:
	var actions := debug_actions()
	check(actions.size() >= 3, "project.godot declares debug_* actions (%d found)" % actions.size())
	var bad: Array[String] = []
	var users := 0
	for p in script_paths():
		var src := FileAccess.get_file_as_string(p)
		var r := find_ungated(p, src, actions, false)
		bad.append_array(r)
		if mentions_action(src, actions):
			users += 1
	for p in tscn_paths():
		for src in tscn_sources(FileAccess.get_file_as_string(p)):
			bad.append_array(find_ungated(p, src, actions, false))
	check(users >= 1, "at least one script under scripts/ handles a debug_* action")
	for b in bad:
		check(false, b)
	check(bad.is_empty(), "every debug_* action handler is gated")


func test_scripts_gate_f_keys() -> void:
	var bad: Array[String] = []
	for p in script_paths():
		if p in F_KEY_EXEMPT or p in F_KEY_ALLOWLIST:
			continue
		bad.append_array(find_ungated(p, FileAccess.get_file_as_string(p), [], true))
	for p in tscn_paths():
		if p in F_KEY_EXEMPT or p in F_KEY_ALLOWLIST:
			continue
		for src in tscn_sources(FileAccess.get_file_as_string(p)):
			bad.append_array(find_ungated(p, src, [], true))
	for b in bad:
		check(false, b)
	check(bad.is_empty(), "every raw KEY_F1..KEY_F12 handler is gated")


func test_debug_gd_gates_f3() -> void:
	var src := FileAccess.get_file_as_string("res://scripts/debug.gd")
	var lines := strip_comments(src)
	var found := false
	for i in lines.size():
		if "KEY_F3" in lines[i]:
			found = true
			check("OS.is_debug_build()" in enclosing_function(lines, i), "debug.gd F3 toggle checks OS.is_debug_build()")
	check(found, "debug.gd still handles KEY_F3")
