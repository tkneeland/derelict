class_name Dummy
extends CharacterBody2D
## Target dummy: has HP, flashes and staggers when hit, bursts when killed.
## Collision layer 4 (enemies) so projectiles hit it; it does not block the player.

signal died(dummy: Dummy)

@export var max_hp := 100.0
@export var gravity := 950.0
@export var knockback := 50.0
@export var friction := 400.0

var hp := 100.0
var _flash := 0.0
var _shake := 0.0
var _dead := false


func _ready() -> void:
	collision_layer = Layers.ENEMY
	collision_mask = Layers.WORLD | Layers.PLATFORM # stands on one-way platforms, like mobs (#13)
	hp = max_hp
	add_to_group(&"damageable")
	FogOfWar.register(self)


func damage_center() -> Vector2:
	return global_position + Vector2(0, -15)


## Fog sample points (D4): feet, centre, head, and left/right edges at mid-height,
## each inset 1 px inside the 12x30 collision box.
func fog_sample_points() -> PackedVector2Array:
	var p := global_position
	return PackedVector2Array([p + Vector2(0, -1), p + Vector2(0, -15), p + Vector2(0, -29),
		p + Vector2(-5, -15), p + Vector2(5, -15)])


func take_damage(amount: float, dir: Vector2 = Vector2.ZERO, at: Vector2 = Vector2.ZERO, _source: Node = null) -> void:
	if _dead:
		return
	hp -= amount
	_flash = 0.07
	_shake = 2.0
	velocity.x += signf(dir.x) * knockback
	if hp <= 0.0:
		_die()
	else:
		Sfx.play_at(&"hit_dummy", global_position + Vector2(0, -15))


func _die() -> void:
	_dead = true
	Sfx.play_at(&"dummy_death", global_position + Vector2(0, -15))
	Fx.burst(get_parent(), global_position, Color(0.9, 0.35, 0.3))
	died.emit(self)
	queue_free()


func _physics_process(delta: float) -> void:
	_flash = maxf(_flash - delta, 0.0)
	_shake = move_toward(_shake, 0.0, 20.0 * delta)
	velocity.y = minf(velocity.y + gravity * delta, 600.0)
	if is_on_floor():
		velocity.x = move_toward(velocity.x, 0.0, friction * delta)
	move_and_slide()
	queue_redraw()


func _draw() -> void:
	var off := Vector2(randf_range(-_shake, _shake), 0.0)
	var col := Color.WHITE if _flash > 0.0 else Color(0.75, 0.3, 0.3)
	draw_rect(Rect2(Vector2(-6, -30) + off, Vector2(12, 30)), col)
	draw_rect(Rect2(Vector2(-4, -26) + off, Vector2(8, 3)), Color(1, 0.85, 0.2) if _flash <= 0.0 else col)
	# HP bar
	var pct := clampf(hp / max_hp, 0.0, 1.0)
	draw_rect(Rect2(-8, -36, 16, 2), Color(0.15, 0.15, 0.15))
	draw_rect(Rect2(-8, -36, 16.0 * pct, 2), Color(0.3, 0.9, 0.4))
