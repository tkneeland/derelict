extends CanvasLayer
## Debug HUD: HP / ammo / weight readout and a code-drawn crosshair
## (the OS cursor is hidden).

@export var player_path: NodePath

var _player: Player
@onready var _label: Label = $Label
@onready var _crosshair: Control = $Crosshair


func _ready() -> void:
	_player = get_node_or_null(player_path) as Player
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	_crosshair.draw.connect(_draw_crosshair)


func _process(_delta: float) -> void:
	if _player == null:
		return
	var p := _player
	var ammo_text := "RELOADING" if p.reloading else "%d/%d" % [p.ammo, p.magazine_size]
	_label.text = "HP %d/%d   AMMO %s   WEIGHT %.2f  (jump x%.2f, climb x%.2f)\n%s" % [
		p.hp, p.max_hp, ammo_text, p.weight,
		lerpf(1.0, p.heavy_jump_factor, p.weight), lerpf(1.0, p.heavy_climb_factor, p.weight),
		"A/D run  W/S ladder  S crouch  Space/W jump  S+Space drop  LMB fire  R reload  [ ] weight",
	]
	_crosshair.queue_redraw()


func _draw_crosshair() -> void:
	var m := _crosshair.get_local_mouse_position().round()
	var c := Color(1, 1, 1, 0.9)
	for d in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		_crosshair.draw_line(m + d * 3.0, m + d * 6.0, c, 1.0)
	if _player and _player.reloading:
		_crosshair.draw_arc(m, 9.0, -PI / 2.0, -PI / 2.0 + TAU * _player.reload_progress, 16, Color(1, 0.8, 0.3), 1.0)
