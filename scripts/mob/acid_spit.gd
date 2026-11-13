class_name AcidSpit
extends Projectile
## The infested captain's spit (#34): a slow acid glob lobbed on an arc. A Projectile with gravity, so it hits
## world + player only (mob shots never hurt mobs) and ray-steps like a bullet. Simulation only.

const COLOR := Color(0.6, 0.95, 0.25)
## The shortest flight, so a close target still gets a lob rather than a flat shot.
const MIN_FLIGHT := 0.35

var gravity := 400.0


func _init() -> void:
	max_life = 3.0
	color = COLOR


## Launch velocity that lands a glob fired from `from` on `to` under `g`, crossing at about `speed` px/s.
static func launch_velocity(from: Vector2, to: Vector2, speed: float, g: float) -> Vector2:
	var d := to - from
	var t := maxf(absf(d.x) / speed, MIN_FLIGHT)
	return Vector2(d.x / t, (d.y - 0.5 * g * t * t) / t)


func _physics_process(delta: float) -> void:
	velocity.y += gravity * delta
	super(delta)


func _draw() -> void:
	draw_circle(Vector2.ZERO, 3.0, COLOR.darkened(0.3))
	draw_circle(Vector2(-0.5, -0.5), 1.8, COLOR)
