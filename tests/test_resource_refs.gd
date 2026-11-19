extends SceneTree
## Guard (#371): every .tscn under res://scenes/ loads and instantiates, and every `res://` literal in scripts/**/*.gd and
## scenes/**/*.tscn points at a file or directory that exists. Run: godot --headless --path . -s tests/test_resource_refs.gd
## Known limits: a regex scan, not a parser. Comments and strings are not told apart, so a res:// path in a comment must
## exist too. Paths built at runtime are invisible to it; only whole literals are checked.

## Literals that are legitimately not a resolvable file. Add "res://path" here with a comment saying why.
const REF_EXEMPT: Array[String] = []

var _failures := 0
var _checks := 0


func _initialize() -> void:
	test_checker_reports_missing_path()
	test_checker_skips_templates()
	test_scenes_instantiate()
	test_references_exist()
	print("resource ref tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func check(cond: bool, msg: String) -> void:
	_checks += 1
	if cond:
		print("PASS: " + msg)
	else:
		_failures += 1
		printerr("FAIL: " + msg)


## Every file under `dir` (recursive) whose name ends with `ext`.
func files_under(dir: String, ext: String) -> Array[String]:
	var out: Array[String] = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(ext):
			out.append(dir + "/" + f)
	for d in DirAccess.get_directories_at(dir):
		out.append_array(files_under(dir + "/" + d, ext))
	return out


func ref_exists(path: String) -> bool:
	return ResourceLoader.exists(path) or FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path)


## Every res:// literal in `src` that does not exist. A literal containing a format or glob character (%, {, *) is a
## runtime template, not a path, and is skipped.
func missing_refs(src: String) -> Array[String]:
	var out: Array[String] = []
	var re := RegEx.create_from_string("res://[^\"'\\s)\\],;]*")
	for m in re.search_all(src):
		var p := m.get_string().rstrip(".:") # prose punctuation after a path in a comment, e.g. "res://x.tres."
		if p == "res://" or "%" in p or "{" in p or "*" in p or p in REF_EXEMPT:
			continue
		if not ref_exists(p) and not out.has(p):
			out.append(p)
	return out


func test_checker_reports_missing_path() -> void:
	var bad := missing_refs("var s = load(\"res://scenes/__no_such_scene__.tscn\")")
	check(bad == ["res://scenes/__no_such_scene__.tscn"], "self-test: a fake missing path is reported")
	check(missing_refs("load(\"res://project.godot\")").is_empty(), "self-test: an existing path is accepted")


func test_checker_skips_templates() -> void:
	check(missing_refs("load(\"res://scenes/%s.tscn\" % n)").is_empty(), "self-test: a %s template is not a path")


func test_scenes_instantiate() -> void:
	var scenes := files_under("res://scenes", ".tscn")
	check(not scenes.is_empty(), "found scenes to instantiate")
	for path in scenes:
		var packed := load(path) as PackedScene
		if packed == null:
			check(false, "%s loads as a PackedScene" % path)
			continue
		var inst := packed.instantiate()
		if inst == null:
			check(false, "%s instantiates" % path)
			continue
		root.add_child(inst)
		check(true, "%s loads, instantiates and enters the tree" % path)
		root.remove_child(inst)
		inst.free()


func test_references_exist() -> void:
	var files := files_under("res://scripts", ".gd")
	files.append_array(files_under("res://scenes", ".tscn"))
	for f in files:
		var missing := missing_refs(FileAccess.get_file_as_string(f))
		check(missing.is_empty(), "%s: every res:// reference exists%s" % [f, "" if missing.is_empty() else " (missing: %s)" % ", ".join(missing)])
