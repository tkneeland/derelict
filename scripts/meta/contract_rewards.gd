class_name ContractRewards
extends RefCounted
## Pure party contract reward split (#540, docs/design.md "Contracts", grill Q78). No state, no networking: reward
## amounts and standing are inputs. Server code only; a client must never apply the result.


## Returns member id -> {credits, xp, standing}. Every member gets the full xp and standing. Credits split evenly in
## whole credits; the remainder (credits % n) goes one each to the first members in the given order, so shares sum to
## exactly `credits`. Empty members returns {}; negative inputs clamp to 0; duplicate ids count once.
static func split(credits: int, xp: int, standing: int, members: Array) -> Dictionary:
	var unique: Array = []
	for m in members:
		if not unique.has(m):
			unique.append(m)
	var result := {}
	if unique.is_empty():
		return result
	var total := maxi(credits, 0)
	var n := unique.size()
	var base := total / n
	var remainder := total % n
	for i in n:
		result[unique[i]] = {
			"credits": base + (1 if i < remainder else 0),
			"xp": maxi(xp, 0),
			"standing": maxi(standing, 0),
		}
	return result
