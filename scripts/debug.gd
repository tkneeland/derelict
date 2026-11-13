extends Node
## Gate for debug-only inputs and HUD hints. Tests can flip it.
## Off by default even in debug builds, so a playtest from the editor binary looks like the real game (#119):
## start with `godot --path . -- --dev`, or press F3 in a debug build to toggle it.

var enabled := OS.is_debug_build() and "--dev" in OS.get_cmdline_user_args()


func _unhandled_key_input(event: InputEvent) -> void:
	if OS.is_debug_build() and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F3:
		enabled = not enabled
		get_viewport().set_input_as_handled()
var enabled := OS.is_debug_build()
## Forces a stalker into every raid (#141). Only read while `enabled`; `-- --stalker` on the command line sets it too.
var force_stalker := false
