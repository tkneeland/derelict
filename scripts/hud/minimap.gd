class_name Minimap
extends Control
## HUD minimap (#23): explored terrain only, one pixel per tile. Presentation
## only; decides nothing.
## Source of truth is FogOfWar's seen memory: a tile appears once it has been
## seen. The map is a 1 px per tile window of VIEW tiles that follows the
## player, clamped to the real map bounds (the placed rooms' bounding box; the panel
## shrinks to a smaller map; nearest filtering, no scaling). Each physics tick (after the fog's) only rows whose seen state changed
## are rewritten, and the texture is uploaded at most once. With no live fog,
## or a disabled one, the whole level is shown.

const VIEW := Vector2i(128, 64) # window in tiles = pixels
const MARGIN := 8.0 # from the screen's right edge
const TOP := 26.0 # below the raid timer
const SOLID_COLOR := Color(0.78, 0.81, 0.88, 1.0)
const PLATFORM_COLOR := Color(0.72, 0.62, 0.38, 1.0)
const AIR_COLOR := Color(0.16, 0.2, 0.27, 0.85)
const PANEL_COLOR := Color(0.02, 0.02, 0.04, 0.55)
const BORDER_COLOR := Color(0.6, 0.66, 0.78, 0.8)
const EXTRACT_OPEN_COLOR := Color(0.3, 1.0, 0.5)
const EXTRACT_CLOSED_COLOR := Color(0.75, 0.25, 0.2, 0.8)
const SWITCH_COLOR := Color(1.0, 0.8, 0.25)
const SWITCH_ON_COLOR := Color(0.3, 1.0, 0.5)
const DOT_COLOR := Color(1.0, 1.0, 0.55)
const BLINK_MSEC := 250

## Rows rewritten on the last refresh, and its cost in microseconds.
var last_rows_rewritten := 0
var last_update_usec := 0

var _level: Level
var _player: Player
var _fog: FogOfWar
var _raid: Raid
var _breached: Array[int] = [] # indices into level.extracts drawn shut with no Raid (a net client's breach, #327)
var _terrain := PackedByteArray() # RGBA8 per tile, every tile revealed
var _bytes := PackedByteArray() # RGBA8 per tile, as uploaded
var _known := PackedByteArray() # seen memory the image was last built from
var _full := false # showing the whole level (no live, enabled fog)
var _bounds_ready := false
var _bounds := Rect2i() # real map bounds in tiles (placed rooms' bounding box)
var _img: Image
var _tex: ImageTexture


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	process_physics_priority = 110 # after the fog's tick (100)
	# Top-right of the HUD, under the raid timer: VIEW plus a 1 px border.
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	offset_right = -MARGIN
	offset_left = -MARGIN - VIEW.x - 2
	offset_top = TOP
	offset_bottom = TOP + VIEW.y + 2


## fog may be null: the minimap then shows the whole level. raid may be null:
## conditional extracts then count as closed.
func setup(level: Level, player: Player, fog: FogOfWar, raid: Raid = null) -> void:
	_level = level
	_player = player
	_fog = fog
	_raid = raid
	_terrain = PackedByteArray()
	_known = PackedByteArray()
	_known.resize(Level.W * Level.H)
	_bytes = PackedByteArray()
	_bytes.resize(Level.W * Level.H * 4)
	_full = false
	_bounds = Rect2i()
	_bounds_ready = false
	_img = Image.create_from_data(Level.W, Level.H, false, Image.FORMAT_RGBA8, _bytes)
	_tex = ImageTexture.create_from_image(_img)


# --- query API -----------------------------------------------------------------

## Minimap colour of a level cell as uploaded (alpha 0 = not drawn).
func pixel(cell: Vector2i) -> Color:
	if _bytes.is_empty() or cell.x < 0 or cell.y < 0 or cell.x >= Level.W or cell.y >= Level.H:
		return Color(0, 0, 0, 0)
	var o := (cell.y * Level.W + cell.x) * 4
	return Color8(_bytes[o], _bytes[o + 1], _bytes[o + 2], _bytes[o + 3])


