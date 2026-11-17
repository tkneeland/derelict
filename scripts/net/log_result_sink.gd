class_name LogResultSink
extends RaidResultSink
## The default RaidResultSink (#268): one log line per result: the outcome, the extract it left by, the item lines and
## their value, the XP and the kills. Never a player id or a credential.


func receive(_player_id: String, stats: RaidStats) -> void:
	print(line(stats))


## The log line for `stats`.
static func line(stats: RaidStats) -> String:
	return "NET: raid result %s, extract %s, %d item lines (%d cr), %d XP, %d kills" % [stats.title(),
		stats.exit_name if not stats.exit_name.is_empty() else "-", stats.item_lines.size(), stats.item_value,
		stats.xp_gained, stats.total_kills()]
