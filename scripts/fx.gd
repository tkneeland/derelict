class_name Fx
extends Node2D
## Tiny code-drawn effects: impact sparks, death bursts, damage numbers.

enum Kind { PARTICLES, NUMBER, PING }

var kind := Kind.PARTICLES
var life := 0.0
var max_life := 0.2
var color := Color.WHITE
var gravity := 0.0
var ping_radius := 0.0
var text := ""
var _parts: Array[Dictionary] = [] # {p: Vector2, v: Vector2}
## Sparks are judged at the impact point nudged 3 px back along the hit normal,
## so a spark on a visible wall face is not culled (W3).
var fog_point := Vector2.ZERO
var _has_fog_point := false


static func spark(parent: Node, at: Vector2, normal: Vector2, col := Color(1.0, 0.85, 0.4)) -> void:
	var f := Fx.new()
	f.color = col
	f.max_life = 0.18
	for i in 5:
		var dir := normal.rotated(randf_range(-1.1, 1.1))
		f._parts.append({"p": Vector2.ZERO, "v": dir * randf_range(60.0, 160.0)})
	f.fog_point = at + normal * 3.0
	f._has_fog_point = true
	_add(parent, f, at)


static func burst(parent: Node, at: Vector2, col: Color, count := 24) -> void:
	var f := Fx.new()
	f.color = col
	f.max_life = 0.7
	f.gravity = 500.0
	for i in count:
		var dir := Vector2.UP.rotated(randf_range(-PI * 0.8, PI * 0.8))
		f._parts.append({"p": Vector2(randf_range(-5, 5), randf_range(-24, 0)), "v": dir * randf_range(60.0, 220.0)})
	_add(parent, f, at)


static func number(parent: Node, at: Vector2, value: float, col := Color(1, 1, 1)) -> void:
	var f := Fx.new()
	f.kind = Kind.NUMBER
	f.color = col
	f.max_life = 0.6
	f.text = str(int(round(value)))
	# In a dark raid the number goes on the untinted world-space layer (#100) so it reads at full brightness.
	var host: Node = parent
	if parent.is_inside_tree():
		var layer := parent.get_tree().get_first_node_in_group(Darkness.TOP_GROUP)
		if layer != null:
			host = layer
	_add(host, f, at + Vector2(randf_range(-4, 4), 0))


## An expanding ring that is never fog-hidden: a loud sound's ping, shown even from out of sight.
static func ping(parent: Node, at: Vector2, radius: float, col := Color(1.0, 0.8, 0.4)) -> void:
	var f := Fx.new()
	f.kind = Kind.PING
	f.color = col
	f.max_life = 0.4
	f.ping_radius = radius
	f.z_index = 10
	parent.add_child(f) # deliberately not registered with the fog
	f.global_position = at


static func _add(parent: Node, f: Fx, at: Vector2) -> void:
	f.z_index = 10
	FogOfWar.register(f)
	parent.add_child(f)
	f.global_position = at


## Bursts and numbers are judged by their origin (no per-particle occlusion).
func fog_sample_points() -> PackedVector2Array:
	return PackedVector2Array([fog_point if _has_fog_point else global_position])


func _process(delta: float) -> void:
	life += delta
	if life >= max_life:
		queue_free()
		return
	if kind == Kind.NUMBER:
		position.y -= 20.0 * delta # 12 px over 0.6 s
	for part in _parts:
		var v: Vector2 = part.v
		v.y += gravity * delta
		part.v = v
		part.p = (part.p as Vector2) + v * delta
	queue_redraw()


func _draw() -> void:
	var c := color
	c.a = 1.0 - life / max_life
	if kind == Kind.PING:
		draw_arc(Vector2.ZERO, ping_radius * (life / max_life), 0.0, TAU, 32, c, 2.0)
		return
	if kind == Kind.NUMBER:
		draw_string(ThemeDB.fallback_font, Vector2(-8, 0), text, HORIZONTAL_ALIGNMENT_CENTER, 16, 8, c)
		return
	for part in _parts:
		var p: Vector2 = part.p
		draw_rect(Rect2(p.round(), Vector2(1, 1)), c)