## Real map bounds in tiles (#184): the bounding box of the placed rooms, so empty grid
## cells at the edges never show. The whole level when it has no room layout (fixed).
func map_bounds() -> Rect2i:
	if _level == null:
		return Rect2i()
	var full := Rect2i(0, 0, Level.W, Level.H)
	var rl := _level.room_layout
	if _level.layout == Level.Layout.FIXED or rl == null or rl.rooms.is_empty():
		return full
	var lo := Vector2i(1 << 30, 1 << 30)
	var hi := Vector2i(-1, -1)
	for c: Vector2i in rl.rooms:
		lo = Vector2i(mini(lo.x, c.x), mini(lo.y, c.y))
		hi = Vector2i(maxi(hi.x, c.x), maxi(hi.y, c.y))
	var r := Rect2i(lo * Vector2i(RoomChunk.W, RoomChunk.H), (hi - lo + Vector2i.ONE) * Vector2i(RoomChunk.W, RoomChunk.H))
	return r.intersection(full)


## Map window size in tiles: VIEW, or the map when it is smaller in an axis.
func view_size() -> Vector2i:
	var b := _ensure_bounds()
	return Vector2i(mini(VIEW.x, b.size.x), mini(VIEW.y, b.size.y))


## Top-left level tile of the map window: centred on the player, clamped so
## the window stays inside the real map bounds.
func view_origin() -> Vector2i:
	if _level == null or not is_instance_valid(_player):
		return Vector2i.ZERO
	var b := _ensure_bounds()
	var v := view_size()
	var c := Vector2i(_player_tile().floor())
	return Vector2i(clampi(c.x - v.x / 2, b.position.x, b.end.x - v.x), clampi(c.y - v.y / 2, b.position.y, b.end.y - v.y))


## Cached map bounds, computed once the level is built; also sizes the panel then.
func _ensure_bounds() -> Rect2i:
	if not _bounds_ready and _level != null:
		if not _level.is_built:
			return map_bounds()
		_bounds = map_bounds()
		_bounds_ready = true
		_apply_size()
	return _bounds


## Resize the panel to the map window (VIEW plus a 1 px border), anchored top-right.
func _apply_size() -> void:
	var v := view_size()
	offset_left = -MARGIN - v.x - 2
	offset_bottom = TOP + v.y + 2


## Player dot in this control's pixels (whole pixels, border included).
func player_dot() -> Vector2:
	if _level == null or not is_instance_valid(_player):
		return Vector2(-1, -1)
	return (Vector2.ONE + _player_tile() - Vector2(view_origin())).floor()


## Player position in tiles: half a tile above the feet (inside the body).
func _player_tile() -> Vector2:
	var p := _player.global_position - _level.global_position - Vector2(0, Level.TILE / 2.0)
	return p / float(Level.TILE)


## Markers for world features whose tile has been seen: extracts
## {kind "extract", name, open, rect (tiles)} and the power switch
## {kind "switch", name, open (switched on), rect}. Never enemies.
func markers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _level == null:
		return out
	var t := float(Level.TILE)
	for e: Dictionary in _level.extracts:
		var r: Rect2 = e.rect
		var cells := Rect2i(Vector2i((r.position / t).floor()), Vector2i((r.size / t).ceil()))
		if _any_seen(cells):
			out.append({"kind": "extract", "name": e.name, "open": _extract_open(e), "rect": cells,
				"extract_kind": e.get("kind", "open")})
	var sc := Vector2i(((_level.power_switch_pos - Vector2(0, t / 2.0)) / t).floor())
	if _any_seen(Rect2i(sc, Vector2i.ONE)):
		var on := _raid != null and _raid.power_switch != null and _raid.power_switch.is_on
		out.append({"kind": "switch", "name": "POWER", "open": on, "rect": Rect2i(sc, Vector2i.ONE)})
	return out


func _any_seen(cells: Rect2i) -> bool:
	if _full:
		return true
	if _known.is_empty():
		return false
	for y in range(maxi(cells.position.y, 0), mini(cells.end.y, Level.H)):
		for x in range(maxi(cells.position.x, 0), mini(cells.end.x, Level.W)):
			if _known[y * Level.W + x]:
				return true
	return false


## A client (no Raid) that knows which extracts are breached (#327) draws them shut: indices into level.extracts.
func set_breached(indices: Array[int]) -> void:
	_breached = indices


func _extract_open(e: Dictionary) -> bool:
	if _raid == null and _level != null:
		for i in _breached:
			if i >= 0 and i < _level.extracts.size() and _level.extracts[i].name == e.name:
				return false
	if _raid != null:
		for z in _raid.zones:
			if z.zone_name == e.name:
				return z.is_open
	return not e.conditional


# --- update --------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_minimap"):
		visible = not visible
		get_viewport().set_input_as_handled()


