class_name Casing
extends Node2D
## A 2x1 px shell casing: ejected, falls with gravity, gone after LIFE. Presentation only.

const LIFE := 0.8
const GRAVITY := 600.0

var velocity := Vector2.ZERO
var _age := 0.0


func _process(delta: float) -> void:
	_age += delta
	if _age >= LIFE:
		queue_free()
		return
	velocity.y += GRAVITY * delta
	position += velocity * delta
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, Vector2(2, 1)), Color(0.9, 0.75, 0.3, 1.0 - _age / LIFE * 0.5))
