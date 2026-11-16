class_name AuthValidator
extends RefCounted
## Server-side check of a Steam auth session ticket (#156). `validate` may take a network round trip, so callers `await`
## it. It returns {ok: bool, steam_id: String (SteamID64, when ok), error: String (a NetAuth reject code, when not)}.
## SteamWebValidator is the real one; tests use a stub. It never logs or echoes the ticket.


func validate(_ticket: PackedByteArray) -> Dictionary:
	return {"ok": false, "steam_id": "", "error": "unavailable"}
