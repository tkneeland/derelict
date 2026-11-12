class_name ExtractZone
extends Area2D
## An exit point. Stand inside it (while open) to extract; the Raid owns the
## countdown. Conditional zones start closed until something opens them.
## Detects the player layer only.

var zone_name := ""
var size := Vector2.ZERO
var conditional := false
var is_open := true
var progress := 0.0 # 0..1, set by the Raid for drawing

var _player_inside := false
var _drawn_progress := 0.0


func setup(p_name: String, rect: Rect2, p_conditional: bool) -> void:
	zone_name = p_name
	size = rect.size
	position = rect.position
	conditional = p_conditional
	is_open = not p_conditional
	collision_layer = 0
	collision_mask = Layers.PLAYER
	monitorable = false
	var shape := RectangleShape2D.new()
	shape.size = size
	var cs := CollisionShape2D.new()
	cs.shape = shape
	cs.position = size / 2.0
	add_child(cs)
	body_entered.connect(_on_body.bind(true))
	body_exited.connect(_on_body.bind(false))


func _on_body(body: Node2D, entered: bool) -> void:
	if body is Player:
		_player_inside = entered


func open() -> void:
	is_open = true
	queue_redraw()


func has_player() -> bool:
	return _player_inside


func _process(_delta: float) -> void:
	# Open zones pulse; closed zones only redraw when their progress bar changes.
	if is_open or progress != _drawn_progress:
		_drawn_progress = progress
		queue_redraw()


func _draw() -> void:
	var col := Color(0.3, 1.0, 0.5) if is_open else Color(1.0, 0.3, 0.25)
	var pulse := 0.12 + 0.06 * sin(Time.get_ticks_msec() / 250.0) if is_open else 0.08
	draw_rect(Rect2(Vector2.ZERO, size), Color(col, pulse))
	draw_rect(Rect2(Vector2.ZERO, size), Color(col, 0.8), false, 1.0)
	# floor beacon strip
	draw_rect(Rect2(0, size.y - 2, size.x, 2), Color(col, 0.9))
	if progress > 0.0:
		draw_rect(Rect2(0, 0, size.x * progress, 2), Color(1, 1, 1, 0.9))
	var font := ThemeDB.fallback_font
	var label := "EXTRACT: " + zone_name if is_open else zone_name + " (NO POWER)"
	draw_string(font, Vector2(0, -3), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(col, 0.95))
