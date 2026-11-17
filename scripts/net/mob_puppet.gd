class_name MobPuppet
extends Node2D
## A mob a networked client only DRAWS (#266 D2, design.md "Networking", "Server mobs"). It is a plain Node2D: no
## collision, no physics, no AI, never a Mob and never in the `damageable` group. NetClient feeds it the interpolated
## entry (kind, anim state, facing, HP fraction); `dead` draws the kind's dead look (a mob body). The art mirrors each
## kind's offline _draw (placeholder rectangles), without the shake. The captain and stalker (D3) draw as a gunner.

const COLOR_GUNNER := Color(0.62, 0.22, 0.26)
const FLASH_SEC := 0.1

var kind := NetMobs.Kind.GUNNER
var anim := 0 # Mob.State
var facing := 1.0
var hp := 1.0
var dead := false
var _flash := 0.0


## Take an unpacked mob entry's fields; a drop in HP flashes it white, as a hit does offline.
func apply(fields: Dictionary) -> void:
	var new_hp: float = fields.hp
	if new_hp < hp - 0.001:
		_flash = FLASH_SEC
	hp = new_hp
	anim = int(fields.anim)
	facing = float(fields.facing)
	queue_redraw()


func _process(delta: float) -> void:
	if _flash > 0.0:
		_flash -= delta
		queue_redraw()


## The points the client fog tests (as Mob.fog_sample_points, or a body's NetMobs.body_points).
func fog_sample_points() -> PackedVector2Array:
	if dead:
		return NetMobs.body_points(global_position)
	var p := global_position
	return PackedVector2Array([p + Vector2(0, -1), p + Vector2(0, -15), p + Vector2(0, -29),
		p + Vector2(-5, -15), p + Vector2(5, -15)])


func _eye() -> Color:
	return Color(1, 0.85, 0.2) if anim == 0 else Color(1, 0.2, 0.15)


func _bar(x: float, y: float, w: float, h: float) -> void:
	draw_rect(Rect2(x, y, w, h), Color(0.15, 0.15, 0.15))
	draw_rect(Rect2(x, y, w * clampf(hp, 0.0, 1.0), h), Color(0.3, 0.9, 0.4))


func _col(base: Color) -> Color:
	return Color.WHITE if _flash > 0.0 else base


func _draw() -> void:
	match kind:
		NetMobs.Kind.CRAWLER, NetMobs.Kind.SWARM:
			_draw_crawler()
		NetMobs.Kind.SCAVENGER:
			_draw_scavenger()
		NetMobs.Kind.SPITTER:
			_draw_spitter()
		NetMobs.Kind.BRUTE:
			_draw_brute()
		NetMobs.Kind.MOTH:
			_draw_moth()
		_:
			_draw_gunner()


func _draw_gunner() -> void:
	if dead:
		draw_rect(Rect2(-14, -6, 28, 6), Color(0.35, 0.18, 0.18))
		draw_rect(Rect2(8 * facing - 3, -7, 6, 5), Color(0.5, 0.3, 0.28))
		return
	draw_rect(Rect2(Vector2(-6, -30), Mob.SIZE), _col(COLOR_GUNNER))
	draw_rect(Rect2(Vector2(0 if facing > 0 else -5, -25), Vector2(5, 3)), _eye())
	draw_rect(Rect2(Vector2(0 if facing > 0 else -9, -20), Vector2(9, 3)), Color(0.25, 0.25, 0.28))
	_bar(-8, -36, 16, 2)


func _draw_crawler() -> void:
	var swarm := kind == NetMobs.Kind.SWARM
	var base := Crawler.SWARM_COLOR if swarm else Crawler.COLOR
	if swarm:
		draw_set_transform(Vector2.ZERO, 0.0, Vector2(0.75, 0.75))
	if dead:
		draw_rect(Rect2(-8, -4, 16, 4), base.darkened(0.55))
		draw_line(Vector2(-6, -1), Vector2(-10, 0), base.darkened(0.4), 1.0)
		draw_line(Vector2(6, -1), Vector2(10, 0), base.darkened(0.4), 1.0)
		return
	for lx in [-6.0, 0.0, 6.0]:
		draw_line(Vector2(lx, -5), Vector2(lx - 2, 0), Crawler.COLOR.darkened(0.3), 1.0)
		draw_line(Vector2(lx, -5), Vector2(lx + 2, 0), Crawler.COLOR.darkened(0.3), 1.0)
	draw_rect(Rect2(Vector2(-8, -13), Vector2(16, 8)), _col(base))
	draw_rect(Rect2(Vector2(4 if facing > 0 else -6, -11), Vector2(2, 2)), _eye())
	_bar(-8, -17, 16, 2)


