class_name Crawler
extends Mob
## Crawler (#43): a fast, low melee mob. It shares the gunner's patrol, notice (sight ray, 0.2 s reaction) and death
## from Mob, and overrides the fight: it rushes the player along its floor, hops up 1-tile steps, and lunges in contact
## range; while rushing it also drops down ledges of at most 1 tile (patrolling, it turns at every ledge). It never retreats. Its body drops creature loot (LootTable.CRAWLER), never a gun.
## Simulation only; the skitter and screech are positional world sounds (Sfx.play_at, muffled through the fog).

const CRAWLER_SIZE := Vector2(16, 14) # fits a 1-tile (16 px) gap, like a crouched player
const CRAWLER_EYE := Vector2(0, -8)
const SKITTER_INTERVAL := 0.25
## A wall ahead counts as a hoppable step when it is clear this high (1 tile + 2 px) and at the body's height above that.
const STEP_CLEAR := 18.0
const COLOR := Color(0.55, 0.74, 0.2) # sickly green

@export_group("Rush")
@export var rush_speed := 110.0
## Upward speed of the hop onto a 1-tile step (clears about 28 px, never 2 tiles).
@export var step_jump_speed := 230.0

@export_group("Lunge")
## Horizontal distance to the target at which it lunges.
@export var lunge_range := 20.0
@export var lunge_speed := 200.0
@export var lunge_hop := 120.0
@export var lunge_time := 0.25
@export var lunge_damage := 15.0
@export var lunge_cooldown := 0.8

var _lunge_left := 0.0
var _lunge_hit := false
var _lunge_cd := 0.0
var _skitter := 0.0


func xp_reward() -> int:
	return 10


func _init() -> void:
	body_size = CRAWLER_SIZE
	eye_offset = CRAWLER_EYE
	max_hp = 30.0
	patrol_speed *= 1.6
	reaction_time = 0.2
	retreat_hp_fraction = 0.0 # fights to the death
	can_open_doors = false # #45: it turns back at a closed door


func fog_sample_points() -> PackedVector2Array:
	var p := global_position
	return PackedVector2Array([p + Vector2(0, -1), p + Vector2(0, -7), p + Vector2(0, -13),
		p + Vector2(-7, -6), p + Vector2(7, -6)])


func _physics_process(delta: float) -> void:
	super(delta)
	_skitter = maxf(_skitter - delta, 0.0)
	if state != State.DEAD and is_on_floor() and absf(velocity.x) > 1.0 and _skitter <= 0.0:
		Sfx.play_at(&"crawler_skitter", centre_global())
		_skitter = SKITTER_INTERVAL


func _enter_fight() -> void:
	super()
	Sfx.play_at(&"crawler_screech", centre_global())


func _fight(delta: float) -> void:
	_lunge_cd = maxf(_lunge_cd - delta, 0.0)
	if _lunge_left > 0.0:
		_lunge_left -= delta
		if not _lunge_hit and _target_alive() and _overlaps_target():
			_lunge_hit = true # once per lunge
			target.take_damage(lunge_damage, Vector2(facing, 0.0), centre_global())
		return # the hop carries it
	if not _target_alive():
		velocity.x = 0.0
		state = State.PATROL
		return
	var seen := _sees_target(fight_range)
	if seen:
		_unseen = 0.0
		_face_target()
	else:
		_unseen += delta
		if _unseen >= lose_sight_time:
			velocity.x = 0.0
			state = State.PATROL
			return
	var d := target.global_position - global_position
	var close := absf(d.x) <= lunge_range and absf(d.y) < body_size.y + 8.0
	if close and is_on_floor():
		if _lunge_cd <= 0.0:
			_lunge()
		else:
			velocity.x = 0.0 # wait out the cooldown in contact range
		return
	if not is_on_floor():
		velocity.x = facing * rush_speed
		return
	if not _blocked(global_position.x, facing) or _can_step_down(facing):
		velocity.x = facing * rush_speed
	elif _can_step_up(facing):
		velocity.x = facing * rush_speed
		velocity.y = -step_jump_speed
	else:
		velocity.x = 0.0 # a ledge over a tile deep, or a wall over a tile tall: it stops


func _lunge() -> void:
	velocity.x = facing * lunge_speed
	velocity.y = -lunge_hop
	_lunge_left = lunge_time
	_lunge_hit = false
	_lunge_cd = lunge_cooldown


## A wall ahead whose top is within one tile: blocked low, clear from STEP_CLEAR up to a body's height above it.
func _can_step_up(dir: float) -> bool:
	var x := global_position.x
	if not _wall_ahead(x, dir, 4.0):
		return false
	return not _wall_ahead(x, dir, STEP_CLEAR) and not _wall_ahead(x, dir, STEP_CLEAR + body_size.y - 2.0)


## A ledge ahead with floor no more than one tile below it (and no wall): safe to drop down while rushing.
func _can_step_down(dir: float) -> bool:
	var x := global_position.x
	for h in [4.0, body_size.y / 2.0, body_size.y - 4.0]:
		if _wall_ahead(x, dir, h):
			return false
	var reach := x + dir * (body_size.x / 2.0 + 2.0)
	var y := global_position.y
	var q := PhysicsRayQueryParameters2D.create(Vector2(reach, y - 2.0), Vector2(reach, y + STEP_CLEAR), MASK_FLOOR, [get_rid()])
	return not get_world_2d().direct_space_state.intersect_ray(q).is_empty()


## True when its body overlaps the target's (a physics shape query on the player layer).
func _overlaps_target() -> bool:
	var shape_node := get_node("CollisionShape2D") as CollisionShape2D
	var q := PhysicsShapeQueryParameters2D.new()
	q.shape = shape_node.shape
	q.transform = shape_node.global_transform
	q.collision_mask = Layers.PLAYER
	q.exclude = [get_rid()]
	for hit in get_world_2d().direct_space_state.intersect_shape(q, 4):
		if hit.collider == target:
			return true
	return false


func _make_body() -> LootContainer:
	return LootContainer.crawler_body(loot_seed)


# --- placeholder art ------------------------------------------------------------

func _draw() -> void:
	if state == State.DEAD:
		draw_rect(Rect2(-8, -4, 16, 4), COLOR.darkened(0.55))
		draw_line(Vector2(-6, -1), Vector2(-10, 0), COLOR.darkened(0.4), 1.0)
		draw_line(Vector2(6, -1), Vector2(10, 0), COLOR.darkened(0.4), 1.0)
		return
	var off := Vector2(randf_range(-_shake, _shake), 0.0)
	var col := Color.WHITE if _flash > 0.0 else COLOR
	# legs: three pairs, splayed to the floor
	for lx in [-6.0, 0.0, 6.0]:
		draw_line(Vector2(lx, -5) + off, Vector2(lx - 2, 0) + off, COLOR.darkened(0.3), 1.0)
		draw_line(Vector2(lx, -5) + off, Vector2(lx + 2, 0) + off, COLOR.darkened(0.3), 1.0)
	draw_rect(Rect2(Vector2(-8, -13) + off, Vector2(16, 8)), col)
	var eye_col := Color(1, 0.85, 0.2) if state == State.PATROL else Color(1, 0.2, 0.15)
	draw_rect(Rect2(Vector2(4 if facing > 0 else -6, -11) + off, Vector2(2, 2)), eye_col)
	var pct := clampf(hp / max_hp, 0.0, 1.0)
	draw_rect(Rect2(-8, -17, 16, 2), Color(0.15, 0.15, 0.15))
	draw_rect(Rect2(-8, -17, 16.0 * pct, 2), Color(0.3, 0.9, 0.4))
