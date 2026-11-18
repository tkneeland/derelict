class_name RaidResultSink
extends RefCounted
## Where the dedicated server hands each raid result (#268, #36 S6, E5; design.md "Networking", "Raid rules and
## results"). NetRaid calls receive once per avatar, when that avatar's run has ended and its result is settled (after
## the server profile was updated: profile persistence stays in NetRaid.resolve_raid, #155). This is the seam a future
## result store implements; the default, LogResultSink, logs one line. Server-side only: no client message reaches it.


## One avatar's result: `player_id` is the server-derived player id (#156; "" for a test avatar with no profile) and
## `stats` its run's RaidStats (outcome, exit, items, XP, levels, kills, elapsed, killer).
func receive(_player_id: String, _stats: RaidStats) -> void:
	pass
