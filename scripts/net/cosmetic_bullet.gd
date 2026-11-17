class_name CosmeticBullet
extends Node2D
## A bullet a networked client only DRAWS (#264 D2, design.md "Networking" N11/N12). It has no physics, no collision and
## no damage: NetClient moves it each tick and removes it when the server says the real bullet ended. Never a Projectile.

var velocity := Vector2.ZERO
var color := Color(1.0, 0.92, 0.55)
var tracer_length := 22.0
var travelled := 0.0
## A mob's acid glob (PROJ_ACID): drawn as AcidSpit draws it.
var acid := false
## px/s^2 added to the velocity's y each tick: the shooter's spit gravity an acid event carries (AcidSpit.gravity), so
## the drawn arc follows the server's; 0 for a bullet.
var gravity := 0.0


func _draw() -> void:
	if acid:
		draw_circle(Vector2.ZERO, 3.0, AcidSpit.COLOR.darkened(0.3))
		draw_circle(Vector2(-0.5, -0.5), 1.8, AcidSpit.COLOR)
		return
	var dir := velocity.normalized()
	var tl := minf(tracer_length, travelled + 4.0)
	var tail := color
	tail.a = 0.0
	draw_polyline_colors(PackedVector2Array([-dir * tl, Vector2.ZERO]), PackedColorArray([tail, color]), 1.0)
	draw_rect(Rect2(Vector2(-1, -1), Vector2(2, 2)), Color.WHITE)
