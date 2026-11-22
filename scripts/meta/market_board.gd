class_name MarketBoard
extends RefCounted
## Pure market board rules (#539, docs/design.md "Market board"). No clock, no save, no networking: callers pass `now`
## in seconds and move credits and items themselves. Server code only; a client must never call these to move credits
## or items.
##
## A listing is a Dictionary: id (int), seller (String), item_id (String), count (int), price (int credits),
## listed_at (int sec).

## The seller pays this percent of the price as a fee (grill R12; credit sink).
const FEE_PERCENT := 10
## Most listings one seller may have up at once.
const MAX_LISTINGS := 10
## A listing expires this long after it was listed and goes back to the stash (grill Q77).
const EXPIRY_SEC := 48 * 3600


## Appends a listing to `board` and returns it. Refuses (returns {} and changes nothing) for count <= 0, price <= 0, or
## when `seller` already has MAX_LISTINGS up.
static func list(board: Array, seller: String, item_id: String, count: int, price: int, now: int) -> Dictionary:
	if count <= 0 or price <= 0 or count_for(board, seller) >= MAX_LISTINGS:
		return {}
	var next_id := 1
	for l in board:
		next_id = maxi(next_id, int(l["id"]) + 1)
	var listing := {
		"id": next_id, "seller": seller, "item_id": item_id, "count": count, "price": price, "listed_at": now
	}
	board.append(listing)
	return listing


## Seller's fee: ceil(price * 10%), in integers; never negative.
static func fee(listing: Dictionary) -> int:
	return maxi(0, (int(listing["price"]) * FEE_PERCENT + 99) / 100)


## True once the listing has been up EXPIRY_SEC.
static func expired(listing: Dictionary, now: int) -> bool:
	return now - int(listing["listed_at"]) >= EXPIRY_SEC


## Removes and returns the expired listings; the caller returns them to the stash.
static func take_expired(board: Array, now: int) -> Array:
	var taken: Array = []
	var i := 0
	while i < board.size():
		if expired(board[i], now):
			taken.append(board[i])
			board.remove_at(i)
		else:
			i += 1
	return taken


## Number of listings `seller` has up.
static func count_for(board: Array, seller: String) -> int:
	var n := 0
	for l in board:
		if l["seller"] == seller:
			n += 1
	return n


## Removes the listing with `id` (sold or cancelled). False when no such id.
static func remove(board: Array, id: int) -> bool:
	for i in board.size():
		if int(board[i]["id"]) == id:
			board.remove_at(i)
			return true
	return false
