class_name RoomHistory
extends RefCounted
## The rooms seen last raid (#35), for the assembler's soft avoid: kept in the profile, or in a small `user://` file
## when there is no profile.

static var path := "user://last_rooms.txt"


static func last() -> PackedStringArray:
	if Profile.current != null:
		return Profile.current.last_rooms
	if not FileAccess.file_exists(path):
		return PackedStringArray()
	return FileAccess.get_file_as_string(path).strip_edges().split(",", false)


## Stores this raid's rooms. With a profile they are saved with its next save (Main saves at raid start).
static func remember(ids: PackedStringArray) -> void:
	if Profile.current != null:
		Profile.current.last_rooms = ids
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(",".join(ids))
