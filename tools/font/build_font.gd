extends SceneTree
## Builds the project's pixel font resource (#56) from the bundled Silkscreen TTF:
##   godot --headless --path . -s tools/font/build_font.gd
## Reads assets/fonts/src/silkscreen.ttf (the source; its folder has a .gdignore so Godot never imports it) and saves
## assets/fonts/silkscreen.res: a FontFile with the TTF bytes embedded and antialiasing, hinting, subpixel
## positioning, MSDF, mipmaps and system fallback off. A saved resource needs no import step, so a fresh clone can
## load `gui/theme/custom_font` on its very first run (an imported .ttf is read before the importer has run and
## logs "Error loading custom project font").

const SRC := "res://assets/fonts/src/silkscreen.ttf"
const OUT := "res://assets/fonts/silkscreen.res"


func _initialize() -> void:
	var bytes := FileAccess.get_file_as_bytes(SRC)
	if bytes.is_empty():
		push_error("build_font: cannot read %s" % SRC)
		quit(1)
		return
	var f := FontFile.new()
	f.data = bytes
	f.antialiasing = TextServer.FONT_ANTIALIASING_NONE
	f.hinting = TextServer.HINTING_NONE
	f.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_DISABLED
	f.multichannel_signed_distance_field = false
	f.generate_mipmaps = false
	f.allow_system_fallback = false
	f.clear_cache() # no pre-rendered glyphs in the file; they are rasterized at runtime
	var err := ResourceSaver.save(f, OUT, ResourceSaver.FLAG_COMPRESS)
	print("build_font: saved %s (%d font bytes): %s" % [OUT, bytes.size(), error_string(err)])
	quit(0 if err == OK else 1)
