class_name LairLights
extends Node
## The bridge's lights die (#34). Presentation only: it follows the captain's phase, which the simulation decides.
## In phase 3 every emergency light in the lair goes off, and while the enraged captain lives any emergency light
## within FADE_RADIUS of it fades toward black (its colour, so Ambience's energy flicker still works on top).

const FADE_RADIUS := 128.0

var _captain: Captain
var _lair := Rect2()
var _lights: Array[PointLight2D] = []
var _base: Array[Color] = []


## `lights` are Darkness' emergency lights; `lair` is the lair's pixel rect.
func setup(captain: Captain, lights: Array, lair: Rect2) -> void:
	_captain = captain
	_lair = lair
	for l in lights:
		_lights.append(l)
		_base.append((l as PointLight2D).color)
	captain.phase_changed.connect(_on_phase_changed)


func _on_phase_changed(phase: int) -> void:
	if phase < 3:
		return
	for l in _lights:
		if is_instance_valid(l) and _lair.has_point(l.global_position):
			l.enabled = false


func _process(_delta: float) -> void:
	if not is_instance_valid(_captain) or _captain.phase < 3:
		return
	var alive := _captain.state != Mob.State.DEAD
	var at := _captain.centre_global()
	for i in _lights.size():
		var l := _lights[i]
		if not is_instance_valid(l):
			continue
		var k := clampf(l.global_position.distance_to(at) / FADE_RADIUS, 0.0, 1.0) if alive else 1.0
		l.color = Color(_base[i].r * k, _base[i].g * k, _base[i].b * k, _base[i].a)
