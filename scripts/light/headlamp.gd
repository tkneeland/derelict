class_name Headlamp
extends PointLight2D
## The headlamp perk (#14): a second, soft light around the player in a dark level, on top of the flashlight.
## Presentation only; it changes what you can make out, never what the fog shows or what mobs notice.

const RADIUS := 64.0
const ENERGY := 0.45


## Adds a headlamp light to `player` when the level is dark and a worn piece has the headlamp perk.
## Returns the light, or null (nothing added).
static func attach(player: Player, level: Level) -> Headlamp:
	if player == null or level == null or not level.dark or not player.has_perk(&"headlamp"):
		return null
	var lamp := Headlamp.new()
	lamp.name = "Headlamp"
	lamp.texture = Darkness.radial_texture(int(RADIUS * 2.0))
	lamp.color = Color(0.95, 0.95, 1.0)
	lamp.energy = ENERGY
	lamp.shadow_enabled = true # walls and closed doors stop it (#96)
	lamp.position = Vector2(0, -20) # around the head
	player.add_child(lamp)
	return lamp
