class_name LightTuning
## Every dark-raid lighting number in one place (#117), so playtest tuning is a one-file change. Darkness, Flashlight,
## Headlamp and Level read these; nothing else should hard-code a light value. Distances are in px (16 px = 1 tile).
## Energies are PointLight2D.energy (1.0 = the texture at full strength, added on top of the ambient).

# --- Ambient --------------------------------------------------------------------------------------------------
## CanvasModulate tint over the whole world canvas in a dark raid: what an unlit pixel is multiplied by.
## #61 shipped 0.12/0.12/0.16, which left terrain pitch black. 0.22 keeps silhouettes faintly readable everywhere
## while the dark still hides detail; the slight blue keeps it cold. Above ~0.3 the raid stops feeling dark.
const AMBIENT := Color(0.22, 0.22, 0.27)

# --- Terrain faces (lit faces, see docs/design.md "Lit terrain") ----------------------------------------------------
## How many px of a solid tile's open-air side receive light. Each solid cell's occluder is pulled in by this much on
## every side that faces air (Level.face_occluder), so lights reach the first FACE_DEPTH px of a wall or floor and are
## stopped past that. Sides touching another solid tile stay flush, so walls never leak. Keep it at most 6 (a one-tile
## wall's occluder must stay at least 4 px thick). 6 px shows the bevel and the rivets, so a face reads as a lit edge.
const FACE_DEPTH := 6

# --- Flashlight (scripts/light/flashlight.gd) ------------------------------------------------------------------
## Cone length and half-angle. HALF_ANGLE also widens the mob notice rule (Mob.notice_range_for), so it is gameplay.
const FLASHLIGHT_RANGE := 160.0
const FLASHLIGHT_HALF_ANGLE_DEG := 25.0
const FLASHLIGHT_COLOR := Color(1.0, 0.95, 0.82)
const FLASHLIGHT_ENERGY := 1.2
## The small soft circle that always shows your own feet, even with the flashlight off.
const FEET_RADIUS := 24.0
const FEET_ENERGY := 0.5
const MUZZLE_RADIUS := 24.0
const MUZZLE_ENERGY := 1.0

# --- Flashlight battery (#143, scripts/light/flashlight_battery.gd) -----------------------------------------------
## Seconds of beam from a full battery. Drains only while the flashlight is on (the headlamp is free).
const BATTERY_LIFE_SEC := 240.0
## Below this charge the beam fades and flickers, and a spare battery can be swapped in.
const BATTERY_LOW := 0.2
## Fraction of the cone's range and energy left at 0 charge (the fade runs from 1.0 at BATTERY_LOW down to this).
const BATTERY_EMPTY_SCALE := 0.6
## Low-charge flicker: average dropouts per second, and how long each one blanks the beam.
const BATTERY_FLICKER_RATE := 0.6
const BATTERY_FLICKER_TIME := 0.08
## Seconds a battery swap (B) takes.
const BATTERY_SWAP_TIME := 1.0

# --- Headlamp perk (scripts/light/headlamp.gd) -------------------------------------------------------------------
## A soft radial light around the head. The texture fades linearly to nothing at RADIUS, so the readable reach is
## about 80% of it: 112 px reads about 5-6 tiles (80-96 px). #14 shipped 64 px / 0.45 (about 3 tiles).
const HEADLAMP_RADIUS := 112.0
const HEADLAMP_ENERGY := 0.65
const HEADLAMP_COLOR := Color(0.95, 0.95, 1.0)

# --- Emergency lights (scripts/light/darkness.gd; the lair's too) ------------------------------------------------
## Dim red marker lights at extracts, the power switch and room L/l markers. Ambience flickers their energy.
const EMERGENCY_COLOR := Color(1.0, 0.18, 0.12)
const EMERGENCY_ENERGY := 0.7
const EMERGENCY_RADIUS := 64
