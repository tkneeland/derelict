class_name VaultDoor
extends Door
## The captain's vault door (#93): a Door that only opens for a player carrying the captain's ID card (`captain_id`) in
## the bag or the secure pouch. Simulation side: interact() decides, never a client. The card is only checked, never
## used up. Once open it stays open; toggle() does nothing, so mobs can't open it and nothing closes it. Without the
## card it shows LOCKED_TEXT as a floating message above the door for MESSAGE_TIME.

const KEY_ID := &"captain_id"
const LOCKED_TEXT := "LOCKED — captain's ID"
const MESSAGE_TIME := 1.5

var unlocked := false

var _label: Label
var _msg_left := 0.0


func _ready() -> void:
	_label = Label.new()
	_label.text = LOCKED_TEXT
	_label.position = Vector2(-60, -SIZE.y - 16)
	_label.size = Vector2(120, 12)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 8)
	_label.add_theme_color_override("font_color", Color(1, 0.4, 0.35))
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 2)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.visible = false
	add_child(_label)


## Places the vault door at level.vault_door_spawn (nothing on a map with no vault).
static func spawn(level: Level) -> VaultDoor:
	if not level.has_vault():
		return null
	var d := VaultDoor.new()
	level.add_child(d)
	d.global_position = level.vault_door_spawn
	return d


func is_locked() -> bool:
	return not unlocked


func message_text() -> String:
	return _label.text


func message_visible() -> bool:
	return _label.visible


## True when any of `inventories` (the bag, the pouch; nulls skipped) holds the captain's ID card.
static func carries_key(inventories: Array) -> bool:
	for inv: Inventory in inventories:
		if inv != null and inv.items().any(func(s: ItemStack) -> bool: return s.def.id == KEY_ID):
			return true
	return false


## E from `by` (a Player) with its inventories: opens for the card, else shows the locked message.
func interact(by: Node, inventories: Array) -> void:
	if unlocked:
		return
	if carries_key(inventories):
		unlocked = true
		_label.visible = false
		_msg_left = 0.0
		super.toggle(by)
		queue_redraw()
		return
	_label.visible = true
	_msg_left = MESSAGE_TIME


## Doors toggled by anything else (mobs, a stray call) never move a vault door.
func toggle(_by: Node = null) -> void:
	pass


func _process(delta: float) -> void:
	if _msg_left > 0.0:
		_msg_left -= delta
		if _msg_left <= 0.0:
			_label.visible = false


func _draw() -> void:
	super()
	var lamp := Color(0.3, 0.85, 0.4) if unlocked else Color(0.9, 0.25, 0.2)
	draw_rect(Rect2(-SIZE.x / 2.0, -SIZE.y - 5, SIZE.x, 3), lamp) # card-reader strip on the lintel