func _physics_process(_delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_refresh()
	last_update_usec = Time.get_ticks_usec() - t0


func _process(_delta: float) -> void:
	queue_redraw()


func _refresh() -> void:
	last_rows_rewritten = 0
	if _level == null or not _level.is_built:
		return
	if _terrain.is_empty():
		if _img.get_width() != Level.W or _img.get_height() != Level.H:
			# setup() ran before the level was built: size the buffers to the real map.
			_known.resize(Level.W * Level.H)
			_bytes.resize(Level.W * Level.H * 4)
			_img = Image.create_from_data(Level.W, Level.H, false, Image.FORMAT_RGBA8, _bytes)
			_tex = ImageTexture.create_from_image(_img)
		_terrain = _build_terrain()
		_bounds_ready = false
		_ensure_bounds()
	var live := _fog != null and is_instance_valid(_fog) and _fog.enabled
	if not live:
		if not _full:
			_full = true
			_bytes = _terrain.duplicate()
			last_rows_rewritten = Level.H
			_upload()
		return
	if _full:
		# Back to fog: rebuild from nothing seen.
		_full = false
		_bytes.fill(0)
		_known.fill(0)
		_upload()
	var seen := _fog.seen_memory()
	if seen == _known:
		return
	var w := Level.W
	for y in Level.H:
		var a := y * w
		if seen.slice(a, a + w) == _known.slice(a, a + w):
			continue
		last_rows_rewritten += 1
		for i in range(a, a + w):
			if seen[i] != _known[i]:
				_bytes.encode_u32(i * 4, _terrain.decode_u32(i * 4) if seen[i] else 0)
	_known = seen.duplicate() # packed arrays are shared by reference
	_upload()


func _upload() -> void:
	_img.set_data(Level.W, Level.H, false, Image.FORMAT_RGBA8, _bytes)
	_tex.update(_img)


## Every tile's revealed colour: solid light, platforms and ladders amber,
## open air dark-tinted. The level is static, so this is built once.
func _build_terrain() -> PackedByteArray:
	var img := Image.create_empty(Level.W, Level.H, false, Image.FORMAT_RGBA8)
	for y in Level.H:
		for x in Level.W:
			var c := Vector2i(x, y)
			var col := AIR_COLOR
			if _level.get_cell_source_id(c) != -1:
				col = SOLID_COLOR if _level.get_cell_atlas_coords(c) == Level.T_SOLID else PLATFORM_COLOR
			img.set_pixel(x, y, col)
	return img.get_data()


# --- drawing -------------------------------------------------------------------

func _draw() -> void:
	if _tex == null or _level == null:
		return
	_ensure_bounds() # sizes the panel before the first frame is drawn
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, PANEL_COLOR)
	draw_rect(r.grow(-0.5), BORDER_COLOR, false, 1.0)
	var o := view_origin()
	var area := Rect2(Vector2.ONE, Vector2(view_size()))
	draw_texture_rect_region(_tex, area, Rect2(Vector2(o), Vector2(view_size())))
	var blink_on := (Time.get_ticks_msec() / BLINK_MSEC) % 2 == 0
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() / 250.0)
	for m in markers():
		var cells: Rect2i = m.rect
		var mr := Rect2(Vector2.ONE + Vector2(cells.position - o), Vector2(cells.size))
		if m.kind == "extract":
			if m.open: # glow: soft halo plus a pulsing core
				_rect_clipped(mr.grow(1.0), Color(EXTRACT_OPEN_COLOR, 0.25 + 0.2 * pulse), area)
				_rect_clipped(mr, Color(EXTRACT_OPEN_COLOR, 0.65 + 0.35 * pulse), area)
			else:
				_rect_clipped(mr, EXTRACT_CLOSED_COLOR, area)
		else:
			_rect_clipped(mr.grow(0.5).abs(), SWITCH_ON_COLOR if m.open else SWITCH_COLOR, area)
	var d := player_dot()
	_rect_clipped(Rect2(d - Vector2(1.5, 1.5), Vector2(4, 4)), Color(0, 0, 0, 0.8), area)
	_rect_clipped(Rect2(d - Vector2(0.5, 0.5), Vector2(2, 2)), DOT_COLOR if blink_on else Color(DOT_COLOR, 0.35), area)


func _rect_clipped(rect: Rect2, col: Color, clip: Rect2) -> void:
	var c := rect.intersection(clip)
	if c.has_area():
		draw_rect(c, col)