func _draw_scavenger() -> void:
	var c := Scavenger.COLOR
	if dead:
		draw_rect(Rect2(-14, -6, 28, 6), c.darkened(0.45))
		draw_rect(Rect2(8 * facing - 3, -7, 6, 5), c.darkened(0.2))
		return
	draw_rect(Rect2(Vector2(-6, -30), Mob.SIZE), _col(c))
	draw_rect(Rect2(Vector2(-6, -30), Vector2(12, 4)), c.darkened(0.35))
	draw_rect(Rect2(Vector2(0 if facing > 0 else -5, -25), Vector2(5, 2)), _eye())
	draw_rect(Rect2(Vector2(0 if facing > 0 else -7, -20), Vector2(7, 3)), Color(0.2, 0.2, 0.22))
	_bar(-8, -36, 16, 2)


func _draw_spitter() -> void:
	var c := Spitter.COLOR
	if dead:
		draw_rect(Rect2(-9, -5, 18, 5), c.darkened(0.55))
		draw_rect(Rect2(8 * facing - 3, -7, 6, 5), c.darkened(0.4))
		return
	var col := _col(c)
	draw_rect(Rect2(Vector2(-8, -24), Vector2(16, 24)), col.darkened(0.25))
	draw_rect(Rect2(Vector2(-6, -22), Vector2(12, 18)), col)
	draw_rect(Rect2(Vector2(2 if facing > 0 else -5, -19), Vector2(3, 2)), _eye())
	draw_rect(Rect2(Vector2(4 if facing > 0 else -8, -17), Vector2(4, 3)), Color(0.35, 0.5, 0.1))
	_bar(-8, -29, 16, 2)


func _draw_brute() -> void:
	var c := Brute.COLOR
	var plate := Brute.PLATE
	if dead:
		draw_rect(Rect2(-16, -9, 32, 9), c.darkened(0.5))
		draw_rect(Rect2(-12, -12, 12, 4), plate.darkened(0.5))
		draw_rect(Rect2(10 * facing - 4, -9, 8, 6), c.darkened(0.3))
		return
	var col := _col(c)
	draw_rect(Rect2(Vector2(-12, -8), Vector2(9, 8)), col.darkened(0.3))
	draw_rect(Rect2(Vector2(3, -8), Vector2(9, 8)), col.darkened(0.3))
	draw_rect(Rect2(Vector2(-16, -28), Vector2(32, 21)), col)
	draw_rect(Rect2(Vector2(-16, -30), Vector2(32, 5)), plate)
	draw_rect(Rect2(Vector2(-10 * facing - 4, -22), Vector2(8, 11)), plate.darkened(0.2))
	draw_rect(Rect2(Vector2(6 if facing > 0 else -16, -27), Vector2(10, 9)), col.lightened(0.1))
	draw_rect(Rect2(Vector2(11 if facing > 0 else -13, -24), Vector2(3, 3)), _eye())
	_bar(-12, -36, 24, 3)


func _draw_moth() -> void:
	var c := VentMoth.COLOR
	if dead:
		draw_rect(Rect2(-5, -2, 10, 4), c.darkened(0.5))
		return
	var wing := Color(0.7, 0.6, 0.85, 0.8)
	draw_rect(Rect2(Vector2(-8, -3), Vector2(5, 4)), wing)
	draw_rect(Rect2(Vector2(3, -3), Vector2(5, 4)), wing)
	draw_rect(Rect2(Vector2(-3, -3), Vector2(6, 7)), _col(c))
	draw_rect(Rect2(Vector2(-2, -1), Vector2(1, 1)), _eye())
	draw_rect(Rect2(Vector2(1, -1), Vector2(1, 1)), _eye())
	if hp < 1.0:
		_bar(-6, -8, 12, 1)
