extends SceneTree
## Writes assets/sfx/jet_thrust.wav (#201): a 2 s seamless loop of low-passed noise (a rumble with a thin hiss), the
## sound of a held jet. tools/sfx/gen_sfx.py needs Python, which not every machine has, so this one is generated here.
## Run: godot --headless --path . -s tools/sfx/gen_jet.gd

const RATE := 22050
const SECONDS := 2.0
const FADE := 0.25 # share of the loop blended end-to-start so it has no seam


func _initialize() -> void:
	var n := int(RATE * SECONDS)
	var rng := RandomNumberGenerator.new()
	rng.seed = 201
	var raw := PackedFloat32Array()
	raw.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var white := rng.randf_range(-1.0, 1.0)
		lp += 0.06 * (white - lp) # rumble
		lp2 += 0.45 * (white - lp2) # hiss
		raw[i] = lp * 6.0 + (lp2 - lp) * 0.5
	var fade_n := int(n * FADE)
	var loop := PackedFloat32Array()
	loop.resize(n - fade_n)
	for i in loop.size():
		loop[i] = raw[i]
	for i in fade_n: # the first fade_n samples crossfade into the tail, so the loop point is continuous
		var t := float(i) / fade_n
		loop[i] = raw[i] * t + raw[n - fade_n + i] * (1.0 - t)
	var peak := 0.001
	for v in loop:
		peak = maxf(peak, absf(v))
	var data := PackedByteArray()
	data.resize(loop.size() * 2)
	for i in loop.size():
		data.encode_s16(i * 2, int(clampf(loop[i] / peak * 0.6, -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	var err := wav.save_to_wav("res://assets/sfx/jet_thrust.wav")
	print("wrote assets/sfx/jet_thrust.wav: ", error_string(err))
	quit(0 if err == OK else 1)
