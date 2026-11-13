class_name DebugGate
## The one way game code reads the Debug autoload's gate. Autoload identifiers do not compile under `godot -s`
## (preloads compile before autoloads register), so this looks the node up; with no autoload it falls back to the
## build flavour.


static func on() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	var d: Node = tree.root.get_node_or_null(^"Debug") if tree != null else null
	return d.enabled if d != null else OS.is_debug_build()
