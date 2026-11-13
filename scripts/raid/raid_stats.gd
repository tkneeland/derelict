class_name RaidStats
extends RefCounted
## What a raid was worth (#139): filled by Raid from its signals and hooks, read by RaidSummary. All stat logic and
## the summary wording live here; the UI only displays. Simulation-side, so it can move to the server with Raid.

const UNKNOWN := "unknown"
## Mirror Raid.Outcome's values (EXTRACTED, MIA, KIA) as ints: naming Raid here closes a dependency cycle
## (Raid -> RaidStats -> Raid -> Player -> Grenade) that GDScript cannot compile. test_raid_summary checks they match.
const NONE := 0
const EXTRACTED := 1
const MIA := 2
const KIA := 3

var outcome := NONE
## True for a raid quit mid-way (#40): resolved at the next launch, so time and kills are not known.
var abandoned := false
## Seconds the raid ran (the Raid ticks it) and the wall-clock start.
var start_msec := 0
var elapsed := 0.0
## Kills by mob label ("Gunner" -> 2).
var kills_by_type := {}
var damage_taken := 0.0
## Label of whatever dealt the killing blow ("" = not killed).
var killer := ""
## Items brought out (extract) or lost (death / MIA / quit): one line per stack, and their total trader value.
var item_lines: Array[String] = []
var item_value := 0
var xp_gained := 0
var levels_gained := 0
var level_after := 1


func _init() -> void:
	start_msec = Time.get_ticks_msec()


## Who or what a damage source / dead mob is called on the summary.
static func mob_label(node: Node) -> String:
	# By script class name, walking up the inheritance chain: naming the classes would make RaidStats depend on
	# Mob, Player and Grenade, which depend back on it through Raid and Profile.
	var script: Script = node.get_script() if node != null else null
	while script != null:
		match script.get_global_name():
			&"Captain":
				return "Captain (boss)"
			&"Scavenger":
				return "Scavenger"
			&"Crawler":
				return "Crawler"
			&"Mob":
				return "Gunner"
			&"Grenade":
				return "Grenade"
		script = script.get_base_script()
	return "Unknown"


## A raid quit mid-way: the lost loadout's value, read before the death wipes it.
static func for_abandoned(items: Array[ItemStack]) -> RaidStats:
	var s := RaidStats.new()
	s.abandoned = true
	s.outcome = KIA
	s.record_items(items)
	return s


static func format_time(seconds: float) -> String:
	var t := int(ceilf(seconds))
	return "%02d:%02d" % [t / 60, t % 60]


func tick(delta: float) -> void:
	elapsed += delta


func record_kill(mob: Node) -> void:
	var label := mob_label(mob)
	kills_by_type[label] = int(kills_by_type.get(label, 0)) + 1


func record_damage(amount: float) -> void:
	damage_taken += amount


func record_death(source: Node) -> void:
	killer = mob_label(source)


## Replaces the item lines and total with these stacks (what you brought out, or what you lost).
func record_items(stacks: Array[ItemStack]) -> void:
	item_lines.clear()
	item_value = 0
	for st in stacks:
		var v := Profile.sell_price(st)
		item_value += v
		item_lines.append("%s%s  %d cr" % [st.def.name, " x%d" % st.count if st.count > 1 else "", v])


func finish(o: int, xp: int, levels: int, level: int) -> void:
	outcome = o
	xp_gained = xp
	levels_gained = levels
	level_after = level


func total_kills() -> int:
	var n := 0
	for k in kills_by_type:
		n += int(kills_by_type[k])
	return n


func is_extracted() -> bool:
	return outcome == EXTRACTED


func title() -> String:
	match outcome:
		EXTRACTED:
			return "EXTRACTED"
		MIA:
			return "MISSING IN ACTION"
	return "KILLED IN ACTION"


## Why the raid ended badly ("" for an extract).
func cause_line() -> String:
	if is_extracted():
		return ""
	if abandoned:
		return "You quit mid-raid (counts as death, #40)"
	if outcome == MIA:
		return "Cause: the raid timer"
	return "Killed by: %s" % (killer if killer != "" else "Unknown")


func kills_text() -> String:
	if abandoned:
		return UNKNOWN
	if kills_by_type.is_empty():
		return "none"
	var parts: Array[String] = []
	var labels := kills_by_type.keys()
	labels.sort()
	for k in labels:
		parts.append("%s x%d" % [k, kills_by_type[k]])
	return "%d (%s)" % [total_kills(), ", ".join(parts)]


func time_text() -> String:
	return UNKNOWN if abandoned else format_time(elapsed)


func xp_line() -> String:
	return "XP gained: +%d XP" % xp_gained


func level_up_line() -> String:
	return "Level up! → Lvl %d" % level_after if levels_gained > 0 else ""


## The body of the summary, one entry per line (blank "" entries are gaps).
func lines() -> Array[String]:
	var out: Array[String] = []
	var cause := cause_line()
	if cause != "":
		out.append(cause)
	out.append("Raid time: %s" % time_text())
	out.append("Kills: %s" % kills_text())
	out.append("")
	if is_extracted():
		out.append("Items brought out: %d cr" % item_value)
	else:
		out.append("Items lost: %d cr" % item_value)
	out.append_array(item_lines)
	if not abandoned:
		out.append("")
		out.append(xp_line())
		if levels_gained > 0:
			out.append(level_up_line())
	return out
