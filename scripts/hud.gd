extends CanvasLayer
## Debug HUD: HP / ammo / weight readout and a code-drawn crosshair
## (the OS cursor is hidden), plus the raid timer and extract progress bar.
## - / = step the SFX volume (a real setting, not debug) and flash it briefly.

const SFX_TOAST_TIME := 1.5

@export var player_path: NodePath
@export var raid_path: NodePath

var _player: Player
var _raid: Raid
var _raid_panel: Control
## Brief "SFX -6 dB" readout after a volume key.
var sfx_toast: Label
var _toast_left := 0.0
@onready var _label: Label = $Label
@onready var _crosshair: Control = $Crosshair
var _vignette: Control


func _ready() -> void:
	_player = get_node_or_null(player_path) as Player
	MouseCapture.reset()
	_crosshair.draw.connect(_draw_crosshair)
	_vignette = Control.new()
	_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_vignette)
	move_child(_vignette, _crosshair.get_index())
	_vignette.draw.connect(_draw_vignette)
	_raid = get_node_or_null(raid_path) as Raid
	_raid_panel = Control.new()
	_raid_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_raid_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_raid_panel)
	move_child(_raid_panel, _crosshair.get_index())
	_raid_panel.draw.connect(_draw_raid)
	if _player != null:
		var bar := WeaponBar.new()
		bar.player = _player
		add_child(bar)
		move_child(bar, _crosshair.get_index())
		var gauge := BatteryGauge.new() # flashlight state + charge (#143)
		gauge.player = _player
		add_child(gauge)
		move_child(gauge, _crosshair.get_index())
	sfx_toast = Label.new()
	sfx_toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	sfx_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	sfx_toast.position.y = 40.0
	sfx_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sfx_toast.add_theme_font_size_override("font_size", 8)
	sfx_toast.add_theme_color_override("font_outline_color", Color.BLACK)
	sfx_toast.add_theme_constant_override("outline_size", 2)
	sfx_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sfx_toast.visible = false
	add_child(sfx_toast)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_shake"):
		CombatFeedback.toggle_shake()
		_show_toast(CombatFeedback.shake_label())
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("toggle_ambience"):
		Ambience.toggle()
		_show_toast(Ambience.label())
		get_viewport().set_input_as_handled()
		return
	var steps := 0
	if event.is_action_pressed("sfx_volume_down"):
		steps = -1
	elif event.is_action_pressed("sfx_volume_up"):
		steps = 1
	if steps == 0:
		return
	Sfx.step_volume(steps)
	_show_toast(Sfx.volume_label())
	get_viewport().set_input_as_handled()


func _show_toast(text: String) -> void:
	sfx_toast.text = text
	sfx_toast.visible = true
	_toast_left = SFX_TOAST_TIME


## "PISTOL 12/12  [ammo 60]"; the mag reads RELOADING mid-reload; debug builds with an empty bag show an infinite reserve.
func _gun_text(p: Player) -> String:
	var g := p.gun
	if g == null:
		return "NO GUN"
	var mag := "RELOADING" if p.reloading else "%d/%d" % [p.ammo, g.magazine_size]
	var reserve := p.reserve_ammo()
	var reserve_text := "inf" if reserve <= 0 and DebugGate.on() else str(reserve)
	var text := "%s %s  [ammo %s]" % [g.name.to_upper(), mag, reserve_text]
	var st := p.gun_stack()
	if st != null and st.max_durability > 0.0:
		text += "  JAMMED" if st.jammed() else "  DUR %d%%" % roundi(st.durability / st.max_durability * 100.0)
	return text


func _process(delta: float) -> void:
	CombatFeedback.tick(delta)
	_vignette.queue_redraw()
	if _toast_left > 0.0:
		_toast_left -= delta
		if _toast_left <= 0.0:
			sfx_toast.visible = false
	if _player == null:
		return
	var p := _player
	var text := "HP %d/%d   %s   WEIGHT %.2f" % [p.hp, p.max_hp, _gun_text(p), p.weight]
	if p.armor != null and not p.armor.pieces().is_empty():
		text += "   ARMOR %d%%" % roundi(p.armor.soak() * 100.0) # worn soak (#14); 0% once every piece is broken
	if DebugGate.on():
		text += "  (jump x%.2f, climb x%.2f)\n%s\ndebug: K hurt 10  T timer->30s" % [
			lerpf(1.0, p.heavy_jump_factor, p.weight), lerpf(1.0, p.heavy_climb_factor, p.weight),
			"A/D run  W/S ladder  S crouch  Space/W jump  S+Space drop  wheel/1-3 gun  LMB fire  C melee  R reload  [ ] weight  E use  Q throwable  F consumable",
		]
	_label.text = text
	_crosshair.visible = MouseCapture.captured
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
		var msg := "EXTRACTING %s (%s)  %.1fs" % [_raid.current_zone.zone_name, _raid.current_zone.kind.to_upper(), maxf(_raid.extract_time - _raid.extract_progress, 0.0)]
		var mw := font.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x
		_raid_panel.draw_string_outline(font, Vector2((vp.x - mw) / 2.0, r.position.y - 4), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, 2, Color.BLACK)
		_raid_panel.draw_string(font, Vector2((vp.x - mw) / 2.0, r.position.y - 4), msg, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(1, 1, 1))


func _draw_crosshair() -> void:
	var m := _crosshair.get_local_mouse_position().round()
	var c := Color(1, 1, 1, 0.9)
	for d in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		_crosshair.draw_line(m + d * 3.0, m + d * 6.0, c, 1.0)
	if CombatFeedback.hit_marker_active():
		for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			_crosshair.draw_line(m + d * 3.0, m + d * 5.0, c, 1.0)
	if CombatFeedback.kill_marker_active():
		var red := Color(1, 0.15, 0.1)
		_crosshair.draw_line(m + Vector2(-5, -5), m + Vector2(5, 5), red, 1.0)
		_crosshair.draw_line(m + Vector2(-5, 5), m + Vector2(5, -5), red, 1.0)
	if _player and _player.reloading:
		_crosshair.draw_arc(m, 9.0, -PI / 2.0, -PI / 2.0 + TAU * _player.reload_progress, 16, Color(1, 0.8, 0.3), 1.0)
	if _player and _player.med_using:
		_crosshair.draw_arc(m, 12.0, -PI / 2.0, -PI / 2.0 + TAU * _player.med_progress, 16, Color(0.3, 1.0, 0.4), 1.0)


## Red edge vignette: bands that fade toward the centre, scaled by the hurt alpha.
func _draw_vignette() -> void:
	var a := CombatFeedback.vignette_alpha()
	if a <= 0.0:
		return
	var sz := _vignette.size
	var bands := 8
	var w := 6.0
	for i in bands:
		var col := Color(0.9, 0.05, 0.05, a * (1.0 - float(i) / bands))
		var o := w * i
		_vignette.draw_rect(Rect2(0, o, sz.x, w), col)
		_vignette.draw_rect(Rect2(0, sz.y - o - w, sz.x, w), col)
		_vignette.draw_rect(Rect2(o, 0, w, sz.y), col)
		_vignette.draw_rect(Rect2(sz.x - o - w, 0, w, sz.y), col)
