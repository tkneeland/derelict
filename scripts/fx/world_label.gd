class_name WorldLabel
extends Node2D
## A floating world-space interaction label (#181): the vault door's LOCKED text, the power switch's "[E] POWER" prompt,
## an extract's name. Drawn with a black outline. In a dark raid the world canvas sits under a CanvasModulate tint, so
## text drawn there is dimmed with the terrain; `lift_above_darkness()` moves the label onto the untinted world-space layer
## (`Darkness.TOP_GROUP`, the one damage numbers use) so it reads at full brightness. Presentation only. Fog hiding is
## unchanged: once raised the label registers with the fog, which shows it only while its source is in sight, so it
## reveals nothing the fog hides. It follows `source` (it is no longer its child once raised).

const FONT_SIZE := 8
const OUTLINE := 3

var text := "":
	set(v):
		if v != text:
			text = v
			queue_redraw()
var color := Color.WHITE:
	set(v):
		if v != color:
			color = v
			queue_redraw()
## Text width box (centred in it), baseline offset from the source origin.
var width := 120.0
var at := Vector2.ZERO
## Extra world points (relative to the source) the fog also samples, e.g. the open air beside a door.
var fog_extra := PackedVector2Array()
var outline := true
## Centred in `width`; false = left-aligned at the source (extract names).
var centered := true
## What the owner wants showing; the fog's `visible` toggling is separate, so the two never fight.
var shown := false: set = set_shown

var source: Node2D
var _raised := false


## Creates a hidden label under `p_source`; call lift_above_darkness() when it is about to show.
static func attach(p_source: Node2D, p_at: Vector2, p_text: String, p_color: Color, p_width := 120.0) -> WorldLabel:
	var l := WorldLabel.new()
	l.source = p_source
	l.at = p_at
	l.text = p_text
	l.color = p_color
	l.width = p_width
	l.position = p_at
	p_source.add_child(l)
	return l


func set_shown(v: bool) -> void:
	shown = v
	queue_redraw()


func is_raised() -> bool:
	return _raised


## Moves onto the untinted layer when the raid is dark (no-op in a lit level or when already there).
func lift_above_darkness() -> void:
	if _raised or not is_inside_tree():
		return
	var layer := get_tree().get_first_node_in_group(Darkness.TOP_GROUP)
	if layer == null:
		return
	var pos := source.global_position + at
	get_parent().remove_child(self)
	layer.add_child(self)
	global_position = pos
	_raised = true
	FogOfWar.register(self)
	source.tree_exiting.connect(queue_free)


func fog_sample_points() -> PackedVector2Array:
	var pts := PackedVector2Array([source.global_position + at])
	for e in fog_extra:
		pts.append(source.global_position + e)
	return pts


func _process(_delta: float) -> void:
	if _raised and is_instance_valid(source):
		global_position = source.global_position + at


func _draw() -> void:
	if not shown:
		return
	var font := ThemeDB.fallback_font
	var p := Vector2(-width / 2.0 if centered else 0.0, 0.0)
	var w := width if centered else -1.0
	var al := HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT
	if outline:
		draw_string_outline(font, p, text, al, w, FONT_SIZE, OUTLINE, Color.BLACK)
	draw_string(font, p, text, al, w, FONT_SIZE, color)
