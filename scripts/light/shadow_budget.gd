class_name ShadowBudget
extends Node
## Perf (#121): each shadow-casting 2D light costs a render pass over the occluders, and on the GL Compatibility
## renderer a dozen of them took a raid from 60 fps to ~10 (frames of 100 ms and more). Only the `max_shadowed`
## emergency lights nearest the player keep `shadow_enabled`; the rest are plain dim red glows. The player's own
## lights (flashlight, headlamp) always cast shadows, since they are what you see by.

const REFRESH := 0.2

var max_shadowed := 3
var _lights: Array[PointLight2D] = []
var _player: Node2D
var _t := 0.0


func setup(lights: Array[PointLight2D], player: Node2D, max_count := 3) -> void:
	_lights = lights
	_player = player
	max_shadowed = max_count
	refresh()


func _process(delta: float) -> void:
	_t += delta
	if _t >= REFRESH:
		_t = 0.0
		refresh()


## Shadows on for the nearest `max_shadowed` lights to the player, off for the rest.
func refresh() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var live: Array[PointLight2D] = []
	for l in _lights:
		if is_instance_valid(l):
			live.append(l)
	var at := _player.global_position
	live.sort_custom(func(a: PointLight2D, b: PointLight2D) -> bool:
		return a.global_position.distance_squared_to(at) < b.global_position.distance_squared_to(at))
	for i in live.size():
		var on := i < max_shadowed
		if live[i].shadow_enabled != on:
			live[i].shadow_enabled = on
