class_name Darkness
## Dark raids (#61). Presentation only: a CanvasModulate tint over the world canvas plus the level's dim red
## emergency lights. The HUD lives on a CanvasLayer, so the tint never touches it. The fog of war stays the
## authority on what is visible; light only changes what you can make out.

const TINT := Color(0.12, 0.12, 0.16)
const EMERGENCY_COLOR := Color(1.0, 0.18, 0.12)
const EMERGENCY_ENERGY := 0.7
const EMERGENCY_RADIUS := 56


## Darkens `parent`'s canvas and places the emergency lights when the level is dark. Returns the tint, or null
## for a lit level (nothing is added).
static func apply(parent: Node, level: Level) -> CanvasModulate:
	if not level.dark:
		return null
	var tint := CanvasModulate.new()
	tint.name = "Darkness"
	tint.color = TINT
	parent.add_child(tint)
	var lights: Array[PointLight2D] = []
	var tex := radial_texture(EMERGENCY_RADIUS * 2)
	for at in level.emergency_lights:
		var l := PointLight2D.new()
		l.texture = tex
		l.color = EMERGENCY_COLOR
		l.energy = EMERGENCY_ENERGY
		l.shadow_enabled = true # walls and closed doors stop the light (#96)
		parent.add_child(l)
		l.global_position = at
		lights.append(l)
	tint.set_meta("lights", lights) # Ambience flickers some of these (#54)
	return tint


## A soft white disc fading to nothing at its edge, `size` px across, for point lights.
static func radial_texture(size: int) -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color.WHITE)
	g.set_color(1, Color(0, 0, 0, 0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = size
	t.height = size
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	return t
