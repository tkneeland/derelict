class_name Bounties
extends RefCounted
## Pure player-bounty rules (#534, docs/design.md "Player bounties and Wanted"). No clock, no save, no networking:
## callers pass `now` in seconds and apply credits themselves. Server code only; a client must never call these to move
## credits.
##
## A bounty is a Dictionary: id (int), target and placer (account id strings), amount (int credits), placed_at (int sec).

## A bounty pays out only after it has been up this long (grill Q57).
const PAYOUT_DELAY_SEC := 600
## A target pays off a bounty at amount plus 25% (grill Q63; credit sink).
const PAYOFF_PERCENT := 125


## Appends a bounty to `list` and returns it. Refuses (returns {} and changes nothing) for amount <= 0 or target == placer.
static func place(list: Array, target: String, placer: String, amount: int, now: int) -> Dictionary:
	if amount <= 0 or target == placer:
		return {}
	var next_id := 1
	for b in list:
		next_id = maxi(next_id, int(b["id"]) + 1)
	var bounty := {"id": next_id, "target": target, "placer": placer, "amount": amount, "placed_at": now}
	list.append(bounty)
	return bounty


## True once the bounty has been up PAYOUT_DELAY_SEC and the collector is neither the target nor in the target's party.
## No expiry.
static func collectable(b: Dictionary, collector: String, now: int, party_of_target := PackedStringArray()) -> bool:
	if now - int(b["placed_at"]) < PAYOUT_DELAY_SEC:
		return false
	if collector == b["target"] or party_of_target.has(collector):
		return false
	return true


## Credits the target pays to clear the bounty: ceil(amount * 1.25), in integers.
static func payoff_cost(b: Dictionary) -> int:
	return (int(b["amount"]) * PAYOFF_PERCENT + 99) / 100


## Sum of open bounties on `target`.
static func total_on(list: Array, target: String) -> int:
	var total := 0
	for b in list:
		if b["target"] == target:
			total += int(b["amount"])
	return total


## Removes the bounty with `id` (collected or paid off). False when no such id.
static func remove(list: Array, id: int) -> bool:
	for i in list.size():
		if int(list[i]["id"]) == id:
			list.remove_at(i)
			return true
	return false
