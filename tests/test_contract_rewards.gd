extends SceneTree
## Headless party reward split tests (#540). Run: godot --headless --path . -s tests/test_contract_rewards.gd
## Pure rules only. Exits 1 on any failed check.

var _failures := 0
var _checks := 0


func _initialize() -> void:
	test_solo()
	test_two_members()
	test_three_members()
	test_shares_sum_to_total()
	test_xp_and_standing_not_divided()
	test_empty()
	test_negative_clamp()
	test_duplicates()
	print("contract rewards tests: %d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL: " + what)


func _credits_sum(r: Dictionary) -> int:
	var total := 0
	for id in r:
		total += int(r[id]["credits"])
	return total


func test_solo() -> void:
	var r := ContractRewards.split(100, 40, 5, ["a"])
	_check(r.size() == 1, "solo has one entry")
	_check(r["a"] == {"credits": 100, "xp": 40, "standing": 5}, "solo gets everything")


func test_two_members() -> void:
	var even := ContractRewards.split(100, 10, 1, ["a", "b"])
	_check(even["a"]["credits"] == 50 and even["b"]["credits"] == 50, "2 members even split")
	var odd := ContractRewards.split(101, 10, 1, ["a", "b"])
	_check(odd["a"]["credits"] == 51 and odd["b"]["credits"] == 50, "2 members remainder to first")


func test_three_members() -> void:
	var even := ContractRewards.split(90, 10, 1, ["a", "b", "c"])
	_check(even["a"]["credits"] == 30 and even["b"]["credits"] == 30 and even["c"]["credits"] == 30, "3 members even")
	var rem1 := ContractRewards.split(100, 10, 1, ["a", "b", "c"])
	_check(rem1["a"]["credits"] == 34 and rem1["b"]["credits"] == 33 and rem1["c"]["credits"] == 33, "3 members remainder 1")
	var rem2 := ContractRewards.split(101, 10, 1, ["a", "b", "c"])
	_check(rem2["a"]["credits"] == 34 and rem2["b"]["credits"] == 34 and rem2["c"]["credits"] == 33, "3 members remainder 2")
	var order := ContractRewards.split(101, 10, 1, ["c", "a", "b"])
	_check(order["c"]["credits"] == 34 and order["a"]["credits"] == 34 and order["b"]["credits"] == 33, "remainder follows given order")


func test_shares_sum_to_total() -> void:
	for credits in [0, 1, 2, 7, 99, 100, 1001, 1_000_003]:
		for n in range(1, 8):
			var members: Array = []
			for i in n:
				members.append("m%d" % i)
			var r := ContractRewards.split(credits, 1, 1, members)
			_check(_credits_sum(r) == credits, "sum is exact for %d credits over %d" % [credits, n])


func test_xp_and_standing_not_divided() -> void:
	var r := ContractRewards.split(10, 300, 7, ["a", "b", "c"])
	for id in ["a", "b", "c"]:
		_check(r[id]["xp"] == 300 and r[id]["standing"] == 7, "full xp and standing for " + id)


func test_empty() -> void:
	_check(ContractRewards.split(100, 10, 1, []).is_empty(), "empty members returns {}")


func test_negative_clamp() -> void:
	var r := ContractRewards.split(-50, -10, -3, ["a", "b"])
	_check(r["a"] == {"credits": 0, "xp": 0, "standing": 0}, "negatives clamp to 0 for a")
	_check(r["b"] == {"credits": 0, "xp": 0, "standing": 0}, "negatives clamp to 0 for b")


func test_duplicates() -> void:
	var r := ContractRewards.split(100, 10, 2, ["a", "b", "a"])
	_check(r.size() == 2, "duplicate id counts once")
	_check(r["a"]["credits"] == 50 and r["b"]["credits"] == 50, "credits split over unique members")
	_check(_credits_sum(r) == 100, "duplicates do not create credits")
	var solo := ContractRewards.split(9, 1, 1, ["a", "a", "a"])
	_check(solo["a"]["credits"] == 9, "all-duplicate acts as solo")
