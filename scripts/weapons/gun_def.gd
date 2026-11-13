class_name GunDef
extends Resource
## Static description of a gun. The id matches the gun's inventory item (ItemRegistry).

@export var id: StringName
@export var name := ""
## Auto guns fire repeatedly while the trigger is held; semi-auto fires once per press.
@export var auto := false
## Shots per second (for semi-auto, the cap on how fast presses can fire).
@export var fire_rate := 10.0
@export var magazine_size := 30
@export var reload_time := 1.2
@export var damage := 12.0
@export var bullet_speed := 950.0
@export var spread_deg := 1.5
@export var recoil_kick := 3.0
## Gunshot pitch multiplier passed to Sfx.
@export var shot_pitch := 1.0


static func make(p_id: StringName, p_name: String, p_auto: bool, p_rate: float, p_mag: int, p_reload: float,
		p_damage: float, p_speed: float, p_spread: float, p_recoil: float, p_pitch: float) -> GunDef:
	var d := GunDef.new()
	d.id = p_id
	d.name = p_name
	d.auto = p_auto
	d.fire_rate = p_rate
	d.magazine_size = p_mag
	d.reload_time = p_reload
	d.damage = p_damage
	d.bullet_speed = p_speed
	d.spread_deg = p_spread
	d.recoil_kick = p_recoil
	d.shot_pitch = p_pitch
	return d
