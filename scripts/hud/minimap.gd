class_name Minimap
extends Control
## HUD minimap (#23): explored terrain only, one pixel per tile. Presentation
## only; decides nothing.
## Source of truth is FogOfWar's seen memory: a tile appears once it has been
## seen. Each physics tick (after the fog's) only rows whose seen state changed
## are rewritten, and the texture is uploaded at most once. With no live fog,
## or a disabled one, the whole level is shown.

const SOLID_COLOR := Color(0.78, 0.81, 0.88, 1.0)
const PLATFORM_COLOR := Color(0.72, 0.62, 0.38, 1.0)
const AIR_COLOR := Color(0.16, 0.2, 0.27, 0.85)
const PANEL_COLOR := Color(0.02, 0.02, 0.04, 0.55)
const BORDER_COLOR := Color(0.6, 0.66, 0.78, 0.8)

## Rows rewritten on the last refresh, and its cost in microseconds.
var last_rows_rewritten := 0
var last_update_usec := 0

var _level: Level
var _player: Player
var _fog: FogOfWar
var _terrain := PackedByteArray() # RGBA8 per tile, every tile revealed
var _bytes := PackedByteArray() # RGBA8 per tile, as uploaded
var _known := PackedByteArray() # seen memory the image was last built from
var _full := false # showing the whole level (no live, enabled fog)
var _img: Image
var _tex: ImageTexture


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	process_physics_priority = 110 # after the fog's tick (100)


## fog may be null: the minimap then shows the whole level.
func setup(level: Level, player: Player, fog: FogOfWar) -> void:
	_level = level
	_player = player
	_fog = fog
	_terrain = PackedByteArray()
	_known = PackedByteArray()
	_known.resize(Level.W * Level.H)
	_bytes = PackedByteArray()
	_bytes.resize(Level.W * Level.H * 4)
	_full = false
	_img = Image.create_from_data(Level.W, Level.H, false, Image.FORMAT_RGBA8, _bytes)
	_tex = ImageTexture.create_from_image(_img)


# --- query API -----------------------------------------------------------------

## Minimap colour of a level cell as uploaded (alpha 0 = not drawn).
func pixel(cell: Vector2i) -> Color:
	if _bytes.is_empty() or cell.x < 0 or cell.y < 0 or cell.x >= Level.W or cell.y >= Level.H:
		return Color(0, 0, 0, 0)
	var o := (cell.y * Level.W + cell.x) * 4
	return Color8(_bytes[o], _bytes[o + 1], _bytes[o + 2], _bytes[o + 3])


# --- update --------------------------------------------------------------------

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
		_terrain = _build_terrain()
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
	if _tex == null:
		return
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, PANEL_COLOR)
	draw_rect(r.grow(-0.5), BORDER_COLOR, false, 1.0)
	draw_texture_rect(_tex, Rect2(Vector2.ONE, Vector2(Level.W, Level.H)), false)
