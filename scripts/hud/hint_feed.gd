class_name HintFeed
extends RefCounted
## One fading hint line (#119). set_text() with a new string shows it for SHOW_TIME and then fades it out over FADE_TIME;
## the same string again does nothing, so a hint reappears only when it changes. Presentation only.

const SHOW_TIME := 6.0
const FADE_TIME := 1.0

var text := ""
var _left := 0.0


func set_text(t: String) -> void:
	if t == text:
		return
	text = t
	_left = SHOW_TIME + FADE_TIME if t != "" else 0.0


func tick(delta: float) -> void:
	_left = maxf(_left - delta, 0.0)


## 0 once faded (or empty), 1 while fully shown.
func alpha() -> float:
	return clampf(_left / FADE_TIME, 0.0, 1.0) if text != "" else 0.0
