class_name Factions
extends RefCounted
## Faction data (#535, epic #75). Data only: no state, no save, no UI, no networking.
## DECIDED (grill Q58, Q67, Q70): three factions, five tiers, the Authority/Pirates rivalry and the unlock table.
## NOT DECIDED (#1): standing points, tier thresholds, rival loss size, discount sizes, and which unlock sits at which
## tier. Do not add those here.

enum Faction { AUTHORITY, FREE_TRADERS, PIRATES }
enum Tier { UNKNOWN, KNOWN, TRUSTED, RESPECTED, HONORED }

const FACTION_NAMES: Array[String] = ["Authority", "Free Traders", "Pirate clans"]
const TIER_NAMES: Array[String] = ["Unknown", "Known", "Trusted", "Respected", "Honored"]

## The three tiers where unlocks come (Q70).
const UNLOCK_TIERS: Array[int] = [Tier.TRUSTED, Tier.RESPECTED, Tier.HONORED]


static func faction_name(f: int) -> String:
	return FACTION_NAMES[f] if f >= 0 and f < FACTION_NAMES.size() else ""


static func tier_name(t: int) -> String:
	return TIER_NAMES[t] if t >= 0 and t < TIER_NAMES.size() else ""


## The rival faction, or -1 when the faction has none (Free Traders are neutral, Q70).
static func rival_of(f: int) -> int:
	match f:
		Faction.AUTHORITY:
			return Faction.PIRATES
		Faction.PIRATES:
			return Faction.AUTHORITY
		_:
			return -1


## Unlock ids per faction (Q67). Plain labels; gunship, hauler and interceptor match ShipData ids.
static func unlocks(f: int) -> Array[StringName]:
	match f:
		Faction.AUTHORITY:
			return [&"gunship", &"bounty_tracker", &"armor_blueprint"]
		Faction.FREE_TRADERS:
			return [&"hauler", &"hold_expander_blueprint", &"cheaper_docking"]
		Faction.PIRATES:
			return [&"interceptor", &"shielded_hold", &"suppressor_blueprint"]
		_:
			return []
