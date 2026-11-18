class_name PowerSwitch
extends Area2D
## Wall lever. Press interact (E) while standing next to it to flip it once.

signal flipped

const SIZE := Vector2(24, 32)

var is_on := false
var _player_near := false
var _prompt: WorldLabel # "[E] POWER", above the dark raid tint (#181)


func _ready() -> void:
	collision_layer = 0
	collision_mask = Layers.PLAYER
	monitorable = false
	var shape := RectangleShape2D.new()
	shape.size = SIZE
	var cs := CollisionShape2D.new()
	cs.shape = shape
	cs.position = Vector2(0, -SIZE.y / 2.0)
	add_child(cs)
	body_entered.connect(_on_body.bind(true))
	body_exited.connect(_on_body.bind(false))
	_prompt = WorldLabel.attach(self, Vector2(-4, -30), InputGlyphs.fill("[{interact}] POWER"), Color(1, 1, 1), 60.0)
	InputDevice.hub.device_changed.connect(_on_device_changed)


func _on_body(body: Node2D, entered: bool) -> void:
	if body is Player and _player_near != entered:
		_player_near = entered
		_sync_prompt()
		queue_redraw()


func player_near() -> bool:
	return _player_near


## Returns true if this call flipped the switch.
func try_flip() -> bool:
	if is_on or not _player_near:
		return false
	return flip()


## Flips the switch on (once); true if this call did. The interact key's reach is try_flip's; the dedicated server
## (#268) checks the asking avatar's reach and sight itself and flips it with no sound (`sound` false).
func flip(sound := true) -> bool:
	if is_on:
		return false
	is_on = true
	_sync_prompt()
	if sound:
		Sfx.play(&"power_switch")
	flipped.emit()
	queue_redraw()
	return true


func _draw() -> void:
	# housing
	draw_rect(Rect2(-6, -24, 12, 16), Color(0.3, 0.3, 0.34))
	draw_rect(Rect2(-6, -24, 12, 16), Color(0.55, 0.55, 0.6), false, 1.0)
	var lamp := Color(0.3, 1.0, 0.5) if is_on else Color(1.0, 0.3, 0.25)
	draw_rect(Rect2(-2, -22, 4, 2), lamp)
	# lever: up = on
	var tip := Vector2(3, -21) if is_on else Vector2(3, -11)
	draw_line(Vector2(0, -16), tip, Color(0.85, 0.75, 0.3), 2.0)


func _on_device_changed(_device: int) -> void:
	if is_instance_valid(_prompt):
		_prompt.text = InputGlyphs.fill("[{interact}] POWER")


func _sync_prompt() -> void:
	var on := _player_near and not is_on
	if on and is_instance_valid(_prompt):
		_prompt.lift_above_darkness()
	if is_instance_valid(_prompt):
		_prompt.shown = on
	queue_redraw()
