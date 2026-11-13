class_name InputDevice
extends Node
## Last-used input device (#102): keyboard/mouse (KBM) or a gamepad (PAD). A pad button or a stick
## pushed past STICK_WAKE makes the pad active; a key, a mouse button or real mouse movement makes KBM active.
## The active device picks the aim source (Player) and the button hints, and pad UI focus exists only while the
## pad is active. Input only: nothing here decides simulation.
## The InputDeviceFeed autoload is an instance of this script that feeds every event to note(). The state is static
## (read it as InputDevice.is_pad()) because autoload identifiers do not compile under `godot -s` (see DebugGate).

const KBM := 0
const PAD := 1
## Stick deflection that counts as using the pad (drift below this never switches).
const STICK_WAKE := 0.25

static var current := KBM
## Emits device_changed(device) when the active device changes.
static var hub := Hub.new()


class Hub:
	signal device_changed(device: int)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _input(event: InputEvent) -> void:
	note(event)


static func is_pad() -> bool:
	return current == PAD


## Updates the active device from one input event.
static func note(event: InputEvent) -> void:
	var d := current
	if event is InputEventJoypadButton:
		if event.pressed:
			d = PAD
	elif event is InputEventJoypadMotion:
		if absf(event.axis_value) >= STICK_WAKE:
			d = PAD
	elif event is InputEventKey or event is InputEventMouseButton:
		if event.pressed:
			d = KBM
	elif event is InputEventMouseMotion:
		if event.relative.length_squared() > 0.0:
			d = KBM
	if d != current:
		current = d
		hub.device_changed.emit(d)


## True for events from a pad (pad UI handlers ignore everything else).
static func is_pad_event(event: InputEvent) -> bool:
	return event is InputEventJoypadButton or event is InputEventJoypadMotion


## Grid step for a pad UI navigation press (d-pad or left stick via ui_left/right/up/down), else ZERO.
static func nav_step(event: InputEvent) -> Vector2i:
	if not is_pad_event(event):
		return Vector2i.ZERO
	if event.is_action_pressed(&"ui_left"):
		return Vector2i.LEFT
	if event.is_action_pressed(&"ui_right"):
		return Vector2i.RIGHT
	if event.is_action_pressed(&"ui_up"):
		return Vector2i.UP
	if event.is_action_pressed(&"ui_down"):
		return Vector2i.DOWN
	return Vector2i.ZERO
