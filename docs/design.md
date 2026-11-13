# Derelict: design

A 2D side-view platforming extraction shooter set in vertical alien ruins. Settled in the grilling session on
2026-11-12. Changing a decision here is a design change: update this doc in the same PR.

## Core loop

Gear up in the hub town → drop into a raid → loot, fight, ally up → **extract** (reach an exit point before the timer
ends and keep everything) or **die** (lose everything except the secure pouch) → upgrade in town → repeat.

## Structure

- Persistent hub town plus raid instances. Raids run on **dedicated headless Godot servers** (server-authoritative; a
  player host could cheat loot).
- Solo or duo queue. Bigger groups form in-raid through alliances. Larger pre-made parties: open question.
- Business model: buy-to-play with cosmetic-only purchases. Nothing that gives an in-raid edge.
- Engine: Godot 4.6, GL Compatibility renderer. On macOS it runs through ANGLE (Metal-backed,
  `rendering/gl_compatibility/driver.macos="opengl3_angle"`): native OpenGL froze the game on a secondary, non-native
  display (#19).

## World

- Side view, pixel art: 16px tiles, 640×360 base resolution, integer scaling.
- **Line-of-sight fog**: you only see what your character could see. Walls and floors hide enemies; sound cues show
  where they are.
  - Prototype rules (#2): sight is cast from the player's eye, the shoulder (20 px up standing, 9 px crouching), so
    crouching behind cover lowers your view. Only solid tiles block sight; one-way platforms and ladders do not (the
    same rule as bullets). Terrain fog is classified per 16 px tile but drawn soft (#19): one fog-alpha pixel per tile,
    scaled up with linear filtering, so fog edges blend over a tile instead of showing hard squares. Tiles in sight
    are clear, terrain you have seen stays dimly visible under 0.55 fog (explored memory), and never-seen terrain is
    near-black fog. Fog fades instead of popping: a tile clears in about 0.1 s and fogs over in about 0.3 s. Open
    air (the clear colour, 0.13/0.13/0.18) is kept clearly lighter than fog (0.02/0.02/0.035) so fog reads as fog.
    The fade is cosmetic only: enemies are still shown and hidden instantly by exact line of sight. Enemies, bullets and
    hit effects are shown only while one of their sample points is exactly in sight, and are never remembered; a wall
    spark is judged 3 px in front of the wall. Extract zones, their labels, the power switch and loot crates are world
    features: they are dimmed and remembered with the terrain. Bodies (dead mobs, a dead player) are entities: hidden
    when unseen, like a living mob. The fog is client-side presentation only and decides no damage, loot or
    extraction.
- **HUD minimap** (#23): top-right, under the raid timer, a semi-transparent dark panel with a 1 px border showing a
  128×64 px window of the map at 1 px per tile that follows the player (clamped to the level). It reveals only
  explored terrain: its source is the fog's seen memory, so a tile appears once it has been seen (solid tiles light,
  platforms and ladders amber, open explored air dark-tinted, never-seen tiles transparent). The player is a bright
  blinking dot. Extracts and the power switch get markers once one of their tiles is seen; an extract glows only while
  open. Enemies are never shown. With no fog (or fog disabled) the whole level is shown. M hides or shows it.
- **Dark raids and the flashlight** (#61): raids should feel like dread. A level with `Level.dark` (on for the
  derelict) gets a `CanvasModulate` tint of about `Color(0.12, 0.12, 0.16)` over the world canvas (`Darkness`,
  `scripts/light/darkness.gd`); the HUD is on a CanvasLayer and stays unaffected. The fog of war is still the
  authority on what is visible; light only changes what you can make out. The player carries a `Flashlight`
  (`scripts/light/flashlight.gd`): a PointLight2D with a cone texture generated in code, shining from the shoulder
  along the aim, about 160 px long with a 25° half-angle, plus a small soft circle (about 24 px) so you always see
  your own feet, and a brief muzzle light on each shot. **V** (the `flashlight` action; F is the consumable key)
  toggles it with a `flashlight_click`; it starts on. The light is your vision and also gives you away: a mob's
  notice range (`Mob.notice_range_for`) doubles when your light is on and the mob is within the cone half-angle +
  10° of the beam, drops to 60% when your light is off, and is unchanged otherwise. 4–6 dim red emergency lights
  (`Level.emergency_lights`) mark the exits, the shaft and the power switch. Lights cast no shadows; walls still hide
  things through the fog. Flashlight upgrades and a battery are a later ticket.
- **Raid ambience** (#54): no music in raids, only dread (`Ambience`, `scripts/fx/ambience.gd`, wired in `main.gd` for
  dark levels). A 4 s seamless looping drone (`ambient_drone`, its own `AudioStreamPlayer` on the `SFX` bus) ducks
  -8 dB for 0.4 s after each player shot, then recovers over 0.5 s. Every 30-90 s one of five Minecraft-cave-style
  one-shots (`eerie_groan`, `eerie_creak`, `eerie_thud`, `eerie_hiss`, `eerie_clank`) plays positionally (`Sfx.play_at`)
  from a random direction 200-400 px from the player. About half of the existing emergency lights flicker
  (deterministic dips to 10-50% brightness, 12 steps per second); no second light set. Two of the flickering lights
  also throw an occasional `Fx.spark` with a `spark_crackle`. Schedule, picks, offsets and flicker are pure functions
  of `level.loot_seed` (so a raid is reproducible per seed). **F9** (`toggle_ambience`) toggles the drone and the eerie
  sounds with a HUD toast, saved in `user://settings.cfg` (`[audio] ambience`); it is a player setting, not debug.
  Gunfire and other SFX are untouched; the crackle is not gated by F9.
- Maps are built from hand-made **room chunks** arranged into a fixed layout.
- Three vertical layers: surface (open, sniper-friendly) → ruins (tight corridors, mobs) → deep vault (boss lair, best loot).
- Final target: ~20×10 screens, 20–30 players, ~35 min raids (the prototype raid is 25 min). First playable: ~10×6 screens, 6–10 players.
- Prototype extracts: 3 fixed exits everyone knows plus 1 conditional (e.g. power the elevator). Standing in the zone
  for ~8s extracts you; damage interrupts it. Timer runs out = MIA (counts as death).

## Movement and combat

- WASD to move, mouse to aim and shoot.
- Grounded by default (jump, crouch, ladders, ropes). Grapple, jetpack and dash come from **gear you can lose**.
- **Weight** lowers jump height, climb speed and how well mobility gear works. Heavy hauls take the long way out.
- Every extract must be reachable, and every area escapable, at max carry weight: no mandatory rise taller than the max-weight jump (about 2 tiles).
- **Jump** (#58, measured by `tests/test_level.gd` running the real Player headless, jump held): empty bag rises
  76.9 px (4.8 tiles) and clears a 99.7 px gap at full run; full bag (weight 1) rises 37.0 px (2.3 tiles) and clears
  60.8 px. Constants unchanged: `jump_height` 80, `gravity` 950, `heavy_jump_factor` 0.7. Level rule: free-standing
  platforms rise at most 3 tiles (48 px) above the floor or platform below and sit at most 3 columns across, so an
  empty-bag player always has spare height; mandatory routes rise at most 2 tiles. The level test checks, with a
  2 px margin, that every standable surface is reachable from spawn with an empty bag and every extract with a full bag.
- **Guns** (`GunDef` resources, built in `GunRegistry`; ids match the inventory items). Every gun uses the `ammo` item.

  | Gun | Fire | Rate | Mag | Reload | Damage | Bullet speed | Spread | Shot pitch |
  |---|---|---|---|---|---|---|---|---|
  | pistol | semi | 6/s max | 12 | 0.9 s | 18 | 900 | 1.0 deg | 1.15 |
  | smg | auto | 10/s | 30 | 1.2 s | 12 | 950 | 1.5 deg | 1.0 |
  | rifle (1x4) | semi | 1.4/s | 5 | 2.0 s | 55 | 1400 | 0.3 deg | 0.75 |

  Semi-auto fires once per press (one press is buffered through the cooldown). The player carries up to 3 slots, keys
  1/2/3. A switch takes 0.3 s, blocks firing and cancels a reload. Each gun keeps its own magazine. A reload takes
  `min(missing, ammo in the inventory)` ammo items; with none it will not start, except in debug builds, which keep an
  infinite reserve. With no loadout a player carries the SMG only; debug builds start with all three. The HUD reads
  `PISTOL 12/12  [ammo 60]`.
- **Combat feedback** (#31, `scripts/fx/combat_feedback.gd`, presentation only; it decides nothing). `Projectile`
  calls `CombatFeedback.on_hit(target, at, damage, killed, shooter)` for anything it damages (the dummy, and mobs
  later); only bullets whose `shooter` is the player give feedback.
  - Hit marker: 4 small diagonal ticks around the crosshair for 0.15 s. A kill shows a red X for 0.3 s.
  - Damage numbers: a pixel-font number floats up 12 px over 0.6 s and fades; white for a hit, yellow for a kill. It
    is shown only when the hit point is in sight (`FogOfWar.point_in_sight`), so an unseen hit gives the marker but no
    number.
  - Screen shake: firing 1.2, taking damage 4.0. F8 (`toggle_shake`) turns shake off or on with a HUD toast, saved in
    `user://settings.cfg` (`[video] screen_shake`).
  - Hurt vignette: a red edge vignette on the HUD layer, alpha 0.02 per damage point (0.4 at most), fading over 0.35 s.
  - Muzzle flash: the player's existing 0.04 s flash circle is kept. Each shot also ejects a 2x1 px shell casing
    sideways and up that falls and is gone after 0.8 s, at most 30 alive (the oldest goes first). Casings register
    with the fog like bullets, so they are hidden when unseen.
- Visible projectile bullets (no hitscan). Single HP bar, armor that soaks damage and degrades, heals that take time (see Meds).
- **Meds** (#32): `bandage` (1x1, +20 HP, 2 s) and `medkit` (1x2, +60 HP, 5 s); `ItemDef.heal` / `use_time` mark an item
  as a med. F (`use_med`, the consumable slot) uses the best med for the HP you are missing: the smallest whose heal covers it, else the
  largest carried. It does nothing at full HP, mid-reload or with no meds, and debug builds get no free meds. While
  using a med you move at 50% speed; pulling the trigger, jumping or taking damage cancels the use and keeps the item.
  The item is consumed, and the HP added (capped at max), only when the use completes. The heal lives in the player
  simulation (`Player.start_med` / `cancel_med`); the HUD only reads `med_using` / `med_progress` and draws a green ring
  (radius 12) around the crosshair. Sounds: `med_start`, `med_done`, `med_cancel`.
- **Frag grenades** (#42, `scripts/weapons/grenade.gd`): item `frag` (1x1, 0.4 kg, stacks to 3), found in crates at weight 6.
  Q (`throw_grenade`, the throwable slot) throws one along the aim; strength is the cursor's distance from the shoulder clamped to
  120..320 px/s. Refused while looting, using a med, reloading or dead; the throw consumes one frag. Flight is a
  deterministic kinematic arc (gravity 600, a ray per tick against solid tiles only, so one-way platforms are
  ignored) that bounces with restitution 0.4 and explodes 2.0 s after the throw. `Grenade.explode(world, at)` damages
  every node in the `damageable` group (mobs, the player, the dummy) within 48 px of its centre: 80 at the centre
  falling linearly to 10 at the edge; a ray from the blast to the target centre that hits a solid tile blocks it.
  You can kill yourself. Any mob within 200 px (cover ignored) hears it: `Mob.hear(at)` sends a patrolling mob to
  ALERT for 4 s even with nothing in sight (mobs already fighting or retreating are unchanged; the dead hear nothing).
  Damage and the alert are simulation-side. Presentation: `explosion` sound, a particle burst, a 6.0 camera shake
  through `CombatFeedback.shake` (the F8 toggle applies), and a ring ping (`Fx.ping`) that is not fog-hidden, so the
  blast shows through the fog like a sound cue. The grenade itself is a fog entity, hidden when unseen.
- **AI mobs** (#6, `scripts/mob/mob.gd`): server-side simulation, never the HUD. States PATROL → ALERT → FIGHT →
  RETREAT → DEAD. They walk their floor and turn at walls and ledges; they never drop down or through one-way
  platforms (same gravity and one-way rules as the player). They notice the player by line of sight from the eye
  (22 px up) with the fog's rule (only solid tiles block), within 220 px (scaled by your flashlight, #61), after a 0.4 s reaction delay (ALERT); being
  hit makes them fight at once and turn toward the shot. In FIGHT they stop and fire visible bullets in bursts of 3
  (±4° spread, 8 damage each, 1.2 s between bursts) out to 300 px, and give up after 4 s without sight. Their bullets
  hit world + player only, so they pass through other mobs (no mob friendly fire). Below 30% HP (once) they retreat
  for 3 s away from the player to the nearest spot on their floor where solid tiles block sight (or just away when
  there is none), then fight again. 60 HP; at 0 they emit `died(at)` and the body stays down as a marker (for looting,
  #5); bullets pass through it. All tunables are exports. The test level spawns 6 mobs, two per storey, and none
  respawn; the old target dummy is kept only for tests and the fog captures.
- **Crawler** (#43, `scripts/mob/crawler.gd`, `class_name Crawler extends Mob`): a fast melee mob. It reuses the
  gunner's patrol, notice and death from `Mob` and overrides the fight. 30 HP, patrols at 1.6x the gunner's speed
  (56 px/s), a 16x14 body (a 16x8 sickly green shell on legs) that fits 1-tile gaps like a crouched player. It notices
  you by the same sight ray (eye 8 px up, 220 px) after a 0.2 s reaction, and screeches (`crawler_screech`). In FIGHT it
  rushes along its floor at 110 px/s, hops up steps of at most 1 tile and drops down ledges of at most 1 tile (on
  patrol it turns at every ledge, as the gunner does). Within 20 px it lunges: a short forward hop that deals 15 damage
  once, on overlap with the player, then a 0.8 s cooldown. It never retreats. While it moves it skitters
  (`crawler_skitter`, at most every 0.25 s). Both sounds are positional, so they come muffled through the fog. Its body
  drops creature loot, never a gun. The test level spawns 3 crawlers (`Level.crawler_spawns`), two on the middle
  storey and one on the ground storey.

## Bag (#57)

Tab (the `inventory` action) opens your own bag in a raid: the raid grid plus the secure pouch (hidden when there
is no profile). Click moves an item between the two (Inventory `auto_place`); right-click drops it at your feet as
a small 8x8 `LootContainer` pile (kind PILE, in the fog group like a body) that E can pick back up. Open, the bag
blocks firing like the loot panel (`player.looting`); Tab or Esc closes it and that Esc does not release the mouse;
E closes it and opens a container in range. `Looting` owns the state and the moves, `LootPanel` draws and forwards.

## Audio

- Original retro SFX only: `tools/sfx/gen_sfx.py` (stdlib, sfxr-style, fixed seeds) synthesises every sound into
  `assets/sfx/` as 16-bit mono 44.1 kHz WAVs. Rerunning it gives byte-identical files, so there are no third-party
  assets and no licence questions. Change a sound by editing the script and rerunning it.
- Playback goes through one static `Sfx` helper (`scripts/sfx.gd`) with a small voice pool per sound. Repeated sounds
  (shots, steps, impacts, hits, ladder) get a slight random pitch (about ±5–8%).
- Buses live in the committed `default_bus_layout.tres`: `SFX` (sends to Master) and `SFX Muffled` (a low-pass that
  sends to `SFX`).
- **SFX volume** is a real player setting, not debug: `-` and `=` step the `SFX` bus in 3 dB steps from 0 dB down to
  -30 dB, then mute. The HUD shows it briefly (e.g. `SFX -6 dB`, about 1.5 s). It is saved in `user://settings.cfg`
  (`[audio] sfx_volume_db`) and loaded at start.
- World sounds (bullet impacts on walls, dummy and mob hits and deaths, mob gunshots, crawler skitter and screech) are 2D-positional. Player, UI and raid sounds are not.
- **Fog rule**: a world sound from outside the player's line of sight still plays, because sound is information in an
  extraction shooter, but it is 9 dB quieter and low-passed (the `SFX Muffled` bus). A wall impact is judged where its
  spark is, 3 px in front of the wall; a dummy or mob is judged at its centre, a mob gunshot at its muzzle.
- Prototype sound list: gunshot, empty click, reload start and finish, wall impact, dummy hit, dummy death, player
  hurt, player death, jump, land (louder for faster falls), footsteps (every 24 px of ground travel, 8 dB quieter
  crouched), ladder rungs (every 14 px actually climbed, so idling or pushing into a ceiling is silent), inventory
  pick-up and place, loot container open and close (one lid sound, played lower for closing), raid timer warning (entering the last 60 s) and ticks (each of the last 10 s), extract countdown
  ticks (each second in the zone), extract success, MIA/KIA sting, power switch, crawler skitter and screech, grenade explosion.
- The gun auto-reloads on its last round: the reload-start sound plays once per reload, and every trigger pull at 0
  ammo plays the empty click.
- Inventory pick-up and place hook the inventory's `placed` / `removed` signals (a merge-only quick-move counts as a
  place). Moving items in the loot panel and the stash screen plays them.
- Restarting a raid stops every sound, so the end-of-raid sting does not carry into the new raid.
- Sound is presentation only and decides nothing. Headless runs (tests, a dedicated server) record `Sfx` calls but
  play nothing.

## Social

- In-raid alliance: offer and accept → friendly fire off, shared vision through fog, shared pings.
- Betrayal is allowed but telegraphed: leaving starts a visible ~5s breaking timer before friendly fire returns.
- AI mobs patrol everywhere (prototype rules under Movement and combat). Bosses sit in fixed lairs; their fights are **loud** and audible across the map, which
  pulls in third parties.

## Risk and progression

- **Persistence (local, #33)**: `Profile` (`scripts/meta/profile.gd`) holds the **stash** (10x8), **loadout** (10x6, the
  raid inventory) and **secure pouch** (2x2), all `Inventory` grids, saved to `user://profile.json` with `version: 1`.
  **Extract** moves the loadout and pouch into the stash (anything that doesn't fit stays put); **death or MIA** clears
  the loadout and keeps the pouch. A new profile has an empty stash. After a raid result, R opens the stash screen
  (click quick-moves stash/loadout, shift-click the pouch, Enter or Start Raid begins the next raid). With no gun
  (pistol, rifle, smg) in the loadout a **free kit** (pistol + 24 ammo, stand-in for the scav run) is issued.
- **Game flow (#40)**: the project main scene is `scenes/boot.tscn` (`Boot`). It loads the profile; a raid still marked
  `raid_in_progress` (set and saved when the raid scene starts, cleared in the same save as the extract or death result)
  was quit mid-raid, so it is resolved as a death (loadout lost, pouch kept). It then opens the stash screen if a saved
  profile existed, otherwise goes straight into a raid with the free kit. Esc on the stash screen is ignored. There is
  no quit-save; the flag is the whole mechanism, and the profile stays at `version: 1` (missing flag = false).
- Death drops everything as a lootable body, except a small **secure pouch**.
- **Loot (#5)**: 8 **crates** (16x16, `LootContainer`, `scripts/loot/`) sit at fixed spots across the three storeys
  (`Level.crate_spawns`). Each has a 4x3 grid filled at raid start by a weighted `LootTable`: 2-4 rolls of ammo
  stacks, medkits, bandages, scrap, alien alloy and occasionally a pistol, SMG or rifle. Every container's RNG is seeded from the
  level's loot seed plus its index (`LootTable.seed_for`), so a seed always gives the same contents; Main rolls a new
  level seed each raid. A **dead mob** becomes lootable: its body gets a 4x3 grid with one gun (pistol 50, SMG 35,
  rifle 15) plus 15-45 ammo, rolled at death. A **dead crawler** is a creature body: 1-2 rolls of scrap (70) or alien
  alloy (30), never a gun (`LootTable.CRAWLER`, seed index 200 + its spawn index). A **dead player** leaves a body in the level holding the raid inventory
  (same grid, same places); the secure pouch is not on it. Allies will loot it later. Contents are rolled and moved in
  the simulation (`Looting`), never by the UI.
- **Looting**: E within 24 px opens the nearest container (crate or body). The **loot panel** shows its grid and yours
  side by side with short item names; a click quick-moves an item to the other grid (`Inventory.auto_place`; if it
  doesn't fit it stays). E or Esc closes it, and that Esc never releases the mouse; walking more than 40 px away also
  closes it. While it is open you can't fire, but you can move. A gun picked up mid-raid is equipped
  right away (#47): the raid inventory's `changed` re-syncs the gun slots (`Player.sync_guns`), which stay in pistol,
  smg, rifle order. Guns you still hold keep their magazine, a new gun starts with a full one, and the selected gun stays
  selected while carried. Dropping or moving out the gun in hand switches to slot 0 (cancelling a reload; otherwise a
  reload carries on), and with no guns left you are unarmed and the HUD reads `NO GUN`. Debug builds with no gun in the
  bag keep all three guns.
- **One re-insert per raid**: with ≥10 min left you can drop back into the same raid on your scav kit (uses its
  cooldown). Your body is marked only on your map. Allies may also loot your body, extract and hand it back in the hub.
- **Scav run**: free random cheap loadout on a ~15 min cooldown, so a broke player can always play.
- Inventory: **light Tetris**. A grid with a few shapes (1×1 ammo/meds, 1×2 pistols/materials, 2×2 bulky materials,
  1×4 rifles); quick-move while in a raid, drag/rotate in the stash. The data model is a real grid from day one.
- Bulky **materials** are only usable at **hub benches** (gunsmith, armory, workshop; benches upgrade too). Gear has
  upgrade levels +1 to +5 and mod slots (scope, mag, barrel). Upgraded gear is lost on death like anything else.
- **Account XP** unlocks horizontal things only: trader tiers, bench upgrades, recipes, small perks. Never raw HP or damage.
- NPC traders only. Player trading waits for a deliberate design (duping, real-money trading).

## Prototype milestone

One map, 4–8 players, 3 guns, 1 boss, raid → extract → stash → hub end to end. Placeholder or asset-pack art until the
loop is fun. Movement and shooting feel come first.

- Controls: Esc releases the mouse cursor (shows it, hides the crosshair, no firing; the game does not pause); a left click in the window recaptures it and that click does not fire. Focus loss also releases it. The mouse is also released (OS cursor visible) when a raid ends (extract, death or MIA result screen) and on the boot and stash screens; entering a raid captures it again.
