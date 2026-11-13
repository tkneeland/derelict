extends Node
## Gate for debug-only inputs and HUD hints. Tests can flip it; defaults to the build flavour.

var enabled := OS.is_debug_build()
