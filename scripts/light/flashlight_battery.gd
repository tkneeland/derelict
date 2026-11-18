class_name FlashlightBattery
extends RefCounted
## The flashlight's battery (#143). Simulation side: the Player owns one and ticks it; the Flashlight node and the HUD
## only read it. A full charge (1.0) is LightTuning.BATTERY_LIFE_SEC of beam. It drains only while the flashlight is
## on and fitted (a Flashlight node exists, so dark raids only); the headlamp never touches it. At 0 the light dies
## and will not turn back on. Below LightTuning.BATTERY_LOW the beam fades (beam_scale) and flickers, and a spare
## `battery` item from the bag can be swapped in (B, swap_battery): BATTERY_SWAP_TIME seconds, then one item is used
## and the charge is full. The charge is saved in the Profile between raids.
##
## Debug builds: like reloads with an empty bag (infinite reserve), a swap with no spare in the bag still refills,
## without using an item. The charge itself still drains, so the low/empty states stay testable in debug.

const ITEM := &"battery"

## 0..1.
var charge := 1.0
## True once a Flashlight node is attached (Flashlight._ready). Unfitted (lit raids), the battery never drains.
var fitted := false
## Debug builds give a free spare (see above). A networked SERVER avatar sets this false: the server never hands one out (#326).
var debug_free := true
var swapping := false
## 0..1 while swapping.
var swap_progress := 0.0
var _swap_left := 0.0


func is_empty() -> bool:
	return charge <= 0.0


func is_low() -> bool:
	return charge < LightTuning.BATTERY_LOW


## Multiplier on the cone's range and energy for a charge: 1.0 at or above BATTERY_LOW, fading linearly to
## BATTERY_EMPTY_SCALE at 0.
static func beam_scale(p_charge: float) -> float:
	if p_charge >= LightTuning.BATTERY_LOW:
		return 1.0
	return lerpf(LightTuning.BATTERY_EMPTY_SCALE, 1.0, clampf(p_charge, 0.0, 1.0) / LightTuning.BATTERY_LOW)


## The first battery stack in `inv`, or null.
static func spare(inv: Inventory) -> ItemStack:
	if inv == null:
		return null
	for s in inv.items():
		if s.def.id == ITEM:
			return s
	return null


## Starts a swap. Refused while swapping, above the low threshold, or with no spare in the bag (debug: allowed).
func start_swap(inv: Inventory) -> bool:
	if swapping or not is_low() or (spare(inv) == null and not (debug_free and DebugGate.on())):
		return false
	swapping = true
	swap_progress = 0.0
	_swap_left = LightTuning.BATTERY_SWAP_TIME
	Sfx.play(&"reload_start")
	return true


## Advances drain and any swap by `delta`. Returns true when a fitted light is on with nothing left (it ran out this
## tick, or a raid started on an empty battery): the caller turns the light off.
func tick(delta: float, light_on: bool, inv: Inventory) -> bool:
	var died := false
	if fitted and light_on:
		charge = maxf(charge - delta / LightTuning.BATTERY_LIFE_SEC, 0.0)
		died = charge <= 0.0
	if swapping:
		_swap_left -= delta
		swap_progress = clampf(1.0 - _swap_left / LightTuning.BATTERY_SWAP_TIME, 0.0, 1.0)
		if _swap_left <= 0.0:
			_finish_swap(inv)
	return died


func _finish_swap(inv: Inventory) -> void:
	swapping = false
	swap_progress = 0.0
	var s := spare(inv)
	if s != null:
		s.count -= 1
		if s.count <= 0:
			inv.remove(s)
		else:
			inv.changed.emit()
	elif not (debug_free and DebugGate.on()):
		return # the spare left the bag mid-swap: nothing to put in
	charge = 1.0
	Sfx.play(&"reload_finish")
