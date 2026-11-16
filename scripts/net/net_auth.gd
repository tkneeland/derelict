class_name NetAuth
extends RefCounted
## Login (#156, design.md "Login (#156)"): who a connecting peer is. The server never trusts an id the client names.
## A peer proves itself one of two ways in its hello:
##   KIND_STEAM  a Steam auth session ticket, validated by the server's AuthValidator; the player id is `steam_<SteamID64>`
##   KIND_DEV    a dev-login name, honoured only by a DEBUG build started with --allow-dev-login; the id is `dev_<name>`
## A refusal travels back as a one-packet reject (REJECT_MAGIC plus a short code) so the client can say why.

const KIND_DEV := 0
const KIND_STEAM := 1
## An auth session ticket is at most 1024 bytes (Steamworks).
const MAX_TICKET_BYTES := 1024
const REJECT_MAGIC := 0x52
## The dev name is the id minus the "dev_" prefix, so the whole id stays within ProfileStore's 32 characters.
const DEV_NAME_PATTERN := "^[A-Za-z0-9_-]{1,28}\\z"
const STEAM_ID_PATTERN := "^[0-9]{17}\\z"

## Reject code -> what the client shows.
const MESSAGES := {
	"bad_hello": "The server could not understand the login.",
	"version": "This game version does not match the server's.",
	"token": "The server refused the connection token.",
	"timeout": "The server did not receive a login in time.",
	"dev_disabled": "This server does not allow the debug login.",
	"bad_name": "That debug login name is not allowed.",
	"invalid_ticket": "Steam did not accept your login. Restart Steam and try again.",
	"unavailable": "The server cannot check Steam logins right now.",
	"in_use": "This account is already connected to the server.",
	"no_steam": "Steam is not running, so you cannot log in. Start Steam and try again.",
}

static var _dev_regex: RegEx
static var _steam_regex: RegEx


## `dev_<name>` for a valid dev-login name, else "".
static func dev_player_id(login_name: Variant) -> String:
	if typeof(login_name) != TYPE_STRING:
		return ""
	if _dev_regex == null:
		_dev_regex = RegEx.create_from_string(DEV_NAME_PATTERN)
	return "dev_" + login_name if _dev_regex.search(login_name) != null else ""


## `steam_<id>` for a SteamID64 (exactly 17 digits), else "".
static func steam_player_id(steam_id: Variant) -> String:
	if typeof(steam_id) != TYPE_STRING:
		return ""
	if _steam_regex == null:
		_steam_regex = RegEx.create_from_string(STEAM_ID_PATTERN)
	return "steam_" + steam_id if _steam_regex.search(steam_id) != null else ""


## Server: the debug login. {ok, player_id, error (a reject code)}. Refused unless this is a debug build AND the server was
## started with --allow-dev-login, so a release build can never grant one, whatever the flags say.
static func dev_login(login_name: String, allow_flag: bool, debug: bool) -> Dictionary:
	if not (allow_flag and debug):
		return {"ok": false, "player_id": "", "error": "dev_disabled"}
	var id := dev_player_id(login_name)
	if id.is_empty():
		return {"ok": false, "player_id": "", "error": "bad_name"}
	return {"ok": true, "player_id": id, "error": ""}


## What the client shows for a reject code (an unknown code gets a generic line, never the raw text).
static func message_for(code: String) -> String:
	return str(MESSAGES.get(code, "The server refused the login."))


static func encode_reject(code: String) -> PackedByteArray:
	var b := PackedByteArray([REJECT_MAGIC])
	b.append_array(code.to_utf8_buffer())
	return b


## The reject code in `b`, or "" when it is not a reject packet.
static func decode_reject(b: PackedByteArray) -> String:
	if b.size() < 2 or b.size() > 32 or b[0] != REJECT_MAGIC:
		return ""
	return b.slice(1).get_string_from_utf8()
