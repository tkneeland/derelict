#121 hitch profile. Produced by: godot --path . --resolution 1280x720 -s tests/perf_raid.gd -- --seconds=150
Machine: Mac, AMD Radeon Pro 5300M via ANGLE/Metal, load average ~4.5 (other Godot processes ran throughout: CPU noise).
before-windowed-150s.txt: shadowed lights on every emergency light. avg 73 ms/frame, 23 frames over 100 ms.
after-windowed-150s.txt: ShadowBudget (3 nearest emergency lights shadowed). avg 32 ms/frame, 1 frame over 100 ms (the raid load frame).
variants.txt: what each light-shadow variant costs.
Headless (dummy renderer) 15 s: avg 7 ms, max 84 ms (raid load); nothing over 100 ms. Frame ms excludes nothing: wall time between frames.
