class_name Flashlight
extends Node2D
## The player's flashlight (#61). Add it as a child of the Player in a dark raid. Presentation only: the state
## (Player.flashlight_on, toggled with V) and the aim live on the Player, and mobs read them for the notice rule
## (Mob.notice_range_for). A cone light shines from the shoulder along the aim; a small soft circle keeps your
## own feet visible even with the light off; each shot gives a brief muzzle light.

## Tuning lives in LightTuning (#117).
const RANGE := LightTuning.FLASHLIGHT_RANGE
const HALF_ANGLE_DEG := LightTuning.FLASHLIGHT_HALF_ANGLE_DEG
const FEET_RADIUS := LightTuning.FEET_RADIUS
## Cone texture size in px; scaled up to RANGE.
const CONE_PX := 128
## Width of the soft cone edge.
const SOFT_DEG := 6.0
const MUZZLE_TIME := 0.05

var _player: Player
var _cone: PointLight2D
var _feet: PointLight2D
var _muzzle: PointLight2D
var _muzzle_left := 0.0
## Low-battery flicker (#143): seconds left in the current dropout. Presentation only (mobs read Player.flashlight_on).
var _flicker_left := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_player = get_parent() as Player
	if _player != null:
		_player.battery.fitted = true # the battery only drains where a flashlight is carried (dark raids)
	_cone = PointLight2D.new()
	_cone.texture = cone_texture()
	_cone.texture_scale = RANGE / (CONE_PX / 2.0)
	_cone.color = LightTuning.FLASHLIGHT_COLOR
	_cone.energy = LightTuning.FLASHLIGHT_ENERGY
	_cone.shadow_enabled = true # walls and closed doors stop the beam (#96)
	add_child(_cone)
	_feet = PointLight2D.new()
	_feet.texture = Darkness.radial_texture(int(FEET_RADIUS * 2.0))
	_feet.color = Color(1.0, 0.95, 0.85)
	_feet.energy = LightTuning.FEET_ENERGY
	_feet.shadow_enabled = true
	add_child(_feet)
	_muzzle = PointLight2D.new()
	_muzzle.texture = Darkness.radial_texture(int(LightTuning.MUZZLE_RADIUS * 2.0))
	_muzzle.color = Color(1.0, 0.85, 0.5)
	_muzzle.energy = LightTuning.MUZZLE_ENERGY
	_muzzle.shadow_enabled = true
	_muzzle.enabled = false
	add_child(_muzzle)
	if _player != null:
		_player.shot_fired.connect(func(_dir: Vector2) -> void: _muzzle_left = MUZZLE_TIME)
	_sync(0.0)


func _process(delta: float) -> void:
	_sync(delta)


func is_lit() -> bool:
	return _cone.enabled


## Current cone reach in px (RANGE, faded by a low battery, #143).
func beam_range() -> float:
	return _cone.texture_scale * CONE_PX / 2.0


func beam_energy() -> float:
	return _cone.energy


func flickering() -> bool:
	return _flicker_left > 0.0


## Global rotation of the cone (it points along +x).
func cone_rotation() -> float:
	return _cone.global_rotation


## Where the cone shines from.
func cone_origin() -> Vector2:
	return _cone.global_position


func _sync(delta: float) -> void:
	if _player == null:
		return
	position = _player.shoulder_local()
	_cone.enabled = _player.flashlight_on
	# Battery (#143): below LightTuning.BATTERY_LOW the beam shrinks and dims with the charge, and now and then drops out.
	var k := FlashlightBattery.beam_scale(_player.battery.charge)
	_cone.texture_scale = RANGE * k / (CONE_PX / 2.0)
	_flicker_left = maxf(_flicker_left - delta, 0.0)
	if _player.flashlight_on and _player.battery.is_low() and _flicker_left <= 0.0 \
			and _rng.randf() < LightTuning.BATTERY_FLICKER_RATE * delta:
		_flicker_left = LightTuning.BATTERY_FLICKER_TIME
	_cone.energy = LightTuning.FLASHLIGHT_ENERGY * k * (0.15 if _flicker_left > 0.0 else 1.0)
	_cone.rotation = _player.aim_angle
	_feet.position = Vector2(0, -8) - position
	_muzzle_left = maxf(_muzzle_left - delta, 0.0)
	_muzzle.enabled = _muzzle_left > 0.0
	_muzzle.position = _player.muzzle_global() - global_position


## A cone pointing along +x from the texture centre, HALF_ANGLE_DEG either side, fading with distance and
## softened at its edges. Generated in code (no binary asset).
static func cone_texture() -> ImageTexture:
	var img := Image.create_empty(CONE_PX, CONE_PX, false, Image.FORMAT_RGBA8)
	var centre := Vector2(CONE_PX, CONE_PX) / 2.0
	var r := CONE_PX / 2.0
	var half := deg_to_rad(HALF_ANGLE_DEG)
	var soft := deg_to_rad(SOFT_DEG)
	for y in CONE_PX:
		for x in CONE_PX:
			var v := Vector2(x + 0.5, y + 0.5) - centre
			var d := v.length()
			var k := 0.0
			if d < r:
				var edge := clampf((half + soft * 0.5 - absf(v.angle())) / soft, 0.0, 1.0)
				k = edge * pow(1.0 - d / r, 0.6)
			img.set_pixel(x, y, Color(k, k, k, k))
	return ImageTexture.create_from_image(img)
