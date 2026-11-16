# Evidence: Steam login and debug login

Run on the branch tip. Raw output in this folder.

| AC | Proof |
|---|---|
| Headless tests use the debug login; a server without `--allow-dev-login` rejects it | `test_net_auth.txt`, scenario (a): "the client is told dev_disabled", no avatar/profile; the unit checks show the rule needs the flag AND a debug build. `tests/test_net.gd`, `test_net_profile.gd` and `test_net_processes.gd` log in with `--dev-login` against `--allow-dev-login` servers and pass (`run_all_rerun.txt`). |
| Stubbed validator: invalid ticket rejected, valid one maps to a stable id | `test_net_auth.txt`, scenario (c): invalid ticket -> `invalid_ticket`; two different tickets of one account give `steam_76561198000000001` and the same stored profile; another account gets another id and a fresh profile. |
| No Steam app id, keys or tickets committed or logged | Server logs only `NET: login accepted for peer N (steam|debug)`. The app id and key come from `DERELICT_STEAM_APP_ID` / `DERELICT_STEAM_WEB_KEY` only. The test uses fake ids and the Spacewar number 480 as a constant. |
| `docs/design.md` documents the login flow | Section "Login (#156)". |
| Full suite passes | `run_all.txt` and `run_all_rerun.txt`: every file passes except `tests/test_crawler.gd`, the known random-layout flake (`crawler_flake.txt` shows it passing 4 of 4 when rerun alone; it failed in the two full runs and 3 of 4 earlier solo runs, with a different failure count each time). |

Not verified: the real Steam path (`SteamTicket.fetch`, `SteamWebValidator.validate` over HTTPS); it needs the owner's app id, key and GodotSteam.
