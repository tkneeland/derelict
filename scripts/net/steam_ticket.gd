class_name SteamTicket
extends RefCounted
## Client side: the Steam auth session ticket for the hello (#156). It needs GodotSteam (a GDExtension registering the
## `Steam` singleton) with Steam running; without it there is no ticket and the client says so instead of connecting.
## The extension is not bundled yet (the owner adds it with the Steam app id), so this path is UNVERIFIED against real
## Steam; the server side is covered by a stubbed validator.


## The ticket bytes, or an empty array when Steam is not available.
static func fetch() -> PackedByteArray:
	if not Engine.has_singleton("Steam"):
		return PackedByteArray()
	var steam := Engine.get_singleton("Steam")
	var r: Variant = steam.call("getAuthSessionTicket") # GodotSteam: {id, buffer, size}
	if typeof(r) == TYPE_DICTIONARY and r.get("buffer") is PackedByteArray:
		var buf: PackedByteArray = r["buffer"]
		var size := int(r.get("size", buf.size()))
		if size > 0 and size < buf.size():
			buf = buf.slice(0, size)
		if not buf.is_empty() and buf.size() <= NetAuth.MAX_TICKET_BYTES:
			return buf
	return PackedByteArray()
