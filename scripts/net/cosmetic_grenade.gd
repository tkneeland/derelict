class_name CosmeticGrenade
extends Node2D
## A grenade a networked client only DRAWS (#267 D3, design.md "Networking" N6): placed by the server's spawn or entry
## event, it flies the grenade's own arc in this client's world (Grenade.advance: gravity, bounces off the same
## seed-built tiles), with no fuse, no damage and no alert. NetClient steps it each tick and removes it on the server's
## EXPLOSION (or a despawn when it leaves sight); the blast itself is the server's alone. Never a Grenade.

var velocity := Vector2.ZERO
## The thrown grenade's gravity (px/s^2), from the server's spawn or entry event: NetClient always sets it. 0 until
## then.
var gravity := 0.0
## Seconds since the throw, as far as this client knows (the fuse lamp blinks by it).
var age := 0.0


## One tick of the flight in this node's world.
func advance(delta: float) -> void:
	age += delta
	if not is_inside_tree():
		return
	var moved := Grenade.advance(get_world_2d().direct_space_state, global_position, velocity, gravity, delta)
	global_position = moved[0]
	velocity = moved[1]
	queue_redraw()


func fog_sample_points() -> PackedVector2Array:
	return PackedVector2Array([global_position])


func _draw() -> void:
	Grenade.paint(self, age)
