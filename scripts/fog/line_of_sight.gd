class_name LineOfSight
extends RefCounted
## Visibility polygon from an eye, occluded by solid tiles (physics layer 1).
## One-way platforms and ladders do not block sight (D2). Uses only the physics
## space, so a headless server can reuse it for interest management.

const EPS := 0.0005 # radians either side of a corner / border crossing
const MASK := Layers.WORLD

var _origin := Vector2.ZERO # level's global position
var _corners := PackedVector2Array() # convex solid-tile vertices, global px
var _solid := PackedByteArray() # 1 where the cell is T_SOLID, W*H


## Precomputes the solid map and convex corners: a tile vertex is kept when
## exactly 1 or 3 of its 4 neighbour cells are solid.
func _init(level: Level) -> void:
	_origin = level.global_position
	_solid.resize(Level.W * Level.H)
	for y in Level.H:
		for x in Level.W:
			if level.get_cell_atlas_coords(Vector2i(x, y)) == Level.T_SOLID:
				_solid[y * Level.W + x] = 1
	for vy in range(Level.H + 1):
		for vx in range(Level.W + 1):
			var n := _is_solid(vx - 1, vy - 1) + _is_solid(vx, vy - 1) + _is_solid(vx - 1, vy) + _is_solid(vx, vy)
			if n == 1 or n == 3:
				_corners.append(_origin + Vector2(vx * Level.TILE, vy * Level.TILE))


## The camera's real on-screen rect (includes limits, smoothing and offset).
static func screen_rect(camera: Camera2D, viewport_size: Vector2) -> Rect2:
	var size := viewport_size / camera.zoom
	return Rect2(camera.get_screen_center_position() - size / 2.0, size)


## Star-shaped sight polygon around eye, sorted by angle, every vertex inside
## or on view. Rays target (a) convex corners in view at angle and +-EPS,
## (b) the view corners, (c) every solid/air crossing on the view border at +-EPS.
## Every ray is clipped to the view border. eye must lie inside view.
## extra_corners: corners of occluders that are not tiles (closed doors, #45), treated like (a).
func polygon(space: PhysicsDirectSpaceState2D, eye: Vector2, view: Rect2,
		extra_corners := PackedVector2Array()) -> PackedVector2Array:
	var angles := PackedFloat32Array()
	for c in _corners + extra_corners:
		if view.has_point(c) or _on_border(c, view):
			var a := (c - eye).angle()
			angles.append(a - EPS)
			angles.append(a)
			angles.append(a + EPS)
	for c in [view.position, Vector2(view.end.x, view.position.y), view.end, Vector2(view.position.x, view.end.y)]:
		angles.append((c - eye).angle())
	for p in _border_crossings(view):
		var a := (p - eye).angle()
		angles.append(a - EPS)
		angles.append(a + EPS)

	var hits: Array[Vector3] = []
	var q := PhysicsRayQueryParameters2D.new()
	q.collision_mask = MASK
	q.from = eye
	for a in angles:
		var d := Vector2.from_angle(a)
		var to := _clip_to_border(eye, d, view)
		q.to = to
		var hit := space.intersect_ray(q)
		var p: Vector2 = hit.position if not hit.is_empty() else to
		p = p.clamp(view.position, view.end)
		hits.append(Vector3((p - eye).angle(), p.x, p.y))
	hits.sort()
	var out := PackedVector2Array()
	out.resize(hits.size())
	for i in hits.size():
		out[i] = Vector2(hits[i].y, hits[i].z)
	return out


func _is_solid(x: int, y: int) -> int:
	if x < 0 or y < 0 or x >= Level.W or y >= Level.H:
		return 0
	return _solid[y * Level.W + x]


func _on_border(p: Vector2, r: Rect2) -> bool:
	return p.x >= r.position.x and p.x <= r.end.x and p.y >= r.position.y and p.y <= r.end.y


## Far end of a ray from eye along d, on the view border.
func _clip_to_border(eye: Vector2, d: Vector2, view: Rect2) -> Vector2:
	var t := INF
	if d.x > 0.0:
		t = minf(t, (view.end.x - eye.x) / d.x)
	elif d.x < 0.0:
		t = minf(t, (view.position.x - eye.x) / d.x)
	if d.y > 0.0:
		t = minf(t, (view.end.y - eye.y) / d.y)
	elif d.y < 0.0:
		t = minf(t, (view.position.y - eye.y) / d.y)
	return eye + d * maxf(t, 0.0)


## Points where the view border crosses a solid/air tile boundary. Transitions
## only happen on multiples of the tile size.
func _border_crossings(view: Rect2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var t := float(Level.TILE)
	var lo := view.position - _origin
	var hi := view.end - _origin
	# Top and bottom sides: walk columns.
	for side_y in [lo.y, hi.y]:
		var row := int(floor((side_y + (0.001 if side_y == lo.y else -0.001)) / t))
		var c0 := int(floor(lo.x / t)) + 1
		var c1 := int(floor(hi.x / t))
		for c in range(c0, c1 + 1):
			if _is_solid(c - 1, row) != _is_solid(c, row):
				out.append(_origin + Vector2(c * t, side_y))
	# Left and right sides: walk rows.
	for side_x in [lo.x, hi.x]:
		var col := int(floor((side_x + (0.001 if side_x == lo.x else -0.001)) / t))
		var r0 := int(floor(lo.y / t)) + 1
		var r1 := int(floor(hi.y / t))
		for r in range(r0, r1 + 1):
			if _is_solid(col, r - 1) != _is_solid(col, r):
				out.append(_origin + Vector2(side_x, r * t))
	return out
