# Verification for #378 (blueprints)

Commit under test: the feat/378-blueprints branch head before the merge of origin/main (which only adds tests/test_pad_coverage.gd).

| Check | Command | Result |
|---|---|---|
| build | `godot --headless --path . --import --quit` | PASS (run_all.sh imports first; summary in run_all_summary.txt) |
| unit, all | `bash tests/run_all.sh` | PASS: `ALL PASSED (100 test files)` (run_all_summary.txt) |
| new test | `godot --headless --path . -s tests/test_blueprints.gd` | PASS: 402 checks, 0 failed |
| smoke | `godot --headless --path . --quit-after 300` | PASS: exit 0, no ERROR/SCRIPT ERROR lines (smoke.txt) |

## Acceptance criteria

- Rare blueprints never come from a normal crate: PASS (test_blueprints: rare_never_from_normal_sources, 600 seeds each of crate, mob, crawler, spitter, brute, scav; tables hold no rare id). Rare drop from captain and vault: PASS.
- Learning adds the recipe and consumes the item: PASS (test_learn_adds_recipe_and_consumes_item, test_learn_refusals, panel Learn row).
- Learned recipe persists through save/load and death: PASS (test_learned_survives_save_load_and_death).
- Unlearned blueprint sells to the trader: PASS (test_unlearned_sells, 40% of value).
- Learned recipes appear in the workbench panel next to the built-in five and craft: PASS (test_panel, test_learned_recipe_crafts).
- UI fonts multiples of 8: PASS (learn rows use font size 8, asserted).
- Attachment blueprints (suppressor, scope, extended mag): NOT INCLUDED. #380 was not on origin/main at ship time; #380 adds one Blueprints.DEFS entry each.

Existing tests adjusted for the new drops: test_crawler and test_loot allow the common blueprint ids; test_net_events builds its expected vault crate in the crate's own 4x3 grid (a roll that does not fit is dropped).
