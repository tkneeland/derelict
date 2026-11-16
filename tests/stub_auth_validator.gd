class_name StubAuthValidator
extends AuthValidator
## Test double for the Steam validator (#156): a table of valid tickets (hex of the bytes -> SteamID64). Anything else is
## an invalid ticket. While `hold` is true validate() waits (a slow Steam), so a test can drop the peer mid-validation.

var tickets := {}
var calls := 0
var hold := false
var tree: SceneTree


func add(ticket: PackedByteArray, steam_id: String) -> void:
	tickets[ticket.hex_encode()] = steam_id


func validate(ticket: PackedByteArray) -> Dictionary:
	calls += 1
	while hold and tree != null:
		await tree.process_frame
	var key := ticket.hex_encode()
	if tickets.has(key):
		return {"ok": true, "steam_id": tickets[key], "error": ""}
	return {"ok": false, "steam_id": "", "error": "invalid_ticket"}
