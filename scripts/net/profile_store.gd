class_name ProfileStore
extends RefCounted
## The dedicated server's profile store (#155, design.md "Server-owned profile"): one Profile per player id, persisted
## on the server at `<dir>/<id>.json` with Profile's own (de)serialization. A client never writes any of it.
## The id is derived by the server from a validated login (#156): `steam_<SteamID64>` or `dev_<name>` (NetAuth).

const DIR := "user://server_profiles"
## Ends with an end-of-subject anchor, not $: PCRE's $ also matches before a trailing newline, which would let an id
## with a newline through.
const ID_PATTERN := "^[A-Za-z0-9_-]{1,32}\\z"

var dir := DIR
var _loaded := {} # id -> Profile
static var _id_regex: RegEx


## True when `id` is a safe file name and key: 1-32 of A-Z a-z 0-9 _ -. This is also what keeps a path out of the id.
static func valid_id(id: Variant) -> bool:
	if typeof(id) != TYPE_STRING:
		return false
	if _id_regex == null:
		_id_regex = RegEx.create_from_string(ID_PATTERN)
	return _id_regex.search(id) != null


func path_for(id: String) -> String:
	return "%s/%s.json" % [dir, id]


## The profile for `id`: the cached one, else loaded from its file (a missing or bad file gives a fresh profile).
## `persist` false keeps it in memory only (no file; kept for callers that want a throwaway profile). Null for an invalid id.
func open(id: String, persist := true) -> Profile:
	if not valid_id(id):
		return null
	if _loaded.has(id):
		return _loaded[id]
	var p: Profile
	if persist:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
		p = Profile.load_profile(path_for(id))
	else:
		p = Profile.new()
		p.tutorial_done = false
		p.volatile = true
	_loaded[id] = p
	return p


## Forget the cached profile (the player left); the file stays.
func close(id: String) -> void:
	_loaded.erase(id)


## The union of every saved profile's `last_rooms` (#364): the rooms a server raid prefers to avoid. The raid is built once
## at server start, before any peer has joined, so no single joining player's profile is known yet; the union of what
## the server's players saw last raid is the stand-in. Reads only that field, never loads a Profile.
func known_last_rooms() -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if not f.ends_with(".json"):
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string("%s/%s" % [dir, f]))
		if typeof(data) != TYPE_DICTIONARY or typeof(data.get("last_rooms")) != TYPE_ARRAY:
			continue
		for id in data["last_rooms"]:
			if typeof(id) == TYPE_STRING and not out.has(id):
				out.append(id)
	return out
