extends CanvasLayer
## Debug HUD: HP / ammo / weight readout and a code-drawn crosshair
## (the OS cursor is hidden), plus the raid timer and extract progress bar.

@export var player_path: NodePath
@export var raid_path: NodePath

var _player: Player
var _raid: Raid
var _raid_panel: Control
@onready var _label: Label = $Label
@onready var _crosshair: Control = $Crosshair


func _ready() -> void:
	_player = get_node_or_null(player_path) as Player
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	_crosshair.draw.connect(_draw_crosshair)
	_raid = get_node_or_null(raid_path) as Raid
	_raid_panel = Control.new()
	_raid_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_raid_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_raid_panel)
	move_child(_raid_panel, _crosshair.get_index())
	_raid_panel.draw.connect(_draw_raid)


func _process(_delta: float) -> void:
	if _player == null:
		return
	var p := _player
	var ammo_text := "RELOADING" if p.reloading else "%d/%d" % [p.ammo, p.magazine_size]
	var text := "HP %d/%d   AMMO %s   WEIGHT %.2f" % [p.hp, p.max_hp, ammo_text, p.weight]
	if get_node("/root/Debug").enabled:
		text += "  (jump x%.2f, climb x%.2f)\n%s\ndebug: K hurt 10  T timer->30s" % [
			lerpf(1.0, p.heavy_jump_factor, p.weight), lerpf(1.0, p.heavy_climb_factor, p.weight),
			"A/D run  W/S ladder  S crouch  Space/W jump  S+Space drop  LMB fire  R reload  [ ] weight  E use",
		]
	_label.text = text
	_crosshair.queue_redraw()
	_raid_panel.queue_redraw()


func _draw_raid() -> void:
	if _raid == null:
		return
	var font := ThemeDB.fallback_font
	var vp := _raid_panel.size
	# Raid timer, top right. Turns red in the last minute.
	var t := Raid.format_time(_raid.time_left)
	var tcol := Color(1, 0.35, 0.3) if _raid.time_left <= 60.0 else Color(0.9, 0.95, 1)
	var tw := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	_raid_panel.draw_string_outline(font, Vector2(vp.x - tw - 8, 20), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, 3, Color.BLACK)
	_raid_panel.draw_string(font, Vector2(vp.x - tw - 8, 20), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, tcol)
	# Extract progress bar, lower centre, while standing in an open zone.
	if _raid.current_zone != null and not _raid.is_over():
		var w := 160.0
		var r := Rect2((vp.x - w) / 2.0, vp.y - 60.0, w, 6.0)
		_raid_panel.draw_rect(r.grow(1.0), Color(0, 0, 0, 0.8))
		_raid_panel.draw_rect(Rect2(r.position, Vector2(w * _raid.extract_fraction(), r.size.y)), Color(0.3, 1.0, 0.5))
		var msg := "EXTRACTING %s  %.1fs" % [_raid.current_zone.zone_name, maxf(_raid.extract_time - _raid.extract_progress, 0.0)]
		var mw := font.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x
		_raid_panel.draw_string_outline(font, Vector2((vp.x - mw) / 2.0, r.position.y - 4), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, 2, Color.BLACK)
		_raid_panel.draw_string(font, Vector2((vp.x - mw) / 2.0, r.position.y - 4), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1, 1, 1))


func _draw_crosshair() -> void:
	var m := _crosshair.get_local_mouse_position().round()
	var c := Color(1, 1, 1, 0.9)
	for d in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		_crosshair.draw_line(m + d * 3.0, m + d * 6.0, c, 1.0)
	if _player and _player.reloading:
		_crosshair.draw_arc(m, 9.0, -PI / 2.0, -PI / 2.0 + TAU * _player.reload_progress, 16, Color(1, 0.8, 0.3), 1.0)
