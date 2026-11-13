class_name RoomLibrary
extends RefCounted
## Loads the room pool (#35) from `data/rooms/*.txt`, sorted by file name so every machine gets the same order
## (the assembly is deterministic per seed). Exports must include `*.txt` (non-resource files).

const DIR := "res://data/rooms"

static var _cache: Array[RoomChunk] = []


## The shipped pool, loaded once.
static func all() -> Array[RoomChunk]:
	if _cache.is_empty():
		_cache = load_dir(DIR)
	return _cache


static func load_dir(path: String) -> Array[RoomChunk]:
	var out: Array[RoomChunk] = []
	var files := Array(DirAccess.get_files_at(path))
	files.sort()
	for f: String in files:
		if f.get_extension() != "txt":
			continue
		var text := FileAccess.get_file_as_string(path.path_join(f))
		out.append(RoomChunk.parse(text))
	return out
